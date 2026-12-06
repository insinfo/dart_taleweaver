// Port of `packages/pdf/src/emit-pdf.test.ts` (+ its
// `__snapshots__/emit-pdf.test.ts.snap` byte-golden).
//
// Dart fixture adaptations (the Dart layout model differs from the TS
// structural casts):
// - TS `linkRun` (a text-run carrying a layout `link` attr) → a plain
//   [TextRunBox] whose URL is surfaced through `EmitPdfInput.linkOf` (the
//   Dart emitter's link seam; `TextRunBox` has no `link` field).
// - TS `imageBox` (a `display:block` box with `metadata.image`) → [ImageBox].
// - TS `xrefAtom` (an `inline-block` with `targetId`) → the Dart cross-ref
//   atom shape: an empty-text [TextRunBox] carrying
//   `metadata.embedType == 'cross-reference'` + `metadata.targetId`, picked up
//   by `defaultInternalTargetOf`.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:taleweaver/src/pdf/mock_image_provider.dart';
import 'package:test/test.dart';

import 'support/pdf_c2_fixtures.dart';

// URL per linked run (TS `TextRunBox.link`).
final Expando<String> _links = Expando<String>('link');

String? _linkOf(TextRunBox box) => _links[box];

TextRunBox run(String text, double x, double y, [int fontWeight = 400]) =>
    textRun(text, x, y, fontWeight: fontWeight);

TextRunBox linkRun(String text, String link, double x, double y) {
  final box = textRun(text, x, y);
  _links[box] = link;
  return box;
}

PageBox page(List<LayoutBox> children) => pageOf(children);

PageBox pageH(double height, List<LayoutBox> children) =>
    pageOf(children, width: 400, height: height);

PageBox pageWithFootnote(
  List<LayoutBox> children,
  List<LayoutBox> footnoteChildren,
) =>
    pageOf(
      children,
      footnoteSlot: BlockBox(
        key: 'footnote-slot',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 200,
        blockSize: 40,
        x: 0,
        y: 0,
        width: 200,
        height: 40,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        computedStyle: makeComputedStyle(),
        children: footnoteChildren,
      ),
    );

ImageBox imageBox(
  String src,
  double width,
  double height,
  double x,
  double y,
) =>
    ImageBox(
      key: 'img:$src@$x,$y',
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
      src: src,
    );

TextRunBox xrefAtom(String targetId, double x, double y) => TextRunBox(
      key: 'xref:$targetId@$x,$y',
      inlineOffset: x,
      blockOffset: y,
      inlineSize: 24,
      blockSize: 16,
      x: x,
      y: y,
      width: 24,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: makeComputedStyle(),
      text: '',
      metadata: LayoutBoxMetadata(
        embedType: 'cross-reference',
        targetId: targetId,
      ),
    );

List<PageBox> pages2(
  List<LayoutBox> pageZeroChildren,
  List<LayoutBox> pageOneChildren,
) =>
    [page(pageZeroChildren), page(pageOneChildren)];

Uint8List emit({
  required int pageCount,
  required PageBox Function(int i) getPage,
  PdfImageProvider? imageProvider,
  PdfDestination? Function(String targetId)? resolveInternalDestination,
  List<PdfOutlineNode>? outline,
}) =>
    emitPdf(EmitPdfInput(
      pageCount: pageCount,
      getPage: getPage,
      imageProvider: imageProvider,
      resolveInternalDestination: resolveInternalDestination,
      outline: outline,
      linkOf: _linkOf,
    ));

int _count(Pattern p, String s) => p.allMatches(s).length;

