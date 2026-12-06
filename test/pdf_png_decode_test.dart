// Port of packages/pdf/src/png-decode.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/png_decode.dart';
import 'package:test/test.dart';

import 'support/pdf_png_fixtures.dart';

Uint8List _b(List<int> v) => Uint8List.fromList(v);

/// Build a PNG from already-filtered rows (each row = [filterType,
/// ...filteredBytes]). For filter 0 (None) the filtered bytes equal the raw
/// bytes.
Uint8List pngFromFilteredRows({
  required int width,
  required int height,
  required int bitDepth,
  required int colorType,
  required List<List<int>> rows,
  List<int>? palette,
  List<int>? trns,
}) {
  final flat = <int>[for (final r in rows) ...r];
  return buildPng(
    width: width,
    height: height,
    bitDepth: bitDepth,
    colorType: colorType,
    scanlines: _b(flat),
    palette: palette != null ? _b(palette) : null,
    trns: trns != null ? _b(trns) : null,
  );
}

int _clamp8(int n) => n & 0xff;

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

void main() {
  group('decodePng — color types @ 8-bit', () {
    test('grayscale (colorType 0)', () {
      // 2x2, filter 0. raw = [10,20 / 30,40].
      final png = pngFromFilteredRows(
        width: 2,
        height: 2,
        bitDepth: 8,
        colorType: 0,
        rows: [
          [0, 10, 20],
          [0, 30, 40],
        ],
      );
      final dec = decodePng(png);
      expect(dec.width, 2);
      expect(dec.height, 2);
      expect(dec.colorSpace, isA<PngDeviceGray>());
      expect(dec.bitsPerComponent, 8);
      expect(dec.samples.toList(), [10, 20, 30, 40]);
      expect(dec.smask, isNull);
      expect(dec.colorKeyMask, isNull);
    });

    test('RGB (colorType 2)', () {
      final png = pngFromFilteredRows(
        width: 1,
        height: 2,
        bitDepth: 8,
        colorType: 2,
        rows: [
          [0, 10, 20, 30],
          [0, 40, 50, 60],
        ],
      );
      final dec = decodePng(png);
      expect(dec.colorSpace, isA<PngDeviceRGB>());
      expect(dec.samples.toList(), [10, 20, 30, 40, 50, 60]);
    });

    test('palette (colorType 3) → Indexed colorspace, index samples', () {
      final png = pngFromFilteredRows(
        width: 2,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        palette: [255, 0, 0, 0, 255, 0, 0, 0, 255], // 3 entries
        rows: [
          [0, 2, 0],
        ], // indices 2,0
      );
      final dec = decodePng(png);
      expect(dec.colorSpace, isA<PngIndexed>());
      final cs = dec.colorSpace as PngIndexed;
      expect(cs.hival, 2);
      expect(cs.palette.toList(), [255, 0, 0, 0, 255, 0, 0, 0, 255]);
      expect(dec.bitsPerComponent, 8);
      expect(dec.samples.toList(), [2, 0]);
      expect(dec.smask, isNull);
    });

    test(
        'grayscale+alpha (colorType 4) → DeviceGray samples + DeviceGray SMask',
        () {
      // 2x1: pixels (gray,alpha) = (10,200),(20,100)
      final png = pngFromFilteredRows(
        width: 2,
        height: 1,
        bitDepth: 8,
        colorType: 4,
        rows: [
          [0, 10, 200, 20, 100],
        ],
      );
      final dec = decodePng(png);
      expect(dec.colorSpace, isA<PngDeviceGray>());
      expect(dec.samples.toList(), [10, 20]);
      expect(dec.smask, isNotNull);
      expect(dec.smask?.width, 2);
      expect(dec.smask?.height, 1);
      expect(dec.smask!.samples.toList(), [200, 100]);
    });

    test('RGBA (colorType 6) → DeviceRGB samples + DeviceGray SMask', () {
      // 1x2: (r,g,b,a) = (10,20,30,40),(50,60,70,80)
      final png = pngFromFilteredRows(
        width: 1,
        height: 2,
        bitDepth: 8,
        colorType: 6,
        rows: [
          [0, 10, 20, 30, 40],
          [0, 50, 60, 70, 80],
        ],
      );
      final dec = decodePng(png);
      expect(dec.colorSpace, isA<PngDeviceRGB>());
      expect(dec.samples.toList(), [10, 20, 30, 50, 60, 70]);
      expect(dec.smask!.samples.toList(), [40, 80]);
    });
  });

  group('decodePng — the 5 scanline filters (raw recovered exactly)', () {
    // A 1-channel 8-bit (grayscale) image; bpp=1, rowBytes=width. Choose RAW
    // pixels, hand-encode each row with a filter, assert decode recovers RAW.
    test('None + Sub + Up recover the raw samples', () {
      const r0 = [10, 20, 40, 80]; // None
      const r1 = [15, 35, 70, 130]; // Sub
      const r2 = [200, 180, 30, 5]; // Up (over r1)
      final f0 = [0, ...r0];
      final f1 = <int>[1];
      for (var i = 0; i < 4; i++) {
        f1.add(_clamp8(r1[i] - (i > 0 ? r1[i - 1] : 0)));
      }
      final f2 = <int>[2];
      for (var i = 0; i < 4; i++) {
        f2.add(_clamp8(r2[i] - r1[i]));
      }
      final png = buildPng(
        width: 4,
        height: 3,
        bitDepth: 8,
        colorType: 0,
        scanlines: _b([...f0, ...f1, ...f2]),
      );
      expect(decodePng(png).samples.toList(), [...r0, ...r1, ...r2]);
    });

    test('first-row Average (b=0 boundary) recovers raw', () {
      // Average: filtered[i] = raw[i] - floor((left + up)/2); up=0 (first
      // row), left=0 for i=0.
      const raw = [50, 90, 130, 200];
      final filt = <int>[3];
      for (var i = 0; i < raw.length; i++) {
        final left = i > 0 ? raw[i - 1] : 0;
        filt.add(_clamp8(raw[i] - ((left + 0) >> 1)));
      }
      final png = buildPng(
          width: 4, height: 1, bitDepth: 8, colorType: 0, scanlines: _b(filt));
      expect(decodePng(png).samples.toList(), raw);
    });

    test('first-row Paeth (b=c=0 boundary) recovers raw', () {
      const raw = [50, 90, 130, 200];
      final filt = <int>[4];
      for (var i = 0; i < raw.length; i++) {
        final left = i > 0 ? raw[i - 1] : 0;
        filt.add(_clamp8(raw[i] - _paeth(left, 0, 0)));
      }
      final png = buildPng(
          width: 4, height: 1, bitDepth: 8, colorType: 0, scanlines: _b(filt));
      expect(decodePng(png).samples.toList(), raw);
    });

    test('multi-row Paeth (full a,b,c) recovers raw', () {
      const r0 = [10, 20, 40, 80];
      const r1 = [15, 35, 70, 130];
      final f0 = [0, ...r0];
      final f1 = <int>[4];
      for (var i = 0; i < 4; i++) {
        final a = i > 0 ? r1[i - 1] : 0;
        final b = r0[i];
        final c = i > 0 ? r0[i - 1] : 0;
        f1.add(_clamp8(r1[i] - _paeth(a, b, c)));
      }
      final png = buildPng(
          width: 4,
          height: 2,
          bitDepth: 8,
          colorType: 0,
          scanlines: _b([...f0, ...f1]));
      expect(decodePng(png).samples.toList(), [...r0, ...r1]);
    });

    test('multi-row Average (b != 0 — the `up` term) recovers raw', () {
      // Covers (a+b)>>1 with a REAL up value, so dropping/mis-rounding the
      // `b` term would fail here.
      const r0 = [10, 20, 40, 80];
      const r1 = [15, 35, 70, 130];
      final f0 = [0, ...r0]; // None
      final f1 = <int>[3]; // Average over r0
      for (var i = 0; i < 4; i++) {
        final a = i > 0 ? r1[i - 1] : 0;
        final b = r0[i];
        f1.add(_clamp8(r1[i] - ((a + b) >> 1)));
      }
      final png = buildPng(
          width: 4,
          height: 2,
          bitDepth: 8,
          colorType: 0,
          scanlines: _b([...f0, ...f1]));
      expect(decodePng(png).samples.toList(), [...r0, ...r1]);
    });

    test(
        'multi-channel (RGB, bpp=3) Sub + Paeth exercise the i>=bpp left-stride',
        () {
      // colorType 2 → bpp=3: the left predictor must reach back 3 bytes (not
      // 1), and a/c must be 0 for the FIRST pixel's 3 bytes.
      const r0 = [10, 20, 30, 40, 50, 60]; // 2 px RGB
      const r1 = [15, 25, 35, 45, 55, 65];
      const bpp = 3;
      final f0 = <int>[1]; // Sub
      for (var i = 0; i < 6; i++) {
        f0.add(_clamp8(r0[i] - (i >= bpp ? r0[i - bpp] : 0)));
      }
      final f1 = <int>[4]; // Paeth
      for (var i = 0; i < 6; i++) {
        final a = i >= bpp ? r1[i - bpp] : 0;
        final b = r0[i];
        final c = i >= bpp ? r0[i - bpp] : 0;
        f1.add(_clamp8(r1[i] - _paeth(a, b, c)));
      }
      final png = buildPng(
          width: 2,
          height: 2,
          bitDepth: 8,
          colorType: 2,
          scanlines: _b([...f0, ...f1]));
      expect(decodePng(png).samples.toList(), [...r0, ...r1]);
    });
  });

  group('decodePng — sub-byte depth + transparency edges', () {
    test(
        '4-bit grayscale embeds at native BitsPerComponent (samples = packed bytes)',
        () {
      // width=3 @ 4-bit → 12 bits → rowBytes=2 (one pad nibble). pixels
      // 1,2,3 → 0x12,0x30.
      final png = buildPng(
        width: 3,
        height: 1,
        bitDepth: 4,
        colorType: 0,
        scanlines: _b([0, 0x12, 0x30]),
      );
      final dec = decodePng(png);
      expect(dec.bitsPerComponent, 4);
      expect(dec.colorSpace, isA<PngDeviceGray>());
      // packed, row-padded — verbatim
      expect(dec.samples.toList(), [0x12, 0x30]);
    });

    test('8-bit grayscale tRNS → native-space color-key /Mask [g g]', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 0,
        trns: _b([0, 200]), // 2-byte gray; low byte = 200
        scanlines: _b([0, 123]),
      );
      final dec = decodePng(png);
      expect(dec.colorKeyMask, [200, 200]);
      expect(dec.smask, isNull);
    });

    test(
        '4-bit grayscale tRNS → /Mask value is the NATIVE-depth sample (not 8-bit-scaled)',
        () {
      final png = buildPng(
        width: 3,
        height: 1,
        bitDepth: 4,
        colorType: 0,
        trns: _b([0, 5]), // native gray index 5
        scanlines: _b([0, 0x12, 0x30]),
      );
      final dec = decodePng(png);
      expect(dec.colorKeyMask, [5, 5]); // native, NOT 5*17
    });

    test('8-bit RGB tRNS → /Mask [r r g g b b] from low bytes', () {
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 2,
        trns: _b([0, 10, 0, 20, 0, 30]),
        scanlines: _b([0, 1, 2, 3]),
      );
      expect(decodePng(png).colorKeyMask, [10, 10, 20, 20, 30, 30]);
    });

    test('palette + tRNS → 8-bit DeviceGray SMask from per-index alpha', () {
      final png = pngFromFilteredRows(
        width: 3,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        palette: [0, 0, 0, 50, 50, 50, 90, 90, 90],
        trns: [10, 20, 30], // alpha per palette entry
        rows: [
          [0, 0, 1, 2],
        ], // indices 0,1,2
      );
      final dec = decodePng(png);
      expect(dec.smask!.samples.toList(), [10, 20, 30]);
      expect(dec.smask?.width, 3);
    });

    test(
        'palette + tRNS SHORTER than PLTE → trailing indices default to opaque (255)',
        () {
      final png = pngFromFilteredRows(
        width: 4,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        palette: [0, 0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3], // 4 entries
        trns: [10, 20], // only 2 alphas; indices 2,3 → opaque
        rows: [
          [0, 0, 1, 2, 3],
        ],
      );
      expect(decodePng(png).smask!.samples.toList(), [10, 20, 255, 255]);
    });

    test(
        '4-bit palette + tRNS with width*bitDepth % 8 != 0 → per-row pad-bit skip in SMask',
        () {
      // width=3 @ 4-bit → rowBytes=2 (4 pad bits/row). Two rows of indices.
      // row0 packed: idx 0,1,2 → 0x01,0x20 ; row1 packed: idx 3,0,1 →
      // 0x30,0x10
      final png = buildPng(
        width: 3,
        height: 2,
        bitDepth: 4,
        colorType: 3,
        palette: _b([0, 0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3]),
        trns: _b([100, 110, 120, 130]), // alpha per index 0..3
        scanlines: _b([0, 0x01, 0x20, 0, 0x30, 0x10]),
      );
      final dec = decodePng(png);
      // Expected per-pixel alpha (no drift): row0 idx[0,1,2]→[100,110,120];
      // row1 idx[3,0,1]→[130,100,110]
      expect(dec.smask!.samples.toList(), [100, 110, 120, 130, 100, 110]);
      expect(dec.smask?.width, 3);
      expect(dec.smask?.height, 2);
    });
  });

  group('decodePng — length invariant', () {
    test(
        'throws when inflated length != height*(1+rowBytes) (over-run / under-run)',
        () {
      // Scanlines too long for the IHDR dims (1 extra byte).
      final tooLong = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 0,
        scanlines: _b([0, 5, 99]),
      );
      expect(
        () => decodePng(tooLong),
        throwsA(predicate((e) =>
            RegExp('length|scanline|invariant', caseSensitive: false)
                .hasMatch(e.toString()))),
      );
    });
  });
}
