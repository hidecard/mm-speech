import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/translate_service.dart';
import 'package:mm_speech/core/tts_service.dart';
import 'package:mm_speech/main.dart';
import 'package:mm_speech/ui/subtitle_studio_screen.dart';

MmSpeechApp testApp(ModelManager manager, Directory tmp) {
  return MmSpeechApp(
    modelManager: manager,
    asrService: AsrService(modelManager: manager, appDir: tmp),
    ttsService: TtsService(modelManager: manager, workDir: tmp),
    translateService: TranslateService(modelManager: manager),
    historyStore: HistoryStore(file: File('${tmp.path}/history.json')),
  );
}

void main() {
  // Golden PNGs are binary and cannot travel through the UTF-8 snapshot
  // push route; they are generated locally (--update-goldens) and this
  // suite skips where they are absent (e.g. CI).
  final hasGoldens = File('test/goldens/phone_light.png').existsSync();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_golden');
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<void> shot(
    WidgetTester tester,
    String name,
    Size size,
    Brightness brightness, {
    String? tapText,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    // Static loading placeholders (no repeating skeleton/spinner),
    // so pumpAndSettle settles and goldens are deterministic.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();
    if (tapText != null) {
      // Dashboard cards below the fold (e.g. Convert on a phone) must
      // be scrolled into view before tapping.
      await tester.scrollUntilVisible(
        find.text(tapText),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(tapText));
      await tester.pumpAndSettle();
    }
    await expectLater(
      find.byType(MmSpeechApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('golden phone light', skip: !hasGoldens, (t) async {
    await shot(t, 'phone_light', const Size(390, 844), Brightness.light);
  });
  testWidgets('golden phone dark', skip: !hasGoldens, (t) async {
    await shot(t, 'phone_dark', const Size(360, 800), Brightness.dark);
  });
  testWidgets('golden desktop light', skip: !hasGoldens, (t) async {
    await shot(t, 'desktop_light', const Size(1280, 800), Brightness.light);
  });
  testWidgets('golden desktop dark', skip: !hasGoldens, (t) async {
    await shot(t, 'desktop_dark', const Size(1280, 800), Brightness.dark);
  });
  // Dashboard responsive proof: 360 phone / 768 tablet / 1280 desktop
  // (above), light and dark, no overflow. Grid is 2 / 3 / 5 columns.
  testWidgets('golden dashboard phone360 light', skip: !hasGoldens, (t) async {
    await shot(t, 'phone360_light', const Size(360, 800), Brightness.light);
  });
  testWidgets('golden dashboard tablet light', skip: !hasGoldens, (t) async {
    await shot(t, 'tablet_light', const Size(768, 1024), Brightness.light);
  });
  testWidgets('golden dashboard tablet dark', skip: !hasGoldens, (t) async {
    await shot(t, 'tablet_dark', const Size(768, 1024), Brightness.dark);
  });
  // M2 screens in their model-not-installed gate state (the state a
  // fresh install sees); layout must not overlap at any width/theme.
  testWidgets('golden dictate phone light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'dictate_phone_light',
      const Size(390, 844),
      Brightness.light,
      tapText: 'Dictate',
    );
  });
  testWidgets('golden transcribe phone dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'transcribe_phone_dark',
      const Size(360, 800),
      Brightness.dark,
      tapText: 'Transcribe',
    );
  });
  testWidgets('golden speak phone light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'speak_phone_light',
      const Size(390, 844),
      Brightness.light,
      tapText: 'Speak',
    );
  });
  testWidgets('golden speak phone dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'speak_phone_dark',
      const Size(360, 800),
      Brightness.dark,
      tapText: 'Speak',
    );
  });
  testWidgets('golden speak desktop light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'speak_desktop_light',
      const Size(1280, 800),
      Brightness.light,
      tapText: 'Speak',
    );
  });
  testWidgets('golden transcribe desktop light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'transcribe_desktop_light',
      const Size(1280, 800),
      Brightness.light,
      tapText: 'Transcribe',
    );
  });
  testWidgets('golden convert phone light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'convert_phone_light',
      const Size(390, 844),
      Brightness.light,
      tapText: 'Convert',
    );
  });
  testWidgets('golden convert phone dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'convert_phone_dark',
      const Size(360, 800),
      Brightness.dark,
      tapText: 'Convert',
    );
  });
  testWidgets('golden convert desktop light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'convert_desktop_light',
      const Size(1280, 800),
      Brightness.light,
      tapText: 'Convert',
    );
  });
  testWidgets('golden convert desktop dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'convert_desktop_dark',
      const Size(1280, 800),
      Brightness.dark,
      tapText: 'Convert',
    );
  });

  // v0.12 Translation workspace responsive proof.
  testWidgets('golden translation phone light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'translation_phone_light',
      const Size(360, 800),
      Brightness.light,
      tapText: 'Translation',
    );
  });
  testWidgets('golden translation tablet dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'translation_tablet_dark',
      const Size(768, 1024),
      Brightness.dark,
      tapText: 'Translation',
    );
  });
  testWidgets('golden translation desktop light', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'translation_desktop_light',
      const Size(1280, 800),
      Brightness.light,
      tapText: 'Translation',
    );
  });
  testWidgets('golden translation desktop dark', skip: !hasGoldens, (t) async {
    await shot(
      t,
      'translation_desktop_dark',
      const Size(1280, 800),
      Brightness.dark,
      tapText: 'Translation',
    );
  });

  // Subtitle Studio responsive proof: 360 / 768 / 1280, light+dark.
  Future<void> studioShot(
    WidgetTester tester,
    String name,
    Size size,
    Brightness brightness,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    // Static loading placeholders (no repeating skeleton/spinner),
    // so pumpAndSettle settles and goldens are deterministic.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness, useMaterial3: true),
        home: SubtitleStudioScreen(
          asrService: AsrService(modelManager: manager, appDir: tmp),
          historyStore: HistoryStore(file: File('${tmp.path}/history.json')),
          initialSegments: const [
            HistorySegment(
              startMs: 0,
              endMs: 2000,
              text: 'Hello, welcome to our programming course.',
            ),
            HistorySegment(
              startMs: 2000,
              endMs: 4500,
              text: 'Today we learn JavaScript basics.',
            ),
          ],
          myanmarSegments: const [
            HistorySegment(
              startMs: 0,
              endMs: 2000,
              text: 'မင်္ဂလာပါ၊ Programming သင်တန်းမှ ကြိုဆိုပါတယ်။',
            ),
            HistorySegment(
              startMs: 2000,
              endMs: 4500,
              text: 'ဒီနေ့ JavaScript အခြေခံ သင်မယ်။',
            ),
          ],
          title: 'idea1.mp4',
          durationMs: 4500,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(SubtitleStudioScreen),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('golden studio phone360 light', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_phone360_light',
      const Size(360, 800),
      Brightness.light,
    );
  });
  testWidgets('golden studio phone360 dark', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_phone360_dark',
      const Size(360, 800),
      Brightness.dark,
    );
  });
  testWidgets('golden studio tablet light', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_tablet_light',
      const Size(768, 1024),
      Brightness.light,
    );
  });
  testWidgets('golden studio tablet dark', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_tablet_dark',
      const Size(768, 1024),
      Brightness.dark,
    );
  });
  testWidgets('golden studio desktop light', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_desktop_light',
      const Size(1280, 800),
      Brightness.light,
    );
  });
  testWidgets('golden studio desktop dark', skip: !hasGoldens, (t) async {
    await studioShot(
      t,
      'studio_desktop_dark',
      const Size(1280, 800),
      Brightness.dark,
    );
  });
}
