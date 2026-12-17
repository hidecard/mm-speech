/// Audio Tools service (v0.10.0): trim/merge/split/volume/speed/
/// silence-removal/normalize/convert via bundled/system FFmpeg in
/// the Rust core, plus waveform peaks. Encoder availability is
/// probed from the real binary — formats the build cannot encode
/// (e.g. MP3 on the minimal Android FFmpeg) are labelled, not hidden.
library;

import 'dart:io';
import 'dart:typed_data';

import '../src/rust/api.dart' as rust_api;
import 'asr_service.dart';
import 'rust_bridge.dart';

class AudioFormat {
  const AudioFormat(this.ext, this.label, this.encoders);
  final String ext;
  final String label;
  final List<String> encoders;
}

const List<AudioFormat> audioFormats = [
  AudioFormat('wav', 'WAV', ['pcm_s16le']),
  AudioFormat('mp3', 'MP3', ['libmp3lame']),
  AudioFormat('flac', 'FLAC', ['flac']),
  AudioFormat('ogg', 'OGG Vorbis', ['libvorbis', 'vorbis']),
  AudioFormat('m4a', 'M4A (AAC)', ['aac']),
];

/// True when [available] contains an encoder for [format].
bool formatAvailable(AudioFormat format, Set<String> available) =>
    format.encoders.any(available.contains);

class AudioToolsService {
  AudioToolsService(this.asr);
  final AsrService asr;

  Future<String> _ffmpeg() async {
    final path = await asr.ffmpegPath();
    if (path.isEmpty) {
      throw StateError(
        'FFmpeg not found on this device — Audio Tools need the '
        'bundled/system FFmpeg (macOS: install FFmpeg first).',
      );
    }
    if (!rustCoreReady) {
      throw StateError('Rust core is not loaded: ${rustCoreError ?? ''}');
    }
    return path;
  }

  /// Encoders in the located FFmpeg (empty when none found).
  Future<Set<String>> availableEncoders() async {
    final path = await asr.ffmpegPath();
    if (path.isEmpty || !rustCoreReady) return {};
    return (await rust_api.ffmpegEncoders(ffmpeg: path)).toSet();
  }

  /// Run an operation; returns encoder used. For split, [output]
  /// must be a printf pattern like `part-%03d.wav`.
  Future<String> run({
    required String operation,
    required List<String> inputs,
    required String output,
    int startMs = 0,
    int endMs = 0,
    double value = 0,
  }) async {
    final ffmpeg = await _ffmpeg();
    return rust_api.audioTool(
      ffmpeg: ffmpeg,
      operation: operation,
      inputs: inputs,
      output: output,
      startMs: startMs,
      endMs: endMs,
      value: value,
    );
  }

  /// Waveform peaks 0..1. FFmpeg decode for any format; pure-Dart
  /// PCM16 WAV parse as fallback when FFmpeg is absent.
  Future<List<double>> waveformPeaks(String path, {int buckets = 120}) async {
    final ffmpeg = await asr.ffmpegPath();
    if (ffmpeg.isNotEmpty && rustCoreReady) {
      final peaks = await rust_api.waveformPeaks(
        ffmpeg: ffmpeg,
        input: path,
        buckets: buckets,
      );
      return peaks.map((e) => e.toDouble()).toList();
    }
    if (isWavPath(path)) {
      return wavPeaks(await File(path).readAsBytes(), buckets);
    }
    throw StateError('FFmpeg not found — waveform needs FFmpeg for $path');
  }
}

/// Peaks from PCM16 WAV bytes (fallback path; unit-tested).
List<double> wavPeaks(Uint8List bytes, int buckets) {
  final bucketCount = buckets.clamp(1, 4096);
  // Walk real RIFF chunks to the 'data' chunk (a substring search
  // would match "data" inside LIST/metadata payloads) and honour
  // its declared size; assume PCM16 (what the app writes).
  var offset = -1;
  var dataBytes = 0;
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF') {
    var pos = 12;
    while (pos + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
      final size = ByteData.sublistView(
        bytes,
        pos + 4,
        pos + 8,
      ).getUint32(0, Endian.little);
      if (id == 'data') {
        offset = pos + 8;
        dataBytes = size.clamp(0, bytes.length - offset);
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
  }
  if (offset < 0) {
    // Fallback for malformed WAVs whose chunk sizes do not walk
    // (some writers omit the fmt size): substring scan, honouring
    // the declared data size when present.
    for (var i = 0; i + 8 <= bytes.length; i++) {
      if (bytes[i] == 0x64 &&
          bytes[i + 1] == 0x61 &&
          bytes[i + 2] == 0x74 &&
          bytes[i + 3] == 0x61) {
        offset = i + 8;
        final size = ByteData.sublistView(
          bytes,
          i + 4,
          i + 8,
        ).getUint32(0, Endian.little);
        dataBytes = size.clamp(0, bytes.length - offset);
        if (dataBytes == 0) dataBytes = bytes.length - offset;
        break;
      }
    }
  }
  if (offset < 0) return List.filled(bucketCount, 0);
  final data = ByteData.sublistView(bytes, offset, offset + dataBytes);
  final n = data.lengthInBytes ~/ 2;
  if (n == 0) return List.filled(bucketCount, 0);
  buckets = bucketCount;
  final peaks = List.filled(buckets, 0.0);
  for (var i = 0; i < n; i++) {
    final amp = data.getInt16(i * 2, Endian.little).abs() / 32768.0;
    final b = (i * buckets ~/ n).clamp(0, buckets - 1);
    if (amp > peaks[b]) peaks[b] = amp;
  }
  return peaks;
}

/// "1:23.5" style label for trim fields.
String formatSeconds(double s) {
  if (!s.isFinite || s < 0) return '0.0s';
  final m = s ~/ 60;
  final sec = s - m * 60;
  return m > 0
      ? '$m:${sec.toStringAsFixed(1).padLeft(4, '0')}'
      : '${sec.toStringAsFixed(1)}s';
}
