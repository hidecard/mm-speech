# Convert — Zawgyi ⇄ Unicode

Convert changes Burmese text between the legacy **Zawgyi** encoding
and standard **Unicode** (Myanmar block U+1000–U+109F), in both
directions, fully offline and with no model download.

## How it works

- Rules are ported from **Rabbit Converter** (Rabbit-Node, MIT —
  see THIRD_PARTY_NOTICES.md): 118 Zawgyi→Unicode rules and 80
  Unicode→Zawgyi rules, order preserved, in
  `lib/core/zawgyi_rules.dart`. The engine
  (`lib/core/zawgyi_converter.dart`) is pure Dart.
- **Auto-detection** is a heuristic over code-point patterns. When
  the text is genuinely ambiguous (short strings that are valid in
  both encodings, e.g. ကာ) the UI says "Not sure" instead of
  guessing; pick the direction manually in that case.
- **Mixed text** is normalized line by line, so a document with
  some Zawgyi lines and some Unicode lines converts to one encoding.
- **Cleanup** (optional switch) collapses repeated spaces and trims
  stray whitespace introduced by conversion.
- English, numbers and punctuation pass through untouched.

## Honest limits

- Conversion is rule-based and **never 100%**: rare spellings,
  stacked consonants and ambiguous sequences can convert wrongly.
  Always proof-read converted text before publishing.
- Detection needs enough Burmese characters; very short input may
  be reported as unknown.
- Convert changes encoding only — it does not translate, spell-check
  or fix grammar.

## In the app

Paste or type text, choose Auto / To Unicode / To Zawgyi, then copy,
swap (convert back), export TXT, or save to History (kind
`convert`). Tests: `test/zawgyi_converter_test.dart` (Rabbit's own
published sample pairs both ways, round-trips, detection, mixed
lines, cleanup).
