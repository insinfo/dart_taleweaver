// Port of packages/pdf/src/coordinate.test.ts (+ the Dart `matrixYUp`
// engine→PDF matrix conjugation).
import 'dart:math' as math;

import 'package:taleweaver/src/core/layout/mat2d.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

void main() {
  group('coordinate transform', () {
    test('scales CSS px to PDF points at 0.75', () {
      expect(pxToPt, closeTo(0.75, 1e-10));
    });

    test("flips a point's y against the page height and scales", () {
      expect(pointYUp(40, 25, 100), (30.0, 56.25));
    });

    test('converts a top-left rect to a y-up PDF rect', () {
      expect(rectYUp(10, 20, 30, 40, 200), (7.5, 105.0, 22.5, 30.0));
    });

    test('builds a MediaBox from physical page px dims', () {
      expect(mediaBoxOf(816, 1056), (0.0, 0.0, 612.0, 792.0));
    });
  });

  group('matrixYUp (engine matrix → PDF cm)', () {
    const h = 100.0;

    /// Apply a PDF `cm` 6-tuple to a point.
    (double, double) applyPdf(
            (double, double, double, double, double, double) m,
            double x,
            double y) =>
        (m.$1 * x + m.$3 * y + m.$5, m.$2 * x + m.$4 * y + m.$6);

    void expectConjugates(Mat2D m) {
      final c = matrixYUp(m.a, m.b, m.c, m.d, m.e, m.f, h);
      for (final (ex, ey) in [(0.0, 0.0), (10.0, 20.0), (-7.0, 55.5)]) {
        // PDF(M(p)) == C(PDF(p)).
        final mp = applyMatrix(m, ex, ey);
        final expected = pointYUp(mp.x, mp.y, h);
        final (px, py) = pointYUp(ex, ey, h);
        final got = applyPdf(c, px, py);
        expect(got.$1, closeTo(expected.$1, 1e-9));
        expect(got.$2, closeTo(expected.$2, 1e-9));
      }
    }

    test('identity maps to the identity cm', () {
      expect(matrixYUp(1, 0, 0, 1, 0, 0, h), (1.0, -0.0, -0.0, 1.0, 0.0, 0.0));
    });

    test('an engine translate flips its y and scales to pt', () {
      // translate(10, 20) px → (7.5, -15) pt (down the page = lower PDF y).
      final c = matrixYUp(1, 0, 0, 1, 10, 20, h);
      expect(c.$5, 7.5);
      expect(c.$6, -15);
    });

    test('conjugates translate / scale / rotate / composed matrices', () {
      expectConjugates(translate(10, 20));
      expectConjugates(scale(2, 0.5));
      expectConjugates(rotate(math.pi / 6));
      expectConjugates(compose(
          translate(50, 30), compose(rotate(-0.4), translate(-50, -30))));
    });

    test('a clockwise (y-down) rotation stays clockwise on the page', () {
      // Engine rotate(+90°) about the origin sends +x to +y (down). In PDF
      // y-up that is −y: the cm's b component is −1.
      final c = matrixYUp(0, 1, -1, 0, 0, 0, h);
      expect(c.$1, 0);
      expect(c.$2, -1);
      expect(c.$3, 1);
      expect(c.$4, 0);
    });
  });
}
