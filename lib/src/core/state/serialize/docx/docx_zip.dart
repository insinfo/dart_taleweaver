/// Small pure-Dart ZIP container support for OOXML packages.
///
/// Reading walks the central directory (so entries written with data
/// descriptors are supported) and inflates DEFLATE entries; writing emits a
/// conventional archive whose XML parts are DEFLATE-compressed with fixed
/// Huffman codes and whose already-compressed media are stored.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Reads every entry of a ZIP archive into memory.
Map<String, Uint8List> readZip(Uint8List bytes) {
  final eocd = _findEndOfCentralDirectory(bytes);
  final result = <String, Uint8List>{};
  if (eocd < 0) {
    // Fall back to a local-header scan for archives without a directory.
    var offset = 0;
    while (offset + 30 <= bytes.length && _u32(bytes, offset) == 0x04034b50) {
      final flags = _u16(bytes, offset + 6);
      final method = _u16(bytes, offset + 8);
      final size = _u32(bytes, offset + 18);
      final nameSize = _u16(bytes, offset + 26);
      final extraSize = _u16(bytes, offset + 28);
      if ((flags & 8) != 0) {
        throw const FormatException('ZIP data descriptor without directory.');
      }
      final name = _decodeName(bytes, offset + 30, nameSize, flags);
      final start = offset + 30 + nameSize + extraSize;
      if (start + size > bytes.length) {
        throw const FormatException('Truncated ZIP entry.');
      }
      result[name] = _decode(bytes.sublist(start, start + size), method);
      offset = start + size;
    }
    if (result.isEmpty) throw const FormatException('Not a ZIP archive.');
    return result;
  }
  final count = _u16(bytes, eocd + 10);
  var entry = _u32(bytes, eocd + 16);
  for (var n = 0; n < count; n++) {
    if (entry + 46 > bytes.length || _u32(bytes, entry) != 0x02014b50) {
      throw const FormatException('Corrupt ZIP central directory.');
    }
    final flags = _u16(bytes, entry + 8);
    final method = _u16(bytes, entry + 10);
    final compressedSize = _u32(bytes, entry + 20);
    final nameSize = _u16(bytes, entry + 28);
    final extraSize = _u16(bytes, entry + 30);
    final commentSize = _u16(bytes, entry + 32);
    final localOffset = _u32(bytes, entry + 42);
    final name = _decodeName(bytes, entry + 46, nameSize, flags);
    entry += 46 + nameSize + extraSize + commentSize;
    if ((flags & 1) != 0) {
      throw const FormatException('Encrypted ZIP entries are not supported.');
    }
    if (localOffset + 30 > bytes.length ||
        _u32(bytes, localOffset) != 0x04034b50) {
      throw const FormatException('Corrupt ZIP local header.');
    }
    final localName = _u16(bytes, localOffset + 26);
    final localExtra = _u16(bytes, localOffset + 28);
    final start = localOffset + 30 + localName + localExtra;
    if (start + compressedSize > bytes.length) {
      throw const FormatException('Truncated ZIP entry.');
    }
    if (name.endsWith('/')) continue;
    result[name] =
        _decode(bytes.sublist(start, start + compressedSize), method);
  }
  return result;
}

String _decodeName(Uint8List bytes, int start, int length, int flags) {
  final raw = bytes.sublist(start, start + length);
  return (flags & 0x800) != 0
      ? utf8.decode(raw, allowMalformed: true)
      : latin1.decode(raw);
}

Uint8List _decode(Uint8List data, int method) => switch (method) {
      0 => data,
      8 => inflateRaw(data),
      _ => throw const FormatException('Unsupported ZIP compression method.'),
    };

int _findEndOfCentralDirectory(Uint8List bytes) {
  final min = bytes.length - 22 - 0xFFFF;
  for (var i = bytes.length - 22; i >= 0 && i >= min; i--) {
    if (_u32(bytes, i) == 0x06054b50) return i;
  }
  return -1;
}

