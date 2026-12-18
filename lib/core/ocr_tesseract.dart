import 'dart:io';
import 'dart:typed_data';
import 'document_reader.dart';

/// Optional local OCR via a system-installed Tesseract (Apache-2.0) with
/// mya+eng traineddata (Apache-2.0, tessdata_fast). Not bundled: binary
/// size/platform packaging is a separate pack decision (docs/OCR.md).
/// Quality caveat: mya model misses some Burmese marks; check output.
class TesseractOcrEngine implements OcrEngine {
  TesseractOcrEngine({this.executable = 'tesseract', this.languages = 'mya+eng'});
  final String executable;
  final String languages;
  bool? _available;
  @override
  bool get available => _available ?? false;
  Future<bool> probe() async {
    try {
      final r = await Process.run(executable, ['--list-langs']);
      _available = r.exitCode == 0 && '${r.stdout}'.contains('mya');
    } catch (_) { _available = false; }
    return available;
  }
  @override
  Future<String> recognizePage(Uint8List imageBytes) async {
    if (!await probe()) throw StateError('Tesseract with mya traineddata not found. See docs/OCR.md');
    final dir = await Directory.systemTemp.createTemp('mm_ocr');
    try {
      final img = File('${dir.path}/page.png');
      await img.writeAsBytes(imageBytes);
      final r = await Process.run(executable, [img.path, 'stdout', '-l', languages, '--psm', '4']);
      if (r.exitCode != 0) throw StateError('OCR failed: ${r.stderr}');
      return cleanDocumentText('${r.stdout}');
    } finally { await dir.delete(recursive: true); }
  }
}
