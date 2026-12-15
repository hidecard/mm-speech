# Third-party notices

Mm Speech itself is MIT-licensed (see LICENSE). The models and libraries it
downloads or bundles keep their own licences:

| Component | Use | Licence |
| --- | --- | --- |
| freococo `myanmar_asr` (+ thura2 ONNX export) | Burmese speech recognition candidate | Apache-2.0 |
| Burmese fine-tuned Whisper (base/small) | Speech recognition / subtitles candidate | Apache-2.0 |
| Nara Mini v1 voices (Shoon, Thazin, Ko Banyar, Htet Myat) | Burmese text-to-speech | Apache-2.0, attribution preserved |
| MyanmarTTS (StableTTS + Vocos) | Experimental future voice engine | CC0 1.0 weights, MIT code/vocoder |
| Rabbit Converter / myanmar-tools | Zawgyi ⇄ Unicode conversion | Verify exact port licence before shipping |
| ONNX Runtime, whisper.cpp, FFmpeg, Flutter, Rust crates | Runtime / media / UI | Their respective licences; FFmpeg builds must stay LGPL-compliant |

Exact versions, checksums and licence texts will be pinned here when each
component is integrated. No model is bundled in this repository; models are
downloaded separately by the app.
