/// Pure-Dart document text extraction: PDF (FlateDecode streams,
/// Tj/TJ operators, ToUnicode CMaps), EPUB (ZIP + XHTML strip) and
/// TXT/MD. No new dependency, fully offline.
///
/// Honest limits: encrypted PDFs, scanned/image-only PDFs (no text
/// layer — needs OCR, not bundled), Type3/CID fonts without a
/// ToUnicode map may yield glyph IDs instead of text; those are
/// detected as garbage and reported via [DocumentText.needsOcr]
/// (OCR-needed) rather than shown as boxes/control characters.
/// Object streams (/ObjStm, PDF 1.5+) are expanded. Callers must surface [DocumentText.needsOcr]
/// instead of pretending success.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'zawgyi_converter.dart';

class DocumentPage {
  const DocumentPage(this.number, this.text);
  final int number; // 1-based
  final String text;
}

class DocumentText {
  const DocumentText({
    required this.title,
    required this.pages,
    required this.format,
    this.needsOcr = false,
    this.warning,
  });
  final String title;
  final List<DocumentPage> pages;
  final String format; // pdf | epub | txt
  final bool needsOcr;
  final String? warning;
  String get fullText => pages.map((p) => p.text).join('\n\n');
  int get charCount => fullText.length;
}

/// OCR architecture gate: no local OCR engine is bundled yet, so
/// scanned PDFs are detected and reported, never silently empty.
/// A future on-device OCR pack plugs in here.
abstract class OcrEngine {
  bool get available;
  Future<String> recognizePage(Uint8List imageBytes);
}

class NoOcrEngine implements OcrEngine {
  const NoOcrEngine();
  @override
  bool get available => false;
  @override
  Future<String> recognizePage(Uint8List imageBytes) => throw StateError(
    'OCR is not available in this build. '
    'This PDF appears scanned (no text layer). '
    'Use a text-based PDF, or wait for the OCR model pack.',
  );
}

DocumentText extractDocument(String fileName, Uint8List bytes) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.pdf')) return extractPdf(fileName, bytes);
  if (lower.endsWith('.epub')) return extractEpub(fileName, bytes);
  if (lower.endsWith('.txt') || lower.endsWith('.md')) {
    final text = utf8.decode(bytes, allowMalformed: true);
    return DocumentText(title: fileName, format: 'txt', pages: _paginate(text));
  }
  throw const FormatException('Supported: PDF, EPUB, TXT, MD');
}

List<DocumentPage> _paginate(String text, {int charsPerPage = 3000}) {
  if (text.trim().isEmpty) return const [DocumentPage(1, '')];
  final pages = <DocumentPage>[];
  var start = 0;
  while (start < text.length) {
    var end = (start + charsPerPage).clamp(0, text.length);
    if (end < text.length) {
      final nl = text.lastIndexOf('\n', end);
      if (nl > start + 500) end = nl;
    }
    pages.add(
      DocumentPage(pages.length + 1, text.substring(start, end).trim()),
    );
    start = end;
  }
  return pages;
}

// ---------------- PDF ----------------

