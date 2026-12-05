/// The zlib container (RFC 1950) for PDF FlateDecode.
library;

import 'dart:typed_data';

import 'deflate.dart';
import 'inflate.dart';

const int _adlerMod = 65521;

/// Adler-32 (RFC 1950 §9) over [data], returned as a uint32.
int adler32(Uint8List data) {
  var a = 1;
  var b = 0;
  const chunk = 5552;
  var i = 0;
  while (i < data.length) {
    final end = i + chunk < data.length ? i + chunk : data.length;
    for (; i < end; i++) {
      a += data[i];
      b += a;
    }
    a %= _adlerMod;
    b %= _adlerMod;
  }
  return (((b % _adlerMod) * 65536) + (a % _adlerMod)) & 0xFFFFFFFF;
}

/// Wrap a raw DEFLATE stream in the zlib container.
Uint8List zlibCompress(Uint8List data) {
  final body = deflate(data);
  final sum = adler32(data);
  final out = Uint8List(2 + body.length + 4);
  out[0] = 0x78;
  out[1] = 0x9c;
  out.setRange(2, 2 + body.length, body);
  final t = 2 + body.length;
  out[t] = (sum >> 24) & 0xff;
  out[t + 1] = (sum >> 16) & 0xff;
  out[t + 2] = (sum >> 8) & 0xff;
  out[t + 3] = sum & 0xff;
  return out;
}

/// Validate the zlib header, inflate, and verify the trailing Adler-32.
Uint8List zlibDecompress(Uint8List data) {
  if (data.length < 6) {
    throw StateError('zlib: stream too short for header + checksum');
  }
  final cmf = data[0];
  final flg = data[1];
  if ((cmf & 0x0f) != 8) {
    throw StateError('zlib: unsupported compression method (CM != 8)');
  }
  if ((flg & 0x20) != 0) {
    throw StateError('zlib: preset dictionary (FDICT) unsupported');
  }
  if (((cmf << 8) | flg) % 31 != 0) {
    throw StateError('zlib: bad header check (FCHECK)');
  }
  final body = Uint8List.sublistView(data, 2, data.length - 4);
  final result = inflate(body);
  final t = data.length - 4;
  final expected = ((data[t] * 16777216) +
          (data[t + 1] << 16) +
          (data[t + 2] << 8) +
          data[t + 3]) &
      0xFFFFFFFF;
  if (adler32(result) != expected) {
    throw StateError('zlib: Adler-32 checksum mismatch (corrupt stream)');
  }
  return result;
}
