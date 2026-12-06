// Port of packages/pdf/src/subset-cff.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/cff_parser.dart';
import 'package:taleweaver/src/pdf/subset_cff.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

/// Pull the bare `CFF ` bytes out of a built OTF.
Uint8List _cffOf(Uint8List otf) {
  final rec = parseSfnt(otf).tables['CFF ']!;
  return Uint8List.sublistView(otf, rec.offset, rec.offset + rec.length);
}

Uint8List _u8(List<int> b) => Uint8List.fromList(b);

Matcher _throwsMatching(RegExp p) => throwsA(
    predicate((Object? e) => p.hasMatch(e.toString()), 'error /${p.pattern}/'));

DictEntry? _find(List<DictEntry> entries, int op) {
  for (final e in entries) {
    if (e.op == op) return e;
  }
  return null;
}

void main() {
  group('decodeDict', () {
    test(
        'decodes operators with their operands (charset op 15, CharStrings op 17)',
        () {
      final dict = _u8([28, 0, 100, 15, 28, 0, 200, 17]);
      final entries = decodeDict(Reader(dict), 0, dict.length);
      expect(_find(entries, 15)?.operands, [100]);
      expect(_find(entries, 17)?.operands, [200]);
      expect(_find(entries, 15)?.operandBytes, [28, 0, 100]);
    });

    test('decodes escape operators as 1200 + b1 (ROS = 1230)', () {
      final dict = _u8([28, 1, 135, 28, 1, 136, 139, 12, 30]);
      final entries = decodeDict(Reader(dict), 0, dict.length);
      expect(_find(entries, 1230)?.operands, [391, 392, 0]);
    });

    test(
        "preserves a real-number operand's raw bytes verbatim (FontMatrix-style)",
        () {
      final dict = _u8([30, 0x0a, 0x00, 0x1f, 12, 7]);
      final entries = decodeDict(Reader(dict), 0, dict.length);
      expect(_find(entries, 1207)?.operandBytes, [30, 0x0a, 0x00, 0x1f]);
    });
  });

  group('locateCffStructures (non-CID-keyed)', () {
    test('locates charset + CharStrings ranges in a non-CID OTF', () {
      final cff = _cffOf(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: false)));
      final loc = locateCffStructures(cff, 3);
      expect(loc.isCidKeyed, isFalse);
      expect(loc.charStrings.items.length, 3);
      expect(loc.charset?.length, greaterThan(0));
      expect(loc.fdArray, isNull);
    });
  });

  group('locateCffStructures (CID-keyed without FDArray)', () {
    test(
        'throws on a CID-keyed CFF lacking FDArray/FDSelect (real CID fonts always have them)',
        () {
      final cff = _cffOf(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: true)));
      expect(() => locateCffStructures(cff, 3),
          _throwsMatching(RegExp('FDArray|FDSelect')));
    });
  });

  group('CFF length helpers (byte-math)', () {
    test('charsetLength format 0', () {
      expect(charsetLength(Reader(_u8([0, 0, 1, 0, 2])), 0, 3), 5);
    });
    test('charsetLength format 1 (range: first u16 + nLeft u8)', () {
      expect(charsetLength(Reader(_u8([1, 0, 1, 1])), 0, 3), 4);
    });
    test('charsetLength format 2 (range: first u16 + nLeft u16)', () {
      expect(charsetLength(Reader(_u8([2, 0, 1, 0, 1])), 0, 3), 5);
    });
    test('encodingLength format 0 (nCodes codes)', () {
      expect(encodingLength(Reader(_u8([0, 2, 10, 20])), 0), 4);
    });
    test('encodingLength format 1 (nRanges ranges)', () {
      expect(encodingLength(Reader(_u8([1, 1, 5, 3])), 0), 4);
    });
    test('encodingLength with supplement bit (0x80)', () {
      expect(encodingLength(Reader(_u8([0x80, 1, 10, 1, 20, 0, 5])), 0), 7);
    });
    test('fdselectLength format 0 (one FD index per glyph)', () {
      expect(fdselectLength(Reader(_u8([0, 0, 0, 0])), 0, 3), 4);
    });
    test('fdselectLength format 3 (nRanges + sentinel)', () {
      expect(fdselectLength(Reader(_u8([3, 0, 1, 0, 0, 0, 0, 3])), 0, 3), 8);
    });
  });

  group('encodeCffIndex', () {
    test('round-trips items through readCffIndex', () {
      final items = [
        _u8([1, 2, 3]),
        _u8([0x0e]),
        _u8([9, 9]),
      ];
      final bytes = encodeCffIndex(items);
      final idx = readCffIndex(Reader(bytes), 0);
      expect(idx.items.length, 3);
      List<int> slice(int i) {
        final it = idx.items[i];
        return bytes.sublist(it.offset, it.offset + it.length);
      }

      expect(slice(0), [1, 2, 3]);
      expect(slice(1), [0x0e]);
      expect(slice(2), [9, 9]);
      expect(idx.end, bytes.length);
    });

    test('encodes a zero-item INDEX as [0,0]', () {
      expect(encodeCffIndex(const []), [0, 0]);
    });

    test(
        'selects an offSize large enough for the data (>255 bytes ⇒ offSize 2)',
        () {
      final bytes = encodeCffIndex([Uint8List(300)]);
      final idx = readCffIndex(Reader(bytes), 0);
      expect(idx.items.length, 1);
      expect(idx.items[0].length, 300);
    });
  });

  group('rebuildCharStrings', () {
    test(
        'keeps used charstrings verbatim and replaces unused with a single endchar',
        () {
      final cff = _cffOf(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 4, cidKeyed: false)));
      final loc = locateCffStructures(cff, 4);
      final items = rebuildCharStrings(cff, loc.charStrings, {1});
      expect(items.length, 4);
      expect(items[0], [0x0e]);
      final orig = loc.charStrings.items[1];
      expect(items[1], cff.sublist(orig.offset, orig.offset + orig.length));
    });
  });

  group('subsetCff (full canonical re-emit)', () {
    test(
        'non-CID: rebuilt CFF re-parses, CharStrings count preserved, unused→endchar, smaller',
        () {
      final full = _cffOf(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 4, cidKeyed: false)));
      final sub = subsetCff(full, 4, {0, 1});
      final info = parseCff(sub, 0, sub.length, 4);
      expect(info.isCidKeyed, isFalse);
      final loc = locateCffStructures(sub, 4);
      List<int> cs(int gid) {
        final it = loc.charStrings.items[gid];
        return sub.sublist(it.offset, it.offset + it.length);
      }

      expect(cs(2), [0x0e]);
      expect(cs(3), [0x0e]);
      expect(loc.charStrings.items.length, 4);
    });

    test(
        'CID-keyed WITHOUT FDArray: subsetCff throws (a real CID-keyed CFF always has FDArray/FDSelect)',
        () {
      final full = _cffOf(buildTestOtf(
          const BuildTestOtfOpts(numGlyphs: 4, cidKeyed: true, cidBase: 10)));
      expect(() => subsetCff(full, 4, {0, 2}),
          _throwsMatching(RegExp('FDArray|FDSelect')));
    });

    test(
        'CID-keyed WITH FDArray/FDSelect/Private + FontMatrix: relocates structures, preserves reals',
        () {
      final full = _cffOf(buildTestOtf(const BuildTestOtfOpts(
        numGlyphs: 4,
        cidKeyed: true,
        cidBase: 10,
        withFdArray: true,
      )));
      final sub = subsetCff(full, 4, {0, 2});
      final info = parseCff(sub, 0, sub.length, 4);
      expect(info.isCidKeyed, isTrue);
      expect(info.gidToCid?[2], 11);
      final loc = locateCffStructures(sub, 4);
      expect(loc.fdArray?.items.length, 1);
      expect(loc.fdSelect?.length, 1 + 4);
      expect(sub[loc.fdSelect!.offset], 0);
      expect(loc.fdPrivates?.length, 1);
      final subFm = _find(loc.topDict, 1207);
      final fullFm = _find(locateCffStructures(full, 4).topDict, 1207);
      expect(subFm, isNotNull);
      expect(subFm!.operandBytes, fullFm!.operandBytes);
    });

    test(
        'produces a strictly smaller CFF than the full table for a sparse subset',
        () {
      final full = _cffOf(
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 8, cidKeyed: false)));
      final sub = subsetCff(full, 8, {0, 1});
      expect(sub.length, lessThan(full.length));
    });

    test(
        'non-CID WITH a top-level Private DICT: relocates the Private + rewrites op-18',
        () {
      final full = _cffOf(buildTestOtf(const BuildTestOtfOpts(
          numGlyphs: 4, cidKeyed: false, withTopPrivate: true)));
      final sub = subsetCff(full, 4, {1});
      final info = parseCff(sub, 0, sub.length, 4);
      expect(info.isCidKeyed, isFalse);
      final loc = locateCffStructures(sub, 4);
      expect(loc.topPrivate, isNotNull);
      expect(loc.topPrivate?.size, 4);
      expect(loc.charStrings.items.length, 4);
    });
  });
}
