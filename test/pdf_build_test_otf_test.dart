// Port of packages/pdf/src/build-test-otf.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/cff_parser.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

TableRecord _locateTable(Uint8List bytes, String tag) {
  final r = Reader(bytes);
  final n = r.u16(4);
  for (var i = 0; i < n; i++) {
    final e = 12 + i * 16;
    if (r.tag(e) == tag) return TableRecord(r.u32(e + 8), r.u32(e + 12));
  }
  throw StateError('table $tag not found');
}

void main() {
  group('buildTestOtf fixture', () {
    test(
        'non-CID-keyed OTF: OTTO version, a `CFF ` table, parseCff says not CID-keyed',
        () {
      final otf =
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: false));
      expect(Reader(otf).u32(0), 0x4f54544f);
      final cff = _locateTable(otf, 'CFF ');
      final info = parseCff(otf, cff.offset, cff.length, 3);
      expect(info.isCidKeyed, isFalse);
    });

    test('CID-keyed OTF: parseCff builds gidToCid (GID1→CID5…) + ROS', () {
      final otf = buildTestOtf(const BuildTestOtfOpts(
        numGlyphs: 3,
        cidKeyed: true,
        cidBase: 5,
        registry: 'Adobe',
        ordering: 'Identity',
      ));
      final cff = _locateTable(otf, 'CFF ');
      final info = parseCff(otf, cff.offset, cff.length, 3);
      expect(info.isCidKeyed, isTrue);
      expect(info.gidToCid?[1], 5);
      expect(info.gidToCid?[2], 6);
      expect(info.ros?.registry, 'Adobe');
      expect(info.ros?.ordering, 'Identity');
      expect(info.ros?.supplement, 0);
    });

    test(
        'emits an empty Global Subr INDEX immediately after the String INDEX (CFF spec)',
        () {
      final otf =
          buildTestOtf(const BuildTestOtfOpts(numGlyphs: 3, cidKeyed: false));
      final parsed = parseSfnt(otf);
      final cffRec = parsed.tables['CFF ']!;
      final cff = Uint8List.sublistView(
          otf, cffRec.offset, cffRec.offset + cffRec.length);
      final r = Reader(cff);
      final hdrSize = r.u8(2);
      final nameIndex = readCffIndex(r, hdrSize);
      final topDictIndex = readCffIndex(r, nameIndex.end);
      final stringIndex = readCffIndex(r, topDictIndex.end);
      final globalSubrIndex = readCffIndex(r, stringIndex.end);
      expect(globalSubrIndex.items.length, 0);
      final top = topDictIndex.items[0];
      final td = parseTopDict(r, top.offset, top.offset + top.length);
      expect(globalSubrIndex.end, td.charsetOffset);
    });
  });
}
