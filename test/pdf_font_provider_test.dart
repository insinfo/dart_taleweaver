// Port of packages/pdf/src/font-provider.test.ts.
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/pdf/font_provider.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:test/test.dart';

import 'support/pdf_a2_fixtures.dart';

void main() {
  group('standard-14 font provider', () {
    test('resolves a plain sans family to Helvetica', () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Inter, sans-serif',
        fontWeight: FontWeight.number(400),
      ));
      expect(h.baseFont, 'Helvetica');
    });

    test('resolves bold + italic to the Bold-Oblique variant', () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Arial',
        fontWeight: FontWeight.number(700),
        fontStyle: FontStyle.italic,
      ));
      expect(h.baseFont, 'Helvetica-BoldOblique');
    });

    test(
        "detects the STRING fontWeight 'bold' (the cascade's literal) → Bold "
        'variant', () {
      // ComputedStyle.fontWeight can be the literal keyword "bold", NOT just a
      // number. A numeric-only check would miss it.
      final p = createStandard14FontProvider();
      final h = p.resolveFont(
          a2Style(fontFamily: 'Arial', fontWeight: FontWeight.bold));
      expect(h.baseFont, 'Helvetica-Bold');
    });

    test('resolves a serif family to Times', () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Georgia, serif',
        fontWeight: FontWeight.number(400),
      ));
      expect(h.baseFont, 'Times-Roman');
    });

    test('classifies a NAMED serif primary even with a sans-serif fallback',
        () {
      // "Times, sans-serif" contains both "serif" and "sans"; the primary font
      // is Times (serif), so it must resolve to Times-Roman, not Helvetica.
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Times, sans-serif',
        fontWeight: FontWeight.number(400),
      ));
      expect(h.baseFont, 'Times-Roman');
    });

    test('exposes a per-program fontKey on a resolved handle', () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Inter, sans-serif',
        fontWeight: FontWeight.number(400),
      ));
      expect(h.fontKey, 'Helvetica');
    });

    test('writes a simple Type1 font object through the writeFontObjects seam',
        () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(a2Style(
        fontFamily: 'Inter, sans-serif',
        fontWeight: FontWeight.number(400),
      ));
      final w = PdfWriter();
      final map = p.writeFontObjects([h], w);
      final id = map[h];
      expect(id, isA<int>());
      // Close out a valid PDF so the object is parse-back-able.
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');
      final pdf = parsePdf(w.finish(cat));
      final body = id == null ? null : pdf.object(id);
      expect(body, isNotNull);
      expect(body ?? '', contains('/Type /Font'));
      expect(body ?? '', contains('/Subtype /Type1'));
      expect(body ?? '', contains('/BaseFont /Helvetica'));
      expect(body ?? '', contains('/Encoding /WinAnsiEncoding'));
    });

    test('encodes a run into one cluster per code point, ASCII bytes', () {
      final p = createStandard14FontProvider();
      final h = p.resolveFont(
          a2Style(fontFamily: 'sans', fontWeight: FontWeight.number(400)));
      final r = p.encodeRun(h, 'AB');
      expect(r.clusters, hasLength(2));
      expect(r.clusters[0].bytes.toList(), [0x41]);
      expect(r.clusters[1].bytes.toList(), [0x42]);
      expect(r.dropped, 0);
    });
  });
}
