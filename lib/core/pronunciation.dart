/// Smart Pronunciation Engine (P0): turns mixed Myanmar/English text
/// into the reading text the Burmese TTS voice should actually speak.
///
/// English words found in the default dictionary (or the user's custom
/// dictionary, which always wins) are replaced with Myanmar phonetics,
/// e.g. `Hello World` → `ဟဲလို ဝါးလ်ဒ်`. Numbers, dates, URLs and
/// e-mail addresses are normalised to spoken Myanmar in the Auto and
/// Myanmar Phonetic modes. Unknown English words are never guessed at
/// in Auto mode — they are left exactly as typed; Myanmar Phonetic mode
/// additionally spells unknown ALL-CAPS acronyms letter by letter.
///
/// Pure Dart, no I/O: the custom dictionary is passed in as a plain
/// map (see `custom_dictionary.dart` for storage), so this is fully
/// unit-testable.
library;

/// How English text is pronounced.
enum PronunciationMode {
  /// Default + custom dictionary and normalisation; unknown English
  /// words are left as-is.
  auto,

  /// Like [auto], plus unknown acronyms (ALL-CAPS words) are spelled
  /// letter by letter in Myanmar, e.g. `XYZ` → `အိတ်စ် ဝိုင် ဇက်`.
  myanmarPhonetic,

  /// No conversion at all — the text is spoken exactly as typed.
  original,

  /// Only the user's custom dictionary is applied (no default
  /// dictionary, no number/date/URL normalisation).
  customOnly,
}

extension PronunciationModeLabel on PronunciationMode {
  String get label => switch (this) {
    PronunciationMode.auto => 'Auto · အလိုအလျောက်',
    PronunciationMode.myanmarPhonetic => 'Myanmar Phonetic · မြန်မာအသံထွက်',
    PronunciationMode.original => 'Original · မူရင်း',
    PronunciationMode.customOnly => 'Custom · စိတ်ကြိုက်',
  };
}

/// Result of analysing one piece of text.
class PronunciationAnalysis {
  const PronunciationAnalysis({
    required this.original,
    required this.reading,
    required this.englishWords,
    required this.convertedWords,
    required this.unknownWords,
    required this.hasMyanmar,
    this.segments = const [],
  });

  /// Text exactly as typed.
  final String original;

  /// Text the TTS voice should read.
  final String reading;

  /// English words detected, in order of first appearance.
  final List<String> englishWords;

  /// Detected words that were converted to Myanmar phonetics.
  final List<String> convertedWords;

  /// Detected words left unchanged (not in any dictionary).
  final List<String> unknownWords;

  /// Whether the text contains any Myanmar script.
  final bool hasMyanmar;
  final List<TextSegment> segments;

  bool get hasEnglish => englishWords.isNotEmpty;
  bool get changed => reading != original;
}

enum TextSegmentKind { myanmar, english, number, technical, punctuation, other }

class TextSegment {
  const TextSegment(this.kind, this.text, this.reading);
  final TextSegmentKind kind;
  final String text;
  final String reading;
}

