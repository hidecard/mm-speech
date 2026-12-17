# Architecture (M3)

One Flutter codebase + one Rust core for Android, Windows, macOS, Linux.
No iOS/web in v1, no second UI, no local HTTP server, no sidecar
executables for inference — native code links in-process.

```
Flutter UI (lib/)
  ├── ui/            Home, Dictate, Transcribe, Models, History,
  │                  Speak, Convert placeholder (M4)
  ├── core/
  │   ├── rust_bridge.dart    FRB init + honest Dart fallback
  │   ├── asr_service.dart    model paths, transcribe/FFmpeg/SRT calls
  │   ├── tts_service.dart    voice packs, chunked synthesis, WAV join
  │   ├── model_catalog.dart  pack types + fallback catalog mirror
  │   ├── model_manager.dart  download → SHA-256 verify → install
  │   ├── history_store.dart  local JSON transcript history
  │   └── sha256.dart         pure-Dart SHA-256 (fallback verification)
  └── src/rust/      generated FRB bindings (committed; regenerate with
                     flutter_rust_bridge_codegen 2.11.1)
        │ flutter_rust_bridge 2.11.1 (pinned both sides)
Rust core (rust_core/, crate mm_speech_core)
  ├── api.rs       bridge surface (transcribe, FFmpeg, SRT/VTT, catalog)
  ├── engine.rs    freecoco ONNX inference, in-process `ort`
  ├── tts.rs       Nara TTS inference, in-process `ort` (same feature)
  ├── g2p.rs       Nara Burmese frontend (G2P, ported via Mm Cut)
  ├── nara.rs      voice.json parse, phoneme tokenize, frame expand
  │                (feature `asr-ort`; honest error without it)
  ├── asr.rs       vocab parse, CTC collapse, detokenize, VAD chunking, CER
  ├── wav.rs       WAV decode (PCM/float, downmix) + resample to 16 kHz
  ├── ffmpeg.rs    FFmpeg locate/extract/burn-in (see status below)
  ├── catalog.rs   model pack source of truth (freecoco fp16, M0 decision)
  ├── sha256.rs    pure-std SHA-256
  └── srt.rs       SRT + WebVTT writers
rust_builder/      cargokit FFI plugin (vendored from Mm Cut);
                   rust_core/cargokit.yaml enables `asr-ort` in app builds
```

## ASR engine

freecoco `myanmar_asr` fp16 ONNX (M0 decision), input 16 kHz mono
float32, log-mel inside the graph, per-frame syllable ids out, greedy
CTC collapse + detokenize. ONNX Runtime is **statically linked
in-process** via the `ort` crate (=2.0.0-rc.15, same pin as Mm Cut;
`lax-feature-matching` selects the prebuilt dist per target: Android
nnapi, Windows directml, macOS coreml, Linux none). No sidecar
executable, especially on Android. The session is cached per model
path; inference is serialized (one job at a time).

Audio is energy-VAD chunked into ≤10 s segments at silence (forced
splits at the quietest frame). Defaults tuned 2026-12-16 on the
40-clip M0 set with the Rust engine: chunked CER 9.55% vs 9.91%
single-pass (clips >12 s: 12.36% vs 12.72%). Segment timestamps are
chunk media times and feed SRT/VTT cues. Output has no punctuation
beyond what the model emits (`၊`/`။`); results are editable drafts.

Dictate streams PCM16 16 kHz from the mic (`record` package), cuts
~8 s chunks at the quietest recent point, and transcribes each chunk
in order — pseudo-live, honestly labelled.

## TTS engine

