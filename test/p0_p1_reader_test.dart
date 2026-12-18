import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/dictation_text.dart';
import 'package:mm_speech/core/document_reader.dart';
import 'package:mm_speech/core/history_store.dart';
import 'package:mm_speech/core/platform_tools.dart';
import 'package:mm_speech/core/pronunciation.dart';
import 'package:mm_speech/core/subtitle_studio.dart';

Uint8List makePdf(String content, {bool flate = true, bool image = false}) {
  final stream = flate
      ? ZLibEncoder().convert(latin1.encode(content))
      : latin1.encode(content);
  final objs = <String>[];
  objs.add('<< /Type /Catalog /Pages 2 0 R >>');
  objs.add('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  objs.add(
    '<< /Type /Page /Parent 2 0 R /Contents 4 0 R '
    '${image ? '/Resources << /XObject << /Im1 5 0 R >> >>' : ''} >>',
  );
  // stream object built as bytes below
  final buf = BytesBuilder();
  buf.add(latin1.encode('%PDF-1.4\n'));
  for (var i = 0; i < objs.length; i++) {
    buf.add(latin1.encode('${i + 1} 0 obj\n${objs[i]}\nendobj\n'));
  }
  buf.add(
    latin1.encode(
      '4 0 obj\n<< /Length ${stream.length} ${flate ? '/Filter /FlateDecode' : ''} >>\nstream\n',
    ),
  );
  buf.add(stream);
  buf.add(latin1.encode('\nendstream\nendobj\n'));
  if (image) {
    buf.add(
      latin1.encode(
        '5 0 obj\n<< /Type /XObject /Subtype /Image /Width 10 /Height 10 >>\nendobj\n',
      ),
    );
  }
  buf.add(latin1.encode('%%EOF'));
  return buf.toBytes();
}