/// Default English → Myanmar-phonetic dictionary. Keys are lowercase;
/// matching is case-insensitive. A custom entry with the same word
/// overrides the reading here.
const Map<String, String> defaultPronunciationDictionary = {
  // Required core vocabulary.
  'hello': 'ဟဲလို',
  'computer': 'ကွန်ပျူတာ',
  'software': 'ဆော့ဖ်ဝဲ',
  'programming': 'ပရိုဂရမ်းမင်း',
  'javascript': 'ဂျာဗားစခရစ်',
  'python': 'ပိုင်သွန်',
  'database': 'ဒေတာဘေ့စ်',
  'technology': 'တက်ကနော်လော်ဂျီ',
  'application': 'အက်ပလီကေးရှင်း',
  'openai': 'အိုးပင်းအေအိုင်',
  'laravel': 'လာရာဗဲလ်',
  'react': 'ရီအက်',
  'api': 'အေ ပီ အိုင်',
  'world': 'ဝါးလ်ဒ်',
  'framework': 'ဖရိမ်ဝေါ့ခ်',
  'development': 'ဒီဗဲလော့ပ်မန့်',
  // Common tech terms.
  'flutter': 'ဖလတ်တာ',
  'dart': 'ဒါတ်',
  'rust': 'ရပ်စ်',
  'github': 'ဂစ်ဟပ်',
  'git': 'ဂစ်',
  'internet': 'အင်တာနက်',
  'website': 'ဝဘ်ဆိုက်',
  'web': 'ဝဘ်',
  'server': 'ဆာဗာ',
  'cloud': 'ကလောက်ဒ်',
  'ai': 'အေအိုင်',
  'ml': 'အမ်အယ်လ်',
  'ui': 'ယူအိုင်',
  'ux': 'ယူအိတ်စ်',
  'cpu': 'စီပီယူ',
  'ram': 'ရမ်',
  'android': 'အန်းဒရွိုက်',
  'windows': 'ဝင်းဒိုး',
  'linux': 'လင်းနပ်စ်',
  'macos': 'မက်အိုအက်စ်',
  'iphone': 'အိုင်ဖုန်း',
  'google': 'ဂူဂဲလ်',
  'facebook': 'ဖေ့စ်ဘွတ်',
  'youtube': 'ယူကျုဘ်',
  'tiktok': 'တစ်တော့',
  'email': 'အီးမေးလ်',
  'gmail': 'ဂျီမေးလ်',
  'telegram': 'တယ်လီဂရမ်',
  'whatsapp': 'ဝပ်စ်အက်ပ်',
  'messenger': 'မက်ဆင်ဂျာ',
  'e-mail': 'အီးမေးလ်',
  'password': 'ပတ်စ်ဝါဒ်',
  'login': 'လော့ဂ်အင်',
  'logout': 'လော့ဂ်အောက်',
  'download': 'ဒေါင်းလုပ်',
  'upload': 'အပ်လုပ်',
  'video': 'ဗီဒီယို',
  'audio': 'အော်ဒီယို',
  'photo': 'ဖိုတို',
  'camera': 'ကင်မရာ',
  'phone': 'ဖုန်း',
  'myanmar': 'မြန်မာ',
  'yangon': 'ရန်ကုန်',
  'chatgpt': 'ချက်ဂျီပီတီ',
  'gpt': 'ဂျီပီတီ',
  'html': 'အိတ်ချ်တီအမ်အယ်လ်',
  'css': 'စီအက်စ်အက်စ်',
  'php': 'ပီအိတ်ချ်ပီ',
  'java': 'ဂျာဗား',
  'kotlin': 'ကော့တလင်',
  'swift': 'ဆွစ်ဖ်',
  'typescript': 'တိုက်ပ်စခရစ်',
  'node': 'နုတ်',
  'nodejs': 'နုတ်ဂျေအက်စ်',
  'sql': 'အက်စ်ကျူအယ်လ်',
  'mysql': 'မိုင်အက်စ်ကျူအယ်လ်',
  'firebase': 'ဖိုင်ယာဘေ့စ်',
  'wifi': 'ဝိုင်ဖိုင်',
  'wi-fi': 'ဝိုင်ဖိုင်',
  'bluetooth': 'ဘလူးတူသ်',
  'laptop': 'လက်ပ်တော့',
  'mobile': 'မိုဘိုင်း',
  'app': 'အက်ပ်',
  'online': 'အွန်လိုင်း',
  'data': 'ဒေတာ',
  'file': 'ဖိုင်',
  'folder': 'ဖိုလ်ဒါ',
  'user': 'ယူဇာ',
  'account': 'အကောင့်',
  'message': 'မက်ဆေ့ချ်',
  'call': 'ကော',
  'music': 'မြူးဇစ်',
  'game': 'ဂိမ်း',
  'code': 'ကုဒ်',
  'bug': 'ဘဂ်',
  'error': 'အယ်ရာ',
  'update': 'အပ်ဒိတ်',
  'version': 'ဗားရှင်း',
  'free': 'ဖရီး',
  'pro': 'ပရို',
  'premium': 'ပရီမီယံ',
  'english': 'အင်္ဂလိပ်',
  'burmese': 'မြန်မာ',
  'thanks': 'သင့်ခ်စ်',
  'please': 'ပလိစ်',
  'yes': 'ယက်စ်',
  'no': 'နိုး',
  'ok': 'အိုကေ',
  'example': 'အစ်ဇမ်ပယ်',
  'test': 'တက်စ်',
  'model': 'မော်ဒယ်',
  'voice': 'ဗွိုက်စ်',
  'text': 'တက်စ်တ်',
  'speech': 'စပီချ်',
  'translate': 'ထရန်စလိတ်',
  'dictionary': 'ဒစ်ရှင်နရီ',
  'mp3': 'အမ်ပီသရီး',
  'mp4': 'အမ်ပီဖိုး',
  'pdf': 'ပီဒီအက်ဖ်',
  'usb': 'ယူအက်စ်ဘီ',
  'keyboard': 'ကီးဘုတ်',
  'screen': 'စခရင်',
  'battery': 'ဘက်ထရီ',
  'network': 'နက်ဝေါ့ခ်',
  'security': 'စီကျူရတီ',
  'design': 'ဒီဇိုင်း',
  'developer': 'ဒီဗဲလော့ပါ',
  'program': 'ပရိုဂရမ်',
  'system': 'စစ်စတမ်',
  'digital': 'ဒစ်ဂျစ်တယ်',
  'smart': 'စမတ်',
  'learning': 'လားနင်း',
  'education': 'အက်ဂျူကေးရှင်း',
  'student': 'စတူးဒင့်',
  'teacher': 'တီချာ',
  'school': 'စကူး',
  'book': 'ဘွတ်',
  'home': 'ဟုမ်း',
  'work': 'ဝါ့ခ်',
  'time': 'တိုင်း',
  'day': 'ဒေး',
  'today': 'တူဒေး',
  'tomorrow': 'တူမောရိုး',
  'good': 'ဂွတ်',
  'morning': 'မောနင်း',
  'night': 'နိုက်',
  'welcome': 'ဝဲလ်ကမ်း',
  'name': 'နိမ်း',
  'address': 'အက်ဒရက်စ်',
  'project': 'ပရောဂျက်',
  'meeting': 'မီတင်',
  'deadline': 'ဒက်လိုင်း',
  'release': 'ရီလိစ်',
  'feature': 'ဖီချာ',
  'bugfix': 'ဘဂ်ဖစ်',
  'frontend': 'ဖရန့်အန်း',
  'backend': 'ဘက်အန်း',
  'fullstack': 'ဖူးစတက်',
  'subtitle': 'စာတန်းထိုး',
  'transcribe': 'စာထုတ်',
  'dictate': 'အသံပြော',
  'studio': 'စတူဒီယို',
  'workspace': 'လုပ်ငန်းခွင်',
  'dashboard': 'ဒက်ရှ်ဘုတ်',
  'export': 'ထုတ်ယူ',
  'import': 'သွင်းယူ',
  'settings': 'ဆက်တင်',
  'offline': 'အော့ဖ်လိုင်း',
  'mr': 'မစ္စတာ',
  'mrs': 'မစ္စက်',
  'dr': 'ဒေါက်တာ',
  'etc': 'စသည်ဖြင့်',
  'vs': 'နှင့်',
  'approx': 'ခန့်မှန်း',
};

