// Port of packages/pdf/src/embedded-font-provider.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/pdf/cff_parser.dart';
import 'package:taleweaver/src/pdf/embedded_font_provider.dart';
import 'package:taleweaver/src/pdf/emit_pdf.dart';
import 'package:taleweaver/src/pdf/font_provider.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:taleweaver/src/pdf/truetype_parser.dart';
import 'package:test/test.dart';

import 'support/pdf_a2_fixtures.dart';
import 'support/pdf_sfnt_builder.dart';

/// A synthesized `glyf` TrueType whose cmap maps 'A' (U+0041) → gid 36
/// (advance 600) and the astral U+1F600 → gid 200 (advance 1000), unitsPerEm
/// 1000, post name "TestFam-Regular"; 201 explicit hmtx entries and 201
/// minimal SIMPLE glyphs (so subsetting measurably shrinks the program).
Uint8List _buildTestFontBytes() {
  final fmt12 = buildCmapFormat12(const [
    Fmt12Group(startCharCode: 0x41, endCharCode: 0x41, startGlyphID: 36),
    Fmt12Group(startCharCode: 0x1f600, endCharCode: 0x1f600, startGlyphID: 200),
  ]);
  final cmap = buildCmapTable(
      [CmapEncoding(platformID: 3, encodingID: 10, subtable: fmt12)]);
  final name = buildName([
    NameRecord(
      platformID: 3,
      encodingID: 1,
      languageID: 0x409,
      nameID: 6,
      bytes: utf16be('TestFam-Regular'),
    ),
  ]);
  const numberOfHMetrics = 201;
  final hMetrics = List.generate(numberOfHMetrics, (gid) {
    if (gid == 36) return const HMetric(advanceWidth: 600, lsb: 0);
    if (gid == 200) return const HMetric(advanceWidth: 1000, lsb: 0);
    return const HMetric(advanceWidth: 500, lsb: 0);
  });
  final gl =
      buildGlyfAndLoca(List.generate(201, (_) => buildSimpleGlyph()), false);
  return buildTestSfnt(BuildTestSfntOpts(
    unitsPerEm: 1000,
    numGlyphs: 201,
    hMetrics: hMetrics,
    numberOfHMetrics: numberOfHMetrics,
    ascender: 800,
    descender: -200,
    xMin: -50,
    yMin: -200,
    xMax: 1000,
    yMax: 900,
    macStyle: 0,
    extraTables: [
      SfntTable(tag: 'cmap', body: cmap),
      SfntTable(tag: 'name', body: name),
      SfntTable(tag: 'loca', body: gl.loca),
      SfntTable(tag: 'glyf', body: gl.glyf),
    ],
  ));
}

TextRunBox _run(String text, double x, double y, String fontFamily) =>
    a2Run(text, x, y, fontFamily, key: 'run-$x-$y');

PageBox _page(List<LayoutBox> children) => a2Page(children);

List<({int id, String body})> _type0Objects(ParsedPdf pdf) {
  final out = <({int id, String body})>[];
  final re = RegExp(r'/Subtype\s*/Type0\b');
  for (var id = 1; id <= pdf.objectCount; id++) {
    final body = pdf.object(id);
    if (body != null && re.hasMatch(body)) out.add((id: id, body: body));
  }
  return out;
}

int? _refIn(String body, String key) {
  final m = RegExp('/$key\\s+(\\d+)\\s+0\\s+R').firstMatch(body);
  return m == null ? null : int.parse(m.group(1)!);
}

int? _refInArray(String body, String key) {
  final m = RegExp('/$key\\s*\\[(\\d+)\\s+0\\s+R\\]').firstMatch(body);
  return m == null ? null : int.parse(m.group(1)!);
}

String _latin1(Uint8List? bytes) => latin1.decode(bytes ?? Uint8List(0));

String _pageContentText(ParsedPdf pdf) {
  final pages = pdf.pageBodies();
  expect(pages, hasLength(1));
  final contentsId = _refIn(pages[0], 'Contents');
  expect(contentsId, isNotNull);
  final stream = pdf.streamObject(contentsId!);
  expect(stream, isNotNull);
  return _latin1(stream!.payload);
}

List<String> _tjHex(String content) => [
      for (final m in RegExp(r'<([0-9a-fA-F]+)> Tj').allMatches(content))
        m.group(1)!.toUpperCase(),
    ];

