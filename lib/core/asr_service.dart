/// App-facing ASR service: resolves installed model pack paths and
/// calls the Rust engine through the bridge. Every failure is a real
/// error string for the UI — nothing here fabricates a transcript.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import '../src/rust/api.dart' as rust_api;
import 'history_store.dart';
import 'model_catalog.dart';
import 'model_manager.dart';
import 'rust_bridge.dart';

class AsrResult {
  const AsrResult({
    required this.text,
    required this.segments,
    required this.durationMs,
    this.language = 'my',
  });

  final String text;
  final List<HistorySegment> segments;
  final int durationMs;

  /// Language code of the transcript (`my` for freecoco Burmese;
  /// en/zh/ja/ko/th/other for Whisper other-language).
  final String language;
}

/// Source-language choices for Transcribe. `my` runs freecoco;
/// the rest run Whisper-base; `auto` lets Whisper detect.
const List<(String, String)> transcribeLanguages = [
  ('my', 'Myanmar · မြန်မာ'),
  ('en', 'English'),
  ('zh', '中文 Chinese'),
  ('ja', '日本語 Japanese'),
  ('ko', '한국어 Korean'),
  ('th', 'ไทย Thai'),
  ('auto', 'Auto-detect · အလိုအလျောက်'),
];

class AsrService {
  AsrService({required this.modelManager, required this.appDir});

  final ModelManager modelManager;

  /// App support directory (absolute) — FFmpeg bundled-build lookup.
  final Directory appDir;

  ModelPack get _modelPack =>
      modelManager.catalog.firstWhere((p) => p.id == 'freecoco-asr-fp16');
  ModelPack get _vocabPack =>
      modelManager.catalog.firstWhere((p) => p.id == 'freecoco-vocab');

  /// Both packs installed on disk (exact catalogued sizes).
  bool get modelInstalled =>
      modelManager.stateOf(_modelPack) == ModelState.installed &&
      modelManager.stateOf(_vocabPack) == ModelState.installed;

  /// Packs that still need downloading (empty when ready).
  List<ModelPack> get missingPacks => [
    for (final pack in [_modelPack, _vocabPack])
      if (modelManager.stateOf(pack) != ModelState.installed) pack,
  ];

  String get _modelPath => modelManager.fileFor(_modelPack).path;
  String get _vocabPath => modelManager.fileFor(_vocabPack).path;

  void _requireReady() {
    if (!rustCoreReady) {
      throw StateError(
        'Rust core is not loaded, so the ASR engine cannot run. '
        'Init error: ${rustCoreError ?? 'unknown'}',
      );
    }
    if (!modelInstalled) {
      throw StateError(
        'Burmese speech model is not installed yet. '
        'Download it in Models first.',
      );
    }
  }

  AsrResult _convert(rust_api.BridgeTranscript t) => AsrResult(
    text: t.text,
    segments: t.segments
        .map(
          (s) =>
              HistorySegment(startMs: s.startMs, endMs: s.endMs, text: s.text),
        )
        .toList(),
    durationMs: t.durationMs,
  );

  /// Transcribe mono samples (Dictate). Any sample rate; Rust
  /// resamples to 16 kHz and VAD-chunks at ≤10 s.
  Future<AsrResult> transcribeSamples(
    List<double> samples,
    int sampleRate,
  ) async {
    _requireReady();
    final t = await rust_api.transcribeSamples(
      modelPath: _modelPath,
      vocabPath: _vocabPath,
      samples: samples,
      sampleRate: sampleRate,
    );
    return _convert(t);
  }

  /// Transcribe a WAV file directly (no FFmpeg needed).
  Future<AsrResult> transcribeWavFile(String wavPath) async {
    _requireReady();
    final t = await rust_api.transcribeWavFile(
      modelPath: _modelPath,
      vocabPath: _vocabPath,
      wavPath: wavPath,
    );
    return _convert(t);
  }

  // ---- Whisper other-language packs ----

  List<ModelPack> get whisperPacks => [
    for (final id in [
      'whisper-base-encoder',
      'whisper-base-decoder',
      'whisper-vocab',
    ])
      modelManager.catalog.firstWhere((p) => p.id == id),
  ];

