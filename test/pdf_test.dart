import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/used_style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:taleweaver/src/pdf/mock_embedded_font_provider.dart';
import 'package:taleweaver/src/pdf/mock_image_provider.dart';
import 'package:taleweaver/src/pdf/subset_cff.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart' show Reader;
import 'package:test/test.dart';

// ── Test helpers ──────────────────────────────────────────────────────────

ComputedStyle _makeStyle({
  String fontFamily = 'sans-serif',
  double fontSize = 12,
  FontWeight fontWeight = FontWeight.normal,
  FontStyle fontStyle = FontStyle.normal,
  String color = '#000000',
  String backgroundColor = 'transparent',
  bool underline = false,
  bool lineThrough = false,
}) =>
    ComputedStyle(
      display: Display.block,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      inlineSize: const LengthOrAuto.auto(),
      blockSize: const LengthOrAuto.auto(),
      minInlineSize: const LengthOrAuto.auto(),
      minBlockSize: const LengthOrAuto.auto(),
      maxInlineSize: const LengthOrAuto.auto(),
      maxBlockSize: const LengthOrAuto.auto(),
      boxSizing: BoxSizing.contentBox,
      marginBlockStart: const ComputedLengthValue(ComputedLength.px(0)),
      marginBlockEnd: const ComputedLengthValue(ComputedLength.px(0)),
      marginInlineStart: const ComputedLengthValue(ComputedLength.px(0)),
      marginInlineEnd: const ComputedLengthValue(ComputedLength.px(0)),
      paddingBlockStart: const ComputedLength.px(0),
      paddingBlockEnd: const ComputedLength.px(0),
      paddingInlineStart: const ComputedLength.px(0),
      paddingInlineEnd: const ComputedLength.px(0),
      borderBlockStartWidth: 0,
      borderBlockEndWidth: 0,
      borderInlineStartWidth: 0,
      borderInlineEndWidth: 0,
      borderBlockStartStyle: BorderStyle.none,
      borderBlockEndStyle: BorderStyle.none,
      borderInlineStartStyle: BorderStyle.none,
      borderInlineEndStyle: BorderStyle.none,
      borderBlockStartColor: 'black',
      borderBlockEndColor: 'black',
      borderInlineStartColor: 'black',
      borderInlineEndColor: 'black',
      backgroundColor: backgroundColor,
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      underline: underline,
      lineThrough: lineThrough,
      lineHeight: 1.2,
      color: color,
      whiteSpace: WhiteSpace.normal,
      verticalAlign: VerticalAlign.baseline,
      textAlign: TextAlign.start,
      textIndent: const ComputedLength.px(0),
      textWrap: TextWrap.wrap,
      hyphens: Hyphens.none,
      language: 'en',
      hyphenateLimitChars: const [5, 2, 2],
      overflowWrap: OverflowWrap.normal,
      letterSpacing: 0.0,
      wordSpacing: 0.0,
      textTransform: TextTransform.none,
      fontFeatureSettings: const [],
      tabStops: const [],
      defaultTabStop: 48,
      float: Float.none,
      clear: Clear.none,
      breakBefore: BreakBefore.auto,
      breakAfter: BreakAfter.auto,
      breakInside: BreakInside.auto,
      widows: 2,
      orphans: 2,
      listStyleType: ListStyleType.none,
      listStylePosition: ListStylePosition.outside,
      position: Position.staticPosition,
      insetBlockStart: const LengthOrAuto.auto(),
      insetBlockEnd: const LengthOrAuto.auto(),
      insetInlineStart: const LengthOrAuto.auto(),
      insetInlineEnd: const LengthOrAuto.auto(),
      zIndex: 'auto',
      transform: const [],
      transformOrigin: const TransformOrigin(
        x: Length.percent(50),
        y: Length.percent(50),
      ),
      opacity: 1.0,
    );

UsedStyle _makeUsedBorderStyle({
  double topWidth = 0,
  BorderStyle topStyle = BorderStyle.none,
  String topColor = '#000000',
}) =>
    UsedStyle(
      display: Display.block,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      boxSizing: BoxSizing.contentBox,
      marginBlockStart: 0,
      marginBlockEnd: 0,
      marginInlineStart: 0,
      marginInlineEnd: 0,
      paddingBlockStart: 0,
      paddingBlockEnd: 0,
      paddingInlineStart: 0,
      paddingInlineEnd: 0,
      borderBlockStartWidth: topWidth,
      borderBlockEndWidth: 0,
      borderInlineStartWidth: 0,
      borderInlineEndWidth: 0,
      borderBlockStartStyle: topStyle,
      borderBlockEndStyle: BorderStyle.none,
      borderInlineStartStyle: BorderStyle.none,
      borderInlineEndStyle: BorderStyle.none,
      borderBlockStartColor: topColor,
      borderBlockEndColor: '#000000',
      borderInlineStartColor: '#000000',
      borderInlineEndColor: '#000000',
      backgroundColor: 'transparent',
      fontFamily: 'sans-serif',
      fontSize: 12,
      fontWeight: FontWeight.normal,
      fontStyle: FontStyle.normal,
      underline: false,
      lineThrough: false,
      lineHeight: 14,
      color: '#000000',
      whiteSpace: WhiteSpace.normal,
      verticalAlign: VerticalAlign.baseline,
      textAlign: TextAlign.start,
      textIndent: 0,
      textWrap: TextWrap.wrap,
      hyphens: Hyphens.none,
      language: 'en',
      hyphenateLimitChars: const [5, 2, 2],
      overflowWrap: OverflowWrap.normal,
      letterSpacing: 0,
      wordSpacing: 0,
      textTransform: TextTransform.none,
      fontFeatureSettings: const [],
      tabStops: const [],
      defaultTabStop: 48,
      float: Float.none,
      clear: Clear.none,
      breakBefore: BreakBefore.auto,
      breakAfter: BreakAfter.auto,
      breakInside: BreakInside.auto,
      widows: 2,
      orphans: 2,
      listStyleType: ListStyleType.none,
      listStylePosition: ListStylePosition.outside,
    );

