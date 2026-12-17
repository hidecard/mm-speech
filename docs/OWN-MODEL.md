# Mm Speech — ကိုယ်ပိုင် ASR Model (Fine-tune) Plan

> Status: Phase 1 pilot prepared (2026-12-17): FLEURS+SLR80 manifests
> built (train 5,271 / dev 569 / test 1,012 clips), baseline FLEURS-dev
> first-50 CER 11.04% with current pack, Kaggle free-GPU fine-tune script
> in `tools/own_model/`. No training run yet (needs Smith's Kaggle run),
> nothing pushed.
> Goal: "Mm ASR" — a Burmese ASR model we fine-tune ourselves, shipped as an
> optional model pack in Mm Speech, measurably better than the current
> freecoco pack on *our* target domains (dictation, lesson/education speech,
> everyday conversation), or we do not ship it.

## 1. Base model: freecoco/myanmar_asr

- **Licence: Apache-2.0** — weights + code + configs all published
  (https://huggingface.co/freococo/myanmar_asr). Fine-tuning and
  redistributing a derivative under our own name is allowed; keep the
  Apache-2.0 notice + attribution to freococo.
- Architecture: 12-layer Conformer encoder (width 256, 4 heads, RoPE),
  joint CTC + attention, **23.8M params**, 2,566 Burmese syllable tokens,
  input 16 kHz mono 80-dim log-mel. Mm Speech already runs its CTC head
  via the thura2 ONNX export (fp16 pack, CER 1.50% on our M0 spike clips).
- Upstream training: from scratch on **~1.66M utterances**, 25 epochs,
  178k steps, **~42 hours on 1× RTX 3060 (12 GB)**. Reported 9.42% SER
  held-out, 12.30% SER independent web crawl. (SER = syllable error rate;
  our M0 CER numbers are on short clean clips, not comparable directly.)
- Release files include `model.py` (standalone PyTorch architecture),
  `model.safetensors` (95 MB FP32), `config.json`, `vocab.json`,
  `cmvn.json`, `transcribe.py`. **No training script is published** — we
  write our own training loop around `model.py` (CTC loss; optionally the
  joint attention loss if the decoder weights are usable).
- Data provenance caution: upstream corpus mixes broadcast/news archives
  (MRTV, PVTV, media outlets…) whose original rights are not cleared the
  way the model licence is. The *weights* are Apache-2.0; that does not
  retro-clear the training audio. Fine-tuning on top is standard practice
  and legally the derivative follows Apache-2.0, but we should not claim
  the whole lineage is rights-clean, and our own added data must be clean
  so the *improvement* is defensibly ours.

## 2. Myanmar datasets (verified 2026-12-17)

| Dataset | Size | Licence | Use |
|---|---|---|---|
| Google FLEURS `my_mm` | ~10 h train (+dev/test; one paper counts 15.95 h train / 1.64 h test after their prep) | **CC BY 4.0** | Train + our fixed eval set (keep test split untouched) |
| OpenSLR-80 (SLR80, Google 2018–19) | 2,530 clips; ~3.7 h train / 0.42 h test in paper prep; 48 kHz read speech, female volunteers | **CC BY-SA 4.0** | Train; share-alike applies to redistributed *data*, attribution required |
| Common Voice Burmese (`my`) | **0 validated hours** (not launched; ~1,502/2,000 sentences, 27% localized) | CC0 (corpus) | Nothing to download yet — a *collection* channel later, not a source now |
| freococo/3hr_myanmar_asr_raw_audio (FOEIM Academy) | ~3 h | MIT (attribution to FOEIM) | Train candidate; verify alignment quality first |
| UCSY-SC1 / UCSY 82 h corpus | 42 h (25 news + 17 conversation), later 82 h | **No public download/licence found** | Ask UCSY; do not scrape |
| MIG Burmese audio | ~1.1 h in compilations | **Licence not stated** | Do not use |
| myMediCon (medical) | ~11 h, 12 speakers | Paper CC BY-NC 4.0; corpus access unclear | Skip (NC + domain narrow) |
| Synthetic (Nara TTS → pseudo-pairs) | Unlimited text | Our generated audio | Augmentation only; risk of teaching TTS artefacts — cap share, A/B it |

**Honest total of clean, downloadable, real speech today: ~17–20 hours**
(FLEURS + SLR80 + FOEIM). That is enough to *fine-tune* (adapt), nowhere
near enough to train from scratch against a 1.66M-utterance base — which
is exactly why fine-tune is the plan.

## 3. Where the real gain comes from: our own data

The base model is already strong on news/read speech. Fine-tuning on the
same public sets it likely already saw will gain little. The defensible
win is **domain data nobody else has**:

1. **AtuThin lesson speech** — Smith/teacher recordings + (with explicit
   consent) learner dictation corrections. Education vocabulary, GED/G-12
   terms, tech words pronounced the Myanmar way.
2. **Mm Speech correction loop (opt-in, on-device first)** — user fixes a
   transcript → (audio, corrected text) pair stored locally → user chooses
   to contribute. No silent upload; privacy is the product promise.
3. **Everyday conversation** — phone-mic, noisy, code-switching
   (Myanmar + English tech words). This is where dictation actually fails.

Targets (real, consented, transcribed): **10 h pilot → 50 h v1 → 200 h+**
for a model that is genuinely "ours". At ~5 s/clip, 50 h ≈ 36,000 clips;
with a record-a-sentence flow in AtuThin/Mm Speech and 100 active
contributors × 20 clips/day, that is ~3 weeks. Transcription QA is the
bottleneck, not recording: budget 1 reviewer-hour per 2–3 audio-hours.

## 4. Compute feasibility

- **This VM: no.** ~1.5 CPU, ~6–7.8 GB RAM, no GPU. Fine-tuning a 23.8M
  Conformer on CPU here would take weeks per run. VM is for data prep,
  eval scripting, ONNX export checks only.
- **One consumer GPU is enough.** Upstream full training was 42 h on an
  RTX 3060 12 GB. A fine-tune run (20–70 h data, 5–15 epochs, lower LR)
  is roughly **2–10 GPU-hours** on a T4/3060-class card.
- Options, cheapest first:
  1. Kaggle/Colab free GPU sessions (T4/P100) — $0, session limits,
     checkpoint to Drive/HF between sessions.
  2. Rented T4/3090 marketplace ~$0.11–0.30/GPU-hour → **~$1–3 per run**,
     ~$10–40 for a whole experiment series.
  3. Smith's Windows laptop GPU (unknown model) — check VRAM ≥8 GB.
- Budget honestly: **compute is not the cost. Data + QA time is.**

## 5. Pipeline design

```
collect ─► consent + licence tag per clip (source, speaker id, domain)
        ─► normalize: 16 kHz mono WAV, loudness, trim silence, ≤12 s chunks
        ─► text normalize: Unicode (never Zawgyi), digits policy fixed,
           syllable-segment to freecoco vocab (2,566 tokens; OOV report)
        ─► filter: duration 0.5–12 s, chars/sec sanity, dedupe by audio hash,
           CER-vs-base-model filter (drop clips base model already aces?
           No — keep, but flag; drop clips with likely wrong transcripts:
           very high CER + manual spot-check)
        ─► split by SPEAKER (train/dev/test; test never trained on)
        ─► manifest JSONL {audio, text, syllables, speaker, source, licence}
train   ─► PyTorch, load model.py + safetensors, CTC loss (+attn if usable)
           LR 5e-5→cosine (10× lower than upstream peak 4e-4), warmup,
           SpecAugment, speed perturb 0.9/1.0/1.1, freeze bottom layers
           option for tiny-data runs; early stop on dev SER
eval    ─► fixed suites: FLEURS my_mm test, SLR80 test, OUR held-out
           (dictation/conversation/lesson), report SER + CER, RTF, size
           Ship gate: beats current pack on our suite, not worse than
           −0.3 pt on FLEURS/SLR80, else do not ship.
export  ─► ONNX (same graph contract as current pack: log-mel in-graph,
           greedy CTC), fp16, SHA-256, catalog entry "Mm ASR v1"
           with honest model card (base, data, licences, scores)
```

Data-prep skeleton: `tools/own_model/prepare_manifest.py` (stdlib only:
scan WAV+TXT pairs → validate → normalize text → speaker split →
manifest.jsonl + stats). Training script comes after the pilot data
exists; writing it before we can run it would be untested code.

## 6. Phases & honest timeline

| Phase | Work | Time |
|---|---|---|
| 0 | This plan + data-prep skeleton + eval harness on FLEURS/SLR80 test | done / days |
| 1 | Pilot: public sets only (~17 h), fine-tune on free GPU, prove pipeline end-to-end, measure vs base | 1–2 weeks part-time |
| 2 | Collection flow (AtuThin/Mm Speech record-a-sentence, consent, QA queue) + 10–50 h own data | 3–8 weeks, depends on contributors |
| 3 | Mm ASR v1 train + eval gate + ONNX pack + model card + release | 1 week after data |
| 4 | Iterate: correction loop, more domains, maybe TTS voice later | ongoing |

## 7. Risks / do-not-do

- Do not train on MIG/UCSY/scraped YouTube without a licence/consent —
  a model we cannot legally ship is worthless.
- Do not fine-tune only on synthetic TTS audio (artefact overfit).
- Do not claim "trained from scratch" — it is a fine-tune of freecoco,
  credited as such. Our claim is the data + domain gains, measured.
- Catastrophic forgetting: small-data fine-tune can wreck general
  accuracy; the FLEURS/SLR80 regression gate exists for this.
- Speaker leakage in splits inflates scores; split by speaker, always.
