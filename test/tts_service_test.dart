import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/tts_project.dart';
import 'package:mm_speech/core/tts_service.dart';

void main() {
  test('splitSpeechChunks keeps sentences and respects limit', () {
    expect(splitSpeechChunks('မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။'), [
      'မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။',
    ]);
    final long = List.filled(30, 'မြန်မာဘာသာ စကားပြောပါတယ်။').join(' ');
    final chunks = splitSpeechChunks(long);
    expect(chunks.length, greaterThan(1));
    for (final c in chunks) {
      expect(c.length, lessThanOrEqualTo(200));
    }
    expect(splitSpeechChunks('   '), isEmpty);
  });

  test('wav wrap/extract round-trips PCM', () {
    final pcm = Uint8List.fromList([0, 0, 255, 127, 0, 128, 100, 0]);
    final wav = wrapWavPcm16(pcm, 24000);
    expect(wav.length, 44 + pcm.length);
    expect(wavPcmData(wav), pcm);
  });

  test('catalog pins four Nara voices with upstream URLs', () {
    final voices = fallbackCatalog
        .where((p) => p.id.startsWith('nara-mini-'))
        .toList();
    expect(voices.length, 4);
    expect(voices.first.id, 'nara-mini-shoon');
    expect(voices.first.sizeBytes, 173121142);
    expect(
      voices.first.sha256,
      'e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4',
    );
    for (final v in voices) {
      expect(v.installable, isTrue);
      expect(
        v.downloadUrl,
        startsWith(
          'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/',
        ),
      );
    }
  });

  test('volume and pitch DSP', () {
    final pcm = Uint8List.fromList([0, 64, 0, 192, 0, 64, 0, 192]);
    final quiet = applyVolumePcm16(pcm, 0.5);
    expect(ByteData.sublistView(quiet).getInt16(0, Endian.little), 8192);
    final loud = applyVolumePcm16(pcm, 10);
    expect(ByteData.sublistView(loud).getInt16(0, Endian.little), 32767);
    expect(pitchShiftPcm16(pcm, 12).length, pcm.length ~/ 2);
    expect(pitchShiftPcm16(pcm, -12).length, pcm.length * 2);
    expect(pitchShiftPcm16(pcm, 0), pcm);
  });

  test('project + voice prefs JSON round-trip', () async {
    final tmp = await Directory.systemTemp.createTemp('tts_proj');
    addTearDown(() => tmp.delete(recursive: true));
    final store = TtsProjectStore(file: File('${tmp.path}/p.json'));
    await store.save(
      const TtsProject(
        id: 'a',
        title: 'T',
        text: 'မင်္ဂလာပါ',
        voiceId: 'nara-mini-shoon',
        speed: 1.2,
        volume: 0.8,
        pauseMs: 500,
        pitchSemitones: 2,
        mode: 'auto',
        segments: [
          TtsSegmentData(text: 'မင်္ဂလာပါ', wavPath: '/x.wav', durationMs: 900),
        ],
        updatedAtMs: 1,
      ),
    );
    final store2 = TtsProjectStore(file: File('${tmp.path}/p.json'));
    await store2.load();
    expect(store2.projects.single.pauseMs, 500);
    expect(store2.projects.single.segments.single.durationMs, 900);
    final prefs = VoicePrefsStore(file: File('${tmp.path}/v.json'));
    await prefs.toggleFavorite('nara-mini-shoon');
    await prefs.markRecent('nara-mini-thazin');
    await prefs.markRecent('nara-mini-shoon');
    final prefs2 = VoicePrefsStore(file: File('${tmp.path}/v.json'));
    await prefs2.load();
    expect(prefs2.isFavorite('nara-mini-shoon'), isTrue);
    expect(prefs2.recent, ['nara-mini-shoon', 'nara-mini-thazin']);
  });
}