TextRunBox _makeTextRun({
  String key = 'run-1',
  required String text,
  double x = 10,
  double y = 10,
  double width = 60,
  double height = 16,
  ComputedStyle? style,
}) =>
    TextRunBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? _makeStyle(),
      text: text,
      offsetLength: text.length,
    );

PageBox _makePage({
  int pageIndex = 0,
  double width = 800,
  double height = 1000,
  List<LayoutBox> children = const [],
  BlockBox? headerSlot,
  BlockBox? footerSlot,
  BlockBox? footnoteSlot,
}) =>
    PageBox(
      key: 'page-$pageIndex',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: width,
      blockSize: height,
      x: 0,
      y: 0,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
      headerSlot: headerSlot,
      footerSlot: footerSlot,
      footnoteSlot: footnoteSlot,
      pageIndex: pageIndex,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );

/// Build a minimal valid TrueType (`glyf`) sfnt in pure Dart for testing
/// parsing, subsetting (including composite glyph closure), and embedding.
Uint8List _buildTestTtf({
  String postScriptName = 'TestSans',
  int unitsPerEm = 1000,
  int numGlyphs = 5,
  bool includeComposite = false,
}) {
  // head (54 bytes)
  final head = Uint8List(54);
  final hv = ByteData.sublistView(head);
  hv.setUint32(0, 0x00010000, Endian.big);
  hv.setUint16(18, unitsPerEm, Endian.big);
  hv.setInt16(36, -100, Endian.big); // xMin
  hv.setInt16(38, -200, Endian.big); // yMin
  hv.setInt16(40, 900, Endian.big); // xMax
  hv.setInt16(42, 800, Endian.big); // yMax
  hv.setUint16(44, 0, Endian.big); // macStyle
  hv.setInt16(50, 1, Endian.big); // indexToLocFormat = 1 (long)

  // hhea (36 bytes)
  final hhea = Uint8List(36);
  final hhv = ByteData.sublistView(hhea);
  hhv.setUint32(0, 0x00010000, Endian.big);
  hhv.setInt16(4, 800, Endian.big); // ascender
  hhv.setInt16(6, -200, Endian.big); // descender
  hhv.setUint16(34, numGlyphs, Endian.big); // numberOfHMetrics

  // maxp (6 bytes)
  final maxp = Uint8List(6);
  final mv = ByteData.sublistView(maxp);
  mv.setUint32(0, 0x00010000, Endian.big);
  mv.setUint16(4, numGlyphs, Endian.big);

  // hmtx (4 bytes per glyph: advanceWidth u16, lsb i16)
  final hmtx = Uint8List(numGlyphs * 4);
  final hmv = ByteData.sublistView(hmtx);
  for (var g = 0; g < numGlyphs; g++) {
    hmv.setUint16(g * 4, 500 + g * 50, Endian.big);
    hmv.setInt16(g * 4 + 2, 0, Endian.big);
  }

  // cmap format 4 mapping U+0041 ('A') -> 1, U+0042 ('B') -> 2, U+0043 ('C') -> 3, U+0044 ('D') -> 4
  // segCount = 2: [0x0041..0x0044] delta = 1 - 0x41 = -64, and terminator [0xFFFF..0xFFFF] delta = 1
  final cmap = Uint8List(4 + 8 + 32);
  final cv = ByteData.sublistView(cmap);
  cv.setUint16(0, 0, Endian.big); // version
  cv.setUint16(2, 1, Endian.big); // numTables
  cv.setUint16(4, 3, Endian.big); // platformID = Windows
  cv.setUint16(6, 1, Endian.big); // encodingID = Unicode BMP
  cv.setUint32(8, 12, Endian.big); // offset
  // format 4 at offset 12
  cv.setUint16(12, 4, Endian.big); // format
  cv.setUint16(14, 32, Endian.big); // length
  cv.setUint16(16, 0, Endian.big); // language
  cv.setUint16(18, 4, Endian.big); // segCountX2 = 2 * 2
  cv.setUint16(20, 4, Endian.big); // searchRange
  cv.setUint16(22, 1, Endian.big); // entrySelector
  cv.setUint16(24, 0, Endian.big); // rangeShift
  // endCode
  cv.setUint16(26, 0x0044, Endian.big);
  cv.setUint16(28, 0xffff, Endian.big);
  // reservedPad
  cv.setUint16(30, 0, Endian.big);
  // startCode
  cv.setUint16(32, 0x0041, Endian.big);
  cv.setUint16(34, 0xffff, Endian.big);
  // idDelta
  cv.setInt16(36, 1 - 0x0041, Endian.big);
  cv.setInt16(38, 1, Endian.big);
  // idRangeOffset
  cv.setUint16(40, 0, Endian.big);
  cv.setUint16(42, 0, Endian.big);

  // name table (platform 1 mac roman, nameID 6 = PostScript name)
  final psBytes = latin1.encode(postScriptName);
  final name = Uint8List(6 + 12 + psBytes.length);
  final nv = ByteData.sublistView(name);
  nv.setUint16(0, 0, Endian.big); // format
  nv.setUint16(2, 1, Endian.big); // count
  nv.setUint16(4, 18, Endian.big); // stringOffset
  nv.setUint16(6, 1, Endian.big); // platformID = Macintosh
  nv.setUint16(8, 0, Endian.big); // encodingID = Roman
  nv.setUint16(10, 0, Endian.big); // languageID
  nv.setUint16(12, 6, Endian.big); // nameID = PostScript name
  nv.setUint16(14, psBytes.length, Endian.big);
  nv.setUint16(16, 0, Endian.big); // offset
  name.setRange(18, 18 + psBytes.length, psBytes);

  // glyf + loca: each simple glyph = 12 bytes (header with numberOfContours=1 + 2 filler bytes)
  // If includeComposite, glyph 2 ('B') is a composite referencing glyph 4 ('D')!
  final glyphBodies = <Uint8List>[];
  for (var g = 0; g < numGlyphs; g++) {
    if (includeComposite && g == 2) {
      // Composite glyph header (10 bytes, numberOfContours = -1) + 1 component record (flags=0, gid=4, arg1=0, arg2=0 => 6 bytes)
      final comp = Uint8List(16);
      final dv = ByteData.sublistView(comp);
      dv.setInt16(0, -1, Endian.big); // composite!
      dv.setUint16(10, 0, Endian.big); // flags (no MORE_COMPONENTS, byte args)
      dv.setUint16(12, 4, Endian.big); // componentGid = 4
      glyphBodies.add(comp);
    } else {
      final simple = Uint8List(12);
      final dv = ByteData.sublistView(simple);
      dv.setInt16(0, 1, Endian.big); // simple glyph (1 contour)
      simple[10] = 0xAA;
      simple[11] = g;
      glyphBodies.add(simple);
    }
  }
  var glyfLen = 0;
  final locaOffsets = <int>[0];
  for (final gb in glyphBodies) {
    glyfLen += gb.length;
    locaOffsets.add(glyfLen);
  }
  final glyf = Uint8List(glyfLen);
  var gp = 0;
  for (final gb in glyphBodies) {
    glyf.setRange(gp, gp + gb.length, gb);
    gp += gb.length;
  }
  final loca = Uint8List(locaOffsets.length * 4);
  final lv = ByteData.sublistView(loca);
  for (var i = 0; i < locaOffsets.length; i++) {
    lv.setUint32(i * 4, locaOffsets[i], Endian.big);
  }

  return assembleSfnt(0x00010000, [
    SfntTableOut(tag: 'cmap', body: cmap),
    SfntTableOut(tag: 'glyf', body: glyf),
    SfntTableOut(tag: 'head', body: head),
    SfntTableOut(tag: 'hhea', body: hhea),
    SfntTableOut(tag: 'hmtx', body: hmtx),
    SfntTableOut(tag: 'loca', body: loca),
    SfntTableOut(tag: 'maxp', body: maxp),
    SfntTableOut(tag: 'name', body: name),
  ]);
}

