# OCR (scanned PDF)

Decision: **optional system Tesseract**, not bundled yet.
- Tesseract + tessdata_fast `mya`/`eng`: Apache-2.0, licence-clean.
- Bundling a native binary for Android/Windows/macOS/Linux is a large
  packaging job; a model-pack download is the future route.
- Quality: mya model is weak on some Burmese marks (e.g. ။ ၊) — OCR text
  must be checked before TTS. Never present OCR as exact.
- Install: Linux `apt install tesseract-ocr-mya`, macOS `brew install tesseract`
  + mya traineddata, Windows UB-Mannheim build + mya data.
- Code: `lib/core/ocr_tesseract.dart` (probe + recognize) +
  `lib/core/pdf_ocr.dart` wired into Reader (**Run OCR** button when
  needsOcr): page images from embedded JPEG (DCTDecode) XObjects first
  (scanned PDFs, works on Android, no renderer), else a system renderer
  (pdftoppm/mutool/gs, desktop). Progress per page; OCR text replaces
  pages and Read/Export enable. No engine/renderer -> honest error.
- Android has no bundled Tesseract/renderer yet, so OCR there only
  works once the model pack ships — the button says so, never fakes.
