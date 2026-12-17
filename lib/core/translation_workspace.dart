/// Translation workspace logic (v0.12): paragraph/sentence units,
/// glossary protection and quality-flagged results.
///
/// Glossary protection: user glossary terms (names, tech terms) are
/// swapped for placeholder tokens before SMaLL-100 runs and restored
/// to the user's chosen Myanmar form afterwards, so the model cannot
/// mangle them. If the model drops a placeholder, the term is
/// reported in [TranslationUnit.missingGlossary] instead of silently
/// pretending it survived.
library;

import 'translate_service.dart' show translationQualityFlag;

enum TranslationMode { paragraph, sentence }

class TranslationUnit {
  const TranslationUnit({
    required this.source,
    required this.translated,
    required this.quality,
    this.missingGlossary = const [],
  });

  final String source;
  final String translated;

  /// 'ok' or 'check' from [translationQualityFlag].
  final String quality;
  final List<String> missingGlossary;
}

/// Split into paragraphs on blank lines; single newlines stay inside
/// the paragraph (joined with a space for translation context).
List<String> splitParagraphs(String text) => [
  for (final p in text.split(RegExp(r'\n\s*\n')))
    if (p.trim().isNotEmpty) p.trim().replaceAll(RegExp(r'\s*\n\s*'), ' '),
];

/// Split into sentences keeping terminal punctuation. Handles
/// . ! ? 。！？ and Burmese ။. Abbreviation handling is deliberately
/// light: "Mr." style splits are a known limit, paragraph mode keeps
/// full context when that matters.
List<String> splitSentences(String text) {
  final out = <String>[];
  for (final para in splitParagraphs(text)) {
    final matches = RegExp(r'[^.!?。！？။]+[.!?。！？။]*').allMatches(para);
    for (final m in matches) {
      final s = m.group(0)!.trim();
      if (s.isNotEmpty) out.add(s);
    }
  }
  return out;
}

const int kMaxTranslationUnitChars = 1000;

List<String> splitTranslationUnits(String text, TranslationMode mode) {
  final units = mode == TranslationMode.paragraph
      ? splitParagraphs(text)
      : splitSentences(text);
  // Hard-split oversized units so one huge paragraph cannot blow up
  // the translation model input (v1.0 stability audit).
  final out = <String>[];
  for (final u in units) {
    var rest = u;
    while (rest.length > kMaxTranslationUnitChars) {
      var cut = rest.lastIndexOf(' ', kMaxTranslationUnitChars);
      if (cut < kMaxTranslationUnitChars ~/ 2) {
        cut = kMaxTranslationUnitChars;
        // Never split a surrogate pair (emoji) at the hard cut.
        final unit = rest.codeUnitAt(cut - 1);
        if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
      }
      out.add(rest.substring(0, cut).trim());
      rest = rest.substring(cut).trim();
    }
    if (rest.isNotEmpty) out.add(rest);
  }
  return out;
}

class GlossaryProtection {
  const GlossaryProtection(this.protectedText, this.placeholders);

  final String protectedText;

  /// placeholder token → user's Myanmar form.
  final Map<String, String> placeholders;
}

/// Replace glossary source terms (longest first, case-insensitive,
/// word-boundary for Latin terms) with placeholder tokens.
GlossaryProtection protectGlossary(String text, Map<String, String> glossary) {
  if (glossary.isEmpty) return GlossaryProtection(text, const {});
  final terms = glossary.keys.where((t) => t.trim().isNotEmpty).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  // Placeholder prefix must not already occur in the user's text, or
  // restore would rewrite the user's own XGLOSS0X as a glossary term.
  var prefix = 'XGLOSS';
  while (text.toUpperCase().contains(prefix)) {
    prefix = '${prefix}X';
  }
  var out = text;
  final placeholders = <String, String>{};
  var index = 0;
  for (final term in terms) {
    final isLatin = RegExp(r'^[A-Za-z0-9 ]+$').hasMatch(term.trim());
    final pattern = isLatin
        ? RegExp(
            r'\b' + RegExp.escape(term.trim()) + r'\b',
            caseSensitive: false,
          )
        : RegExp(RegExp.escape(term.trim()));
    if (!pattern.hasMatch(out)) continue;
    final token = '$prefix${index}X';
    index++;
    placeholders[token] = glossary[term]!;
    out = out.replaceAll(pattern, token);
  }
  return GlossaryProtection(out, placeholders);
}

/// Restore placeholders to the user's Myanmar forms. Returns the
/// restored text and the Myanmar forms whose placeholder the model
/// dropped or mangled.
(String, List<String>) restoreGlossary(
  String translated,
  Map<String, String> placeholders,
) {
  var out = translated;
  final missing = <String>[];
  for (final e in placeholders.entries) {
    // Tolerate spacing/case mangling: XGLOSS 0 X, xgloss0x.
    final pattern = RegExp(
      e.key.replaceAllMapped(RegExp(r'(\D)(\d)'), (m) => '${m[1]}\\s*${m[2]}'),
      caseSensitive: false,
    );
    if (pattern.hasMatch(out)) {
      out = out.replaceAll(pattern, e.value);
    } else {
      missing.add(e.value);
    }
  }
  return (out, missing);
}

/// Translate [text] unit by unit with [translate] (the real
/// SMaLL-100 call, or a fake in tests), applying glossary
/// protection and the quality flag per unit.
Future<List<TranslationUnit>> translateUnits(
  String text, {
  required TranslationMode mode,
  required Future<String> Function(String) translate,
  Map<String, String> glossary = const {},
  void Function(int done, int total)? onProgress,
}) async {
  final sources = splitTranslationUnits(text, mode);
  final out = <TranslationUnit>[];
  for (var i = 0; i < sources.length; i++) {
    final protection = protectGlossary(sources[i], glossary);
    final raw = await translate(protection.protectedText);
    final (restored, missing) = restoreGlossary(raw, protection.placeholders);
    out.add(
      TranslationUnit(
        source: sources[i],
        translated: restored.trim(),
        quality: missing.isNotEmpty
            ? 'check'
            : translationQualityFlag(sources[i], restored),
        missingGlossary: missing,
      ),
    );
    onProgress?.call(i + 1, sources.length);
  }
  return out;
}

/// Bilingual export text: source then Myanmar per unit.
String bilingualText(List<TranslationUnit> units) =>
    units.map((u) => '${u.source}\n${u.translated}').join('\n\n');

String myanmarText(List<TranslationUnit> units) =>
    units.map((u) => u.translated).join('\n\n');
