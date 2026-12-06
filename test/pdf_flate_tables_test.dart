// Port of packages/pdf/src/flate-tables.test.ts.
import 'package:taleweaver/src/pdf/flate_tables.dart';
import 'package:test/test.dart';

void main() {
  group('buildCanonicalCodes (RFC 1951 §3.2.2)', () {
    test("matches the spec's worked example", () {
      // RFC 1951 §3.2.2 example: lengths [3,3,3,3,3,2,4,4] → codes
      // [010,011,100,101,110,00,1110,1111].
      final codes = buildCanonicalCodes([3, 3, 3, 3, 3, 2, 4, 4]);
      expect(codes, [2, 3, 4, 5, 6, 0, 14, 15]);
    });
    test('assigns code 0 to a zero-length (absent) symbol', () {
      expect(buildCanonicalCodes([0, 1, 1]), [0, 0, 1]);
    });
  });

  group('fixed-Huffman tables (RFC 1951 §3.2.6)', () {
    test('literal/length lengths: 0–143→8, 144–255→9, 256–279→7, 280–287→8',
        () {
      expect(FIXED_LITLEN_LENGTHS.length, 288);
      expect(FIXED_LITLEN_LENGTHS[0], 8);
      expect(FIXED_LITLEN_LENGTHS[143], 8);
      expect(FIXED_LITLEN_LENGTHS[144], 9);
      expect(FIXED_LITLEN_LENGTHS[255], 9);
      expect(FIXED_LITLEN_LENGTHS[256], 7);
      expect(FIXED_LITLEN_LENGTHS[279], 7);
      expect(FIXED_LITLEN_LENGTHS[280], 8);
      expect(FIXED_LITLEN_LENGTHS[287], 8);
      // The canonical fixed code for literal 0 is 0x30 (00110000), 8 bits.
      expect(buildCanonicalCodes(FIXED_LITLEN_LENGTHS)[0], 0x30);
      // literal 65 ('A') → 0x30 + 65 = 0x71.
      expect(buildCanonicalCodes(FIXED_LITLEN_LENGTHS)[65], 0x71);
      // end-of-block code 256 → 0 (7 bits).
      expect(buildCanonicalCodes(FIXED_LITLEN_LENGTHS)[256], 0);
    });
    test('distance lengths: all 30 codes are 5 bits', () {
      expect(FIXED_DIST_LENGTHS.length, 30);
      expect(FIXED_DIST_LENGTHS.every((l) => l == 5), isTrue);
    });
  });

  group('length/distance base+extra tables (RFC 1951 §3.2.5)', () {
    test(
        'length code 257 → base 3 / 0 extra; 285 → base 258 / 0 extra; 265 → base 11 / 1 extra',
        () {
      expect(LENGTH_BASE[0], 3); // code 257
      expect(LENGTH_EXTRA[0], 0);
      expect(LENGTH_BASE[28], 258); // code 285
      expect(LENGTH_EXTRA[28], 0);
      expect(LENGTH_BASE[8], 11); // code 265
      expect(LENGTH_EXTRA[8], 1);
      expect(LENGTH_BASE.length, 29);
    });
    test('distance code 0 → base 1 / 0 extra; 29 → base 24577 / 13 extra', () {
      expect(DIST_BASE[0], 1);
      expect(DIST_EXTRA[0], 0);
      expect(DIST_BASE[29], 24577);
      expect(DIST_EXTRA[29], 13);
      expect(DIST_BASE.length, 30);
    });
  });
}