DocumentText extractPdf(String fileName, Uint8List bytes) {
  final raw = latin1.decode(bytes, allowInvalid: true);
  if (!raw.startsWith('%PDF')) {
    throw const FormatException('Not a PDF file');
  }
  if (raw.contains('/Encrypt')) {
    return DocumentText(
      title: fileName,
      format: 'pdf',
      pages: const [],
      warning: 'Encrypted/password PDF is not supported.',
    );
  }
  // Objects: "N G obj ... endobj"
  final objects = <int, String>{};
  final objRe = RegExp(r'(\d+)\s+\d+\s+obj\b(.*?)\bendobj', dotAll: true);
  for (final m in objRe.allMatches(raw)) {
    objects[int.parse(m.group(1)!)] = m.group(2)!;
  }
  _expandObjectStreams(objects, bytes, raw);
  // ToUnicode maps per font object.
  final toUnicode = <int, _FontInfo>{};
  objects.forEach((id, body) {
    final stream = _streamText(body, bytes, raw);
    final text = stream ?? body;
    if (text.contains('beginbfchar') || text.contains('beginbfrange')) {
      toUnicode[id] = _FontInfo(_parseCMap(text), _cmapCodeBytes(text));
    }
  });
  // Font resource name -> ToUnicode map (via /Fxx N 0 R + /ToUnicode M 0 R)
  final fontMaps = <String, _FontInfo>{};
  final fontRefRe = RegExp(r'/([\w+.-]+)\s+(\d+)\s+\d+\s+R');
  // Font refs may live in expanded object streams, so scan objects too.
  final fontScan = '$raw\n${objects.values.join('\n')}';
  for (final m in fontRefRe.allMatches(fontScan)) {
    var fontObj = objects[int.parse(m.group(2)!)] ?? '';
    if (!fontObj.contains('/BaseFont') &&
        !fontObj.contains('/ToUnicode') &&
        !fontObj.contains('/Differences') &&
        !fontObj.contains('/DescendantFonts')) {
      continue;
    }
    // Type0 font: ToUnicode may be on the descendant CIDFont.
    final desc = RegExp(
      r'/DescendantFonts\s*\[\s*(\d+)\s+\d+\s+R',
    ).firstMatch(fontObj);
    if (desc != null) {
      fontObj = '$fontObj\n${objects[int.parse(desc.group(1)!)] ?? ''}';
    }
    final tu = RegExp(r'/ToUnicode\s+(\d+)\s+\d+\s+R').firstMatch(fontObj);
    if (tu != null) {
      final map = toUnicode[int.parse(tu.group(1)!)];
      if (map != null) fontMaps[m.group(1)!] = map;
    } else {
      final diff = _differencesMap(fontObj);
      if (diff.isNotEmpty) fontMaps[m.group(1)!] = _FontInfo(diff, 1);
    }
  }
  // Page order: walk the page tree recursively (nested /Kids nodes
  // are intermediate /Pages, not pages). Resources (fonts/XObjects)
  // are inherited from ancestors and scoped per page — the same
  // resource name (e.g. /TT0, /F1) may be a different font per page.
  final pageNodes = <(int, Map<String, _FontInfo>, Map<String, int>)>[];
  void walkPages(
    int id,
    Map<String, _FontInfo> fonts,
    Map<String, int> xobjs,
    Set<int> seen,
  ) {
    if (!seen.add(id)) return;
    final body = objects[id] ?? '';
    final own = _pageResources(body, objects, toUnicode);
    final mergedFonts = {...fonts, ...own.$1};
    final mergedX = {...xobjs, ...own.$2};
    final kidsM = RegExp(r'/Kids\s*\[([^\]]*)\]').firstMatch(body);
    final isPage = RegExp(r'/Type\s*/Page(?!s)').hasMatch(body);
    if (kidsM != null && !isPage) {
      for (final m in RegExp(r'(\d+)\s+\d+\s+R').allMatches(kidsM.group(1)!)) {
        walkPages(int.parse(m.group(1)!), mergedFonts, mergedX, seen);
      }
    } else if (isPage || body.contains('/Contents')) {
      pageNodes.add((id, mergedFonts, mergedX));
    }
  }

  final catalogPages = RegExp(
    r'/Type\s*/Catalog[^>]*?/Pages\s+(\d+)\s+\d+\s+R',
    dotAll: true,
  ).firstMatch('$raw\n${objects.values.join('\n')}');
  if (catalogPages != null) {
    walkPages(int.parse(catalogPages.group(1)!), const {}, const {}, {});
  }
  if (pageNodes.isEmpty) {
    // No catalog: start from any /Kids node, else fallback below.
    for (final e in objects.entries) {
      if (e.value.contains('/Kids')) {
        walkPages(e.key, const {}, const {}, {});
        if (pageNodes.isNotEmpty) break;
      }
    }
  }
  final pages = <DocumentPage>[];
  String formText(
    int objId,
    Map<String, _FontInfo> fonts,
    Map<String, int> xobjs,
    int depth,
  ) {
    if (depth > 4) return '';
    final body = objects[objId] ?? '';
    final own = _pageResources(body, objects, toUnicode);
    final content = _streamText(body, bytes, raw) ?? '';
    return _pdfContentText(
      content,
      {...fonts, ...own.$1},
      xobjects: {...xobjs, ...own.$2},
      formText: (id, f, x) => formText(id, f, x, depth + 1),
    );
  }

  if (pageNodes.isNotEmpty) {
    for (final (id, fonts, xobjs) in pageNodes) {
      final body = objects[id] ?? '';
      final buf = StringBuffer();
      final contents = RegExp(r'/Contents\s+(\d+)\s+\d+\s+R').firstMatch(body);
      final arrayContents = RegExp(
        r'/Contents\s*\[([^\]]*)\]',
      ).firstMatch(body);
      if (contents != null) {
        buf.write(
          _streamText(
                objects[int.parse(contents.group(1)!)] ?? '',
                bytes,
                raw,
              ) ??
              '',
        );
      } else if (arrayContents != null) {
        for (final m in RegExp(
          r'(\d+)\s+\d+\s+R',
        ).allMatches(arrayContents.group(1)!)) {
          buf.write(
            _streamText(objects[int.parse(m.group(1)!)] ?? '', bytes, raw) ??
                '',
          );
        }
      }
      final text = _pdfContentText(
        buf.toString(),
        fonts.isEmpty ? fontMaps : fonts,
        xobjects: xobjs,
        formText: (fid, f, x) => formText(fid, f, x, 0),
      ).trim();
      pages.add(DocumentPage(pages.length + 1, text));
    }
  } else {
    for (final body in objects.values) {
      final content = _streamText(body, bytes, raw);
      if (content != null &&
          (content.contains('Tj') || content.contains('TJ'))) {
        pages.add(
          DocumentPage(
            pages.length + 1,
            _pdfContentText(content, fontMaps).trim(),
          ),
        );
      }
    }
  }
  final rawChars = pages.fold<int>(0, (a, p) => a + p.text.trim().length);
  final garbage = pages.fold<int>(0, (a, p) => a + _garbageCount(p.text));
  final cleaned = [
    for (final p in pages)
      DocumentPage(p.number, normalizeDocumentText(cleanDocumentText(p.text))),
  ];
  final totalChars = cleaned.fold<int>(0, (a, p) => a + p.text.trim().length);
  final hasImages =
      raw.contains('/Subtype /Image') || raw.contains('/Subtype/Image');
  // CID glyph IDs without ToUnicode extract as control/PUA codes:
  // mostly-garbage or almost-nothing-survives-cleaning means the text
  // layer is unusable — say OCR-needed instead of showing boxes.
  final garbageRatio = rawChars == 0 ? 0.0 : garbage / rawChars;
  final unusable =
      rawChars >= 20 && (garbageRatio > 0.15 || totalChars < rawChars * 0.5);
  return DocumentText(
    title: fileName,
    format: 'pdf',
    pages: cleaned,
    needsOcr: unusable || (totalChars < 20 && hasImages),
    warning: unusable
        ? 'This PDF\'s text layer uses a CID font without a Unicode '
              'map, so extracted text is unreadable glyph codes. '
              'OCR is needed to read it — not bundled in this build.'
        : totalChars < 20
        ? (hasImages
              ? 'No text layer found — this looks like a scanned PDF. '
                    'OCR is not bundled in this build.'
              : 'No extractable text found (unsupported font encoding '
                    'may be the cause).')
        : null,
  );
}

