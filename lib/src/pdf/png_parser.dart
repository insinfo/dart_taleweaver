import 'dart:typed_data';

import 'image_errors.dart';

/// Minimal PNG chunk parser for PDF embedding (CRC not verified).
class PngChunks {
  final int width;
  final int height;
  final int bitDepth;
  final int colorType;
  final int interlace;
  final Uint8List? palette;
  final Uint8List? trns;
  final Uint8List idat;
  const PngChunks({
    required this.width,
    required this.height,
    required this.bitDepth,
    required this.colorType,
    required this.interlace,
    required this.palette,
    required this.trns,
    required this.idat,
  });
}

const _signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const _channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4};
const _allowedDepths = {
  0: [1, 2, 4, 8],
  2: [8],
  3: [1, 2, 4, 8],
  4: [8],
  6: [8],
};

int _at(Uint8List b, int i) => i >= 0 && i < b.length ? b[i] : 0;

// Arithmetic (not shifts) so values >= 2^31 are correct on web.
int _u32(Uint8List b, int at) =>
    _at(b, at) * 16777216 +
    (_at(b, at + 1) << 16) +
    (_at(b, at + 2) << 8) +
    _at(b, at + 3);

String _chunkType(Uint8List b, int at) => String.fromCharCodes(
    [_at(b, at), _at(b, at + 1), _at(b, at + 2), _at(b, at + 3)]);

PngChunks parsePng(Uint8List bytes) {
  if (bytes.length < 8)
    throw MalformedImageError('png: too short for signature');
  for (var i = 0; i < 8; i++) {
    if (bytes[i] != _signature[i])
      throw MalformedImageError('png: bad signature');
  }
  var pos = 8;
  if (pos + 8 > bytes.length)
    throw MalformedImageError('png: truncated before IHDR');
  final ihdrLen = _u32(bytes, pos);
  if (_chunkType(bytes, pos + 4) != 'IHDR' || ihdrLen != 13) {
    throw MalformedImageError('png: first chunk is not a 13-byte IHDR');
  }
  if (pos + 12 + 13 > bytes.length)
    throw MalformedImageError('png: truncated IHDR');
  final d = pos + 8;
  final width = _u32(bytes, d);
  final height = _u32(bytes, d + 4);
  final bitDepth = _at(bytes, d + 8);
  final colorType = _at(bytes, d + 9);
  final compressionMethod = _at(bytes, d + 10);
  final filterMethod = _at(bytes, d + 11);
  final interlace = _at(bytes, d + 12);

  if (width == 0 || height == 0)
    throw MalformedImageError('png: zero width/height');
  if (compressionMethod != 0) {
    throw MalformedImageError(
        'png: unsupported compression method $compressionMethod');
  }
  if (filterMethod != 0)
    throw MalformedImageError('png: unsupported filter method $filterMethod');
  if (interlace == 1)
    throw MalformedImageError('interlaced PNG not yet supported');
  if (interlace != 0)
    throw MalformedImageError('png: unsupported interlace method $interlace');
  if (bitDepth == 16) throw MalformedImageError('16-bit PNG not yet supported');
  if (_channels[colorType] == null) {
    throw MalformedImageError('png: unsupported color type $colorType');
  }
  if (!(_allowedDepths[colorType] ?? const <int>[]).contains(bitDepth)) {
    throw MalformedImageError(
        'png: color type $colorType does not allow bit depth $bitDepth');
  }

  pos += 12 + 13;

  Uint8List? palette;
  Uint8List? trns;
  final idatParts = <Uint8List>[];
  var sawIend = false;

  while (pos + 8 <= bytes.length) {
    final len = _u32(bytes, pos);
    final type = _chunkType(bytes, pos + 4);
    final dataStart = pos + 8;
    final dataEnd = dataStart + len;
    if (dataEnd + 4 > bytes.length) {
      throw MalformedImageError('png: chunk $type runs past end (truncated)');
    }
    final data = bytes.sublist(dataStart, dataEnd);
    if (type == 'PLTE') {
      palette = data;
    } else if (type == 'tRNS') {
      trns = data;
    } else if (type == 'IDAT') {
      idatParts.add(data);
    } else if (type == 'IEND') {
      sawIend = true;
      pos = dataEnd + 4;
      break;
    }
    pos = dataEnd + 4;
  }

  if (!sawIend && idatParts.isEmpty)
    throw MalformedImageError('png: no IDAT / IEND (truncated)');
  if (trns != null && (colorType == 4 || colorType == 6)) {
    throw MalformedImageError(
      'png: tRNS is forbidden for color type $colorType (already has an alpha channel)',
    );
  }
  if (colorType == 3 && palette == null) {
    throw MalformedImageError('png: color type 3 requires a PLTE chunk');
  }
  if (idatParts.isEmpty) throw MalformedImageError('png: no IDAT data');

  final total = idatParts.fold<int>(0, (n, p) => n + p.length);
  final idat = Uint8List(total);
  var o = 0;
  for (final p in idatParts) {
    idat.setRange(o, o + p.length, p);
    o += p.length;
  }

  return PngChunks(
    width: width,
    height: height,
    bitDepth: bitDepth,
    colorType: colorType,
    interlace: interlace,
    palette: palette,
    trns: trns,
    idat: idat,
  );
}