/// Build a minimal valid OpenType-CFF (`OTTO`) sfnt (non-CID or CID-keyed).
Uint8List _buildTestOtf({
  String postScriptName = 'TestCff',
  bool cidKeyed = false,
}) {
  const numGlyphs = 4; // 0=.notdef, 1='A', 2='B', 3='C'

  // Build CFF table
  final header = Uint8List.fromList([1, 0, 4, 4]);
  final nameIndex =
      encodeCffIndex([Uint8List.fromList(ascii.encode(postScriptName))]);
  final stringIndex = cidKeyed
      ? encodeCffIndex([
          Uint8List.fromList(ascii.encode('Adobe')), // SID 391
          Uint8List.fromList(ascii.encode('Japan1')), // SID 392
        ])
      : encodeCffIndex([]);
  final globalSubrIndex = encodeCffIndex([]);

  final charStrings = encodeCffIndex([
    Uint8List.fromList([0x8b, 0x0e]), // gid 0
    Uint8List.fromList([0x8c, 0x0e, 0x0e, 0x0e]), // gid 1 ('A')
    Uint8List.fromList([0x8d, 0x0e, 0x0e, 0x0e, 0x0e]), // gid 2 ('B')
    Uint8List.fromList([0x8e, 0x0e, 0x0e, 0x0e, 0x0e, 0x0e]), // gid 3 ('C')
  ]);

  Uint8List encInt(int v) => Uint8List.fromList([
        29,
        (v >>> 24) & 0xff,
        (v >>> 16) & 0xff,
        (v >>> 8) & 0xff,
        v & 0xff,
      ]);

  final privateDict = Uint8List.fromList([0x8b, 20]); // defaultWidthX = 0
  // charset format 0 for CID-keyed: gid1->cid10, gid2->cid20, gid3->cid30
  final charset = Uint8List.fromList([
    0, // format 0
    0, 10,
    0, 20,
    0, 30,
  ]);
  final fdSelect = Uint8List.fromList([0, 0, 0, 0, 0]); // format 0, all fd 0

  Uint8List buildTopDict(
      int csOff, int charsetOff, int fdArrOff, int fdSelOff, int privOff) {
    final bytes = <int>[];
    if (cidKeyed) {
      bytes.addAll(encInt(391)); // Registry SID
      bytes.addAll(encInt(392)); // Ordering SID
      bytes.addAll(encInt(6)); // Supplement
      bytes.addAll([12, 30]); // ROS
      bytes.addAll(encInt(charsetOff));
      bytes.add(15); // charset
      bytes.addAll(encInt(csOff));
      bytes.add(17); // CharStrings
      bytes.addAll(encInt(fdArrOff));
      bytes.addAll([12, 36]); // FDArray
      bytes.addAll(encInt(fdSelOff));
      bytes.addAll([12, 37]); // FDSelect
    } else {
      bytes.addAll(encInt(csOff));
      bytes.add(17); // CharStrings
      bytes.addAll(encInt(privateDict.length));
      bytes.addAll(encInt(privOff));
      bytes.add(18); // Private
    }
    return Uint8List.fromList(bytes);
  }

  Uint8List buildFdDict(int privOff) => Uint8List.fromList([
        ...encInt(privateDict.length),
        ...encInt(privOff),
        18, // Private
      ]);

  final topDictPlaceholder = encodeCffIndex([buildTopDict(0, 0, 0, 0, 0)]);
  final fdArrayPlaceholder =
      cidKeyed ? encodeCffIndex([buildFdDict(0)]) : Uint8List(0);

  var pos = header.length +
      nameIndex.length +
      topDictPlaceholder.length +
      stringIndex.length +
      globalSubrIndex.length;
  final charsetOff = pos;
  if (cidKeyed) pos += charset.length;
  final fdSelOff = pos;
  if (cidKeyed) pos += fdSelect.length;
  final csOff = pos;
  pos += charStrings.length;
  final fdArrOff = pos;
  if (cidKeyed) pos += fdArrayPlaceholder.length;
  final privOff = pos;
  pos += privateDict.length;

  final topDictIndex = encodeCffIndex(
      [buildTopDict(csOff, charsetOff, fdArrOff, fdSelOff, privOff)]);
  final fdArray =
      cidKeyed ? encodeCffIndex([buildFdDict(privOff)]) : Uint8List(0);

  final cff = Uint8List(pos);
  var w = 0;
  void put(Uint8List b) {
    cff.setRange(w, w + b.length, b);
    w += b.length;
  }

  put(header);
  put(nameIndex);
  put(topDictIndex);
  put(stringIndex);
  put(globalSubrIndex);
  if (cidKeyed) {
    put(charset);
    put(fdSelect);
  }
  put(charStrings);
  if (cidKeyed) put(fdArray);
  put(privateDict);

  // Reuse sfnt metadata tables (head, hhea, maxp, hmtx, cmap, name) with OTTO signature
  final baseTtf =
      _buildTestTtf(postScriptName: postScriptName, numGlyphs: numGlyphs);
  final parsed = parseSfnt(baseTtf);
  final tables = <SfntTableOut>[
    SfntTableOut(tag: 'CFF ', body: cff),
  ];
  for (final tag in const ['cmap', 'head', 'hhea', 'hmtx', 'maxp', 'name']) {
    final rec = parsed.tables[tag]!;
    tables.add(SfntTableOut(
      tag: tag,
      body: Uint8List.sublistView(baseTtf, rec.offset, rec.offset + rec.length),
    ));
  }
  tables.sort((a, b) => a.tag.compareTo(b.tag));
  return assembleSfnt(0x4f54544f, tables);
}