/// Strip control/private-use/replacement chars (CID glyph IDs etc.).
String cleanDocumentText(String text) => String.fromCharCodes(
  text.runes.where(
    (r) =>
        r == 0x0A ||
        r == 0x09 ||
        (r >= 0x20 &&
            r != 0x7F &&
            !(r >= 0x80 && r <= 0x9F) &&
            !(r >= 0xE000 && r <= 0xF8FF) &&
            r != 0xFFFD &&
            r != 0xFEFF),
  ),
);

/// Fix common PDF extraction artefacts: Zawgyi-encoded pages ->
/// Unicode (line-detected, Unicode lines untouched), spaces inserted
/// before Myanmar combining marks / punctuation removed, wrapped
/// lines rejoined into paragraphs (blank line = paragraph break).
String normalizeDocumentText(String text) {
  var out = normalizeMixedToUnicode(text);
  // Visual-order glyphs: e-vowel U+1031 stored BEFORE its consonant
  // (old Myanmar PDFs) -> logical order consonant + U+1031. Correct
  // Unicode always has U+1031 after a consonant, so a leading/space
  // U+1031 before a consonant is visual order.
  for (var i = 0; i < 3; i++) {
    out = out.replaceAllMapped(
      RegExp(r'(^|[\s(\u201C\u2018])(\u1031)([\u1000-\u102A])'),
      (m) => '${m.group(1)}${m.group(3)}${m.group(2)}',
    );
  }
  // Space before combining marks (vowels/medials/asat/virama) or ။၊
  out = out.replaceAllMapped(
    RegExp(r' +([\u102B-\u103E\u104A\u104B])'),
    (m) => m.group(1)!,
  );
  // Rejoin wrapped lines: single newline not after sentence end and
  // not before a heading-like short line becomes a space.
  final lines = out.split('\n');
  final paras = <String>[];
  var cur = '';
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) {
      if (cur.isNotEmpty) {
        paras.add(cur);
        cur = '';
      }
      continue;
    }
    if (cur.isEmpty) {
      cur = line;
      continue;
    }
    final endsSentence = RegExp(r'[။.!?:]$').hasMatch(cur);
    cur = endsSentence ? '$cur\n$line' : '$cur $line';
  }
  if (cur.isNotEmpty) paras.add(cur);
  return paras.join('\n\n').replaceAll(RegExp(r'[ \t]+'), ' ').trim();
}

