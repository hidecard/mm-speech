import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/document_reader.dart';
import 'package:mm_speech/core/pdf_ocr.dart';

Uint8List pdf(List<Object> objs) {
  final b = BytesBuilder()..add(latin1.encode('%PDF-1.4\n'));
  for (var i = 0; i < objs.length; i++) {
    b.add(latin1.encode('${i + 1} 0 obj\n'));
    final o = objs[i];
    if (o is (String, List<int>)) {
      b.add(latin1.encode('<< ${o.$1} /Length ${o.$2.length} >>\nstream\n'));
      b.add(o.$2);
      b.add(latin1.encode('\nendstream'));
    } else {
      b.add(latin1.encode('$o'));
    }
    b.add(latin1.encode('\nendobj\n'));
  }
  b.add(latin1.encode('%%EOF'));
  return b.toBytes();
}

(String, List<int>) stream(String dict, String content) =>
    (dict, ZLibEncoder().convert(latin1.encode(content)));

void main() {
  test('non-F font name + per-page same name different font', () {
    // /TT0 on p1 maps 0001->က, /TT0 on p2 maps 0001->ခ. Global map = wrong.
    String cmap(String dst) =>
        '/CIDInit begin 1 begincodespacerange <0000> <FFFF> endcodespacerange '
        '1 beginbfchar <0001> <$dst> endbfchar end';
    final doc = extractPdf(
      'x.pdf',
      pdf([
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
        '<< /Type /Page /Parent 2 0 R /Contents 5 0 R /Resources << /Font << /TT0 7 0 R >> >> >>',
        '<< /Type /Page /Parent 2 0 R /Contents 6 0 R /Resources << /Font << /TT0 9 0 R >> >> >>',
        stream('/Filter /FlateDecode', 'BT /TT0 12 Tf <000100010001> Tj ET'),
        stream('/Filter /FlateDecode', 'BT /TT0 12 Tf <000100010001> Tj ET'),
        '<< /Type /Font /Subtype /Type0 /ToUnicode 8 0 R >>',
        stream('/Filter /FlateDecode', cmap('1000')),
        '<< /Type /Font /Subtype /Type0 /ToUnicode 10 0 R >>',
        stream('/Filter /FlateDecode', cmap('1001')),
      ]),
    );
    expect(doc.pages[0].text, 'ကကက');
    expect(doc.pages[1].text, 'ခခခ');
  });

  test('nested Kids page tree', () {
    final doc = extractPdf(
      'x.pdf',
      pdf([
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Pages /Parent 2 0 R /Kids [4 0 R] /Count 1 /Resources << /Font << /F1 6 0 R >> >> >>',
        '<< /Type /Page /Parent 3 0 R /Contents 5 0 R >>',
        stream(
          '/Filter /FlateDecode',
          'BT /F1 12 Tf (Hello nested page text here) Tj ET',
        ),
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      ]),
    );
    expect(doc.pages.length, 1);
    expect(doc.pages.single.text, contains('Hello nested'));
  });

  test('visual-order e-vowel reordered to logical Unicode', () {
    // Glyph order: ေ + က + ာ  (visual) -> ကော logical 1000 1031 102C
    expect(normalizeDocumentText('\u1031\u1000\u102C'), '\u1000\u1031\u102C');
    // Correct text untouched
    expect(normalizeDocumentText('\u1000\u1031\u102C'), '\u1000\u1031\u102C');
  });

  test('quote operators and Form XObject text', () {
    final doc = extractPdf(
      'x.pdf',
      pdf([
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Page /Parent 2 0 R /Contents 4 0 R /Resources << /Font << /F1 6 0 R >> /XObject << /Fm1 5 0 R >> >> >>',
        stream(
          '/Filter /FlateDecode',
          "BT /F1 12 Tf (First line here) Tj (Second line here) ' ET /Fm1 Do",
        ),
        stream(
          '/Type /XObject /Subtype /Form /Filter /FlateDecode /Resources << /Font << /F1 6 0 R >> >>',
          'BT /F1 12 Tf (Form text here) Tj ET',
        ),
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      ]),
    );
    expect(doc.pages.single.text, contains('Second line'));
    expect(doc.pages.single.text, contains('Form text'));
  });

  test('embedded JPEG page image extracted for OCR', () {
    final jpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      1,
      2,
      3,
      0xFF,
      0xD9,
    ]);
    final bytes = pdf([
      '<< /Type /Catalog /Pages 2 0 R >>',
      '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
      '<< /Type /Page /Parent 2 0 R /Contents 4 0 R /Resources << /XObject << /Im1 5 0 R >> >> >>',
      stream('/Filter /FlateDecode', 'q 100 0 0 100 0 0 cm /Im1 Do Q'),
      (
        '/Type /XObject /Subtype /Image /Width 10 /Height 10 /Filter /DCTDecode',
        jpeg,
      ),
    ]);
    final images = extractPdfPageImages(bytes);
    expect(images.length, 1);
    expect(images.single.first, jpeg);
  });

  test('OCR replaces needsOcr pages via injected engine', () async {
    final doc = DocumentText(
      title: 's.pdf',
      format: 'pdf',
      needsOcr: true,
      pages: const [DocumentPage(1, '')],
    );
    final out = await ocrDocument(doc, [
      Uint8List.fromList([1]),
    ], _FakeEngine());
    expect(out.needsOcr, isFalse);
    expect(out.pages.single.text, contains('မင်္ဂလာပါ'));
  });
}

class _FakeEngine implements OcrEngine {
  @override
  bool get available => true;
  @override
  Future<String> recognizePage(Uint8List b) async => 'မင်္ဂလာပါ OCR text';
}
