// Port of packages/pdf/src/subset-glyf.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/subset_glyf.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

/// Build a glyf-flavoured sfnt carrying [glyphs] (index = GID) + matching loca.
Uint8List _sfntWithGlyphs(List<Uint8List> glyphs, bool longLoca) {
  final gl = buildGlyfAndLoca(glyphs, longLoca);
  return buildTestSfnt(BuildTestSfntOpts(
    unitsPerEm: 1000,
    numGlyphs: glyphs.length,
    hMetrics: const [HMetric(advanceWidth: 500, lsb: 0)],
    numberOfHMetrics: 1,
    ascender: 800,
    descender: -200,
    xMin: 0,
    yMin: -200,
    xMax: 500,
    yMax: 800,
    macStyle: 0,
    indexToLocFormat: longLoca ? 1 : 0,
    extraTables: [
      SfntTable(tag: 'loca', body: gl.loca),
      SfntTable(tag: 'glyf', body: gl.glyf),
    ],
  ));
}

int Function(int) _locaOff(Uint8List sfnt, ParsedFont parsed) {
  final loca = parsed.tables['loca']!;
  final view = ByteData.sublistView(sfnt);
  final long = parsed.indexToLocFormat == 1;
  return (int i) => long
      ? view.getUint32(loca.offset + i * 4)
      : view.getUint16(loca.offset + i * 2) * 2;
}

/// Per-GID glyph byte length from a subset sfnt's loca (0 = zeroed outline).
List<int> _glyphLengths(Uint8List sfnt) {
  final parsed = parseSfnt(sfnt);
  final off = _locaOff(sfnt, parsed);
  return [for (var i = 0; i < parsed.numGlyphs; i++) off(i + 1) - off(i)];
}

/// A single GID's glyph bytes from a sfnt's glyf table via its loca extent.
List<int> _glyphBytes(Uint8List sfnt, int gid) {
  final parsed = parseSfnt(sfnt);
  final glyf = parsed.tables['glyf']!;
  final off = _locaOff(sfnt, parsed);
  return sfnt.sublist(glyf.offset + off(gid), glyf.offset + off(gid + 1));
}

Uint8List _subset(Uint8List sfnt, Set<int> used) {
  final parsed = parseSfnt(sfnt);
  return subsetGlyf(
      sfnt, parsed.tables, parsed.indexToLocFormat, parsed.numGlyphs, used);
}

Matcher _throwsMatching(RegExp p) => throwsA(
    predicate((Object? e) => p.hasMatch(e.toString()), 'error /${p.pattern}/'));

void main() {
  group('subsetGlyf', () {
    test('keeps used glyph outlines and zeroes unused ones (short loca)', () {
      final glyphs = List.generate(4, (_) => buildSimpleGlyph());
      final sfnt = _sfntWithGlyphs(glyphs, false);
      final out = _subset(sfnt, {1, 2});
      final lens = _glyphLengths(out);
      expect(lens[0], 0);
      expect(lens[1], greaterThan(0));
      expect(lens[2], greaterThan(0));
      expect(lens[3], 0);
      expect(parseSfnt(out).numGlyphs, 4);
      expect(out.length, lessThan(sfnt.length));
      expect(_glyphBytes(out, 1), _glyphBytes(sfnt, 1));
      expect(_glyphBytes(out, 2), _glyphBytes(sfnt, 2));
    });

    for (final longLoca in [false, true]) {
      test(
          'composite closure (one level) keeps a referenced component (longLoca=$longLoca)',
          () {
        final glyphs = [
          buildSimpleGlyph(),
          buildSimpleGlyph(),
          buildCompositeGlyph(5),
          buildSimpleGlyph(),
          buildSimpleGlyph(),
          buildSimpleGlyph(),
        ];
        final out = _subset(_sfntWithGlyphs(glyphs, longLoca), {2});
        final lens = _glyphLengths(out);
        expect(lens[2], greaterThan(0));
        expect(lens[5], greaterThan(0));
        expect(lens[1], 0);
      });
    }

    test('composite closure (transitive depth-2): A→B→C all kept', () {
      final glyphs = [
        buildSimpleGlyph(),
        buildCompositeGlyph(2),
        buildCompositeGlyph(3),
        buildSimpleGlyph(),
      ];
      final out = _subset(_sfntWithGlyphs(glyphs, false), {1});
      final lens = _glyphLengths(out);
      expect(lens[1], greaterThan(0));
      expect(lens[2], greaterThan(0));
      expect(lens[3], greaterThan(0));
    });

    test('throws on a glyf-format sfnt missing loca/glyf', () {
      final sfnt = buildTestSfnt(const BuildTestSfntOpts(
        unitsPerEm: 1000,
        numGlyphs: 2,
        hMetrics: [HMetric(advanceWidth: 500, lsb: 0)],
        numberOfHMetrics: 1,
        ascender: 800,
        descender: -200,
        xMin: 0,
        yMin: 0,
        xMax: 500,
        yMax: 800,
        macStyle: 0,
      ));
      expect(() => _subset(sfnt, {0}), _throwsMatching(RegExp('loca|glyf')));
    });

    test(
        'throws on a malformed composite whose component record overruns its loca extent',
        () {
      final glyphs = [buildSimpleGlyph(), buildTruncatedComposite(0)];
      final sfnt = _sfntWithGlyphs(glyphs, false);
      expect(() => _subset(sfnt, {1}), _throwsMatching(RegExp('overruns')));
    });

    test('long-loca path round-trips and zeroes unused outlines', () {
      final glyphs = List.generate(3, (_) => buildSimpleGlyph());
      final sfnt = _sfntWithGlyphs(glyphs, true);
      expect(parseSfnt(sfnt).indexToLocFormat, 1);
      final lens = _glyphLengths(_subset(sfnt, {1}));
      expect(lens[1], greaterThan(0));
      expect(lens[0], 0);
      expect(lens[2], 0);
    });
  });
}