// Byte-golden of the TS snapshot `emitPdf > byte-golden: std-14 output is
// stable (regression gate) 1`. The snapshot stores the latin1-decoded bytes;
// vitest normalised one CR (0x0D) inside the FlateDecode payload to LF, so
// the golden below restores that byte (verified: the zlib Adler-32 of the
// restored payload checks out and inflates to the expected operators).
const _goldenBase64 =
    'JVBERi0xLjcKMSAwIG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEgL0Jhc2VG'
    'b250IC9IZWx2ZXRpY2EgL0VuY29kaW5nIC9XaW5BbnNpRW5jb2RpbmcgPj4KZW5kb2JqCjIg'
    'MCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVsdmV0'
    'aWNhLUJvbGQgL0VuY29kaW5nIC9XaW5BbnNpRW5jb2RpbmcgPj4KZW5kb2JqCjMgMCBvYmoK'
    'PDwgL1R5cGUgL1BhZ2VzIC9Db3VudCAxIC9LaWRzIFs0IDAgUl0gPj4KZW5kb2JqCjQgMCBv'
    'YmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAzIDAgUiAvTWVkaWFCb3ggWzAgMCAxNTAgNzVd'
    'IC9SZXNvdXJjZXMgPDwgL0ZvbnQgPDwgL0YwIDEgMCBSIC9GMSAyIDAgUiA+PiA+PiAvQ29u'
    'dGVudHMgNSAwIFIgPj4KZW5kb2JqCjUgMCBvYmoKPDwgL0xlbmd0aCAxMDMgL0ZpbHRlciAv'
    'RmxhdGVEZWNvZGUgPj4Kc3RyZWFtCnicM1AAwaJ0LqcQLn03AwVDI4WQNC5zPVMFE0sgEZLC'
    'ZWNqZKcQksXlGoKqxtAYWZGZKXZFIHmEInOYIlRrDZGsNTaBKjZBtRamBmwtXJFZGnZFIBsR'
    'ipKxKjIyRVFkAlMEAN3yOZIKZW5kc3RyZWFtCmVuZG9iago2IDAgb2JqCjw8IC9UeXBlIC9D'
    'YXRhbG9nIC9QYWdlcyAzIDAgUiA+PgplbmRvYmoKeHJlZgowIDcKMDAwMDAwMDAwMCA2NTUz'
    'NSBmIAowMDAwMDAwMDA5IDAwMDAwIG4gCjAwMDAwMDAxMDYgMDAwMDAgbiAKMDAwMDAwMDIw'
    'OCAwMDAwMCBuIAowMDAwMDAwMjY1IDAwMDAwIG4gCjAwMDAwMDA0MDAgMDAwMDAgbiAKMDAw'
    'MDAwMDU3NSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXplIDcgL1Jvb3QgNiAwIFIgPj4Kc3Rh'
    'cnR4cmVmCjYyNAolJUVPRgo=';

