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
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mm_speech_widget');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  testWidgets('home shows four tools and models entry', (tester) async {
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();

    expect(find.text('Mm Speech'), findsOneWidget);
    for (final title in ['Dictate', 'Transcribe', 'Speak', 'Convert']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Ready · အသင့်ဖြစ်'), findsNWidgets(4));
    expect(find.text('Models'), findsWidgets);

    // Dictate is real in M2 but the model is not installed in the
    // test: honest gate, no fake transcript anywhere.
    await tester.tap(find.text('Dictate'));
    await tester.pumpAndSettle();
    expect(find.textContaining('model not installed'), findsOneWidget);
    expect(find.textContaining('never shows fake transcripts'), findsOneWidget);
  });

  testWidgets('speak shows voice picker and honest not-installed gate', (
    tester,
  ) async {
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    await tester.pumpWidget(testApp(manager, tmp));
    await tester.pump();
    await tester.tap(find.text('Speak'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Voice not installed'), findsOneWidget);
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
    expect(find.textContaining('77.9 MB'), findsOneWidget);
    expect(find.textContaining('Whisper base encoder'), findsOneWidget);
  });

  test('catalog carries whisper and small100 packs with pinned totals', () {
    expect(fallbackCatalog.length, 12);
    final whisper = fallbackCatalog
        .where((p) => p.id.startsWith('whisper-'))
        .fold(0, (sum, p) => sum + p.sizeBytes);
    expect(whisper, 77931213);
    final small100 = fallbackCatalog
        .where((p) => p.id.startsWith('small100-'))
        .fold(0, (sum, p) => sum + p.sizeBytes);
    expect(small100, 614866478);
    for (final pack in fallbackCatalog.skip(6)) {
      expect(pack.sha256.length, 64, reason: pack.id);
      expect(pack.installable, isTrue, reason: pack.id);
    }
  });
}
