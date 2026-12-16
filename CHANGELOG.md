# Changelog

## 0.1.0 (unreleased, M1 skeleton)

- Flutter app for Android/Windows/macOS/Linux: home with Dictate,
  Transcribe, Speak, Convert tool cards (honest milestone placeholders,
  no fake AI output), Models and History screens, system light/dark.
- Rust core via flutter_rust_bridge 2.11.1 + cargokit: core version,
  model catalog, SHA-256, SRT writer — with Dart fallback if the native
  library cannot load.
- Model manager: download/verify/install state machine with progress,
  cancel, delete, storage accounting; checksum gate tested with fixtures.
- M0 decision applied: freecoco fp16 is the sole ASR engine; Whisper
  dropped from v1. The fp16 pack is catalogued with its verified
  checksum but not hosted yet (M2 entry task), so it shows honestly as
  not installable.
- CI: analyze/test + 4-platform builds, APK native-lib + permission
  verification, per-platform artifacts.

## M0 (2026-12-15)

- Model spike on real human Burmese speech: freecoco ONNX CER 1.50%
  (fp16 pack 39.3 MB, same CER) vs Burmese Whisper base/small failing.
  Report in docs/M0-SPIKE.md.
