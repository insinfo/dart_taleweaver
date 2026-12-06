// Port of packages/pdf/src/content-stream.test.ts (+ the Dart `cm` / `gs` /
// ExtGState operators added for CSS transform and opacity).
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

import 'support/pdf_page_fixtures.dart';

String _decode(Uint8List b) => decodeLatin1Bytes(b);

void main() {
  group('ContentStreamBuilder', () {
    test('emits a fill color (rg) with trimmed numbers', () {
      final c = ContentStreamBuilder()..setFillColor(const Rgb(1, 0, 0.5));
      expect(_decode(c.toBytes()), '1 0 0.5 rg\n');
      // A near-zero non-integer collapses to "0", never "".
      final c2 = ContentStreamBuilder()..setFillColor(const Rgb(0.00001, 0, 0));
      expect(_decode(c2.toBytes()), '0 0 0 rg\n');
    });

    test('emits a positioned showtext run', () {
      final c = ContentStreamBuilder()
        ..showTextAt('/F0', 12, 30, 56.25, Uint8List.fromList([0x41, 0x42]));
      expect(
          _decode(c.toBytes()), 'BT\n/F0 12 Tf\n30 56.25 Td\n<4142> Tj\nET\n');
    });

    test('escapes hex bytes with zero-padding', () {
      final c = ContentStreamBuilder()
        ..showTextAt('/F0', 10, 0, 0, Uint8List.fromList([0x0a, 0xff]));
      expect(_decode(c.toBytes()), 'BT\n/F0 10 Tf\n0 0 Td\n<0aff> Tj\nET\n');
    });

    test('emits a filled rect (rg + re + f)', () {
      final c = ContentStreamBuilder()
        ..fillRect(const Rgb(1, 0, 0), 10, 20, 30, 40);
      expect(_decode(c.toBytes()), '1 0 0 rg\n10 20 30 40 re\nf\n');
    });

    test('drawImageXObject emits q cm /Name Do Q', () {
      final b = ContentStreamBuilder()
        ..drawImageXObject('/Im0', [150, 0, 0, 100, 7.5, 49.5]);
      expect(_decode(b.toBytes()), 'q\n150 0 0 100 7.5 49.5 cm\n/Im0 Do\nQ\n');
    });

    test('emits a filled circle as four Bézier curves', () {
      final c = ContentStreamBuilder()
        ..fillCircle(const Rgb(0, 0, 0), 50, 50, 10);
      final s = _decode(c.toBytes());
      expect(s.startsWith('0 0 0 rg\n'), isTrue);
      expect(s, contains('60 50 m\n'));
      expect(countMatches(s, ' c\n'), 4);
      expect(s, contains(' 60 50 c\n'));
      expect(s.trimRight().endsWith('f'), isTrue);
    });
  });

  group('ContentStreamBuilder marked content (tagged PDF)', () {
    test(
        'wraps showText in /<tag> <</MCID n>> BDC … EMC, BDC before BT and EMC '
        'after ET', () {
      final b = ContentStreamBuilder()
        ..beginMarkedContent('P', 3)
        ..showTextAt('/F0', 12, 10, 20, Uint8List.fromList([0x41]))
        ..endMarkedContent();
      final s = _decode(b.toBytes());
      expect(s, contains('/P <</MCID 3>> BDC'));
      expect(s, contains('EMC'));
      expect(s.indexOf('/P <</MCID 3>> BDC'), lessThan(s.indexOf('BT')));
      expect(s.lastIndexOf('ET'), lessThan(s.indexOf('EMC')));
    });

    test('emits an artifact sequence /Artifact BDC … EMC with no MCID', () {
      final b = ContentStreamBuilder()
        ..beginArtifact()
        ..fillRect(const Rgb(0, 0, 0), 0, 0, 5, 1)
        ..endArtifact();
      final s = _decode(b.toBytes());
      expect(s, contains('/Artifact BDC'));
      expect(s, contains('EMC'));
      expect(s, isNot(contains('MCID')));
    });

    test('rejects a negative MCID (chokepoint, like num())', () {
      // The TS non-integer case (1.5) is unrepresentable: the Dart MCID is an
      // `int`.
      final b = ContentStreamBuilder();
      expect(() => b.beginMarkedContent('P', -1), throwsA(isA<RangeError>()));
    });
  });

  group('num', () {
    test('throws RangeError on non-finite input (fail-loud chokepoint)', () {
      expect(() => pdfNum(double.nan), throwsA(isA<RangeError>()));
      expect(() => pdfNum(double.infinity), throwsA(isA<RangeError>()));
      expect(() => pdfNum(double.negativeInfinity), throwsA(isA<RangeError>()));
    });

    test('formats finite values (incl. -0, large, fractional) unchanged', () {
      expect(pdfNum(-0.0), '0');
      expect(pdfNum(0), '0');
      expect(pdfNum(42), '42');
      expect(pdfNum(1234567), '1234567');
      expect(pdfNum(0.5), '0.5');
      expect(pdfNum(0.00001), '0');
    });
  });

  group('ContentStreamBuilder — transform & opacity operators (Dart)', () {
    test('concatMatrix emits `a b c d e f cm` with trimmed numbers', () {
      final b = ContentStreamBuilder()..concatMatrix(1, 0, 0, 1, 7.5, -15);
      expect(_decode(b.toBytes()), '1 0 0 1 7.5 -15 cm\n');
      final r = ContentStreamBuilder()
        ..concatMatrix(
            6.123233995736766e-17, -1, 1, 6.123233995736766e-17, 0.123456, 0);
      expect(_decode(r.toBytes()), '0 -1 1 0 0.1235 0 cm\n');
    });

    test('concatMatrix rejects non-finite operands', () {
      final b = ContentStreamBuilder();
      expect(() => b.concatMatrix(double.nan, 0, 0, 1, 0, 0),
          throwsA(isA<RangeError>()));
    });

    test('setGraphicsState emits `/GSn gs`', () {
      final b = ContentStreamBuilder()
        ..saveState()
        ..setGraphicsState('/GS0')
        ..restoreState();
      expect(_decode(b.toBytes()), 'q\n/GS0 gs\nQ\n');
    });

    test('PdfExtGState carries /ca and /CA and dedupes by formatted value', () {
      final gs = PdfExtGState.opacity(0.5);
      expect(gs.toPdfDict(), '<< /Type /ExtGState /ca 0.5 /CA 0.5 >>');
      expect(PdfExtGState(fillAlpha: 0.25, strokeAlpha: 1).toPdfDict(),
          '<< /Type /ExtGState /ca 0.25 /CA 1 >>');
      expect(PdfExtGState.opacity(0.50000001), gs);
      expect(PdfExtGState.opacity(0.4), isNot(gs));
    });

    test('PdfExtGState rejects an alpha outside [0, 1] or non-finite', () {
      expect(() => PdfExtGState.opacity(1.5), throwsA(isA<RangeError>()));
      expect(() => PdfExtGState.opacity(-0.1), throwsA(isA<RangeError>()));
      expect(
          () => PdfExtGState.opacity(double.nan), throwsA(isA<RangeError>()));
    });
  });
}
