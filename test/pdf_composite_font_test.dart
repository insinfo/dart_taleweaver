// Port of packages/pdf/src/composite-font.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/composite_font.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

FontDescriptor _descriptor({
  double italicAngle = 0,
  String fontName = 'AAAAAA+TestFont',
}) =>
    FontDescriptor(
      flags: 32,
      fontBBox: const [-200, -250, 1000, 900],
      italicAngle: italicAngle,
      ascent: 750,
      descent: -250,
      capHeight: 700,
      stemV: 80,
      fontName: fontName,
    );

/// A minimal, deterministic CompositeFontData for the graph-emission test.
CompositeFontData _makeData({
  String baseFont = 'AAAAAA+TestFont',
  FontDescriptor? descriptor,
}) =>
    CompositeFontData(
      baseFont: baseFont,
      // "\0\1\0\0TEST"
      programBytes:
          Uint8List.fromList([0x00, 0x01, 0x00, 0x00, 0x54, 0x45, 0x53, 0x54]),
      descriptor: descriptor ?? _descriptor(),
      widths: const {65: 540},
      defaultWidth: 1000,
      cidToUnicode: const {65: 'A'},
      embed: const TrueTypeEmbed(),
    );

/// Emit [data] then close out a valid PDF so the graph is parse-back-able.
(ParsedPdf, int) _emit(CompositeFontData data) {
  final writer = PdfWriter();
  final t0Id = writeCompositeFontObjects(data, writer);
  final rootId = writer.allocate();
  writer.writeObject(rootId, '<< /Type /Catalog >>');
  return (parsePdf(writer.finish(rootId)), t0Id);
}

int _ref(String body, RegExp re) => int.parse(re.firstMatch(body)!.group(1)!);

final _descRe = RegExp(r'/DescendantFonts \[(\d+) 0 R\]');
final _fdRe = RegExp(r'/FontDescriptor (\d+) 0 R');

