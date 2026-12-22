/// Transcribe: audio/video file → text + SRT/VTT subtitles, optional
/// subtitle burn-in for video. Myanmar audio runs freecoco; other
/// languages (en/zh/ja/ko/th/auto) run Whisper base/small and can then be
/// translated into Myanmar with SMaLL-100 (gist-level, labelled).
/// WAV decodes natively in the Rust core; compressed formats extract
/// through FFmpeg when one is available.
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import '../core/translate_service.dart';
import 'asr_widgets.dart';
import 'subtitle_studio_screen.dart';
import '../core/friendly_error.dart';
import '../core/platform_tools.dart';

class TranscribeScreen extends StatefulWidget {
  const TranscribeScreen({
    super.key,
    required this.asrService,
    required this.translateService,
    required this.modelManager,
    required this.historyStore,
  });

  final AsrService asrService;
  final TranslateService translateService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  @override
  State<TranscribeScreen> createState() => _TranscribeScreenState();
}

class _TranscribeScreenState extends State<TranscribeScreen> {
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _myanmarController = TextEditingController();
  String _language = 'my';
  WhisperModel _whisperModel = WhisperModel.base;
  String? _filePath;
  String? _ffmpeg;
  bool _busy = false;
  String _status = '';
  String? _error;
  AsrResult? _result;
  List<HistorySegment>? _myanmarSegments;
  bool _translating = false;
  final _findController = TextEditingController();
  final _replaceController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
    _myanmarController.addListener(() {
      if (mounted) setState(() {});
    });
    widget.modelManager.addListener(_onModelsChanged);
    widget.asrService.ffmpegPath().then((path) {
      if (mounted) setState(() => _ffmpeg = path);
    });
    widget.asrService.loadWhisperModel().then((model) {
      if (mounted) setState(() => _whisperModel = model);
    });
  }

  void _onModelsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.modelManager.removeListener(_onModelsChanged);
    _textController.dispose();
    _myanmarController.dispose();
    super.dispose();
  }

  String get _fileName => _filePath?.split(Platform.pathSeparator).last ?? '';

  Future<void> _pickFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [...audioExtensions, ...videoExtensions],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    setState(() {
      _filePath = path;
      _result = null;
      _myanmarSegments = null;
      _error = null;
      _status = '';
      _textController.clear();
      _myanmarController.clear();
    });
  }

  Future<void> _transcribe() async {
    final path = _filePath;
    if (path == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Preparing…';
    });
    try {
      final AsrResult result;
      Future<AsrResult> runEngine(String wavPath) => _language == 'my'
          ? widget.asrService.transcribeWavFile(wavPath)
          : widget.asrService.transcribeWhisperWavFile(
              wavPath,
              _language,
              model: _whisperModel,
            );
      if (isWavPath(path)) {
        setState(() => _status = 'Transcribing (offline, on-device)…');
        result = await runEngine(path);
      } else {
        final ffmpeg = _ffmpeg ?? await widget.asrService.ffmpegPath();
        if (ffmpeg.isEmpty) {
          throw StateError(
            'This format needs FFmpeg to extract audio, and no FFmpeg '
            'was found on this device yet (bundling is in progress). '
            'WAV files transcribe without FFmpeg.',
          );
        }
        final tmp = await getTemporaryDirectory();
        final wavPath =
            '${tmp.path}/mm_speech_extract_${DateTime.now().millisecondsSinceEpoch}.wav';
        setState(() => _status = 'Extracting audio with FFmpeg…');
        await widget.asrService.extractAudio(ffmpeg, path, wavPath);
        setState(() => _status = 'Transcribing (offline, on-device)…');
        try {
          result = await runEngine(wavPath);
        } finally {
          try {
            await File(wavPath).delete();
          } catch (_) {}
        }
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _myanmarSegments = null;
        _myanmarController.clear();
        _textController.text = result.text;
        _status = result.text.isEmpty
            ? 'No speech recognized in this file.'
            : 'Done · ${result.segments.length} segments · '
                  '${formatMs(result.durationMs)} audio'
                  '${_language == 'auto' ? ' · language: ${result.language}' : ''}';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Segments with the user's edited text applied to the joined
  /// transcript; per-segment text stays as recognized (subtitle
  /// timing must not drift). TXT export uses the edited text.
  List<HistorySegment> get _segments => _result?.segments ?? const [];

  List<HistorySegment> get _myanmarSegs => _myanmarSegments ?? const [];

  bool get _canTranslate =>
      _result != null &&
      _result!.language != 'my' &&
      _segments.isNotEmpty &&
      !_busy &&
      !_translating;

  Future<void> _translate() async {
    if (!_canTranslate) return;
    setState(() {
      _translating = true;
      _error = null;
      _status = 'Translating to Myanmar (offline)…';
    });
    try {
      final translated = await widget.translateService.translateSegments(
        _segments,
        onProgress: (done, total) {
          if (mounted) {
            setState(
              () => _status = 'Translating to Myanmar… $done/$total segments',
            );
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _myanmarSegments = translated;
        _myanmarController.text = translated
            .map((s) => s.text.trim())
            .where((t) => t.isNotEmpty)
            .join(' ');
        _status = 'Myanmar translation done (gist-level — check names/numbers)';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Translation failed: ${friendlyError(e)}';
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _export(String kind) async {
    final base = _fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    try {
      final String content;
      switch (kind) {
        case 'txt':
          content = _textController.text;
        case 'srt':
          content = await widget.asrService.makeSrt(_segments);
        case 'vtt':
          content = await widget.asrService.makeVtt(_segments);
        case 'txt-my':
          content = _myanmarController.text;
        case 'srt-my':
          content = await widget.asrService.makeSrt(_myanmarSegs);
        case 'vtt-my':
          content = await widget.asrService.makeVtt(_myanmarSegs);
        default:
          return;
      }
      if (content.trim().isEmpty) {
        throw StateError('Nothing to export yet.');
      }
      final ext = kind.split('-').first;
      final saved = await exportTextFile(
        dialogTitle: 'Export ${kind.toUpperCase()}',
        fileName: kind.endsWith('-my') ? '$base.my.$ext' : '$base.$ext',
        content: content,
        extensions: [ext],
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved $saved')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Export failed: ${friendlyError(e)}');
      }
    }
  }

  Future<void> _burnIn() async {
    final path = _filePath;
    if (path == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Burning subtitles into video…';
    });
    try {
      final ffmpeg = _ffmpeg ?? await widget.asrService.ffmpegPath();
      if (ffmpeg.isEmpty) {
        throw StateError(
          'Subtitle burn-in needs FFmpeg, and none was found on this '
          'device yet (bundling is in progress). SRT/VTT export works '
          'without it.',
        );
      }
      final burnSegments = _myanmarSegs.isNotEmpty ? _myanmarSegs : _segments;
      final srt = await widget.asrService.makeSrt(burnSegments);
      if (srt.trim().isEmpty) throw StateError('No subtitles to burn in.');
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final srtPath = '${tmp.path}/mm_speech_$stamp.srt';
      await File(srtPath).writeAsString(srt, flush: true);
      final base = _fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
      // Android saveFile needs bytes: burn to temp, then save bytes.
      final outputPath = '${tmp.path}/mm_speech_${stamp}_subtitled.mp4';
      final encoder = await widget.asrService.burnInSubtitles(
        ffmpeg,
        path,
        srtPath,
        outputPath,
      );
      final saved = await exportBytesFile(
        dialogTitle: 'Save video with burned subtitles',
        fileName: '${base}_subtitled.mp4',
        bytes: await File(outputPath).readAsBytes(),
        extensions: const ['mp4'],
      );
      if (mounted) {
        setState(
          () => _status = saved == null
              ? ''
              : 'Burned-in video saved ($encoder): $saved',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Burn-in failed: ${friendlyError(e)}';
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveHistory() async {
    final myanmar = _myanmarController.text.trim();
    final text = myanmar.isNotEmpty ? myanmar : _textController.text.trim();
    if (text.isEmpty) return;
    await widget.historyStore.add(
      kind: 'transcribe',
      title: _fileName.isEmpty ? 'Transcription' : _fileName,
      text: text,
      segments: _myanmarSegs.isNotEmpty ? _myanmarSegs : _segments,
      durationMs: _result?.durationMs ?? 0,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved to history')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isVideo = _filePath != null && isVideoPath(_filePath!);
    final isMyanmar = _language == 'my';
    final engineReady = isMyanmar
        ? widget.asrService.modelInstalled
        : widget.asrService.whisperInstalledFor(_whisperModel);
    return Scaffold(
      appBar: AppBar(title: const Text('Transcribe · စာနှင့် subtitle ထုတ်')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Source language · မူရင်းဘာသာ',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (code, label) in transcribeLanguages)
                  ChoiceChip(
                    label: Text(label),
                    selected: _language == code,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _language = code),
                  ),
              ],
            ),
            if (!isMyanmar) ...[
              const SizedBox(height: 16),
              WhisperModelPicker(
                value: _whisperModel,
                enabled: !_busy,
                onChanged: (model) {
                  if (model == _whisperModel) return;
                  showSwitchingProgress<void>(
                    context,
                    title: 'Switching model · မော်ဒယ်ပြောင်းနေသည်',
                    subtitle: 'Whisper ${model.label}',
                    icon: Icons.model_training_outlined,
                    task: () async {
                      if (mounted) {
                        setState(() => _whisperModel = model);
                      }
                      await widget.asrService.saveWhisperModel(model);
                    },
                  );
                },
              ),
            ],
            const SizedBox(height: 16),
            if (!engineReady && isMyanmar)
              ModelGatePanel(
                asrService: widget.asrService,
                modelManager: widget.modelManager,
              )
            else if (!engineReady)
              PackGatePanel(
                title: 'Other-language model not installed',
                body:
                    'English/Chinese/Japanese/Korean/Thai transcription '
                    'runs Whisper ${_whisperModel.label} on this device '
                    '(${(widget.asrService.whisperMissingSizeBytesFor(_whisperModel) / (1000 * 1000)).toStringAsFixed(1)} MB '
                    'still to download, then fully offline).',
                packs: widget.asrService.whisperPacksFor(_whisperModel),
                modelManager: widget.modelManager,
              )
            else ...[
              Text(
                'Pick an audio or video file (mp3, mp4, …). WAV works '
                'everywhere; other formats extract audio with FFmpeg'
                '${_ffmpeg == null
                    ? ''
                    : _ffmpeg!.isEmpty
                    ? ' (none found on this device yet)'
                    : ' (found)'}.'
                '${isMyanmar ? '' : ' Then translate the result into Myanmar below.'}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Pick audio/video file'),
                    onPressed: _busy ? null : _pickFile,
                  ),
                  if (_filePath != null)
                    Chip(
                      avatar: Icon(
                        isVideo ? Icons.movie : Icons.audio_file,
                        size: 18,
                      ),
                      label: Text(_fileName),
                    ),
                  FilledButton.icon(
                    icon: const Icon(Icons.subtitles),
                    label: const Text('Transcribe · ထုတ်မယ်'),
                    onPressed: (_filePath == null || _busy)
                        ? null
                        : _transcribe,
                  ),
                ],
              ),
              if (_busy || _translating) ...[
                const SizedBox(height: 16),
                FriendlyLinearProgress(),
              ],
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_status),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _textController,
                minLines: 6,
                maxLines: 14,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: isMyanmar
                      ? 'Transcript · မြန်မာစာ'
                      : 'Original transcript · မူရင်းစာ',
                  hintText: 'Transcript ဒီမှာ ထွက်လာမယ်…',
                ),
              ),
              const SizedBox(height: 8),
              Text(confidenceLabel(null), style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 180,
                    child: TextField(
                      controller: _findController,
                      decoration: const InputDecoration(
                        labelText: 'Find in transcript',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: TextField(
                      controller: _replaceController,
                      decoration: const InputDecoration(
                        labelText: 'Replace with',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: _findController.text.isEmpty
                        ? null
                        : () {
                            final (text, count) = replaceInText(
                              _textController.text,
                              _findController.text,
                              _replaceController.text,
                            );
                            setState(() {
                              _textController.text = text;
                              _status = 'Replaced $count occurrence(s)';
                            });
                          },
                    child: Text(
                      'Replace all (${countOccurrences(_textController.text, _findController.text)})',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TranscriptActions(
                text: _textController.text,
                onSaveHistory: _saveHistory,
                extraActions: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.description),
                    label: const Text('TXT'),
                    onPressed: _result == null ? null : () => _export('txt'),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.subtitles),
                    label: const Text('SRT'),
                    onPressed: _segments.isEmpty ? null : () => _export('srt'),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.closed_caption),
                    label: const Text('VTT'),
                    onPressed: _segments.isEmpty ? null : () => _export('vtt'),
                  ),
                  if (isVideo)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.movie_creation),
                      label: Text(
                        _myanmarSegs.isNotEmpty
                            ? 'Burn Myanmar subtitles into video'
                            : 'Burn subtitles into video',
                      ),
                      onPressed: (_segments.isEmpty || _busy) ? null : _burnIn,
                    ),
                ],
              ),
              if (_result != null && _result!.language != 'my') ...[
                const SizedBox(height: 20),
                Text(
                  'Myanmar translation · မြန်မာဘာသာပြန်',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  'On-device SMaLL-100 translation — gist-level, check '
                  'names and numbers before publishing.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                if (!widget.translateService.modelInstalled)
                  PackGatePanel(
                    title: 'Translation model not installed',
                    body:
                        'Translating into Myanmar runs SMaLL-100 on this '
                        'device (${(widget.translateService.totalSizeBytes / (1000 * 1000)).toStringAsFixed(1)} MB '
                        'download, then fully offline).',
                    packs: widget.translateService.packs,
                    modelManager: widget.modelManager,
                  )
                else ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.translate),
                    label: const Text('Translate to Myanmar · မြန်မာပြန်မယ်'),
                    onPressed: _canTranslate ? _translate : null,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _myanmarController,
                    minLines: 6,
                    maxLines: 14,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Myanmar · မြန်မာစာ',
                      hintText: 'မြန်မာဘာသာပြန် ဒီမှာ ထွက်လာမယ်…',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TranscriptActions(
                    text: _myanmarController.text,
                    onSaveHistory: _saveHistory,
                    extraActions: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.description),
                        label: const Text('TXT (Myanmar)'),
                        onPressed: _myanmarSegs.isEmpty
                            ? null
                            : () => _export('txt-my'),
                      ),
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.subtitles),
                        label: const Text('SRT (Myanmar)'),
                        onPressed: _myanmarSegs.isEmpty
                            ? null
                            : () => _export('srt-my'),
                      ),
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.closed_caption),
                        label: const Text('VTT (Myanmar)'),
                        onPressed: _myanmarSegs.isEmpty
                            ? null
                            : () => _export('vtt-my'),
                      ),
                    ],
                  ),
                ],
              ],
              if (_segments.isNotEmpty) ...[
                const SizedBox(height: 20),
                FilledButton.icon(
                  icon: const Icon(Icons.movie_edit),
                  label: const Text('Open Subtitle Studio · subtitle ပြင်ရန်'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SubtitleStudioScreen(
                        asrService: widget.asrService,
                        historyStore: widget.historyStore,
                        initialSegments: _segments,
                        myanmarSegments: _myanmarSegs,
                        videoPath: isVideo ? _filePath : null,
                        title: _fileName.isEmpty
                            ? 'Subtitle Studio'
                            : _fileName,
                        durationMs: _result?.durationMs ?? 0,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Segments · အပိုင်းများ',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                SegmentList(
                  segments: _myanmarSegs.isNotEmpty ? _myanmarSegs : _segments,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
