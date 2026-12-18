import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/translate_service.dart';
import 'package:mm_speech/core/tts_service.dart';
import 'package:mm_speech/ui/audio_tools_screen.dart';
import 'package:mm_speech/ui/batch_screen.dart';
import 'package:mm_speech/ui/convert_screen.dart';
import 'package:mm_speech/ui/dictate_screen.dart';
import 'package:mm_speech/ui/history_screen.dart';
import 'package:mm_speech/ui/home_screen.dart';
import 'package:mm_speech/ui/models_screen.dart';
import 'package:mm_speech/ui/projects_screen.dart';
import 'package:mm_speech/ui/reader_screen.dart';
import 'package:mm_speech/ui/speak_screen.dart';
import 'package:mm_speech/ui/subtitle_studio_screen.dart';
import 'package:mm_speech/ui/transcribe_screen.dart';
import 'package:mm_speech/ui/translation_screen.dart';

/// UI layout audit (v1.0.1): every screen, in its fresh-install /
/// empty state (no models downloaded, no history, no segments), at
/// phone / tablet / desktop widths in light and dark, scrolled to
/// the bottom so below-the-fold rows are built too.
///
/// Asserts, for each combination:
///  * no framework exception (a RenderFlex overflow throws, so this
///    is the overflow check — no golden files needed, CI-safe),
///  * the screen's title is present (the screen really built),
///  * no visible Text or button spills past the left/right screen
///    edge (clipped/overlapping content the overflow error misses).
///
/// Plus populated stress variants (long history titles, long dual
/// subtitle segments) and a large-text (1.3x) phone pass, where
/// overlap bugs actually hide.

class _Env {
  _Env(this.tmp)
    : manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog),
      history = HistoryStore(file: File('${tmp.path}/history.json')) {
    asr = AsrService(modelManager: manager, appDir: tmp);
    tts = TtsService(modelManager: manager, workDir: tmp);
    translate = TranslateService(modelManager: manager);
  }

  final Directory tmp;
  final ModelManager manager;
  final HistoryStore history;
  late final AsrService asr;
  late final TtsService tts;
  late final TranslateService translate;
}

class _Screen {
  const _Screen(
    this.name,
    this.title,
    this.build, {
    this.seed,
    this.expectText,
  });

  final String name;

  /// Substring of the AppBar / header title that must be on screen.
  final String title;

  /// Empty-state (or seeded-content) text that must appear at some
  /// scroll position — proves the honest empty state rendered.
  final String? expectText;
  final Widget Function(_Env env) build;

  /// Optional async setup (e.g. seed history) before pumping.
  final Future<void> Function(_Env env)? seed;
}

const _longTitle =
    'A very long project title that keeps going and going without '
    'stopping so the row has to wrap or ellipsize instead of '
    'overflowing the phone screen width';

Future<void> _seedHistory(_Env env) async {
  for (var i = 0; i < 3; i++) {
    await env.history.add(
      kind: i.isEven ? 'transcribe' : 'dictate',
      title: '$_longTitle $i',
      text: 'မင်္ဂလာပါ။ ' * 20,
      segments: const [
        HistorySegment(startMs: 0, endMs: 2000, text: 'Hello world.'),
      ],
      durationMs: 3723000,
    );
  }
}

