# Other-language transcription and Myanmar translation

Smith requested this on 2026-12-17: upload a video or MP3 in another
language and convert it to Myanmar. The v0.6.0 slice keeps everything
on-device after model download; there is no cloud API, account, or
per-use fee.

## Flow

1. In **Transcribe**, choose Myanmar, English, Chinese, Japanese,
   Korean, Thai, or Auto-detect.
2. Pick an audio/video file. WAV is decoded directly; MP3/video and
   other compressed formats use the existing FFmpeg extraction path.
3. Myanmar audio uses freecoco. Other languages use Whisper int8 (tiny/base/small)
   (Base or the optional Small quality pack, picker in Transcribe
   and Batch, choice persisted) and produce an original transcript
   plus timed segments.
4. If the result is not Myanmar, choose **Translate to Myanmar**.
   SMaLL-100 translates each timed segment directly into Burmese.
5. Export original or Myanmar TXT/SRT/VTT separately. Video burn-in
   uses Myanmar segments when a translation exists; otherwise it uses
   the original segments. History saves Myanmar text/segments when
   available.

## Models and licences

| Feature | Model | Download | Licence | Notes |
| --- | --- | ---: | --- | --- |
| Other-language ASR | Whisper-base int8 ONNX | 77,931,213 B (77.9 MB) | Apache-2.0 weights and ONNX export (both cards verified 2026-12-17; earlier MIT label corrected) | English, Chinese, Japanese, Korean, Thai, auto-detect. Not used for Burmese. |
| Other-language ASR (quality) | Whisper-small int8 ONNX | 249,077,005 B new (250,113,589 B with shared vocab) | Apache-2.0 weights; ONNX export repo states no licence (flagged in THIRD_PARTY_NOTICES.md) | Optional since v0.11.0. Accuracy gain and phone speed/RAM not yet measured. Not used for Burmese. |
| Other-language ASR (fast) | Whisper-tiny int8 ONNX | 40,844,231 B new (41,880,815 B with shared vocab) | Apache-2.0 weights; ONNX export repo states no licence (flagged in THIRD_PARTY_NOTICES.md) | Optional since v1.0.1. Fastest, lower accuracy than base, not yet measured. Not used for Burmese. |
| Translation to Myanmar | SMaLL-100 ONNX | 614,866,478 B (614.9 MB) | MIT | Direct source → Myanmar; beam width 4. Gist-level Burmese. |

Both model sets are catalog packs with pinned Hugging Face revisions,
exact byte sizes, and SHA-256 verification before installation.

Pinned revisions:

- Whisper-base: `27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c`
- Whisper-small: `36050c46d777d46dc4b5f43f6d90574fc38f8732` (shares the base `whisper-vocab` pack; vocab.json is byte-identical)
- Whisper-tiny: `ff4177021cc41f7db950912b73ea4fdf7d01d8e7` (shares `whisper-vocab`)
- SMaLL-100: `5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee`

## Quality limits

- Whisper-base is the smallest practical multilingual option that
  covers all five requested languages in one permissively licensed
  model. English is strongest; Chinese and Thai can be rough. The
  Whisper-small quality pack shipped in v0.11.0 (250.1 MB with
  vocab) on the same engine path; its accuracy gain in Mm Speech
  and its phone speed/RAM/heat are not measured yet, and the UI
  says so.
- SMaLL-100 was chosen because it is MIT-licensed, direct to Myanmar,
  and runnable in the existing Rust ONNX Runtime core. Expect
  gist-level Burmese, not publication-quality translation. Check names,
  numbers, negation, and technical terms.
- NLLB-200 was not shipped because its weights are CC BY-NC-4.0.
  Opus-MT has no usable English→Myanmar model. Tencent Hy-MT3 GGUF may
  offer better Burmese quality under Apache-2.0, but it is about
  1.35 GB and would require a second llama.cpp runtime; that remains
  an owner decision, not part of v0.6.0.

## Verification status

Local desktop proof covers the quantized Whisper JFK English smoke,
SMaLL-100 English→Myanmar smoke, Flutter analysis/tests/goldens, and
Rust pure/feature compilation. Phone speed, memory, heat, real
MP3/video extraction into Whisper, the 614.9 MB phone download, and
Myanmar subtitle burn-in still need real-device testing.
