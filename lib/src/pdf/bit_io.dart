/// DEFLATE bit packing (RFC 1951 §3.1.1). Data elements are packed LSB-first;
/// Huffman codes are packed MSB-first. `BitReader` throws on any read past the
/// end of input.
library;

import 'dart:typed_data';

/// Accumulates bits LSB-first into a growable byte buffer.
class BitWriter {
  final List<int> _bytes = <int>[];
  int _bitBuf = 0;
  int _bitCount = 0;

  /// Append the low [count] bits of [value], LSB-first (count ≤ 24).
  void writeBits(int value, int count) {
    _bitBuf |= (value & ((1 << count) - 1)) << _bitCount;
    _bitCount += count;
    while (_bitCount >= 8) {
      _bytes.add(_bitBuf & 0xff);
      _bitBuf >>= 8;
      _bitCount -= 8;
    }
  }

  /// Emit a Huffman [code] of [count] bits MSB-first.
  void writeHuffman(int code, int count) {
    var rev = 0;
    for (var i = 0; i < count; i++) {
      rev = (rev << 1) | ((code >> i) & 1);
    }
    writeBits(rev, count);
  }

  /// Pad with 0 bits up to the next byte boundary.
  void alignToByte() {
    if (_bitCount > 0) {
      _bytes.add(_bitBuf & 0xff);
      _bitBuf = 0;
      _bitCount = 0;
    }
  }

  /// Append raw bytes verbatim (caller must be byte-aligned).
  void writeBytes(Uint8List data) {
    _bytes.addAll(data);
  }

  /// Flush the final partial byte and return the buffer.
  Uint8List finish() {
    alignToByte();
    return Uint8List.fromList(_bytes);
  }
}

/// Reads bits LSB-first; `takeBytes` reads byte-aligned raw bytes.
class BitReader {
  BitReader(this._data);

  final Uint8List _data;
  int _bitBuf = 0;
  int _bitCount = 0;
  int _pos = 0;

  void _ensure(int count) {
    while (_bitCount < count) {
      if (_pos >= _data.length) {
        throw StateError(
            'inflate: read past the end of input (truncated stream)');
      }
      _bitBuf |= _data[_pos++] << _bitCount;
      _bitCount += 8;
    }
  }

  int readBits(int count) {
    _ensure(count);
    final v = _bitBuf & ((1 << count) - 1);
    _bitBuf >>= count;
    _bitCount -= count;
    return v;
  }

  int readBit() => readBits(1);

  /// Discard buffered partial-byte bits, re-aligning to the next byte.
  void alignToByte() {
    _bitBuf = 0;
    _bitCount = 0;
  }

  /// Copy [n] raw bytes (must be byte-aligned); throws if short.
  Uint8List takeBytes(int n) {
    if (_bitCount != 0) throw StateError('inflate: takeBytes not byte-aligned');
    if (_pos + n > _data.length) {
      throw StateError('inflate: stored block runs past the end of input');
    }
    final out = Uint8List.sublistView(_data, _pos, _pos + n);
    _pos += n;
    return out;
  }
}
