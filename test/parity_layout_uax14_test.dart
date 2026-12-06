// Port of packages/core/src/layout/uax14/*.test.ts: break-opportunities,
// conformance (the vendored LineBreakTest.txt, read from referencias/),
// line-break-class.
//
// Not ported: line-break-table.test.ts (a TS codegen-drift guard over
// `scripts/gen-uax14-table.ts`; the Dart table has no generator script).
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/layout/uax14/index.dart';

const _dataDir =
    'referencias/taleweaver-main/packages/core/src/layout/uax14/data';

List<int> _breakIdx(String text) =>
    [for (final p in lineBreakOpportunities(text)) p.index]..sort();

List<int> _mandatoryIdx(String text) => [
      for (final p in lineBreakOpportunities(text))
        if (p.mandatory) p.index
    ]..sort();

/// Parse one LineBreakTest.txt line (`÷ 0023 × 0020 ÷ 0041 ÷ # …`).
(String, Set<int>)? _parseCase(String line) {
  final body = line.split('#').first.trim();
  if (body.isEmpty) return null;
  final toks = body.split(RegExp(r'\s+'));
  final text = StringBuffer();
  final breaks = <int>{};
  for (var t = 0; t < toks.length; t++) {
    final tok = toks[t];
    if (tok == '÷' || tok == '×') {
      if (t > 0 && tok == '÷') breaks.add(text.length);
      continue;
    }
    text.writeCharCode(int.parse(tok, radix: 16));
  }
  final s = text.toString();
  breaks
    ..remove(0)
    ..remove(s.length);
  return (s, breaks);
}

void main() {
  group('lineBreakOpportunities — headline behavior', () {
    test('CJK: break allowed between every ideograph (spaceless wrapping)', () {
      const text = '你好世界';
      expect(text.length, 4);
      expect(_breakIdx(text), [1, 2, 3]);
    });

    test('hyphen: soft break allowed after a hyphen-minus', () {
      expect(_breakIdx('well-known'), contains(5));
    });

    test('NBSP (U+00A0, class GL): NO break at the non-breaking space', () {
      const text = 'a b';
      expect(text.length, 3);
      expect(_breakIdx(text), isNot(contains(1)));
      expect(_breakIdx(text), isNot(contains(2)));
    });

    test('number: no break inside a numeric group (LB25 number tailoring)', () {
      expect(_breakIdx('123,456'), isEmpty);
    });

    test(
        'regional indicators: no break inside a flag pair, break between '
        'pairs', () {
      const text = '\u{1F1FA}\u{1F1F8}\u{1F1EC}\u{1F1E7}';
      expect(_breakIdx(text), [4]);
    });

    test('lone surrogate: decode advances by ONE code unit', () {
      expect(_breakIdx('\uD800 a'), [2]);
      expect(lineBreakOpportunities('\uD800'), isEmpty);
      expect(lineBreakOpportunities('\uDC00'), isEmpty);
    });

    test('mandatory breaks at LF, LS (U+2028), PS (U+2029)', () {
      expect(_mandatoryIdx('a\nb'), [2]);
      expect(_mandatoryIdx('a b'), [2]);
      expect(_mandatoryIdx('a b'), [2]);
    });

    test('no opportunity at offset 0 or at end of text', () {
      final idx = [for (final p in lineBreakOpportunities('ab cd')) p.index];
      expect(idx, isNot(contains(0)));
      expect(idx, isNot(contains(5)));
    });

    test('empty string yields no opportunities', () {
      expect(lineBreakOpportunities(''), isEmpty);
    });
  });

  group('uax14 public barrel', () {
    test('re-exports the classifier', () {
      expect(lineBreakClass(0x0041), LineBreakClass.al);
      expect([for (final p in lineBreakOpportunities('ab cd')) p.index], [3]);
      // UAX14_UNICODE_VERSION has no Dart counterpart (layout-owned).
      expect(File('lib/taleweaver_core.dart').readAsStringSync(),
          contains("export 'src/core/layout/uax14/index.dart';"));
    });
  });

  group('UAX #14 conformance (LineBreakTest.txt, Unicode 16.0.0)', () {
    final cases = File('$_dataDir/LineBreakTest.txt')
        .readAsLinesSync()
        .map(_parseCase)
        .whereType<(String, Set<int>)>()
        .toList();

    test('parses a non-trivial number of conformance cases', () {
      expect(cases.length, greaterThan(1000));
    });

    test('matches every LineBreakTest.txt case exactly', () {
      final failures = <String>[];
      for (final (text, expected) in cases) {
        final got = {for (final p in lineBreakOpportunities(text)) p.index};
        final same =
            got.length == expected.length && expected.every(got.contains);
        if (!same) {
          failures.add('text=${text.runes.map((c) => c.toRadixString(16))} '
              'expected=${expected.toList()..sort()} '
              'got=${got.toList()..sort()}');
          if (failures.length >= 20) break;
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  });

  group('lineBreakClass', () {
    test('classifies common code points', () {
      expect(lineBreakClass(0x0041), LineBreakClass.al);
      expect(lineBreakClass(0x0020), LineBreakClass.sp);
      expect(lineBreakClass(0x00A0), LineBreakClass.gl);
      expect(lineBreakClass(0x000A), LineBreakClass.lf);
      expect(lineBreakClass(0x000D), LineBreakClass.cr);
      expect(lineBreakClass(0x2028), LineBreakClass.bk);
      expect(lineBreakClass(0x002D), LineBreakClass.hy);
      expect(lineBreakClass(0x0030), LineBreakClass.nu);
      expect(lineBreakClass(0x4E00), LineBreakClass.id);
      expect(lineBreakClass(0x1F1E6), LineBreakClass.ri);
    });

    test('classifies an astral CJK Extension B code point as ID', () {
      expect(lineBreakClass(0x20000), LineBreakClass.id);
    });

    test('returns XX for an unassigned / out-of-range code point', () {
      expect(lineBreakClass(0x10FFFF), LineBreakClass.xx);
      expect(lineBreakClass(-1), LineBreakClass.xx);
      expect(lineBreakClass(0x110000), LineBreakClass.xx);
    });
  });

  group('isEastAsianWide', () {
    test('is true for East-Asian wide/fullwidth code points', () {
      expect(isEastAsianWide(0x4E00), isTrue);
      expect(isEastAsianWide(0x3008), isTrue);
      expect(isEastAsianWide(0xFF01), isTrue);
      expect(isEastAsianWide(0xFF61), isTrue);
    });
    test('is false for narrow / neutral code points', () {
      expect(isEastAsianWide(0x0041), isFalse);
      expect(isEastAsianWide(0x0028), isFalse);
      expect(isEastAsianWide(-1), isFalse);
    });
  });
}
