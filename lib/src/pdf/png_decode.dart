import 'dart:typed_data';

import 'image_errors.dart';
import 'png_parser.dart';
import 'zlib.dart';

sealed class PngColorSpace {
  const PngColorSpace();
}

class PngDeviceGray extends PngColorSpace {
  const PngDeviceGray();
}

class PngDeviceRGB extends PngColorSpace {
  const PngDeviceRGB();
}

class PngIndexed extends PngColorSpace {
  final int hival;
  final Uint8List palette;
  const PngIndexed(this.hival, this.palette);
}

class PngSMask {
  final int width;
  final int height;
  final Uint8List samples;
  const PngSMask(this.width, this.height, this.samples);
}

class DecodedPng {
  final int width;
  final int height;
  final PngColorSpace colorSpace;
  final int bitsPerComponent;
  final Uint8List samples;
  final PngSMask? smask;
  final List<int>? colorKeyMask;
  const DecodedPng({
    required this.width,
    required this.height,
    required this.colorSpace,
    required this.bitsPerComponent,
    required this.samples,
    required this.smask,
    required this.colorKeyMask,
  });
}

const _channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4};

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

Uint8List _unfilter(Uint8List inflated, int height, int rowBytes, int bpp) {
  final raw = Uint8List(height * rowBytes);
  final stride = 1 + rowBytes;
  for (var row = 0; row < height; row++) {
    final filterType = inflated[row * stride];
    final src = row * stride + 1;
    final dst = row * rowBytes;
    for (var i = 0; i < rowBytes; i++) {
      final f = inflated[src + i];
      final a = i >= bpp ? raw[dst + i - bpp] : 0;
      final b = row > 0 ? raw[dst - rowBytes + i] : 0;
      final c = row > 0 && i >= bpp ? raw[dst - rowBytes + i - bpp] : 0;
      int val;
      switch (filterType) {
        case 0:
          val = f;
        case 1:
          val = f + a;
        case 2:
          val = f + b;
        case 3:
          val = f + ((a + b) >> 1);
        case 4:
          val = f + _paeth(a, b, c);
        default:
          throw MalformedImageError(
              'png: unknown filter type $filterType on row $row');
      }
      raw[dst + i] = val & 0xff;
    }
  }
  return raw;
}

Uint8List _unpackIndices(
    Uint8List raw, int width, int height, int bitDepth, int rowBytes) {
  final out = Uint8List(width * height);
  final mask = (1 << bitDepth) - 1;
  var o = 0;
  for (var row = 0; row < height; row++) {
    final rowStart = row * rowBytes;
    var bitPos = 0;
    for (var x = 0; x < width; x++) {
      final byteIndex = rowStart + (bitPos >> 3);
      final shift = 8 - bitDepth - (bitPos & 7);
      out[o++] = (raw[byteIndex] >> shift) & mask;
      bitPos += bitDepth;
    }
  }
  return out;
}

DecodedPng decodePng(Uint8List bytes) {
  final chunks = parsePng(bytes);
  final width = chunks.width;
  final height = chunks.height;
  final bitDepth = chunks.bitDepth;
  final colorType = chunks.colorType;
  final palette = chunks.palette;
  final trns = chunks.trns;
  final channels = _channels[colorType] ?? 1;
  final bitsPerPixel = channels * bitDepth;
  final bpp = (bitsPerPixel + 7) ~/ 8 < 1 ? 1 : (bitsPerPixel + 7) ~/ 8;
  final rowBytes = (bitsPerPixel * width + 7) ~/ 8;

  final inflated = zlibDecompress(chunks.idat);
  final expected = height * (1 + rowBytes);
  if (inflated.length != expected) {
    throw MalformedImageError(
      'png: inflated length ${inflated.length} != expected scanline length $expected (height*(1+rowBytes))',
    );
  }
  final raw = _unfilter(inflated, height, rowBytes, bpp);

  int tval(int i) {
    final t = trns;
    final hi = t != null && i < t.length ? t[i] : 0;
    final lo = t != null && i + 1 < t.length ? t[i + 1] : 0;
    return ((hi << 8) | lo) & 0xffff;
  }

  if (colorType == 0) {
    return DecodedPng(
      width: width,
      height: height,
      colorSpace: const PngDeviceGray(),
      bitsPerComponent: bitDepth,
      samples: raw,
      smask: null,
      colorKeyMask: trns != null ? [tval(0), tval(0)] : null,
    );
  }

  if (colorType == 2) {
    return DecodedPng(
      width: width,
      height: height,
      colorSpace: const PngDeviceRGB(),
      bitsPerComponent: 8,
      samples: raw,
      smask: null,
      colorKeyMask: trns != null
          ? [tval(0), tval(0), tval(2), tval(2), tval(4), tval(4)]
          : null,
    );
  }

  if (colorType == 3) {
    final pal = palette ?? Uint8List(0);
    final hival = pal.length ~/ 3 - 1;
    PngSMask? smask;
    if (trns != null) {
      final indices = _unpackIndices(raw, width, height, bitDepth, rowBytes);
      final alpha = Uint8List(width * height);
      for (var i = 0; i < indices.length; i++) {
        final idx = indices[i];
        alpha[i] = idx < trns.length ? trns[idx] : 255;
      }
      smask = PngSMask(width, height, alpha);
    }
    return DecodedPng(
      width: width,
      height: height,
      colorSpace: PngIndexed(hival, pal),
      bitsPerComponent: bitDepth,
      samples: raw,
      smask: smask,
      colorKeyMask: null,
    );
  }

  final n = width * height;
  if (colorType == 4) {
    final gray = Uint8List(n);
    final alpha = Uint8List(n);
    for (var i = 0; i < n; i++) {
      gray[i] = raw[i * 2];
      alpha[i] = raw[i * 2 + 1];
    }
    return DecodedPng(
      width: width,
      height: height,
      colorSpace: const PngDeviceGray(),
      bitsPerComponent: 8,
      samples: gray,
      smask: PngSMask(width, height, alpha),
      colorKeyMask: null,
    );
  }

  final rgb = Uint8List(n * 3);
  final alpha = Uint8List(n);
  for (var i = 0; i < n; i++) {
    rgb[i * 3] = raw[i * 4];
    rgb[i * 3 + 1] = raw[i * 4 + 1];
    rgb[i * 3 + 2] = raw[i * 4 + 2];
    alpha[i] = raw[i * 4 + 3];
  }
  return DecodedPng(
    width: width,
    height: height,
    colorSpace: const PngDeviceRGB(),
    bitsPerComponent: 8,
    samples: rgb,
    smask: PngSMask(width, height, alpha),
    colorKeyMask: null,
  );
}