void main() {
  group('mixed MY+EN pronunciation segmentation', () {
    const e = PronunciationEngine();
    test('Smith example', () {
      final a = e.analyze('Hello, ဒီနေ့ React Project တစ်ခု စလုပ်မယ်။');
      expect(a.reading, contains('ဟဲလို'));
      expect(a.reading, contains('ရီအက်'));
      expect(a.reading, contains('ပရောဂျက်'));
      expect(a.unknownWords, isEmpty);
      expect(a.segments.any((s) => s.kind == TextSegmentKind.myanmar), isTrue);
      expect(
        a.segments.any((s) => s.kind == TextSegmentKind.technical),
        isTrue,
      );
    });
    test('glued Myanmar-English gets spacing', () {
      expect(e.convert('ဒီနေ့Reactနဲ့ Laravel'), contains(' ရီအက် '));
    });
    test('camelCase, time, version, currency, abbreviation', () {
      expect(e.convert('ReactProject'), contains('ရီအက် ပရောဂျက်'));
      expect(e.convert('10:30 AM'), contains('မနက်'));
      expect(e.convert('10:30 AM'), contains('နာရီ'));
      expect(e.convert('v1.0.2'), contains('ဗားရှင်း'));
      expect(e.convert(r'$100'), contains('ဒေါ်လာ'));
      expect(e.convert('Dr. Smith'), contains('ဒေါက်တာ'));
    });
  });

  group('dictate mixed vocab', () {
    test('transliteration to canonical English', () {
      expect(
        applyMixedVocabulary('ဒီနေ့ ရီအက် နဲ့ လာရာဗဲလ်'),
        contains('React'),
      );
      expect(
        applyMixedVocabulary('ဒီနေ့ ရီအက် နဲ့ လာရာဗဲလ်'),
        contains('Laravel'),
      );
    });
  });

  group('subtitle dual + custom style + validation', () {
    const orig = [HistorySegment(startMs: 0, endMs: 2000, text: 'Hello')];
    const my = [HistorySegment(startMs: 0, endMs: 2000, text: 'မင်္ဂလာပါ')];
    test('dual cue', () {
      expect(dualSegments(orig, my).single.text, 'Hello\nမင်္ဂလာပါ');
      expect(makeSrtText(dualSegments(orig, my)), contains('မင်္ဂလာပါ'));
    });
    test('outline/shadow in forceStyle and ASS', () {
      const style = SubtitleStyle(outlineWidth: 3, shadowDepth: 2);
      expect(style.forceStyle, contains('Outline=3'));
      expect(style.forceStyle, contains('Shadow=2'));
      expect(makeAssText(orig, style), contains(',3,2,'));
    });
    test('validation overlap/fast', () {
      final w = validateSegments(const [
        HistorySegment(startMs: 0, endMs: 1000, text: 'a'),
        HistorySegment(startMs: 500, endMs: 900, text: 'b'),
      ]);
      expect(w.join(), contains('overlaps'));
    });
  });

  group('platform tools', () {
    test('benchmark RTF honest', () {
      const b = BenchmarkResult(
        model: 'freecoco',
        audioSeconds: 10,
        elapsedMs: 500,
        modelBytes: 1048576,
      );
      expect(b.rtf, 0.05);
      expect(b.summary, contains('RTF 0.05'));
    });
    test('confidence unknown honest', () {
      expect(confidenceLabel(null), contains('not provided'));
      expect(confidenceLabel(0.9), contains('90%'));
    });
    test('project + recovery round trip', () async {
      final dir = await Directory.systemTemp.createTemp();
      final store = ProjectStore(File('${dir.path}/p.json'));
      final p = await store.create('My Project');
      final store2 = ProjectStore(File('${dir.path}/p.json'));
      await store2.load();
      expect(store2.projects.single.id, p.id);
      final rec = RecoveryStore(File('${dir.path}/r.json'));
      await rec.saveDraft('speak', 'မင်္ဂလာပါ');
      expect(await rec.loadDraft('speak'), 'မင်္ဂလာပါ');
      await dir.delete(recursive: true);
    });
  });

  group('document reader', () {
    test('PDF flate Tj/TJ extraction + pages', () {
      final pdf = makePdf(
        'BT /F1 12 Tf (Hello Myanmar) Tj T* [(React) -200 (Project)] TJ ET',
      );
      final doc = extractDocument('a.pdf', pdf);
      expect(doc.pages.length, 1);
      expect(doc.fullText, contains('Hello Myanmar'));
      expect(doc.fullText, contains('React Project'));
      expect(doc.needsOcr, isFalse);
    });
    test('scanned PDF honest OCR gate', () {
      final doc = extractDocument('scan.pdf', makePdf('', image: true));
      expect(doc.needsOcr, isTrue);
      expect(doc.warning, contains('OCR'));
      expect(const NoOcrEngine().available, isFalse);
    });
    test('CID glyph IDs without ToUnicode -> OCR gate, no boxes', () {
      // Screenshot case: hex codes 0001..0008 etc. are glyph IDs.
      final codes = List.generate(
        40,
        (i) => (i % 14 + 1).toRadixString(16).padLeft(4, '0'),
      ).join();
      final doc = extractDocument(
        'cid.pdf',
        makePdf('BT /F1 12 Tf <$codes> Tj ET'),
      );
      expect(doc.needsOcr, isTrue);
      expect(doc.warning, contains('CID'));
      expect(doc.fullText.runes.any((r) => r < 0x20 && r != 0x0A), isFalse);
    });
    test('ObjStm font + ToUnicode expands and maps CID codes', () {
      final cmap =
          '/CIDInit /ProcSet findresource begin 12 dict begin '
          'begincmap 1 begincodespacerange <0000> <FFFF> endcodespacerange '
          '2 beginbfchar <0001> <1000> <0002> <1001> endbfchar '
          'endcmap end end';
      final font =
          '<< /Type /Font /Subtype /Type0 /BaseFont /X '
          '/Encoding /Identity-H /DescendantFonts [7 0 R] /ToUnicode 6 0 R >>';
      final bodies = [
        font,
        '<< /Length ${cmap.length} >>\nstream\n$cmap\nendstream',
      ];
      var header = '';
      var offset = 0;
      final ids = [5, 6];
      for (var i = 0; i < bodies.length; i++) {
        header += '${ids[i]} $offset ';
        offset += bodies[i].length;
      }
      final objStm = ZLibEncoder().convert(
        latin1.encode(header + bodies.join()),
      );
      final content = 'BT /F1 12 Tf <0001000200010002> Tj ET';
      final contentStream = ZLibEncoder().convert(latin1.encode(content));
      final buf = BytesBuilder()
        ..add(latin1.encode('%PDF-1.5\n'))
        ..add(
          latin1.encode('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'),
        )
        ..add(
          latin1.encode(
            '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
          ),
        )
        ..add(
          latin1.encode(
            '3 0 obj\n<< /Type /Page /Parent 2 0 R /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n',
          ),
        )
        ..add(
          latin1.encode(
            '4 0 obj\n<< /Length ${contentStream.length} /Filter /FlateDecode >>\nstream\n',
          ),
        )
        ..add(contentStream)
        ..add(latin1.encode('\nendstream\nendobj\n'))
        ..add(
          latin1.encode(
            '8 0 obj\n<< /Type /ObjStm /N 2 /First ${header.length} /Length ${objStm.length} /Filter /FlateDecode >>\nstream\n',
          ),
        )
        ..add(objStm)
        ..add(latin1.encode('\nendstream\nendobj\n%%EOF'));
      final doc = extractDocument('objstm.pdf', buf.toBytes());
      expect(doc.fullText, contains('\u1000\u1001'));
      expect(doc.needsOcr, isFalse);
    });
    test('PDF fragments sorted by position, not stream order', () {
      // Second line emitted first in content stream.
      final pdf = makePdf(
        'BT /F1 12 Tf 1 0 0 1 50 700 Tm (Second line) Tj '
        '1 0 0 1 50 720 Tm (First line) Tj ET',
      );
      final doc = extractDocument('order.pdf', pdf);
      expect(
        doc.fullText.indexOf('First'),
        lessThan(doc.fullText.indexOf('Second')),
      );
    });
    test('normalizeDocumentText rejoins wrap + fixes spacing', () {
      final out = normalizeDocumentText('လိပ်က ဖြည်းဖြည်း\nဆက်လျှောက်တယ် ။');
      expect(out, contains('ဆက်လျှောက်တယ်။'));
      expect(out.contains('\n'), isFalse);
    });
    test('cleanDocumentText strips control chars', () {
      expect(cleanDocumentText('a\u0001b\u0008c'), 'abc');
    });
    test('TXT paginate + chunks', () {
      final doc = extractDocument(
        'a.txt',
        Uint8List.fromList(utf8.encode('မင်္ဂလာပါ။ ' * 500)),
      );
      expect(doc.pages.length, greaterThan(1));
      expect(readerChunks('တစ်ခု။ နှစ်ခု။'), isNotEmpty);
    });
    test('EPUB zip chapter strip', () {
      // Build minimal stored-zip EPUB.
      final epub = _makeZip({
        'OEBPS/ch1.xhtml':
            '<html><body><h1>Title</h1><p>Hello &amp; Myanmar</p></body></html>',
      });
      final doc = extractDocument('b.epub', epub);
      expect(doc.fullText, contains('Hello & Myanmar'));
    });
  });
}

Uint8List _makeZip(Map<String, String> files) {
  final buf = BytesBuilder();
  final central = BytesBuilder();
  files.forEach((name, content) {
    final nameBytes = utf8.encode(name);
    final data = utf8.encode(content);
    final offset = buf.length;
    void u16(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
    void u32(BytesBuilder b, int v) =>
        b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
    u32(buf, 0x04034b50);
    u16(buf, 20);
    u16(buf, 0);
    u16(buf, 0);
    u16(buf, 0);
    u16(buf, 0);
    u32(buf, 0);
    u32(buf, data.length);
    u32(buf, data.length);
    u16(buf, nameBytes.length);
    u16(buf, 0);
    buf.add(nameBytes);
    buf.add(data);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
  });
  final centralBytes = central.toBytes();
  final offset = buf.length;
  buf.add(centralBytes);
  void u16(int v) => buf.add([v & 0xff, (v >> 8) & 0xff]);
  void u32(int v) =>
      buf.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  u32(0x06054b50);
  u16(0);
  u16(0);
  u16(files.length);
  u16(files.length);
  u32(centralBytes.length);
  u32(offset);
  u16(0);
  return buf.toBytes();
}