final _screens = <_Screen>[
  _Screen(
    'home',
    'Mm Speech',
    expectText: 'No projects yet',
    (e) => HomeScreen(
      modelManager: e.manager,
      asrService: e.asr,
      ttsService: e.tts,
      translateService: e.translate,
      historyStore: e.history,
    ),
  ),
  _Screen(
    'dictate',
    'Dictate',
    expectText: 'Burmese speech model not installed',
    (e) => DictateScreen(
      asrService: e.asr,
      modelManager: e.manager,
      historyStore: e.history,
    ),
  ),
  _Screen(
    'transcribe',
    'Transcribe',
    expectText: 'Burmese speech model not installed',
    (e) => TranscribeScreen(
      asrService: e.asr,
      translateService: e.translate,
      modelManager: e.manager,
      historyStore: e.history,
    ),
  ),
  _Screen(
    'speak',
    'Speak',
    expectText: 'Voice not installed',
    (e) => SpeakScreen(
      ttsService: e.tts,
      modelManager: e.manager,
      historyStore: e.history,
    ),
  ),
  _Screen(
    'convert',
    'Convert',
    expectText: 'Converted text appears here',
    (e) => ConvertScreen(historyStore: e.history),
  ),
  _Screen(
    'translation',
    'Translation',
    expectText: 'Translation model not downloaded',
    (e) => TranslationScreen(
      translateService: e.translate,
      historyStore: e.history,
      workDir: e.tmp,
    ),
  ),
  _Screen(
    'subtitle',
    'Subtitle Studio',
    expectText: 'No segments yet',
    (e) => SubtitleStudioScreen(asrService: e.asr, historyStore: e.history),
  ),
  _Screen(
    'batch',
    'Batch',
    expectText: 'No files yet',
    (e) => BatchScreen(asrService: e.asr, historyStore: e.history),
  ),
  _Screen(
    'audio',
    'Audio Tools',
    expectText: 'No file picked',
    (e) => AudioToolsScreen(asrService: e.asr),
  ),
  _Screen(
    'models',
    'Models',
    expectText: 'Not installed',
    (e) => ModelsScreen(modelManager: e.manager),
  ),
  _Screen(
    'reader',
    'Reader',
    expectText: 'Import PDF / EPUB / TXT',
    (e) => ReaderScreen(
      ttsService: e.tts,
      modelManager: e.manager,
      historyStore: e.history,
    ),
  ),
  _Screen(
    'projects',
    'Projects',
    expectText: 'Project Workspace',
    (e) => ProjectsScreen(
      appDir: e.tmp,
      historyStore: e.history,
      modelManager: e.manager,
    ),
  ),
  _Screen(
    'history',
    'History',
    expectText: 'No history yet',
    (e) => HistoryScreen(historyStore: e.history, asrService: e.asr),
  ),
];

final _populated = <_Screen>[
  _Screen(
    'home-populated',
    'Mm Speech',
    (e) => HomeScreen(
      modelManager: e.manager,
      asrService: e.asr,
      ttsService: e.tts,
      translateService: e.translate,
      historyStore: e.history,
    ),
    seed: _seedHistory,
  ),
  _Screen(
    'history-populated',
    'History',
    (e) => HistoryScreen(historyStore: e.history, asrService: e.asr),
    seed: _seedHistory,
  ),
  _Screen(
    'subtitle-populated',
    'Subtitle Studio',
    (e) => SubtitleStudioScreen(
      asrService: e.asr,
      historyStore: e.history,
      title: '$_longTitle.mp4',
      durationMs: 3723000,
      initialSegments: [
        for (var i = 0; i < 6; i++)
          HistorySegment(
            startMs: i * 10000,
            endMs: i * 10000 + 9500,
            text:
                'Segment $i: this is a long subtitle line that must '
                'wrap inside its card on a narrow phone screen '
                'without pushing the timing controls off the edge.',
          ),
      ],
      myanmarSegments: [
        for (var i = 0; i < 6; i++)
          HistorySegment(
            startMs: i * 10000,
            endMs: i * 10000 + 9500,
            text:
                'မင်္ဂလာပါ၊ ဒါက ရှည်လျားတဲ့ subtitle စာကြောင်း ဖြစ်ပါတယ်။ ' * 3,
          ),
      ],
    ),
  ),
];

const _sizes = <String, Size>{
  '360': Size(360, 800),
  '768': Size(768, 1024),
  '1280': Size(1280, 800),
};

ThemeData _theme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E7C66),
    brightness: brightness,
  ),
  useMaterial3: true,
);

/// No visible Text/button may extend past the horizontal screen
/// edges. (Vertical position is ignored: scrollable content below
/// the fold is legitimate.)
void _expectWithinScreen(WidgetTester tester, double width, String where) {
  for (final type in const [Text, FilledButton, OutlinedButton, TextButton]) {
    for (final element in find.byType(type).evaluate()) {
      final render = element.renderObject;
      if (render is! RenderBox || !render.hasSize || !render.attached) {
        continue;
      }
      // Transform-aware rect: a floating TextField label is scaled
      // down by a Transform, so origin+unscaled size overstates it.
      final rect = MatrixUtils.transformRect(
        render.getTransformTo(null),
        Offset.zero & render.size,
      );
      // Skip anything fully off-screen vertically (not yet scrolled
      // into view in a lazy list's cache extent is still built, but
      // its horizontal layout is what we are checking, so keep it).
      expect(
        rect.left,
        greaterThanOrEqualTo(-0.5),
        reason:
            '$where: $type "${element.widget}" starts at '
            '${rect.left} (off the left edge)',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(width + 0.5),
        reason:
            '$where: $type "${element.widget}" ends at '
            '${rect.right} (past the $width-wide right edge)',
      );
    }
  }
}

