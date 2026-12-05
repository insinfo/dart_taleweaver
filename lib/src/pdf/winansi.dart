/// WinAnsiEncoding (= Windows-1252): one byte per character for the standard-14
/// simple fonts (Helvetica/Times/Courier).
library;

import 'dart:typed_data';

const int _question = 0x3f;

/// Unicode codepoint → WinAnsi byte for the printable 0x80–0x9F block.
const Map<int, int> _win1252High = {
  0x20ac: 0x80, // € euro
  0x201a: 0x82, // ‚ single low quote
  0x0192: 0x83, // ƒ florin
  0x201e: 0x84, // „ double low quote
  0x2026: 0x85, // … ellipsis
  0x2020: 0x86, // † dagger
  0x2021: 0x87, // ‡ double dagger
  0x02c6: 0x88, // ˆ modifier circumflex
  0x2030: 0x89, // ‰ per mille
  0x0160: 0x8a, // Š
  0x2039: 0x8b, // ‹ single left guillemet
  0x0152: 0x8c, // Œ ligature
  0x017d: 0x8e, // Ž
  0x2018: 0x91, // ‘ left single quote
  0x2019: 0x92, // ’ right single quote
  0x201c: 0x93, // “ left double quote
  0x201d: 0x94, // ” right double quote
  0x2022: 0x95, // • bullet
  0x2013: 0x96, // – en dash
  0x2014: 0x97, // — em dash
  0x02dc: 0x98, // ˜ small tilde
  0x2122: 0x99, // ™ trademark
  0x0161: 0x9a, // š
  0x203a: 0x9b, // › single right guillemet
  0x0153: 0x9c, // œ ligature
  0x017e: 0x9e, // ž
  0x0178: 0x9f, // Ÿ
};

class WinAnsiResult {
  final Uint8List bytes;

  /// Count of codepoints that fell outside WinAnsi coverage (mapped to '?').
  final int dropped;

  const WinAnsiResult({required this.bytes, required this.dropped});
}

WinAnsiResult encodeWinAnsi(String text) {
  final out = <int>[];
  var dropped = 0;
  for (final cp in text.runes) {
    if ((cp >= 0x20 && cp <= 0x7e) || (cp >= 0xa0 && cp <= 0xff)) {
      out.add(cp);
      continue;
    }
    final high = _win1252High[cp];
    if (high != null) {
      out.add(high);
      continue;
    }
    out.add(_question);
    dropped++;
  }
  return WinAnsiResult(bytes: Uint8List.fromList(out), dropped: dropped);
}
