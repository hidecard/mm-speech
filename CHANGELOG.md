# Changelog

## 1.2.1 (PDF Reader read fix + OCR)

- PDF Reader text fix: all font names read (not only /F*),
  per-page font maps (no cross-page mix-up), nested page tree,
  visual-order e-vowel reordered to logical Unicode,
  Form XObject text included.
- OCR: scanned PDF shows Run OCR with per-page progress
  (embedded JPEG first, desktop renderer fallback, Tesseract
  mya+eng); honest error where no engine (Android pack pending).

## 1.2.0 (UI/UX — all pages)

- Loading everywhere: skeleton cards, labelled spinners, progress
  bars with real % (no fake percentages); disableAnimations respected.
- Model boxes in Models: icon box + status pill + summary boxes,
  responsive 1/2/3 columns.
- Dashboard: gradient header + summary boxes + skeleton loading.
- Switching voice/model shows a progress-bar box while it changes;
  voice cards keep their original style.
- Theme polish on every page: rounded cards, 48px touch buttons,
  rounded inputs/dialogs/chips. Light/dark follows system.

## 1.1.3 (Speak dialog + PDF text fix + macOS DMG back)

- Speak: completion now shows a dialog (Done + duration, Export WAV /
  Play-Pause / Close) instead of only a line at the bottom.
- PDF Reader: text ordered by page position, Zawgyi PDF auto-convert
  to Unicode, stray spaces before combining marks removed, wrapped
  lines rejoin into paragraphs. CID-font PDFs may still show the
  honest OCR-needed gate.
- macOS: CI runner macos-14 (retired) -> macos-15; DMG back.
- OCR: optional Tesseract (Apache-2.0, Myanmar) engine added; scanned
  PDF page rendering not wired into Reader yet.

## 1.1.2 (Stable signing fix)

- Gradle debug signingConfig now explicitly uses the cached
  ~/.android/debug.keystore, so CI release APKs keep one signature
  and install over the previous version.

## 1.1.1 (Phone bug fixes + stable signing)

- Reader: CID-font PDF garbage detection, control-char stripping, honest OCR-needed gate; default voice picks a downloaded voice.
- Audio Tools / exports: Android saveFile now passes bytes.
- Stable CI debug signing via Actions cache so updates install in place (one-time uninstall from older debug keys).

## 1.1.0 (P0/P1 review + Reader)

- Mixed Myanmar+English TTS: segmentation API, glued-boundary spacing,
  camelCase, time/version/currency/abbreviations, Project/tech vocab.
- Dictate mixed vocabulary (ရီအက် → React), Transcribe find/replace +
  honest confidence label, Subtitle dual SRT/VTT/ASS export, custom
  outline/shadow/font style, validation warnings.
- Projects workspace, atomic recovery drafts, diagnostics, export
  presets, measured-RTF benchmark helper, voice comparison.
- **Reader**: pure-Dart PDF (FlateDecode, Tj/TJ, ToUnicode) / EPUB /
  TXT extraction, page + selection reading via Speak TTS +
  pronunciation, pause/resume, speed/voice, chunk highlight,
  bookmark/history, WAV/MP3 export. Scanned PDF: honest OCR gate
  (no local OCR engine bundled yet).

## 1.0.1 (UI audit + error hunt + Whisper-tiny)

- **UI audit**: all 11 screens checked headless at 360/768/1280,
  light/dark, plus 1.3x large text and populated stress states
  (86 tests, CI-safe, no goldens). Fixed a real 56px overflow in
  Convert's output header at 360 + large text and the same pattern
  in Translation's results header.
- **Error hunt**: corrupt-JSON salvage (history, TTS projects,
  dictionary, model manifest, release info), empty/huge/non-finite
  input guards (TTS chunking/pitch/volume, audio peaks, subtitle
  times, pronunciation numbers/dates, WAV/VAD/FFmpeg/JSON parsers
  in Rust), cancel-path correctness, and output==input destruction
  guards for FFmpeg burn-in/audio tools. 25 new Dart + 14 new Rust
  regression tests.
- **Whisper-tiny fast pack** (optional): int8 encoder+decoder
  40,844,231 B new download (41,880,815 B with shared vocab),
  pinned revision, SHA-256 verified; Tiny/Base/Small picker in
  Transcribe and Batch. Fastest/smallest, lower accuracy than
  base — not measured in Mm Speech yet; never used for Burmese.
  Licence labelled exactly: Apache-2.0 weights, ONNX export repo
  states no licence. Remote catalog bumped to v3 (16 packs).