int _garbageCount(String text) => text.runes
    .where(
      (r) =>
          (r < 0x20 && r != 0x0A && r != 0x09) ||
          r == 0x7F ||
          (r >= 0x80 && r <= 0x9F) ||
          (r >= 0xE000 && r <= 0xF8FF) ||
          r == 0xFFFD,
    )
    .length;

/// Fonts + XObjects declared in a page/form /Resources (inline dict
/// or indirect ref). Resource names are arbitrary (/F1, /TT0, /C0_0).
(Map<String, _FontInfo>, Map<String, int>) _pageResources(
  String body,
  Map<int, String> objects,
  Map<int, _FontInfo> toUnicode,
) {
  var res = body;
  final resRef = RegExp(r'/Resources\s+(\d+)\s+\d+\s+R').firstMatch(body);
  if (resRef != null) res = objects[int.parse(resRef.group(1)!)] ?? body;
  String section(String key) {
    final ref = RegExp('/$key\\s+(\\d+)\\s+\\d+\\s+R').firstMatch(res);
    if (ref != null) return objects[int.parse(ref.group(1)!)] ?? '';
    final start = res.indexOf('/$key');
    if (start < 0) return '';
    final open = res.indexOf('<<', start);
    if (open < 0) return '';
    var depth = 0;
    for (var i = open; i + 1 < res.length; i++) {
      if (res.substring(i, i + 2) == '<<') {
        depth++;
        i++;
      } else if (res.substring(i, i + 2) == '>>') {
        depth--;
        i++;
        if (depth == 0) return res.substring(open, i + 1);
      }
    }
    return res.substring(open);
  }

  final fonts = <String, _FontInfo>{};
  for (final m in RegExp(
    r'/([\w+.-]+)\s+(\d+)\s+\d+\s+R',
  ).allMatches(section('Font'))) {
    var fontObj = objects[int.parse(m.group(2)!)] ?? '';
    final desc = RegExp(
      r'/DescendantFonts\s*\[\s*(\d+)\s+\d+\s+R',
    ).firstMatch(fontObj);
    if (desc != null) {
      fontObj = '$fontObj\n${objects[int.parse(desc.group(1)!)] ?? ''}';
    }
    final tu = RegExp(r'/ToUnicode\s+(\d+)\s+\d+\s+R').firstMatch(fontObj);
    if (tu != null && toUnicode[int.parse(tu.group(1)!)] != null) {
      fonts[m.group(1)!] = toUnicode[int.parse(tu.group(1)!)]!;
    } else {
      final diff = _differencesMap(fontObj);
      if (diff.isNotEmpty) fonts[m.group(1)!] = _FontInfo(diff, 1);
    }
  }
  final xobjs = <String, int>{};
  for (final m in RegExp(
    r'/([\w+.-]+)\s+(\d+)\s+\d+\s+R',
  ).allMatches(section('XObject'))) {
    xobjs[m.group(1)!] = int.parse(m.group(2)!);
  }
  return (fonts, xobjs);
}