  bool get whisperInstalled => whisperPacks.every(
    (p) => modelManager.stateOf(p) == ModelState.installed,
  );

  List<ModelPack> get whisperMissingPacks => [
    for (final pack in whisperPacks)
      if (modelManager.stateOf(pack) != ModelState.installed) pack,
  ];

  /// Total download size of the Whisper packs (77.9 MB).
  int get whisperTotalSizeBytes =>
      whisperPacks.fold(0, (sum, p) => sum + p.sizeBytes);

  String _whisperPath(String id) =>
      modelManager.fileFor(whisperPacks.firstWhere((p) => p.id == id)).path;

  /// Transcribe a WAV file in another language (`language`:
  /// en/zh/ja/ko/th/auto) with Whisper-base int8.
  Future<AsrResult> transcribeWhisperWavFile(
    String wavPath,
    String language,
  ) async {
    if (!rustCoreReady) {
      throw StateError(
        'Rust core is not loaded, so the ASR engine cannot run. '
        'Init error: ${rustCoreError ?? 'unknown'}',
      );
    }
    if (!whisperInstalled) {
      throw StateError(
        'Other-language speech model is not installed yet. '
        'Download it in Models first.',
      );
    }
    final t = await rust_api.transcribeWhisperWavFile(
      encoderPath: _whisperPath('whisper-base-encoder'),
      decoderPath: _whisperPath('whisper-base-decoder'),
      vocabPath: _whisperPath('whisper-vocab'),
      wavPath: wavPath,
      language: language,
    );
    return AsrResult(
      text: t.text,
      segments: t.segments
          .map(
            (s) => HistorySegment(
              startMs: s.startMs,
              endMs: s.endMs,
              text: s.text,
            ),
          )
          .toList(),
      durationMs: t.durationMs,
      language: t.language,
    );
  }

  /// Absolute FFmpeg path, or empty when none is available.
  Future<String> ffmpegPath() async {
    if (!rustCoreReady) return '';
    return rust_api.ffmpegPath(appDir: appDir.path);
  }

  /// Extract audio from a compressed audio/video file to WAV via
  /// FFmpeg. Throws with FFmpeg's own error tail on failure.
  Future<void> extractAudio(
    String ffmpeg,
    String inputPath,
    String outputWavPath,
  ) => rust_api.extractAudio(
    ffmpeg: ffmpeg,
    inputPath: inputPath,
    outputWavPath: outputWavPath,
  );

