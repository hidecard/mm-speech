import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/custom_dictionary.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/translate_service.dart';
import 'package:mm_speech/core/translation_workspace.dart';
import 'package:mm_speech/core/zawgyi_converter.dart';
import 'package:mm_speech/ui/translation_screen.dart';

void main() {
  group('translation units', () {
    test('paragraph and sentence splitting', () {
      const text = 'Hello world. How are you?\n\nSecond para here! Done';
      expect(splitParagraphs(text), hasLength(2));
      expect(splitSentences(text), [
        'Hello world.',
        'How are you?',
        'Second para here!',
        'Done',
      ]);
    });

    test('glossary protection restores chosen Myanmar form', () async {
      final units = await translateUnits(
        'Smith uses Flutter. Smith smiles.',
        mode: TranslationMode.sentence,
        glossary: {'Smith': 'စမစ်', 'Flutter': 'ဖလတ်တာ'},
        translate: (t) async => 'မြန်မာ $t',
      );
      expect(units, hasLength(2));
      expect(units.first.translated, contains('စမစ်'));
      expect(units.first.translated, contains('ဖလတ်တာ'));
      expect(units.first.translated, isNot(contains('XGLOSS')));
      expect(units.first.missingGlossary, isEmpty);
    });

    test('dropped glossary placeholder is reported, quality check', () async {
      final units = await translateUnits(
        'Smith arrived.',
        mode: TranslationMode.paragraph,
        glossary: {'Smith': 'စမစ်'},
        translate: (t) async => 'ရောက်လာပြီ',
      );
      expect(units.single.missingGlossary, ['စမစ်']);
      expect(units.single.quality, 'check');
    });

    test('bilingual export shape', () {
      const units = [
        TranslationUnit(source: 'Hi', translated: 'မင်္ဂလာပါ', quality: 'ok'),
      ];
      expect(bilingualText(units), 'Hi\nမင်္ဂလာပါ');
      expect(myanmarText(units), 'မင်္ဂလာပါ');
    });
  });

  group('glossary store', () {
    test('glossary persists in v3 file, old sections intact', () async {
      final tmp = await Directory.systemTemp.createTemp('mm_gloss');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File('${tmp.path}/custom_dictionary.json');
      final store = CustomDictionaryStore(file: file);
      await store.upsert('Hello', 'ဟဲလို');
      await store.upsertGlossary('Smith', 'စမစ်');
      final reloaded = CustomDictionaryStore(file: file);
      await reloaded.load();
      expect(reloaded.glossaryMap, {'Smith': 'စမစ်'});
      expect(reloaded.lookup('hello'), 'ဟဲလို');
      expect(await reloaded.removeGlossary('smith'), isTrue);
      expect(reloaded.glossary, isEmpty);
    });
  });

  group('converter report', () {
    test('mixed line counts and changed counts', () {
      // Zawgyi e-vowel visual order + Unicode logical order lines.
      const zawgyi = 'ေမာင္';
      const unicode = 'မောင်';
      final input = '$zawgyi\n$unicode\nhello';
      final output = normalizeMixedToUnicode(input);
      final report = analyzeConversion(input, output);
      expect(report.totalLines, 3);
      expect(report.zawgyiLines, 1);
      expect(report.unicodeLines, 1);
      expect(report.noMyanmarLines, 1);
      expect(report.isMixed, isTrue);
      expect(report.changedLines, greaterThanOrEqualTo(1));
      expect(lineEncodings(input).map((l) => l.encoding), [
        MyanmarEncoding.zawgyi,
        MyanmarEncoding.unicode,
        MyanmarEncoding.none,
      ]);
    });

    test('empty input report is zeroed', () {
      final r = analyzeConversion('', '');
      expect(r.totalLines, 0);
      expect(r.changedChars, 0);
    });
  });

  testWidgets('translation workspace side-by-side + quality + glossary', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('mm_trans_ui');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final manager = ModelManager(rootDir: tmp, catalog: fallbackCatalog);
    final dict = CustomDictionaryStore(
      file: File('${tmp.path}/custom_dictionary.json'),
    );
    // Real file IO must run outside the fake-async test zone.
    await tester.runAsync(() => dict.upsertGlossary('Smith', 'စမစ်'));
    await tester.pumpWidget(
      MaterialApp(
        home: TranslationScreen(
          translateService: TranslateService(modelManager: manager),
          historyStore: HistoryStore(file: File('${tmp.path}/history.json')),
          workDir: tmp,
          customDictionaryStore: dict,
          translateOverride: (t) async => 'မြန်မာ $t',
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Glossary · အဘိဓာန်'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Smith says hello.');
    await tester.tap(find.text('Translate · ပြန်'));
    // File IO in initState runs on the real event loop; pump frames
    // instead of pumpAndSettle which can wait on it forever.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('စမစ်'), findsWidgets);
    expect(find.text('Copy Myanmar'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Chip && w.label is Text && (w.label as Text).data != null,
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });
}