late Directory _tmp;

void _expectNoException(WidgetTester tester, String where) {
  final exception = tester.takeException();
  expect(
    exception,
    isNull,
    reason:
        '$where\n${exception is FlutterError ? exception.toStringDeep() : exception}',
  );
}

Future<void> _audit(
  WidgetTester tester,
  _Screen screen,
  Size size,
  Brightness brightness, {
  double textScale = 1.0,
}) async {
  final where =
      '${screen.name} ${size.width.toInt()}x${size.height.toInt()} '
      '${brightness.name}${textScale == 1.0 ? '' : ' textScale=$textScale'}';
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  // Created in setUp (real zone): awaiting real IO inside the
  // testWidgets fake-async zone deadlocks.
  final env = _Env(_tmp);
  if (screen.seed != null) {
    await tester.runAsync(() => screen.seed!(env));
  }

  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: screen.build(env),
    ),
  );
  await tester.pump();
  // A few more frames so initState disk reads (model refresh,
  // history/dictionary load) can land and rebuild, auditing the
  // settled empty state, not just the first frame. (runAsync here
  // deadlocks against those unawaited IO futures.)
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));

  _expectNoException(tester, '$where: first frame');
  expect(
    find.textContaining(screen.title),
    findsWidgets,
    reason:
        '$where: title "${screen.title}" not found — screen '
        'did not build its expected content',
  );
  _expectWithinScreen(tester, size.width, '$where top');
  final seenTexts = <String>{};
  void collectTexts() {
    for (final element in find.byType(Text).evaluate()) {
      final text = element.widget as Text;
      seenTexts.add(text.data ?? text.textSpan?.toPlainText() ?? '');
    }
  }

  collectTexts();

  // Scroll every scrollable to its bottom in steps, auditing each
  // newly built slice. Nested/lazy lists grow maxScrollExtent as
  // they build, so re-read it each step and cap the iterations.
  for (var step = 0; step < 30; step++) {
    var moved = false;
    for (final element in find.byType(Scrollable).evaluate().toList()) {
      final state = (element as StatefulElement).state as ScrollableState;
      final position = state.position;
      if (!position.hasContentDimensions) continue;
      final target = (position.pixels + size.height * 0.8).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (target > position.pixels + 1) {
        position.jumpTo(target);
        moved = true;
      }
    }
    if (!moved) break;
    await tester.pump();
    _expectNoException(tester, '$where: scroll step $step');
    _expectWithinScreen(tester, size.width, '$where scroll step $step');
    collectTexts();
  }

  if (screen.expectText != null) {
    expect(
      seenTexts.any((t) => t.contains(screen.expectText!)),
      isTrue,
      reason:
          '$where: expected empty-state text "${screen.expectText}" '
          'never appeared while scrolling the whole screen',
    );
  }
}

void main() {
  setUp(() async {
    _tmp = await Directory.systemTemp.createTemp('mm_speech_ui_audit');
  });
  tearDown(() async {
    if (await _tmp.exists()) await _tmp.delete(recursive: true);
  });

  for (final screen in _screens) {
    for (final entry in _sizes.entries) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'ui audit ${screen.name} ${entry.key} ${brightness.name}',
          (tester) => _audit(tester, screen, entry.value, brightness),
        );
      }
    }
    // Large system text on the narrowest phone: the classic
    // overlap/clipping case.
    testWidgets('ui audit ${screen.name} 360 large-text', (tester) async {
      await _audit(
        tester,
        screen,
        _sizes['360']!,
        Brightness.light,
        textScale: 1.3,
      );
    });
  }

  for (final screen in _populated) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'ui audit ${screen.name} 360 ${brightness.name}',
        (tester) => _audit(tester, screen, _sizes['360']!, brightness),
      );
    }
    testWidgets('ui audit ${screen.name} 1280 dark', (tester) async {
      await _audit(tester, screen, _sizes['1280']!, Brightness.dark);
    });
  }
}