  /// Directory holding the bundled Burmese subtitle font, extracted
  /// from assets on first use. libass needs a real file path; many
  /// devices have no Burmese font and would render boxes.
  Future<String> subtitleFontsDir() async {
    final dir = Directory('${appDir.path}/fonts');
    final font = File('${dir.path}/NotoSansMyanmar-Regular.ttf');
    if (!await font.exists() || await font.length() == 0) {
      await dir.create(recursive: true);
      final data = await rootBundle.load(
        'assets/fonts/NotoSansMyanmar-Regular.ttf',
      );
      await font.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    return dir.path;
  }

  /// Burn an SRT file into a video. Returns the encoder used.
  Future<String> burnInSubtitles(
    String ffmpeg,
    String inputVideo,
    String srtPath,
    String outputVideo,
  ) async {
    String fontsDir;
    try {
      fontsDir = await subtitleFontsDir();
    } catch (_) {
      fontsDir = ''; // device fonts; burn-in still attempted honestly
    }
    return rust_api.burnInSubtitles(
      ffmpeg: ffmpeg,
      inputVideo: inputVideo,
      srtPath: srtPath,
      outputVideo: outputVideo,
      fontsDir: fontsDir,
    );
  }

  /// Two-level FFmpeg filter-path escaping, identical to the Rust
  /// core (Windows `C:/…` fontsdir broke single-level escaping).
  static String escapeFilterPath(String path) {
    final normalized = path.replaceAll(r'\', '/');
    String escape(String input, String chars) {
      final buf = StringBuffer();
      for (final c in input.split('')) {
        if (chars.contains(c)) buf.write(r'\');
        buf.write(c);
      }
      return buf.toString();
    }

    return escape(escape(normalized, r"\'':"), r"\'':,;[]");
  }

  /// Styled burn-in run as a Dart process so the UI gets real
  /// progress (FFmpeg `time=` lines) and cancel (kill). Tries
  /// libx264 → libopenh264 → mpeg4 like the Rust path.
  /// [durationMs] 0 = unknown (indeterminate progress).
  Future<String> burnInStyled({
    required String ffmpeg,
    required String inputVideo,
    required String srtPath,
    required String outputVideo,
    required String forceStyle,
    int durationMs = 0,
    void Function(double? progress)? onProgress,
    BurnInCancel? cancel,
  }) async {
    String fontsDir;
    try {
      fontsDir = await subtitleFontsDir();
    } catch (_) {
      fontsDir = '';
    }
    final srtFile = File(srtPath);
    final srtName = srtPath.split(Platform.pathSeparator).last;
    final filter = fontsDir.isEmpty
        ? 'subtitles=${escapeFilterPath(srtName)}'
              ":force_style='$forceStyle'"
        : 'subtitles=${escapeFilterPath(srtName)}'
              ':fontsdir=${escapeFilterPath(fontsDir)}'
              ":force_style='$forceStyle'";
    var lastError = '';
    for (final encoder in ['libx264', 'libopenh264', 'mpeg4']) {
      if (cancel?.cancelled ?? false) throw StateError('Export cancelled');
      final args = [
        '-hide_banner',
        '-nostdin',
        '-y',
        '-i',
        File(inputVideo).absolute.path,
        '-vf',
        filter,
        '-c:v',
        encoder,
        if (encoder == 'libopenh264') ...['-b:v', '2M'],
        '-c:a',
        'aac',
        '-movflags',
        '+faststart',
        File(outputVideo).absolute.path,
      ];
      final process = await Process.start(
        ffmpeg,
        args,
        workingDirectory: srtFile.parent.path,
      );
      cancel?._attach(process);
      final tail = <String>[];
      final sub = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            tail.add(line);
            if (tail.length > 8) tail.removeAt(0);
            final match = RegExp(
              r'time=(\d+):(\d+):(\d+(?:\.\d+)?)',
            ).firstMatch(line);
            if (match != null && onProgress != null) {
              if (durationMs > 0) {
                final doneMs =
                    ((int.parse(match.group(1)!) * 3600 +
                                int.parse(match.group(2)!) * 60 +
                                double.parse(match.group(3)!)) *
                            1000)
                        .round();
                onProgress((doneMs / durationMs).clamp(0, 1));
              } else {
                onProgress(null);
              }
            }
          });
      final code = await process.exitCode;
      await sub.cancel();
      if (cancel?.cancelled ?? false) throw StateError('Export cancelled');
      if (code == 0 && await File(outputVideo).exists()) return encoder;
      lastError = 'FFmpeg ($encoder) exit $code: ${tail.join(' | ')}';
    }
    throw StateError('subtitle burn-in failed: $lastError');
  }

  Future<String> makeSrt(List<HistorySegment> segments) =>
      rust_api.makeSrt(cues: _cues(segments));

  Future<String> makeVtt(List<HistorySegment> segments) =>
      rust_api.makeVtt(cues: _cues(segments));

  List<rust_api.BridgeSrtCue> _cues(List<HistorySegment> segments) => segments
      .map(
        (s) => rust_api.BridgeSrtCue(
          startMs: s.startMs,
          endMs: s.endMs,
          text: s.text,
        ),
      )
      .toList();
}

/// Cancel handle for [AsrService.burnInStyled].
class BurnInCancel {
  bool _cancelled = false;
  Process? _process;

  bool get cancelled => _cancelled;

  void _attach(Process process) {
    _process = process;
    if (_cancelled) process.kill();
  }

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }
}

/// Shared "model not installed" panel data for Dictate/Transcribe.
bool isWavPath(String path) => path.toLowerCase().endsWith('.wav');

const List<String> audioExtensions = [
  'wav',
  'mp3',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'flac',
  'wma',
];
const List<String> videoExtensions = ['mp4', 'mov', 'mkv', 'webm', 'avi'];

bool isVideoPath(String path) {
  final lower = path.toLowerCase();
  return videoExtensions.any((e) => lower.endsWith('.$e'));
}
