# Mm Speech

**Offline Myanmar Speech & Language Studio — Android, Windows, macOS, Linux.**

*Your Voice. Your Language. Your Freedom.*

မြန်မာအသံနဲ့ စာ — internet မလိုဘဲ။
(Burmese voice and text — without the internet.)

Mm Speech is a free, cross-platform toolkit for the Burmese language.
Everything runs on your own device: no account, no API key, no per-use fee,
and your audio and text never leave your phone or computer.

## Tools

| Tool | What it does |
| --- | --- |
| **Dictate** | Speak Burmese → text |
| **Transcribe** | Audio or video file → text + SRT/VTT subtitles; Myanmar uses freecoco, English/Chinese/Japanese/Korean/Thai can use Whisper tiny/base/small and translate into Myanmar, with optional subtitle burn-in |
| **Speak** | Burmese text → natural AI voice, WAV export |
| **Convert** | Zawgyi ⇄ Unicode conversion and text cleanup |
| **Subtitle Studio** | Edit/style subtitles, ASS export, styled burn-in |
| **Translation** | Other languages → Myanmar workspace (gist-level, labelled) |
| **Batch** | Queue many audio/video files for transcription |
| **Audio Tools** | Trim/merge/split/waveform/volume/speed/silence/normalize/convert |
| **Reader** | PDF/EPUB/TXT import, page selection, read aloud (Myanmar voice + Smart Pronunciation), bookmark, WAV/MP3 export; scanned PDF needs OCR (not bundled, honest gate) |
| **Projects** | Project workspace, export presets, diagnostics, recovery |
| **Models** | Download/update/verify model packs (SHA-256, resume) |

## Platforms

One Flutter codebase + one Rust core, released for all four platforms:

- 📱 Android (APK)
- 🪟 Windows (setup.exe)
- 🍎 macOS (DMG, Apple Silicon / arm64 only — ONNX Runtime ships no
  Intel mac prebuilt, so Intel Macs are unsupported in v1)
- 🐧 Linux (DEB)

## Status

**v1.2.1 (PDF Reader read fix + OCR).** PDF text reads all font
names with per-page font maps, nested page tree, visual-order
e-vowel reordered to logical Unicode, Form XObject text included;
scanned PDFs show Run OCR with per-page progress (honest error
where no engine — Android OCR pack pending). Previous: v1.2.0
UI/UX all pages (loading/skeleton/progress, voice cards keep their
original style); v1.1.3 Speak dialog + PDF text fix + macOS DMG;
v1.1.0 P0/P1 review + Reader. Earlier: v1.0.1 UI audit + Whisper-tiny
fast pack; v1.0.0 stability. A newer GitHub
release tag offers Download & Install in-app: the platform asset
downloads with progress and the system installer opens directly —
on Android it installs over the old version, keeping downloaded
models, history and settings (you still confirm in the system
dialog; silent overwrite is not possible sideloaded). Previous:
v0.11.0 Whisper-small quality pack + model updates. Optional Whisper-small int8 pack (250.1 MB with shared vocab; accuracy gain and phone speed/memory not yet measured) with a Base/Small picker in Transcribe and Batch; remote model catalog (`models/catalog.json`) with validation, offline cache, opt-out, update/repair badges and a manifest sidecar; streaming SHA-256 verification; Whisper licence labels corrected to the verified Apache-2.0 cards (small export repo states no licence). Previous: v0.10.0 Batch Processing + Audio Tools. Previous: v0.9.1 Advanced TTS + Long Text. Voice preview/favorite/recent, volume/pause/pitch (DSP), long-text segmentation with segment regenerate, TTS projects, MP3 export via FFmpeg where available. Previous: v0.9.0 Live Dictation + Custom Dictionary. Pseudo-live dictation with pause/resume, timer, level meter, voice-command + auto punctuation and dictionary corrections. Previous: v0.8.0 Subtitle Studio. Segment editor with
timeline, dual Original/Myanmar editing, style presets, ASS export
and styled burn-in with progress/cancel; video preview on
Android/macOS, style preview on Windows/Linux. Previous: v0.7.0
Smart Pronunciation Engine + dashboard + Model Manager. *Your Language. Your Voice. Your Privacy.*
Speak now reads English/tech words in Myanmar phonetics
(Hello = ဟဲလို, JavaScript = ဂျာဗားစခရစ်) with Auto/Myanmar
Phonetic/Original/Custom modes, a custom dictionary
(CRUD/search/JSON import-export) and an Original vs Reading
Preview. Dashboard home
with Workspaces, Recent Projects and Model Status; Model Manager
shows version/size/SHA-256 per pack with resume download, retry,
integrity re-verify, delete and storage total. See
[docs/ROADMAP.md](docs/ROADMAP.md) for the v0.7–v1.0 roadmap. All four tools are live: Dictate (mic, chunked
pseudo-live), Transcribe (audio/video file → text + SRT/VTT, subtitle
burn-in with bundled LGPL FFmpeg + libass and a bundled Noto Sans
Myanmar font; other languages via Whisper-base, then optional
on-device SMaLL-100 translation into Myanmar), Speak
(Burmese text → Nara Mini v1 AI voice, 4 voices, speed control, WAV
export) and Convert (Zawgyi ⇄ Unicode with auto-detection, mixed-text
normalization and cleanup — pure Dart, no model needed). Engines run
in-process (Rust + ONNX Runtime), with local history and
SHA-256-verified model packs downloaded on demand. Release signing
is wired but waiting on owner credentials — see
[docs/SIGNING.md](docs/SIGNING.md); FFmpeg bundling details in
[docs/FFMPEG.md](docs/FFMPEG.md).
M0 spike: **freecoco fp16 is the Burmese ASR engine** (CER 1.50% on
real human Burmese speech; Whisper is not used for Burmese). Whisper-base
is used only for other languages. Plan, spike report
and architecture: [docs/PLAN.md](docs/PLAN.md),
[docs/M0-SPIKE.md](docs/M0-SPIKE.md),
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

