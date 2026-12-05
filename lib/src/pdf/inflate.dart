/// DEFLATE decoder (RFC 1951): stored, fixed and dynamic Huffman blocks.
/// Malformed input throws a [StateError].
library;

import 'dart:typed_data';

import 'bit_io.dart';
import 'flate_tables.dart';

const List<int> _clOrder = <int>[
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, //
];

class _DecodeTable {
  _DecodeTable(this.maxLen, this.map);
  final int maxLen;
  final Map<int, int> map;
}

_DecodeTable _buildDecodeTable(List<int> lengths) {
  final codes = buildCanonicalCodes(lengths);
  final map = <int, int>{};
  var maxLen = 0;
  for (var sym = 0; sym < lengths.length; sym++) {
    final len = lengths[sym];
    if (len > 0) {
      map[(len << 16) | codes[sym]] = sym;
      if (len > maxLen) maxLen = len;
    }
  }
  return _DecodeTable(maxLen, map);
}

int _decodeSymbol(BitReader r, _DecodeTable table) {
  var code = 0;
  for (var len = 1; len <= table.maxLen; len++) {
    code = (code << 1) | r.readBit();
    final sym = table.map[(len << 16) | code];
    if (sym != null) return sym;
  }
  throw StateError('inflate: invalid Huffman code');
}

final _DecodeTable _fixedLitlenTable = _buildDecodeTable(FIXED_LITLEN_LENGTHS);
final _DecodeTable _fixedDistTable = _buildDecodeTable(FIXED_DIST_LENGTHS);

void _decodeHuffmanBlock(
    BitReader r, _DecodeTable litlen, _DecodeTable dist, List<int> out) {
  for (;;) {
    final sym = _decodeSymbol(r, litlen);
    if (sym == 256) break;
    if (sym < 256) {
      out.add(sym);
    } else {
      final li = sym - 257;
      if (li >= LENGTH_BASE.length) {
        throw StateError('inflate: invalid length code');
      }
      final length = LENGTH_BASE[li] + r.readBits(LENGTH_EXTRA[li]);
      final dsym = _decodeSymbol(r, dist);
      if (dsym >= DIST_BASE.length) {
        throw StateError('inflate: invalid distance code');
      }
      final distance = DIST_BASE[dsym] + r.readBits(DIST_EXTRA[dsym]);
      if (distance > out.length) {
        throw StateError('inflate: distance past start of output');
      }
      final start = out.length - distance;
      for (var k = 0; k < length; k++) {
        out.add(out[start + k]);
      }
    }
  }
}

({_DecodeTable litlen, _DecodeTable dist}) _readDynamicTables(BitReader r) {
  final hlit = r.readBits(5) + 257;
  final hdist = r.readBits(5) + 1;
  final hclen = r.readBits(4) + 4;

  final clLengths = List<int>.filled(19, 0);
  for (var i = 0; i < hclen; i++) {
    clLengths[_clOrder[i]] = r.readBits(3);
  }
  final clTable = _buildDecodeTable(clLengths);

  final total = hlit + hdist;
  final lengths = List<int>.filled(total, 0);
  var i = 0;
  const overrun =
      'inflate: dynamic block code-length repeat overruns the table';
  while (i < total) {
    final sym = _decodeSymbol(r, clTable);
    if (sym < 16) {
      lengths[i++] = sym;
    } else if (sym == 16) {
      if (i == 0) {
        throw StateError(
            'inflate: dynamic block repeat code 16 with no previous length');
      }
      final prev = lengths[i - 1];
      var n = r.readBits(2) + 3;
      while (n-- > 0) {
        if (i >= total) throw StateError(overrun);
        lengths[i++] = prev;
      }
    } else if (sym == 17) {
      var n = r.readBits(3) + 3;
      while (n-- > 0) {
        if (i >= total) throw StateError(overrun);
        lengths[i++] = 0;
      }
    } else if (sym == 18) {
      var n = r.readBits(7) + 11;
      while (n-- > 0) {
        if (i >= total) throw StateError(overrun);
        lengths[i++] = 0;
      }
    } else {
      throw StateError('inflate: invalid code-length symbol');
    }
  }

  return (
    litlen: _buildDecodeTable(lengths.sublist(0, hlit)),
    dist: _buildDecodeTable(lengths.sublist(hlit, total)),
  );
}

Uint8List inflate(Uint8List data) {
  final r = BitReader(data);
  final out = <int>[];

  for (;;) {
    final bfinal = r.readBit();
    final btype = r.readBits(2);

    if (btype == 0) {
      r.alignToByte();
      final lenBytes = r.takeBytes(4);
      final len = lenBytes[0] | (lenBytes[1] << 8);
      final nlen = lenBytes[2] | (lenBytes[3] << 8);
      if ((len ^ 0xffff) != nlen) {
        throw StateError('inflate: stored block bad NLEN');
      }
      out.addAll(r.takeBytes(len));
    } else if (btype == 1) {
      _decodeHuffmanBlock(r, _fixedLitlenTable, _fixedDistTable, out);
    } else if (btype == 2) {
      final t = _readDynamicTables(r);
      _decodeHuffmanBlock(r, t.litlen, t.dist, out);
    } else {
      throw StateError('inflate: reserved block type (BTYPE=11)');
    }

    if (bfinal == 1) break;
  }
  return Uint8List.fromList(out);
}