/// Myanmar names of the English letters, for spelling acronyms and
/// short URL/e-mail parts.
const Map<String, String> englishLetterNames = {
  'a': 'အေ',
  'b': 'ဘီ',
  'c': 'စီ',
  'd': 'ဒီ',
  'e': 'အီး',
  'f': 'အက်ဖ်',
  'g': 'ဂျီ',
  'h': 'အိတ်ချ်',
  'i': 'အိုင်',
  'j': 'ဂျေ',
  'k': 'ကေ',
  'l': 'အယ်လ်',
  'm': 'အမ်',
  'n': 'အန်',
  'o': 'အို',
  'p': 'ပီ',
  'q': 'ကျူ',
  'r': 'အာ',
  's': 'အက်စ်',
  't': 'တီ',
  'u': 'ယူ',
  'v': 'ဗွီ',
  'w': 'ဒဗလျူ',
  'x': 'အိတ်စ်',
  'y': 'ဝိုင်',
  'z': 'ဇက်',
};

const _digitWords = [
  'သုည',
  'တစ်',
  'နှစ်',
  'သုံး',
  'လေး',
  'ငါး',
  'ခြောက်',
  'ခုနစ်',
  'ရှစ်',
  'ကိုး',
];

const _monthNames = [
  'ဇန်နဝါရီ',
  'ဖေဖော်ဝါရီ',
  'မတ်',
  'ဧပြီ',
  'မေ',
  'ဇွန်',
  'ဇူလိုင်',
  'ဩဂုတ်',
  'စက်တင်ဘာ',
  'အောက်တိုဘာ',
  'နိုဝင်ဘာ',
  'ဒီဇင်ဘာ',
];

