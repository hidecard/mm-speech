/// Transcribe: audio/video file → Burmese text + SRT/VTT subtitles,
/// optional subtitle burn-in for video. WAV decodes natively in the
/// Rust core; compressed formats extract through FFmpeg when one is
/// available (located, not yet bundled — the UI says so honestly).
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/asr_service.dart';
import '../core/history_store.dart';
import '../core/model_manager.dart';
import 'asr_widgets.dart';

class TranscribeScreen extends StatefulWidget {
  const TranscribeScreen({
    super.key,
    required this.asrService,
    required this.modelManager,
    required this.historyStore,
  });

  final AsrService asrService;
  final ModelManager modelManager;
  final HistoryStore historyStore;

  @override
  State<TranscribeScreen> createState() => _TranscribeScreenState();
}

class _TranscribeScreenState extends State<TranscribeScreen> {
  final TextEditingController _textController = TextEditingController();
  String? _filePath;
  String? _ffmpeg;
  bool _busy = false;
  String _status = '';
  String? _error;
  AsrResult? _result;

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
    widget.asrService.ffmpegPath().then((path) {
      if (mounted) setState(() => _ffmpeg = path);
    });
  }

  @override
  void dispose() {
    _textController.dispose();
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
      _error = null;
      _status = '';
      _textController.clear();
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
      if (isWavPath(path)) {
        setState(() => _status = 'Transcribing (offline, on-device)…');
        result = await widget.asrService.transcribeWavFile(path);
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
          result = await widget.asrService.transcribeWavFile(wavPath);
        } finally {
          try {
            await File(wavPath).delete();
          } catch (_) {}
        }
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _textController.text = result.text;
        _status = result.text.isEmpty
            ? 'No speech recognized in this file.'
            : 'Done · ${result.segments.length} segments · '
                  '${formatMs(result.durationMs)} audio';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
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
        default:
          return;
      }
      if (content.trim().isEmpty) {
        throw StateError('Nothing to export yet.');
      }
      final saved = await exportTextFile(
        dialogTitle: 'Export ${kind.toUpperCase()}',
        fileName: '$base.$kind',
        content: content,
        extensions: [kind],
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Saved $saved')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Export failed: $e');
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
      final srt = await widget.asrService.makeSrt(_segments);
      if (srt.trim().isEmpty) throw StateError('No subtitles to burn in.');
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final srtPath = '${tmp.path}/mm_speech_$stamp.srt';
      await File(srtPath).writeAsString(srt, flush: true);
      final base = _fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
      final outputPath = await FilePicker.saveFile(
        dialogTitle: 'Save video with burned subtitles',
        fileName: '${base}_subtitled.mp4',
        type: FileType.custom,
        allowedExtensions: ['mp4'],
      );
      if (outputPath == null) {
        setState(() => _status = '');
        return;
      }
      final encoder = await widget.asrService.burnInSubtitles(
        ffmpeg,
        path,
        srtPath,
        outputPath,
      );
      if (mounted) {
        setState(
          () => _status = 'Burned-in video saved ($encoder): $outputPath',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Burn-in failed: $e';
          _status = '';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveHistory() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    await widget.historyStore.add(
      kind: 'transcribe',
      title: _fileName.isEmpty ? 'Transcription' : _fileName,
      text: text,
      segments: _segments,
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
    return Scaffold(
      appBar: AppBar(title: const Text('Transcribe · စာနှင့် subtitle ထုတ်')),
      body: SafeArea(
        child: !widget.asrService.modelInstalled
            ? ModelGatePanel(
                asrService: widget.asrService,
                modelManager: widget.modelManager,
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    'Pick an audio or video file. WAV works everywhere; '
                    'other formats extract audio with FFmpeg'
                    '${_ffmpeg == null
                        ? ''
                        : _ffmpeg!.isEmpty
                        ? ' (none found on this device yet)'
                        : ' (found)'}.',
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
                  if (_busy) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                  ],
                  if (_status.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(_status),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    controller: _textController,
                    minLines: 6,
                    maxLines: 14,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'Transcript ဒီမှာ ထွက်လာမယ်…',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TranscriptActions(
                    text: _textController.text,
                    onSaveHistory: _saveHistory,
                    extraActions: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.description),
                        label: const Text('TXT'),
                        onPressed: _result == null
                            ? null
                            : () => _export('txt'),
                      ),
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.subtitles),
                        label: const Text('SRT'),
                        onPressed: _segments.isEmpty
                            ? null
                            : () => _export('srt'),
                      ),
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.closed_caption),
                        label: const Text('VTT'),
                        onPressed: _segments.isEmpty
                            ? null
                            : () => _export('vtt'),
                      ),
                      if (isVideo)
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.movie_creation),
                          label: const Text('Burn subtitles into video'),
                          onPressed: (_segments.isEmpty || _busy)
                              ? null
                              : _burnIn,
                        ),
                    ],
                  ),
                  if (_segments.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Segments · အပိုင်းများ',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    SegmentList(segments: _segments),
                  ],
                ],
              ),
      ),
    );
  }
}
