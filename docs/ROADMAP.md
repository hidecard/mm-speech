# Mm Speech — Roadmap

**Mm Speech — Complete Offline Myanmar Speech & Voice Studio.**
*Your Language. Your Voice. Your Privacy.*

Burmese speech-to-text, text-to-speech, smart pronunciation,
translation, subtitles and audio processing in one place. Local
processing, existing on-device models, preset voices and free
distribution are kept throughout: no account, no API key, no cloud,
no telemetry.

## Modules (8)

1. Dictate — Burmese speech to text
2. Transcribe & Subtitle Studio
3. Text to Speech (Speak)
4. Smart Pronunciation Engine
5. Translation (other languages → Myanmar)
6. Zawgyi / Unicode Converter
7. Audio Tools
8. Model Manager

## Top 5 priorities

1. **Smart Pronunciation Engine** — English/tech words read naturally
   in Myanmar phonetics, with custom dictionary and reading preview.
2. **Subtitle Studio** — edit subtitles while watching the video.
3. **Live Dictation** — real-time Burmese speech to text.
4. **Advanced Myanmar TTS** — long text, natural voice.
5. **Batch Processing** — many audio/video files in one queue.

## Version roadmap (revised 2026-12-17)

| Version | Scope |
| --- | --- |
| v0.7.0 | **Smart Pronunciation Engine (P0, critical)** + dashboard home (Workspaces, Recent Projects, Model Status) + Model Manager basics (version/size/checksum, resume, retry, verify, delete, storage) |
| v0.7.1 | Custom Dictionary + Preview polish |
| v0.8.0 | Subtitle Studio (editor, video preview, timeline, split/merge, style presets, dual subtitles, search/replace, export queue) |
| v0.9.0 | Live Dictation (streaming text, auto punctuation, voice commands, noise handling) |
| v0.9.1 | Advanced TTS (pitch/volume/pause/pronunciation, voice presets, long-text projects) |
| v0.10.0 | Batch Transcription + Audio Tools (trim/merge/convert/speed, waveform) |
| v0.11.0 | Model Manager advanced (updates, compatibility, shared processing engine, job queue) |
| v0.12.0 | Translation Workspace + Converter upgrades (side-by-side, quality indicator, document/batch conversion, mixed-encoding highlight) |
| v1.0.0 | **Stability release done (audit fixes, guards, temp cleanup); signing/installers owner-gated, real-device regression owed** |

## Smart Pronunciation Engine (v0.7.0)

- Text analyzer with English-word detection in mixed Myanmar/English
  text; original text always preserved.
- Default pronunciation dictionary (Hello = ဟဲလို,
  Computer = ကွန်ပျူတာ, JavaScript = ဂျာဗားစခရစ်, …) plus common
  tech terms.
- Modes: **Auto** (default), Myanmar Phonetic, Original, Custom.
  Unknown words are not force-converted in Auto.
- Custom dictionary: CRUD, search, JSON import/export,
  case-insensitive, overrides defaults.
- Numbers, dates, URLs and emails normalized to spoken Myanmar.
- Speak UI shows Original vs Reading Preview before generating;
  TTS reads the reading text.

## Monetization (free core kept)

Donations, sponsorship, enterprise support, custom offline
deployment and developer/integration services. The base app stays
free.

## v1.0.0 release checklist

- [ ] Tested on Windows, Linux, macOS and Android (real devices)
- [ ] Model loading and background processing OK on Android
- [ ] All features work fully offline
- [ ] Myanmar Unicode rendering correct everywhere
- [x] Long-audio guards (4h cap, rate/channel validation) — device memory proof owed
- [x] Interrupted model downloads resume
- [ ] All FFmpeg exports work
- [ ] Installer, signing and auto-update in place
