// Port of packages/pdf/src/bit-io.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/bit_io.dart';
import 'package:test/test.dart';

void main() {
  group('BitWriter / BitReader', () {
    test('round-trips mixed-width LSB-first bit fields', () {
      final w = BitWriter();
      w.writeBits(1, 1);
      w.writeBits(1, 2); // value 1 in 2 bits
      w.writeBits(11, 4); // 0b1011
      w.writeBits(0x1ff, 9);
      final bytes = w.finish();
      final r = BitReader(bytes);
      expect(r.readBits(1), 1);
      expect(r.readBits(2), 1);
      expect(r.readBits(4), 11);
      expect(r.readBits(9), 0x1ff);
    });

    test(
        'writeHuffman packs the code MSB-first (the DEFLATE Huffman bit order)',
        () {
      // A 3-bit code 0b110 must be emitted high-bit-first: bits 1,1,0 into
      // the LSB-first stream → readBit() yields 1, then 1, then 0.
      final w = BitWriter();
      w.writeHuffman(6, 3);
      final r = BitReader(w.finish());
      expect(r.readBit(), 1);
      expect(r.readBit(), 1);
      expect(r.readBit(), 0);
    });

    test(
        'alignToByte + takeBytes copies byte-aligned raw bytes (stored-block path)',
        () {
      final w = BitWriter();
      w.writeBits(5, 3); // 0b101, a partial byte
      w.alignToByte(); // pad to the byte boundary
      final out = w.finish();
      // Append two raw bytes after the aligned partial byte for the reader.
      final buf = Uint8List.fromList([...out, 0xAB, 0xCD]);
      final r = BitReader(buf);
      expect(r.readBits(3), 5);
      r.alignToByte();
      expect(r.takeBytes(2).toList(), [0xAB, 0xCD]);
    });

    test('BitReader throws on a read past the end of input (truncation)', () {
      final r = BitReader(Uint8List.fromList([0x00]));
      r.readBits(8);
      expect(
        () => r.readBits(1),
        throwsA(predicate((e) =>
            RegExp(r'past the end|truncat', caseSensitive: false)
                .hasMatch(e.toString()))),
      );
    });
  });
}