/// Spoken Myanmar for an integer, e.g. 123 → `တစ်ရာ့နှစ်ဆယ့်သုံး`,
/// 1000000 → `တစ်သန်း`. Handles any non-negative int (ကုဋေ = 10⁷
/// groups above that); negative values get an `အနှုတ်` prefix.
String myanmarNumberReading(int value) =>
    // BigInt internally: -(-9223372036854775808) overflows int and
    // recursed forever; the magnitude is not representable as int.
    _myanmarBigNumberReading(BigInt.from(value));

String _myanmarBigNumberReading(BigInt value) {
  if (value < BigInt.zero) {
    return 'အနှုတ် ${_myanmarBigNumberReading(-value)}';
  }
  if (value == BigInt.zero) return _digitWords[0];
  if (value >= BigInt.from(10000000)) {
    final high = value ~/ BigInt.from(10000000);
    final rest = value % BigInt.from(10000000);
    final head = '${_myanmarBigNumberReading(high)}ကုဋေ';
    return rest == BigInt.zero
        ? head
        : '$head ${_myanmarBigNumberReading(rest)}';
  }
  final intValue = value.toInt();
  // (place value, unit word, takes the ့ liaison before a smaller part)
  const places = <(int, String, bool)>[
    (1000000, 'သန်း', false),
    (100000, 'သိန်း', false),
    (10000, 'သောင်း', false),
    (1000, 'ထောင်', true),
    (100, 'ရာ', true),
    (10, 'ဆယ်', true),
    (1, '', false),
  ];
  final parts = <(String, bool)>[];
  var rest = intValue;
  for (final (place, unit, liaison) in places) {
    final digit = rest ~/ place;
    if (digit == 0) continue;
    rest -= digit * place;
    // 10 is တစ်ဆယ် in careful reading but plain ဆယ် before a unit
    // (ဆယ့်တစ် = 11); keep တစ်ဆယ် only when it stands alone at 10.
    final word = place == 10 && digit == 1 && intValue % 10 != 0
        ? 'ဆယ်'
        : '${_digitWords[digit]}$unit';
    parts.add((word, liaison));
  }
  final buf = StringBuffer();
  for (var i = 0; i < parts.length; i++) {
    final (word, liaison) = parts[i];
    final hasNext = i + 1 < parts.length;
    if (hasNext && liaison) {
      // တစ်ရာ့နှစ်ဆယ့်သုံး — joined, no space. The ့ goes before a
      // trailing asat: ဆယ် → ဆယ့်, ထောင် → ထောင့်.
      buf.write(
        word.endsWith('\u103A')
            ? '${word.substring(0, word.length - 1)}\u1037\u103A'
            : '$word\u1037',
      );
    } else {
      buf.write(word);
      if (hasNext) {
        buf.write(' ');
      }
    }
  }
  return buf.toString();
}

/// Spoken Myanmar for a decimal string such as `3.14` →
/// `သုံး ဒသမ တစ် လေး` (fraction read digit by digit).
String myanmarDecimalReading(String text) {
  final dot = text.indexOf('.');
  if (dot < 0) {
    final value = int.tryParse(text.replaceAll(',', ''));
    return value == null ? text : myanmarNumberReading(value);
  }
  final whole = text.substring(0, dot).replaceAll(',', '');
  final fraction = text.substring(dot + 1);
  final wholeValue = whole.isEmpty ? 0 : int.tryParse(whole);
  final head = wholeValue == null ? whole : myanmarNumberReading(wholeValue);
  final tail = fraction
      .split('')
      .map((d) {
        final digit = int.tryParse(d);
        return digit == null ? d : _digitWords[digit];
      })
      .join(' ');
  return '$head ဒသမ $tail';
}

/// The pronunciation engine. Stateless; create one and reuse it.
class PronunciationEngine {
  const PronunciationEngine();

