// Port of packages/pdf/src/subset-font.test.ts.
import 'package:taleweaver/src/pdf/cff_parser.dart';
import 'package:taleweaver/src/pdf/subset_font.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

void main() {
  group('subsetTag', () {
    test('is a deterministic 6-uppercase-letter tag for a given used-GID set',
        () {
      final a = subsetTag({0, 1, 5});
      final b = subsetTag({5, 1, 0});
      expect(a, b);
      expect(a, matches(RegExp(r'^[A-Z]{6}$')));
    });

    test('differs for different used-GID sets (very likely)', () {
      expect(subsetTag({0, 1}), isNot(subsetTag({0, 2})));
    });
  });

  group('subsetFont', () {
    test('dispatches CFF fonts to subsetCff (rebuilt CFF re-parses, smaller)',
        () {
      final otf =
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 4, cidKeyed: false));
      final parsed = parseSfnt(otf);
      final out = subsetFont(parsed, {0, 1});
      final info = parseCff(out, 0, out.length, 4);
      expect(info.isCidKeyed, isFalse);
      expect(out.length, lessThan(parsed.cff!.programBytes.length));
    });

    test(
        'dispatches glyf fonts to subsetGlyf (rebuilt sfnt re-parses, numbering preserved)',
        () {
      final gl = buildGlyfAndLoca(
          [buildSimpleGlyph(), buildSimpleGlyph(), buildSimpleGlyph()], false);
      final parsed = parseSfnt(buildTestSfnt(BuildTestSfntOpts(
        unitsPerEm: 1000,
        numGlyphs: 3,
        hMetrics: const [HMetric(advanceWidth: 500, lsb: 0)],
        numberOfHMetrics: 1,
        ascender: 800,
        descender: -200,
        xMin: 0,
        yMin: -200,
        xMax: 500,
        yMax: 800,
        macStyle: 0,
        indexToLocFormat: 0,
        extraTables: [
          SfntTable(tag: 'loca', body: gl.loca),
          SfntTable(tag: 'glyf', body: gl.glyf),
        ],
      )));
      final out = subsetFont(parsed, {1});
      expect(parseSfnt(out).numGlyphs, 3);
    });
  });
}