Nara Mini v1 voices (Apache-2.0), ported from Mm Cut's proven
sidecar runner to in-process Rust behind the same `asr-ort` feature:
`.nara` zip package (encoder/decoder ONNX + voice.json) extracted
next to the pack once, sessions cached per package, Burmese G2P
frontend, encoder durations are **int64** (extracting as f32 was
Mm Cut's v0.1.26 bug), 24 kHz PCM16 WAV out. Speed 0.5–2.0× scales
encoder durations (no native speed input in the model). The UI
splits long text into ≤200-char sentence chunks for progress +
cancel and joins chunk WAVs with 0.2 s gaps. Playback is
audioplayers 6.7.1; WAV export via save dialog. Local smoke
2026-12-16: Shoon "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။" → 2.15 s,
peak 0.504; freecoco round-trip CER 0%.

## Audio/video formats — honest status

| Input | Path | Status |
| --- | --- | --- |
| WAV (any rate/channels) | native Rust decode | ✅ all platforms, proven |
| mp3/m4a/ogg/flac/… | FFmpeg extract → WAV | ✅ bundled FFmpeg (v0.5.0); proven on Linux with system FFmpeg, phone proof pending |
| mp4/mov/mkv/webm | FFmpeg extract → WAV | ✅ same as above |
| Subtitle burn-in | FFmpeg `subtitles` filter (libx264, mpeg4 fallback) | ✅ bundled libass + Noto Sans Myanmar font; proven on Linux, phone proof pending |

FFmpeg is **bundled** from v0.5.0 (docs/FFMPEG.md): Android
cross-built LGPL FFmpeg+libass as jniLibs `libffmpeg.so`,
Windows/Linux BtbN LGPL static builds beside the executable, macOS
bundled where an LGPL build is available. Locate order:
`$MM_SPEECH_FFMPEG`, app directory, executable directory (incl.
macOS Resources), Android native-library directory, then `PATH`.
The UI still states plainly when no FFmpeg is available and WAV
always works. Burn-in forces the bundled Noto Sans Myanmar font via
libass `fontsdir`, so it does not depend on device fonts.

## Model packs

Models are separate downloadable packs, never bundled, never committed.
The `models-v1` release assets are staged (freecoco-asr-fp16.onnx
39,336,215 B SHA-256 `0c0a365e…e40`, freecoco-vocab.json 60,989 B
SHA-256 `5154e188…e8e`, plus SHA256SUMS and attribution notes).
Catalog URLs are final
(`https://github.com/hidecard/mm-speech/releases/download/models-v1/…`);
`MODELS_HOSTED` (Rust) / `modelsHosted` (Dart) flips installable on
only after the upload is verified to resolve. Until then the Models
screen shows the packs honestly as not hosted. No fake AI output
anywhere.

## Binary assets

Icons and the Gradle wrapper jar cannot travel through the UTF-8
snapshot push route, so they are generated by
`tool/bootstrap_binaries.py` (run after cloning and in CI before
building) and gitignored.

## CI gate

`.github/workflows/build.yml`: analyze + Flutter tests + cargo
fmt/clippy/test (+ `cargo check --features asr-ort`), then Android APK
(ubuntu-24.04), Windows (windows-2022), macOS, Linux (ubuntu-24.04)
builds on every push to main. The Android job verifies
`lib/arm64-v8a/libmm_speech_core.so`, the INTERNET/RECORD_AUDIO
permissions, and APK size sanity (ORT statically linked) inside the
shipped APK; desktop jobs verify the Rust library is in each bundle.
Artifacts upload per platform; releases/tags are Smith's decision
after CI is green.

**macOS is Apple Silicon (arm64) only.** ONNX Runtime via
`ort-sys` 2.0.0-rc.15 ships no x86_64-apple-darwin prebuilt, so a
universal (arm64 + x86_64) Flutter build fails in the ort-sys build
script. `EXCLUDED_ARCHS[sdk=macosx*] = x86_64` is set for every pod
target (`macos/Podfile` post_install), the rust_builder pod
(`rust_builder/macos/mm_speech_core.podspec`), and every Runner
build configuration, so cargokit only builds `aarch64-apple-darwin`.
Intel Macs are unsupported in v1; revisit only if ORT restores
Intel prebuilts or a load-dynamic route is adopted.

## Milestones

M0 model spike ✅ → M1 skeleton ✅ (CI 5/5) → M2 Dictate +
Transcribe ✅ (CI 5/5) → M3 Speak ✅ (phone-proven v0.3.1) → M4
Convert + polish ✅ (v0.4.0) → **M5 release (in progress: FFmpeg
bundling + signing readiness v0.5.0; signing credentials are the
owner's to provide, docs/SIGNING.md)**.
See [PLAN.md](PLAN.md) and [M0-SPIKE.md](M0-SPIKE.md).
