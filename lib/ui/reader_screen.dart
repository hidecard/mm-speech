import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/custom_dictionary.dart';
import '../core/document_reader.dart';
import '../core/friendly_error.dart';
import '../core/history_store.dart';
import '../core/model_catalog.dart';
import '../core/model_manager.dart';
import '../core/ocr_tesseract.dart';
import '../core/pdf_ocr.dart';
import '../core/pronunciation.dart';
import '../core/tts_service.dart';
import 'app_ui.dart';
import 'voice_selector.dart';

/// PDF / EPUB / TXT Reader: import, page selection, read all or
/// selection with Speak TTS + Smart Pronunciation, pause/resume,
/// speed/voice, chunk highlight, bookmark/history, WAV/MP3 export.
/// Scanned PDFs: honest OCR gate (no local OCR engine bundled).
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.ttsService,
    required this.modelManager,
    required this.historyStore,
  });
  final TtsService ttsService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  DocumentText? _doc;
  List<int>? _docBytes;
  int _page = 0;
  final Set<int> _selectedPages = {};
  String _selection = '';
  ModelPack? _voice;
  double _speed = 1.0;
  bool _busy = false;
  bool _playing = false;
  bool _paused = false;
  int _chunkIndex = -1;
  List<String> _chunks = const [];
  String? _status;
  String? _error;
  File? _lastWav;
  AudioPlayer? _player;
  late final CustomDictionaryStore _dictionary;

  AudioPlayer get player {
    _player ??= AudioPlayer()
      ..onPlayerComplete.listen((_) {
        if (mounted) setState(() => _playing = false);
      })
      ..onPlayerStateChanged.listen((s) {
        if (mounted) {
          setState(() {
            _playing = s == PlayerState.playing;
            _paused = s == PlayerState.paused;
          });
        }
      });
    return _player!;
  }

  @override
  void initState() {
    super.initState();
    _voice = widget.ttsService.defaultVoice;
    _dictionary = CustomDictionaryStore(
      file: File('${widget.ttsService.workDir.path}/custom_dictionary.json'),
    )..load();
  }

  @override
  void dispose() {
    _player?.dispose();
    _dictionary.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'epub', 'txt', 'md'],
    );
    final file = picked?.files.firstOrNull;
    if (file?.path == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Extracting text…';
    });
    try {
      final bytes = await File(file!.path!).readAsBytes();
      final doc = extractDocument(file.name, bytes);
      _docBytes = bytes;
      // Restore bookmark page for this file.
      var page = 0;
      final bm = await _loadBookmark(file.name);
      if (bm != null && bm.page >= 1 && bm.page <= doc.pages.length) {
        page = bm.page - 1;
      }
      if (!mounted) return;
      setState(() {
        _doc = doc;
        _page = page;
        _selectedPages.clear();
        _selection = '';
        _chunkIndex = -1;
        _chunks = const [];
        _status =
            '${doc.format.toUpperCase()} · ${doc.pages.length} pages · '
            '${doc.charCount} characters';
        if (doc.warning != null) _error = doc.warning;
      });
      await widget.historyStore.add(
        kind: 'reader',
        title: file.name,
        text: doc.fullText.length > 500
            ? doc.fullText.substring(0, 500)
            : doc.fullText,
        segments: const [],
        durationMs: 0,
      );
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  File get _bookmarkFile =>
      File('${widget.ttsService.workDir.path}/reader_bookmarks.json');

  Future<ReaderBookmark?> _loadBookmark(String name) async {
    try {
      final d = jsonDecode(await _bookmarkFile.readAsString());
      if (d is Map<String, dynamic> && d[name] is Map<String, dynamic>) {
        return ReaderBookmark.fromJson(d[name] as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _saveBookmark() async {
    final doc = _doc;
    if (doc == null) return;
    Map<String, dynamic> all = {};
    try {
      final d = jsonDecode(await _bookmarkFile.readAsString());
      if (d is Map<String, dynamic>) all = d;
    } catch (_) {}
    all[doc.title] = ReaderBookmark(
      fileName: doc.title,
      page: _page + 1,
      charOffset: 0,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    ).toJson();
    await _bookmarkFile.parent.create(recursive: true);
    final tmp = File('${_bookmarkFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(all), flush: true);
    await tmp.rename(_bookmarkFile.path);
    if (mounted) {
      setState(() => _status = 'Bookmarked page ${_page + 1} · မှတ်ပြီးပြီ');
    }
  }

  String get _readText {
    final doc = _doc;
    if (doc == null) return '';
    if (_selection.trim().isNotEmpty) return _selection.trim();
    if (_selectedPages.isNotEmpty) {
      final sorted = _selectedPages.toList()..sort();
      return sorted.map((i) => doc.pages[i].text).join('\n\n');
    }
    return doc.pages.isEmpty ? '' : doc.pages[_page].text;
  }

  Future<void> _runOcr() async {
    final doc = _doc;
    final bytes = _docBytes;
    if (doc == null || bytes == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'OCR running…';
    });
    try {
      final engine = TesseractOcrEngine();
      await engine.probe();
      final out = await ocrPdf(
        doc,
        Uint8List.fromList(bytes),
        engine,
        onProgress: (done, total) {
          if (mounted) setState(() => _status = 'OCR page $done/$total…');
        },
      );
      if (!mounted) return;
      setState(() {
        _doc = out;
        _page = 0;
        _error = out.warning;
        _status =
            'OCR done · ${out.pages.length} pages · '
            '${out.charCount} characters';
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read({required bool exportOnly, String format = 'wav'}) async {
    final voice = _voice;
    final text = _readText;
    if (voice == null || text.trim().isEmpty || _busy) return;
    if (!widget.ttsService.voiceInstalled(voice)) {
      setState(
        () => _error =
            'Voice "${voice.name}" is not downloaded yet — Models မှာ အရင် download ပါ။',
      );
      return;
    }
    final reading = const PronunciationEngine().convert(
      text,
      customDictionary: _dictionary.asMap,
    );
    setState(() {
      _busy = true;
      _error = null;
      _chunks = readerChunks(text);
      _chunkIndex = 0;
      _status = 'Synthesizing…';
    });
    try {
      final result = await widget.ttsService.synthesize(
        voice: voice,
        text: reading,
        speed: _speed,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _chunkIndex = done - 1;
              _status = 'Synthesizing $done/$total…';
            });
          }
        },
      );
      _lastWav = result.wavFile;
      if (exportOnly) {
        await _export(result.wavFile, format);
      } else {
        await player.play(DeviceFileSource(result.wavFile.path));
        if (mounted) {
          setState(
            () => _status =
                'Reading · ${(result.durationMs / 1000).toStringAsFixed(0)}s',
          );
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(File wav, String format) async {
    var file = wav;
    if (format == 'mp3') file = await widget.ttsService.convertWavToMp3(wav);
    final bytes = await file.readAsBytes();
    final path = await FilePicker.saveFile(
      dialogTitle: 'Export ${format.toUpperCase()}',
      fileName: 'mm-speech-reader.$format',
      type: FileType.custom,
      allowedExtensions: [format],
      bytes: bytes,
    );
    if (path != null && !Platform.isAndroid && !Platform.isIOS) {
      final f = File(path);
      if (!await f.exists() || await f.length() != bytes.length) {
        await f.writeAsBytes(bytes, flush: true);
      }
    }
    if (mounted && path != null) {
      setState(
        () => _status = '${format.toUpperCase()} exported · သိမ်းပြီးပြီ',
      );
    }
  }

  /// Voice switch behind a progress box (same as Speak).
  Future<void> _switchVoice(ModelPack v) async {
    if (_busy || _voice?.id == v.id) return;
    final installed = widget.ttsService.voiceInstalled(v);
    await showSwitchingProgress<void>(
      context,
      title: 'Switching voice · အသံပြောင်းနေသည်',
      subtitle:
          '${voiceShortName(v)} · ${installed ? 'Installed · တပ်ဆင်ပြီး' : 'Not downloaded · မဒေါင်းရသေး'}',
      icon: Icons.record_voice_over,
      task: () async {
        if (mounted) setState(() => _voice = v);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final doc = _doc;
    final voices = widget.ttsService.voices;
    return Scaffold(
      appBar: AppBar(title: const Text('Reader · စာအုပ်ဖတ်')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _import,
                      icon: const Icon(Icons.upload_file),
                      label: const Text('Import PDF / EPUB / TXT'),
                    ),
                    if (doc != null && doc.needsOcr)
                      FilledButton.icon(
                        onPressed: _busy ? null : _runOcr,
                        icon: const Icon(Icons.document_scanner),
                        label: const Text('Run OCR · OCR ဖတ်ပါ'),
                      ),
                    if (doc != null)
                      OutlinedButton.icon(
                        onPressed: _saveBookmark,
                        icon: const Icon(Icons.bookmark_add_outlined),
                        label: const Text('Bookmark'),
                      ),
                  ],
                ),
                if (_status != null) ...[
                  const SizedBox(height: 8),
                  Text(_status!),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(_error!),
                    ),
                  ),
                ],
                if (doc == null) ...[
                  const SizedBox(height: 24),
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'PDF, EPUB or TXT ဖွင့်ပြီး မြန်မာအသံနဲ့ ဖတ်ပြနိုင်သည်။\n'
                        'Text-based PDF works offline. Scanned PDF: '
                        'tap Run OCR (Tesseract mya+eng where '
                        'installed; JPEG-page PDFs need no renderer).',
                      ),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left),
                        tooltip: 'Previous page',
                        onPressed: _page > 0
                            ? () => setState(() => _page--)
                            : null,
                      ),
                      Text('Page ${_page + 1} / ${doc.pages.length}'),
                      IconButton(
                        icon: const Icon(Icons.chevron_right),
                        tooltip: 'Next page',
                        onPressed: _page + 1 < doc.pages.length
                            ? () => setState(() => _page++)
                            : null,
                      ),
                      FilterChip(
                        label: Text(
                          _selectedPages.contains(_page)
                              ? 'Page selected'
                              : 'Select page',
                        ),
                        selected: _selectedPages.contains(_page),
                        onSelected: (v) => setState(() {
                          if (v) {
                            _selectedPages.add(_page);
                          } else {
                            _selectedPages.remove(_page);
                          }
                        }),
                      ),
                      if (_selectedPages.isNotEmpty)
                        Chip(
                          label: Text(
                            '${_selectedPages.length} pages selected',
                          ),
                          onDeleted: () =>
                              setState(() => _selectedPages.clear()),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Voice (original ChoiceChips) + speed
                  Text('Voice · အသံ', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  VoiceSelector(
                    compactChips: true,
                    voices: voices,
                    selectedId: _voice?.id,
                    installedOf: widget.ttsService.voiceInstalled,
                    enabled: !_busy,
                    onSelect: _switchVoice,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('Speed'),
                      Expanded(
                        child: Slider(
                          value: _speed,
                          min: 0.5,
                          max: 2.0,
                          divisions: 15,
                          label: '${_speed.toStringAsFixed(1)}×',
                          onChanged: (v) => setState(() => _speed = v),
                        ),
                      ),
                      Text('${_speed.toStringAsFixed(1)}×'),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy || doc.needsOcr
                            ? null
                            : () => _read(exportOnly: false),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(
                          _selection.trim().isNotEmpty
                              ? 'Read selection'
                              : _selectedPages.isNotEmpty
                              ? 'Read selected pages'
                              : 'Read page',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _playing
                            ? () => player.pause()
                            : _paused
                            ? () => player.resume()
                            : null,
                        icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                        label: Text(_playing ? 'Pause' : 'Resume'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || doc.needsOcr
                            ? null
                            : () => _read(exportOnly: true, format: 'wav'),
                        icon: const Icon(Icons.audio_file),
                        label: const Text('Export WAV'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || doc.needsOcr
                            ? null
                            : () => _read(exportOnly: true, format: 'mp3'),
                        icon: const Icon(Icons.music_note),
                        label: const Text('Export MP3'),
                      ),
                      if (_busy)
                        OutlinedButton.icon(
                          onPressed: () => widget.ttsService.cancel(),
                          icon: const Icon(Icons.stop),
                          label: const Text('Cancel'),
                        ),
                    ],
                  ),
                  if (_lastWav != null && !_busy)
                    Text(
                      'Last audio ready · WAV/MP3 export uses the same text',
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 12),
                  if (_chunks.isNotEmpty) ...[
                    Text('Now reading', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < _chunks.length; i++)
                          Chip(
                            label: Text(
                              _chunks[i].length > 60
                                  ? '${_chunks[i].substring(0, 60)}…'
                                  : _chunks[i],
                            ),
                            backgroundColor: i == _chunkIndex
                                ? theme.colorScheme.primaryContainer
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: doc.pages.isEmpty
                          ? const Text('No pages extracted.')
                          : SelectableText(
                              doc.pages[_page].text.isEmpty
                                  ? '(no text on this page)'
                                  : doc.pages[_page].text,
                              onSelectionChanged: (selection, _) {
                                final text = doc.pages[_page].text;
                                if (selection.start >= 0 &&
                                    selection.end > selection.start &&
                                    selection.end <= text.length) {
                                  setState(
                                    () => _selection = text.substring(
                                      selection.start,
                                      selection.end,
                                    ),
                                  );
                                }
                              },
                            ),
                    ),
                  ),
                  if (_selection.trim().isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.clear),
                        label: const Text('Clear selection'),
                        onPressed: () => setState(() => _selection = ''),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