int _u16(List<int> b, int o) => b[o] | (b[o + 1] << 8);
int _u32(List<int> b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

/// One archive entry to write.
class ZipEntry {
  final String name;
  final Uint8List data;

  /// Compress with DEFLATE (XML parts) or store (already-compressed media).
  final bool compress;

  const ZipEntry(this.name, this.data, {this.compress = true});
}

/// Writes [entries] (in order) into a ZIP archive.
Uint8List writeZip(List<ZipEntry> entries) {
  final out = _ByteSink();
  final directory = _ByteSink();
  for (final entry in entries) {
    final name = utf8.encode(entry.name);
    final crc = crc32(entry.data);
    var method = 0;
    var payload = entry.data;
    if (entry.compress && entry.data.length > 64) {
      final deflated = deflateRaw(entry.data);
      if (deflated.length < entry.data.length) {
        method = 8;
        payload = deflated;
      }
    }
    final offset = out.length;
    out
      ..u32(0x04034b50)
      ..u16(20)
      ..u16(0x800)
      ..u16(method)
      ..u16(0) // mod time
      ..u16(0x21) // mod date: 1980-01-01
      ..u32(crc)
      ..u32(payload.length)
      ..u32(entry.data.length)
      ..u16(name.length)
      ..u16(0)
      ..bytes(name)
      ..bytes(payload);
    directory
      ..u32(0x02014b50)
      ..u16(20)
      ..u16(20)
      ..u16(0x800)
      ..u16(method)
      ..u16(0)
      ..u16(0x21)
      ..u32(crc)
      ..u32(payload.length)
      ..u32(entry.data.length)
      ..u16(name.length)
      ..u16(0)
      ..u16(0)
      ..u16(0)
      ..u16(0)
      ..u32(0)
      ..u32(offset)
      ..bytes(name);
  }
  final directoryOffset = out.length;
  final directoryBytes = directory.take();
  out
    ..bytes(directoryBytes)
    ..u32(0x06054b50)
    ..u16(0)
    ..u16(0)
    ..u16(entries.length)
    ..u16(entries.length)
    ..u32(directoryBytes.length)
    ..u32(directoryOffset)
    ..u16(0);
  return out.take();
}

class _ByteSink {
  Uint8List _buffer = Uint8List(1024);
  int length = 0;

  void _ensure(int extra) {
    if (length + extra <= _buffer.length) return;
    var size = _buffer.length * 2;
    while (size < length + extra) {
      size *= 2;
    }
    final next = Uint8List(size)..setRange(0, length, _buffer);
    _buffer = next;
  }

  void u8(int v) {
    _ensure(1);
    _buffer[length++] = v & 255;
  }

  void u16(int v) {
    _ensure(2);
    _buffer[length++] = v & 255;
    _buffer[length++] = (v >> 8) & 255;
  }

  void u32(int v) {
    _ensure(4);
    _buffer[length++] = v & 255;
    _buffer[length++] = (v >> 8) & 255;
    _buffer[length++] = (v >> 16) & 255;
    _buffer[length++] = (v >> 24) & 255;
  }

  void bytes(List<int> data) {
    _ensure(data.length);
    _buffer.setRange(length, length + data.length, data);
    length += data.length;
  }

  Uint8List take() => Uint8List.sublistView(_buffer, 0, length);
}

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  }
  return c;
});

