// Port of packages/pdf/src/jpeg-parser.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/image_errors.dart';
import 'package:taleweaver/src/pdf/jpeg_parser.dart';
import 'package:test/test.dart';

Matcher _throwsMatching(String pattern) => throwsA(predicate(
    (e) => RegExp(pattern, caseSensitive: false).hasMatch(e.toString())));

final Matcher _throwsMalformed = throwsA(isA<MalformedImageError>());

Uint8List _b(List<int> v) => Uint8List.fromList(v);

// Hand-built minimal JPEG headers (SOI + [APP14] + SOFn + EOI). DCTDecode is
// a VERBATIM passthrough — the package never decodes pixels — so a
// structurally valid header is sufficient to exercise parse + colorspace +
// every loud-failure path.
final Uint8List gray1x1 = _b([
  0xff, 0xd8, // SOI
  // SOF0: 8-bit 1x1 1-comp
  0xff, 0xc0, 0x00, 0x0b, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11,
  0x00, //
  0xff, 0xd9, // EOI
]);
final Uint8List rgb3x2 = _b([
  0xff, 0xd8, //
  0xff, 0xc0, 0x00, 0x11, 0x08, 0x00, 0x02, 0x00, 0x03, 0x03, //
  // SOF0: 8-bit h=2 w=3 3-comp
  0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, //
  0xff, 0xd9,
]);
final Uint8List cmykAdobe1x1 = _b([
  0xff, 0xd8, //
  // APP14 "Adobe" transform=2
  0xff, 0xee, 0x00, 0x0e, 0x41, 0x64, 0x6f, 0x62, 0x65, 0x00, 0x64, 0x00,
  0x00, 0x00, 0x00, 0x02, //
  0xff, 0xc0, 0x00, 0x12, 0x08, 0x00, 0x01, 0x00, 0x01, 0x04, //
  // SOF0: 8-bit 1x1 4-comp
  0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, 0x04, 0x11, 0x01, //
  0xff, 0xd9,
]);

Map<String, Object> _info(JpegImageInfo i) => {
      'width': i.width,
      'height': i.height,
      'bitsPerComponent': i.bitsPerComponent,
      'colorSpace': i.colorSpace,
      'invertCmyk': i.invertCmyk,
    };

void main() {
  group('parseJpeg — colorspace + dims', () {
    test('1-component → DeviceGray', () {
      expect(_info(parseJpeg(gray1x1)), {
        'width': 1,
        'height': 1,
        'bitsPerComponent': 8,
        'colorSpace': 'DeviceGray',
        'invertCmyk': false,
      });
    });
    test(
        '3-component → DeviceRGB (DCTDecode does YCbCr→RGB internally), dims w=3 h=2',
        () {
      expect(_info(parseJpeg(rgb3x2)), {
        'width': 3,
        'height': 2,
        'bitsPerComponent': 8,
        'colorSpace': 'DeviceRGB',
        'invertCmyk': false,
      });
    });
    test(
        '4-component with Adobe APP14 → DeviceCMYK + invertCmyk (needs /Decode)',
        () {
      expect(_info(parseJpeg(cmykAdobe1x1)), {
        'width': 1,
        'height': 1,
        'bitsPerComponent': 8,
        'colorSpace': 'DeviceCMYK',
        'invertCmyk': true,
      });
    });
  });

  group('parseJpeg — loud failure', () {
    test('throws on a missing SOI', () {
      expect(() => parseJpeg(_b([0x00, 0x00, 0xff, 0xc0])),
          _throwsMatching('SOI'));
      expect(() => parseJpeg(_b([0x00, 0x00, 0xff, 0xc0])), _throwsMalformed);
    });
    test('throws on an unsupported SOF (arithmetic/lossless)', () {
      // SOF3 (FFC3) lossless
      final bytes = _b([
        0xff, 0xd8, 0xff, 0xc3, 0x00, 0x0b, 0x08, 0x00, 0x01, 0x00, 0x01, //
        0x01, 0x01, 0x11, 0x00, 0xff, 0xd9,
      ]);
      expect(() => parseJpeg(bytes),
          _throwsMatching('unsupported SOF|arithmetic|lossless'));
      expect(() => parseJpeg(bytes), _throwsMalformed);
    });
    test('throws on precision != 8', () {
      // SOF0 precision = 12 (0x0c)
      final bytes = _b([
        0xff, 0xd8, 0xff, 0xc0, 0x00, 0x0b, 0x0c, 0x00, 0x01, 0x00, 0x01, //
        0x01, 0x01, 0x11, 0x00, 0xff, 0xd9,
      ]);
      expect(() => parseJpeg(bytes), _throwsMatching('precision'));
    });
    test('throws on an unsupported component count (2)', () {
      final bytes = _b([
        0xff, 0xd8, 0xff, 0xc0, 0x00, 0x0e, 0x08, 0x00, 0x01, 0x00, 0x01, //
        0x02, 0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0xff, 0xd9,
      ]);
      expect(() => parseJpeg(bytes), _throwsMatching('component'));
    });
    test('throws on a truncated segment (length runs past end)', () {
      // SOF0 claims len 0xFF, stream ends
      final bytes = _b([0xff, 0xd8, 0xff, 0xc0, 0x00, 0xff]);
      expect(() => parseJpeg(bytes), _throwsMatching('past the end|truncat'));
    });
    test('throws on EOI before any SOF', () {
      expect(() => parseJpeg(_b([0xff, 0xd8, 0xff, 0xd9])),
          _throwsMatching('SOF|EOI'));
    });
  });
}