/// The per-cid `n [w]` entries of a CIDFont dict's trailing `/W [ … ] >>`.
List<String> _wEntries(String desc) {
  final wMatch = RegExp(r'/W \[ (.*) \] >>').firstMatch(desc);
  return [
    for (final m in RegExp(r'\d+ \[\d+\]').allMatches(wMatch?.group(1) ?? ''))
      m.group(0)!,
  ];
}

// A (3,1) format-4 cmap mapping 'A' (U+0041) → GID 1.
List<CmapEncoding> _cmapAtoGid1() => [
      CmapEncoding(
        platformID: 3,
        encodingID: 1,
        subtable: buildCmapFormat4(const [
          Fmt4Segment(
              startCode: 0x41,
              endCode: 0x41,
              idDelta: 0xffc0,
              idRangeOffset: 0),
          Fmt4Segment(
              endCode: 0xffff, startCode: 0xffff, idDelta: 1, idRangeOffset: 0),
        ]),
      ),
    ];

/// Write the composite-font graph for a single handle straight through a
/// [PdfWriter] and return the parsed PDF plus the Type0 root id.
({ParsedPdf pdf, int t0Id}) _writeFontGraph(
  PdfFontProvider provider,
  PdfFontHandle handle,
) {
  final writer = PdfWriter();
  final ids = provider.writeFontObjects([handle], writer);
  final t0Id = ids[handle];
  if (t0Id == null) {
    throw StateError('expected a Type0 object id for the handle');
  }
  final rootId = writer.allocate();
  writer.writeObject(rootId, '<< /Type /Catalog >>');
  return (pdf: parsePdf(writer.finish(rootId)), t0Id: t0Id);
}