/// CRC-32 (IEEE) of [bytes].
int crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc = _crcTable[(crc ^ b) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

// ---------------------------------------------------------------------------
// DEFLATE (RFC 1951) — compression with fixed Huffman codes + LZ77.
// ---------------------------------------------------------------------------

class _BitWriter {
  final _ByteSink sink = _ByteSink();
  int _bits = 0;
  int _count = 0;

  /// Writes [n] bits of [value], least-significant bit first.
  void write(int value, int n) {
    _bits |= value << _count;
    _count += n;
    while (_count >= 8) {
      sink.u8(_bits & 255);
      _bits >>= 8;
      _count -= 8;
    }
  }

  /// Writes a Huffman code (most-significant bit first).
  void code(int code, int length) {
    var reversed = 0;
    for (var k = 0; k < length; k++) {
      reversed = (reversed << 1) | ((code >> k) & 1);
    }
    write(reversed, length);
  }

  Uint8List finish() {
    if (_count > 0) sink.u8(_bits & 255);
    _bits = 0;
    _count = 0;
    return sink.take();
  }
}

void _fixedLiteral(_BitWriter w, int symbol) {
  if (symbol < 144) {
    w.code(0x30 + symbol, 8);
  } else if (symbol < 256) {
    w.code(0x190 + symbol - 144, 9);
  } else if (symbol < 280) {
    w.code(symbol - 256, 7);
  } else {
    w.code(0xC0 + symbol - 280, 8);
  }
}

/// Raw DEFLATE compression (single fixed-Huffman block, hash-chain LZ77).
Uint8List deflateRaw(Uint8List data) {
  final w = _BitWriter();
  w.write(1, 1); // BFINAL
  w.write(1, 2); // BTYPE = fixed Huffman
  const windowSize = 32768;
  const hashSize = 1 << 15;
  final head = Int32List(hashSize)..fillRange(0, hashSize, -1);
  final prev = Int32List(windowSize);
  int hash(int p) =>
      ((data[p] << 10) ^ (data[p + 1] << 5) ^ data[p + 2]) & (hashSize - 1);
  void insert(int p) {
    if (p + 2 >= data.length) return;
    final h = hash(p);
    prev[p & (windowSize - 1)] = head[h];
    head[h] = p;
  }

  var p = 0;
  while (p < data.length) {
    var bestLength = 0;
    var bestDistance = 0;
    if (p + 2 < data.length) {
      var candidate = head[hash(p)];
      var chain = 32;
      final maxLength = data.length - p < 258 ? data.length - p : 258;
      while (candidate >= 0 && p - candidate <= windowSize && chain-- > 0) {
        var length = 0;
        while (length < maxLength &&
            data[candidate + length] == data[p + length]) {
          length++;
        }
        if (length > bestLength) {
          bestLength = length;
          bestDistance = p - candidate;
          if (length == maxLength) break;
        }
        final next = prev[candidate & (windowSize - 1)];
        if (next >= candidate) break;
        candidate = next;
      }
    }
    if (bestLength >= 3) {
      var lengthIndex = 0;
      while (lengthIndex < 28 && _lengthBase[lengthIndex + 1] <= bestLength) {
        lengthIndex++;
      }
      _fixedLiteral(w, 257 + lengthIndex);
      w.write(bestLength - _lengthBase[lengthIndex], _lengthExtra[lengthIndex]);
      var distanceIndex = 0;
      while (distanceIndex < 29 &&
          _distanceBase[distanceIndex + 1] <= bestDistance) {
        distanceIndex++;
      }
      w.code(distanceIndex, 5);
      w.write(bestDistance - _distanceBase[distanceIndex],
          _distanceExtra[distanceIndex]);
      for (var k = 0; k < bestLength; k++) {
        insert(p + k);
      }
      p += bestLength;
    } else {
      _fixedLiteral(w, data[p]);
      insert(p);
      p++;
    }
  }
  _fixedLiteral(w, 256);
  return w.finish();
}

// ---------------------------------------------------------------------------
// INFLATE (RFC 1951), canonical-Huffman decoding in the style of zlib's puff.
// ---------------------------------------------------------------------------

class _Huffman {
  final Int32List count = Int32List(16);
  final Int32List symbol;

  _Huffman(List<int> lengths) : symbol = Int32List(lengths.length) {
    for (final length in lengths) {
      count[length]++;
    }
    final offs = Int32List(16);
    for (var len = 1; len < 15; len++) {
      offs[len + 1] = offs[len] + count[len];
    }
    for (var s = 0; s < lengths.length; s++) {
      if (lengths[s] != 0) symbol[offs[lengths[s]]++] = s;
    }
  }
}

class _Inflater {
  final Uint8List input;
  int pos = 0;
  int bitBuf = 0;
  int bitCount = 0;
  Uint8List out;
  int outLength = 0;

  _Inflater(this.input) : out = Uint8List(input.length * 4 + 1024);

  int bits(int need) {
    var val = bitBuf;
    while (bitCount < need) {
      if (pos >= input.length) {
        throw const FormatException('Truncated DEFLATE stream.');
      }
      val |= input[pos++] << bitCount;
      bitCount += 8;
    }
    bitBuf = val >> need;
    bitCount -= need;
    return val & ((1 << need) - 1);
  }

  void emit(int byte) {
    if (outLength == out.length) {
      out = Uint8List(out.length * 2)..setRange(0, outLength, out);
    }
    out[outLength++] = byte;
  }

  int decode(_Huffman h) {
    var code = 0;
    var first = 0;
    var index = 0;
    for (var len = 1; len < 16; len++) {
      code |= bits(1);
      final count = h.count[len];
      if (code - count < first) return h.symbol[index + (code - first)];
      index += count;
      first += count;
      first <<= 1;
      code <<= 1;
    }
    throw const FormatException('Invalid DEFLATE Huffman code.');
  }

  void stored() {
    bitBuf = 0;
    bitCount = 0;
    if (pos + 4 > input.length) {
      throw const FormatException('Truncated stored block.');
    }
    final len = input[pos] | (input[pos + 1] << 8);
    final nlen = input[pos + 2] | (input[pos + 3] << 8);
    pos += 4;
    if (len != (~nlen & 0xffff)) {
      throw const FormatException('Invalid stored block length.');
    }
    if (pos + len > input.length) {
      throw const FormatException('Truncated stored block.');
    }
    for (var k = 0; k < len; k++) {
      emit(input[pos++]);
    }
  }

  void codes(_Huffman lencode, _Huffman distcode) {
    while (true) {
      final symbol = decode(lencode);
      if (symbol < 256) {
        emit(symbol);
      } else if (symbol == 256) {
        return;
      } else {
        final s = symbol - 257;
        if (s >= 29) throw const FormatException('Invalid length symbol.');
        final length = _lengthBase[s] + bits(_lengthExtra[s]);
        final ds = decode(distcode);
        if (ds >= 30) throw const FormatException('Invalid distance symbol.');
        final dist = _distanceBase[ds] + bits(_distanceExtra[ds]);
        if (dist > outLength) {
          throw const FormatException('DEFLATE distance too far back.');
        }
        for (var k = 0; k < length; k++) {
          emit(out[outLength - dist]);
        }
      }
    }
  }

  static final _Huffman _fixedLen = _Huffman([
    ...List<int>.filled(144, 8),
    ...List<int>.filled(112, 9),
    ...List<int>.filled(24, 7),
    ...List<int>.filled(8, 8),
  ]);
  static final _Huffman _fixedDist = _Huffman(List<int>.filled(30, 5));

  void dynamic() {
    const order = [
      16,
      17,
      18,
      0,
      8,
      7,
      9,
      6,
      10,
      5,
      11,
      4,
      12,
      3,
      13,
      2,
      14,
      1,
      15
    ];
    final nlen = bits(5) + 257;
    final ndist = bits(5) + 1;
    final ncode = bits(4) + 4;
    if (nlen > 286 || ndist > 30) {
      throw const FormatException('Bad DEFLATE code counts.');
    }
    final lengths = List<int>.filled(19, 0);
    for (var k = 0; k < ncode; k++) {
      lengths[order[k]] = bits(3);
    }
    final lencode = _Huffman(lengths);
    final all = List<int>.filled(nlen + ndist, 0);
    var index = 0;
    while (index < nlen + ndist) {
      var symbol = decode(lencode);
      if (symbol < 16) {
        all[index++] = symbol;
        continue;
      }
      var len = 0;
      if (symbol == 16) {
        if (index == 0) throw const FormatException('Repeat with no first.');
        len = all[index - 1];
        symbol = 3 + bits(2);
      } else if (symbol == 17) {
        symbol = 3 + bits(3);
      } else {
        symbol = 11 + bits(7);
      }
      if (index + symbol > nlen + ndist) {
        throw const FormatException('Too many DEFLATE lengths.');
      }
      while (symbol-- > 0) {
        all[index++] = len;
      }
    }
    codes(_Huffman(all.sublist(0, nlen)), _Huffman(all.sublist(nlen)));
  }

  Uint8List run() {
    var last = 0;
    do {
      last = bits(1);
      final type = bits(2);
      switch (type) {
        case 0:
          stored();
        case 1:
          codes(_fixedLen, _fixedDist);
        case 2:
          dynamic();
        default:
          throw const FormatException('Invalid DEFLATE block type.');
      }
    } while (last == 0);
    return Uint8List.sublistView(out, 0, outLength);
  }
}

/// Raw DEFLATE decompression.
Uint8List inflateRaw(Uint8List input) => _Inflater(input).run();

const _lengthBase = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258, 259,
];
const _lengthExtra = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
];
const _distanceBase = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289,
  16385, 24577, 32769,
];
const _distanceExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
];