/// Build a minimal valid JPEG (SOI + SOF0 2x2 3-component RGB + EOI).
Uint8List _buildMinimalJpeg(
        {int width = 4, int height = 3, int components = 3}) =>
    Uint8List.fromList([
      0xff, 0xd8, // SOI
      0xff, 0xc0, // SOF0
      0x00, 8 + components * 3, // length
      8, // precision
      (height >> 8) & 0xff, height & 0xff,
      (width >> 8) & 0xff, width & 0xff,
      components,
      for (var i = 1; i <= components; i++) ...[i, 0x11, 0],
      0xff, 0xd9, // EOI
    ]);

/// Build a minimal valid PNG (RGBA 2x1 with alpha channel for SMask testing).
Uint8List _buildMinimalRgbaPng() {
  Uint8List chunk(String type, Uint8List data) {
    final out = Uint8List(4 + 4 + data.length + 4);
    final v = ByteData.sublistView(out);
    v.setUint32(0, data.length, Endian.big);
    for (var i = 0; i < 4; i++) {
      out[4 + i] = type.codeUnitAt(i);
    }
    out.setRange(8, 8 + data.length, data);
    // CRC not verified by png_parser
    return out;
  }

  final ihdr = Uint8List(13);
  final iv = ByteData.sublistView(ihdr);
  iv.setUint32(0, 2, Endian.big); // width = 2
  iv.setUint32(4, 1, Endian.big); // height = 1
  ihdr[8] = 8; // bitDepth = 8
  ihdr[9] = 6; // colorType = 6 (RGBA)

  // 1 scanline: filter=0, px0=(255,0,0,128), px1=(0,255,0,255)
  final rawScanline = Uint8List.fromList([0, 255, 0, 0, 128, 0, 255, 0, 255]);
  final idat = zlibCompress(rawScanline);

  final sig =
      Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  final c1 = chunk('IHDR', ihdr);
  final c2 = chunk('IDAT', idat);
  final c3 = chunk('IEND', Uint8List(0));
  return Uint8List.fromList([...sig, ...c1, ...c2, ...c3]);
}

