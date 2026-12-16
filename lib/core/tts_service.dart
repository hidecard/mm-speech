/// App-facing Speak service: Nara voice packs + chunked synthesis
/// through the Rust engine. Long text is split into sentence chunks
/// here so the UI gets real progress and cancel between chunks; the
/// per-chunk WAVs are concatenated as PCM16 (0.2 s gaps, matching the
/// engine). Nothing here fabricates audio.
library;

import 'dart:io';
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
  final units = <String>[];
  for (final sentence in _splitAfter(text, const ['။', '!', '?', '…', '\n'])) {
    for (final clause in _splitAfter(sentence, const ['၊'])) {
      var rest = clause.trim();
      while (rest.length > limit) {
        final head = rest.substring(0, limit);
        final cut = head.lastIndexOf(' ');
        final take = cut > 0 ? cut : limit;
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
      final end = (offset + 8 + size).clamp(0, wav.length);
      return Uint8List.sublistView(wav, offset + 8, end);
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw const FormatException('WAV has no data chunk');
}

/// Wrap PCM16 mono samples in a canonical WAV header.
Uint8List wrapWavPcm16(Uint8List pcm, int sampleRate) {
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

class TtsService {
  TtsService({required this.modelManager, required this.workDir});

  final ModelManager modelManager;

  /// App support directory — synthesized WAVs live under speak/.
  final Directory workDir;

  bool _cancelRequested = false;

  /// The four Nara voices, Shoon (default) first.
  List<ModelPack> get voices =>
      modelManager.catalog.where((p) => p.id.startsWith('nara-mini-')).toList();

  bool voiceInstalled(ModelPack voice) =>
      modelManager.stateOf(voice) == ModelState.installed;

  void cancel() => _cancelRequested = true;

  /// Synthesize [text] with [voice] at [speed] (0.5–2.0, duration
  /// scaling). [onProgress] reports (doneChunks, totalChunks).
  /// Throws StateError with an honest message on any failure; a
  /// cancelled run throws StateError('cancelled').
  Future<TtsResult> synthesize({
    required ModelPack voice,
    required String text,
    required double speed,
    void Function(int done, int total)? onProgress,
  }) async {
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
    final chunks = splitSpeechChunks(text);
    if (chunks.isEmpty) throw StateError('Text is empty.');
    _cancelRequested = false;
    final dir = Directory('${workDir.path}/speak');
    await dir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final pcm = BytesBuilder();
    var sampleRate = 24000;
    var totalMs = 0;
    for (var i = 0; i < chunks.length; i++) {
      if (_cancelRequested) throw StateError('cancelled');
      final chunkFile = File('${dir.path}/chunk-$stamp-$i.wav');
      final result = await rust_api.synthesizeToWav(
        packagePath: modelManager.fileFor(voice).path,
        text: chunks[i],
        speed: speed,
        outputWavPath: chunkFile.path,
      );
      sampleRate = result.sampleRate;
      if (i > 0) {
        // 0.2 s silence between chunks.
        pcm.add(Uint8List(sampleRate ~/ 5 * 2));
        totalMs += 200;
      }
      pcm.add(wavPcmData(await chunkFile.readAsBytes()));
      totalMs += result.durationMs.toInt();
      await chunkFile.delete().catchError((_) => chunkFile);
      onProgress?.call(i + 1, chunks.length);
    }
    if (_cancelRequested) throw StateError('cancelled');
    final outFile = File('${dir.path}/speak-$stamp.wav');
    await outFile.writeAsBytes(
      wrapWavPcm16(pcm.toBytes(), sampleRate),
      flush: true,
    );
    return TtsResult(wavFile: outFile, durationMs: totalMs);
  }
}