  // Token precedence: URL and e-mail first (they contain dots and
  // digits), then dates, then numbers, then English words. Everything
  // else (Myanmar text, spaces, punctuation) passes through verbatim.
  static final _tokenPattern = RegExp(
    r'(?<url>https?://[^\s]+|www\.[^\s]+)'
    r'|(?<email>[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})'
    r'|(?<isoDate>\d{4}-\d{1,2}-\d{1,2})'
    r'|(?<dmyDate>\d{1,2}[/-]\d{1,2}[/-]\d{4})'
    r'|(?<time>\d{1,2}:\d{2}(?::\d{2})?\s?(?:AM|PM|am|pm)?)'
    r'|(?<version>[vV]\d+(?:\.\d+){1,3})'
    r'|(?<currency>(?:\$|USD|MMK|Ks\.?)\s?[0-9][0-9,]*(?:\.[0-9]+)?)'
    r'|(?<number>[0-9၀-၉][0-9၀-၉,]*(?:\.[0-9၀-၉]+)?%?)'
    r"|(?<word>[A-Za-z][A-Za-z0-9]*(?:'[A-Za-z]+)?(?:-[A-Za-z][A-Za-z0-9]*)*)",
  );

  static final _myanmarPattern = RegExp(r'[က-႟]');

  /// Convert [text] to its reading form.
  ///
  /// [customDictionary] maps English words to Myanmar readings;
  /// matching is case-insensitive and custom entries override the
  /// default dictionary.
  String convert(
    String text, {
    PronunciationMode mode = PronunciationMode.auto,
    Map<String, String> customDictionary = const {},
  }) => analyze(text, mode: mode, customDictionary: customDictionary).reading;

  /// Analyse [text]: detect English words and produce the reading.
  PronunciationAnalysis analyze(
    String text, {
    PronunciationMode mode = PronunciationMode.auto,
    Map<String, String> customDictionary = const {},
  }) {
    final custom = <String, String>{
      for (final e in customDictionary.entries)
        e.key.trim().toLowerCase(): e.value,
    }..removeWhere((k, v) => k.isEmpty || v.trim().isEmpty);

    final englishWords = <String>[];
    final converted = <String>[];
    final unknown = <String>[];
    final segments = <TextSegment>[];
    void note(List<String> list, String word) {
      if (!list.contains(word)) list.add(word);
    }

    if (mode == PronunciationMode.original) {
      for (final m in _tokenPattern.allMatches(text)) {
        final word = m.namedGroup('word');
        if (word != null) {
          note(englishWords, word);
          note(unknown, word);
        }
      }
      return PronunciationAnalysis(
        original: text,
        reading: text,
        englishWords: englishWords,
        convertedWords: const [],
        unknownWords: unknown,
        hasMyanmar: _myanmarPattern.hasMatch(text),
        segments: _segmentPlain(text),
      );
    }

    final normalize = mode != PronunciationMode.customOnly;
    final out = StringBuffer();
    var cursor = 0;
    for (final match in _tokenPattern.allMatches(text)) {
      final gap = text.substring(cursor, match.start);
      if (gap.isNotEmpty) {
        // Boundary spacing: Myanmar glued to converted English
        // (Reactနဲ့ / ဒီနေ့React) needs a pause for TTS.
        final needsSpace =
            gap.trim().isNotEmpty &&
            _myanmarPattern.hasMatch(gap[0]) &&
            !'။၊'.contains(gap[0]) &&
            out.isNotEmpty &&
            !out.toString().endsWith(' ') &&
            !out.toString().endsWith('\n');
        if (needsSpace) out.write(' ');
        out.write(gap);
        segments.addAll(_segmentPlain(gap));
      }
      cursor = match.end;
      final token = match.group(0)!;

      final time = match.namedGroup('time');
      final version = match.namedGroup('version');
      final currency = match.namedGroup('currency');
      final url = match.namedGroup('url');
      final email = match.namedGroup('email');
      final isoDate = match.namedGroup('isoDate');
      final dmyDate = match.namedGroup('dmyDate');
      final number = match.namedGroup('number');
      final word = match.namedGroup('word');

      String reading;
      TextSegmentKind kind;
      if (time != null && normalize) {
        reading = _timeReading(time);
        kind = TextSegmentKind.number;
      } else if (version != null && normalize) {
        reading = _versionReading(version);
        kind = TextSegmentKind.technical;
      } else if (currency != null && normalize) {
        reading = _currencyReading(currency);
        kind = TextSegmentKind.number;
      } else if (url != null && normalize) {
        reading = _urlReading(url, custom);
        kind = TextSegmentKind.technical;
      } else if (email != null && normalize) {
        reading = _emailReading(email, custom);
        kind = TextSegmentKind.technical;
      } else if ((isoDate != null || dmyDate != null) && normalize) {
        reading = _dateReading(token) ?? token;
        kind = TextSegmentKind.number;
      } else if (number != null && normalize) {
        reading = _numberReading(token);
        kind = TextSegmentKind.number;
      } else if (word != null) {
        note(englishWords, word);
        final r = _wordReading(word, mode, custom);
        kind =
            defaultPronunciationDictionary.containsKey(word.toLowerCase()) ||
                custom.containsKey(word.toLowerCase())
            ? TextSegmentKind.technical
            : TextSegmentKind.english;
        if (r == null) {
          note(unknown, word);
          reading = word;
        } else {
          note(converted, word);
          reading = r;
        }
      } else {
        reading = token;
        kind = TextSegmentKind.other;
      }
      // Space before converted token glued to Myanmar, and after it
      // when Myanmar follows immediately.
      final before = out.toString();
      if (before.isNotEmpty &&
          !before.endsWith(' ') &&
          !before.endsWith('\n') &&
          _myanmarPattern.hasMatch(before[before.length - 1]) &&
          reading != token) {
        out.write(' ');
      }
      out.write(reading);
      final rest = text.substring(match.end);
      if (rest.isNotEmpty &&
          _myanmarPattern.hasMatch(rest[0]) &&
          !'။၊'.contains(rest[0]) &&
          reading != token &&
          !reading.endsWith(' ')) {
        out.write(' ');
      }
      segments.add(TextSegment(kind, token, reading));
    }
    final tail = text.substring(cursor);
    out.write(tail);
    if (tail.isNotEmpty) segments.addAll(_segmentPlain(tail));

    return PronunciationAnalysis(
      original: text,
      reading: out.toString(),
      englishWords: englishWords,
      convertedWords: converted,
      unknownWords: unknown,
      hasMyanmar: _myanmarPattern.hasMatch(text),
      segments: segments,
    );
  }

