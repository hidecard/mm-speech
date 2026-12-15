# Mm Speech — Burmese Language Toolkit

## Plan v1 (2026-12-15)

Offline Burmese speech toolkit for **Android, Windows, macOS and Linux**.
One Flutter UI, one Rust core, on-device models, no API key, no per-use fee,
free distribution.

> Tagline: **မြန်မာအသံနဲ့ စာ — internet မလိုဘဲ**
> (Burmese voice and text — without the internet.)

---

## 1. Why this instead of a TTS-only studio

A text-to-speech studio alone is a narrow, occasional-use tool: the user gets a
WAV file and still needs another editor. Mm Speech is a daily utility with
four tools that share one model manager, one history and one UI:

| Tool | What it does | Who uses it |
| --- | --- | --- |
| **Dictate** | Speak Burmese → text (mic, chunked live) | Everyone; Gboard Burmese voice typing is weak, especially mixed English |
| **Transcribe** | Audio **or video** file → Burmese text + SRT/VTT subtitles, optional subtitle burn-in video export | Creators, teachers, journalists, meeting notes |
| **Speak** | Burmese text → natural voice (WAV export) | Creators, teachers, accessibility, AtuThin lessons |
| **Convert** | Zawgyi ⇄ Unicode, text cleanup | Office workers, students, anyone pasting old Burmese text |

Positioning note: offline Burmese voice typing already exists on iOS
(MSpeech / MBoard, using the same freococo ASR model family), and their users
are publicly asking for Android and PC versions. Nobody yet ships one toolkit
across Android + Windows + macOS + Linux with dictation, transcription,
subtitles, TTS and Zawgyi conversion together. That is the gap Mm Speech
fills, and it feeds Smith's existing projects: Mm Cut (captions/voice),
AtuThin (lesson listening, marketing videos).

## 2. Models — reuse proven assets first

### 2.1 Speech-to-text (Dictate + Transcribe)

Three candidates, all Apache-2.0, all already partly proven in Mm Cut.
**M0 spike decides by measurement, not by model card claims.**

| Candidate | Size | Notes |
| --- | --- | --- |
| freococo `myanmar_asr` ONNX export (thura2) | 78 MB | 23.8M-param Conformer CTC, 9.42% SER held-out / 12.30% new-data (author-reported). Input 16 kHz mono float32, log-mel inside graph, greedy CTC syllable output. Already runs on phones in other apps via ONNX Runtime. |
| Burmese fine-tuned Whisper base q5_0 | 53 MB | Already converted, pinned and hosted for Mm Cut. Near-exact on the one synthesized sample tested; human speech untested. Gives segment timestamps — good for subtitles. |
| Burmese fine-tuned Whisper small q5_0 | 167 MB | Quality option, same caveats. Exact on the synthesized sample. |

Known weaknesses to test honestly: mixed Burmese+English phrases, numbers,
names, punctuation (CTC syllable output has no punctuation — needs a
detokenizer + punctuation/spacing restoration step), long audio (chunk with
VAD), noisy rooms, phone mics.

Possible split: freococo CTC for fast dictation, Whisper fine-tune for
subtitle transcription with timestamps. Only if the spike shows both earn
their download size.

### 2.2 Text-to-speech (Speak)

| Candidate | Size | Notes |
| --- | --- | --- |
| Nara Mini v1 voices (Shoon, Thazin, Ko Banyar, Htet Myat) | ~173 MB **each** | ONNX, Apache-2.0, already pinned + G2P ported + proven end-to-end in Mm Cut shipped binaries. Download per voice, never bundle all four. |
| MyanmarTTS (StableTTS + Vocos) | ~120 MB | CC0 weights, but PyTorch `.pt`, ONNX export unproven, reference-audio voice cloning (male/female presets unproven), Android CPU speed unknown. **Experimental engine for v2, never a v1 blocker.** |

### 2.3 Zawgyi ⇄ Unicode (Convert)