/// Expand /ObjStm object streams into [objects] (PDF 1.5+): header is
/// /N pairs of "objNum offset", bodies follow at /First.
void _expandObjectStreams(
  Map<int, String> objects,
  Uint8List bytes,
  String raw,
) {
  for (final body in objects.values.toList()) {
    if (!body.contains('/ObjStm')) continue;
    final n = int.tryParse(
      RegExp(r'/N\s+(\d+)').firstMatch(body)?.group(1) ?? '',
    );
    final first = int.tryParse(
      RegExp(r'/First\s+(\d+)').firstMatch(body)?.group(1) ?? '',
    );
    final stream = _streamText(body, bytes, raw);
    if (n == null || first == null || stream == null || first > stream.length) {
      continue;
    }
    final header = stream.substring(0, first).trim().split(RegExp(r'\s+'));
    final entries = <(int, int)>[];
    for (var i = 0; i + 1 < header.length && entries.length < n; i += 2) {
      final id = int.tryParse(header[i]);
      final off = int.tryParse(header[i + 1]);
      if (id != null && off != null) entries.add((id, off));
    }
    for (var i = 0; i < entries.length; i++) {
      final (id, off) = entries[i];
      final end = i + 1 < entries.length
          ? first + entries[i + 1].$2
          : stream.length;
      if (first + off <= end && end <= stream.length) {
        objects.putIfAbsent(id, () => stream.substring(first + off, end));
      }
    }
  }
}

/// /Differences glyph names like /uni1000 /u1000 -> code map.
Map<int, String> _differencesMap(String fontObj) {
  final map = <int, String>{};
  final diff = RegExp(r'/Differences\s*\[([^\]]*)\]').firstMatch(fontObj);
  if (diff == null) return map;
  var code = -1;
  for (final tok in diff.group(1)!.trim().split(RegExp(r'\s+'))) {
    if (!tok.startsWith('/')) {
      code = int.tryParse(tok) ?? code;
      continue;
    }
    if (code < 0) continue;
    final name = tok.substring(1);
    final uni = RegExp(r'^(?:uni|u)([0-9A-Fa-f]{4,6})$').firstMatch(name);
    if (uni != null) {
      map[code] = String.fromCharCode(int.parse(uni.group(1)!, radix: 16));
    }
    code++;
  }
  return map;
}

/// Decoded stream body of an object, or null. Handles FlateDecode.
String? _streamText(String body, Uint8List bytes, String raw) {
  final start = body.indexOf('stream');
  if (start < 0) return null;
  var dataStart = start + 6;
  if (dataStart < body.length && body[dataStart] == '\r') dataStart++;
  if (dataStart < body.length && body[dataStart] == '\n') dataStart++;
  final end = body.indexOf('endstream', dataStart);
  if (end < 0) return null;
  final dict = body.substring(0, start);
  final data = latin1.encode(body.substring(dataStart, end).trimRight());
  // latin1 round-trip preserves bytes 0-255.
  if (dict.contains('FlateDecode')) {
    try {
      return latin1.decode(ZLibDecoder().convert(data), allowInvalid: true);
    } catch (_) {
      try {
        return latin1.decode(
          ZLibDecoder(raw: true).convert(data),
          allowInvalid: true,
        );
      } catch (_) {
        return null;
      }
    }
  }
  if (dict.contains('/Image') ||
      dict.contains('DCTDecode') ||
      dict.contains('JPXDecode') ||
      dict.contains('CCITTFaxDecode')) {
    return null;
  }
  return body.substring(dataStart, end);
}

class _FontInfo {
  const _FontInfo(this.map, this.codeBytes);
  final Map<int, String> map;
  final int codeBytes; // 1 or 2, from CMap codespacerange
}

int _cmapCodeBytes(String cmap) {
  final m = RegExp(r'begincodespacerange\s*<([0-9A-Fa-f]+)>').firstMatch(cmap);
  final n = m == null ? 4 : m.group(1)!.length;
  return n <= 2 ? 1 : 2;
}

