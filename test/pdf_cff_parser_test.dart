// Port of packages/pdf/src/cff-parser.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/cff_parser.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

/// Build a CFF INDEX from item byte-arrays (offSize 1).
Uint8List _buildIndex(List<Uint8List> items) {
  if (items.isEmpty) return Uint8List.fromList([0, 0]);
  final offsets = <int>[1];
  var last = 1;
  for (final it in items) {
    last += it.length;
    offsets.add(last);
  }
  return Uint8List.fromList([
    items.length >> 8,
    items.length & 0xff,
    1,
    ...offsets,
    for (final it in items) ...it,
  ]);
}

Uint8List _asciiBytes(String s) => Uint8List.fromList(s.codeUnits);

void main() {
  group('cff INDEX reader', () {
    test("reads a 2-item INDEX's item ranges and end", () {
      final idx = _buildIndex([
        Uint8List.fromList([0xaa]),
        Uint8List.fromList([0xbb, 0xcc]),
      ]);
      final out = readCffIndex(Reader(idx), 0);
      expect(out.items.length, 2);
      final a = out.items[0];
      final b = out.items[1];
      expect(idx.sublist(a.offset, a.offset + a.length), [0xaa]);
      expect(idx.sublist(b.offset, b.offset + b.length), [0xbb, 0xcc]);
      expect(out.end, idx.length);
    });

    test('reads an empty INDEX (count 0) — end is pos+2', () {
      final out = readCffIndex(Reader(Uint8List.fromList([0, 0, 0xff])), 0);
      expect(out.items, isEmpty);
      expect(out.end, 2);
    });
  });

  group('cff Top DICT decode', () {
    test('decodes int operands + collects charset(15)/CharStrings(17)', () {
      final dict = Uint8List.fromList([247, 192, 15, 247, 12, 17]);
      final td = parseTopDict(Reader(dict), 0, dict.length);
      expect(td.charsetOffset, 300);
      expect(td.charStringsOffset, 120);
      expect(td.ros, isNull);
    });

    test('detects ROS (operator 12 30) → captures the 3 operands', () {
      final dict = Uint8List.fromList(
          [139 + 50, 139 + 60, 139 + 0, 12, 30, 139 + 7, 17]);
      final td = parseTopDict(Reader(dict), 0, dict.length);
      expect(td.ros, isNotNull);
      expect(td.ros!.registrySid, 50);
      expect(td.ros!.orderingSid, 60);
      expect(td.ros!.supplement, 0);
      expect(td.charStringsOffset, 7);
    });
  });

  group('cff charset (GID→CID)', () {
    test('format 0: each GID 1..N-1 gets its explicit SID/CID', () {
      final bytes = Uint8List.fromList([0, 0, 5, 0, 6, 0, 7]);
      final map = parseCharset(Reader(bytes), 0, 4);
      expect(map[1], 5);
      expect(map[2], 6);
      expect(map[3], 7);
      expect(map.containsKey(0), isFalse);
    });

    test('format 1: ranges of (first SID u16, nLeft u8)', () {
      final map = parseCharset(Reader(Uint8List.fromList([1, 0, 10, 2])), 0, 4);
      expect([map[1], map[2], map[3]], [10, 11, 12]);
    });

    test('format 2: ranges of (first SID u16, nLeft u16)', () {
      final map =
          parseCharset(Reader(Uint8List.fromList([2, 0, 20, 0, 2])), 0, 4);
      expect([map[1], map[2], map[3]], [20, 21, 22]);
    });
  });

  group('cff String INDEX SID resolution', () {
    test('resolves a custom SID (>=391) from the String INDEX', () {
      final strIndex =
          _buildIndex([_asciiBytes('Adobe'), _asciiBytes('Japan1')]);
      final r = Reader(strIndex);
      final idx = readCffIndex(r, 0);
      expect(resolveStringSid(r, idx, 391), 'Adobe');
      expect(resolveStringSid(r, idx, 392), 'Japan1');
    });

    test('throws on a standard-string SID (<391) — unsupported ROS string', () {
      final r = Reader(_buildIndex([]));
      final idx = readCffIndex(r, 0);
      expect(
        () => resolveStringSid(r, idx, 5),
        throwsA(predicate(
            (Object? e) => e.toString().contains('standard-string SID'))),
      );
    });
  });

  test('parseCff is a bound public function', () {
    expect(parseCff, isA<Function>());
  });
}
