# Mm Speech

**Offline Burmese language toolkit — Android, Windows, macOS, Linux.**

မြန်မာအသံနဲ့ စာ — internet မလိုဘဲ။
(Burmese voice and text — without the internet.)

Mm Speech is a free, cross-platform toolkit for the Burmese language.
Everything runs on your own device: no account, no API key, no per-use fee,
and your audio and text never leave your phone or computer.

## Tools

| Tool | What it does |
| --- | --- |
| **Dictate** | Speak Burmese → text |
| **Transcribe** | Audio or video file → Burmese text + SRT/VTT subtitles, with optional subtitle burn-in video export |
| **Speak** | Burmese text → natural AI voice, WAV export |
| **Convert** | Zawgyi ⇄ Unicode conversion and text cleanup |

## Platforms

One Flutter codebase + one Rust core, released for all four platforms:

- 📱 Android (APK)
- 🪟 Windows (setup.exe)
- 🍎 macOS (DMG)
- 🐧 Linux (DEB)

## Status

🚧 **M0 model spike done; app not built yet.** The plan is in
[docs/PLAN.md](docs/PLAN.md). The M0 spike
([docs/M0-SPIKE.md](docs/M0-SPIKE.md)) compared Burmese ASR engines on real
human speech (FLEURS + OpenSLR-80): freococo `myanmar_asr` ONNX reached
1.0–1.5% CER at RTF ~0.05–0.09 on short clips, while both Burmese
fine-tuned Whisper models timed out on most clips with far worse CER.
Recommendation: freococo (fp16 pack, 39 MB) as the single ASR engine for
Dictate + Transcribe, pending owner listening approval and a real-phone
benchmark in M1. There is no installable app yet; do not expect release
downloads until the M5 milestone.

## How it will work

- Models are separate downloadable packs (SHA-256 verified). After download,
  every tool works fully offline.
- Speech recognition: freococo `myanmar_asr` (ONNX, Apache-2.0), chosen by
  the M0 spike over Burmese fine-tuned Whisper.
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