void main() {
  group('emitPdf', () {
    test('emits a valid multi-page PDF with the right object graph', () {
      final pages = [
        page([run('Hello', 10, 20)]),
        page([run('World', 10, 20)]),
      ];
      final bytes = emit(pageCount: 2, getPage: (i) => nth(pages, i, 'page'));
      final pdf = parsePdf(bytes);

      expect(pdf.raw.startsWith('%PDF-1.7'), isTrue);
      expect(pdf.raw.trimRight().endsWith('%%EOF'), isTrue);

      final rootId = pdf.rootId();
      expect(rootId, isNotNull);
      final catalog = rootId == null ? '' : pdf.object(rootId) ?? '';
      expect(catalog, contains('/Type /Catalog'));
      expect(catalog, matches(RegExp(r'/Pages \d+ 0 R')));

      final pageBodies = pdf.pageBodies();
      expect(pageBodies, hasLength(2));
      for (final body in pageBodies) {
        expect(body, contains('/MediaBox [0 0 150 75]')); // 200*0.75 x 100*0.75
        expect(body, matches(RegExp(r'/Contents \d+ 0 R')));
        expect(body, contains('/Font'));
      }
    });

    test(
        'writes one font object per distinct base font, with consistent /Fn names',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('Reg', 10, 20), run('Bold', 10, 40, 700)]),
      );
      final pdf = parsePdf(bytes);
      final raw = pdf.raw;

      expect(_count('/BaseFont /Helvetica ', raw), 1);
      expect(_count('/BaseFont /Helvetica-Bold ', raw), 1);

      final content = allContentText(pdf);
      expect(content, matches(RegExp(r'/F0 12 Tf')));
      expect(content, matches(RegExp(r'/F1 12 Tf')));

      final pageBody = nth(pdf.pageBodies(), 0, 'page body');
      final fontDict = RegExp(r'/Font << ([^>]*) >>').firstMatch(pageBody);
      expect(fontDict, isNotNull);
      final dictRefs = RegExp(r'/F\d+ (\d+) 0 R')
          .allMatches(fontDict?.group(1) ?? '')
          .map((m) => int.parse(m.group(1)!))
          .toList();
      expect(dictRefs, hasLength(2));
      for (final id in dictRefs) {
        expect(pdf.object(id), isNotNull);
      }
    });

    test('places text at the correct PDF baseline', () {
      final bytes =
          emit(pageCount: 1, getPage: (_) => page([run('A', 10, 20)]));
      // baselineY = 20 + (16-12)/2 + 12 = 34; PDF y = (100-34)*0.75 = 49.5;
      // x = 10*0.75 = 7.5
      final content = allContentText(parsePdf(bytes));
      expect(content, contains('7.5 49.5 Td'));
      expect(content, contains('<41> Tj'));
    });

    test(
        'emits an Image XObject, references it in /Resources, and places it via q cm Do Q',
        () {
      // rectYUp(10, 20, 200, 100, 200) = [7.5, 60, 150, 75]
      // cm = [150, 0, 0, 75, 7.5, 60].
      final imageProvider = createMockImageProvider(
          images: const {'/a.png': MockImageSpec(w: 4, h: 4)});
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => pageH(200, [imageBox('/a.png', 200, 100, 10, 20)]),
        imageProvider: imageProvider,
      );
      final pdf = parsePdf(bytes);
      final raw = pdf.raw;

      expect(_count('/Subtype /Image', raw), 1);

      final pageBody = nth(pdf.pageBodies(), 0, 'page body');
      final xobjDict =
          RegExp(r'/XObject << (/Im0 (\d+) 0 R) >>').firstMatch(pageBody);
      expect(xobjDict, isNotNull);
      final imObjId = int.parse(xobjDict!.group(2)!);
      expect(pdf.object(imObjId), contains('/Subtype /Image'));

      expect(
          allContentText(pdf), contains('q\n150 0 0 75 7.5 60 cm\n/Im0 Do\nQ'));
    });

    test(
        'draws a grey #f0f0f0 placeholder (no XObject) when the image cannot be resolved',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) =>
            pageH(200, [imageBox('/missing.png', 200, 100, 10, 20)]),
      );
      final pdf = parsePdf(bytes);
      final raw = pdf.raw;
      final content = allContentText(pdf);

      expect(raw, isNot(contains('/Subtype /Image')));
      expect(content, isNot(contains(' Do\n')));
      expect(content, contains('0.9412 0.9412 0.9412 rg\n7.5 60 150 75 re\nf'));
      final pageBody = parsePdf(bytes).pageBodies().first;
      expect(pageBody, isNot(contains('/XObject')));
    });

    test(
        'dedups a repeated image src to one XObject with two /Im0 Do placements',
        () {
      final imageProvider = createMockImageProvider(
          images: const {'/a.png': MockImageSpec(w: 4, h: 4)});
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => pageH(300, [
          imageBox('/a.png', 200, 100, 10, 20),
          imageBox('/a.png', 200, 100, 10, 140),
        ]),
        imageProvider: imageProvider,
      );
      final pdf = parsePdf(bytes);

      expect(_count('/Subtype /Image', pdf.raw), 1);
      expect(_count('/Im0 Do', allContentText(pdf)), 2);
    });

    test('dedups the same image across two pages to one XObject', () {
      final imageProvider = createMockImageProvider(
          images: const {'/a.png': MockImageSpec(w: 4, h: 4)});
      final pages = [
        pageH(200, [imageBox('/a.png', 200, 100, 10, 20)]),
        pageH(200, [imageBox('/a.png', 200, 100, 10, 20)]),
      ];
      final bytes = emit(
        pageCount: 2,
        getPage: (i) => nth(pages, i, 'page'),
        imageProvider: imageProvider,
      );
      final pdf = parsePdf(bytes);

      expect(_count('/Subtype /Image', pdf.raw), 1); // ONE XObject
      expect(_count('/Im0 Do', allContentText(pdf)), 2); // both pages
    });

    test(
        'image-free doc has NO /XObject key in /Resources (byte-golden invariant)',
        () {
      final bytes =
          emit(pageCount: 1, getPage: (_) => page([run('Hi', 10, 20)]));
      final pageBody = parsePdf(bytes).pageBodies().first;
      expect(pageBody, contains('/Resources << /Font <<'));
      expect(pageBody, isNot(contains('/XObject')));
    });

    test(
        'emits a /Link annotation with /URI + geometry-exact /Rect for a linked run',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([linkRun('click', 'https://x.com', 10, 20)]),
      );
      final pdf = parsePdf(bytes);
      final pageBody = nth(pdf.pageBodies(), 0, 'page body');
      final m = RegExp(r'/Annots \[\s*(\d+) 0 R').firstMatch(pageBody);
      expect(m, isNotNull);
      final annot = pdf.object(int.parse(m!.group(1)!)) ?? '';
      expect(annot, contains('/Subtype /Link'));
      expect(annot, contains('/Border [0 0 0]'));
      expect(annot,
          contains('/A << /Type /Action /S /URI /URI (https://x.com) >>'));
      expect(annot, matches(RegExp(r'/Rect \[[\d.]+ [\d.]+ [\d.]+ [\d.]+\]')));
      // rectYUp(10, 20, 40, 16, 100) → [7.5, 48, 30, 12] → [7.5 48 37.5 60].
      expect(annot, contains('/Rect [7.5 48 37.5 60]'));
    });

    test(
        'omits /Annots entirely for a link-free doc (byte-golden no-regression)',
        () {
      final bytes =
          emit(pageCount: 1, getPage: (_) => page([run('Hi', 10, 20)]));
      final pageBody = nth(parsePdf(bytes).pageBodies(), 0, 'page body');
      expect(pageBody, isNot(contains('/Annots')));
    });

    test('drops a javascript: / relative link (no annotation)', () {
      final jsBytes = emit(
        pageCount: 1,
        getPage: (_) => page([linkRun('evil', 'javascript:alert(1)', 10, 20)]),
      );
      expect(nth(parsePdf(jsBytes).pageBodies(), 0, 'page body'),
          isNot(contains('/Annots')));
      final relBytes = emit(
        pageCount: 1,
        getPage: (_) => page([linkRun('rel', '/local/path', 10, 20)]),
      );
      expect(nth(parsePdf(relBytes).pageBodies(), 0, 'page body'),
          isNot(contains('/Annots')));
    });

    test('emits one /Link per line fragment for a wrapped link', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([
          linkRun('wrapped', 'https://x.com', 10, 20),
          linkRun('link', 'https://x.com', 10, 40),
        ]),
      );
      final pdf = parsePdf(bytes);
      final pageBody = nth(pdf.pageBodies(), 0, 'page body');
      final annotIds = annotIdsOf(pageBody);
      expect(annotIds, isNotNull);
      expect(annotIds, hasLength(2));
      for (final id in annotIds!) {
        final annot = pdf.object(id) ?? '';
        expect(annot, contains('/Subtype /Link'));
        expect(annot, contains('/URI (https://x.com)'));
      }
    });

    test('skips a non-Latin1 URL gracefully (no crash, no annotation)', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([linkRun('link', 'https://例え.test', 10, 20)]),
      );
      final pageBody = nth(parsePdf(bytes).pageBodies(), 0, 'page body');
      expect(pageBody, isNot(contains('/Annots')));
    });

    test('emits a /Link on each page for a link spanning a page break', () {
      final pages = [
        page([linkRun('part1', 'https://x.com', 10, 20)]),
        page([linkRun('part2', 'https://x.com', 10, 20)]),
      ];
      final bytes = emit(pageCount: 2, getPage: (i) => nth(pages, i, 'page'));
      final pdf = parsePdf(bytes);
      final bodies = pdf.pageBodies();
      expect(bodies, hasLength(2));
      for (final body in bodies) {
        final annotIds = annotIdsOf(body);
        expect(annotIds, isNotNull);
        expect(annotIds, hasLength(1));
        final annot = pdf.object(nth(annotIds!, 0, 'annot id')) ?? '';
        expect(annot, contains('/URI (https://x.com)'));
      }
    });

    test('emits a /Link for a link inside a footnote body', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => pageWithFootnote(
          [run('body', 10, 20)],
          [linkRun('cite', 'https://x.com', 10, 60)],
        ),
      );
      final pdf = parsePdf(bytes);
      final pageBody = nth(pdf.pageBodies(), 0, 'page body');
      final annotIds = annotIdsOf(pageBody);
      expect(annotIds, isNotNull);
      expect(annotIds, hasLength(1));
      final annot = pdf.object(nth(annotIds!, 0, 'annot id')) ?? '';
      expect(annot, contains('/Subtype /Link'));
      expect(annot, contains('/URI (https://x.com)'));
    });

    test(
        "emits a /GoTo /Link annot referencing the target page's object + /XYZ dest",
        () {
      final pages =
          pages2([xrefAtom('target-B', 10, 20)], [run('Heading B', 10, 20)]);
      final bytes = emit(
        pageCount: 2,
        getPage: (i) => nth(pages, i, 'page'),
        resolveInternalDestination: (t) => t == 'target-B'
            ? const PdfDestination(pageIndex: 1, yTopPx: 50, xLeftPx: 72)
            : null,
      );
      final pdf = parsePdf(bytes);

      final page0 = nth(pdf.pageBodies(), 0, 'page 0 body');
      final m = RegExp(r'/Annots \[\s*(\d+) 0 R').firstMatch(page0);
      expect(m, isNotNull);
      final annot = pdf.object(int.parse(m!.group(1)!)) ?? '';
      expect(annot, contains('/Subtype /Link'));
      expect(annot, contains('/Border [0 0 0]'));

      final page1ObjId = pageObjIdAt(pdf, 1);
      // pointYUp(72, 50, 100) → [54, 37.5]
      expect(
          annot,
          contains(
              '/A << /Type /Action /S /GoTo /D [$page1ObjId 0 R /XYZ 54 37.5 0] >>'));

      // rectYUp(10, 20, 24, 16, 100) → [7.5, 48, 18, 12] → [7.5 48 25.5 60].
      expect(annot, contains('/Rect [7.5 48 25.5 60]'));
    });

    test(
        'drops a broken internal cross-ref (resolver → null) with no /GoTo annot',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([xrefAtom('nonexistent', 10, 20)]),
        resolveInternalDestination: (_) => null,
      );
      final pageBody = nth(parsePdf(bytes).pageBodies(), 0, 'page body');
      expect(pageBody, isNot(contains('/Annots')));
      expect(pageBody, isNot(contains('/GoTo')));
    });

    test(
        'emits no /GoTo annot when a cross-ref atom is present but NO resolver is injected',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([xrefAtom('target-B', 10, 20)]),
      );
      final pageBody = nth(parsePdf(bytes).pageBodies(), 0, 'page body');
      expect(pageBody, isNot(contains('/Annots')));
      expect(pageBody, isNot(contains('/GoTo')));
    });

    test(
        'merges internal /GoTo and external /URI annots into one /Annots array',
        () {
      final pages = pages2(
        [
          linkRun('ext', 'https://x.com', 10, 20),
          xrefAtom('target-B', 10, 40),
        ],
        [run('Heading B', 10, 20)],
      );
      final bytes = emit(
        pageCount: 2,
        getPage: (i) => nth(pages, i, 'page'),
        resolveInternalDestination: (t) => t == 'target-B'
            ? const PdfDestination(pageIndex: 1, yTopPx: 50, xLeftPx: 72)
            : null,
      );
      final pdf = parsePdf(bytes);
      final page0 = nth(pdf.pageBodies(), 0, 'page 0 body');
      final annotIds = annotIdsOf(page0);
      expect(annotIds, isNotNull);
      expect(annotIds, hasLength(2));
      final annotBodies = annotIds!.map((id) => pdf.object(id) ?? '').toList();
      expect(
          annotBodies.any(
              (b) => b.contains('/S /URI') && b.contains('(https://x.com)')),
          isTrue);
      expect(annotBodies.any((b) => b.contains('/S /GoTo')), isTrue);
    });

    test(
        'omits /Annots for an internal-link-free page even when a resolver is injected',
        () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('Hi', 10, 20)]),
        resolveInternalDestination: (_) =>
            const PdfDestination(pageIndex: 0, yTopPx: 0, xLeftPx: 0),
      );
      final pageBody = nth(parsePdf(bytes).pageBodies(), 0, 'page body');
      expect(pageBody, isNot(contains('/Annots')));
    });

    // ---- #523: catalog-level /Outlines (bookmark tree) ---------------------

    ({int rootId, String rootBody}) outlineRoot(ParsedPdf pdf) {
      final catalog = catalogBody(pdf);
      final m = RegExp(r'/Outlines (\d+) 0 R').firstMatch(catalog);
      if (m == null) throw StateError('catalog missing /Outlines');
      final id = int.parse(m.group(1)!);
      return (rootId: id, rootBody: pdf.object(id) ?? '');
    }

    ({int id, String body}) refOf(ParsedPdf pdf, String body, String key) {
      final m = RegExp('/$key (\\d+) 0 R').firstMatch(body);
      if (m == null) throw StateError('dict missing /$key');
      final id = int.parse(m.group(1)!);
      return (id: id, body: pdf.object(id) ?? '');
    }

    ({int id, String body}) firstChildOf(ParsedPdf pdf, String body) =>
        refOf(pdf, body, 'First');
    ({int id, String body}) nextOf(ParsedPdf pdf, String body) =>
        refOf(pdf, body, 'Next');

    test(
        'emits a /Outlines bookmark tree with /Dest, parent/sibling links, and counts',
        () {
      const outline = [
        PdfOutlineNode(
          title: 'Intro',
          dest: PdfDestination(pageIndex: 0, yTopPx: 20, xLeftPx: 10),
          children: [
            PdfOutlineNode(
              title: 'Background',
              dest: PdfDestination(pageIndex: 1, yTopPx: 30, xLeftPx: 5),
            ),
          ],
        ),
        PdfOutlineNode(
          title: 'Method',
          dest: PdfDestination(pageIndex: 1, yTopPx: 40, xLeftPx: 8),
        ),
      ];
      final pages = pages2([run('a', 10, 20)], [run('b', 10, 20)]);
      final bytes = emit(
        pageCount: 2,
        getPage: (i) => nth(pages, i, 'page'),
        outline: outline,
      );
      final pdf = parsePdf(bytes);

      expect(catalogBody(pdf), matches(RegExp(r'/Outlines \d+ 0 R')));

      // Per PDF §12.3.3: /Count = all visible items at ALL levels = 3.
      final (:rootId, :rootBody) = outlineRoot(pdf);
      expect(rootBody, contains('/Type /Outlines'));
      expect(rootBody, contains('/Count 3'));
      expect(rootBody, matches(RegExp(r'/First \d+ 0 R')));
      expect(rootBody, matches(RegExp(r'/Last \d+ 0 R')));

      final intro = firstChildOf(pdf, rootBody);
      expect(intro.body, contains('/Title (Intro)'));
      expect(intro.body, contains('/Count 1'));
      expect(intro.body, contains('/Parent $rootId 0 R'));
      expect(intro.body, matches(RegExp(r'/Next \d+ 0 R')));
      final page0ObjId = pageObjIdAt(pdf, 0);
      // pointYUp(10, 20, 100) → [7.5, 60]
      expect(intro.body, contains('/Dest [$page0ObjId 0 R /XYZ 7.5 60 0]'));

      final bg = firstChildOf(pdf, intro.body);
      expect(bg.body, contains('/Title (Background)'));
      expect(bg.body, contains('/Parent ${intro.id} 0 R'));
      final page1ObjId = pageObjIdAt(pdf, 1);
      // pointYUp(5, 30, 100) → [3.75, 52.5]
      expect(bg.body, contains('/Dest [$page1ObjId 0 R /XYZ 3.75 52.5 0]'));

      final method = nextOf(pdf, intro.body);
      expect(method.body, contains('/Title (Method)'));
      expect(method.body, isNot(contains('/Count')));
      expect(method.body, isNot(contains('/First')));
    });

    test('omits /Outlines entirely when no outline is supplied', () {
      final bytes =
          emit(pageCount: 1, getPage: (_) => page([run('Hi', 10, 20)]));
      expect(catalogBody(parsePdf(bytes)), isNot(contains('/Outlines')));
    });

    test('omits /Outlines for an empty outline array', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('Hi', 10, 20)]),
        outline: const [],
      );
      expect(catalogBody(parsePdf(bytes)), isNot(contains('/Outlines')));
    });

    test('encodes a non-Latin outline title as a UTF-16BE /Title', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('a', 10, 20)]),
        outline: const [
          PdfOutlineNode(
            title: '中文',
            dest: PdfDestination(pageIndex: 0, yTopPx: 20, xLeftPx: 10),
          ),
        ],
      );
      final pdf = parsePdf(bytes);
      final item = firstChildOf(pdf, outlineRoot(pdf).rootBody);
      // U+4E2D U+6587 → BOM FEFF + 4E2D 6587.
      expect(item.body, contains('/Title <FEFF4E2D6587>'));
    });

    test('emits an outline item with no /Dest when dest is null', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('a', 10, 20)]),
        outline: const [PdfOutlineNode(title: 'Orphan', dest: null)],
      );
      final pdf = parsePdf(bytes);
      final item = firstChildOf(pdf, outlineRoot(pdf).rootBody);
      expect(item.body, contains('/Title (Orphan)'));
      expect(item.body, isNot(contains('/Dest')));
    });

    test('byte-golden: std-14 output is stable (regression gate)', () {
      final bytes = emit(
        pageCount: 1,
        getPage: (_) => page([run('Reg', 10, 20), run('Bold', 10, 40, 700)]),
      );
      final golden = base64.decode(_goldenBase64);
      expect(decodeLatin1(bytes), equals(decodeLatin1(golden)));
    });
  });
}
