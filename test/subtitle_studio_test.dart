import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/subtitle_studio.dart';
import 'package:mm_speech/ui/subtitle_studio_screen.dart';

const segs = [
  HistorySegment(startMs: 0, endMs: 2000, text: 'Hello world today'),
  HistorySegment(startMs: 2000, endMs: 4500, text: 'မင်္ဂလာပါ JavaScript'),
];

void main() {
  test('ASS export carries style and dialogue', () {
    final ass = makeAssText(
      segs,
      const SubtitleStyle(
        fontSize: 30,
        textColor: 0xFFFFFF00,
        position: SubtitlePosition.top,
        bold: true,
      ),
    );
    expect(ass, contains('[V4+ Styles]'));
    expect(ass, contains('Noto Sans Myanmar,75'));
    expect(ass, contains('&H0000FFFF')); // yellow in AABBGGRR
    expect(ass, contains(',8,')); // top-center alignment
    expect(ass, contains('Dialogue: 0,0:00:00.00,0:00:02.00'));
    expect(ass, contains('မင်္ဂလာပါ JavaScript'));
  });

  test('SRT/VTT/TXT export', () {
    expect(makeSrtText(segs), contains('00:00:02,000 --> 00:00:04,500'));
    expect(makeVttText(segs), startsWith('WEBVTT'));
    expect(makeVttText(segs), contains('00:00:02.000 --> 00:00:04.500'));
    expect(makeTxtText(segs), 'Hello world today\nမင်္ဂလာပါ JavaScript');
  });

  test('force_style reflects chosen style', () {
    const style = SubtitleStyle(fontSize: 28, backgroundOpacity: 0.5);
    expect(style.forceStyle, contains('FontName=Noto Sans Myanmar'));
    expect(style.forceStyle, contains('FontSize=28'));
    expect(style.forceStyle, contains('Alignment=2'));
    expect(style.forceStyle, contains('BackColour=&H80000000'));
  });

  test('split and merge segments', () {
    final split = splitSegment(segs, 0);
    expect(split.length, 3);
    expect(split[0].endMs, 1000);
    expect(split[1].startMs, 1000);
    expect(split[0].text, 'Hello world');
    expect(split[1].text, 'today');
    final merged = mergeSegment(segs, 0);
    expect(merged.length, 1);
    expect(merged[0].endMs, 4500);
    expect(merged[0].text, contains('JavaScript'));
  });

  test('batch replace counts occurrences', () {
    final (out, count) = replaceInSegments(segs, 'Hello', 'ဟဲလို');
    expect(count, 1);
    expect(out[0].text, startsWith('ဟဲလို'));
  });

  test('time parse/format round-trip', () {
    expect(parseTimeMs('01:02.500'), 62500);
    expect(parseTimeMs('1:01:02.500'), 3662500);
    expect(parseTimeMs('2.5'), 2500);
    expect(parseTimeMs('nope'), isNull);
    expect(formatTimeMs(62500), '01:02.500');
  });

  test('filter path escaping matches Rust two-level', () {
    expect(
      AsrService.escapeFilterPath(
        'C:/Users/ACER/AppData/Roaming/com.hidecard/mm_speech/fonts',
      ),
      r'C\\\:/Users/ACER/AppData/Roaming/com.hidecard/mm_speech/fonts',
    );
    expect(AsrService.escapeFilterPath('/data/fonts'), '/data/fonts');
  });

  testWidgets('studio renders editor, timeline, style, dual toggle', (
    tester,
  ) async {
    // Sync IO only: real async IO hangs inside testWidgets' fake zone.
    final tmp = Directory.systemTemp.createTempSync('mm_studio_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleStudioScreen(
          asrService: AsrService(modelManager: manager, appDir: tmp),
          historyStore: HistoryStore(file: File('${tmp.path}/h.json')),
          initialSegments: segs,
          myanmarSegments: const [
            HistorySegment(startMs: 0, endMs: 2000, text: 'ဟဲလို ကမ္ဘာ'),
            HistorySegment(startMs: 2000, endMs: 4500, text: 'မင်္ဂလာပါ'),
          ],
          title: 'idea1.mp4',
          durationMs: 4500,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Subtitle Studio · subtitle ပြင်ရန်'), findsOneWidget);
    expect(find.text('Timeline'), findsOneWidget);
    expect(find.text('Original'), findsWidgets);
    expect(find.text('Myanmar · မြန်မာ'), findsWidgets);
    // Dual side-by-side: Myanmar text shown under original editor.
    expect(find.textContaining('ဟဲလို ကမ္ဘာ'), findsWidgets);
    expect(find.text('ASS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
