/// Zawgyi ⇄ Unicode conversion + encoding detection + cleanup.
///
/// Pure Dart (no model, no Rust): the ordered replacement rules in
/// `zawgyi_rules.dart` are ported from Rabbit Converter (MIT, see
/// THIRD_PARTY_NOTICES.md). Detection is a transparent heuristic over
/// encoding-specific codepoints and syllable order — short or
/// ambiguous text reports [MyanmarEncoding.unknown] instead of
/// guessing, and the UI lets the user force a direction.
library;

import 'zawgyi_rules.dart';

enum MyanmarEncoding { zawgyi, unicode, unknown, none }

extension MyanmarEncodingLabel on MyanmarEncoding {
  String get label => switch (this) {
    MyanmarEncoding.zawgyi => 'Zawgyi',
    MyanmarEncoding.unicode => 'Unicode',
    MyanmarEncoding.unknown => 'Not sure',
    MyanmarEncoding.none => 'No Myanmar text',
  };
}

String _applyRules(String input, List<(String, String)> rules) {
  var output = input;
  for (final (from, to) in rules) {
    output = output.replaceAllMapped(RegExp(from), (match) {
      // JS-style $1..$4 backreferences in the replacement string.
      return to.replaceAllMapped(RegExp(r'\$([1-4])'), (ref) {
        final group = int.parse(ref.group(1)!);
        return group <= match.groupCount ? (match.group(group) ?? '') : '';
      });
    });
  }
  return output;
}

/// Zawgyi-encoded text → Myanmar Unicode.
String zawgyiToUnicode(String input) => _applyRules(input, zg2uniRules);

/// Myanmar Unicode text → Zawgyi encoding.
String unicodeToZawgyi(String input) => _applyRules(input, uni2zgRules);

bool _isMyanmar(int rune) => rune >= 0x1000 && rune <= 0x109F;
bool _isConsonant(int rune) => rune >= 0x1000 && rune <= 0x102A;

/// Score how Zawgyi-like vs Unicode-like [text] is. Positive score =
/// Zawgyi evidence, negative = Unicode evidence.
int encodingScore(String text) {
  final runes = text.runes.toList();
  var score = 0;
  for (var i = 0; i < runes.length; i++) {
    final r = runes[i];
    final prev = i > 0 ? runes[i - 1] : 0;
    final next = i + 1 < runes.length ? runes[i + 1] : 0;
    // Zawgyi-only glyph block (stacked letters, kinzi variants…).
    if (r >= 0x1060 && r <= 0x1097) score += 3;
    // Zawgyi vowel variants U+1033/U+1034, U+108B–U+1090 medials.
    if (r == 0x1033 || r == 0x1034 || (r >= 0x108B && r <= 0x1090)) {
      score += 2;
    }
    // E-vowel stored BEFORE its consonant = Zawgyi visual order;
    // after a consonant/medial = Unicode logical order.
    if (r == 0x1031) {
      if (_isConsonant(next) && !_isConsonant(prev)) score += 2;
      if (_isConsonant(prev) || (prev >= 0x103B && prev <= 0x103E)) {
        score -= 2;
      }
    }
    // Medial ra: Zawgyi U+103B before consonant, Unicode U+103C after.
    if (r == 0x103B && _isConsonant(next)) score += 2;
    if (r == 0x103C && _isConsonant(prev)) score -= 2;
    // Asat: Unicode U+103A after consonant; Zawgyi uses U+1039 there.
    if (r == 0x103A && _isConsonant(prev)) score -= 1;
    if (r == 0x1039 && _isConsonant(prev) && !_isConsonant(next)) score += 1;
    // Virama stack U+1039 between consonants = Unicode.
    if (r == 0x1039 && _isConsonant(prev) && _isConsonant(next)) score -= 2;
    // Kinzi U+1004 U+103A U+1039 = Unicode.
    if (r == 0x1004 && next == 0x103A) score -= 2;
  }
  return score;
}