void main() {
  group('zlib / flate', () {
    test('round-trips empty, small, repetitive, and binary payloads', () {
      final samples = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList(utf8.encode('Hello PDF!')),
        Uint8List.fromList(utf8.encode('ABCD' * 500)),
        Uint8List.fromList(
            List<int>.generate(2048, (i) => (i * 37 + 13) & 0xff)),
      ];
      for (final data in samples) {
        final compressed = zlibCompress(data);
        final restored = zlibDecompress(compressed);
        expect(restored, equals(data));
      }
      // Repetitive payload compresses significantly
      final rep = Uint8List.fromList(utf8.encode('Taleweaver PDF! ' * 200));
      expect(zlibCompress(rep).length, lessThan(rep.length ~/ 4));
    });

    test('rejects corrupted Adler-32 checksum', () {
      final compressed =
          zlibCompress(Uint8List.fromList(utf8.encode('checksum test')));
      final bad = Uint8List.fromList(compressed);
      bad[bad.length - 1] ^= 0xff;
      expect(() => zlibDecompress(bad), throwsStateError);
    });
  });

  group('PdfWriter & parsePdf', () {
    test(
        'writes objects, compresses compressible streams, keeps caller-filtered raw, parses back',
        () {
      final w = PdfWriter();
      final catalogId = w.allocate();
      final flateId = w.allocate();
      final rawId = w.allocate();

      w.writeObject(catalogId, '<< /Type /Catalog >>');
      final bigPayload =
          Uint8List.fromList(utf8.encode('BT /F0 12 Tf ET\n' * 80));
      w.writeStream(flateId, '<< >>', bigPayload);

      final fakeJpeg = Uint8List.fromList([0xff, 0xd8, 0x01, 0x02, 0xff, 0xd9]);
      w.writeStream(rawId, '<< /Filter /DCTDecode >>', fakeJpeg);

      final pdf = w.finish(catalogId);
      final parsed = parsePdf(pdf);

      expect(parsed.raw.startsWith('%PDF-1.7\n'), isTrue);
      expect(parsed.rootId(), equals(catalogId));
      expect(parsed.objectCount, equals(3));

      final flateStream = parsed.streamObject(flateId)!;
      expect(flateStream.dict, contains('/Filter /FlateDecode'));
      expect(flateStream.payload, equals(bigPayload));

      final rawStream = parsed.streamObject(rawId)!;
      expect(rawStream.dict, contains('/Filter /DCTDecode'));
      expect(rawStream.dict, isNot(contains('/FlateDecode')));
      expect(rawStream.payload, equals(fakeJpeg));
    });

    test('throws on duplicate object write or unwritten allocated id', () {
      final w = PdfWriter();
      final id1 = w.allocate();
      w.allocate(); // unwritten
      w.writeObject(id1, '<< >>');
      expect(() => w.writeObject(id1, '<< >>'), throwsStateError);
      expect(() => w.finish(id1), throwsStateError);
    });

    test(
        'pdfString and pdfTextString handle escapes, Latin-1, and UTF-16BE with astral pairs',
        () {
      expect(pdfString(r'a(b)\c'), equals(r'(a\(b\)\\c)'));
      expect(pdfTextString('Café (1)'), equals(r'(Café \(1\))'));
      expect(pdfTextString('日本語'), equals('<FEFF65E5672C8A9E>'));
      // Astral U+1F600 -> surrogate pair D83D DE00
      expect(pdfTextString('😀'), equals('<FEFFD83DDE00>'));
    });
  });

  group('coordinates, color, content stream', () {
    test('converts engine px y-down to PDF pt y-up', () {
      expect(pointYUp(100, 200, 1000), equals((75.0, 600.0)));
      expect(
          rectYUp(100, 200, 40, 80, 1000), equals((75.0, 540.0, 30.0, 60.0)));
      expect(mediaBoxOf(800, 1000), equals((0.0, 0.0, 600.0, 750.0)));
    });

    test('parses CSS colors and handles transparent/invalid gracefully', () {
      expect(parseCssColor('transparent'), isNull);
      expect(parseCssColor('#f00'), equals(const Rgb(1, 0, 0)));
      expect(parseCssColor('#00ff00'), equals(const Rgb(0, 1, 0)));
      expect(parseCssColor('rgba(0, 0, 255, 0.5)'), equals(const Rgb(0, 0, 1)));
      expect(parseCssColor('rgb(300, -5, 0)'), equals(const Rgb(1, 0, 0)));
      expect(parseCssColor('not-a-color'), equals(pdfBlack));
    });

    test('ContentStreamBuilder formats numbers and rejects non-finite', () {
      expect(pdfNum(12.0), equals('12'));
      expect(pdfNum(0.7500), equals('0.75'));
      expect(() => pdfNum(double.nan), throwsRangeError);
      expect(() => pdfNum(double.infinity), throwsRangeError);
    });
  });

  group('Standard-14 & WinAnsi & soft hyphen', () {
    test('resolves Helvetica, Times, Courier variants', () {
      final p = createStandard14FontProvider();
      expect(
          p.resolveFont(_makeStyle(fontFamily: 'Inter, sans-serif')).baseFont,
          'Helvetica');
      expect(
        p
            .resolveFont(_makeStyle(
                fontFamily: 'sans-serif', fontWeight: FontWeight.bold))
            .baseFont,
        'Helvetica-Bold',
      );
      expect(
        p
            .resolveFont(_makeStyle(
                fontFamily: 'Georgia, serif', fontStyle: FontStyle.italic))
            .baseFont,
        'Times-Italic',
      );
      expect(
        p
            .resolveFont(_makeStyle(
              fontFamily: 'Courier New, monospace',
              fontWeight: FontWeight.number(700),
              fontStyle: FontStyle.oblique,
            ))
            .baseFont,
        'Courier-BoldOblique',
      );
    });

    test(
        'encodes WinAnsi 0x80-0x9F typographic punctuation and excludes soft hyphen',
        () {
      final res = encodeWinAnsi('€—…A日');
      expect(res.bytes,
          equals(Uint8List.fromList([0x80, 0x97, 0x85, 0x41, 0x3f])));
      expect(res.dropped, equals(1));

      final p = createStandard14FontProvider();
      final h = p.resolveFont(_makeStyle());
      final run = p.encodeRun(h, 'a\u00ADb');
      expect(run.clusters.length, equals(3));
      expect(run.clusters[0].shown, isTrue);
      expect(run.clusters[1].shown, isFalse);
      expect(run.clusters[1].bytes, isEmpty);
      expect(run.clusters[2].shown, isTrue);
    });
  });

  group(
      'Embedded fonts (TrueType & CFF), subsetting, ToUnicode, soft-hyphen exclusion',
      () {
    test('sanitizePdfName escapes delimiters and whitespace per PDF §7.3.5',
        () {
      expect(sanitizePdfName('TestSans'), equals('TestSans'));
      expect(sanitizePdfName('Bad /Name(1)>>#'),
          equals('Bad#20#2FName#281#29#3E#3E#23'));
    });

    test(
        'buildToUnicodeCMap encodes BMP, astral surrogate pairs, and chunks >100 entries',
        () {
      final entries = <int, String>{};
      for (var i = 1; i <= 105; i++) {
        entries[i] = i == 105 ? '😀' : 'A';
      }
      final cmap = buildToUnicodeCMap(entries);
      expect(cmap, contains('100 beginbfchar'));
      expect(cmap, contains('5 beginbfchar'));
      expect(cmap, contains('<0069> <D83DDE00>'));
    });

    test(
        'subsets TrueType glyf with transitive composite closure and embeds Type0/CIDFontType2',
        () {
      final ttf =
          _buildTestTtf(postScriptName: 'MyTTF', includeComposite: true);
      final parsed = parseSfnt(ttf);
      expect(parsed.glyphFormat, equals('glyf'));
      expect(parsed.numGlyphs, equals(5));

      // Use only glyph 2 ('B'), which is composite referencing glyph 4 ('D').
      // Glyphs 1 and 3 should be zeroed out in subset glyf!
      final sub = subsetFont(parsed, {0, 2});
      final subParsed = parseSfnt(sub);
      final loca = subParsed.tables['loca']!;
      final r = Reader(sub);
      final offsets = List<int>.generate(6, (i) => r.u32(loca.offset + i * 4));
      expect(offsets[1] - offsets[0], greaterThan(0)); // gid 0 (.notdef) kept
      expect(offsets[2] - offsets[1], equals(0)); // gid 1 dropped
      expect(offsets[3] - offsets[2], greaterThan(0)); // gid 2 kept
      expect(offsets[4] - offsets[3], equals(0)); // gid 3 dropped
      expect(offsets[5] - offsets[4],
          greaterThan(0)); // gid 4 kept via composite closure!

      // End-to-end emitPdf with embedded TrueType + soft hyphen exclusion
      final provider = createEmbeddedFontProvider(fonts: {'MyTTF': ttf});
      final page = _makePage(children: [
        _makeTextRun(
          text: 'A\u00ADB',
          style: _makeStyle(fontFamily: 'MyTTF', fontSize: 12),
        ),
      ]);
      final pdf = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => page,
        fontProvider: provider,
      ));
      final p = parsePdf(pdf);
      expect(p.raw, contains('/Subtype /Type0'));
      expect(p.raw, contains('/Subtype /CIDFontType2'));
      expect(p.raw, contains('/CIDToGIDMap /Identity'));
      expect(p.raw, contains('/FontFile2'));

      // Check subset tag prefix (6 uppercase letters + "+MyTTF")
      expect(RegExp(r'/[A-Z]{6}\+MyTTF').hasMatch(p.raw), isTrue);

      // Verify /W has only CID 1 ('A') and CID 2 ('B'), NOT soft hyphen or unused glyphs
      expect(p.raw, contains('/W [ 1 [550] 2 [600] ]'));

      // Verify ToUnicode stream has 0001 -> 0041 and 0002 -> 0042, and NO 00AD
      final tuMatch = RegExp(r'/ToUnicode (\d+) 0 R').firstMatch(p.raw)!;
      final tuStream = p.streamObject(int.parse(tuMatch.group(1)!))!;
      final tuText = utf8.decode(tuStream.payload);
      expect(tuText, contains('<0001> <0041>'));
      expect(tuText, contains('<0002> <0042>'));
      expect(tuText, isNot(contains('00AD')));
    });

    test(
        'subsets OpenType-CFF (non-CID and CID-keyed) and embeds Type0/CIDFontType0/FontFile3',
        () {
      for (final cidKeyed in [false, true]) {
        final otf = _buildTestOtf(
          postScriptName: cidKeyed ? 'CidCff' : 'NameCff',
          cidKeyed: cidKeyed,
        );
        final provider = createEmbeddedFontProvider(fonts: {'CffFam': otf});
        final page = _makePage(children: [
          _makeTextRun(
            text: 'A\u00ADC',
            style: _makeStyle(fontFamily: 'CffFam', fontSize: 14),
          ),
        ]);
        final pdf = emitPdf(EmitPdfInput(
          pageCount: 1,
          getPage: (_) => page,
          fontProvider: provider,
        ));
        final p = parsePdf(pdf);
        expect(p.raw, contains('/Subtype /Type0'));
        expect(p.raw, contains('/Subtype /CIDFontType0'));
        expect(p.raw, contains('/FontFile3'));
        expect(p.raw, contains('/Subtype /CIDFontType0C'));
        expect(p.raw, isNot(contains('/CIDToGIDMap')));

        if (cidKeyed) {
          expect(p.raw,
              contains('/Registry (Adobe) /Ordering (Japan1) /Supplement 6'));
          // CID-keyed: gid 1 -> cid 10, gid 3 -> cid 30
          expect(p.raw, contains('/W [ 10 [550] 30 [650] ]'));
        } else {
          expect(p.raw,
              contains('/Registry (Adobe) /Ordering (Identity) /Supplement 0'));
          expect(p.raw, contains('/W [ 1 [550] 3 [650] ]'));
        }
      }
    });

    test(
        'MockEmbeddedFontProvider produces valid composite graph alongside standard-14',
        () {
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockA']);
      final page = _makePage(children: [
        _makeTextRun(text: 'A😀', style: _makeStyle(fontFamily: 'MockA')),
        _makeTextRun(text: 'Std', style: _makeStyle(fontFamily: 'Helvetica')),
      ]);
      final pdf = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => page,
        fontProvider: provider,
      ));
      final p = parsePdf(pdf);
      expect(p.raw, contains('/Subtype /Type0'));
      expect(p.raw, contains('/Subtype /Type1'));
      expect(p.raw, contains('/BaseFont /Helvetica'));
    });
  });

  group('Image embedding (JPEG, PNG + SMask, placeholder)', () {
    test(
        'embeds JPEG verbatim with /DCTDecode, PNG with /SMask, and grey placeholder for missing',
        () {
      final jpegBytes = _buildMinimalJpeg(width: 4, height: 3, components: 3);
      final pngBytes = _buildMinimalRgbaPng();
      final imgProvider = createImageProvider(images: {
        'photo.jpg': jpegBytes,
        'icon.png': pngBytes,
      });

      final page = _makePage(children: [
        const ImageBox(
          key: 'img-1',
          inlineOffset: 10,
          blockOffset: 10,
          inlineSize: 40,
          blockSize: 30,
          x: 10,
          y: 10,
          width: 40,
          height: 30,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          src: 'photo.jpg',
        ),
        const ImageBox(
          key: 'img-2',
          inlineOffset: 60,
          blockOffset: 10,
          inlineSize: 20,
          blockSize: 10,
          x: 60,
          y: 10,
          width: 20,
          height: 10,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          src: 'icon.png',
        ),
        const ImageBox(
          key: 'img-3',
          inlineOffset: 100,
          blockOffset: 10,
          inlineSize: 20,
          blockSize: 20,
          x: 100,
          y: 10,
          width: 20,
          height: 20,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          src: 'missing.png',
        ),
      ]);

      final pdf = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => page,
        imageProvider: imgProvider,
      ));
      final p = parsePdf(pdf);
      expect(p.raw, contains('/XObject << /Im0'));
      expect(p.raw, contains('/Filter /DCTDecode'));
      expect(p.raw, contains('/SMask '));
      expect(p.raw, contains('/ColorSpace /DeviceGray'));
      expect(p.raw, contains('/ColorSpace /DeviceRGB'));

      // Check content stream contains Do operators and placeholder fillRect
      final contentMatch = RegExp(r'/Contents (\d+) 0 R').firstMatch(p.raw)!;
      final content = decodeLatin1(
          p.streamObject(int.parse(contentMatch.group(1)!))!.payload);
      expect(content, contains('/Im0 Do'));
      expect(content, contains('/Im1 Do'));
      // #f0f0f0 = 240/255 = 0.9412
      expect(content, contains('0.9412 0.9412 0.9412 rg'));
    });

    test('createMockImageProvider embeds deterministic RGB XObjects', () {
      final imgProvider = createMockImageProvider(images: {
        'mock.img': const MockImageSpec(w: 2, h: 2),
      });
      final page = _makePage(children: const [
        ImageBox(
          key: 'm1',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: 20,
          blockSize: 20,
          x: 0,
          y: 0,
          width: 20,
          height: 20,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          src: 'mock.img',
        ),
      ]);
      final pdf = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => page,
        imageProvider: imgProvider,
      ));
      final p = parsePdf(pdf);
      expect(p.raw, contains('/Width 2 /Height 2 /ColorSpace /DeviceRGB'));
    });
  });

  group('Tagged PDF (/StructTreeRoot, MCID, Artifact, LI split, Figure /Alt)',
      () {
    test('emits full Tagged PDF structure tree via createPdfEmitter', () {
      final accTree = const AccessibilityNode(
        role: AccessibilityRole.document,
        sourceBlockId: BlockId('doc'),
        children: [
          AccessibilityNode(
            role: AccessibilityRole.heading,
            sourceBlockId: BlockId('h1'),
            level: 1,
            children: [],
          ),
          AccessibilityNode(
            role: AccessibilityRole.list,
            sourceBlockId: BlockId('list1'),
            children: [
              AccessibilityNode(
                role: AccessibilityRole.listitem,
                sourceBlockId: BlockId('li1'),
                children: [],
              ),
            ],
          ),
          AccessibilityNode(
            role: AccessibilityRole.image,
            sourceBlockId: BlockId('fig1'),
            name: 'A chart',
            children: [],
          ),
          // Banner should be dropped from structure tree and emitted as /Artifact
          AccessibilityNode(
            role: AccessibilityRole.banner,
            sourceBlockId: BlockId('hdr'),
            children: [],
          ),
        ],
      );

      final page = _makePage(
        children: [
          LineBox(
            key: 'line-h1',
            inlineOffset: 0,
            blockOffset: 10,
            inlineSize: 200,
            blockSize: 20,
            x: 0,
            y: 10,
            width: 200,
            height: 20,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr,
            ownerBlockId: const BlockId('h1'),
            children: [_makeTextRun(key: 'h1/0', text: 'Title')],
          ),
          LineBox(
            key: 'line-li1',
            inlineOffset: 0,
            blockOffset: 40,
            inlineSize: 200,
            blockSize: 20,
            x: 0,
            y: 40,
            width: 200,
            height: 20,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr,
            ownerBlockId: const BlockId('li1'),
            children: [
              _makeTextRun(key: 'marker:li1', text: '1.'),
              _makeTextRun(key: 'li1/0', text: 'Item', x: 30),
            ],
          ),
          const ImageBox(
            key: 'fig1',
            inlineOffset: 0,
            blockOffset: 70,
            inlineSize: 40,
            blockSize: 40,
            x: 0,
            y: 70,
            width: 40,
            height: 40,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr,
            src: 'chart.png',
            alt: 'A chart',
          ),
        ],
        headerSlot: BlockBox(
          key: 'hdr',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: 200,
          blockSize: 16,
          x: 0,
          y: 0,
          width: 200,
          height: 16,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          children: [_makeTextRun(key: 'hdr/0', text: 'Running Head')],
        ),
      );

      final emitter = createPdfEmitter();
      final pdf = emitter(PrintPdfEmitInput(
        pageCount: 1,
        getPage: (_) => page,
        accessibilityTree: accTree,
        lang: 'en-US',
      ));
      final p = parsePdf(pdf);

      expect(p.raw, contains('/StructTreeRoot '));
      expect(p.raw, contains('/MarkInfo << /Marked true >>'));
      expect(p.raw, contains('/Lang (en-US)'));
      expect(p.raw, contains('/StructParents 0'));
      expect(p.raw, contains('/S /Document'));
      expect(p.raw, contains('/S /H1'));
      expect(p.raw, contains('/S /L'));
      expect(p.raw, contains('/S /LI'));
      expect(p.raw, contains('/S /Lbl'));
      expect(p.raw, contains('/S /LBody'));
      expect(p.raw, contains('/S /Figure'));
      expect(p.raw, contains('/Alt (A chart)'));
      expect(p.raw, contains('/ParentTreeNextKey 1'));

      final contentMatch = RegExp(r'/Contents (\d+) 0 R').firstMatch(p.raw)!;
      final content = decodeLatin1(
          p.streamObject(int.parse(contentMatch.group(1)!))!.payload);
      expect(content, contains('/Span <</MCID 0>> BDC'));
      expect(content, contains('/Span <</MCID 1>> BDC'));
      expect(content, contains('/Span <</MCID 2>> BDC'));
      expect(content, contains('/Span <</MCID 3>> BDC'));
      expect(content, contains('/Artifact BDC'));
    });
  });

  group('Outlines, links, and multi-page PageBox emission', () {
    test(
        'emits multi-page PDF with /Outlines, /URI links (safe only), /GoTo forward links, backgrounds and borders',
        () {
      final page0 = _makePage(
        pageIndex: 0,
        children: [
          BlockBox(
            key: 'box-bg',
            inlineOffset: 10,
            blockOffset: 10,
            inlineSize: 200,
            blockSize: 30,
            x: 10,
            y: 10,
            width: 200,
            height: 30,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr,
            computedStyle: _makeStyle(backgroundColor: '#eeeeee'),
            usedStyle: _makeUsedBorderStyle(
              topWidth: 2,
              topStyle: BorderStyle.solid,
              topColor: '#ff0000',
            ),
            children: [
              _makeTextRun(
                key: 'safe-link',
                text: 'Click',
                style: _makeStyle(underline: true, lineThrough: true),
              ),
              _makeTextRun(key: 'unsafe-link', text: 'Bad', x: 80),
              _makeTextRun(key: 'goto-p2', text: 'See p2', x: 140),
            ],
          ),
        ],
      );
      final page1 = _makePage(
        pageIndex: 1,
        children: [
          _makeTextRun(key: 'p2-text', text: 'Page Two'),
        ],
      );

      final pdf = emitPdf(EmitPdfInput(
        pageCount: 2,
        getPage: (i) => i == 0 ? page0 : page1,
        linkOf: (box) {
          if (box.key == 'safe-link') return 'https://example.com/a(1)';
          if (box.key == 'unsafe-link') return 'javascript:alert(1)';
          return null;
        },
        internalTargetOf: (box) => box.key == 'goto-p2' ? 'sec-2' : null,
        resolveInternalDestination: (id) => id == 'sec-2'
            ? const PdfDestination(pageIndex: 1, yTopPx: 50, xLeftPx: 20)
            : null,
        outline: const [
          PdfOutlineNode(
            title: 'Chapter 1',
            dest: PdfDestination(pageIndex: 0, yTopPx: 10, xLeftPx: 10),
            children: [
              PdfOutlineNode(
                title: 'Section 1.1 — 日本語',
                dest: PdfDestination(pageIndex: 1, yTopPx: 50, xLeftPx: 20),
              ),
            ],
          ),
        ],
      ));

      final p = parsePdf(pdf);
      expect(p.pageBodies().length, equals(2));
      expect(p.raw, contains('/Count 2'));
      // Safe URI emitted with escaped parens; javascript: filtered out
      expect(p.raw, contains(r'/URI (https://example.com/a\(1\))'));
      expect(p.raw, isNot(contains('javascript:')));
      // Internal /GoTo forward reference to page 2
      expect(p.raw, contains('/S /GoTo /D ['));
      // Outlines hierarchy with Latin-1 and UTF-16BE titles
      expect(p.raw, contains('/Outlines '));
      expect(p.raw, contains('/Title (Chapter 1)'));
      expect(p.raw, contains('/Title <FEFF'));
      expect(p.raw, contains('/Count 2 >>'));
    });
  });
}
