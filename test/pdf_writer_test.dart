// Port of packages/pdf/src/pdf-writer.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:test/test.dart';

String _decode(Uint8List b) => latin1.decode(b);

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('PdfWriter', () {
    test('allocates sequential object numbers starting at 1', () {
      final w = PdfWriter();
      expect(w.allocate(), 1);
      expect(w.allocate(), 2);
    });

    test('emits a header, a dictionary object, xref, and trailer', () {
      final w = PdfWriter();
      final id = w.allocate();
      w.writeObject(id, '<< /Type /Catalog >>');
      final s = _decode(w.finish(id));
      expect(s.startsWith('%PDF-1.7'), isTrue);
      expect(s, contains('1 0 obj'));
      expect(s, contains('<< /Type /Catalog >>'));
      expect(s, contains('endobj'));
      expect(s, contains('xref'));
      expect(s, contains('trailer'));
      expect(s, contains('/Root 1 0 R'));
      expect(s.trimRight().endsWith('%%EOF'), isTrue);
    });

    test('writes a stream object with a correct /Length', () {
      final w = PdfWriter();
      final id = w.allocate();
      w.writeStream(id, '<< >>', _utf8('BT ET'));
      final s = _decode(w.finish(id));
      // stays raw — too small to compress (no-expansion guard)
      expect(s, contains('/Length 5'));
      expect(s, contains('stream\nBT ET\nendstream'));
    });

    test('xref offsets point at the start of each object', () {
      final w = PdfWriter();
      final a = w.allocate();
      final b = w.allocate();
      w.writeObject(a, '<< /A 1 >>');
      w.writeObject(b, '<< /B 2 >>');
      final s = _decode(w.finish(a));
      // The xref subsection header declares (count+1) entries.
      expect(s, contains('xref\n0 3\n'));
      // object b's declared offset must equal the byte index of "2 0 obj"
      final off = s.indexOf('2 0 obj');
      final xrefBody =
          s.substring(s.indexOf('xref\n0 3\n') + 'xref\n0 3\n'.length);
      final lines = xrefBody.split('\n');
      // line 0 = free entry (object 0); line 1 = obj 1; line 2 = obj 2.
      expect(lines[2], '${off.toString().padLeft(10, '0')} 00000 n ');
    });

    test(
        'throws if an allocated object id is never written (would emit a '
        'dangling xref entry)', () {
      final w = PdfWriter();
      final a = w.allocate();
      w.allocate(); // id 2 allocated but never written → a gap
      w.writeObject(a, '<< /A 1 >>');
      expect(
        () => w.finish(a),
        throwsA(predicate(
            (e) => '$e'.contains('object 2 was allocated but never written'))),
      );
    });

    test('throws on a duplicate object-id write', () {
      final w = PdfWriter();
      final a = w.allocate();
      w.writeObject(a, '<< /A 1 >>');
      expect(
        () => w.writeObject(a, '<< /A 2 >>'),
        throwsA(predicate((e) => '$e'.contains('written more than once'))),
      );
    });

    test("throws when a stream dictBody does not start with '<<'", () {
      final w = PdfWriter();
      final a = w.allocate();
      expect(
        () => w.writeStream(a, '/Type /XObject >>', Uint8List(0)),
        throwsA(predicate((e) => '$e'.contains('must start with'))),
      );
    });

    test('throws on a non-Latin1 code unit in a PDF syntax string', () {
      final w = PdfWriter();
      final a = w.allocate();
      // U+2026 (…) is > 0xFF — would silently truncate without the guard.
      expect(
        () => w.writeObject(a, '<< /Title (caf…) >>'),
        throwsA(isA<RangeError>()),
      );
    });

    test(
        'decodeLatin1 round-trips every byte (incl. 0x80–0x9F) '
        'byte-identically', () {
      // ISO-8859-1, NOT windows-1252: bytes 0x80–0x9F must map to the SAME
      // code points (a windows-1252 decode would corrupt FontFile2 payloads).
      final all = Uint8List(256);
      for (var i = 0; i < 256; i++) {
        all[i] = i;
      }
      final decoded = decodeLatin1(all);
      expect(decoded.length, 256);
      for (var i = 0; i < 256; i++) {
        expect(decoded.codeUnitAt(i), i);
      }
      // The previously-corrupted window, explicitly:
      expect(
        decodeLatin1(Uint8List.fromList([0x80, 0x84, 0x9f])).codeUnits,
        [0x80, 0x84, 0x9f],
      );
    });
  });

  group('writeStream — FlateDecode compression', () {
    test(
        'compresses a large repetitive stream: /Filter present, /Length '
        'smaller, inflates back', () {
      final content = _utf8('BT /F1 12 Tf (hello) Tj ET\n' * 200);
      final w = PdfWriter();
      final sid = w.allocate();
      w.writeStream(sid, '<< >>', content);
      final rootId = w.allocate();
      w.writeObject(rootId, '<< /Type /Catalog >>');
      final so = parsePdf(w.finish(rootId)).streamObject(sid);
      if (so == null) fail('no stream object');
      expect(so.dict, contains('/Filter /FlateDecode'));
      expect(so.dict, matches(RegExp(r'/Length \d+')));
      // streamObject inflates transparently → payload === the original.
      expect(so.payload.toList(), content.toList());
    });

    test(
        'does NOT compress a tiny/incompressible stream (no /Filter, raw '
        'payload)', () {
      final content = Uint8List.fromList([1, 2, 3, 4, 5]);
      final w = PdfWriter();
      final sid = w.allocate();
      w.writeStream(sid, '<< >>', content);
      final rootId = w.allocate();
      w.writeObject(rootId, '<< /Type /Catalog >>');
      final so = parsePdf(w.finish(rootId)).streamObject(sid);
      if (so == null) fail('no stream object');
      expect(so.dict, isNot(contains('/Filter')));
      expect(so.dict, contains('/Length 5'));
      expect(so.payload.toList(), [1, 2, 3, 4, 5]);
    });

    test(
        'preserves caller-set dict keys (e.g. /Length1) alongside the '
        'injected /Filter', () {
      final content = _utf8('X' * 500);
      final w = PdfWriter();
      final sid = w.allocate();
      w.writeStream(sid, '<< /Length1 500 >>', content);
      final rootId = w.allocate();
      w.writeObject(rootId, '<< /Type /Catalog >>');
      final so = parsePdf(w.finish(rootId)).streamObject(sid);
      if (so == null) fail('no stream object');
      expect(so.dict, contains('/Length1 500')); // UNCHANGED
      expect(so.dict, contains('/Filter /FlateDecode'));
      expect(so.payload.toList(), content.toList());
    });
  });

  group('writeStream — caller-declared /Filter', () {
    test(
        'embeds a pre-filtered stream verbatim (no re-compression, /Length = '
        'raw)', () {
      // A repetitive payload that WOULD compress if the writer touched it.
      final content = _utf8('X' * 500);
      final w = PdfWriter();
      final sid = w.allocate();
      w.writeStream(
        sid,
        '<< /Type /XObject /Subtype /Image /Filter /DCTDecode >>',
        content,
      );
      final rootId = w.allocate();
      w.writeObject(rootId, '<< /Type /Catalog >>');
      final so = parsePdf(w.finish(rootId)).streamObject(sid);
      if (so == null) fail('no stream object');
      expect(so.dict, contains('/Filter /DCTDecode')); // caller's filter
      expect(so.dict, isNot(contains('/FlateDecode'))); // no writer filter
      expect(so.dict, contains('/Length 500')); // raw length
      expect(so.payload.toList(), content.toList()); // verbatim
    });

    test(
        'still FlateDecode-compresses a stream with NO caller /Filter (d.2 '
        'behavior intact)', () {
      final content = _utf8('Y' * 500);
      final w = PdfWriter();
      final sid = w.allocate();
      w.writeStream(sid, '<< >>', content);
      final rootId = w.allocate();
      w.writeObject(rootId, '<< /Type /Catalog >>');
      final so = parsePdf(w.finish(rootId)).streamObject(sid);
      if (so == null) fail('no stream object');
      expect(so.dict, contains('/Filter /FlateDecode'));
      expect(so.payload.toList(), content.toList());
    });
  });

  group('pdfString', () {
    test('wraps in parens and escapes backslash + parens', () {
      expect(pdfString('a'), '(a)');
      expect(pdfString('a(b)c'), r'(a\(b\)c)');
      expect(pdfString(r'a\b'), r'(a\\b)');
      expect(pdfString('https://x.com/p?q=1'), '(https://x.com/p?q=1)');
    });
  });

  group('pdfTextString', () {
    test('emits a Latin-1 literal for ASCII (paren-escaped)', () {
      expect(pdfTextString('Chapter (1)'), r'(Chapter \(1\))');
    });

    test(
        'keeps a pure-Latin-1 accented char (U+00E9 ≤ 0xFF) as a literal '
        '(boundary at 0xFF)', () {
      expect(pdfTextString('é'), '(é)');
    });

    test('emits UTF-16BE hex with a BOM for non-Latin-1 (CJK)', () {
      // 中文 = U+4E2D U+6587
      expect(pdfTextString('中文'), '<FEFF4E2D6587>');
    });

    test('encodes an astral char as its UTF-16 surrogate pair', () {
      // U+1F600 = surrogate pair D83D DE00
      expect(pdfTextString('\u{1F600}'), '<FEFFD83DDE00>');
    });
  });
}
