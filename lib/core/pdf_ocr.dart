import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'document_reader.dart';

/// OCR wiring for scanned / CID-font PDFs.
///
/// Page images come from, in order:
/// 1. Embedded JPEG (DCTDecode) page images — scanned PDFs usually
///    store each page as one JPEG XObject; extracted byte-exact,
///    no renderer needed (works on Android too).
/// 2. A system renderer if present (pdftoppm / mutool / gs) —
///    desktop only; not bundled.
/// Then [OcrEngine] (Tesseract mya+eng where installed) reads them.
/// If neither images nor renderer nor OCR engine exist, this throws
/// an honest error instead of inventing text.

/// Per-page embedded JPEG images, in page order (best effort: page
/// tree walk, XObjects named in each page's Resources).
List<List<Uint8List>> extractPdfPageImages(Uint8List bytes) {
  final raw = latin1.decode(bytes, allowInvalid: true);
  final objects = <int, (int, int, String)>{}; // id -> (start,end,dict)
  for (final m in RegExp(r'(\d+)\s+\d+\s+obj\b').allMatches(raw)) {
    final end = raw.indexOf('endobj', m.end);
    if (end < 0) continue;
    final body = raw.substring(m.end, end);
    objects[int.parse(m.group(1)!)] = (m.end, end, body);
  }
  Uint8List? jpegOf(int id) {
    final o = objects[id];
    if (o == null) return null;
    final body = o.$3;
    if (!body.contains('/Image') || !body.contains('DCTDecode')) return null;
    final sIdx = body.indexOf('stream');
    if (sIdx < 0) return null;
    var start = o.$1 + sIdx + 6;
    if (start < bytes.length && bytes[start] == 0x0D) start++;
    if (start < bytes.length && bytes[start] == 0x0A) start++;
    final len = int.tryParse(
      RegExp(r'/Length\s+(\d+)').firstMatch(body)?.group(1) ?? '',
    );
    final end = len != null && start + len <= bytes.length
        ? start + len
        : o.$1 + body.indexOf('endstream', sIdx);
    if (end <= start) return null;
    final img = Uint8List.sublistView(bytes, start, end);
    // JPEG SOI check — never hand OCR a non-image.
    if (img.length < 3 || img[0] != 0xFF || img[1] != 0xD8) return null;
    return Uint8List.fromList(img);
  }

  final pages = <List<Uint8List>>[];
  final seen = <int>{};
  void walk(int id) {
    if (!seen.add(id)) return;
    final body = objects[id]?.$3 ?? '';
    final kids = RegExp(r'/Kids\s*\[([^\]]*)\]').firstMatch(body);
    final isPage = RegExp(r'/Type\s*/Page(?!s)').hasMatch(body);
    if (kids != null && !isPage) {
      for (final m in RegExp(r'(\d+)\s+\d+\s+R').allMatches(kids.group(1)!)) {
        walk(int.parse(m.group(1)!));
      }
      return;
    }
    if (!isPage) return;
    var res = body;
    final resRef = RegExp(r'/Resources\s+(\d+)\s+\d+\s+R').firstMatch(body);
    if (resRef != null) res = objects[int.parse(resRef.group(1)!)]?.$3 ?? body;
    final imgs = <Uint8List>[];
    for (final m in RegExp(r'/[\w+.-]+\s+(\d+)\s+\d+\s+R').allMatches(res)) {
      final img = jpegOf(int.parse(m.group(1)!));
      if (img != null) imgs.add(img);
    }
    pages.add(imgs);
  }

  final catalog = RegExp(r'/Pages\s+(\d+)\s+\d+\s+R').firstMatch(raw);
  if (catalog != null) walk(int.parse(catalog.group(1)!));
  if (pages.isEmpty) {
    // Fallback: every JPEG image object as its own page.
    for (final id in objects.keys) {
      final img = jpegOf(id);
      if (img != null) pages.add([img]);
    }
  }
  return pages;
}

/// Render pages to PNG with a system tool if one exists.
/// Returns [] when no renderer is available (e.g. Android).
Future<List<Uint8List>> renderPdfPages(Uint8List bytes) async {
  if (Platform.isAndroid || Platform.isIOS) return const [];
  final dir = await Directory.systemTemp.createTemp('mm_pdf_render');
  try {
    final pdf = File('${dir.path}/in.pdf');
    await pdf.writeAsBytes(bytes);
    final attempts = <List<String>>[
      ['pdftoppm', '-png', '-r', '200', pdf.path, '${dir.path}/p'],
      ['mutool', 'draw', '-o', '${dir.path}/p-%d.png', '-r', '200', pdf.path],
      [
        'gs',
        '-dNOPAUSE',
        '-dBATCH',
        '-sDEVICE=png16m',
        '-r200',
        '-sOutputFile=${dir.path}/p-%03d.png',
        pdf.path,
      ],
    ];
    for (final cmd in attempts) {
      try {
        final r = await Process.run(cmd.first, cmd.sublist(1));
        if (r.exitCode != 0) continue;
        final files =
            await dir
                  .list()
                  .where((e) => e.path.endsWith('.png'))
                  .cast<File>()
                  .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        if (files.isNotEmpty) {
          return [for (final f in files) await f.readAsBytes()];
        }
      } catch (_) {
        continue; // tool not installed — try next
      }
    }
    return const [];
  } finally {
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}

/// OCR already-extracted page images into a readable document.
Future<DocumentText> ocrDocument(
  DocumentText doc,
  List<Uint8List> pageImages,
  OcrEngine engine, {
  void Function(int done, int total)? onProgress,
}) async {
  if (!engine.available) {
    throw StateError(
      'OCR engine not available. Install Tesseract with mya '
      'traineddata (docs/OCR.md), or use a text-based PDF.',
    );
  }
  final pages = <DocumentPage>[];
  for (var i = 0; i < pageImages.length; i++) {
    final text = normalizeDocumentText(
      cleanDocumentText(await engine.recognizePage(pageImages[i])),
    );
    pages.add(DocumentPage(i + 1, text));
    onProgress?.call(i + 1, pageImages.length);
  }
  if (pages.every((p) => p.text.trim().isEmpty)) {
    throw StateError(
      'OCR produced no text — page images may be blank '
      'or too low resolution.',
    );
  }
  return DocumentText(
    title: doc.title,
    format: doc.format,
    pages: pages,
    needsOcr: false,
    warning:
        'Text from OCR (Tesseract mya+eng) — check Burmese marks '
        'before trusting it.',
  );
}

/// Full path: embedded JPEGs first, system renderer second, OCR last.
Future<DocumentText> ocrPdf(
  DocumentText doc,
  Uint8List bytes,
  OcrEngine engine, {
  void Function(int done, int total)? onProgress,
}) async {
  final embedded = extractPdfPageImages(bytes);
  var images = [
    for (final p in embedded)
      if (p.isNotEmpty) p.first,
  ];
  if (images.isEmpty) images = await renderPdfPages(bytes);
  if (images.isEmpty) {
    throw StateError(
      'No page images found and no PDF renderer (pdftoppm/mutool/gs) '
      'on this device, so OCR cannot run. On desktop install '
      'poppler-utils; scanned JPEG-page PDFs work everywhere.',
    );
  }
  return ocrDocument(doc, images, engine, onProgress: onProgress);
}