- **Not added, honestly**: freecoco fp32 (same CER as fp16, 2x
  size — fallback only), extra Nara voices (none exist), MMS-TTS /
  NLLB (CC BY-NC), MADLAD/M2M100 (size/no gain), Hy-MT quality
  translation (needs llama.cpp runtime — owner decision),
  Silero VAD / Nara SAR / punctuation models (spike first).
  See docs/MODEL-UPDATES.md.

## 1.0.0 (stability release; signing owner-gated)

- **Stability audit fixes**: post-startup errors no longer replace
  the running app; model verify errors are awaited and surfaced;
  downloads have timeouts and byte caps (model packs and app
  update, with size verification before install); history capped
  at 500 entries with an oversized-file guard; translation units
  hard-capped; batch/subtitle/translation dispose cancels work;
  old Speak outputs pruned after 7 days (project-referenced files
  kept); friendly error text strips raw paths.
- **Rust guards**: WAV channel/sample-rate validation and 4-hour
  decoded-audio cap; FFmpeg 2-hour deadline with capped stderr
  (no pipe deadlock), waveform bucket clamp, finite-value checks;
  translation hard-splits oversized sentences and caps tokenizer
  vocab; TTS duration-expansion cap; Whisper language-token bounds
  check; session lock poisoning recovers instead of bricking an
  engine until restart.
- **Not claimed**: release signing is still owner-gated
  (docs/SIGNING.md) — builds remain unsigned/debug-signed until
  the owner adds keystore secrets; real-device regression on all
  four platforms is still owed.

## 0.12.0 (test build, Translation + Converter improvements)

- **Translation workspace**: dashboard Translation card now opens its
  own screen — original/Myanmar side by side (stacked on phone),
  paragraph or sentence mode, per-unit quality flag (Looks OK /
  Check this), copy Myanmar/bilingual, bilingual TXT export, save to
  history and recent translations. SMaLL-100 remains gist-level and
  is labelled as such.
- **Glossary protection**: custom-dictionary glossary section
  (file format v3; pronunciation/corrections untouched) — protected
  terms keep the user's Myanmar form exactly; if the model drops a
  term it is reported, not hidden.
- **Converter**: batch/file import (multiple .txt/.md, per-file
  result + copy/export, combined export), mixed-encoding line
  highlight (Zawgyi/Unicode/not-sure legend), before/after compare
  (side by side on desktop), and a conversion report with line and
  changed counts.

## 0.11.1 (test build, one-tap update install)

- **One-tap update install**: when a newer GitHub release tag is
  found, Download & Install fetches the platform asset with progress
  and opens the system installer directly (Android ACTION_VIEW via
  FileProvider, `REQUEST_INSTALL_PACKAGES`; desktop opens the
  downloaded zip/deb/dmg with the OS). Android installs **over** the
  old version (same package + signature), so downloaded models,
  history and settings are kept — no uninstall/reinstall. The user
  still confirms in the system dialog: silent overwrite is not
  possible for a sideloaded app. If "install unknown apps" is not
  yet allowed for Mm Speech, the settings page opens first; tap
  Install again after allowing.

## 0.11.0 (test build, Whisper-small quality pack + model updates)

- **Whisper-small int8 quality pack** for other-language Transcribe
  and Batch: Base/Small picker (persisted), shared `whisper-vocab`,
  249,077,005 B new download (250,113,589 B with vocab), pinned HF
  revision, SHA-256 verified. Expected higher accuracy than base is
  **not yet measured**, and phone speed/memory for the 250 MB pack
  are **unverified** — the UI says so. Never used for Burmese.
- **Remote model catalog**: `models/catalog.json` (schema 1,
  catalog v2) fetched from GitHub on opening Models (opt-out toggle
  persisted, manual "Check for model updates" always available),
  validated (schema, monotonic catalog version with downgrade
  rejection, GitHub/Hugging Face host allowlist, 64-hex SHA-256,
  positive size), cached for offline use, merged over the bundled
  catalog with honest provenance. Packs never download by
  themselves.
- **Model updates**: installed-manifest sidecar with legacy
  migration, Update/Repair/New/Needs-newer-app badges, size-delta
  copy, and a backup-rename swap so the old pack keeps working
  until the new file verifies. Unknown-engine or
  `minAppVersion`-gated packs are shown as needing a newer app and
  are not installable.
