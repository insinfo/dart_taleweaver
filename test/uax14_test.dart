import 'package:test/test.dart';
import 'package:taleweaver/src/core/layout/uax14/break_opportunities.dart';
import 'package:taleweaver/src/core/layout/uax14/line_break_class.dart';

void main() {
  test('line break classes cover mandatory, whitespace and CJK basics', () {
    expect(lineBreakClass(0x0a), LineBreakClass.lf);
    expect(lineBreakClass(0x20), LineBreakClass.sp);
    expect(lineBreakClass(0x4e00), LineBreakClass.id);
  });

  test('line break opportunities use UTF-16 offsets and mandatory markers', () {
    final points = lineBreakOpportunities('a b\nc');
    expect(points.map((point) => [point.index, point.mandatory]), [
      [2, false],
      [4, true],
    ]);
  });

  test('UAX14 auxiliary East Asian and quotation sets match Unicode data', () {
    expect(isEastAsianWide(0x4E00), isTrue);
    expect(isEastAsianWide(0x3008), isTrue);
    expect(isEastAsianWide(0x0028), isFalse);
    expect(isPiQu(0x2018), isTrue);
    expect(isPfQu(0x2019), isTrue);
    expect(isEastAsianWide(-1), isFalse);
  });

  List<int> idx(String t, {bool cjBreakable = false}) =>
      lineBreakOpportunities(t, cjBreakable: cjBreakable)
          .map((p) => p.index)
          .toList()
        ..sort();
  List<int> mand(String t) => lineBreakOpportunities(t)
      .where((p) => p.mandatory)
      .map((p) => p.index)
      .toList()
    ..sort();

  test('headline behaviours (ported)', () {
    expect(idx('你好世界'), [1, 2, 3]);
    expect(idx('well-known'), contains(5));
    expect(idx('a\u00a0b'), isEmpty);
    expect(idx('123,456'), isEmpty);
    expect(idx('\u{1F1FA}\u{1F1F8}\u{1F1EC}\u{1F1E7}'), [4]);
    expect(idx('\uD800 a'), [2]);
    expect(lineBreakOpportunities('\uD800'), isEmpty);
    expect(lineBreakOpportunities('\uDC00'), isEmpty);
    expect(mand('a\nb'), [2]);
    expect(mand('a\u2028b'), [2]);
    expect(mand('a\u2029b'), [2]);
    expect(idx('ab cd'), [3]);
    expect(lineBreakOpportunities(''), isEmpty);
  });

  test('LB1 cjBreakable tailoring for small kana (CJ)', () {
    // U+3041 HIRAGANA LETTER SMALL A has class CJ.
    expect(idx('あぁ', cjBreakable: false), isEmpty);
    expect(idx('あぁ', cjBreakable: true), [1]);
  });

  test('LB rules: CR LF, ZW, ZWJ, WJ, GL, SP look-through', () {
    expect(mand('a\r\nb'), [3]);
    expect(mand('a\rb'), [2]);
    expect(idx('(  a'), isEmpty); // LB14 OP SP* ×
    expect(idx('a\u200Bb'), [2]); // LB8 ZW SP* ÷
    expect(idx('a\u200B  b'), [4]); // LB8 ZW SP* ÷
    expect(idx('a\u200Db'), isEmpty); // LB8a ZWJ ×
    expect(idx('a\u2060b'), isEmpty); // LB11 × WJ ×
    expect(idx('a\u0301b'), isEmpty); // LB9 base + CM
    expect(idx('a\u00A0b'), isEmpty); // LB12/LB12a GL
  });

  test('LB15a/LB15b/LB15c/LB15d quotes and decimal mark', () {
    // LB15c: SP ÷ IS NU (e.g. "subtract .5")
    expect(idx('a .5'), [2]);
    // LB15d: × IS otherwise
    expect(idx('a .b'), isEmpty);
    // LB15a: initial quote Pi at start of text
    expect(idx('\u2018 a'), isEmpty);
    // LB15b: final quote Pf at end of text
    expect(idx('a\u2019'), isEmpty);
  });

  test('LB20a word-initial hyphen and U+2010', () {
    expect(idx('-abc'), isEmpty);
    expect(idx('a -abc'), [2]); // break after space, NOT after leading hyphen
    expect(idx('\u2010abc'), isEmpty);
    expect(idx('foo\u2010bar'), [4]);
  });

  test('LB25 numbers, currency, percentages and LB30 EA brackets', () {
    expect(idx(r'$100'), isEmpty);
    expect(idx('100%'), isEmpty);
    expect(idx(r'$(100)'), isEmpty);
    expect(idx('1,234.56%'), isEmpty);
    // LB30: non-EA OP doesn't break after AL, EA OP does
    expect(idx('a(b'), isEmpty);
    expect(idx('a（b'), [1]);
  });

  test('LB30a RI parity and LB30b emoji modifier', () {
    expect(idx('a\u{1F1FA}\u{1F1F8}\u{1F1EC}'), [1, 5]);
    // U+1F44D (EB) + U+1F3FD (EM)
    expect(idx('\u{1F44D}\u{1F3FD}'), isEmpty);
  });
}
