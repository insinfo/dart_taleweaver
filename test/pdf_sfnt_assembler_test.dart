// Port of packages/pdf/src/sfnt-assembler.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/sfnt_assembler.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

void main() {
  group('assembleSfnt', () {
    test(
        'produces a parseable sfnt: directory offsets/lengths address 4-byte-aligned bodies',
        () {
      final src = buildTestSfnt(const BuildTestSfntOpts(
        unitsPerEm: 1000,
        numGlyphs: 3,
        hMetrics: [HMetric(advanceWidth: 500, lsb: 0)],
        numberOfHMetrics: 1,
        ascender: 800,
        descender: -200,
        xMin: 0,
        yMin: -200,
        xMax: 500,
        yMax: 800,
        macStyle: 0,
      ));
      final srcParsed = parseSfnt(src);
      final entries = srcParsed.tables.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      final tables = [
        for (final e in entries)
          SfntTableOut(
            tag: e.key,
            body: Uint8List.sublistView(
                src, e.value.offset, e.value.offset + e.value.length),
          ),
      ];
      final parsed = parseSfnt(assembleSfnt(0x00010000, tables));
      expect(parsed.numGlyphs, 3);
      expect(parsed.unitsPerEm, 1000);
      expect(parsed.advanceOf(0), 500);
    });

    test(
        'pads an odd-length body to a 4-byte boundary without corrupting the next table',
        () {
      final out = assembleSfnt(0x00010000, [
        SfntTableOut(tag: 'AAAA', body: Uint8List.fromList([1, 2, 3])),
        SfntTableOut(tag: 'BBBB', body: Uint8List.fromList([9, 9, 9, 9])),
      ]);
      final view = ByteData.sublistView(out);
      final numTables = view.getUint16(4);
      expect(numTables, 2);
      var bOffset = -1;
      var bLength = -1;
      for (var i = 0; i < numTables; i++) {
        final entry = 12 + i * 16;
        final tag = String.fromCharCodes(out.sublist(entry, entry + 4));
        if (tag == 'BBBB') {
          bOffset = view.getUint32(entry + 8);
          bLength = view.getUint32(entry + 12);
        }
      }
      expect(bOffset % 4, 0);
      expect(bLength, 4);
      expect(out.sublist(bOffset, bOffset + 4), [9, 9, 9, 9]);
    });
  });
}
