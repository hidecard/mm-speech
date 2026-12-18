/// App-facing Speak service: Nara voice packs + chunked synthesis
/// through the Rust engine. Long text is split into sentence chunks
/// here so the UI gets real progress and cancel between chunks; the
/// per-chunk WAVs are concatenated as PCM16 (0.2 s gaps, matching the
/// engine). Nothing here fabricates audio.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../src/rust/api.dart' as rust_api;
import 'model_catalog.dart';
import 'model_manager.dart';
import 'rust_bridge.dart';

class TtsResult {
  const TtsResult({required this.wavFile, required this.durationMs});

  final File wavFile;
  final int durationMs;
}

/// Split [text] into <=[limit]-char sentence chunks (။ ! ? … newline,
/// then ၊ clauses) — mirrors the Rust frontend's split_speech so each
/// bridge call stays inside the model context.
List<String> splitSpeechChunks(String text, {int limit = 200}) {
  if (limit < 1) {
    throw ArgumentError.value(limit, 'limit', 'must be at least 1');
  }
  final units = <String>[];
  for (final sentence in _splitAfter(text, const ['။', '!', '?', '…', '\n'])) {
    for (final clause in _splitAfter(sentence, const ['၊'])) {
      var rest = clause.trim();
      while (rest.length > limit) {
        final head = rest.substring(0, limit);
        final cut = head.lastIndexOf(' ');
        var take = cut > 0 ? cut : limit;
        // Never split a surrogate pair (emoji) at the hard cut.
        if (take > 1) {
          final unit = rest.codeUnitAt(take - 1);
          if (unit >= 0xD800 && unit <= 0xDBFF) take--;
        }
        units.add(head.substring(0, take).trim());
        rest = rest.substring(take).trim();
      }
      if (rest.isNotEmpty) units.add(rest);
    }
  }
  final pieces = <String>[];
  var current = '';
  for (final unit in units) {
    if (current.isNotEmpty && current.length + 1 + unit.length > limit) {
      pieces.add(current);
      current = unit;
    } else {
      current = current.isEmpty ? unit : '$current $unit';
    }
  }
  if (current.isNotEmpty) pieces.add(current);
  return pieces;
}

List<String> _splitAfter(String text, List<String> delims) {
  final out = <String>[];
  final buf = StringBuffer();
  final chars = text.split('');
  for (var i = 0; i < chars.length; i++) {
    buf.write(chars[i]);
    if (delims.contains(chars[i])) {
      out.add(buf.toString());
      buf.clear();
      while (i + 1 < chars.length && chars[i + 1].trim().isEmpty) {
        i++;
      }
    }
  }
  if (buf.isNotEmpty) out.add(buf.toString());
  return out;
}

