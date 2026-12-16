# M0 model spike — Burmese ASR engine comparison

Date: 2026-12-15. Scripts: [tools/spike/](../tools/spike/README.md).
Raw summary data: [tools/spike/results/summary.json](../tools/spike/results/summary.json).

## Verdict up front

**Use freococo `myanmar_asr` (ONNX) as the single ASR engine for both
Dictate and Transcribe/subtitles in v1.** On real human Burmese speech it
was far more accurate and far faster than both Burmese fine-tuned Whisper
models, at a smaller download size. Whisper does not earn a second engine
slot; keep it only as the Mm Cut caption fallback it already is.

Smith still needs to listen and approve quality before M1 (see
"What Smith must approve" below) — numbers alone do not close the gate.

## Test data (real human speech)

| Set | Source | Licence | Clips | Audio |
| --- | --- | --- | --- | --- |
| Headline comparison | FLEURS `my_mm` test (male, gender code 1 — all 880 test rows) + OpenSLR-80 female, clips ≤ 12 s | CC-BY-4.0 / CC-BY-SA-4.0 | 17 (5 M + 12 F) | 121.0 s |
| freecoco extended | Same sources, all fetched clips | same | 40 (28 M + 12 F) | 515.0 s |
| Whisper subset | First 3 FLEURS + first 3 OpenSLR-80 clips of the headline set | same | 6 (3 M + 3 F) | ~48 s |
| Synthesized extra | Nara Shoon TTS sample, labelled, **not** in headline CER | — | 1 | 2.15 s |

Why Whisper only got 6 clips: on this VM (1.5 shared CPUs) Whisper base
needed ~40–50 s per short clip and small is several times slower; 17 clips
would have taken the better part of an hour per model. The 6-clip subset is
the same clips for every engine, so the comparison is fair; freecoco's
17/40-clip numbers show the subset is not cherry-picked in its favour.

Limitations, stated plainly:

- FLEURS and OpenSLR-80 are **clean read speech**. Noisy rooms, phone mics,
  conversational dictation, and code-switching are still untested.
- No real-phone numbers exist yet. All timing is this Linux VM
  (4 vCPU presented, ~1.5 CPU quota, 4 threads). RTF will differ on a
  mid-range Android phone — that benchmark is an M1/M2 gate, not done here.
- Reference transcripts keep digits/Latin (`1960`, `giant`, `meti`);
  freococo spells numbers as Burmese words, which CER counts as errors
  even when a human would accept the transcript.

## Scoring

CER: NFC, lowercase, strip whitespace + punctuation, character Levenshtein,
micro-averaged over clips. This neutralizes freococo's syllable spacing vs
Whisper's word spacing. Space-split WER is in the JSON but is not meaningful
across spacing conventions (freococo scores 1.0 by construction), so it is
not used for the decision.

## Results

Same 6 clips (49.7 s, 3 male FLEURS + 3 female OpenSLR-80), VM, 4 threads,
greedy decoding for Whisper, 120 s per-clip timeout (timeouts count as
empty transcripts):

| Engine | Model size | CER | RTF (weighted) | Peak RAM | Timeouts |
| --- | ---: | ---: | ---: | ---: | ---: |
| **freecoco ONNX** | 78.1 MB | **1.01%** | **0.092** | 196 MB | 0/6 |
| Burmese Whisper base q5_0 | 55.3 MB | 78.14% | 11.83 | 148 MB | 3/6 |
| Burmese Whisper small q5_0 | 175.2 MB | 94.33% | 13.98 | 333 MB | 5/6 |

Fairness notes: Whisper CER is inflated by timeouts (repetition-loop
decode). On completed clips only, base CER was 47.32% (3 clips) and small
6.67% (1 clip) — still far behind freecoco, and a model that cannot finish
a 6-second clip in 120 s on this VM cannot be the dictation engine.
Whisper wall time includes per-clip process/model load (load itself was
~0.13 s in whisper.cpp timings; decode dominates). Beam search (default
5 beams) was ~2.6× slower than greedy on the test clip and no better.

freecoco on the larger sets (same VM):

