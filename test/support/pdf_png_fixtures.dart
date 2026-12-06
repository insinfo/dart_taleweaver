/// Build REAL minimal PNG files in-process for tests. Port of
/// `test-support/png-fixtures.ts`.
///
/// The IDAT zlib stream is produced by the IN-PACKAGE `zlibCompress` (valid
/// fixed-Huffman zlib that `zlibDecompress` reads back). `crc32` lives HERE
/// (test-support), NOT in the decoder, which skips CRC verification by design.
///
/// `scanlines` are the FILTERED scanlines exactly as a PNG encoder emits
/// them: `height` rows, each row = 1 filter-type byte (0..4) followed by
/// `rowBytes` filtered bytes. The builder zlib-wraps them into the IDAT chunk.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/zlib.dart';

final Uint8List _signature =
    Uint8List.fromList(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

/// CRC-32 (ISO 3309 / PNG Annex D), table-free. Test-support only.
int crc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    crc ^= bytes[i];
    for (var k = 0; k < 8; k++) {
      crc = (crc >> 1) ^ (0xedb88320 & -(crc & 1));
    }
    crc &= 0xffffffff;
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

Uint8List _u32be(int n) => Uint8List.fromList(
    [(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff]);

Uint8List _ascii(String s) =>
    Uint8List.fromList([for (final c in s.codeUnits) c & 0xff]);

Uint8List _concat(List<Uint8List> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

/// One PNG chunk: length(u32) + type(4) + data + crc32(type+data)(u32).
Uint8List _chunk(String type, Uint8List data) {
  final typeBytes = _ascii(type);
  final crc = crc32(_concat([typeBytes, data]));
  return _concat([_u32be(data.length), typeBytes, data, _u32be(crc)]);
}

/// Assemble a complete, valid PNG byte stream.
///
/// [scanlines] = filtered scanlines: height rows of (1 filter byte + rowBytes
/// bytes). [palette] = PLTE bytes (RGB triplets); [trns] = tRNS bytes;
/// [splitIdatInto] emits the IDAT data across N consecutive IDAT chunks.
Uint8List buildPng({
  required int width,
  required int height,
  required int bitDepth,
  required int colorType,
  required Uint8List scanlines,
  Uint8List? palette,
  Uint8List? trns,
  int interlace = 0,
  int compressionMethod = 0,
  int filterMethod = 0,
  int splitIdatInto = 1,
}) {
  final ihdr = _concat([
    _u32be(width),
    _u32be(height),
    Uint8List.fromList(
        [bitDepth, colorType, compressionMethod, filterMethod, interlace]),
  ]);
  final parts = <Uint8List>[_signature, _chunk('IHDR', ihdr)];
  if (palette != null) parts.add(_chunk('PLTE', palette));
  if (trns != null) parts.add(_chunk('tRNS', trns));
  // The full zlib stream is split across `splitIdatInto` consecutive IDAT
  // chunks — PNG allows the IDAT data to be fragmented; the decoder must
  // concatenate them back into one stream.
  final idat = zlibCompress(scanlines);
  final n = math.max(1, splitIdatInto);
  final partLen = (idat.length / n).ceil();
  for (var i = 0; i < n; i++) {
    final start = math.min(i * partLen, idat.length);
    final end = math.min((i + 1) * partLen, idat.length);
    parts.add(_chunk('IDAT', Uint8List.sublistView(idat, start, end)));
  }
  parts.add(_chunk('IEND', Uint8List(0)));
  return _concat(parts);
}
