/// Subset a parsed sfnt to the used GIDs, returning new embeddable program bytes:
/// the whole sfnt for `glyf` (FontFile2), or the bare `CFF ` table for `cff`
/// (FontFile3).
library;

import 'dart:typed_data';

import 'subset_cff.dart';
import 'subset_glyf.dart';
import 'truetype_parser.dart';

Uint8List subsetFont(ParsedFont parsed, Set<int> usedGids) {
  if (parsed.glyphFormat == 'cff') {
    final cff = parsed.cff;
    if (cff == null) {
      throw MalformedFontError('cff glyphFormat without a parsed CFF table');
    }
    return subsetCff(cff.programBytes, parsed.numGlyphs, usedGids);
  }
  return subsetGlyf(
    parsed.bytes,
    parsed.tables,
    parsed.indexToLocFormat,
    parsed.numGlyphs,
    usedGids,
  );
}

int _imul32(int a, int b) {
  final ah = (a >>> 16) & 0xffff;
  final al = a & 0xffff;
  final bh = (b >>> 16) & 0xffff;
  final bl = b & 0xffff;
  return ((al * bl) + (((ah * bl + al * bh) & 0xffff) << 16)) & 0xffffffff;
}

/// A deterministic 6-uppercase-letter subset tag derived from the sorted
/// used-GID set (PDF §9.6.4 subset-font `XXXXXX+` prefix).
String subsetTag(Set<int> usedGids) {
  var h = 0x811c9dc5;
  final sorted = usedGids.toList()..sort();
  for (final g in sorted) {
    for (var s = 0; s < 32; s += 8) {
      h ^= (g >>> s) & 0xff;
      h = _imul32(h, 0x01000193);
    }
  }
  final codes = <int>[];
  for (var i = 0; i < 6; i++) {
    codes.add(65 + (h % 26));
    h ~/= 26;
  }
  return String.fromCharCodes(codes);
}
