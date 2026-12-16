import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/model_catalog.dart';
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
          'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/',
        ),
      );
    }
  });
}