- **Streaming SHA-256** verification: packs are hashed in chunks
  from disk instead of being loaded whole into memory.
- **Licence correction** (verified 2026-12-17,
  docs/MODEL-UPDATES.md): Whisper weights are Apache-2.0 per the
  OpenAI model cards, not MIT as previously labelled; the
  whisper-base ONNX export card is also Apache-2.0, while the
  whisper-small export repo states no licence of its own. Catalog,
  README and THIRD_PARTY_NOTICES now state this exactly.
- Nara voice URLs pinned to the verified upstream revision
  `3bb67349…` instead of the mutable `main` branch (same bytes and
  hashes).

## 0.10.0 (test build, Batch Processing + Audio Tools)

- **Batch Transcription** workspace: queue many audio/video files,
  sequential on-device transcription (Myanmar freecoco or Whisper
  other-language), per-file status/progress, cancel (before next
  stage/file — a running native transcription cannot be
  interrupted), retry failed, export TXT/SRT per file, save to
  History.
- **Audio Tools** workspace: trim (start/end), merge (concat 2+),
  split by time into parts, waveform peaks display, volume (dB),
  speed 0.25–4x (atempo chain), silence removal, loudnorm
  normalize, convert WAV/MP3/FLAC/OGG/M4A via bundled/system
  FFmpeg. Encoder availability is probed from the real binary and
  missing encoders are labelled in the UI (e.g. MP3 absent on the
  minimal Android FFmpeg) instead of failing silently.

## 0.9.1 (test build, Advanced TTS + Long Text)

- **Voice preview** per installed voice, **favorite** (star) and
  **recently used** voices, persisted locally.
- **Volume** (0–1.5×), **sentence pause** (0–2000 ms between
  segments) and **pitch** (±6 semitones, DSP resample — duration
  changes inversely; the Nara model has no pitch parameter, stated
  in UI).
- **Long text** up to 50,000 chars: automatic segmentation,
  per-segment progress + cancel, concatenation with pauses,
  segment list with **regenerate selected segment**.
- **TTS projects**: save/reopen/delete locally (text, voice,
  speed/volume/pause/pitch, pronunciation mode, segments) as JSON.
- **Export MP3** via bundled/system FFmpeg libmp3lame where
  available (honest error + WAV fallback where the encoder is
  absent, e.g. minimal Android FFmpeg).

## 0.9.0 (test build, Live Dictation + Custom Dictionary)

- **Live Dictation**: shorter pseudo-live chunks (max ~4 s, earlier
  flush on a silence gap after speech), Start/Pause/Resume/Stop,
  recording timer, smoothed input-level bar, partial-chunk status.
- **Auto punctuation** (rule-based Myanmar sentence/question
  endings) and **voice commands** (ပုဒ်မ → ။, ကော်မာ → ၊,
  မေးခွန်းအမှတ် → ?, စာကြောင်းအသစ် / အသစ်စာပိုဒ် → newline),
  each toggleable.
- **Custom Dictionary corrections** for Dictate (heard → correct,
  names/tech terms), stored as a separate section of the shared
  custom dictionary file; applied to every chunk.
- Microphone selection where the platform lists input devices
  (default mic otherwise, stated in UI); noise suppression /
  echo cancel / auto gain requested from the recorder.
- Dictation text stays fully editable; Copy, Export TXT and
  Save to history as before. Responsive two-column layout on
  wide screens.

## 0.8.0 (test build, Subtitle Studio)

- **Subtitle Studio** workspace (dashboard + from Transcribe
  result): edit segment text and start/end times, split/merge,
  add/delete, search + batch replace, dual Original/Myanmar
  side-by-side editing, proportional timeline with tap-to-select.
- **Style**: presets (Default/TikTok bold/Clean white/Top banner/
  Large readable), font size, text/background color, background
  opacity, position, alignment, bold — carried into ASS export and
  burn-in `force_style`.
- **Export** SRT/VTT/ASS/TXT; styled burn-in with real progress
  and cancel.
- **Video preview** on Android/macOS (video_player); Windows/Linux
  show an honest style-preview box (no official plugin there) —
  burn-in still applies the chosen style.
- Responsive editor: side-by-side preview/style on wide screens,
  stacked on phone; goldens at 360/768/1280 light+dark.

## 0.7.0 (test build, Smart Pronunciation Engine + dashboard + Model Manager)

