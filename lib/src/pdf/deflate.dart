/// DEFLATE encoder (RFC 1951): LZ77 hash-chain greedy matcher emitting
/// fixed-Huffman blocks, with a stored-block fallback for small input.
library;

import 'dart:typed_data';

import 'bit_io.dart';
import 'flate_tables.dart';

const int _minMatch = 3;
const int _maxMatch = 258;
const int _window = 32768;
const int _maxChain = 128;
const int _hashBits = 15;
const int _hashSize = 1 << _hashBits;

final List<int> _fixedLitlenCodes = buildCanonicalCodes(FIXED_LITLEN_LENGTHS);
final List<int> _fixedDistCodes = buildCanonicalCodes(FIXED_DIST_LENGTHS);

({int index, int extra, int bits}) _lengthCode(int len) {
  var i = LENGTH_BASE.length - 1;
  while (i > 0 && LENGTH_BASE[i] > len) {
    i--;
  }
  return (index: i, extra: len - LENGTH_BASE[i], bits: LENGTH_EXTRA[i]);
}

({int index, int extra, int bits}) _distCode(int dist) {
  var i = DIST_BASE.length - 1;
  while (i > 0 && DIST_BASE[i] > dist) {
    i--;
  }
  return (index: i, extra: dist - DIST_BASE[i], bits: DIST_EXTRA[i]);
}

int _hash3(Uint8List data, int i) {
  final a = data[i];
  final b = data[i + 1];
  final c = data[i + 2];
  return ((a << 10) ^ (b << 5) ^ c) & (_hashSize - 1);
}

Uint8List _storedBlock(Uint8List data) {
  final w = BitWriter();
  w.writeBits(1, 1);
  w.writeBits(0, 2);
  w.alignToByte();
  final len = data.length & 0xffff;
  final nlen = (~len) & 0xffff;
  w.writeBytes(Uint8List.fromList(
      <int>[len & 0xff, (len >> 8) & 0xff, nlen & 0xff, (nlen >> 8) & 0xff]));
  w.writeBytes(data);
  return w.finish();
}

Uint8List deflate(Uint8List data) {
  final w = BitWriter();
  w.writeBits(1, 1); // BFINAL
  w.writeBits(1, 2); // BTYPE=01

  final head = Int32List(_hashSize)..fillRange(0, _hashSize, -1);
  final prev = Int32List(data.length)..fillRange(0, data.length, -1);

  void emitLiteral(int byte) {
    w.writeHuffman(_fixedLitlenCodes[byte], FIXED_LITLEN_LENGTHS[byte]);
  }

  void emitMatch(int len, int dist) {
    final lc = _lengthCode(len);
    final sym = 257 + lc.index;
    w.writeHuffman(_fixedLitlenCodes[sym], FIXED_LITLEN_LENGTHS[sym]);
    if (lc.bits > 0) w.writeBits(lc.extra, lc.bits);
    final dc = _distCode(dist);
    w.writeHuffman(_fixedDistCodes[dc.index], FIXED_DIST_LENGTHS[dc.index]);
    if (dc.bits > 0) w.writeBits(dc.extra, dc.bits);
  }

  var i = 0;
  while (i < data.length) {
    var bestLen = 0;
    var bestDist = 0;
    if (i + _minMatch <= data.length) {
      final h = _hash3(data, i);
      var cand = head[h];
      var chain = 0;
      final maxLen = _maxMatch < data.length - i ? _maxMatch : data.length - i;
      while (cand >= 0 && chain < _maxChain) {
        if (i - cand <= _window) {
          var l = 0;
          while (l < maxLen && data[cand + l] == data[i + l]) {
            l++;
          }
          if (l > bestLen) {
            bestLen = l;
            bestDist = i - cand;
            if (l >= maxLen) break;
          }
        }
        cand = prev[cand];
        chain++;
      }
      prev[i] = head[h];
      head[h] = i;
    }

    if (bestLen >= _minMatch) {
      emitMatch(bestLen, bestDist);
      final end = i + bestLen;
      for (var j = i + 1; j < end; j++) {
        if (j + _minMatch <= data.length) {
          final hj = _hash3(data, j);
          prev[j] = head[hj];
          head[hj] = j;
        }
      }
      i = end;
    } else {
      emitLiteral(data[i]);
      i++;
    }
  }

  w.writeHuffman(_fixedLitlenCodes[256], FIXED_LITLEN_LENGTHS[256]);
  final fixed = w.finish();

  if (data.length <= 0xffff) {
    final stored = _storedBlock(data);
    if (stored.length < fixed.length) return stored;
  }
  return fixed;
}