/// Detect the encoding of [text]. Returns [MyanmarEncoding.none] when
/// there is no Myanmar text at all, [MyanmarEncoding.unknown] when
/// the evidence is too weak (e.g. a word spelled identically in both).
MyanmarEncoding detectEncoding(String text) {
  if (!text.runes.any(_isMyanmar)) return MyanmarEncoding.none;
  final score = encodingScore(text);
  if (score >= 2) return MyanmarEncoding.zawgyi;
  if (score <= -2) return MyanmarEncoding.unicode;
  return MyanmarEncoding.unknown;
}

/// Normalize mixed-encoding text to Unicode, line by line: lines
/// detected as Zawgyi are converted, Unicode/unknown lines are left
/// untouched. Line level (not token level) because single Burmese
/// words are often spelled identically in both encodings — this
/// fixes the common paste case where only some lines are Zawgyi.
String normalizeMixedToUnicode(String text) {
  return text
      .split('\n')
      .map(
        (line) => detectEncoding(line) == MyanmarEncoding.zawgyi
            ? zawgyiToUnicode(line)
            : line,
      )
      .join('\n');
}

/// Light cleanup that never changes wording: collapse runs of spaces
/// and tabs, trim line ends, drop zero-width spaces, and cap blank
/// lines at one. Punctuation spacing is left alone (Burmese ။/၊ usage
/// varies and guessing would corrupt text).
String cleanupText(String text) {
  var out = text.replaceAll('\u200B', '').replaceAll('\r\n', '\n');
  out = out.replaceAll(RegExp(r'[ \t]+'), ' ');
  out = out
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return out.trim();
}

/// Per-line encoding analysis for mixed-encoding highlight.
class LineEncoding {
  const LineEncoding(this.line, this.encoding);
  final String line;
  final MyanmarEncoding encoding;
}

List<LineEncoding> lineEncodings(String text) => [
  for (final line in text.split('\n')) LineEncoding(line, detectEncoding(line)),
];

/// Counts shown in the conversion report. Honest counts only —
/// changedChars is a positional diff (positions whose rune differs,
/// plus length difference), not a semantic edit distance.
class ConversionReport {
  const ConversionReport({
    required this.totalChars,
    required this.myanmarChars,
    required this.totalLines,
    required this.zawgyiLines,
    required this.unicodeLines,
    required this.unknownLines,
    required this.noMyanmarLines,
    required this.changedLines,
    required this.changedChars,
    required this.outputChars,
  });

  final int totalChars;
  final int myanmarChars;
  final int totalLines;
  final int zawgyiLines;
  final int unicodeLines;
  final int unknownLines;
  final int noMyanmarLines;
  final int changedLines;
  final int changedChars;
  final int outputChars;

  bool get isMixed => zawgyiLines > 0 && unicodeLines > 0;

  String get summary =>
      '$totalLines lines · Zawgyi $zawgyiLines · Unicode $unicodeLines'
      '${unknownLines > 0 ? ' · Not sure $unknownLines' : ''}'
      ' · changed $changedLines lines / $changedChars chars';
}

ConversionReport analyzeConversion(String input, String output) {
  final lines = lineEncodings(input);
  final outLines = output.split('\n');
  var changedLines = 0;
  for (var i = 0; i < lines.length; i++) {
    final out = i < outLines.length ? outLines[i] : '';
    if (out != lines[i].line) changedLines++;
  }
  final a = input.runes.toList();
  final b = output.runes.toList();
  var changedChars = (a.length - b.length).abs();
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) changedChars++;
  }
  int count(MyanmarEncoding e) => lines.where((l) => l.encoding == e).length;
  return ConversionReport(
    totalChars: input.length,
    myanmarChars: a.where(_isMyanmar).length,
    totalLines: input.isEmpty ? 0 : lines.length,
    zawgyiLines: count(MyanmarEncoding.zawgyi),
    unicodeLines: count(MyanmarEncoding.unicode),
    unknownLines: count(MyanmarEncoding.unknown),
    noMyanmarLines: count(MyanmarEncoding.none),
    changedLines: changedLines,
    changedChars: changedChars,
    outputChars: output.length,
  );
}

/// One file in a batch conversion.
class BatchConversionResult {
  const BatchConversionResult({
    required this.name,
    required this.input,
    required this.output,
    required this.report,
    this.error,
  });

  final String name;
  final String input;
  final String output;
  final ConversionReport report;
  final String? error;
}