  List<TextSegment> _segmentPlain(String text) {
    final out = <TextSegment>[];
    final buf = StringBuffer();
    TextSegmentKind? cur;
    void flush() {
      if (buf.isNotEmpty && cur != null) {
        out.add(TextSegment(cur, buf.toString(), buf.toString()));
        buf.clear();
      }
    }

    for (final ch in text.split('')) {
      final k = _myanmarPattern.hasMatch(ch)
          ? TextSegmentKind.myanmar
          : RegExp(r'[\s။၊,.!?;:]').hasMatch(ch)
          ? TextSegmentKind.punctuation
          : TextSegmentKind.other;
      if (cur != null && k != cur) flush();
      cur = k;
      buf.write(ch);
    }
    flush();
    return out;
  }

  /// Public segmentation (normalization → detection → segments).
  List<TextSegment> segment(
    String text, {
    PronunciationMode mode = PronunciationMode.auto,
    Map<String, String> customDictionary = const {},
  }) => analyze(text, mode: mode, customDictionary: customDictionary).segments;

  String _timeReading(String t) {
    final m = RegExp(
      r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s?(AM|PM|am|pm)?$',
    ).firstMatch(t.trim());
    if (m == null) return t;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return t;
    final suffix = m.group(4);
    final period = suffix == null
        ? ''
        : (suffix.toLowerCase() == 'am' ? 'မနက် ' : 'ညနေ ');
    final hour = suffix != null && h > 12 ? h - 12 : h;
    return '$period${myanmarNumberReading(hour)} နာရီ${min == 0 ? '' : ' ${myanmarNumberReading(min)} မိနစ်'}';
  }

  String _versionReading(String v) =>
      'ဗားရှင်း ${v.substring(1).split('.').map((p) => myanmarNumberReading(int.tryParse(p) ?? 0)).join(' ဒသမ ')}';

  String _currencyReading(String c) {
    final m = RegExp(
      r'^(\$|USD|MMK|Ks\.?)\s?([0-9,]+(?:\.[0-9]+)?)$',
    ).firstMatch(c.trim());
    if (m == null) return c;
    final unit = (m.group(1) == r'$' || m.group(1) == 'USD')
        ? 'ဒေါ်လာ'
        : 'ကျပ်';
    return '${myanmarDecimalReading(m.group(2)!)} $unit';
  }

