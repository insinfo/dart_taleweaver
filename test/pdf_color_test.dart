// Port of packages/pdf/src/color.test.ts.
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

void main() {
  group('parseCssColor', () {
    test('parses 6-digit hex', () {
      expect(parseCssColor('#ff0000'), const Rgb(1, 0, 0));
    });
    test('parses 3-digit hex', () {
      expect(parseCssColor('#0f0'), const Rgb(0, 1, 0));
    });
    test('parses rgb()', () {
      expect(parseCssColor('rgb(0, 128, 255)'), const Rgb(0, 128 / 255, 1));
    });
    test('parses rgba() flattening alpha to opaque', () {
      expect(parseCssColor('rgba(255, 0, 0, 0.3)'), const Rgb(1, 0, 0));
    });
    test('parses common named colors', () {
      expect(parseCssColor('black'), const Rgb(0, 0, 0));
      expect(parseCssColor('white'), const Rgb(1, 1, 1));
    });
    test('returns null for transparent', () {
      expect(parseCssColor('transparent'), isNull);
    });
    test('falls back to black for an unrecognized value', () {
      expect(parseCssColor('not-a-color'), const Rgb(0, 0, 0));
    });
    test('falls back to black for a malformed 3-digit hex (no NaN channel)',
        () {
      expect(parseCssColor('#xyz'), const Rgb(0, 0, 0));
    });
    test('clamps out-of-range rgb() channels to [0,1]', () {
      expect(parseCssColor('rgb(300, -10, 0)'), const Rgb(1, 0, 0));
    });
  });
}
