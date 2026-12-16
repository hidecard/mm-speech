import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';

void main() {
  late Directory tmp;
  late File file;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_history');
    file = File('${tmp.path}/history.json');
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('add, reload, delete round-trip', () async {
    final store = HistoryStore(file: file);
    await store.load();
    expect(store.entries, isEmpty);

    final entry = await store.add(
      kind: 'transcribe',
      title: 'clip.mp4',
      text: 'မင်္ဂလာပါ',
      segments: const [
        HistorySegment(startMs: 0, endMs: 1200, text: 'မင်္ဂလာပါ'),
      ],
      durationMs: 5000,
    );
    expect(store.entries.single.id, entry.id);

    final reloaded = HistoryStore(file: file);
    await reloaded.load();
    expect(reloaded.entries.single.text, 'မင်္ဂလာပါ');
    expect(reloaded.entries.single.segments.single.endMs, 1200);

    await reloaded.delete(entry.id);
    expect(reloaded.entries, isEmpty);
    final again = HistoryStore(file: file);
    await again.load();
    expect(again.entries, isEmpty);
  });

  test('corrupt history file reads as empty, never crashes', () async {
    await file.writeAsString('not json{{{');
    final store = HistoryStore(file: file);
    await store.load();
    expect(store.entries, isEmpty);
  });

  test('catalog pins final models-v1 URLs, installable follows hosting', () {
    final asr = fallbackCatalog.firstWhere((p) => p.id == 'freecoco-asr-fp16');
    expect(asr.sizeBytes, 39336215);
    expect(
      asr.sha256,
      '0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40',
    );
    expect(
      asr.downloadUrl,
      'https://github.com/hidecard/mm-speech/releases/download/'
      'models-v1/freecoco-asr-fp16.onnx',
    );
    // Honest until the release upload is verified live.
    expect(asr.installable, modelsHosted);
    final vocab = fallbackCatalog.firstWhere((p) => p.id == 'freecoco-vocab');
    expect(vocab.downloadUrl.endsWith('/freecoco-vocab.json'), isTrue);
    expect(vocab.installable, modelsHosted);
  });
}
