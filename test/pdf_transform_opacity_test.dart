// CSS `transform` (`cm`) and `opacity` (ExtGState `/ca` `/CA`) in the PDF
// page emitter — Dart extension beyond the TS emitter (which painted
// untransformed and opaque), mirroring the canvas renderer's
// `ctx.transform(boxTransformMatrix(…))` and opacity-group `globalAlpha`.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:taleweaver/src/core/layout/mat2d.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/transform_matrix.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

import 'support/pdf_c2_fixtures.dart' show pageContent;
import 'support/pdf_page_fixtures.dart';

String _decode(Uint8List b) => decodeLatin1Bytes(b);

TextRunBox _run(String text,
        {double x = 0,
        double y = 0,
        double fontSize = 12,
        double opacity = 1}) =>
    peRun(
      text: text,
      x: x,
      y: y,
      width: 8.0 * text.length,
      height: 16,
      fontSize: fontSize,
      clusterWidths: List<double>.filled(text.length, 8),
      style:
          opacity == 1 ? null : peStyle(fontSize: fontSize, opacity: opacity),
    );

/// Parse a `a b c d e f cm` line into its operands.
List<double> _cmOperands(String s) {
  final m = RegExp(r'(\S+) (\S+) (\S+) (\S+) (\S+) (\S+) cm\n').firstMatch(s);
  expect(m, isNotNull, reason: 'no cm operator in:\n$s');
  return [for (var i = 1; i <= 6; i++) double.parse(m!.group(i)!)];
}