void main() {
  group('writeCompositeFontObjects (shared composite-font object graph)', () {
    test(
        'writes a Type0/CIDFontType2 graph with embedded FontFile2, /W, '
        'descriptor, ToUnicode', () {
      final data = _makeData();
      final (pdf, t0Id) = _emit(data);

      // --- Type0 root font ---
      final t0 = pdf.object(t0Id) ?? '';
      expect(t0, contains('/Type /Font'));
      expect(t0, contains('/Subtype /Type0'));
      expect(t0, contains('/Encoding /Identity-H'));
      expect(t0, matches(RegExp(r'/DescendantFonts \[\d+ 0 R\]')));
      expect(t0, matches(RegExp(r'/ToUnicode \d+ 0 R')));
      expect(t0, contains('/BaseFont /AAAAAA+TestFont'));

      // --- CIDFontType2 descendant ---
      expect(_descRe.hasMatch(t0), isTrue);
      final desc = pdf.object(_ref(t0, _descRe)) ?? '';
      expect(desc, contains('/Type /Font'));
      expect(desc, contains('/Subtype /CIDFontType2'));
      expect(desc, contains('/CIDToGIDMap /Identity'));
      expect(
        desc,
        matches(RegExp(
            r'/CIDSystemInfo << /Registry \(Adobe\) /Ordering \(Identity\) /Supplement 0 >>')),
      );
      expect(desc, matches(RegExp(r'/FontDescriptor \d+ 0 R')));
      expect(desc, matches(RegExp(r'/DW 1000')));
      // /W array in the per-cid `[ cid [w] ]` form.
      expect(desc, matches(RegExp(r'/W \[[^\n]*\b65 \[540\]')));

      // --- FontDescriptor ---
      expect(_fdRe.hasMatch(desc), isTrue);
      final fd = pdf.object(_ref(desc, _fdRe)) ?? '';
      expect(fd, contains('/Type /FontDescriptor'));
      expect(fd, contains('/FontName /AAAAAA+TestFont'));
      expect(fd, matches(RegExp(r'/Flags 32')));
      expect(fd, matches(RegExp(r'/FontBBox \[-200 -250 1000 900\]')));
      expect(fd, contains('/ItalicAngle 0'));
      expect(fd, matches(RegExp(r'/Ascent 750')));
      expect(fd, matches(RegExp(r'/Descent -250')));
      expect(fd, matches(RegExp(r'/CapHeight 700')));
      expect(fd, matches(RegExp(r'/StemV 80')));
      expect(fd, matches(RegExp(r'/FontFile2 \d+ 0 R')));

      // --- FontFile2 stream: payload byte-equals programBytes, /Length1 ---
      final ff = pdf.streamObject(_ref(fd, RegExp(r'/FontFile2 (\d+) 0 R')));
      expect(ff, isNotNull);
      expect(ff!.dict, contains('/Length1 ${data.programBytes.length}'));
      expect(ff.payload, data.programBytes);

      // --- ToUnicode stream: maps cid 65 → "A" (<0041> <0041>) ---
      final tu = pdf.streamObject(_ref(t0, RegExp(r'/ToUnicode (\d+) 0 R')));
      expect(tu, isNotNull);
      final tuText = decodeLatin1(tu!.payload);
      expect(tuText, contains('begincmap'));
      expect(tuText, contains('<0000> <FFFF>'));
      expect(tuText, contains('<0041> <0041>'));
    });

    test('accepts a non-zero italicAngle (the type is `number`, not `0`)', () {
      final (pdf, t0Id) =
          _emit(_makeData(descriptor: _descriptor(italicAngle: -12)));
      final t0 = pdf.object(t0Id) ?? '';
      final desc = pdf.object(_ref(t0, _descRe)) ?? '';
      final fd = pdf.object(_ref(desc, _fdRe)) ?? '';
      expect(fd, contains('/ItalicAngle -12'));
    });

    test(
        'escapes PDF Name delimiters in baseFont/fontName (no syntax '
        'injection)', () {
      // Regular chars pass through; delimiters/whitespace/'#' and non-ASCII
      // become #HH per PDF §7.3.5.
      expect(sanitizePdfName('Plain-Font_1.0'), 'Plain-Font_1.0');
      expect(sanitizePdfName('Evil) /Type /Catalog'),
          'Evil#29#20#2FType#20#2FCatalog');
      expect(sanitizePdfName('a#b'), 'a#23b');

      // A hostile font name carrying `)` + `>>` must NOT break dict syntax.
      const hostile = 'X)>> /Evil';
      final (pdf, t0Id) = _emit(_makeData(
        baseFont: hostile,
        descriptor: _descriptor(fontName: hostile),
      ));
      final t0 = pdf.object(t0Id) ?? '';
      final escaped = sanitizePdfName(hostile); // "X#29#3E#3E#20#2FEvil"
      expect(t0, contains('/BaseFont /$escaped'));
      // The raw injection string must NOT appear verbatim in the Type0 dict.
      expect(t0, isNot(contains(') >>')));
      final desc = pdf.object(_ref(t0, _descRe)) ?? '';
      expect(desc, contains('/BaseFont /$escaped'));
      final fd = pdf.object(_ref(desc, _fdRe)) ?? '';
      expect(fd, contains('/FontName /$escaped'));
    });

    test(
        'CFF embed: emits CIDFontType0 + FontFile3 (/CIDFontType0C), no '
        'CIDToGIDMap, ROS CIDSystemInfo', () {
      final data = CompositeFontData(
        baseFont: 'TestCFF',
        programBytes: Uint8List.fromList([1, 0, 4, 1]),
        descriptor: const FontDescriptor(
          flags: 4,
          fontBBox: [0, 0, 1000, 1000],
          italicAngle: 0,
          ascent: 800,
          descent: -200,
          capHeight: 700,
          stemV: 80,
          fontName: 'TestCFF',
        ),
        widths: const {5: 600},
        defaultWidth: 1000,
        cidToUnicode: const {5: 'A'},
        embed: const CffEmbed(CffCidSystemInfo(
          registry: 'Adobe',
          ordering: 'Identity',
          supplement: 0,
        )),
      );
      final (pdf, t0Id) = _emit(data);

      final t0 = pdf.object(t0Id) ?? '';
      final cidBody = pdf.object(_ref(t0, _descRe)) ?? '';
      final fdBody = pdf.object(_ref(cidBody, _fdRe)) ?? '';

      expect(cidBody, matches(RegExp(r'/Subtype /CIDFontType0\b')));
      expect(cidBody, isNot(matches(RegExp('CIDToGIDMap'))));
      expect(
        cidBody,
        matches(RegExp(
            r'/CIDSystemInfo << /Registry \(Adobe\) /Ordering \(Identity\) /Supplement 0 >>')),
      );
      // per-CID widths still emitted on the CFF descendant.
      expect(cidBody, matches(RegExp(r'/DW 1000')));
      expect(cidBody, matches(RegExp(r'/W \[ 5 \[600\] \]')));
      expect(fdBody, matches(RegExp(r'/FontFile3 \d+ 0 R')));
      expect(fdBody, isNot(matches(RegExp(r'/FontFile2'))));

      // FontFile3 carries /Subtype /CIDFontType0C and the raw program bytes,
      // and NOT /Length1 (that key is FontFile2-only).
      final ff =
          pdf.streamObject(_ref(fdBody, RegExp(r'/FontFile3 (\d+) 0 R')));
      expect(ff, isNotNull);
      expect(ff!.dict, contains('/Subtype /CIDFontType0C'));
      expect(ff.dict, isNot(contains('/Length1')));
      expect(ff.payload, data.programBytes);
    });
  });
}