Map<int, String> _parseCMap(String cmap) {
  final map = <int, String>{};
  String decodeHex(String hex) {
    final units = <int>[];
    for (var i = 0; i + 4 <= hex.length; i += 4) {
      units.add(int.parse(hex.substring(i, i + 4), radix: 16));
    }
    if (units.isEmpty && hex.length == 2) {
      units.add(int.parse(hex, radix: 16));
    }
    return String.fromCharCodes(units);
  }

  // Only inside bfchar/bfrange sections — the codespacerange
  // <0000> <FFFF> must not be read as a mapping/range.
  for (final sec in RegExp(
    r'beginbfchar(.*?)endbfchar',
    dotAll: true,
  ).allMatches(cmap)) {
    for (final m in RegExp(
      r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
    ).allMatches(sec.group(1)!)) {
      map[int.parse(m.group(1)!, radix: 16)] = decodeHex(m.group(2)!);
    }
  }
  for (final sec in RegExp(
    r'beginbfrange(.*?)endbfrange',
    dotAll: true,
  ).allMatches(cmap)) {
    final body = sec.group(1)!;
    // <from> <to> <dst> form.
    for (final m in RegExp(
      r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
    ).allMatches(body)) {
      final from = int.parse(m.group(1)!, radix: 16);
      final to = int.parse(m.group(2)!, radix: 16);
      final dst = int.parse(m.group(3)!, radix: 16);
      if (to - from >= 0 && to - from < 4096) {
        for (var c = from; c <= to; c++) {
          map[c] = String.fromCharCode(dst + (c - from));
        }
      }
    }
    // <from> <to> [<dst> <dst> ...] array form.
    for (final m in RegExp(
      r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*\[([^\]]*)\]',
    ).allMatches(body)) {
      var code = int.parse(m.group(1)!, radix: 16);
      for (final d in RegExp(r'<([0-9A-Fa-f]+)>').allMatches(m.group(3)!)) {
        map[code++] = decodeHex(d.group(1)!);
      }
    }
  }
  return map;
}

String _pdfContentText(
  String content,
  Map<String, _FontInfo> fontMaps, {
  Map<String, int> xobjects = const {},
  String Function(int, Map<String, _FontInfo>, Map<String, int>)? formText,
}) {
  final out = StringBuffer();
  final fragments = <(double, double, String)>[];
  var curX = 0.0, curY = 0.0;
  var positioned = false;
  void emit(String t) {
    if (t.isEmpty) return;
    fragments.add((curX, curY, t));
    out.write(t);
    curX += t.length * 6;
  }

  _FontInfo? currentFont;
  // Tokenize: font select, literal strings, hex strings, TJ arrays,
  // text-positioning operators.
  final tokenRe = RegExp(
    r'/([\w+.-]+)\s+[\d.]+\s+Tf'
    r'|\((?:\\.|[^\\()])*\)\s*(?:Tj|\x27|")'
    r'|<(?!<)([0-9A-Fa-f\s]+)>\s*Tj'
    r'|\[(.*?)\]\s*TJ'
    r"|(')"
    r'|(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+T[dD]'
    r'|-?\d+(?:\.\d+)?\s+-?\d+(?:\.\d+)?\s+-?\d+(?:\.\d+)?\s+-?\d+(?:\.\d+)?\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+Tm'
    r'|(T\*)'
    r'|(BT)'
    r'|/([\w+.-]+)\s+Do',
    dotAll: true,
  );
  String decodeLiteral(String s) {
    final inner = s.substring(1, s.length - 1);
    final buf = StringBuffer();
    for (var i = 0; i < inner.length; i++) {
      final ch = inner[i];
      if (ch == r'\' && i + 1 < inner.length) {
        final n = inner[++i];
        if (RegExp(r'[0-7]').hasMatch(n)) {
          var oct = n;
          while (oct.length < 3 &&
              i + 1 < inner.length &&
              RegExp(r'[0-7]').hasMatch(inner[i + 1])) {
            oct += inner[++i];
          }
          buf.writeCharCode(int.parse(oct, radix: 8));
        } else {
          buf.write(switch (n) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            '(' => '(',
            ')' => ')',
            r'\' => r'\',
            _ => n,
          });
        }
      } else {
        buf.write(ch);
      }
    }
    return _applyMap(buf.toString(), currentFont);
  }

  String decodeHexStr(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s'), '');
    if (currentFont != null && currentFont.map.isNotEmpty) {
      final step = currentFont.codeBytes * 2;
      if (clean.length % step == 0) {
        final buf = StringBuffer();
        var mapped = 0;
        for (var i = 0; i < clean.length; i += step) {
          final code = int.parse(clean.substring(i, i + step), radix: 16);
          final hit = currentFont.map[code];
          if (hit != null) mapped++;
          buf.write(hit ?? '');
        }
        if (mapped > 0) return buf.toString();
      }
    }
    final units = <int>[];
    for (var i = 0; i + 2 <= clean.length; i += 2) {
      units.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return _applyMap(String.fromCharCodes(units), currentFont);
  }

  for (final m in tokenRe.allMatches(content)) {
    final token = m.group(0)!;
    if (m.group(1) != null) {
      currentFont = fontMaps[m.group(1)!];
    } else if (m.group(11) != null) {
      final id = xobjects[m.group(11)!];
      if (id != null && formText != null) {
        final t = formText(id, fontMaps, xobjects);
        if (t.trim().isNotEmpty) emit('\n$t');
      }
    } else if (token.startsWith('(')) {
      final quote = token.endsWith("'") || token.endsWith('"');
      if (quote) emit('\n');
      emit(
        decodeLiteral(
          token.substring(0, token.length - (quote ? 1 : 2)).trim(),
        ),
      );
    } else if (m.group(2) != null) {
      emit(decodeHexStr(m.group(2)!));
    } else if (m.group(3) != null) {
      // TJ array: strings + kerning numbers (large negative = space).
      final arr = m.group(3)!;
      for (final part in RegExp(
        r'\((?:\\.|[^\\()])*\)|<([0-9A-Fa-f\s]+)>|(-?\d+(?:\.\d+)?)',
      ).allMatches(arr)) {
        final t = part.group(0)!;
        if (t.startsWith('(')) {
          emit(decodeLiteral(t));
        } else if (part.group(1) != null) {
          emit(decodeHexStr(part.group(1)!));
        } else if (part.group(2) != null) {
          final kern = double.tryParse(part.group(2)!) ?? 0;
          if (kern < -120) emit(' ');
        }
      }
    } else if (m.group(4) != null || m.group(9) != null) {
      emit('\n');
      curY -= 12;
    } else if (m.group(10) != null) {
      curX = 0;
      curY = 0;
    } else if (m.group(7) != null) {
      positioned = true;
      curX = double.tryParse(m.group(7)!) ?? curX;
      curY = double.tryParse(m.group(8)!) ?? curY;
    } else if (m.group(5) != null) {
      final dx = double.tryParse(m.group(5)!) ?? 0;
      final dy = double.tryParse(m.group(6)!) ?? 0;
      if (dy.abs() > 2) {
        positioned = true;
        curY += dy;
        curX = dx;
        emit('\n');
      } else {
        curX += dx;
      }
    }
  }
  var assembled = out.toString();
  if (positioned && fragments.length > 1) {
    final sorted = [...fragments]
      ..sort((a, b) {
        final dy = b.$2.compareTo(a.$2);
        if ((a.$2 - b.$2).abs() > 2) return dy;
        return a.$1.compareTo(b.$1);
      });
    final buf = StringBuffer();
    double? lastY;
    for (final f in sorted) {
      if (f.$3 == '\n') continue;
      if (lastY != null && (lastY - f.$2).abs() > 2) buf.write('\n');
      buf.write(f.$3);
      lastY = f.$2;
    }
    if (buf.toString().trim().isNotEmpty) assembled = buf.toString();
  }
  return assembled
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
}

