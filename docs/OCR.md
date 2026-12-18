# OCR (scanned PDF)

Decision: **optional system Tesseract**, not bundled yet.
- Tesseract + tessdata_fast `mya`/`eng`: Apache-2.0, licence-clean.
- Bundling a native binary for Android/Windows/macOS/Linux is a large
  packaging job; a model-pack download is the future route.
- Quality: mya model is weak on some Burmese marks (e.g. ။ ၊) — OCR text
  must be checked before TTS. Never present OCR as exact.
- Install: Linux `apt install tesseract-ocr-mya`, macOS `brew install tesseract`
  + mya traineddata, Windows UB-Mannheim build + mya data.
- Code: `lib/core/ocr_tesseract.dart` (probe + recognize), Reader gate
  stays honest when unavailable. PDF page rendering to image still needed
  before Reader can call it end-to-end — tracked, not faked.