- **Smart Pronunciation Engine (P0)**: English/tech words in mixed
  text are read in Myanmar phonetics from a default dictionary
  (Hello = ဟဲလို, Computer = ကွန်ပျူတာ, JavaScript =
  ဂျာဗားစခရစ်, API = အေ ပီ အိုင်, …). Modes Auto (default) /
  Myanmar Phonetic / Original / Custom; unknown words are not
  force-converted in Auto; original text is preserved. Custom
  dictionary with CRUD, search and JSON import/export
  (case-insensitive, overrides defaults). Numbers, dates, URLs and
  emails are normalized to spoken Myanmar. Speak shows Original vs
  Reading Preview and TTS reads the reading text.

- **Dashboard home**: Workspaces (Dictate, Transcribe & Subtitle,
  Text to Speech, Translation, Zawgyi/Unicode), Recent Projects from
  History, and Model Status (ASR / Whisper / Translation / TTS).
- **Model Manager**: per-pack version, size and SHA-256 shown;
  downloads resume via HTTP Range from the `.part` file (cancel or a
  network drop no longer restarts a 615 MB pack), Retry, integrity
  re-verify of installed packs, delete, and storage total.
- `docs/ROADMAP.md`: revised v0.7–v1.0 roadmap, 8 modules, Top 5.
- **App auto-update**: launch check against GitHub releases (opt-out,
  no telemetry), update dialog with notes, per-platform asset
  download with progress; no silent install.
- **Responsive UI**: dashboard grid adapts 360/768/1280, light/dark.
- `docs/MODEL-UPDATES.md`: verified Whisper-small quality pack data
  and remote-catalog update design (engine picker in v0.7.1).

## 0.6.1 (test build, Windows burn-in fix)

- Fix subtitle burn-in on Windows: the `fontsdir=C:/Users/…` drive
  colon broke FFmpeg filter parsing (single-level escaping). Filter
  option values now use correct two-level FFmpeg escaping.

## 0.6.0 (test build, other-language transcription + Myanmar translation)

- **Transcribe source-language picker**: Myanmar keeps using freecoco;
  English, Chinese, Japanese, Korean, Thai, and Auto-detect use
  Whisper-base int8 ONNX packs (77,931,213 B total, SHA-256 pinned,
  MIT weights / Apache-2.0 ONNX export). Uploaded MP3/video files use
  the existing FFmpeg extraction path, then produce the original
  transcript and timed SRT/VTT subtitles. Whisper-base Chinese and
  Thai transcripts can be rough.
- **Translate to Myanmar**: SMaLL-100 ONNX packs (614,866,478 B total,
  SHA-256 pinned, MIT) translate timed segments directly into Burmese
  on-device with beam search. The UI labels this gist-level; names and
  numbers should be checked. Myanmar TXT/SRT/VTT exports are separate,
  burn-in prefers Myanmar segments when translated, and History saves
  the Myanmar result when available.
- No cloud API is used. Models download only when the user chooses the
  relevant language/feature and are checksum-verified before use.

## 0.5.0 (test build, FFmpeg bundling + signing readiness)

- **FFmpeg bundled** (docs/FFMPEG.md): Android ships a cross-built
  LGPL FFmpeg with libass as jniLibs `libffmpeg.so`, so video/audio
  extraction and subtitle burn-in work on the phone with no system
  FFmpeg; Windows/Linux ship BtbN LGPL static builds beside the
  executable; macOS bundles where an LGPL build is available and
  otherwise uses a system FFmpeg. Locate order now also covers the
  executable directory (desktop bundles, macOS Resources) and the
  Android native-library directory.
- **Burmese subtitle font bundled**: Noto Sans Myanmar (OFL-1.1,
  192 KB asset) is extracted on first burn-in and passed to libass
  via `fontsdir` + forced font name, so burned subtitles render
  Burmese even on devices with no Burmese font.
- **Signing readiness** (docs/SIGNING.md): Android release signing
  is env-gated on CI secrets and falls back to debug signing when
  they are absent; exact keystore/secret steps for the owner, plus
  Windows Authenticode and macOS notarization notes. No keystore
  or secret is in the repo. First release-signed APK will need a
  one-time uninstall/reinstall over debug-signed test builds.

## 0.4.0 (test build, M4 Convert + polish)

- **Convert is live**: Zawgyi ⇄ Unicode both ways (Rabbit Converter
  rules ported to Dart, MIT — see THIRD_PARTY_NOTICES.md), encoding
  auto-detection with an honest "Not sure" for ambiguous text,
  mixed-encoding normalization, spacing cleanup, swap/copy/paste,
  TXT export and History (kind `convert`). No model download needed.
