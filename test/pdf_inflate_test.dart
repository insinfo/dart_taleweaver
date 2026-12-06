// Port of packages/pdf/src/inflate.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/inflate.dart';
import 'package:taleweaver/src/pdf/zlib.dart';
import 'package:test/test.dart';

import 'support/pdf_inflate_fixtures.dart';

Matcher _throwsMatching(String pattern) => throwsA(predicate(
    (e) => RegExp(pattern, caseSensitive: false).hasMatch(e.toString())));

Uint8List _bytes(List<int> b) => Uint8List.fromList(b);

void main() {
  group('inflate — stored blocks', () {
    test('decodes a single final stored block', () {
      // BFINAL=1, BTYPE=00 → first byte 0x01; align; LEN=3 (u16 LE),
      // NLEN=~3, "abc".
      final data = _bytes([0x01, 0x03, 0x00, 0xfc, 0xff, 0x61, 0x62, 0x63]);
      expect(utf8.decode(inflate(data)), 'abc');
    });
    test('decodes multiple stored blocks (BFINAL only on the last)', () {
      // block1: BFINAL=0 BTYPE=00 (0x00), LEN=1,NLEN=~1, "x"; block2:
      // BFINAL=1 ... "y".
      final data = _bytes([
        0x00, 0x01, 0x00, 0xfe, 0xff, 0x78, //
        0x01, 0x01, 0x00, 0xfe, 0xff, 0x79,
      ]);
      expect(utf8.decode(inflate(data)), 'xy');
    });
  });

  group('inflate — loud failure', () {
    test('throws on a stored block with a bad NLEN (≠ ~LEN)', () {
      final data = _bytes([0x01, 0x03, 0x00, 0x00, 0x00, 0x61, 0x62, 0x63]);
      expect(() => inflate(data), _throwsMatching('NLEN'));
    });
    test('throws on the reserved block type (BTYPE=11)', () {
      expect(() => inflate(_bytes([7])), _throwsMatching('reserved|BTYPE'));
    });
    test('throws on a truncated stream', () {
      // A final stored block claiming LEN=10 but with no payload bytes.
      expect(() => inflate(_bytes([0x01, 0x0a, 0x00, 0xf5, 0xff])),
          _throwsMatching('past the end|truncat'));
    });
  });

  group('inflate — dynamic-Huffman blocks (RFC 1951 §3.2.7)', () {
    test('decodes a natural-text dynamic stream byte-identically (LOREM x8)',
        () {
      final out = inflate(b64ToBytes(natural.rawB64));
      expect(out.length, natural.plainLen);
      expect(out.toList(), utf8.encode(lorem * 8));
    });

    test('decodes a heavily back-referenced dynamic stream byte-identically',
        () {
      final out = inflate(b64ToBytes(backrefs.rawB64));
      expect(out.length, backrefs.plainLen);
      expect(out.toList(), utf8.encode(backrefsPlaintext()));
    });

    test(
        'decodes a large skewed dynamic stream (length + Adler-32 known-answer)',
        () {
      // 3000 bytes over a 12-symbol alphabet → many absent litlen symbols
      // (exercises the 17/18 zero-run repeat codes) + a large table build.
      final out = inflate(b64ToBytes(skewed.rawB64));
      expect(out.length, skewed.plainLen);
      expect(adler32(out), skewed.adler32);
    });
  });

  group('inflate — dynamic-Huffman loud failure', () {
    test(
        'throws when a dynamic stream is truncated mid-DECODE (no silent garbage)',
        () {
      // 10 bytes: the full header parses, then the symbol/back-ref decode
      // runs the BitReader off the end → throws.
      final truncated =
          Uint8List.sublistView(b64ToBytes(natural.rawB64), 0, 10);
      expect(() => inflate(truncated),
          _throwsMatching('past the end|truncat|inflate'));
    });

    test(
        'throws when a dynamic stream is truncated mid-HEADER (no silent garbage)',
        () {
      // 3 bytes = 24 bits: enough for BFINAL+BTYPE(3) + HLIT(5)+HDIST(5)+
      // HCLEN(4)=17 bits, but NOT the HCLEN*3 (>=12) code-length-code-length
      // bits that follow → guaranteed throw.
      final truncated = Uint8List.sublistView(b64ToBytes(natural.rawB64), 0, 3);
      expect(() => inflate(truncated),
          _throwsMatching('past the end|truncat|inflate'));
    });
  });
}
