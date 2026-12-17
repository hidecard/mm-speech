# Translation quality — why Myanmar output was wrong, and fixes

Smith report 2026-12-17: other-language video/mp3 → original
transcript correct, Myanmar translation inaccurate.

## Root causes found

1. **Segment-by-segment translation (main bug).** Whisper segments
   are mid-sentence fragments. Each fragment was sent alone to
   SMaLL-100, so the model had no context (subject, negation, tense
   in neighbouring segments) and guessed. Fixed: segments are
   grouped into sentence units (terminal punctuation / >1.5 s pause
   / 220-char cap), translated as one sentence, then redistributed
   over the original timings proportionally to source length
   (`groupSegmentsForTranslation`, `redistributeTranslation`).
2. **Beam ranking.** Length normalisation was applied at every
   search step, biasing toward long drifting hypotheses. Now raw
   score prunes during search, length norm (alpha 0.6) picks the
   final beam. Beam 4 → 5, max tokens 128 → 256 (merged sentences
   were truncatable).
3. Language token (`__my__` 128065 prepended), tokenizer, and
   no-repeat-trigram guard checked — correct as shipped.

## Quality indicator

`translationQualityFlag(source, translated)` returns `ok`/`check`
(length ratio, Latin residue, repeated words, missing numbers).
UI should show "check" segments for review; it is a heuristic,
not a score.

## Better-model options (evidence, not yet shipped)

| Model | Licence | Size | Note |
|---|---|---|---|
| SMaLL-100 (current) | MIT | 615 MB | gist-level Burmese |
| Tencent Hy-MT GGUF | Apache-2.0 | ~1.35 GB | likely much better; needs llama.cpp runtime (second engine) — owner decision |
| NLLB-200 distilled | CC BY-NC-4.0 | ~600 MB | better scores, **cannot ship** in free/commercial-safe app |
| MADLAD-400 | Apache-2.0 | ~4.7 GB int8 ONNX | too large for phone default |
| M2M100 418M | MIT | ~1.6 GB | no clear gain over SMaLL-100 |

Recommendation: keep SMaLL-100 default with context fix; optional
Hy-MT quality pack later if Smith accepts +1.35 GB and a second
runtime. Honest limit: even fixed, SMaLL-100 is gist-level —
names, numbers, negation must be checked before publishing.
