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
| FFmpeg (located on device, not yet bundled) | Compressed audio/video extraction, subtitle burn-in | LGPL-2.1+ for the builds we will bundle; a system FFmpeg keeps its own licence |
| Nara Mini v1 voices (Shoon, Thazin, Ko Banyar, Htet Myat) | Burmese text-to-speech (Speak); downloaded from YeeNyunn/nara-mini-v1 on Hugging Face, SHA-256 pinned in the catalog | Apache-2.0 — Nara Mini v1, Copyright 2026 Nara contributors, https://naraaudio.app; adapted from Kokoro (hexgrad, Apache-2.0), voices developed using VoxCPM2 (OpenBMB, Apache-2.0) |
| Nara Burmese frontend (G2P) | Ported to Rust in `rust_core/src/g2p.rs` (via Mm Cut), modified: hand-rolled scanners, embedded tables, small English lexicon + letter spelling, names emitted as phonemes directly | Apache-2.0 (same attribution as above) |
| audioplayers 6.7.1 | Speak playback | MIT |
| zip crate 2.x | .nara voice-package reading | MIT |
| MyanmarTTS (StableTTS + Vocos) | Experimental future voice engine | CC0 1.0 weights, MIT code/vocoder |
| Rabbit Converter (Rabbit-Node) | Zawgyi ⇄ Unicode conversion rules, ported to Dart in `lib/core/zawgyi_rules.dart` (rule order preserved) | MIT — Copyright (c) 2015 Rabbit-Converter, https://github.com/Rabbit-Converter/Rabbit-Node |

Whisper was dropped from Mm Speech v1 by the M0 spike (it remains in
Mm Cut). No model is bundled in this repository; models are downloaded
separately by the app (ASR from the `models-v1` release, voices from
upstream Hugging Face) and verified by SHA-256 before use.
