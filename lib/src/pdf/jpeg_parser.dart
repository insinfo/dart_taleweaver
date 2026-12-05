import 'dart:typed_data';

import 'image_errors.dart';

/// Minimal JPEG header parser for PDF /DCTDecode embedding. Never decodes
/// pixels; throws [MalformedImageError] on malformed/unsupported input.
class JpegImageInfo {
  final int width;
  final int height;
  final int bitsPerComponent; // always 8
  final String colorSpace; // DeviceGray | DeviceRGB | DeviceCMYK
  final bool invertCmyk;
  const JpegImageInfo({
    required this.width,
    required this.height,
    this.bitsPerComponent = 8,
    required this.colorSpace,
    required this.invertCmyk,
  });
}

const _sofDct = {0xc0, 0xc1, 0xc2};
const _sofUnsupported = {
  0xc3,
  0xc5,
  0xc6,
  0xc7,
  0xc9,
  0xca,
  0xcb,
  0xcd,
  0xce,
  0xcf
};

int _at(Uint8List b, int i) => i >= 0 && i < b.length ? b[i] : 0;
int _u16(Uint8List b, int at) => (_at(b, at) << 8) | _at(b, at + 1);

JpegImageInfo parseJpeg(Uint8List bytes) {
  if (bytes.length < 2 || bytes[0] != 0xff || bytes[1] != 0xd8) {
    throw MalformedImageError('jpeg: missing SOI marker (FFD8)');
  }
  var pos = 2;
  var hasAdobe = false;
  for (;;) {
    if (pos >= bytes.length) {
      throw MalformedImageError(
          'jpeg: read past the end of input (no SOF before end)');
    }
    if (bytes[pos] != 0xff)
      throw MalformedImageError('jpeg: expected a marker (0xFF)');
    while (pos < bytes.length && bytes[pos] == 0xff) {
      pos++;
    }
    if (pos >= bytes.length) {
      throw MalformedImageError(
          'jpeg: read past the end of input (truncated marker)');
    }
    final marker = bytes[pos];
    pos++;

    if (marker == 0xd9)
      throw MalformedImageError('jpeg: EOI before SOF (no frame header)');
    if (marker == 0xd8 ||
        (marker >= 0xd0 && marker <= 0xd7) ||
        marker == 0x01) {
      continue;
    }

    final len = _u16(bytes, pos);
    if (len < 2 || pos + len > bytes.length) {
      throw MalformedImageError(
          'jpeg: segment runs past the end of input (truncated)');
    }
    final body = pos + 2;

    if (_sofDct.contains(marker)) {
      final precision = _at(bytes, body);
      if (precision != 8) {
        throw MalformedImageError(
            'jpeg: unsupported sample precision $precision (only 8-bit)');
      }
      final height = _u16(bytes, body + 1);
      final width = _u16(bytes, body + 3);
      final n = _at(bytes, body + 5);
      if (width == 0 || height == 0)
        throw MalformedImageError('jpeg: zero width/height in SOF');
      if (n == 1) {
        return JpegImageInfo(
            width: width,
            height: height,
            colorSpace: 'DeviceGray',
            invertCmyk: false);
      }
      if (n == 3) {
        return JpegImageInfo(
            width: width,
            height: height,
            colorSpace: 'DeviceRGB',
            invertCmyk: false);
      }
      if (n == 4) {
        return JpegImageInfo(
            width: width,
            height: height,
            colorSpace: 'DeviceCMYK',
            invertCmyk: hasAdobe);
      }
      throw MalformedImageError(
          'jpeg: unsupported component count $n (expected 1, 3, or 4)');
    }
    if (_sofUnsupported.contains(marker)) {
      throw MalformedImageError(
        'jpeg: unsupported SOF marker 0xFF${marker.toRadixString(16).toUpperCase()} (arithmetic / lossless / differential not DCTDecode-embeddable)',
      );
    }
    if (marker == 0xee && len >= 7) {
      if (_at(bytes, body) == 0x41 &&
          _at(bytes, body + 1) == 0x64 &&
          _at(bytes, body + 2) == 0x6f &&
          _at(bytes, body + 3) == 0x62 &&
          _at(bytes, body + 4) == 0x65) {
        hasAdobe = true;
      }
    }
    pos += len;
  }
}
