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

MmSpeechApp testApp(
  ModelManager manager,
  Directory tmp, {
  HistoryStore? historyStore,
}) {
  return MmSpeechApp(
    modelManager: manager,
    asrService: AsrService(modelManager: manager, appDir: tmp),
    ttsService: TtsService(modelManager: manager, workDir: tmp),
    translateService: TranslateService(modelManager: manager),
    historyStore:
        historyStore ?? HistoryStore(file: File('${tmp.path}/history.json')),
  );
}

/// Tall phone surface so the whole dashboard (workspaces, recent
/// projects, model status) is built without scrolling.
void tallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 1900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_widget');
    // Loading skeletons/spinners animate indefinitely in the real
    // app; with animations disabled they render statically, so
    // pumpAndSettle can settle instead of timing out in CI.
    TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });

  tearDown(() async {
    TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher
        .clearAccessibilityFeaturesTestValue();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  testWidgets('dashboard shows five workspaces, recent and model status', (
    tester,
  ) async {
    tallPhone(tester);
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();

    expect(find.text('Mm Speech'), findsOneWidget);
    expect(
      find.text('Offline Myanmar Speech & Language Studio'),
      findsOneWidget,
    );
    expect(find.text('WORKSPACES'), findsOneWidget);
    for (final title in [
      'Dictate',
      'Transcribe',
      'Subtitle Studio',
      'Speak',
      'Translation',
      'Reader',
      'Projects',
      'Convert',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // Fuller workspace names and the honest Translation routing.
    expect(find.textContaining('Transcribe & Subtitle'), findsOneWidget);
    expect(find.textContaining('Text to Speech'), findsOneWidget);
    expect(find.textContaining('Translation workspace'), findsOneWidget);
    expect(find.textContaining('Zawgyi/Unicode Convert'), findsOneWidget);

    // No saved history in the test: honest empty state, no fake rows.
    expect(find.text('RECENT PROJECTS'), findsOneWidget);
    expect(find.text('No projects yet'), findsOneWidget);

    // Nothing installed: every group reports its real pack count
    // (freecoco 2, whisper 7 = tiny + base + small pairs + shared vocab,
    // small100 3, nara 4).
    expect(find.text('MODEL STATUS'), findsOneWidget);
    for (final label in [
      'ASR models',
      'Whisper models',
      'Translation models',
      'TTS voices',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Not downloaded (0/2)'), findsOneWidget);
    expect(find.text('Not downloaded (0/3)'), findsOneWidget);
    expect(find.text('Not downloaded (0/7)'), findsOneWidget);
    expect(find.text('Not downloaded (0/4)'), findsOneWidget);
    expect(find.text('Ready'), findsNothing);
    expect(find.text('Models'), findsOneWidget);

    // Dictate is real in M2 but the model is not installed in the
    // test: honest gate, no fake transcript anywhere.
    await tester.tap(find.text('Dictate'));
    await tester.pumpAndSettle();
    expect(find.textContaining('model not installed'), findsOneWidget);
    expect(find.textContaining('never shows fake transcripts'), findsOneWidget);
  });

  testWidgets('recent projects show newest five and open history', (
    tester,
  ) async {
    tallPhone(tester);
    final store = HistoryStore(file: File('${tmp.path}/history.json'));
    await tester.runAsync(() async {
      for (var i = 1; i <= 6; i++) {
        await store.add(
          kind: i.isOdd ? 'dictate' : 'transcribe',
          title: 'Project $i',
          text: 'text $i',
          segments: const [],
          durationMs: 1000,
        );
      }
    });
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp, historyStore: store));
    await tester.pump();

    expect(find.text('No projects yet'), findsNothing);
    // Newest first, capped at five; the oldest is behind history.
    for (var i = 2; i <= 6; i++) {
      expect(find.text('Project $i'), findsOneWidget, reason: 'Project $i');
    }
    expect(find.text('Project 1'), findsNothing);
    expect(find.text('View all history'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Project 6'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Project 6'));
    await tester.pumpAndSettle();
    expect(find.text('History · မှတ်တမ်း'), findsOneWidget);
  });

  testWidgets('model status ready rules: all packs, any TTS voice', (
    tester,
  ) async {
    tallPhone(tester);
    // Tiny packs whose bytes are "abc" (known SHA-256), written to
    // disk so refresh() sees them installed at the exact size.
    const abcSha =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    ModelPack pack(String id) => ModelPack(
      id: id,
      name: id,
      purpose: 'test',
      sizeBytes: 3,
      sha256: abcSha,
      license: 'test',
      attribution: 'test',
      downloadUrl: '',
    );
    final catalog = [
      pack('freecoco-a'),
      pack('freecoco-b'),
      pack('whisper-a'),
      pack('small100-a'),
      pack('nara-a'),
      pack('nara-b'),
    ];
    final manager = ModelManager(rootDir: tmp, catalog: catalog);
    await tester.runAsync(() async {
      for (final id in [
        'freecoco-a',
        'freecoco-b',
        'small100-a',
        'nara-a', // one of two voices: TTS still ready
      ]) {
        await File('${tmp.path}/$id.pack').writeAsString('abc');
      }
      await manager.refresh();
    });
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();

    // ASR (2/2), Translation (1/1) and TTS (any voice) are Ready;
    // Whisper (0/1) is not.
    expect(find.text('Ready'), findsNWidgets(3));
    expect(find.text('Not downloaded (0/1)'), findsOneWidget);

    // Tapping a status row opens the Models screen.
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ASR models'));
    await tester.pumpAndSettle();
    expect(find.textContaining('freecoco-a'), findsWidgets);
  });

  testWidgets('translation card opens the translation workspace', (
    tester,
  ) async {
    tallPhone(tester);
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Translation'));
    await tester.pumpAndSettle();
    expect(find.text('Translation · မြန်မာသို့ ပြန်'), findsOneWidget);
    expect(find.text('Paragraph'), findsOneWidget);
    expect(find.text('Sentence'), findsOneWidget);
  });

  testWidgets('speak shows voice picker and honest not-installed gate', (
    tester,
  ) async {
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Speak'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speak'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Voice not installed'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Voice not installed'), findsOneWidget);
    // Voice cards are above; scroll back up to verify the picker.
    await tester.scrollUntilVisible(
      find.textContaining('Thazin'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Shoon'), findsWidgets);
    expect(find.textContaining('Thazin'), findsWidgets);
    // Speak button disabled until a voice is installed.
    await tester.scrollUntilVisible(
      find.text('Speak · အသံထုတ်'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Speak · အသံထုတ်'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('transcribe language picker gates per engine', (tester) async {
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Transcribe'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transcribe'));
    await tester.pumpAndSettle();
    // Myanmar default: freecoco gate.
    expect(find.text('Myanmar · မြန်မာ'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(
      find.textContaining('Burmese speech model not installed'),
      findsOneWidget,
    );
    // Other language: Whisper gate with honest download size.
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Other-language model not installed'),
      findsOneWidget,
    );
    expect(find.textContaining('77.9 MB'), findsWidgets);
    // Tiny/Base/Small picker is offered for other languages.
    expect(find.text('Whisper Tiny · fast'), findsOneWidget);
    expect(find.text('Whisper Base'), findsOneWidget);
    expect(find.text('Whisper Small · quality'), findsOneWidget);
    expect(find.textContaining('Whisper base encoder'), findsOneWidget);
  });

  test('catalog carries whisper and small100 packs with pinned totals', () {
    expect(fallbackCatalog.length, 16);
    int totalOf(List<String> ids) => fallbackCatalog
        .where((p) => ids.contains(p.id))
        .fold(0, (sum, p) => sum + p.sizeBytes);
    // Base + shared vocab; small new download; small with vocab.
    expect(
      totalOf([
        'whisper-base-encoder',
        'whisper-base-decoder',
        'whisper-vocab',
      ]),
      77931213,
    );
    expect(
      totalOf(['whisper-small-encoder', 'whisper-small-decoder']),
      249077005,
    );
    expect(
      totalOf([
        'whisper-small-encoder',
        'whisper-small-decoder',
        'whisper-vocab',
      ]),
      250113589,
    );
    expect(totalOf(['whisper-tiny-encoder', 'whisper-tiny-decoder']), 40844231);
    expect(
      totalOf([
        'whisper-tiny-encoder',
        'whisper-tiny-decoder',
        'whisper-vocab',
      ]),
      41880815,
    );
    final small100 = fallbackCatalog
        .where((p) => p.id.startsWith('small100-'))
        .fold(0, (sum, p) => sum + p.sizeBytes);
    expect(small100, 614866478);
    for (final pack in fallbackCatalog.skip(6)) {
      expect(pack.engine, isNotEmpty, reason: pack.id);
      expect(pack.minAppVersion, isNotEmpty, reason: pack.id);
      expect(pack.sha256.length, 64, reason: pack.id);
      expect(pack.installable, isTrue, reason: pack.id);
    }
  });
}