  /// Reading for one English word, or null to leave it unchanged.
  String? _wordReading(
    String word,
    PronunciationMode mode,
    Map<String, String> custom,
  ) {
    final lower = word.toLowerCase();
    final customHit = custom[lower];
    if (customHit != null) return customHit;
    if (mode == PronunciationMode.customOnly) {
      // Hyphenated custom entries are matched whole above; also allow
      // a custom reading for each part, e.g. custom "world" inside
      // "Hello-World" while "Hello" stays untouched.
      if (word.contains('-')) {
        final parts = word.split('-');
        if (parts.any((p) => custom.containsKey(p.toLowerCase()))) {
          return parts.map((p) => custom[p.toLowerCase()] ?? p).join('-');
        }
      }
      return null;
    }

    final direct = defaultPronunciationDictionary[lower];
    if (direct != null) return direct;

    // Possessive / plural of a known word: computers → ကွန်ပျူတာ,
    // computer's → ကွန်ပျူတာ.
    for (final suffix in const ["'s", 'es', 's']) {
      if (lower.endsWith(suffix) && lower.length > suffix.length) {
        final base = lower.substring(0, lower.length - suffix.length);
        final hit = custom[base] ?? defaultPronunciationDictionary[base];
        if (hit != null) return hit;
      }
    }

    // Known word + digits: iPhone15 → အိုင်ဖုန်း ဆယ့်ငါး.
    final alphaDigits = RegExp(r'^([A-Za-z]+)(\d+)$').firstMatch(word);
    if (alphaDigits != null) {
      final base = alphaDigits.group(1)!.toLowerCase();
      final hit = custom[base] ?? defaultPronunciationDictionary[base];
      final digits = int.tryParse(alphaDigits.group(2)!);
      if (hit != null && digits != null) {
        return '$hit ${myanmarNumberReading(digits)}';
      }
    }

    // Hyphenated compound of known/unknown parts: Hello-World.
    if (word.contains('-')) {
      final parts = word.split('-');
      var any = false;
      final readings = parts.map((part) {
        final reading = _wordReading(part, mode, custom);
        if (reading != null) any = true;
        return reading ?? part;
      }).toList();
      if (any) return readings.join('-');
      return null;
    }

    // CamelCase compound: ReactProject / OpenAIChat → split parts.
    if (RegExp(r'[a-z][A-Z]').hasMatch(word)) {
      final parts = word
          .replaceAllMapped(
            RegExp(r'(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])'),
            (_) => ' ',
          )
          .split(' ');
      if (parts.length > 1) {
        var any = false;
        final readings = parts.map((part) {
          final r = _wordReading(part, mode, custom);
          if (r != null) any = true;
          return r ?? part;
        }).toList();
        if (any) return readings.join(' ');
      }
    }

    // Myanmar Phonetic mode spells unknown acronyms letter by letter.
    if (mode == PronunciationMode.myanmarPhonetic &&
        word.length >= 2 &&
        word == word.toUpperCase() &&
        RegExp(r'^[A-Z]+$').hasMatch(word)) {
      return spellLetters(word);
    }
    return null;
  }

  /// `XYZ` → `အိတ်စ် ဝိုင် ဇက်`.
  String spellLetters(String letters) => letters
      .toLowerCase()
      .split('')
      .map((c) => englishLetterNames[c] ?? c)
      .join(' ');

  String _numberReading(String token) {
    var text = token;
    var percent = false;
    if (text.endsWith('%')) {
      percent = true;
      text = text.substring(0, text.length - 1);
    }
    // Myanmar digits → ASCII for parsing.
    text = text.replaceAllMapped(RegExp(r'[၀-၉]'), (m) {
      return '${m.group(0)!.codeUnitAt(0) - 0x1040}';
    });
    // A trailing comma is sentence punctuation, not a thousands sep.
    var suffix = '';
    while (text.endsWith(',')) {
      suffix = ',$suffix';
      text = text.substring(0, text.length - 1);
    }
    final reading = text.contains('.')
        ? myanmarDecimalReading(text)
        : () {
            final value = int.tryParse(text.replaceAll(',', ''));
            return value == null ? token : myanmarNumberReading(value);
          }();
    return percent ? '$reading ရာခိုင်နှုန်း$suffix' : '$reading$suffix';
  }

