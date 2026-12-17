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
/// the rest run Whisper (base or small); `auto` lets Whisper detect.
const List<(String, String)> transcribeLanguages = [
  ('my', 'Myanmar · မြန်မာ'),
  ('en', 'English'),
  ('zh', '中文 Chinese'),
  ('ja', '日本語 Japanese'),
  ('ko', '한국어 Korean'),
  ('th', 'ไทย Thai'),
  ('auto', 'Auto-detect · အလိုအလျောက်'),
];

/// Whisper size choice for other-language transcription. Both sizes
/// share the `whisper-vocab` pack; small is a larger download and is
/// expected to be more accurate, but that gain and its phone
/// speed/RAM are not measured in Mm Speech yet (v0.11.0). Neither
/// size is used for Burmese.
enum WhisperModel {
  tiny(
    encoderId: 'whisper-tiny-encoder',
    decoderId: 'whisper-tiny-decoder',
    label: 'Tiny · fast',
    note:
        '41.9 MB total (40.8 MB new if vocab is installed) · '
        'fastest, lower accuracy than base; not measured yet',
  ),
  base(
    encoderId: 'whisper-base-encoder',
    decoderId: 'whisper-base-decoder',
    label: 'Base',
    note: '77.9 MB total · faster, lighter',
  ),
  small(
    encoderId: 'whisper-small-encoder',
    decoderId: 'whisper-small-decoder',
    label: 'Small · quality',
    note:
        '250.1 MB total (249.1 MB new if vocab is installed) · '
        'expected higher accuracy, not yet measured; phone '
        'speed/memory unverified',
  );

  const WhisperModel({
    required this.encoderId,
    required this.decoderId,
    required this.label,
    required this.note,
  });

  final String encoderId;
  final String decoderId;
  final String label;
  final String note;

  /// Pack ids this size needs, including the shared vocabulary.
  List<String> get packIds => [encoderId, decoderId, 'whisper-vocab'];

  static WhisperModel fromName(String? name) => switch (name) {
    'tiny' => WhisperModel.tiny,
    'small' => WhisperModel.small,
    _ => WhisperModel.base,
  };
}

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

  List<ModelPack> whisperPacksFor(WhisperModel model) => [
    for (final id in model.packIds)
      modelManager.catalog.firstWhere((p) => p.id == id),
  ];

  bool whisperInstalledFor(WhisperModel model) => whisperPacksFor(
    model,
  ).every((p) => modelManager.stateOf(p) == ModelState.installed);

  List<ModelPack> whisperMissingPacksFor(WhisperModel model) => [
    for (final pack in whisperPacksFor(model))
      if (modelManager.stateOf(pack) != ModelState.installed) pack,
  ];

  /// Total size of this size's packs including the shared vocab
  /// (tiny 41,880,815 B; base 77,931,213 B; small 250,113,589 B).
  int whisperTotalSizeBytesFor(WhisperModel model) =>
      whisperPacksFor(model).fold(0, (sum, p) => sum + p.sizeBytes);

  /// Bytes still to download for this size (0 when installed; the
  /// shared vocab counts only when it is not installed yet).
  int whisperMissingSizeBytesFor(WhisperModel model) =>
      whisperMissingPacksFor(model).fold(0, (sum, p) => sum + p.sizeBytes);

  // Base-size conveniences kept for existing callers.
  List<ModelPack> get whisperPacks => whisperPacksFor(WhisperModel.base);

  bool get whisperInstalled => whisperInstalledFor(WhisperModel.base);

  List<ModelPack> get whisperMissingPacks =>
      whisperMissingPacksFor(WhisperModel.base);

  int get whisperTotalSizeBytes => whisperTotalSizeBytesFor(WhisperModel.base);

  String _whisperPath(WhisperModel model, String id) => modelManager
      .fileFor(whisperPacksFor(model).firstWhere((p) => p.id == id))
      .path;

  // ---- Whisper size preference (persisted, shared by screens) ----

  File get _whisperPreferenceFile => File('${appDir.path}/whisper_model.json');

  Future<WhisperModel> loadWhisperModel() async {
    try {
      final file = _whisperPreferenceFile;
      if (!await file.exists()) return WhisperModel.base;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return WhisperModel.fromName(decoded['model'] as String?);
      }
    } catch (_) {
      // Corrupt preference reads as the default.
    }
    return WhisperModel.base;
  }

  Future<void> saveWhisperModel(WhisperModel model) async {
    try {
      await appDir.create(recursive: true);
      await _whisperPreferenceFile.writeAsString(
        jsonEncode({'model': model.name}),
        flush: true,
      );
    } catch (_) {
      // Best effort: the in-screen choice still applies.
    }
  }

  /// Transcribe a WAV file in another language (`language`:
  /// en/zh/ja/ko/th/auto) with the chosen Whisper size (int8).
  Future<AsrResult> transcribeWhisperWavFile(
    String wavPath,
    String language, {
    WhisperModel model = WhisperModel.base,
  }) async {
    if (!rustCoreReady) {
      throw StateError(
        'Rust core is not loaded, so the ASR engine cannot run. '
        'Init error: ${rustCoreError ?? 'unknown'}',
      );
    }
    if (!whisperInstalledFor(model)) {
      throw StateError(
        'Other-language speech model (Whisper ${model.label}) is not '
        'installed yet. Download it in Models first.',
      );
    }
    final t = await rust_api.transcribeWhisperWavFile(
      encoderPath: _whisperPath(model, model.encoderId),
      decoderPath: _whisperPath(model, model.decoderId),
      vocabPath: _whisperPath(model, 'whisper-vocab'),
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
    // Validate before spawning anything: ffmpeg runs with -y, so
    // output == input would destroy the source video, and a missing
    // ffmpeg/input must be an honest StateError, not a raw
    // ProcessException from Process.start.
    if (ffmpeg.isEmpty || !File(ffmpeg).existsSync()) {
      throw StateError(
        'FFmpeg not found on this device — subtitle burn-in needs '
        'the bundled/system FFmpeg.',
      );
    }
    if (!File(inputVideo).existsSync()) {
      throw StateError('Input video not found: $inputVideo');
    }
    if (!File(srtPath).existsSync()) {
      throw StateError('Subtitle file not found: $srtPath');
    }
    if (File(outputVideo).absolute.path == File(inputVideo).absolute.path) {
      throw StateError(
        'Output video must differ from the input video '
        '(export would overwrite the source).',
      );
    }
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
      final Process process;
      try {
        process = await Process.start(
          ffmpeg,
          args,
          workingDirectory: srtFile.parent.path,
        );
      } on ProcessException catch (e) {
        throw StateError('Cannot run FFmpeg ($ffmpeg): ${e.message}');
      }
      cancel?._attach(process);
      // Drain stdout so a chatty ffmpeg cannot deadlock on a full pipe.
      process.stdout.listen((_) {}, onError: (_) {});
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
