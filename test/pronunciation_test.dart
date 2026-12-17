import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/custom_dictionary.dart';
import 'package:mm_speech/core/pronunciation.dart';

void main() {
  const engine = PronunciationEngine();

  group('default dictionary', () {
    test('exact required conversions', () {
      expect(engine.convert('Hello World'), 'ဟဲလို ဝါးလ်ဒ်');
      expect(engine.convert('Computer Software'), 'ကွန်ပျူတာ ဆော့ဖ်ဝဲ');
      expect(
        engine.convert('JavaScript Programming'),
        'ဂျာဗားစခရစ် ပရိုဂရမ်းမင်း',
      );
      expect(
        engine.convert(
          'Python Database Technology Application OpenAI Laravel '
          'React API Framework Development',
        ),
        'ပိုင်သွန် ဒေတာဘေ့စ် တက်ကနော်လော်ဂျီ အက်ပလီကေးရှင်း '
        'အိုးပင်းအေအိုင် လာရာဗဲလ် ရီအက် အေ ပီ အိုင် '
        'ဖရိမ်ဝေါ့ခ် ဒီဗဲလော့ပ်မန့်',
      );
    });

    test('common tech terms are present', () {
      for (final word in [
        'Flutter',
        'Dart',
        'Rust',
        'GitHub',
        'Internet',
        'Website',
        'Server',
        'Cloud',
        'AI',
        'ML',
        'UI',
        'UX',
        'CPU',
        'RAM',
        'Android',
        'Windows',
        'Linux',
        'macOS',
        'iPhone',
        'Google',
        'Facebook',
        'YouTube',
        'TikTok',
        'Email',
        'Password',
        'Login',
        'Download',
        'Upload',
        'Video',
        'Audio',
        'Photo',
        'Camera',
        'Phone',
        'Myanmar',
        'Yangon',
      ]) {
        expect(
          defaultPronunciationDictionary,
          contains(word.toLowerCase()),
          reason: word,
        );
        expect(engine.convert(word), isNot(word), reason: word);
      }
      expect(defaultPronunciationDictionary.length, greaterThanOrEqualTo(66));
    });

    test('case-insensitive matching', () {
      expect(engine.convert('hello HELLO Hello'), 'ဟဲလို ဟဲလို ဟဲလို');
      expect(engine.convert('JAVASCRIPT'), 'ဂျာဗားစခရစ်');
    });

    test('mixed Myanmar + English converts only English words', () {
      expect(
        engine.convert('မင်္ဂလာပါ Hello၊ ဒီနေ့ Computer သုံးမယ်။'),
        'မင်္ဂလာပါ ဟဲလို၊ ဒီနေ့ ကွန်ပျူတာ သုံးမယ်။',
      );
      final analysis = engine.analyze('မြန်မာ Hello World');
      expect(analysis.hasMyanmar, isTrue);
      expect(analysis.hasEnglish, isTrue);
      expect(analysis.englishWords, ['Hello', 'World']);
      expect(analysis.convertedWords, ['Hello', 'World']);
      expect(analysis.unknownWords, isEmpty);
    });

    test('unknown word unchanged in Auto', () {
      expect(engine.convert('Hello Zebra'), 'ဟဲလို Zebra');
      final analysis = engine.analyze('Hello Zebra');
      expect(analysis.unknownWords, ['Zebra']);
    });

    test('punctuation and hyphenated compounds', () {
      expect(engine.convert('Hello, World!'), 'ဟဲလို, ဝါးလ်ဒ်!');
      expect(engine.convert('Hello-World'), 'ဟဲလို-ဝါးလ်ဒ်');
      expect(engine.convert('computers'), 'ကွန်ပျူတာ');
    });
  });

  group('modes', () {
    test('Original mode unchanged, including numbers', () {
      const text = 'Hello World 123 https://example.com';
      expect(engine.convert(text, mode: PronunciationMode.original), text);
    });

    test('Myanmar Phonetic spells unknown acronyms', () {
      expect(
        engine.convert('XYZ', mode: PronunciationMode.myanmarPhonetic),
        'အိတ်စ် ဝိုင် ဇက်',
      );
      // Known acronyms still use the dictionary; unknown normal words
      // are not force-converted.
      expect(
        engine.convert('API Zebra', mode: PronunciationMode.myanmarPhonetic),
        'အေ ပီ အိုင် Zebra',
      );
      // Auto leaves the unknown acronym alone.
      expect(engine.convert('XYZ'), 'XYZ');
    });

    test('Custom mode applies only the custom dictionary', () {
      const custom = {'zebra': 'ဇီဘရာ'};
      expect(
        engine.convert(
          'Hello Zebra 123',
          mode: PronunciationMode.customOnly,
          customDictionary: custom,
        ),
        'Hello ဇီဘရာ 123',
      );
    });

    test('custom dictionary overrides default, case-insensitively', () {
      const custom = {'HELLO': 'ဟယ်လို'};
      expect(
        engine.convert('Hello hello', customDictionary: custom),
        'ဟယ်လို ဟယ်လို',
      );
    });
  });

  group('normalisation', () {
    test('integers to Myanmar reading', () {
      expect(engine.convert('0'), 'သုည');
      expect(engine.convert('5'), 'ငါး');
      expect(engine.convert('10'), 'တစ်ဆယ်');
      expect(engine.convert('11'), 'ဆယ့်တစ်');
      expect(engine.convert('123'), 'တစ်ရာ့နှစ်ဆယ့်သုံး');
      expect(engine.convert('1000'), 'တစ်ထောင်');
      expect(engine.convert('1,000'), 'တစ်ထောင်');
      expect(engine.convert('100000'), 'တစ်သိန်း');
      expect(engine.convert('1000000'), 'တစ်သန်း');
      expect(engine.convert('၂၀၂၆'), 'နှစ်ထောင့်နှစ်ဆယ့်ခြောက်');
      expect(engine.convert('အခန်း 123 ခု'), 'အခန်း တစ်ရာ့နှစ်ဆယ့်သုံး ခု');
    });

    test('decimals and percent', () {
      expect(engine.convert('3.14'), 'သုံး ဒသမ တစ် လေး');
      expect(engine.convert('50%'), 'ငါးဆယ် ရာခိုင်နှုန်း');
    });

    test('dates ISO and day/month/year', () {
      const expected = 'နှစ်ထောင့်နှစ်ဆယ့်ခြောက် ခုနှစ် ဒီဇင်ဘာလ ဆယ့်ခုနစ် ရက်';
      expect(engine.convert('2026-12-17'), expected);
      expect(engine.convert('17/12/2026'), expected);
      expect(engine.convert('နေ့စွဲ 2026-12-17 ပါ'), 'နေ့စွဲ $expected ပါ');
    });

    test('URL spoken form', () {
      expect(
        engine.convert('https://example.com'),
        'အိတ်ချ်တီတီပီအက်စ် ကော်လံ စလက်ရှ် စလက်ရှ် အစ်ဇမ်ပယ် ဒေါ့ ကွန်',
      );
      expect(
        engine.convert('www.google.com'),
        'ဒဗလျူ ဒဗလျူ ဒဗလျူ ဒေါ့ ဂူဂဲလ် ဒေါ့ ကွန်',
      );
    });

    test('email spoken form', () {
      expect(engine.convert('a@b.com'), 'အေ အတ် ဘီ ဒေါ့ ကွန်');
      expect(engine.convert('hello@gmail.com'), 'ဟဲလို အတ် ဂျီမေးလ် ဒေါ့ ကွန်');
    });
  });

  group('CustomDictionaryStore', () {
    late Directory tmp;
    late File file;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_speech_dict');
      file = File('${tmp.path}/custom_dictionary.json');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('CRUD, search and persistence', () async {
      final store = CustomDictionaryStore(file: file);
      await store.load();
      expect(store.isEmpty, isTrue);

      await store.upsert('Zebra', 'ဇီဘရာ');
      await store.upsert('Hello', 'ဟယ်လို');
      expect(store.length, 2);
      expect(store.lookup('zebra'), 'ဇီဘရာ');
      expect(store.lookup('HELLO'), 'ဟယ်လို');
      expect(store.search('zeb').single.word, 'Zebra');
      expect(store.search('ဇီ').single.word, 'Zebra');
      expect(store.search('').length, 2);

      // Upsert replaces case-insensitively, keeping one entry.
      await store.upsert('HELLO', 'ဟဲလို အသစ်');
      expect(store.length, 2);
      expect(store.lookup('hello'), 'ဟဲလို အသစ်');

      await store.update('Zebra', 'Giraffe', 'ဂျီရက်ဖ်');
      expect(store.lookup('zebra'), isNull);
      expect(store.lookup('giraffe'), 'ဂျီရက်ဖ်');

      expect(await store.remove('giraffe'), isTrue);
      expect(await store.remove('giraffe'), isFalse);

      // Persisted to disk: a fresh store reads the same entries.
      final reloaded = CustomDictionaryStore(file: file);
      await reloaded.load();
      expect(reloaded.length, 1);
      expect(reloaded.lookup('hello'), 'ဟဲလို အသစ်');
      expect(reloaded.asMap, {'HELLO': 'ဟဲလို အသစ်'});
    });

    test('JSON export/import round-trip', () async {
      final store = CustomDictionaryStore(file: file);
      await store.upsert('Hello', 'ဟယ်လို');
      await store.upsert('Zebra', 'ဇီဘရာ');
      final exported = store.exportJson();

      final other = CustomDictionaryStore(file: File('${tmp.path}/other.json'));
      expect(await other.importJson(exported), 2);
      expect(other.entries, store.entries);
      expect(other.exportJson(), exported);

      // Plain map shape also imports, merging by default.
      expect(await other.importJson('{"Cat":"ကက်"}'), 1);
      expect(other.length, 3);
      // Replace mode drops existing entries.
      expect(await other.importJson('{"Dog":"ဒေါ့"}', replace: true), 1);
      expect(other.length, 1);
      expect(other.lookup('dog'), 'ဒေါ့');
    });

    test('invalid import throws and keeps dictionary', () async {
      final store = CustomDictionaryStore(file: file);
      await store.upsert('Hello', 'ဟယ်လို');
      await expectLater(store.importJson('not json'), throwsFormatException);
      await expectLater(
        store.importJson('{"entries":[{"word":""}]}'),
        throwsFormatException,
      );
      expect(store.length, 1);
    });

    test('corrupt file loads as empty', () async {
      await file.writeAsString('{broken');
      final store = CustomDictionaryStore(file: file);
      await store.load();
      expect(store.isEmpty, isTrue);
    });

    test('empty word or reading rejected', () async {
      final store = CustomDictionaryStore(file: file);
      await expectLater(store.upsert('  ', 'ဟဲလို'), throwsArgumentError);
      await expectLater(store.upsert('Hello', ' '), throwsArgumentError);
    });
  });
}