  /// `2026-12-17` and `17/12/2026` → `နှစ်ထောင့်နှစ်ဆယ့်ခြောက် ခုနှစ်
  /// ဒီဇင်ဘာလ ဆယ့်ခုနစ် ရက်`. Null when the date is not plausible.
  String? _dateReading(String token) {
    final parts = token.split(RegExp(r'[/-]')).map(int.tryParse).toList();
    if (parts.length != 3 || parts.any((p) => p == null)) return null;
    final (year, month, day) = token.indexOf('-') == 4
        ? (parts[0]!, parts[1]!, parts[2]!)
        : (parts[2]!, parts[1]!, parts[0]!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    // Reject impossible dates (2026-02-31) — read literally instead.
    final probe = DateTime.utc(year, month, day);
    if (probe.year != year || probe.month != month || probe.day != day) {
      return null;
    }
    return '${myanmarNumberReading(year)} ခုနှစ် '
        '${_monthNames[month - 1]}လ ${myanmarNumberReading(day)} ရက်';
  }

  /// One label of a URL/e-mail (domain part, path segment, local part):
  /// dictionary first, short labels spelled, longer unknown labels
  /// left as typed rather than guessed.
  String _labelReading(String label, Map<String, String> custom) {
    if (label.isEmpty) return label;
    final lower = label.toLowerCase();
    final hit = custom[lower] ?? defaultPronunciationDictionary[lower];
    if (hit != null) return hit;
    const tlds = {
      'com': 'ကွန်',
      'org': 'အော်ဂ်',
      'net': 'နက်',
      'mm': 'အမ်အမ်',
      'io': 'အိုင်အို',
      'dev': 'ဒဲဗ်',
      'gov': 'ဂေါ့ဗ်',
      'edu': 'အက်ဂျူ',
      'co': 'ကို',
      'www': 'ဒဗလျူ ဒဗလျူ ဒဗလျူ',
    };
    final tld = tlds[lower];
    if (tld != null) return tld;
    if (RegExp(r'^\d+$').hasMatch(label)) {
      // A huge numeric label (long URL segment) overflows int.parse;
      // read it digit by digit instead of crashing the conversion.
      final value = int.tryParse(label);
      if (value != null) return myanmarNumberReading(value);
      return label.split('').map((d) => _digitWords[int.parse(d)]).join(' ');
    }
    if (label.length <= 3 && RegExp(r'^[A-Za-z]+$').hasMatch(label)) {
      return spellLetters(label);
    }
    return label;
  }

  String _dottedReading(String dotted, Map<String, String> custom) =>
      dotted.split('.').map((p) => _labelReading(p, custom)).join(' ဒေါ့ ');

  /// `https://example.com` → `အိတ်ချ်တီတီပီအက်စ် ကော်လံ စလက်ရှ်
  /// စလက်ရှ် အစ်ဇမ်ပယ် ဒေါ့ ကွန်`.
  String _urlReading(String url, Map<String, String> custom) {
    // Trailing sentence punctuation is not part of the URL.
    var core = url;
    var suffix = '';
    while (core.isNotEmpty && '.,!?။၊)'.contains(core[core.length - 1])) {
      suffix = '${core[core.length - 1]}$suffix';
      core = core.substring(0, core.length - 1);
    }
    final schemeEnd = core.indexOf('://');
    final parts = <String>[];
    var rest = core;
    if (schemeEnd > 0) {
      parts.add(spellLetters(core.substring(0, schemeEnd)).replaceAll(' ', ''));
      parts.add('ကော်လံ စလက်ရှ် စလက်ရှ်');
      rest = core.substring(schemeEnd + 3);
    }
    final segments = rest.split('/');
    parts.add(_dottedReading(segments.first, custom));
    for (final segment in segments.skip(1)) {
      if (segment.isEmpty) continue;
      parts.add('စလက်ရှ်');
      parts.add(
        segment
            .split(RegExp(r'[-_]'))
            .map((p) => _dottedReading(p, custom))
            .join(' '),
      );
    }
    return '${parts.join(' ')}$suffix';
  }

  /// `a@b.com` → `အေ အတ် ဘီ ဒေါ့ ကွန်`.
  String _emailReading(String email, Map<String, String> custom) {
    final at = email.indexOf('@');
    final local = email.substring(0, at);
    final domain = email.substring(at + 1);
    final localReading = local
        .split('.')
        .map(
          (p) => p
              .split(RegExp(r'[-_]'))
              .map((s) => _labelReading(s, custom))
              .join(' '),
        )
        .join(' ဒေါ့ ');
    return '$localReading အတ် ${_dottedReading(domain, custom)}';
  }
}
