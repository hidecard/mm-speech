import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/zawgyi_converter.dart';

// Sample pairs are the Rabbit Converter project's own published test
// strings (MIT) plus everyday phrases.
const zgMingalar = 'မဂၤလာပါ';
const uniMingalar = 'မင်္ဂလာပါ';
const zgLong =
    'သီဟိုဠ္မွ ဉာဏ္ႀကီးရွင္သည္ အာယုဝဍ္ဎနေဆးၫႊန္းစာကို ဇလြန္ေဈးေဘးဗာဒံပင္ထက္ အဓိ႒ာန္လ်က္ ဂဃနဏဖတ္ခဲ့သည္။';
const uniLong =
    'သီဟိုဠ်မှ ဉာဏ်ကြီးရှင်သည် အာယုဝဍ်ဎနဆေးညွှန်းစာကို ဇလွန်ဈေးဘေးဗာဒံပင်ထက် အဓိဋ္ဌာန်လျက် ဂဃနဏဖတ်ခဲ့သည်။';
const zgPali =
    'ေယဓမၼာ ေဟတုပၸဘဝါ ေတသံ ေဟတုံ တထာဂေတာ အာဟ ေတသၪၥ ေယာနိေရာေဓါ ဧဝံ ဝါဒီ မဟာသမေဏာ။';
const uniPali =
    'ယေဓမ္မာ ဟေတုပ္ပဘဝါ တေသံ ဟေတုံ တထာဂတော အာဟ တေသဉ္စ ယောနိရောဓေါ ဧဝံ ဝါဒီ မဟာသမဏော။';

void main() {
  group('zawgyiToUnicode', () {
    test('known phrases', () {
      expect(zawgyiToUnicode(zgMingalar), uniMingalar);
      expect(zawgyiToUnicode(zgLong), uniLong);
      expect(zawgyiToUnicode(zgPali), uniPali);
      expect(
        zawgyiToUnicode('Rabbit ကြန္ဗက္တာကို သိလား'),
        'Rabbit ကွန်ဗက်တာကို သိလား',
      );
    });
  });

  group('unicodeToZawgyi', () {
    test('known phrases', () {
      expect(unicodeToZawgyi(uniMingalar), zgMingalar);
      expect(unicodeToZawgyi(uniLong), zgLong);
      expect(unicodeToZawgyi(uniPali), zgPali);
      expect(
        unicodeToZawgyi('Rabbit ကွန်ဗက်တာကို သိလား'),
        'Rabbit ကြန္ဗက္တာကို သိလား',
      );
    });
  });

  group('round trip', () {
    test('unicode -> zawgyi -> unicode is stable', () {
      for (final s in [uniMingalar, uniLong, uniPali]) {
        expect(zawgyiToUnicode(unicodeToZawgyi(s)), s);
      }
    });
    test('zawgyi -> unicode -> zawgyi is stable', () {
      for (final s in [zgMingalar, zgLong, zgPali]) {
        expect(unicodeToZawgyi(zawgyiToUnicode(s)), s);
      }
    });
  });

  group('detectEncoding', () {
    test('detects zawgyi and unicode', () {
      expect(detectEncoding(zgLong), MyanmarEncoding.zawgyi);
      expect(detectEncoding(uniLong), MyanmarEncoding.unicode);
      expect(detectEncoding(zgPali), MyanmarEncoding.zawgyi);
      expect(detectEncoding(uniPali), MyanmarEncoding.unicode);
      expect(detectEncoding(zgMingalar), MyanmarEncoding.zawgyi);
      expect(detectEncoding(uniMingalar), MyanmarEncoding.unicode);
    });
    test('no myanmar text', () {
      expect(detectEncoding('Hello 123'), MyanmarEncoding.none);
      expect(detectEncoding(''), MyanmarEncoding.none);
    });
    test('ambiguous short word is unknown, not a guess', () {
      // ကာ is spelled identically in both encodings.
      expect(detectEncoding('ကာ'), MyanmarEncoding.unknown);
    });
  });

  group('untouched content', () {
    test('english, numbers, punctuation pass through both ways', () {
      const s = 'Hello, Mm Speech 2026! Price: 1,500 Ks (test).';
      expect(zawgyiToUnicode(s), s);
      expect(unicodeToZawgyi(s), s);
    });
    test('empty and long text', () {
      expect(zawgyiToUnicode(''), '');
      expect(unicodeToZawgyi(''), '');
      final long = List.filled(500, uniLong).join(' ');
      expect(zawgyiToUnicode(unicodeToZawgyi(long)), long);
    });
  });

  group('mixed + cleanup', () {
    test('normalizeMixedToUnicode converts only zawgyi lines', () {
      final mixed = '$uniMingalar\n$zgLong';
      expect(normalizeMixedToUnicode(mixed), '$uniMingalar\n$uniLong');
    });
    test('cleanupText collapses spaces and blank lines', () {
      expect(
        cleanupText('  မင်္ဂလာပါ   ကမ္ဘာ  \n\n\n\nနေကောင်းလား\u200B  '),
        'မင်္ဂလာပါ ကမ္ဘာ\n\nနေကောင်းလား',
      );
    });
  });
}