String _applyMap(String text, _FontInfo? font) {
  if (font == null || font.map.isEmpty) return text;
  final map = font.map;
  if (font.codeBytes == 2 &&
      text.length >= 2 &&
      text.length.isEven &&
      text.codeUnits.every((c) => c < 256)) {
    final buf = StringBuffer();
    var mapped = 0;
    for (var i = 0; i < text.length; i += 2) {
      final code = (text.codeUnitAt(i) << 8) | text.codeUnitAt(i + 1);
      final hit = map[code];
      if (hit != null) mapped++;
      buf.write(hit ?? '');
    }
    if (mapped > 0) return buf.toString();
  }
  return text.split('').map((c) => map[c.codeUnitAt(0)] ?? c).join();
}

// ---------------- EPUB (ZIP) ----------------

DocumentText extractEpub(String fileName, Uint8List bytes) {
  final entries = _unzip(bytes);
  final chapters =
      entries.entries
          .where(
            (e) =>
                e.key.toLowerCase().endsWith('.xhtml') ||
                e.key.toLowerCase().endsWith('.html') ||
                e.key.toLowerCase().endsWith('.htm'),
          )
          .toList()
        ..sort((a, b) => a.key.compareTo(b.key));
  if (chapters.isEmpty) {
    throw const FormatException('EPUB has no readable chapters');
  }
  final pages = <DocumentPage>[];
  for (final ch in chapters) {
    final html = utf8.decode(ch.value, allowMalformed: true);
    final text = _stripHtml(html).trim();
    if (text.isNotEmpty) pages.add(DocumentPage(pages.length + 1, text));
  }
  return DocumentText(title: fileName, format: 'epub', pages: pages);
}