After cloning, generate binary assets (icons, Gradle wrapper) once:

```sh
python3 tool/bootstrap_binaries.py
flutter pub get
flutter run
```

## How it works

- Models are separate downloadable packs (SHA-256 verified). After download,
  every tool works fully offline. The model list can update from
  `models/catalog.json` in this repo (validated, cached, opt-out in
  Models); packs themselves never download without a tap.
- Speech recognition: freococo `myanmar_asr` (ONNX, Apache-2.0) for
  Burmese, chosen by the M0 spike over Burmese fine-tuned Whisper;
  Whisper int8 for English/Chinese/Japanese/Korean/Thai: base
  (77.9 MB) or the optional small quality pack (250.1 MB with the
  shared vocab; not yet measured on a phone). Weights Apache-2.0
  per the OpenAI cards; the base ONNX export card is Apache-2.0,
  the small export repo states no licence of its own (see
  THIRD_PARTY_NOTICES.md).
- Myanmar translation: SMaLL-100 ONNX (MIT, 614.9 MB), direct
  source-language → Myanmar, gist-level and fully on-device. See
  [docs/OTHER-LANGUAGE.md](docs/OTHER-LANGUAGE.md).
- Burmese voices: Nara Mini v1 (Apache-2.0), shared with
  [Mm Cut](https://github.com/hidecard/mm-cut).
- Native inference runs in-process (Rust + ONNX Runtime via
  flutter_rust_bridge), not as sidecar executables.

## Related projects

- [Mm Cut](https://github.com/hidecard/mm-cut) — free cross-platform video
  editor with Burmese auto captions and AI voice.
- [AtuThin](https://www.atuthin.com/) — free Burmese learning site,
  385 courses.

## License

MIT — see [LICENSE](LICENSE). Model licences and attribution are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md); each model keeps its own
licence.

---

## မြန်မာအကျဉ်း

Mm Speech သည် မြန်မာဘာသာအတွက် အခမဲ့ cross-platform toolkit ဖြစ်ပြီး
Android, Windows, macOS, Linux လေးခုလုံးတွင် အသုံးပြုနိုင်မည်။
အသံပြောရင် စာထွက်ခြင်း (Dictate)၊ audio/video file မှ စာနှင့် subtitle
ထုတ်ခြင်း (Transcribe)၊ စာမှ မြန်မာ AI အသံထုတ်ခြင်း (Speak)၊
Zawgyi ⇄ Unicode ပြောင်းခြင်း (Convert) တို့ ပါဝင်မည်။
Model များ download လုပ်ပြီးနောက် internet မလိုဘဲ အကုန် offline
အလုပ်လုပ်မည်။ အသေးစိတ် plan ကို [docs/PLAN.md](docs/PLAN.md) တွင်
ဖတ်နိုင်သည်။