Rabbit Converter rules (Dart port exists for Flutter) or Google
`myanmar-tools` (Apache-2.0). Verify the exact licence of the port we ship.
Add encoding detection (don't convert Unicode text by mistake) and a
before/after diff view. Conversion is never 100% — say so in the UI.

### 2.4 Model manager (shared, from Mm Cut)

- App installs small; models are separate downloadable packs with SHA-256
  verification, progress, cancel, delete, storage usage per model.
- After download everything works fully offline. No account, no telemetry,
  user audio/text never leaves the device.
- Explore int8 quantization of the ASR model in the spike (78 MB → ~20–40 MB
  if quality holds) — download size matters for Myanmar users.

## 3. Architecture

```
Flutter UI (one codebase: Android / Windows / macOS / Linux)
        │  flutter_rust_bridge (in-process FFI)
Rust core
  ├── asr        ONNX Runtime (ort) + whisper.cpp binding, VAD chunking,
  │              CTC decode, detokenize, punctuation, SRT/VTT writer
  ├── tts        Nara ONNX inference, Burmese G2P, WAV writer
  ├── text       Zawgyi/Unicode, normalization, number reading
  ├── audio      decode (wav/mp3/m4a…), resample 16 kHz, mic capture bridge
  ├── models     registry, download, checksum, storage
  └── store      SQLite history + settings, file management
```

Rules learned from Mm Cut, applied from day one:

1. **In-process native libraries, not sidecar executables** — especially on
   Android, where sidecar bundling (jniLibs naming, libc++ gaps) is still
   the hardest recurring failure.
2. **Android is a first-class target in the model gate**, not a port later:
   every model is benchmarked on a real mid-range phone (RTF, RAM, heat)
   before UI work depends on it.
3. **CI builds all four platforms from the first week** (APK, EXE, DMG, DEB),
   Linux pinned to ubuntu-24.04 (glibc), and CI verifies native libraries
   are actually inside the APK.
4. Small crate count (above), no React second UI, no local HTTP server.
5. Never fake AI output: if a model is not installed, the tool says so and
   offers the download.

Audio/video input scope: v1 transcribes audio files (wav/mp3/m4a/ogg) **and
video files** (mp4/mov/mkv/webm) — FFmpeg extracts the audio track, and an
optional export burns the edited subtitles back into the video. FFmpeg
bundling reuses Mm Cut's packaging work per platform. Text-to-video creation
stays in Mm Cut; Mm Speech does not become a second video editor.

## 4. Screens (MVP)

- **Home** — four big tool cards, model status, recent history.
- **Dictate** — big mic button, waveform, chunked live text (5–10 s VAD
  segments; honest pseudo-live, not word-by-word streaming), edit, copy,
  share, save to history.
- **Transcribe** — pick audio file, progress with cancel, editable result
  with timestamps, export TXT / SRT / VTT.
- **Speak** — text editor, voice picker (download state per voice), speed,
  play/pause, export WAV (MP3 later, encoder licence check first).
- **Convert** — paste text, auto-detect encoding, convert both ways, diff
  highlight, copy.
- **Models** — download/delete packs, sizes, licences, attribution.
- **History / Settings** — past dictations/transcriptions/voices, storage,
  theme follows system.

UI must be checked at phone + desktop widths, light + dark, before every
release — no component overlap (Mm Cut lesson).

## 5. Milestones and gates

| Milestone | Work | Gate to pass |
| --- | --- | --- |
| **M0 — Model spike** | Same human Burmese recordings through freococo ONNX vs Whisper base vs small; Nara voice re-check; Android phone benchmark; int8 test | CER + RTF + RAM numbers on real speech; Smith listens and approves quality; engine choice recorded |
| **M1 — Skeleton** | Flutter + Rust workspace, 4-platform CI, model manager, empty tools | APK/EXE/DMG/DEB build green; native libs verified inside APK |
| **M2 — Dictate + Transcribe** | Mic capture, VAD chunking, ASR, detokenize/punctuation, audio+video input (FFmpeg extract), SRT export, subtitle burn-in, history | Real-phone dictation usable; video → subtitle → burn-in round-trip works on phone + desktop |
| **M3 — Speak** | Nara voices, G2P, playback, WAV export | All 4 voices synthesize on phone + desktop |
| **M4 — Convert + polish** | Zawgyi/Unicode + detection, history, settings, onboarding/model download UX | Phone + desktop light/dark visual QA pass |
| **M5 — Release** | Signing (Android keystore, Windows, macOS notarization), GitHub release with APK/EXE/DMG/DEB + SHA256SUMS, README (EN + မြန်မာ), About/topics, THIRD_PARTY_NOTICES | Clean install test on each platform; offline test (airplane mode) |

Rough estimate: M0 about a week of measurement; M1–M4 a few weeks each
depending on Android native-library friction; M5 gated on signing
credentials only Smith can provide. No date promises until M0 numbers exist.

## 6. Testing

- **Burmese test set**: real human recordings (male/female, quiet/noisy,
  numbers, English-mixed, names, long passages) — synthesized speech alone
  is not evidence. Report CER/WER per engine.
- **Performance**: cold model load, RTF, peak RAM, battery/heat on a
  mid-range Android phone; long-audio (30+ min) chunking without OOM.
- **Offline**: airplane-mode run of every tool after model download.
- **Cross-platform**: same input → same transcript/audio on all four OSes.
- **Visual QA**: phone + desktop, light + dark, screenshots reviewed before
  release (verify-before-shipping rule).

## 7. Risks

| Risk | Mitigation |
| --- | --- |
| ASR quality on real speech / English-mixed is weak | M0 spike with honest CER; editable results everywhere; two-engine option |
| Model downloads too big (78 MB ASR, 173 MB/voice) | Per-voice packs, int8 exploration, resume-able downloads, clear sizes before download |
| Android native ONNX/whisper bundling breaks | In-process FFI, CI APK content check, real-phone test every milestone |
| Punctuation/spacing restoration is poor | Rule-based first, measure, label output as editable draft |
| Scope creep (keyboard IME, translation, OCR, LLM chat) | Explicitly post-v1; Android keyboard is its own project phase |
| Signing/notarization delays | Start credential prep at M1, not M5 |

## 8. After v1 (in order)

1. MyanmarTTS as an experimental extra voice engine (if ONNX export +
   Android speed pass their own spike).
2. Desktop system-wide dictation hotkey; Android share-sheet / quick tile.
3. Pronunciation dictionary for Speak; batch transcription.
4. OCR for Burmese documents; offline Burmese⇄English translation.
5. Android keyboard (IME) with voice typing — separate phase, own plan.

## 9. Monetization / distribution

Free core, no ads in v1, no account. Distribution: GitHub releases
(APK/EXE/DMG/DEB) first, stores later. Value loop: Mm Speech users →
Mm Cut (video) and AtuThin (learning); AtuThin/Mm Cut users → Mm Speech.
Optional later: donation link, paid "pro" model packs — only if quality
difference is real and licences allow.

## 10. Decisions needed from Smith

1. Name: **Mm Speech** (working name) — keep or rename?
2. Start with **M0 model spike** now?
3. Public GitHub repo from the start (like Mm Cut) or private until v1?
4. Android keyboard in scope later, or never?