String _stripHtml(String html) {
  var text = html
      .replaceAll(
        RegExp(r'<script.*?</script>', dotAll: true, caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'<style.*?</style>', dotAll: true, caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'</(p|div|h[1-6]|li|tr)>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  const entities = {
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&apos;': "'",
    '&nbsp;': ' ',
  };
  entities.forEach((k, v) => text = text.replaceAll(k, v));
  text = text.replaceAllMapped(
    RegExp(r'&#(\d+);'),
    (m) => String.fromCharCode(int.parse(m.group(1)!)),
  );
  return text
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
}

/// Minimal ZIP reader (stored + deflate), central-directory based.
Map<String, Uint8List> _unzip(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  // Find End Of Central Directory.
  var eocd = -1;
  for (var i = bytes.length - 22; i >= 0 && i > bytes.length - 66000; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw const FormatException('Not a ZIP/EPUB file');
  final count = data.getUint16(eocd + 10, Endian.little);
  var offset = data.getUint32(eocd + 16, Endian.little);
  final out = <String, Uint8List>{};
  for (var n = 0; n < count; n++) {
    if (data.getUint32(offset, Endian.little) != 0x02014b50) break;
    final method = data.getUint16(offset + 10, Endian.little);
    final compSize = data.getUint32(offset + 20, Endian.little);
    final nameLen = data.getUint16(offset + 28, Endian.little);
    final extraLen = data.getUint16(offset + 30, Endian.little);
    final commentLen = data.getUint16(offset + 32, Endian.little);
    final localOffset = data.getUint32(offset + 42, Endian.little);
    final name = utf8.decode(
      bytes.sublist(offset + 46, offset + 46 + nameLen),
      allowMalformed: true,
    );
    // Local header: skip name/extra to reach data.
    final lNameLen = data.getUint16(localOffset + 26, Endian.little);
    final lExtraLen = data.getUint16(localOffset + 28, Endian.little);
    final dataStart = localOffset + 30 + lNameLen + lExtraLen;
    final comp = bytes.sublist(dataStart, dataStart + compSize);
    try {
      out[name] = method == 0
          ? Uint8List.fromList(comp)
          : Uint8List.fromList(ZLibDecoder(raw: true).convert(comp));
    } catch (_) {
      // Skip unreadable entry; other chapters may still work.
    }
    offset += 46 + nameLen + extraLen + commentLen;
  }
  return out;
}

/// Reader bookmark/history record (local JSON via platform_tools
/// RecoveryStore pattern; kept here as plain data).
class ReaderBookmark {
  const ReaderBookmark({
    required this.fileName,
    required this.page,
    required this.charOffset,
    required this.updatedAtMs,
  });
  final String fileName;
  final int page;
  final int charOffset;
  final int updatedAtMs;
  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'page': page,
    'charOffset': charOffset,
    'updatedAtMs': updatedAtMs,
  };
  factory ReaderBookmark.fromJson(Map<String, dynamic> j) => ReaderBookmark(
    fileName: j['fileName'] is String ? j['fileName'] as String : '',
    page: j['page'] is num ? (j['page'] as num).toInt() : 1,
    charOffset: j['charOffset'] is num ? (j['charOffset'] as num).toInt() : 0,
    updatedAtMs: j['updatedAtMs'] is num
        ? (j['updatedAtMs'] as num).toInt()
        : 0,
  );
}

/// Sentence-ish chunks for read-aloud highlighting.
List<String> readerChunks(String text, {int limit = 220}) {
  final chunks = <String>[];
  for (final para in text.split(RegExp(r'\n+'))) {
    var rest = para.trim();
    while (rest.length > limit) {
      var cut = rest.lastIndexOf(RegExp(r'[။.!?]\s'), limit);
      if (cut < limit ~/ 3) cut = rest.lastIndexOf(' ', limit);
      if (cut < 1) cut = limit;
      chunks.add(rest.substring(0, cut + 1).trim());
      rest = rest.substring(cut + 1).trim();
    }
    if (rest.isNotEmpty) chunks.add(rest);
  }
  return chunks.where((c) => c.isNotEmpty).toList();
}
