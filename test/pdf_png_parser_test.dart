// Port of packages/pdf/src/png-parser.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/image_errors.dart';
import 'package:taleweaver/src/pdf/png_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_png_fixtures.dart';

Matcher _throwsMatching(String pattern) => throwsA(predicate(
    (e) => RegExp(pattern, caseSensitive: false).hasMatch(e.toString())));

final Matcher _throwsMalformed = throwsA(isA<MalformedImageError>());

Uint8List _b(List<int> v) => Uint8List.fromList(v);

// A 2x1 8-bit RGB image: one row of 2 px. rowBytes = ceil(24*2/8) = 6.
// One row: filter byte 0 + 6 bytes.
final Uint8List rgb2x1 = buildPng(
  width: 2,
  height: 1,
  bitDepth: 8,
  colorType: 2,
  scanlines: _b([0, 10, 20, 30, 40, 50, 60]),
);

void main() {
  group('parsePng — IHDR + chunks', () {
    test('parses width/height/bitDepth/colorType + concatenated IDAT', () {
      final c = parsePng(rgb2x1);
      expect(c.width, 2);
      expect(c.height, 1);
      expect(c.bitDepth, 8);
      expect(c.colorType, 2);
      expect(c.interlace, 0);
      expect(c.palette, isNull);
      expect(c.trns, isNull);
      expect(c.idat.length, greaterThan(0));
    });

    test('collects PLTE + tRNS for a palette image', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        palette: _b([255, 0, 0, 0, 255, 0]), // 2 entries
        trns: _b([128]),
        scanlines: _b([0, 1]), // filter 0 + index byte (entry 1)
      );
      final c = parsePng(png);
      expect(c.colorType, 3);
      expect(c.palette, isNotNull);
      expect(c.palette!.toList(), [255, 0, 0, 0, 255, 0]);
      expect(c.trns!.toList(), [128]);
    });

    test(
        'concatenates the data of 2 consecutive IDAT chunks byte-for-byte into one stream',
        () {
      // Same scanlines as rgb2x1, but the zlib stream is split across 2 IDAT
      // chunks. The parser must reassemble the identical bytes.
      final single = parsePng(rgb2x1).idat;
      final split = parsePng(buildPng(
        width: 2,
        height: 1,
        bitDepth: 8,
        colorType: 2,
        scanlines: _b([0, 10, 20, 30, 40, 50, 60]),
        splitIdatInto: 2,
      )).idat;
      // the stream actually spanned 2 non-trivial chunks
      expect(single.length, greaterThan(8));
      expect(split.toList(), single.toList()); // byte-identical
    });
  });

  group('parsePng — loud rejects (MalformedImageError)', () {
    test('throws on a bad signature', () {
      final bad = Uint8List.fromList(rgb2x1);
      bad[1] = 0x00; // corrupt the signature
      expect(() => parsePng(bad), _throwsMalformed);
    });

    test('throws on 16-bit depth', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 16,
        colorType: 0,
        scanlines: _b([0, 0, 0]), // filter 0 + 2 bytes (16-bit gray)
      );
      expect(() => parsePng(png), _throwsMatching('16-bit'));
      expect(() => parsePng(png), _throwsMalformed);
    });

    test('throws on interlace=1 (Adam7)', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 0,
        interlace: 1,
        scanlines: _b([0, 0]),
      );
      expect(() => parsePng(png), _throwsMatching('interlac'));
      expect(() => parsePng(png), _throwsMalformed);
    });

    test('throws on tRNS present for colorType 6 (RGBA)', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 6,
        trns: _b([0, 0, 0, 0, 0, 0]),
        scanlines: _b([0, 0, 0, 0, 0]), // filter 0 + RGBA
      );
      expect(() => parsePng(png), _throwsMatching('tRNS'));
      expect(() => parsePng(png), _throwsMalformed);
    });

    test(
        'throws on a colorType/bitDepth combo not in the table (colorType 2 @ 4-bit)',
        () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 4,
        colorType: 2,
        scanlines: _b([0, 0, 0]),
      );
      expect(() => parsePng(png), _throwsMalformed);
    });

    test('throws on missing PLTE for colorType 3', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        scanlines: _b([0, 0]),
      );
      expect(() => parsePng(png), _throwsMatching('PLTE|palette'));
      expect(() => parsePng(png), _throwsMalformed);
    });

    test('throws on a chunk whose declared length runs past the end', () {
      // Inflate the IDAT chunk's length field (u32 BE at bytes 33..36) to a
      // value far larger than the buffer → the "runs past end" guard fires.
      final bad = Uint8List.fromList(rgb2x1);
      bad[34] = 0xff; // length becomes 0x00FF000F ≫ buffer size
      expect(() => parsePng(bad), _throwsMatching('past end|truncat'));
      expect(() => parsePng(bad), _throwsMalformed);
    });

    test(
        'throws when there is no IDAT data (exercises the `no IDAT data` guard)',
        () {
      // Corrupt the IDAT chunk TYPE to "aDAT" (a private ancillary chunk,
      // which the parser skips). IEND is still seen, so this hits the
      // `no IDAT data` guard. The IDAT type's 4 bytes start at offset 37.
      final bad = Uint8List.fromList(rgb2x1);
      bad[37] = 0x61; // 'I' (0x49) → 'a' (0x61)
      expect(() => parsePng(bad), _throwsMatching('IDAT'));
      expect(() => parsePng(bad), _throwsMalformed);
    });
  });
}
