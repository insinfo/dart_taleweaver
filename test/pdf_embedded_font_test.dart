// Port of packages/pdf/src/embedded-font.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/pdf/emit_pdf.dart';
import 'package:taleweaver/src/pdf/mock_embedded_font_provider.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:test/test.dart';

import 'support/pdf_a2_fixtures.dart';

TextRunBox _run(String text, double x, double y, String fontFamily) =>
    a2Run(text, x, y, fontFamily, key: 'run-$x-$y');

PageBox _page(List<LayoutBox> children) => a2Page(children);

class _Obj {
  final int id;
  final String body;
  const _Obj(this.id, this.body);
}

/// Every object body that is a Type0 composite font.
List<_Obj> _type0Objects(ParsedPdf pdf) {
  final out = <_Obj>[];
  // The parse-back exposes objects only by id; probe ids 1..objectCount.
  for (var id = 1; id <= pdf.objectCount; id++) {
    final body = pdf.object(id);
    if (body != null && RegExp(r'/Subtype\s*/Type0\b').hasMatch(body)) {
      out.add(_Obj(id, body));
    }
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

/// Decode the page-1 content stream by following `/Contents N 0 R`.
String _pageContentText(ParsedPdf pdf) {
  final pages = pdf.pageBodies();
  expect(pages, hasLength(1));
  final contentsId = _refIn(pages[0], 'Contents');
  expect(contentsId, isNotNull);
  final stream = pdf.streamObject(contentsId!);
  expect(stream, isNotNull);
  return latin1.decode(stream!.payload);
}

/// Resolve the `/Fn` resource name that the page's font dict maps to [objId].
String? _fontResourceNameFor(ParsedPdf pdf, int objId) {
  final pages = pdf.pageBodies();
  expect(pages, hasLength(1));
  // NOTE: [^>]* assumes no sub-dict / string-literal values inside /Font.
  final fontDict = RegExp(r'/Font << ([^>]*) >>').firstMatch(pages[0]);
  if (fontDict == null) return null;
  final m = RegExp('(/F\\d+) $objId 0 R').firstMatch(fontDict.group(1)!);
  return m?.group(1);
}

/// Per-cluster `Td` operands (the "<x> <y>" before each `Td`), in order.
List<String> _tdOperands(String content) => RegExp(r'\n([\d.-]+ [\d.-]+) Td\n')
    .allMatches(content)
    .map((m) => m.group(1)!)
    .toList();

/// Per-cluster `<hex> Tj` payloads (inner hex, uppercased), in order.
List<String> _tjHex(String content) => RegExp(r'<([0-9a-fA-F]+)> Tj')
    .allMatches(content)
    .map((m) => m.group(1)!.toUpperCase())
    .toList();

void main() {
  group('embedded composite font object graph (mock provider)', () {
    test(
        'emits a Type0/CIDFontType2 graph with embedded FontFile2, /W, '
        'descriptor, ToUnicode', () {
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockFam']);
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('AB', 10, 20, 'MockFam')]),
        fontProvider: provider,
      ));
      final pdf = parsePdf(bytes);

      // --- Type0 root font ---
      final t0s = _type0Objects(pdf);
      expect(t0s, hasLength(1));
      final t0 = t0s[0].body;
      expect(t0, contains('/Type /Font'));
      expect(t0, contains('/Subtype /Type0'));
      expect(t0, contains('/Encoding /Identity-H'));
      expect(t0, matches(RegExp(r'/DescendantFonts \[\d+ 0 R\]')));
      expect(t0, matches(RegExp(r'/ToUnicode \d+ 0 R')));

      // --- CIDFontType2 descendant ---
      final descId = _refInArray(t0, 'DescendantFonts');
      expect(descId, isNotNull);
      final desc = pdf.object(descId!) ?? '';
      expect(desc, contains('/Type /Font'));
      expect(desc, contains('/Subtype /CIDFontType2'));
      expect(desc, contains('/CIDToGIDMap /Identity'));
      expect(
        desc,
        matches(RegExp(
            r'/CIDSystemInfo << /Registry \(Adobe\) /Ordering \(Identity\) /Supplement 0 >>')),
      );
      expect(desc, matches(RegExp(r'/FontDescriptor \d+ 0 R')));
      expect(desc, matches(RegExp(r'/DW \d+')));
      expect(desc, matches(RegExp(r'/W \[ ')));
      // Known CID width: the mock maps 'A' (U+0041) → cid 65, width 540.
      expect(desc, matches(RegExp(r'/W \[[^\n]*\b65 \[540\]')));

      // --- FontDescriptor ---
      final fdId = _refIn(desc, 'FontDescriptor');
      expect(fdId, isNotNull);
      final fd = fdId == null ? '' : pdf.object(fdId) ?? '';
      expect(fd, contains('/Type /FontDescriptor'));
      expect(fd, matches(RegExp(r'/FontName /\S+')));
      final flagsM = RegExp(r'/Flags (\d+)').firstMatch(fd);
      expect(flagsM, isNotNull);
      expect(int.parse(flagsM!.group(1)!), greaterThan(0));
      final bboxM = RegExp(r'/FontBBox \[([^\]]*)\]').firstMatch(fd);
      expect(bboxM, isNotNull);
      final bboxNums = bboxM!
          .group(1)!
          .trim()
          .split(RegExp(r'\s+'))
          .map(num.tryParse)
          .toList();
      expect(bboxNums, hasLength(4));
      for (final n in bboxNums) {
        expect(n != null && n.isFinite, isTrue);
      }
      expect(fd, contains('/ItalicAngle 0'));
      expect(fd, matches(RegExp(r'/Ascent -?\d+')));
      expect(fd, matches(RegExp(r'/Descent -?\d+')));
      expect(fd, matches(RegExp(r'/CapHeight -?\d+')));
      expect(fd, matches(RegExp(r'/StemV \d+')));
      expect(fd, matches(RegExp(r'/FontFile2 \d+ 0 R')));

      // --- FontFile2 stream: payload byte-equals the mock's program blob ---
      final ffId = _refIn(fd, 'FontFile2');
      expect(ffId, isNotNull);
      final ff = ffId == null ? null : pdf.streamObject(ffId);
      expect(ff, isNotNull);
      final expectedProgram = provider.testProgramBytes('MockFam');
      // streamObject inflates transparently → payload === the program.
      expect(ff!.payload, expectedProgram);
      expect(ff.dict, contains('/Length1 ${expectedProgram.length}'));

      // --- ToUnicode stream present + a valid CMap ---
      final tuId = _refIn(t0, 'ToUnicode');
      expect(tuId, isNotNull);
      final tu = tuId == null ? null : pdf.streamObject(tuId);
      expect(tu, isNotNull);
      final tuText = latin1.decode(tu?.payload ?? Uint8List(0));
      expect(tuText, contains('begincmap'));
      expect(tuText, contains('endcmap'));
      expect(tuText, contains('begincodespacerange'));
      expect(tuText, contains('<0000> <FFFF>'));
      expect(tuText, matches(RegExp('beginbfchar')));
      // 'A' = cid 65 (0x0041) → UTF-16BE 0041
      expect(tuText, contains('<0041> <0041>'));
      // Astral U+1F600 (mock cid 200 = 0x00C8) must emit a UTF-16BE
      // SURROGATE PAIR (D83D DE00) — NOT the UCS-4 scalar 0001F600.
      expect(tuText, contains('<00C8> <D83DDE00>'));
      expect(tuText, isNot(contains('0001F600')));
    });

    test(
        'dedups embedded fonts by fontKey, NOT baseFont (collision: same '
        'baseFont, different programs)', () {
      // Two families both resolve to baseFont "AAAAAA+MockFont" but carry
      // distinct programBytes + distinct fontKey → TWO Type0 objects.
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockA', 'MockB']);
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([
          _run('X', 10, 20, 'MockA'),
          _run('Y', 10, 40, 'MockB'),
        ]),
        fontProvider: provider,
      ));
      final pdf = parsePdf(bytes);

      final t0s = _type0Objects(pdf);
      expect(t0s, hasLength(2));
      for (final o in t0s) {
        expect(o.body, contains('/BaseFont /AAAAAA+MockFont'));
      }

      final payloads = <List<int>>[];
      for (final o in t0s) {
        final descId = _refInArray(o.body, 'DescendantFonts');
        expect(descId, isNotNull);
        final desc = pdf.object(descId!) ?? '';
        final fdId = _refIn(desc, 'FontDescriptor');
        expect(fdId, isNotNull);
        final fd = pdf.object(fdId!) ?? '';
        final ffId = _refIn(fd, 'FontFile2');
        expect(ffId, isNotNull);
        final ff = pdf.streamObject(ffId!);
        expect(ff, isNotNull);
        if (ff != null) payloads.add(ff.payload.toList());
      }
      expect(payloads, hasLength(2));
      // The two embedded programs differ byte-wise.
      expect(payloads[0], isNot(payloads[1]));
      // Sanity: they equal the mock's per-family blobs.
      expect(payloads,
          anyElement(equals(provider.testProgramBytes('MockA').toList())));
      expect(payloads,
          anyElement(equals(provider.testProgramBytes('MockB').toList())));
    });

    test(
        'coexists with standard-14: a delegated (non-embedded) run still emits '
        'a Type1 font', () {
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockFam']);
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([
          _run('E', 10, 20, 'MockFam'),
          _run('S', 10, 40, 'Arial'),
        ]),
        fontProvider: provider,
      ));
      final pdf = parsePdf(bytes);
      // One embedded Type0 + one delegated standard-14 Type1.
      expect(_type0Objects(pdf), hasLength(1));
      expect(
          pdf.raw, matches(RegExp(r'/Subtype /Type1 /BaseFont /Helvetica ')));
    });

    test("emits the mock's 2-byte CIDs verbatim into the page content stream",
        () {
      // 'A' → cid 65 (0x0041), 'B' → cid 66 (0x0042). Each display cluster is
      // its own `Td … <hex> Tj`; the embedded soft hyphen is encoded not-shown,
      // so it emits no CID at all.
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockFam']);
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('A­B', 10, 20, 'MockFam')]),
        fontProvider: provider,
      ));
      final pdf = parsePdf(bytes);
      final content = _pageContentText(pdf);

      // Two per-cluster CID payloads, big-endian 2-byte.
      expect(_tjHex(content), ['0041', '0042']);

      // The `Tf` resource name must be the embedded Type0 font's `/Fn`.
      final t0s = _type0Objects(pdf);
      expect(t0s, hasLength(1));
      final fn = _fontResourceNameFor(pdf, t0s[0].id);
      expect(fn, isNotNull);
      expect(content, contains('$fn 12 Tf'));
      expect(
        content,
        matches(RegExp('$fn 12 Tf\\n[^\\n]+ Td\\n<0041> Tj')),
      );
    });

    test(
        'embedding changes glyph SELECTION, never geometry (Td operands '
        'identical to std-14)', () {
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockFam']);
      final embeddedPdf = parsePdf(emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('AB', 10, 20, 'MockFam')]),
        fontProvider: provider,
      )));
      final std14Pdf = parsePdf(emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([_run('AB', 10, 20, 'Arial')]),
        fontProvider: provider,
      )));
      final embeddedContent = _pageContentText(embeddedPdf);
      final std14Content = _pageContentText(std14Pdf);

      // Geometry (Td) byte-identical across the two.
      expect(_tdOperands(embeddedContent), _tdOperands(std14Content));
      expect(_tdOperands(embeddedContent), hasLength(2));

      // Glyph selection differs: embedded = 2-byte CID, std-14 = WinAnsi.
      expect(_tjHex(embeddedContent), ['0041', '0042']);
      expect(_tjHex(std14Content), ['41', '42']);
    });

    test(
        'std-14 + embedded coexist at the content-stream level (two /Fn, '
        'byte-width discrimination)', () {
      final provider =
          createMockEmbeddedFontProvider(embeddedFamilies: ['MockFam']);
      final bytes = emitPdf(EmitPdfInput(
        pageCount: 1,
        getPage: (_) => _page([
          _run('A', 10, 20, 'MockFam'),
          _run('S', 10, 40, 'Arial'),
        ]),
        fontProvider: provider,
      ));
      final pdf = parsePdf(bytes);
      final content = _pageContentText(pdf);

      // The page font dict carries TWO distinct /Fn names.
      final names = RegExp(r'(/F\d+) \d+ 0 R')
          .allMatches(pdf.pageBodies()[0])
          .map((m) => m.group(1)!)
          .toSet();
      expect(names.length, 2);

      final t0s = _type0Objects(pdf);
      expect(t0s, hasLength(1));
      final embeddedFn = _fontResourceNameFor(pdf, t0s[0].id);
      expect(embeddedFn, isNotNull);

      // The content stream switches `Tf` between the two fonts.
      final tfNames = RegExp(r'(/F\d+) 12 Tf')
          .allMatches(content)
          .map((m) => m.group(1)!)
          .toList();
      expect(tfNames.toSet().length, 2);

      // Embedded 'A' → 2-byte CID hex <0041>, under the embedded /Fn.
      expect(
        content,
        matches(RegExp('$embeddedFn 12 Tf\\n[^\\n]+ Td\\n<0041> Tj')),
      );
      // Std-14 'S' (U+0053) → WinAnsi single-byte <53>, under another /Fn.
      final std14Fn = tfNames.firstWhere((n) => n != embeddedFn);
      expect(
        content,
        matches(RegExp('$std14Fn 12 Tf\\n[^\\n]+ Td\\n<53> Tj')),
      );
    });
  });
}
