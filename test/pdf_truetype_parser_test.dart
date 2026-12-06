// Port of packages/pdf/src/truetype-parser.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

const _baseOpts = BuildTestSfntOpts(
  unitsPerEm: 1000,
  numGlyphs: 5,
  hMetrics: [
    HMetric(advanceWidth: 600, lsb: 50),
    HMetric(advanceWidth: 1200, lsb: 0),
  ],
  numberOfHMetrics: 2,
  ascender: 800,
  descender: -200,
  xMin: -50,
  yMin: -200,
  xMax: 1000,
  yMax: 900,
  macStyle: 0,
);

Matcher _throwsMatching(Pattern p) =>
    throwsA(predicate((Object? e) => e.toString().contains(p), 'error /$p/'));

ParsedFont _withTable(String tag, Uint8List body,
        [BuildTestSfntOpts opts = _baseOpts]) =>
    parseSfnt(buildTestSfnt(
        opts.copyWith(extraTables: [SfntTable(tag: tag, body: body)])));

void main() {
  group('parseSfnt — core (head/hhea/maxp/hmtx)', () {
    test('parses head/maxp scalars and exposes the head bbox', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.unitsPerEm, 1000);
      expect(font.numGlyphs, 5);
      expect(font.bbox, [-50, -200, 1000, 900]);
      expect(font.macStyle, 0);
      expect(font.indexToLocFormat, 0);
    });

    test('reads the hhea ascender/descender', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.ascender, 800);
      expect(font.descender, -200);
    });

    test('reads explicit hmtx advances', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.advanceOf(0), 600);
      expect(font.advanceOf(1), 1200);
    });

    test('applies the hmtx tail-repeat rule for gid >= numberOfHMetrics', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.advanceOf(4), 1200);
    });

    test('exposes the raw bytes and the table directory for later tasks', () {
      final bytes = buildTestSfnt(_baseOpts);
      final font = parseSfnt(bytes);
      expect(identical(font.bytes, bytes), isTrue);
      expect(font.tables.containsKey('head'), isTrue);
      expect(font.tables.containsKey('hmtx'), isTrue);
      expect(font.tables['head']?.length, 54);
    });

    test('throws when an OTTO (OpenType-CFF) font is missing the `CFF ` table',
        () {
      final otto = buildTestSfnt(_baseOpts.copyWith(sfntVersion: 0x4f54544f));
      expect(() => parseSfnt(otto), _throwsMatching('CFF'));
    });

    test('throws MalformedFontError on an unknown sfnt version', () {
      final bad = buildTestSfnt(_baseOpts.copyWith(sfntVersion: 0xdeadbeef));
      expect(() => parseSfnt(bad), throwsA(isA<MalformedFontError>()));
    });

    test('throws MalformedFontError on a truncated font buffer', () {
      final bytes = buildTestSfnt(_baseOpts);
      expect(
        () => parseSfnt(Uint8List.sublistView(bytes, 0, 30)),
        throwsA(isA<MalformedFontError>()),
      );
    });

    test('throws MalformedFontError when numberOfHMetrics is 0', () {
      expect(
        () => parseSfnt(buildTestSfnt(
            _baseOpts.copyWith(numberOfHMetrics: 0, hMetrics: const []))),
        throwsA(isA<MalformedFontError>()),
      );
    });
  });

  group('parseSfnt — cmap lookup', () {
    test('(a) resolves a format-4 (3,1) subtable via the idDelta path', () {
      final sub = buildCmapFormat4(const [
        Fmt4Segment(
            startCode: 0x41, endCode: 0x5a, idDelta: -29, idRangeOffset: 0),
        Fmt4Segment(
            startCode: 0xffff, endCode: 0xffff, idDelta: 1, idRangeOffset: 0),
      ]);
      final cmap = buildCmapTable(
          [CmapEncoding(platformID: 3, encodingID: 1, subtable: sub)]);
      final font = _withTable('cmap', cmap);
      expect(font.cmapLookup(0x41), 36);
      expect(font.cmapLookup(0x5a), 61);
      expect(font.cmapLookup(0x20), 0);
    });

    test(
        '(a2) resolves a format-4 segment via the idRangeOffset!=0 glyphIdArray path',
        () {
      const segments = [
        Fmt4Segment(
            startCode: 0x41, endCode: 0x5a, idDelta: -29, idRangeOffset: 0),
        Fmt4Segment(
            startCode: 0x61, endCode: 0x63, idDelta: 0, idRangeOffset: 4),
        Fmt4Segment(
            startCode: 0xffff, endCode: 0xffff, idDelta: 1, idRangeOffset: 0),
      ];
      final sub = buildCmapFormat4(segments, [68, 69, 0]);
      final cmap = buildCmapTable(
          [CmapEncoding(platformID: 3, encodingID: 1, subtable: sub)]);
      final font = _withTable('cmap', cmap);
      expect(font.cmapLookup(0x61), 68);
      expect(font.cmapLookup(0x62), 69);
      expect(font.cmapLookup(0x63), 0);
      expect(font.cmapLookup(0x41), 36);
    });

    test('(b) resolves an astral codepoint via a format-12 (3,10) subtable',
        () {
      final sub = buildCmapFormat12(const [
        Fmt12Group(
            startCharCode: 0x1f600, endCharCode: 0x1f600, startGlyphID: 200),
      ]);
      final cmap = buildCmapTable(
          [CmapEncoding(platformID: 3, encodingID: 10, subtable: sub)]);
      final font = _withTable('cmap', cmap);
      expect(font.cmapLookup(0x1f600), 200);
      expect(font.cmapLookup(0x1f601), 0);
    });

    test(
        '(b2) prefers the (3,10) format-12 subtable over a (3,1) format-4 subtable',
        () {
      final fmt4 = buildCmapFormat4(const [
        Fmt4Segment(
            startCode: 0x41, endCode: 0x41, idDelta: -29, idRangeOffset: 0),
        Fmt4Segment(
            startCode: 0xffff, endCode: 0xffff, idDelta: 1, idRangeOffset: 0),
      ]);
      final fmt12 = buildCmapFormat12(const [
        Fmt12Group(startCharCode: 0x41, endCharCode: 0x41, startGlyphID: 999),
      ]);
      final cmap = buildCmapTable([
        CmapEncoding(platformID: 3, encodingID: 1, subtable: fmt4),
        CmapEncoding(platformID: 3, encodingID: 10, subtable: fmt12),
      ]);
      final font = _withTable('cmap', cmap);
      expect(font.cmapLookup(0x41), 999);
    });

    test('(c) cmapLookup throws on an unsupported subtable format (e.g. 6)',
        () {
      final fmt6 = Uint8List(10);
      ByteData.sublistView(fmt6).setUint16(0, 6);
      final cmap = buildCmapTable(
          [CmapEncoding(platformID: 3, encodingID: 1, subtable: fmt6)]);
      final font = _withTable('cmap', cmap);
      expect(() => font.cmapLookup(0x41),
          _throwsMatching('cmap format 6 not supported'));
    });

    test(
        "(d) throws MalformedFontError when a subtable's arrays run past the buffer",
        () {
      final sub = buildCmapFormat4(const [
        Fmt4Segment(
            startCode: 0x41, endCode: 0x41, idDelta: -29, idRangeOffset: 0),
        Fmt4Segment(
            startCode: 0xffff, endCode: 0xffff, idDelta: 1, idRangeOffset: 0),
      ]);
      ByteData.sublistView(sub).setUint16(6, 0xfffe);
      final cmap = buildCmapTable(
          [CmapEncoding(platformID: 3, encodingID: 1, subtable: sub)]);
      final font = _withTable('cmap', cmap);
      expect(() => font.cmapLookup(0x41), throwsA(isA<MalformedFontError>()));
    });
  });

  group('parseSfnt — FontDescriptor derivation', () {
    test(
        'scales the head bbox into 1000-em space (round(u * 1000 / unitsPerEm))',
        () {
      final font = parseSfnt(buildTestSfnt(_baseOpts.copyWith(
        unitsPerEm: 2048,
        xMin: -100,
        yMin: -512,
        xMax: 2000,
        yMax: 1800,
      )));
      expect(font.descriptor.fontBBox[0], -49);
      expect(font.descriptor.fontBBox[2], 977);
      expect(font.descriptor.fontBBox[1], -250);
      expect(font.descriptor.fontBBox[3], 879);
    });

    test('uses OS/2 sCapHeight (scaled) for capHeight when version >= 2', () {
      final os2 = buildOs2(const Os2Opts(version: 3, sCapHeight: 1400));
      final font =
          _withTable('OS/2', os2, _baseOpts.copyWith(unitsPerEm: 2048));
      expect(font.descriptor.capHeight, 684);
    });

    test(
        'falls back capHeight to ascent when OS/2 version < 2 (no sCapHeight field)',
        () {
      final os2 = buildOs2(const Os2Opts(version: 1));
      final font = _withTable('OS/2', os2, _baseOpts.copyWith(ascender: 800));
      expect(font.descriptor.capHeight, 800);
      expect(font.descriptor.capHeight, font.descriptor.ascent);
    });

    test(
        'honors USE_TYPO_METRICS (fsSelection 0x80) on a version-4 OS/2 → uses sTypoAscender',
        () {
      final os2 = buildOs2(const Os2Opts(
        version: 4,
        fsSelection: 0x80,
        sTypoAscender: 750,
        sTypoDescender: -250,
      ));
      final font = _withTable(
          'OS/2', os2, _baseOpts.copyWith(ascender: 800, descender: -200));
      expect(font.descriptor.ascent, 750);
      expect(font.descriptor.descent, -250);
    });

    test(
        'ignores typo metrics when USE_TYPO_METRICS is clear → uses hhea ascender/descender',
        () {
      final os2 = buildOs2(const Os2Opts(
        version: 4,
        fsSelection: 0,
        sTypoAscender: 750,
        sTypoDescender: -250,
      ));
      final font = _withTable(
          'OS/2', os2, _baseOpts.copyWith(ascender: 800, descender: -200));
      expect(font.descriptor.ascent, 800);
      expect(font.descriptor.descent, -200);
    });

    test('honors USE_TYPO_METRICS on version 2 (guard is >= 2, NOT >= 4)', () {
      final os2 = buildOs2(const Os2Opts(
        version: 2,
        fsSelection: 0x80,
        sTypoAscender: 760,
        sTypoDescender: -240,
      ));
      final font = _withTable(
          'OS/2', os2, _baseOpts.copyWith(ascender: 800, descender: -200));
      expect(font.descriptor.ascent, 760);
      expect(font.descriptor.descent, -240);
    });

    test('honors USE_TYPO_METRICS on version 3 (guard is >= 2, NOT >= 4)', () {
      final os2 = buildOs2(const Os2Opts(
        version: 3,
        fsSelection: 0x80,
        sTypoAscender: 770,
        sTypoDescender: -230,
      ));
      final font = _withTable(
          'OS/2', os2, _baseOpts.copyWith(ascender: 800, descender: -200));
      expect(font.descriptor.ascent, 770);
      expect(font.descriptor.descent, -230);
    });

    test(
        'falls back to hhea metrics when USE_TYPO_METRICS is set but OS/2 version < 2',
        () {
      final os2 = buildOs2(const Os2Opts(
        version: 1,
        fsSelection: 0x80,
        sTypoAscender: 750,
        sTypoDescender: -250,
      ));
      final font = _withTable(
          'OS/2', os2, _baseOpts.copyWith(ascender: 800, descender: -200));
      expect(font.descriptor.ascent, 800);
      expect(font.descriptor.descent, -200);
    });

    test('sets the FixedPitch flag (0x1) when post.isFixedPitch != 0', () {
      final font =
          _withTable('post', buildPost(const PostOpts(isFixedPitch: 1)));
      expect(font.descriptor.flags & 0x1, 0x1);
    });

    test('sets the ForceBold flag (0x40000) when usWeightClass >= 700', () {
      final font = _withTable(
          'OS/2', buildOs2(const Os2Opts(version: 4, usWeightClass: 700)));
      expect(font.descriptor.flags & 0x40000, 0x40000);
    });

    test('always sets the Nonsymbolic flag (0x20)', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.descriptor.flags & 0x20, 0x20);
    });

    test(
        'sets the Italic flag (0x40) when head.macStyle italic bit (0x2) is set',
        () {
      final font = parseSfnt(buildTestSfnt(_baseOpts.copyWith(macStyle: 0x2)));
      expect(font.descriptor.flags & 0x40, 0x40);
    });

    test('reads italicAngle from post (Fixed16.16 degrees)', () {
      final font =
          _withTable('post', buildPost(const PostOpts(italicAngle: -12)));
      expect(font.descriptor.italicAngle, -12);
    });

    test('defaults italicAngle to 0 when post is absent', () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.descriptor.italicAngle, 0);
    });

    test(
        'decodes the PostScript name (nameID 6) from a platform (3,1) UTF-16BE record',
        () {
      final name = buildName([
        NameRecord(
          platformID: 3,
          encodingID: 1,
          languageID: 0x409,
          nameID: 6,
          bytes: utf16be('TestFont'),
        ),
      ]);
      expect(_withTable('name', name).descriptor.fontName, 'TestFont');
    });

    test(
        'falls back to a platform (1,0) ASCII nameID-6 record when no (3,1) record exists',
        () {
      final name = buildName([
        NameRecord(
          platformID: 1,
          encodingID: 0,
          languageID: 0,
          nameID: 6,
          bytes: ascii('MacName'),
        ),
      ]);
      expect(_withTable('name', name).descriptor.fontName, 'MacName');
    });

    test('prefers the (3,1) UTF-16BE nameID-6 record over a (1,0) ASCII one',
        () {
      final name = buildName([
        NameRecord(
          platformID: 1,
          encodingID: 0,
          languageID: 0,
          nameID: 6,
          bytes: ascii('MacName'),
        ),
        NameRecord(
          platformID: 3,
          encodingID: 1,
          languageID: 0x409,
          nameID: 6,
          bytes: utf16be('WinName'),
        ),
      ]);
      expect(_withTable('name', name).descriptor.fontName, 'WinName');
    });

    test(
        'synthesizes a stable fallback fontName when no name table / nameID 6 exists',
        () {
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      expect(font.descriptor.fontName, matches(RegExp(r'^Font-')));
    });

    test(
        'produces a descriptor structurally assignable to CompositeFontDescriptor',
        () {
      // Dart: the composite-font writer consumes FontDescriptor directly, so
      // the "assignability" is the static type itself.
      final font = parseSfnt(buildTestSfnt(_baseOpts));
      final FontDescriptor cfd = font.descriptor;
      expect(cfd.fontName, font.descriptor.fontName);
      expect(cfd.fontBBox, font.descriptor.fontBBox);
    });

    test('derives a positive stemV approximation from usWeightClass', () {
      final font = _withTable(
          'OS/2', buildOs2(const Os2Opts(version: 4, usWeightClass: 700)));
      expect(font.descriptor.stemV, 125);
      expect(font.descriptor.stemV, greaterThanOrEqualTo(0));
    });
  });

  group('parseSfnt — OpenType-CFF', () {
    test("parses an OTTO font to glyphFormat 'cff' with non-CID-keyed CffInfo",
        () {
      final p = parseSfnt(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: false)));
      expect(p.glyphFormat, 'cff');
      expect(p.cff?.isCidKeyed, isFalse);
      expect(p.numGlyphs, 3);
      expect(p.descriptor.fontName.length, greaterThan(0));
    });

    test('parses a CID-keyed OTTO font: gidToCid + ros present', () {
      final p = parseSfnt(buildTestOtf(
          const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: true, cidBase: 5)));
      expect(p.cff?.isCidKeyed, isTrue);
      expect(p.cff?.gidToCid?[1], 5);
      expect(p.cff?.ros?.ordering, 'Identity');
    });

    test("a glyf font still parses to glyphFormat 'glyf' with no cff", () {
      final p = parseSfnt(buildTestSfnt(_baseOpts));
      expect(p.glyphFormat, 'glyf');
      expect(p.cff, isNull);
    });

    test('an OTTO font missing the `CFF ` table throws', () {
      expect(
        () => parseSfnt(
            buildTestSfnt(_baseOpts.copyWith(sfntVersion: 0x4f54544f))),
        _throwsMatching('CFF'),
      );
    });
  });
}