- **Fix (found on a real phone, v0.3.1)**: after Speak worked,
  Dictate failed with "ONNX Runtime init failed: only one
  environment is allowed per process" — ASR and TTS each created
  their own ORT environment. Both engines now share one
  process-wide environment (`rust_core/src/ort_env.rs`), so Speak
  then Dictate in the same session both run.
- Polish: all screens checked phone + desktop, light + dark
  (goldens); Convert card on Home is Ready.

## 0.3.1 (test build, phone fixes)

- **Fix (found on a real phone, v0.3.0)**: Models screen died with
  `PathNotFoundException` on `freecoco-asr-fp16.pack.part` — storage
  accounting read the length of a `.part` file that a finishing or
  cancelled download had just renamed/deleted, and the screen
  re-scanned on every progress notification. Missing files now
  count as 0 (`fileLengthOrZero`), the scan never throws, scans are
  coalesced, and the screen keeps its last known total on error.
  Same-pattern audit: WAV/text export length checks guarded,
  `_exportWav` errors now show in-app instead of crashing.
- Regression tests: fresh/nonexistent models dir, `.part`-only,
  final-only, vanished-file length, scan-vs-rename race.
- **Fix (same phone test)**: both engines dead — "Rust core is not
  loaded". Root cause proven from the shipped APK:
  `libmm_speech_core.so` had `NEEDED libc++_shared.so` (ort-sys
  Android default) but no such file was packaged, so dlopen failed.
  Android CI now static-links libc++ (`ORT_CXX_STDLIB=""` +
  whole-archive `libc++_static.a`, Mm Cut v0.1.34 route) and fails
  if the core's NEEDED libs are not system-only or undefined
  `__ndk1` symbols remain. Init errors are no longer swallowed:
  Home/Models show the exact core status/error.

## 0.3.0 (test build, M3 Speak)

- **Speak**: Burmese text → Nara Mini v1 AI voice in-process (Rust +
  ONNX Runtime, ported from Mm Cut's proven TTS: G2P frontend,
  encoder/decoder, 24 kHz WAV). Four voices (Shoon default, Thazin,
  Ko Banyar, Htet Myat) as 173 MB downloadable packs from upstream
  Hugging Face, SHA-256 pinned; only the chosen voice downloads.
- Speed control 0.5–2.0× via encoder-duration scaling; long text
  synthesizes in sentence chunks with progress + cancel; playback
  (audioplayers 6.7.1), WAV export, save to history.
- Verified locally: Shoon smoke "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။" →
  2.15 s non-silent audio; round-trip through freecoco ASR reads it
  back at CER 0%.

## 0.2.0 (unreleased, M2 Dictate + Transcribe)

- **ASR engine in-process**: freecoco fp16 ONNX via `ort` 2.0.0-rc.15
  statically linked into the Rust core on Android/Windows/macOS/Linux
  (feature-gated `asr-ort`; plain `cargo test` stays pure-std).
  Greedy CTC decode + Burmese detokenization, energy VAD chunking
  ≤10 s (tuned on the 40-clip M0 set: CER 9.55% chunked vs 9.91%
  single-pass; >12 s clips 12.36% vs 12.72%).
- **Dictate**: mic capture (PCM16 16 kHz stream, runtime permission),
  ~8 s pseudo-live chunks cut at quiet points, editable result,
  copy, save to history.
- **Transcribe**: audio/video file → timestamped segments, editable
  text, TXT/SRT/VTT export, subtitle burn-in for video. WAV decodes
  natively everywhere; compressed formats extract via FFmpeg when
  one is found (located, not yet bundled — UI says so honestly).
- **History**: local JSON store (list/open/delete, export), no cloud.
- **Model hosting staged**: `models-v1` release assets prepared
  (freecoco-asr-fp16.onnx 39,336,215 B + freecoco-vocab.json,
  SHA256SUMS, attribution); catalog URLs are final and installable
  flips on once the upload is verified live.
- macOS mic/network/file entitlements; record + file_picker pinned
  for Flutter 3.35.
- **macOS is Apple Silicon (arm64) only**: `ort-sys` has no
  x86_64-apple-darwin prebuilt, so the universal build cannot link
  the ASR engine. `EXCLUDED_ARCHS[sdk=macosx*] = x86_64` in the
  Podfile, rust_builder podspec, and Runner project; Intel Macs
  unsupported in v1.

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
