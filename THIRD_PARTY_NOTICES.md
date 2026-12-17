# Third-party notices

Mm Speech itself is MIT-licensed (see LICENSE). The models and libraries it
downloads or bundles keep their own licences:

| Component | Use | Licence |
| --- | --- | --- |
| freococo `myanmar_asr` model | Burmese speech recognition (Dictate + Transcribe) | Apache-2.0 |
| thura2 ONNX export of freococo | ONNX graph the fp16 pack is converted from | Apache-2.0 |
| fp16 conversion of the above | `freecoco-asr-fp16.onnx` model pack (39,336,215 B, SHA-256 `0c0a365e…e40`) | Apache-2.0, conversion by Mm Speech |
| `freecoco-vocab.json` | Syllable vocabulary (60,989 B, SHA-256 `5154e188…e8e`) | Apache-2.0 |
| ONNX Runtime (via `ort` crate 2.0.0-rc.15) | In-process ASR inference, statically linked | MIT (runtime), MIT/Apache-2.0 (ort crate) |
| flutter_rust_bridge 2.11.1 + cargokit | Dart↔Rust FFI | MIT |
| record 6.2.1, file_picker 11.0.3, path_provider 2.1.5 | Mic capture, file picking, app directories | MIT / BSD-3-Clause (per package) |
| FFmpeg 7.1.1 (bundled: Android cross-build, Windows/Linux BtbN static) | Compressed audio/video extraction, subtitle burn-in | LGPL-2.1+ (no GPL components, no libx264); licence text ships beside the binary (`ffmpeg-LICENSE.txt`), source at https://ffmpeg.org/releases/ and https://github.com/FFmpeg-Builds/FFmpeg-Builds — see docs/FFMPEG.md |
| libass, FriBidi, FreeType, HarfBuzz (static-linked into Android FFmpeg) | Subtitle rendering for burn-in | libass ISC; FriBidi LGPL-2.1+; FreeType FTL; HarfBuzz MIT-like — versions pinned in tool/build-android-ffmpeg.sh |
| Noto Sans Myanmar Regular (bundled asset, 192 KB) | Burmese font for subtitle burn-in | SIL OFL-1.1 — Copyright 2022 The Noto Project Authors, licence in assets/fonts/OFL.txt |
| Nara Mini v1 voices (Shoon, Thazin, Ko Banyar, Htet Myat) | Burmese text-to-speech (Speak); downloaded from YeeNyunn/nara-mini-v1 on Hugging Face, SHA-256 pinned in the catalog | Apache-2.0 — Nara Mini v1, Copyright 2026 Nara contributors, https://naraaudio.app; adapted from Kokoro (hexgrad, Apache-2.0), voices developed using VoxCPM2 (OpenBMB, Apache-2.0) |
| Nara Burmese frontend (G2P) | Ported to Rust in `rust_core/src/g2p.rs` (via Mm Cut), modified: hand-rolled scanners, embedded tables, small English lexicon + letter spelling, names emitted as phonemes directly | Apache-2.0 (same attribution as above) |
| audioplayers 6.7.1 | Speak playback | MIT |
| zip crate 2.x | .nara voice-package reading | MIT |
| OpenAI Whisper-tiny/base/small weights | Other-language speech recognition (English/Chinese/Japanese/Korean/Thai; not Burmese) | Apache-2.0 (per the OpenAI model cards, verified 2026-12-17; an earlier MIT label here was not verified from any card and is corrected) |
| onnx-community Whisper-base ONNX export | Quantized encoder/decoder packs + vocab, pinned revision `27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c`, 77,931,213 B total | Apache-2.0 (export repo card, verified 2026-12-17) |
| onnx-community Whisper-tiny ONNX export | Optional fast encoder/decoder packs, pinned revision `ff4177021cc41f7db950912b73ea4fdf7d01d8e7`, 40,844,231 B (41,880,815 B with the shared vocab) | **Export repo states no licence of its own** (verified 2026-12-17); underlying OpenAI weights are Apache-2.0, same flag as small |
| onnx-community Whisper-small ONNX export | Optional quality encoder/decoder packs, pinned revision `36050c46d777d46dc4b5f43f6d90574fc38f8732`, 249,077,005 B (250,113,589 B with the shared vocab) | **Export repo states no licence of its own** (card has no licence field, verified 2026-12-17); the underlying OpenAI weights are Apache-2.0. Flagged here and in the catalog exactly as found — format conversion of Apache-2.0 weights, residual risk noted in docs/MODEL-UPDATES.md |
| SMaLL-100 model | Direct translation into Myanmar | MIT — alirezamsh/small100 |
| casawolice SMaLL-100 ONNX export | Encoder/decoder/tokenizer packs, pinned revision `5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee`, 614,866,478 B total | MIT |
| MyanmarTTS (StableTTS + Vocos) | Experimental future voice engine | CC0 1.0 weights, MIT code/vocoder |
| Rabbit Converter (Rabbit-Node) | Zawgyi ⇄ Unicode conversion rules, ported to Dart in `lib/core/zawgyi_rules.dart` (rule order preserved) | MIT — Copyright (c) 2015 Rabbit-Converter, https://github.com/Rabbit-Converter/Rabbit-Node |

Whisper is not used for Burmese: the M0 spike found Burmese Whisper
unusable, so Burmese remains on freecoco. Whisper tiny/base/small are used
only for other languages. NLLB-200 was evaluated for Myanmar translation but is
not shipped because its weights are CC BY-NC-4.0. No model is bundled
in this repository; models are downloaded separately by the app (Burmese
ASR from the `models-v1` release, voices and other-language packs from
upstream Hugging Face) and verified by SHA-256 before use.
