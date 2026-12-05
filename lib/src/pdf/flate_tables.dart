/// Shared DEFLATE tables (RFC 1951): canonical Huffman builder, fixed code
/// lengths, and length/distance base+extra tables.
library;

/// Assign canonical Huffman codes from per-symbol bit lengths (§3.2.2).
List<int> buildCanonicalCodes(List<int> lengths) {
  var maxLen = 0;
  for (final l in lengths) {
    if (l > maxLen) maxLen = l;
  }
  final blCount = List<int>.filled(maxLen + 1, 0);
  for (final l in lengths) {
    if (l > 0) blCount[l] = blCount[l] + 1;
  }
  final nextCode = List<int>.filled(maxLen + 1, 0);
  var code = 0;
  for (var bits = 1; bits <= maxLen; bits++) {
    code = (code + blCount[bits - 1]) << 1;
    nextCode[bits] = code;
  }
  final codes = List<int>.filled(lengths.length, 0);
  for (var n = 0; n < lengths.length; n++) {
    final len = lengths[n];
    if (len > 0) {
      codes[n] = nextCode[len];
      nextCode[len] = nextCode[len] + 1;
    }
  }
  return codes;
}

/// Fixed literal/length code lengths (§3.2.6), 288 entries.
final List<int> FIXED_LITLEN_LENGTHS = List<int>.unmodifiable(<int>[
  for (var i = 0; i < 288; i++)
    i <= 143 ? 8 : (i <= 255 ? 9 : (i <= 279 ? 7 : 8)),
]);

/// Fixed distance code lengths: 30 codes, all 5 bits.
final List<int> FIXED_DIST_LENGTHS =
    List<int>.unmodifiable(List<int>.filled(30, 5));

/// Length codes 257..285 → base length. Index 0 = code 257.
const List<int> LENGTH_BASE = <int>[
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, //
  67, 83, 99, 115, 131, 163, 195, 227, 258,
];
const List<int> LENGTH_EXTRA = <int>[
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, //
  5, 5, 5, 5, 0,
];

/// Distance codes 0..29 → base distance.
const List<int> DIST_BASE = <int>[
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, //
  769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
];
const List<int> DIST_EXTRA = <int>[
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, //
  11, 11, 12, 12, 13, 13,
];
