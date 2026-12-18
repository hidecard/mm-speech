/// Pure text post-processing for live dictation: voice-command
/// punctuation, conservative rule-based Myanmar auto-punctuation and
/// user custom-dictionary corrections. No model involved — the ASR
/// emits bare words, these rules only add punctuation the speaker
/// asked for (voice commands) or that a sentence-final particle
/// makes unambiguous (auto punctuation). Anything uncertain is left
/// untouched for the user to edit.
library;

/// Spoken commands → punctuation. Ordered longest-first so
/// multi-word commands win over their prefixes.
const List<(String, String)> voicePunctuationCommands = [
  ('မေးခွန်းအမှတ်', '?'),
  ('အာမေဋိတ်အမှတ်', '!'),
  ('အသစ်စာပိုဒ်', '\n\n'),
  ('စာကြောင်းအသစ်', '\n'),
  ('ပုဒ်ကလေး', '၊'),
  ('ပုဒ်မ', '။'),
  ('ကော်မာ', '၊'),
  ('comma', ','),
  ('full stop', '.'),
  ('question mark', '?'),
  ('new paragraph', '\n\n'),
  ('new line', '\n'),
];

/// Replace standalone spoken punctuation commands with the mark,
/// attached to the preceding word. A command only counts when it is
/// a separate token (bounded by whitespace or string edges), so a
/// word merely containing the command text is never mangled.
String applyVoiceCommands(String text) {
  var result = text;
  for (final (command, mark) in voicePunctuationCommands) {
    final pattern = RegExp(
      r'(^|\s)' + RegExp.escape(command) + r'(?=\s|$)',
      caseSensitive: false,
    );
    result = result.replaceAllMapped(pattern, (m) {
      // Keep a leading newline command at the start from producing
      // blank lines before any text.
      if (m.group(1)!.isEmpty && mark.startsWith('\n')) return '';
      return mark;
    });
  }
  // Tidy spacing the replacements may have left behind.
  result = result.replaceAll(RegExp(r'[ \t]+([။၊?!,.])'), r'$1');
  result = result.replaceAll(RegExp(r'[ \t]+\n'), '\n');
  result = result.replaceAll(RegExp(r'\n[ \t]+'), '\n');
  result = result.replaceAll(RegExp(r' {2,}'), ' ');
  return result.trim();
}

/// Sentence-final particles that make a full stop unambiguous.
const List<String> _fullStopEndings = [
  'ပါတယ်',
  'ပါပြီ',
  'ခဲ့တယ်',
  'မယ်',
  'တယ်',
  'ပြီ',
  'သည်',
  'ပါ',
];

/// Question-final particles.
const List<String> _questionEndings = ['မလား', 'သလား', 'လား', 'လဲ'];

bool _endsWithPunctuation(String text) =>
    RegExp(r'[။၊?!.,:;…]$').hasMatch(text.trimRight());

/// Add a final ။ or ? when the chunk clearly ends a sentence.
/// Conservative by design: short fragments and chunks already
/// punctuated are returned unchanged.
String applyAutoPunctuation(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 4 || _endsWithPunctuation(trimmed)) return text;
  for (final ending in _questionEndings) {
    if (trimmed.endsWith(ending)) return '$trimmed?';
  }
  for (final ending in _fullStopEndings) {
    if (trimmed.endsWith(ending)) return '$trimmed။';
  }
  return text;
}

/// Apply user corrections (heard → correct), longest heard-form
/// first so specific phrases win. Latin matching is
/// case-insensitive; Myanmar text matches exactly.
String applyDictionaryCorrections(
  String text,
  Map<String, String> corrections,
) {
  if (corrections.isEmpty || text.isEmpty) return text;
  final keys = corrections.keys.where((k) => k.trim().isNotEmpty).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  var result = text;
  for (final heard in keys) {
    final correct = corrections[heard]!;
    final needle = heard.trim();
    // Latin heard-forms match whole words only: correcting "cat"
    // must not mangle "category". Myanmar has no word spaces, so
    // Myanmar forms keep substring matching.
    final isLatin = RegExp(r'^[A-Za-z0-9 ]+$').hasMatch(needle);
    result = result.replaceAll(
      RegExp(
        isLatin
            ? '(?<![A-Za-z0-9])${RegExp.escape(needle)}(?![A-Za-z0-9])'
            : RegExp.escape(needle),
        caseSensitive: false,
      ),
      correct,
    );
  }
  return result;
}

/// Myanmar transliterations ASR often emits for English tech terms
/// → canonical English, so mixed MY+EN dictation keeps React/Laravel.
/// Only spaced/standalone forms are replaced (Myanmar has no word
/// spaces; substring replacement would mangle real Myanmar words).
const Map<String, String> mixedVocabulary = {
  'ရီအက်': 'React',
  'လာရာဗဲလ်': 'Laravel',
  'ဂျာဗားစခရစ်': 'JavaScript',
  'ပိုင်သွန်': 'Python',
  'ဖလတ်တာ': 'Flutter',
  'ပရောဂျက်': 'Project',
  'ကွန်ပျူတာ': 'Computer',
  'ဆော့ဖ်ဝဲ': 'Software',
  'ဒေတာဘေ့စ်': 'Database',
  'အေပီအိုင်': 'API',
  'ဂစ်ဟပ်': 'GitHub',
  'အင်တာနက်': 'Internet',
  'ဝဘ်ဆိုက်': 'Website',
  'ဆာဗာ': 'Server',
  'ဗီဒီယို': 'Video',
};

String applyMixedVocabulary(String text) {
  var result = text;
  final keys = mixedVocabulary.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final k in keys) {
    result = result.replaceAllMapped(
      RegExp('(^|\\s)${RegExp.escape(k)}(?=\\s|\$|[။၊?!])'),
      (m) => '${m.group(1)}${mixedVocabulary[k]}',
    );
  }
  return result;
}

/// Full dictation pipeline for one transcribed chunk, in order:
/// corrections first (so a corrected word is not then treated as a
/// command), then voice commands, then auto punctuation.
String processDictationChunk(
  String text, {
  Map<String, String> corrections = const {},
  bool voiceCommands = true,
  bool autoPunctuation = true,
  bool mixedVocabularyEnabled = true,
}) {
  var result = applyDictionaryCorrections(text.trim(), corrections);
  if (mixedVocabularyEnabled) result = applyMixedVocabulary(result);
  if (voiceCommands) result = applyVoiceCommands(result);
  if (autoPunctuation) result = applyAutoPunctuation(result);
  return result;
}

/// Join a new chunk onto existing dictation text with sensible
/// spacing (no space after a newline or before punctuation).
String joinDictationText(String existing, String chunk) {
  if (chunk.isEmpty) return existing;
  if (existing.isEmpty) return chunk;
  if (existing.endsWith('\n') || chunk.startsWith('\n')) {
    return '$existing$chunk';
  }
  return '$existing $chunk';
}
