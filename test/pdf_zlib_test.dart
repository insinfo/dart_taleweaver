// Port of packages/pdf/src/zlib.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/zlib.dart';
import 'package:test/test.dart';

import 'support/pdf_inflate_fixtures.dart';

Matcher _throwsMatching(String pattern) => throwsA(predicate(
    (e) => RegExp(pattern, caseSensitive: false).hasMatch(e.toString())));

Uint8List _enc(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('adler32', () {
    test('matches known vectors (RFC 1950 §9)', () {
      expect(adler32(Uint8List(0)), 1); // empty → 1
      expect(adler32(_enc('a')), 0x00620062);
      expect(adler32(_enc('abc')), 0x024d0127);
      expect(adler32(_enc('Wikipedia')), 0x11e60398);
    });

    test('handles a long input without overflow (the % 65521 reduction)', () {
      final big = Uint8List(10000)..fillRange(0, 10000, 0xff);
      final v = adler32(big);
      expect(v, greaterThan(0));
      expect(v & 0xffffffff, v); // a valid uint32
    });
  });

  group('zlib wrapper (RFC 1950)', () {
    test('round-trips through zlibCompress / zlibDecompress', () {
      final x = _enc('ABAB' * 500);
      final z = zlibCompress(x);
      expect(zlibDecompress(z).toList(), x.toList());
    });
    test('emits the standard 2-byte header (0x78 0x9c)', () {
      final z = zlibCompress(_enc('hello'));
      expect(z[0], 0x78);
      expect(z[1], 0x9c);
    });
    test('throws on a corrupted Adler-32 trailer', () {
      final z = zlibCompress(_enc('hello'));
      final last = z.length - 1;
      z[last] = z[last] ^ 0xff; // corrupt the last checksum byte
      expect(() => zlibDecompress(z), _throwsMatching('adler|checksum'));
    });
    test('throws on a bad zlib header (CM ≠ 8)', () {
      final z = zlibCompress(_enc('hello'));
      z[0] = 0x70; // CM = 0 (not deflate)
      expect(() => zlibDecompress(z), _throwsMatching('header|method'));
    });
  });

  group('zlibDecompress — real dynamic-Huffman zlib stream', () {
    test(
        'decompresses a standard-compressor zlib stream (RFC 1950 wrapper + dynamic DEFLATE)',
        () {
      // natural.zlibB64 is Node zlib's output (0x78 0x9c header +
      // dynamic-Huffman body + Adler-32).
      final out = zlibDecompress(b64ToBytes(natural.zlibB64));
      expect(out.length, natural.plainLen);
      expect(out.toList(), utf8.encode(lorem * 8));
    });
  });
}
