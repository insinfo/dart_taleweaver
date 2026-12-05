/// Build a PDF `/ToUnicode` CMap (PDF §9.10.3) mapping each CID (under
/// Identity-H encoding) to its Unicode text (UTF-16BE).
library;

String _cidHex(int cid) =>
    (cid & 0xffff).toRadixString(16).toUpperCase().padLeft(4, '0');

String _utf16beHex(String s) {
  final sb = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    sb.write(
      (s.codeUnitAt(i) & 0xffff)
          .toRadixString(16)
          .toUpperCase()
          .padLeft(4, '0'),
    );
  }
  return sb.toString();
}

/// Max bfchar entries per block, per the CMap spec.
const int _bfcharChunk = 100;

/// Build the `/ToUnicode` CMap text for the given CID → Unicode entries.
/// Entries are emitted in map insertion order, chunked into
/// `beginbfchar`/`endbfchar` blocks of at most 100 entries each.
String buildToUnicodeCMap(Map<int, String> entries) {
  final all = <String>[];
  for (final e in entries.entries) {
    all.add('<${_cidHex(e.key)}> <${_utf16beHex(e.value)}>');
  }

  final bfBlocks = StringBuffer();
  for (var i = 0; i < all.length; i += _bfcharChunk) {
    final end = i + _bfcharChunk < all.length ? i + _bfcharChunk : all.length;
    final chunk = all.sublist(i, end);
    bfBlocks
      ..write('${chunk.length} beginbfchar\n')
      ..write(chunk.join('\n'))
      ..write('\nendbfchar\n');
  }

  return '/CIDInit /ProcSet findresource begin\n'
      '12 dict begin\n'
      'begincmap\n'
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n'
      '/CMapName /Adobe-Identity-UCS def\n'
      '/CMapType 2 def\n'
      '1 begincodespacerange\n'
      '<0000> <FFFF>\n'
      'endcodespacerange\n'
      '${bfBlocks.toString()}'
      'endcmap\n'
      'CMapName currentdict /CMap defineresource pop\n'
      'end\n'
      'end\n';
}