void main() {
  group('emitPageContent — CSS transform', () {
    test(
        'a translated block emits q cm … Q in both phases; content keeps its '
        'untransformed coordinates', () {
      final style = peStyle(
        backgroundColor: '#ff0000',
        transform: const [TransformFn.translate(Length.px(10), Length.px(20))],
      );
      final block = peBlock(
          x: 0,
          y: 0,
          width: 100,
          height: 16,
          style: style,
          children: [_run('A')]);
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // translate(10px, 20px) → (7.5pt, −15pt): down the page = lower PDF y.
      expect(
        s,
        'q\n1 0 0 1 7.5 -15 cm\n1 0 0 rg\n0 63 75 12 re\nf\nQ\n'
        'q\n1 0 0 1 7.5 -15 cm\n0 0 0 rg\nBT\n/F0 12 Tf\n0 64.5 Td\n<41> Tj\n'
        'ET\nQ\n',
      );
    });

    test('an untransformed, opaque page is byte-identical (no q / cm / gs)',
        () {
      final block =
          peBlock(x: 0, y: 0, width: 100, height: 16, children: [_run('A')]);
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      expect(s, '0 0 0 rg\nBT\n/F0 12 Tf\n0 64.5 Td\n<41> Tj\nET\n');
    });

    test(
        'a rotated box emits the conjugate of boxTransformMatrix (pivot = '
        'transform-origin), mapping its corners where the canvas would', () {
      final style = peStyle(
        backgroundColor: '#000000',
        transform: const [TransformFn.rotate(math.pi / 2)],
      );
      final block = peBlock(x: 20, y: 30, width: 40, height: 20, style: style);
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      final cm = _cmOperands(s);

      final m = boxTransformMatrix(style, 20, 30, 40, 20)!;
      final (a, b, c, d, e, f) = matrixYUp(m.a, m.b, m.c, m.d, m.e, m.f, 100);
      expect(cm, [
        for (final v in [a, b, c, d, e, f]) double.parse(pdfNum(v)),
      ]);

      // Every corner of the painted rect, transformed by the emitted cm,
      // lands on pointYUp(M · corner) — the canvas position, in pt.
      for (final (ex, ey) in [(20.0, 30.0), (60.0, 30.0), (20.0, 50.0)]) {
        final (px, py) = pointYUp(ex, ey, 100);
        final gx = cm[0] * px + cm[2] * py + cm[4];
        final gy = cm[1] * px + cm[3] * py + cm[5];
        final mp = applyMatrix(m, ex, ey);
        final (wx, wy) = pointYUp(mp.x, mp.y, 100);
        expect(gx, closeTo(wx, 1e-3));
        expect(gy, closeTo(wy, 1e-3));
      }
      // rotate(90°) about the centre (40, 40): the top-left corner (20, 30)
      // goes to (50, 20) px → (37.5, 60) pt.
      final (px, py) = pointYUp(20, 30, 100);
      expect(cm[0] * px + cm[2] * py + cm[4], closeTo(37.5, 1e-3));
      expect(cm[1] * px + cm[3] * py + cm[5], closeTo(60, 1e-3));
    });

    test('line / run fragments carrying the block style do not re-apply it',
        () {
      final style =
          peStyle(transform: const [TransformFn.translateX(Length.px(4))]);
      final run = peRun(
          text: 'A',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8],
          style: style);
      final line =
          peLine(x: 0, y: 0, width: 100, children: [run], style: style);
      final block = peBlock(
          x: 0, y: 0, width: 100, height: 16, style: style, children: [line]);
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // One transformed box painting in one phase → exactly one cm.
      expect(countMatches(s, ' cm\n'), 1);
      expect(s, startsWith('q\n1 0 0 1 3 0 cm\n'));
    });

    test('nested transforms nest q/cm and compose on the page', () {
      final inner = peBlock(
        x: 5,
        y: 5,
        width: 20,
        height: 16,
        style: peStyle(transform: const [TransformFn.translateY(Length.px(8))]),
        children: [_run('A')],
      );
      final outer = peBlock(
        x: 0,
        y: 0,
        width: 100,
        height: 40,
        style: peStyle(transform: const [TransformFn.translateX(Length.px(4))]),
        children: [inner],
      );
      final s =
          _decode(emitPageContent(pePage([outer]), peDeps()).contentBytes);
      expect(
        s,
        'q\n1 0 0 1 3 0 cm\nq\n1 0 0 1 0 -6 cm\n0 0 0 rg\nBT\n/F0 12 Tf\n'
        '3.75 60.75 Td\n<41> Tj\nET\nQ\nQ\n',
      );
    });

    test('link rects (not subject to cm) follow the cumulative transform', () {
      final run = _run('AB', x: 5);
      final inner = peBlock(
        x: 0,
        y: 10,
        width: 50,
        height: 16,
        style: peStyle(transform: const [TransformFn.translateY(Length.px(8))]),
        children: [run],
      );
      final outer = peBlock(
        x: 30,
        y: 0,
        width: 100,
        height: 40,
        style: peStyle(transform: const [TransformFn.translateX(Length.px(4))]),
        children: [inner],
      );
      final r = emitPageContent(
          pePage([outer]), peDeps(linkOf: linkOfMap({run: 'https://x.com'})));
      // Untransformed run rect (35, 10, 16, 16) moved by (4, 8).
      final (rx, ry, rw, rh) = rectYUp(39, 18, 16, 16, 100);
      expect(r.linkRects.single.rect, [rx, ry, rx + rw, ry + rh]);
    });

    test('a rotated link rect becomes the bounds of its transformed corners',
        () {
      final run = _run('AB');
      final block = peBlock(
        x: 0,
        y: 0,
        width: 16,
        height: 16,
        style: peStyle(transform: const [TransformFn.rotate(math.pi / 4)]),
        children: [run],
      );
      final r = emitPageContent(
          pePage([block]), peDeps(linkOf: linkOfMap({run: 'https://x.com'})));
      final rect = r.linkRects.single.rect;
      // A 16px square rotated 45° about its centre (8, 8): half-diagonal
      // 8√2 → bounds (8 ± 8√2) px.
      final half = 8 * math.sqrt2;
      expect(rect[0], closeTo((8 - half) * 0.75, 1e-9));
      expect(rect[2], closeTo((8 + half) * 0.75, 1e-9));
      expect(rect[2] - rect[0], closeTo(rect[3] - rect[1], 1e-9));
    });

    test('an image inside a transformed box nests its placement cm', () {
      final img = peImage('/a.png', 40, 40, 0, 0);
      final block = peBlock(
        x: 10,
        y: 10,
        width: 40,
        height: 40,
        style: peStyle(
            transform: const [TransformFn.scale(2, 2)],
            transformOrigin:
                const TransformOrigin(x: Length.px(0), y: Length.px(0))),
        children: [img],
      );
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      // scale(2) about (10, 10) px: M = [2 0 0 2 −10 −10] → cm
      // [2 0 0 2 −7.5 −67.5] (the pivot (10, 10) px = (7.5, 67.5) pt is
      // fixed); the placeholder rect keeps its own geometry.
      final cm = _cmOperands(s);
      final m =
          compose(translate(10, 10), compose(scale(2, 2), translate(-10, -10)));
      final (a, b, c, d, e, f) = matrixYUp(m.a, m.b, m.c, m.d, m.e, m.f, 100);
      expect(cm, [a, b, c, d, e, f].map((v) => v + 0.0).toList());
      expect(cm, [2, 0, 0, 2, -7.5, -67.5]);
      expect(s, contains('0.9412 0.9412 0.9412 rg\n7.5 37.5 30 30 re\nf\n'));
    });
  });

  group('emitPageContent — CSS opacity', () {
    test('a translucent block sets an ExtGState (gs) in both phases', () {
      final block = peBlock(
        x: 0,
        y: 0,
        width: 100,
        height: 16,
        style: peStyle(backgroundColor: '#ff0000', opacity: 0.5),
        children: [_run('A')],
      );
      final r = emitPageContent(pePage([block]), peDeps());
      final s = _decode(r.contentBytes);
      expect(
        s,
        'q\n/GS0 gs\n1 0 0 rg\n0 63 75 12 re\nf\nQ\n'
        'q\n/GS0 gs\n0 0 0 rg\nBT\n/F0 12 Tf\n0 64.5 Td\n<41> Tj\nET\nQ\n',
      );
      expect(r.usedExtGStates, [PdfExtGState.opacity(0.5)]);
    });

    test('fragments carrying the block style do not re-apply its opacity', () {
      final style = peStyle(opacity: 0.5);
      final run = peRun(
          text: 'A',
          x: 0,
          y: 0,
          width: 8,
          height: 16,
          fontSize: 12,
          clusterWidths: [8],
          style: style);
      final line =
          peLine(x: 0, y: 0, width: 100, children: [run], style: style);
      final block = peBlock(
          x: 0, y: 0, width: 100, height: 16, style: style, children: [line]);
      final r = emitPageContent(pePage([block]), peDeps());
      expect(countMatches(_decode(r.contentBytes), ' gs\n'), 1);
      expect(r.usedExtGStates, [PdfExtGState.opacity(0.5)]);
    });

    test('nested opacity multiplies (CSS group alpha)', () {
      final inner = peBlock(
        x: 0,
        y: 0,
        width: 50,
        height: 16,
        style: peStyle(opacity: 0.5),
        children: [_run('A')],
      );
      final outer = peBlock(
        x: 0,
        y: 0,
        width: 100,
        height: 16,
        style: peStyle(opacity: 0.5),
        children: [inner],
      );
      final r = emitPageContent(pePage([outer]), peDeps());
      final s = _decode(r.contentBytes);
      expect(s, startsWith('q\n/GS0 gs\nq\n/GS1 gs\n0 0 0 rg\n'));
      expect(
          r.usedExtGStates,
          unorderedEquals(
              [PdfExtGState.opacity(0.5), PdfExtGState.opacity(0.25)]));
    });

    test('a run with its OWN opacity (an inline span) applies it', () {
      final r = emitPageContent(
          pePage([
            peBlock(
                x: 0,
                y: 0,
                width: 100,
                height: 16,
                children: [_run('A', opacity: 0.3)]),
          ]),
          peDeps());
      expect(_decode(r.contentBytes), startsWith('q\n/GS0 gs\n0 0 0 rg\nBT\n'));
      expect(r.usedExtGStates, [PdfExtGState.opacity(0.3)]);
    });

    test('transform and opacity on one box share one q … Q (cm then gs)', () {
      final block = peBlock(
        x: 0,
        y: 0,
        width: 100,
        height: 16,
        style: peStyle(
          opacity: 0.75,
          transform: const [TransformFn.translateX(Length.px(4))],
        ),
        children: [_run('A')],
      );
      final s =
          _decode(emitPageContent(pePage([block]), peDeps()).contentBytes);
      expect(s, startsWith('q\n1 0 0 1 3 0 cm\n/GS0 gs\n0 0 0 rg\nBT\n'));
      expect(countMatches(s, 'q\n'), 1);
      expect(s, endsWith('ET\nQ\n'));
    });

    test('an opaque page reports no ExtGStates', () {
      final r = emitPageContent(pePage([_run('A')]), peDeps());
      expect(r.usedExtGStates, isEmpty);
    });
  });

  group('emitPdf — /ExtGState resources', () {
    test('writes one document-wide /ExtGState dict referenced by every page',
        () {
      PageBox page(double opacity) => pePage([
            peBlock(
                x: 0,
                y: 0,
                width: 100,
                height: 16,
                style: peStyle(opacity: opacity),
                children: [_run('A')]),
          ]);
      final pages = [page(0.5), page(0.25), page(0.5)];
      final bytes = emitPdf(
          EmitPdfInput(pageCount: pages.length, getPage: (i) => pages[i]));
      final pdf = parsePdf(bytes);
      final bodies = pdf.pageBodies();
      expect(bodies, hasLength(3));
      for (final body in bodies) {
        expect(
          body,
          contains('/ExtGState << '
              '/GS0 << /Type /ExtGState /ca 0.5 /CA 0.5 >> '
              '/GS1 << /Type /ExtGState /ca 0.25 /CA 0.25 >> >>'),
        );
      }
      expect(pageContent(pdf, bodies[0]), contains('/GS0 gs'));
      expect(pageContent(pdf, bodies[1]), contains('/GS1 gs'));
      expect(pageContent(pdf, bodies[2]), contains('/GS0 gs'));
    });

    test('an opaque document writes no /ExtGState', () {
      final pages = [
        pePage([_run('A')])
      ];
      final bytes = emitPdf(
          EmitPdfInput(pageCount: pages.length, getPage: (i) => pages[i]));
      expect(decodeLatin1Bytes(bytes), isNot(contains('/ExtGState')));
    });

    test('a transformed document embeds the cm in the page content', () {
      final pages = [
        pePage([
          peBlock(
              x: 0,
              y: 0,
              width: 100,
              height: 16,
              style: peStyle(transform: const [
                TransformFn.translate(Length.px(10), Length.px(20))
              ]),
              children: [_run('A')]),
        ]),
      ];
      final pdf = parsePdf(emitPdf(
          EmitPdfInput(pageCount: pages.length, getPage: (i) => pages[i])));
      expect(pageContent(pdf, pdf.pageBodies().single),
          contains('q\n1 0 0 1 7.5 -15 cm\n'));
    });
  });
}
