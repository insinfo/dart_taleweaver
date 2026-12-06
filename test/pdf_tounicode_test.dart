// Port of packages/pdf/src/tounicode.test.ts.
import 'package:taleweaver/src/pdf/tounicode.dart';
import 'package:test/test.dart';

void main() {
  group('buildToUnicodeCMap', () {
    test('emits the standard CMap skeleton + a bfchar block', () {
      final cmap = buildToUnicodeCMap({1: 'A'});
      expect(cmap, contains('/CIDInit /ProcSet findresource begin'));
      expect(cmap, contains('begincmap'));
      expect(
        cmap,
        contains(
          '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def',
        ),
      );
      expect(cmap, contains('/CMapName /Adobe-Identity-UCS def'));
      expect(cmap, contains('/CMapType 2 def'));
      expect(cmap, contains('1 begincodespacerange'));
      expect(cmap, contains('<0000> <FFFF>'));
      expect(cmap, contains('endcodespacerange'));
      expect(cmap, matches(RegExp(r'\d+ beginbfchar')));
      expect(cmap, contains('endbfchar'));
      expect(cmap, contains('endcmap'));
      expect(cmap, contains('currentdict /CMap defineresource pop'));
      expect(cmap, matches(RegExp(r'end\nend')));
    });

    test(
        'maps a BMP single char to its 4-digit UTF-16BE scalar, CID zero-padded '
        'to 4 hex digits', () {
      final cmap = buildToUnicodeCMap({1: 'A'});
      // CID 1 → <0001>, 'A' = U+0041 → <0041>
      expect(cmap, contains('<0001> <0041>'));
    });

    test(
        'concatenates UTF-16BE code units for a multi-char ligature (no '
        'surrogate involved)', () {
      final cmap = buildToUnicodeCMap({2: 'fi'});
      // CID 2 → <0002>, "fi" = U+0066 U+0069 → <00660069>
      expect(cmap, contains('<0002> <00660069>'));
    });

    test(
        'emits an astral scalar as a UTF-16BE SURROGATE PAIR, not a 4-byte '
        'UCS-4 value', () {
      final cmap = buildToUnicodeCMap({3: '\u{1F600}'});
      // CID 3 → <0003>, U+1F600 → surrogate pair D83D DE00 (NOT 0001F600)
      expect(cmap, contains('<0003> <D83DDE00>'));
      expect(cmap, isNot(contains('0001F600')));
    });

    test('preserves Map insertion order in the bfchar block', () {
      final cmap = buildToUnicodeCMap({1: 'A', 2: 'fi', 3: '\u{1F600}'});
      final iA = cmap.indexOf('<0001> <0041>');
      final iFi = cmap.indexOf('<0002> <00660069>');
      final iEmoji = cmap.indexOf('<0003> <D83DDE00>');
      expect(iA, greaterThanOrEqualTo(0));
      expect(iFi, greaterThan(iA));
      expect(iEmoji, greaterThan(iFi));
    });

    test(
        'chunks >100 entries into multiple beginbfchar/endbfchar blocks (≤100 '
        'per block)', () {
      final entries = <int, String>{};
      for (var i = 1; i <= 150; i++) {
        entries[i] = String.fromCharCode(0x40 + (i % 26));
      }
      final cmap = buildToUnicodeCMap(entries);

      // At least two beginbfchar tokens (150 entries → 100 + 50).
      final blockCount = RegExp('beginbfchar').allMatches(cmap).length;
      expect(blockCount, greaterThanOrEqualTo(2));
      // Matching number of endbfchar tokens.
      expect(RegExp('endbfchar').allMatches(cmap).length, blockCount);

      // No single block declares more than 100 entries.
      for (final m in RegExp(r'(\d+) beginbfchar').allMatches(cmap)) {
        expect(int.parse(m.group(1)!), lessThanOrEqualTo(100));
      }

      // Every entry is present.
      for (final e in entries.entries) {
        final cidHex = e.key.toRadixString(16).toUpperCase().padLeft(4, '0');
        final uniHex = e.value
            .codeUnitAt(0)
            .toRadixString(16)
            .toUpperCase()
            .padLeft(4, '0');
        expect(cmap, contains('<$cidHex> <$uniHex>'));
      }
    });
  });
}