| Set | CER | RTF median / weighted | Peak RAM | Cold load |
| --- | ---: | ---: | ---: | ---: |
| 17 clips ≤ 12 s (121.0 s) | 1.50% | 0.060 / 0.059 | 200 MB | 0.83 s |
| 17 clips, fp16 model (39.3 MB) | 1.50% | 0.044 / 0.046 | 202 MB | 1.32 s |
| 17 clips, int8 dynamic (20.3 MB) | 18.58% | 0.046 / 0.047 | 110 MB | 0.55 s |
| All 40 clips (515.0 s) | 9.18% | 0.045 / 0.044 | 222 MB | 0.78 s |

### freecoco detail (40 clips, 515 s)

- CER 9.18% overall, but split by clip length: **≤ 12 s: 1.50%**,
  **> 12 s: 11.86%**. Long single-pass audio degrades badly.
- Clips whose reference contains digits/Latin: CER 23.35% (5 clips);
  without: 6.21%. Numbers/English names are the weak spot
  (`1960` → ထောင့်ကိုးရာခြောက်ဆယ်, `apple` → အက်ပတ်).
- Naive fixed-length chunking made it worse (6 s: 13.36%, 8 s: 12.50%,
  10 s: 10.83% vs 9.18% single-pass) because cuts land mid-word.
  **VAD/silence-aware chunking is required for Transcribe**, targeting
  ≤ 10 s segments — that is the single most important M2 design point.
- Synthesized Shoon sample: exact transcript, CER 0 (labelled extra only).

### Quantization

- Dynamic int8 (all ops): 78.1 MB → 20.3 MB, RTF slightly better,
  RAM 200 → 110 MB, but **CER 1.50% → 18.58%**. MatMul-only int8:
  28.1 MB, CER 18.27%. **Dynamic int8 is not viable as-is.**
- **fp16 conversion: 78.1 MB → 39.3 MB, CER unchanged at 1.50%,
  RTF 0.059 → 0.046.** Ship the fp16 pack if Android ONNX Runtime runs it
  at full speed (verify in M1; some CPU paths upcast fp16 and lose the
  speed gain, keeping only the size gain).

## Android feasibility (on paper only)

- ONNX Runtime ships an official Android AAR (`onnxruntime-android`,
  arm64-v8a; recent versions declare minSdk 24). The same freococo ONNX
  graph already runs on phones in other Burmese apps. For Flutter+Rust we
  link ORT in-process (no sidecar), per the plan.
- whisper.cpp has an official Android example (NDK/CMake, minSdk 26,
  arm64-v8a) — feasible, but moot if Whisper is dropped.
- No phone RTF/RAM/heat numbers exist. Do not claim Android performance
  until the M1 skeleton runs the model on Smith's phone.

## Recommendation

1. **Dictate: freococo fp16 ONNX.** Fast enough for chunked live dictation
   (VM RTF ~0.05), 39 MB download, best CER by a wide margin.
2. **Transcribe/subtitles: same freococo engine** with VAD chunking
   (≤ 10 s segments) + CTC frame timing for subtitle cues. One engine,
   one model pack, one code path for all four platforms.
3. **Drop Whisper from Mm Speech v1.** Slower, larger (small), and much
   less accurate on human Burmese here. It stays in Mm Cut where it is
   already shipped; revisit only if a better fine-tune appears.
4. Text post-processing is required work, not polish: syllable-space
   removal/joining, punctuation restoration, number formatting
   (words → digits where appropriate), English-name handling.
5. Next milestone M1 (skeleton + 4-platform CI) should include the
   real-phone freococo fp16 benchmark as its first gate.

## Risks

- Read-speech CER will not transfer directly to noisy dictation; budget a
  second evaluation on Smith's own voice/phone recordings in M2.
- Long-audio quality depends entirely on VAD chunking quality.
- fp16 Android CPU speed is unverified.
- freococo output has no punctuation and no word spacing; the detokenizer
  decides whether Dictate feels usable.

## What Smith must approve

Listen to a few clips and judge the transcripts in
`tools/spike/results/summary.json` (examples are also in the spike report
message): is freococo quality good enough to build Dictate/Transcribe on,
and is dropping Whisper from Mm Speech acceptable? M1 starts after that.
