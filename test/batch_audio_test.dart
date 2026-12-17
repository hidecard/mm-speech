import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/audio_tools.dart';
import 'package:mm_speech/core/batch_transcribe.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/ui/audio_tools_screen.dart';
import 'package:mm_speech/ui/batch_screen.dart';

AsrResult _result(String text) => AsrResult(
  text: text,
  segments: [HistorySegment(startMs: 0, endMs: 1000, text: text)],
  durationMs: 1000,
);

void main() {
  test('batch queue: done, failed, retry, cancel queued', () async {
    var failBad = true;
    final queue = BatchQueue(
      runner: (item, stage) async {
        stage('Transcribing…');
        if (item.name.contains('bad') && failBad) {
          throw StateError('boom');
        }
        return _result('text ${item.name}');
      },
    );
    queue.addFiles(['/x/a.wav', '/x/bad.wav', '/x/c.wav']);
    queue.cancel(queue.items[2]);
    await queue.run();
    expect(queue.items[0].status, BatchStatus.done);
    expect(queue.items[1].status, BatchStatus.failed);
    expect(queue.items[2].status, BatchStatus.cancelled);
    expect(batchExportText(queue.items[0], 'txt'), contains('a.wav'));
    expect(batchExportText(queue.items[0], 'srt'), contains('00:00:00,000'));
    failBad = false;
    queue.retryFailed();
    await queue.run();
    expect(queue.items[1].status, BatchStatus.done);
    expect(queue.doneCount, 2);
  });

  test('wav peaks + format availability honesty', () {
    final bytes = Uint8List.fromList([
      ...'RIFF....WAVEfmt '.codeUnits,
      ...List.filled(16, 0),
      ...'data'.codeUnits,
      8,
      0,
      0,
      0,
      0,
      0,
      0xff,
      0x7f,
      0,
      0x40,
      0,
      0,
    ]);
    final peaks = wavPeaks(bytes, 2);
    expect(peaks[0], greaterThan(0.99));
    expect(peaks[1], closeTo(0.5, 0.01));
    const mp3 = AudioFormat('mp3', 'MP3', ['libmp3lame']);
    expect(formatAvailable(mp3, {'aac', 'pcm_s16le'}), isFalse);
    expect(formatAvailable(mp3, {'libmp3lame'}), isTrue);
  });

  testWidgets('batch + audio tools responsive phone/desktop', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('mm_batch_widget');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    final asr = AsrService(modelManager: manager, appDir: tmp);
    final history = HistoryStore(file: File('${tmp.path}/history.json'));
    for (final size in [const Size(360, 740), const Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final screen in [
        BatchScreen(asrService: asr, historyStore: history),
        AudioToolsScreen(asrService: asr),
      ]) {
        await tester.pumpWidget(MaterialApp(home: screen));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
    expect(find.textContaining('Audio Tools'), findsWidgets);
  });
}