void main() {
  group('createEmbeddedFontProvider — resolveFont + encodeRun', () {
    test(
        'resolves a parsed family to an embedded handle (baseFont = post name, fontKey = family)',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final handle = p.resolveFont(a2Style(fontFamily: 'TestFam'));
      expect(handle.kind, PdfFontKind.embedded);
      expect(handle.fontKey, 'TestFam');
      expect(handle.baseFont, 'TestFam-Regular');
    });

    test(
        'delegates an unknown family to the std-14 fallback (standard14 handle)',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final handle = p.resolveFont(a2Style(fontFamily: 'Arial'));
      expect(handle.kind, PdfFontKind.standard14);
      expect(handle.baseFont, 'Helvetica');
    });

    test(
        'encodeRun maps codepoints to 2-byte big-endian GIDs via the font cmap',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final handle = p.resolveFont(a2Style(fontFamily: 'TestFam'));
      final enc = p.encodeRun(handle, 'A');
      expect(enc.dropped, 0);
      expect(enc.clusters, hasLength(1));
      expect(enc.clusters[0].bytes, [0x00, 0x24]);
      expect(enc.clusters[0].unicode, 'A');
    });

    test(
        'encodeRun handles an astral codepoint as a single cluster (gid 200 → 0x00C8)',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final handle = p.resolveFont(a2Style(fontFamily: 'TestFam'));
      final astral = String.fromCharCode(0x1f600);
      final enc = p.encodeRun(handle, astral);
      expect(enc.clusters, hasLength(1));
      expect(enc.clusters[0].bytes, [0x00, 0xc8]);
      expect(enc.clusters[0].unicode, astral);
    });

    test(
        'encodeRun delegates a std-14 handle to the fallback (WinAnsi single-byte)',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final handle = p.resolveFont(a2Style(fontFamily: 'Arial'));
      final enc = p.encodeRun(handle, 'A');
      expect(enc.clusters[0].bytes, [0x41]);
    });

    test(
        'encodeRun keeps a soft hyphen as a cluster (alignment) but marks it not shown',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final enc =
          p.encodeRun(p.resolveFont(a2Style(fontFamily: 'TestFam')), 'A­B');
      expect(
        [
          for (final c in enc.clusters) [c.unicode, c.shown],
        ],
        [
          ['A', true],
          ['­', false],
          ['B', true],
        ],
      );
    });
  });

  group('createEmbeddedFontProvider — emitPdf integration', () {
    test(
        'emits a Type0/CIDFontType2 graph with a SUBSET FontFile2, subset-tagged /BaseFont, /W, ToUnicode',
        () {
      final ttf = _buildTestFontBytes();
      final p = createEmbeddedFontProvider(fonts: {'TestFam': ttf});
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('A', 10, 20, 'TestFam')]),
        fontProvider: p,
      ));
      final pdf = parsePdf(bytes);

      final t0s = _type0Objects(pdf);
      expect(t0s, hasLength(1));
      final t0 = t0s[0].body;
      expect(t0, contains('/Subtype /Type0'));
      expect(t0, contains('/Encoding /Identity-H'));
      expect(t0, matches(RegExp(r'/BaseFont /[A-Z]{6}\+TestFam-Regular\b')));

      final descId = _refInArray(t0, 'DescendantFonts');
      expect(descId, isNotNull);
      final desc = pdf.object(descId!) ?? '';
      expect(desc, contains('/Subtype /CIDFontType2'));
      expect(desc, matches(RegExp(r'/W \[[^\n]*\b36 \[600\]')));
      expect(desc, matches(RegExp(r'/BaseFont /[A-Z]{6}\+TestFam-Regular\b')));

      final fdId = _refIn(desc, 'FontDescriptor');
      expect(fdId, isNotNull);
      final fd = pdf.object(fdId!) ?? '';
      expect(fd, matches(RegExp(r'/FontName /[A-Z]{6}\+TestFam-Regular\b')));
      final ffId = _refIn(fd, 'FontFile2');
      expect(ffId, isNotNull);
      final ff = pdf.streamObject(ffId!);
      expect(ff, isNotNull);
      final ffPayload = ff?.payload ?? Uint8List(0);
      expect(parseSfnt(ffPayload).numGlyphs, 201);
      expect(ffPayload.length, lessThan(ttf.length));

      final tuId = _refIn(t0, 'ToUnicode');
      expect(tuId, isNotNull);
      final tu = pdf.streamObject(tuId!);
      expect(tu, isNotNull);
      expect(_latin1(tu?.payload), contains('<0024> <0041>'));
    });

    test('emits the 2-byte GID verbatim into the page content stream', () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('A', 10, 20, 'TestFam')]),
        fontProvider: p,
      ));
      expect(_tjHex(_pageContentText(parsePdf(bytes))), ['0024']);
    });

    test(
        'coexists with std-14: a TestFam run + an Arial run → one Type0 + one Type1',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([
          _run('A', 10, 20, 'TestFam'),
          _run('S', 10, 40, 'Arial'),
        ]),
        fontProvider: p,
      ));
      final pdf = parsePdf(bytes);
      expect(_type0Objects(pdf), hasLength(1));
      expect(
          pdf.raw, matches(RegExp(r'/Subtype /Type1 /BaseFont /Helvetica ')));
    });

    test(
        'only emits the USED gids in /W (not all numGlyphs), excluding a never-shown soft hyphen',
        () {
      final p =
          createEmbeddedFontProvider(fonts: {'TestFam': _buildTestFontBytes()});
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('A­A', 10, 20, 'TestFam')]),
        fontProvider: p,
      ));
      final pdf = parsePdf(bytes);
      final t0 = _type0Objects(pdf)[0].body;
      final tuId = _refIn(t0, 'ToUnicode');
      expect(tuId, isNotNull);
      final tuText = _latin1(pdf.streamObject(tuId!)?.payload);
      expect(tuText, contains('1 beginbfchar\n<0024> <0041>\nendbfchar'));
      final descId = _refInArray(t0, 'DescendantFonts')!;
      final desc = pdf.object(descId) ?? '';
      expect(RegExp(r'/W \[ (.*) \] >>').hasMatch(desc), isTrue);
      expect(_wEntries(desc), ['36 [600]']);
    });
  });

  group(
      'createEmbeddedFontProvider — OpenType-CFF embedding (the CID 3-leg invariant)',
      () {
    test(
        'CID-keyed CFF: emits the CID (not the GID); /W + ToUnicode keyed by CID',
        () {
      final otf = buildTestOtf(BuildTestOtfOpts(
        numGlyphs: 3,
        cidKeyed: true,
        cidBase: 5,
        cmap: _cmapAtoGid1(),
        withFdArray: true,
      ));
      final provider = createEmbeddedFontProvider(fonts: {'Test': otf});
      final handle = provider.resolveFont(a2Style(fontFamily: 'Test'));
      final enc = provider.encodeRun(handle, 'A');

      // LEG 1: the 2-byte content code is the CID (5), NOT the GID (1).
      expect(enc.clusters[0].bytes, [0x00, 0x05]);
      expect(enc.clusters[0].unicode, 'A');

      final g = _writeFontGraph(provider, handle);
      final pdf = g.pdf;
      final t0 = pdf.object(g.t0Id) ?? '';
      expect(t0, contains('/Subtype /Type0'));
      expect(t0, contains('/Encoding /Identity-H'));
      expect(t0, matches(RegExp(r'/BaseFont /[A-Z]{6}\+TestCFF\b')));

      final descId = _refInArray(t0, 'DescendantFonts')!;
      final desc = pdf.object(descId) ?? '';
      expect(desc, contains('/Subtype /CIDFontType0'));
      // LEG 2: /W keyed by CID 5, no GID-1 entry.
      expect(_wEntries(desc), ['5 [500]']);
      expect(
        desc,
        matches(RegExp(
            r'/CIDSystemInfo << /Registry \(Adobe\) /Ordering \(Identity\) /Supplement 0 >>')),
      );

      // LEG 3: ToUnicode src CID 0x0005 → 'A'.
      final tuId = _refIn(t0, 'ToUnicode')!;
      final tu = pdf.streamObject(tuId);
      expect(tu, isNotNull);
      expect(_latin1(tu?.payload), contains('<0005> <0041>'));

      final fdId = _refIn(desc, 'FontDescriptor')!;
      final fd = pdf.object(fdId) ?? '';
      expect(fd, matches(RegExp(r'/FontName /[A-Z]{6}\+TestCFF\b')));
      final ffId = _refIn(fd, 'FontFile3')!;
      final ff = pdf.streamObject(ffId);
      expect(ff?.dict, contains('/Subtype /CIDFontType0C'));
      final ffPayload = ff?.payload ?? Uint8List(0);
      final subsetCffInfo = parseCff(ffPayload, 0, ffPayload.length, 3);
      expect(subsetCffInfo.isCidKeyed, isTrue);
      final fullCff = parseSfnt(otf).cff!;
      expect(ffPayload.length, lessThan(fullCff.programBytes.length));
    });

    test(
        'non-CID-keyed CFF: CID==GID end-to-end, well-formed Type0/CIDFontType0 graph',
        () {
      final otf = buildTestOtf(BuildTestOtfOpts(
          numGlyphs: 3, cidKeyed: false, cmap: _cmapAtoGid1()));
      final provider = createEmbeddedFontProvider(fonts: {'Test': otf});
      final handle = provider.resolveFont(a2Style(fontFamily: 'Test'));
      expect(provider.encodeRun(handle, 'A').clusters[0].bytes, [0x00, 0x01]);

      final g = _writeFontGraph(provider, handle);
      final t0 = g.pdf.object(g.t0Id) ?? '';
      final descId = _refInArray(t0, 'DescendantFonts')!;
      final desc = g.pdf.object(descId) ?? '';
      expect(desc, contains('/Subtype /CIDFontType0'));
      expect(_wEntries(desc), ['1 [500]']);
      expect(
        desc,
        matches(RegExp(
            r'/CIDSystemInfo << /Registry \(Adobe\) /Ordering \(Identity\) /Supplement 0 >>')),
      );
    });

    test(
        'glyf font still embeds via the SAME provider (Type0/CIDFontType2 regression)',
        () {
      final ttf = _buildTestFontBytes();
      final provider = createEmbeddedFontProvider(fonts: {'TestFam': ttf});
      final handle = provider.resolveFont(a2Style(fontFamily: 'TestFam'));
      expect(provider.encodeRun(handle, 'A').clusters[0].bytes, [0x00, 0x24]);

      final g = _writeFontGraph(provider, handle);
      final t0 = g.pdf.object(g.t0Id) ?? '';
      expect(t0, matches(RegExp(r'/BaseFont /[A-Z]{6}\+TestFam-Regular\b')));
      final descId = _refInArray(t0, 'DescendantFonts')!;
      final desc = g.pdf.object(descId) ?? '';
      expect(desc, contains('/Subtype /CIDFontType2'));
      expect(desc, matches(RegExp(r'/W \[ 36 \[600\] \] >>')));
      final fdId = _refIn(desc, 'FontDescriptor')!;
      final fd = g.pdf.object(fdId) ?? '';
      expect(fd, matches(RegExp(r'/FontName /[A-Z]{6}\+TestFam-Regular\b')));
      final ffId = _refIn(fd, 'FontFile2')!;
      final ffPayload = g.pdf.streamObject(ffId)?.payload ?? Uint8List(0);
      expect(parseSfnt(ffPayload).numGlyphs, 201);
      expect(ffPayload.length, lessThan(ttf.length));
    });
  });
}
