import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/custom_dictionary.dart';
import 'package:mm_speech/core/dictation_text.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/ui/dictate_screen.dart';

class _InstalledAsr extends AsrService {
  _InstalledAsr(ModelManager manager, Directory dir)
    : super(modelManager: manager, appDir: dir);
  @override
  bool get modelInstalled => true;
}

void main() {
  group('voice commands', () {
    test('ပုဒ်မ and ကော်မာ become punctuation', () {
      expect(
        applyVoiceCommands(
          'မင်္ဂလာပါ ပုဒ်မ ဒီနေ့ ကောင်းပါတယ် ကော်မာ ကျေးဇူးပါ',
        ),
        'မင်္ဂလာပါ။ ဒီနေ့ ကောင်းပါတယ်၊ ကျေးဇူးပါ',
      );
    });

    test('question, newline and paragraph commands', () {
      expect(applyVoiceCommands('နေကောင်းလား မေးခွန်းအမှတ်'), 'နေကောင်းလား?');
      expect(
        applyVoiceCommands('တစ်ကြောင်း စာကြောင်းအသစ် နောက်ကြောင်း'),
        'တစ်ကြောင်း\nနောက်ကြောင်း',
      );
      expect(
        applyVoiceCommands('အပိုဒ်တစ် အသစ်စာပိုဒ် အပိုဒ်နှစ်'),
        'အပိုဒ်တစ်\n\nအပိုဒ်နှစ်',
      );
    });

    test('command inside a word is not mangled', () {
      expect(applyVoiceCommands('ပုဒ်မဆိုင်ရာ'), 'ပုဒ်မဆိုင်ရာ');
    });
  });

  group('auto punctuation', () {
    test('sentence-final particle gets ။', () {
      expect(
        applyAutoPunctuation('ကျွန်တော် ကျောင်းသွားပါတယ်'),
        'ကျွန်တော် ကျောင်းသွားပါတယ်။',
      );
      expect(applyAutoPunctuation('မနက်ဖြန် လာမယ်'), 'မနက်ဖြန် လာမယ်။');
    });

    test('question ending gets ?', () {
      expect(applyAutoPunctuation('ဒီနေ့ နေကောင်းလား'), 'ဒီနေ့ နေကောင်းလား?');
    });

    test('fragment and already-punctuated text unchanged', () {
      expect(applyAutoPunctuation('ကျောင်း'), 'ကျောင်း');
      expect(applyAutoPunctuation('ကောင်းပါတယ်။'), 'ကောင်းပါတယ်။');
    });
  });

  group('dictionary corrections', () {
    test('heard form replaced, longest first, latin case-insensitive', () {
      expect(
        applyDictionaryCorrections('အက်တူသင်း မှာ javascript သင်တယ်', {
          'အက်တူသင်း': 'AtuThin',
          'JavaScript': 'JavaScript',
          'javascript သင်': 'JavaScript သင်',
        }),
        'AtuThin မှာ JavaScript သင်တယ်',
      );
    });

    test('pipeline order: corrections, commands, punctuation', () {
      expect(
        processDictationChunk(
          'အက်တူသင်း ကောင်းပါတယ် ပုဒ်မ',
          corrections: {'အက်တူသင်း': 'AtuThin'},
        ),
        'AtuThin ကောင်းပါတယ်။',
      );
      expect(
        processDictationChunk('ကောင်းပါတယ်', autoPunctuation: false),
        'ကောင်းပါတယ်',
      );
    });

    test('join spacing', () {
      expect(joinDictationText('တစ်ခု။', 'နောက်ခု'), 'တစ်ခု။ နောက်ခု');
      expect(joinDictationText('တစ်ခု\n', 'နောက်ခု'), 'တစ်ခု\nနောက်ခု');
      expect(joinDictationText('', 'စ'), 'စ');
    });
  });

  group('corrections store section', () {
    test('persists separately and survives v1 file load', () async {
      final dir = await Directory.systemTemp.createTemp('dict_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/custom_dictionary.json');
      await file.writeAsString(
        '{"version":1,"entries":[{"word":"Hello","reading":"ဟဲလို"}]}',
      );
      final store = CustomDictionaryStore(file: file);
      await store.load();
      expect(store.lookup('hello'), 'ဟဲလို');
      expect(store.corrections, isEmpty);

      await store.upsertCorrection('အက်တူသင်း', 'AtuThin');
      final reopened = CustomDictionaryStore(file: file);
      await reopened.load();
      expect(reopened.lookup('hello'), 'ဟဲလို');
      expect(reopened.correctionsMap, {'အက်တူသင်း': 'AtuThin'});

      expect(await reopened.removeCorrection('အက်တူသင်း'), isTrue);
      expect(reopened.corrections, isEmpty);
      // Pronunciation entries untouched by correction removal.
      expect(reopened.lookup('hello'), 'ဟဲလို');
    });
  });

  testWidgets('dictate live UI renders phone and desktop, no overflow', (
    tester,
  ) async {
    // Real IO must not run inside the fake-async test zone.
    final dir = Directory.systemTemp.createTempSync('dictate_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    final manager = ModelManager(rootDir: dir, catalog: fallbackCatalog);
    for (final size in [const Size(360, 900), const Size(1280, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: DictateScreen(
            asrService: _InstalledAsr(manager, dir),
            modelManager: manager,
            historyStore: HistoryStore(file: File('${dir.path}/h.json')),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Start'), findsOneWidget);
      expect(find.textContaining('Auto punctuation'), findsOneWidget);
      expect(find.textContaining('Voice commands'), findsOneWidget);
      expect(find.textContaining('Custom dictionary'), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });
}