/// Extract PCM16 data bytes from a canonical WAV (data chunk scan).
Uint8List wavPcmData(Uint8List wav) {
  if (wav.length < 44) throw const FormatException('WAV too short');
  var offset = 12;
  while (offset + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(offset, offset + 4));
    final size = ByteData.sublistView(
      wav,
      offset + 4,
      offset + 8,
    ).getUint32(0, Endian.little);
    if (id == 'data') {
      if (size > wav.length - (offset + 8)) {
        throw const FormatException('WAV data chunk is truncated');
      }
      return Uint8List.sublistView(wav, offset + 8, offset + 8 + size);
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw const FormatException('WAV has no data chunk');
}

/// Wrap PCM16 mono samples in a canonical WAV header.
Uint8List wrapWavPcm16(Uint8List pcm, int sampleRate) {
  if (sampleRate < 1 || sampleRate > 384000) {
    throw ArgumentError.value(sampleRate, 'sampleRate', 'out of range');
  }
  final out = BytesBuilder();
  void ascii(String s) => out.add(s.codeUnits);
  void u32(int v) => out.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void u16(int v) => out.add(
    (ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List(),
  );
  ascii('RIFF');
  u32(36 + pcm.length);
  ascii('WAVE');
  ascii('fmt ');
  u32(16);
  u16(1); // PCM
  u16(1); // mono
  u32(sampleRate);
  u32(sampleRate * 2);
  u16(2);
  u16(16);
  ascii('data');
  u32(pcm.length);
  out.add(pcm);
  return out.toBytes();
}

/// Apply volume gain (0–1.5) to PCM16, clamped.
Uint8List applyVolumePcm16(Uint8List pcm, double volume) {
  if (!volume.isFinite || volume == 1.0) return pcm;
  final view = ByteData.sublistView(pcm);
  final out = Uint8List(pcm.length);
  final ov = ByteData.sublistView(out);
  for (var i = 0; i + 1 < pcm.length; i += 2) {
    final v = (view.getInt16(i, Endian.little) * volume).round().clamp(
      -32768,
      32767,
    );
    ov.setInt16(i, v, Endian.little);
  }
  return out;
}

/// Pitch shift by resampling (linear interpolation). Honest limit:
/// duration changes inversely with pitch (like tape speed) — the
/// Nara model has no pitch parameter, so this is DSP, not model pitch.
Uint8List pitchShiftPcm16(Uint8List pcm, double semitones) {
  if (!semitones.isFinite || semitones == 0 || pcm.length < 2) return pcm;
  // Clamp to +-2 octaves: an absurd value (corrupt project JSON)
  // must not request an astronomical output allocation.
  final ratio = math.pow(2, semitones.clamp(-24, 24) / 12).toDouble();
  final n = pcm.length ~/ 2;
  final outN = (n / ratio).floor();
  final view = ByteData.sublistView(pcm);
  final out = Uint8List(outN * 2);
  final ov = ByteData.sublistView(out);
  for (var i = 0; i < outN; i++) {
    final pos = i * ratio;
    final i0 = pos.floor().clamp(0, n - 1);
    final i1 = (i0 + 1).clamp(0, n - 1);
    final frac = pos - i0;
    final v =
        view.getInt16(i0 * 2, Endian.little) * (1 - frac) +
        view.getInt16(i1 * 2, Endian.little) * frac;
    ov.setInt16(i * 2, v.round().clamp(-32768, 32767), Endian.little);
  }
  return out;
}

class TtsSegmentResult {
  const TtsSegmentResult({
    required this.text,
    required this.wavFile,
    required this.durationMs,
  });
  final String text;
  final File wavFile;
  final int durationMs;
}

class TtsService {
  TtsService({required this.modelManager, required this.workDir});

  final ModelManager modelManager;

  /// App support directory — synthesized WAVs live under speak/.
  final Directory workDir;

  bool _cancelRequested = false;

  /// The four Nara voices, Shoon (default) first.
  List<ModelPack> get voices =>
      modelManager.catalog.where((p) => p.id.startsWith('nara-mini-')).toList();

  /// First downloaded voice, else first voice (Reader/Speak default
  /// must not pick an undownloaded voice when another is installed).
  ModelPack? get defaultVoice {
    for (final v in voices) {
      if (voiceInstalled(v)) return v;
    }
    return voices.isEmpty ? null : voices.first;
  }

  bool voiceInstalled(ModelPack voice) =>
      modelManager.stateOf(voice) == ModelState.installed;

  void cancel() => _cancelRequested = true;

  /// Delete speak outputs older than [maxAge] not referenced by a
  /// saved TTS project (v1.0 temp cleanup). Best-effort.
  Future<int> pruneOldOutputs({
    Duration maxAge = const Duration(days: 7),
  }) async {
    var deleted = 0;
    try {
      final referenced = <String>{};
      final proj = File('${workDir.path}/tts_projects.json');
      if (await proj.exists()) {
        final text = await proj.readAsString();
        for (final m in RegExp(r'[^"\s]+\.wav').allMatches(text)) {
          referenced.add(m.group(0)!);
        }
      }
      final cutoff = DateTime.now().subtract(maxAge);
      for (final dirPath in [
        '${workDir.path}/speak',
        '${workDir.path}/speak/segments',
      ]) {
        final dir = Directory(dirPath);
        if (!await dir.exists()) continue;
        await for (final e in dir.list()) {
          if (e is! File) continue;
          if (referenced.any((r) => e.path.endsWith(r) || r.endsWith(e.path))) {
            continue;
          }
          final stat = await e.stat();
          if (stat.modified.isBefore(cutoff)) {
            await e.delete();
            deleted++;
          }
        }
      }
    } catch (_) {}
    return deleted;
  }

  void _checkReady(ModelPack voice) {
    if (!rustCoreReady) {
      throw StateError(
        'Rust core is not loaded, so the TTS engine cannot run. '
        'Init error: ${rustCoreError ?? 'unknown'}',
      );
    }
    if (!voiceInstalled(voice)) {
      throw StateError(
        'Voice "${voice.name}" is not installed yet. Download it in Models first.',
      );
    }
  }

  /// Synthesize one segment; volume/pitch DSP applied to its PCM.
  Future<TtsSegmentResult> synthesizeSegment({
    required ModelPack voice,
    required String text,
    required double speed,
    double volume = 1.0,
    double pitchSemitones = 0,
  }) async {
    _checkReady(voice);
    final dir = Directory('${workDir.path}/speak/segments');
    await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final raw = File('${dir.path}/seg-$stamp.wav');
    final result = await rust_api.synthesizeToWav(
      packagePath: modelManager.fileFor(voice).path,
      text: text,
      speed: speed,
      outputWavPath: raw.path,
    );
    var pcm = wavPcmData(await raw.readAsBytes());
    pcm = applyVolumePcm16(pitchShiftPcm16(pcm, pitchSemitones), volume);
    await raw.writeAsBytes(wrapWavPcm16(pcm, result.sampleRate), flush: true);
    final ms = result.sampleRate > 0
        ? (pcm.length ~/ 2) * 1000 ~/ result.sampleRate
        : 0;
    return TtsSegmentResult(text: text, wavFile: raw, durationMs: ms);
  }

  /// Concatenate segment WAVs with [pauseMs] silence between them.
  Future<TtsResult> concatenateSegments(
    List<TtsSegmentResult> segments, {
    int pauseMs = 200,
  }) async {
    if (segments.isEmpty) throw StateError('No segments.');
    final dir = Directory('${workDir.path}/speak');
    await dir.create(recursive: true);
    final pcm = BytesBuilder();
    var totalMs = 0;
    const sampleRate = 24000;
    final pause = pauseMs.clamp(0, 10000);
    for (var i = 0; i < segments.length; i++) {
      if (i > 0 && pause > 0) {
        pcm.add(Uint8List(sampleRate * pause ~/ 1000 * 2));
        totalMs += pause;
      }
      pcm.add(wavPcmData(await segments[i].wavFile.readAsBytes()));
      totalMs += segments[i].durationMs;
    }
    final out = File(
      '${dir.path}/speak-${DateTime.now().millisecondsSinceEpoch}.wav',
    );
    await out.writeAsBytes(
      wrapWavPcm16(pcm.toBytes(), sampleRate),
      flush: true,
    );
    return TtsResult(wavFile: out, durationMs: totalMs);
  }

  /// Synthesize [text] (long text segmented automatically) with
  /// progress + cancel between segments.
  Future<TtsResult> synthesize({
    required ModelPack voice,
    required String text,
    required double speed,
    double volume = 1.0,
    int pauseMs = 200,
    double pitchSemitones = 0,
    void Function(int done, int total)? onProgress,
    void Function(List<TtsSegmentResult> segments)? onSegments,
  }) async {
    _checkReady(voice);
    final chunks = splitSpeechChunks(text);
    if (chunks.isEmpty) throw StateError('Text is empty.');
    _cancelRequested = false;
    final segments = <TtsSegmentResult>[];
    for (var i = 0; i < chunks.length; i++) {
      if (_cancelRequested) throw StateError('cancelled');
      segments.add(
        await synthesizeSegment(
          voice: voice,
          text: chunks[i],
          speed: speed,
          volume: volume,
          pitchSemitones: pitchSemitones,
        ),
      );
      onProgress?.call(i + 1, chunks.length);
    }
    if (_cancelRequested) throw StateError('cancelled');
    onSegments?.call(segments);
    return concatenateSegments(segments, pauseMs: pauseMs);
  }

  /// Convert WAV to MP3 with bundled/system FFmpeg (libmp3lame).
  /// Throws honest StateError when FFmpeg or the MP3 encoder is absent
  /// (e.g. minimal Android build) — WAV export always works.
  Future<File> convertWavToMp3(File wav) async {
    if (!rustCoreReady) throw StateError('Rust core is not loaded.');
    final ffmpeg = await rust_api.ffmpegPath(appDir: workDir.path);
    if (ffmpeg.isEmpty) {
      throw StateError(
        'FFmpeg not found on this device, so MP3 export is unavailable. '
        'Export WAV instead.',
      );
    }
    final out = File('${wav.path}.mp3');
    final r = await Process.run(ffmpeg, [
      '-y',
      '-i',
      wav.path,
      '-codec:a',
      'libmp3lame',
      '-q:a',
      '2',
      out.path,
    ]);
    if (r.exitCode != 0 || !await out.exists()) {
      throw StateError(
        'MP3 encoder (libmp3lame) not available in this FFmpeg build. '
        'Export WAV instead.',
      );
    }
    return out;
  }
}
