// Parity port of the TS selection-geometry suites:
//   packages/print/src/cursor/selection-geometry.test.ts
//   packages/print/src/cursor/selection-geometry-context.test.ts
//   packages/print/src/cursor/selection-geometry-object.test.ts
//   packages/print/src/cursor/selection-geometry-virtual.test.ts
//
// Layouts come from the real Dart pipeline (LayoutDriver + span IFC, mock
// shaper 8×16); rects are page-relative (TS contract).
import 'package:taleweaver/src/core/cursor/object_range.dart';
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/selection_geometry.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_compare.dart'
    show selectionContextOf;
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

Position pos(String id, int offset) =>
    Position(blockId: bid(id), offset: offset);

Span span(Position a, Position f) => Span(anchor: a, focus: f);

List<PageSelectionRect> rectsOf(State state, Span s, Object layout) =>
    computeSelectionRects(state, s, layout, shaper: mockShaper);

State twoParas(String a, String b) => paragraphs([a, b], ids: ['p1', 'p2']);

State verticalDoc(String wm, String text) => buildDoc([
      B('doc', 'document', attrs: {'writingMode': wm}),
      B('p', 'paragraph',
          parent: 'doc', inline: txt(text), attrs: {'writingMode': wm}),
    ]);

State transformedParagraph(String text, String transform) => buildDoc([
      const B('doc', 'document'),
      B('p', 'paragraph',
          parent: 'doc',
          inline: InlineContent([
            TextItem(text: text, attrs: {'textTransform': transform}),
          ])),
    ]);

List<AbsoluteLineBox> pLines(List<PageBox> pages) =>
    getPagesLineIndex(pages).linesOf(bid('p'));

const _noTextTransform =
    'TS-only layout: the Dart span IFC does not apply text-transform display '
    'strings (no ß→SS expansion / sourceDisplayLengths); "aß" renders as 2 '
    'glyphs, so the transformed geometry cannot be produced';

const _noVerticalLayout =
    'TS-only layout: the Dart IFC/pagination does not physicalize vertical '
    'writing modes (lines stack along physical Y with horizontal run geometry '
    'and the hanging space wraps onto its own line), so the vertical '
    'projection fixtures (3 lines mirrored along physical X) cannot be built';

void main() {
  group('selection-geometry.test.ts › computeSelectionRects (new)', () {
    test('returns one rect for a single-block single-line span', () {
      final state = singleParagraph('hello world');
      final rects =
          rectsOf(state, span(pos('p', 1), pos('p', 4)), layoutPages(state));
      expect(rects.length, 1);
      expect(rects[0].x, 8);
      expect(rects[0].width, 24);
      expect(rects[0].pageIndex, 0);
    });

    test('returns multiple rects for a span crossing a soft-wrap boundary', () {
      final state = singleParagraph('abcdefghi ' * 20);
      final rects = rectsOf(state, span(pos('p', 50), pos('p', 150)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, greaterThanOrEqualTo(2));
    });

    test('returns rects across two blocks for a multi-block span', () {
      final state = twoParas('hello', 'world');
      final rects =
          rectsOf(state, span(pos('p1', 2), pos('p2', 3)), layoutPages(state));
      expect(rects.length, greaterThanOrEqualTo(2));
      expect(rects.last.y, greaterThan(rects.first.y));
    });

    test('returns rects on each page for a selection crossing a page break',
        () {
      final state = paragraphs(['line1', 'line2', 'line3', 'line4', 'line5'],
          ids: ['p1', 'p2', 'p3', 'p4', 'p5']);
      const config = PrintLayoutConfig(
          pageSize: PrintPageSize(800, 60),
          margins: PrintPageMargins(top: 10, bottom: 10, left: 0, right: 0),
          pageGap: 0);
      final rects = rectsOf(state, span(pos('p1', 0), pos('p5', 5)),
          layoutPages(state, config: config));
      expect(
          {for (final r in rects) r.pageIndex}.length, greaterThanOrEqualTo(2));
    });

    test('returns empty array for a collapsed (anchor === focus) span', () {
      final state = singleParagraph('hello');
      expect(rectsOf(state, span(pos('p', 2), pos('p', 2)), layoutPages(state)),
          isEmpty);
    });

    test(
        'includes a paragraph-break bridge rect at the end of the source paragraph',
        () {
      final state = twoParas('hello', 'world');
      final rects =
          rectsOf(state, span(pos('p1', 3), pos('p2', 3)), layoutPages(state));
      expect(rects.length, greaterThanOrEqualTo(2));
      expect(rects[0].x, 24);
      expect(rects[0].width, greaterThan(40 - 24));
    });

    test(
        'handles a span ending at offset 0 of the next block (zero-extent in end-block)',
        () {
      final state = twoParas('hello', 'world');
      final rects =
          rectsOf(state, span(pos('p1', 2), pos('p2', 0)), layoutPages(state));
      expect(rects.length, greaterThanOrEqualTo(1));
      expect(rects[0].x, 16);
    });

    test('paints one rect per line when selection crosses one empty paragraph',
        () {
      final state = paragraphs(['hello', '', 'world'], ids: ['p1', 'p2', 'p3']);
      final rects =
          rectsOf(state, span(pos('p1', 3), pos('p3', 3)), layoutPages(state));
      expect(rects.length, 3);
      expect(rects[1].y, greaterThan(rects[0].y));
      expect(rects[2].y, greaterThan(rects[1].y));
      expect(rects[1].width, greaterThan(0));
      expect(rects[1].height, greaterThan(0));
    });

    test('paints rects for N consecutive empty paragraphs in a selection', () {
      final state = paragraphs(['start', '', '', '', 'end'],
          ids: ['p1', 'p2', 'p3', 'p4', 'p5']);
      final rects =
          rectsOf(state, span(pos('p1', 0), pos('p5', 3)), layoutPages(state));
      expect(rects.length, 5);
      for (var i = 1; i <= 3; i++) {
        expect(rects[i].width, greaterThan(0));
        expect(rects[i].height, greaterThan(0));
      }
    });

    test(
        'empty paragraph rect is NARROW (paragraph-break indicator only), not full-line',
        () {
      final state = paragraphs(['aaa', '', 'zzz'], ids: ['p1', 'p2', 'p3']);
      final rects = rectsOf(state, span(pos('p1', 0), pos('p3', 3)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, 3);
      expect(rects[1].width, lessThan(50));
      expect(rects[1].width, greaterThan(0));
    });

    test(
        'paints a rect inside a single empty paragraph when selection starts at its end and extends to next block',
        () {
      final state = twoParas('', 'next');
      final rects =
          rectsOf(state, span(pos('p1', 0), pos('p2', 2)), layoutPages(state));
      expect(rects.length, 2);
      expect(rects[0].width, greaterThan(0));
      expect(rects[0].height, greaterThan(0));
    });

    test(
        'does not regress: single-line selection in a non-empty paragraph still produces text-width rect (not full-line)',
        () {
      final state = singleParagraph('hello world');
      final rects = rectsOf(state, span(pos('p', 1), pos('p', 4)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, 1);
      expect(rects[0].width, 24);
    });

    test('produces a rect covering content around an embed item', () {
      final state = buildDoc([
        const B('doc', 'document'),
        const B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              TextItem(text: 'ab'),
              EmbedItem(
                  embedType: 'fn-anchor', attrs: {'contentBlockId': 'fn'}),
              TextItem(text: 'cd'),
            ])),
      ], embedContents: [
        B('fn', 'paragraph', inline: txt('body')),
      ]);
      final rects =
          rectsOf(state, span(pos('p', 1), pos('p', 4)), layoutPages(state));
      expect(rects.length, greaterThanOrEqualTo(1));
      expect(rects[0].pageIndex, 0);
      expect(rects[0].width, greaterThan(0));
    });

    test(
        "selects the full 'SS' for a length-changing transform (ß→SS), not half",
        skip: _noTextTransform, () {
      final state = transformedParagraph('aß', 'uppercase');
      final rects = rectsOf(state, span(pos('p', 1), pos('p', 2)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, 1);
      expect(rects[0].x, 8);
      expect(rects[0].width, 16);
      expect(rects[0].pageIndex, 0);
    });

    test(
        "1:1 transformed selection ('ab' uppercase) is geometry-identical to untransformed",
        () {
      final transformed = transformedParagraph('ab', 'uppercase');
      final t = rectsOf(transformed, span(pos('p', 0), pos('p', 2)),
          layoutPages(transformed, inlineSize: 800));
      final plain = singleParagraph('ab');
      final p = rectsOf(plain, span(pos('p', 0), pos('p', 2)),
          layoutPages(plain, inlineSize: 800));
      expect(t.length, 1);
      expect(p.length, 1);
      expect(t[0].x, p[0].x);
      expect(t[0].width, p[0].width);
      expect(t[0].x, 0);
      expect(t[0].width, 16);
    });

    test(
        'pure-LTR same-line range is ONE rect, byte-identical to the legacy strip',
        () {
      final state = singleParagraph('abc');
      final rects =
          rectsOf(state, span(pos('p', 0), pos('p', 2)), layoutPages(state));
      expect(rects.length, 1);
      expect(rects[0].x, 0);
      expect(rects[0].width, 16);
    });

    test(
        'uniform-RTL same-line range is ONE non-negative-width rect over the glyph extent',
        () {
      final state = singleParagraph('אבג');
      final rects =
          rectsOf(state, span(pos('p', 0), pos('p', 3)), layoutPages(state));
      expect(rects.length, 1);
      expect(rects[0].x, 0);
      expect(rects[0].width, 24);
      expect(rects[0].width, greaterThan(0));
    });

    test(
        'mixed boundary-crossing range yields ≥2 disjoint rects with correct x/width (KEY)',
        () {
      final state = singleParagraph('abcאבג');
      final rects =
          rectsOf(state, span(pos('p', 2), pos('p', 5)), layoutPages(state));
      expect(rects.length, 2);
      expect(rects[0].x, 16);
      expect(rects[0].width, 8);
      expect(rects[1].x, 32);
      expect(rects[1].width, 16);
      expect(rects[0].x + rects[0].width, lessThanOrEqualTo(rects[1].x));
      for (final r in rects) {
        expect(r.width, greaterThanOrEqualTo(0));
      }
    });

    test(
        'within-RTL-run sub-range has SWAPPED endpoints (logically-later → lower x)',
        () {
      final state = singleParagraph('abcאבג');
      final rects =
          rectsOf(state, span(pos('p', 4), pos('p', 6)), layoutPages(state));
      expect(rects.length, 1);
      expect(rects[0].x, 24);
      expect(rects[0].width, 16);
    });

    test(
        'middle full line of a multi-line selection is byte-identical (computeLineEdges)',
        () {
      final state = singleParagraph('abcdefghi ' * 40);
      final rects = rectsOf(state, span(pos('p', 5), pos('p', 395)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, greaterThanOrEqualTo(3));
      expect(rects[1].x, 0);
      expect(rects[1].width, greaterThan(100));
      for (final r in rects) {
        expect(r.width, greaterThanOrEqualTo(0));
      }
    });

    test("untransformed 'aß' selection (offset 1..2) covers the ß's single 8px",
        () {
      final state = transformedParagraph('aß', 'none');
      final rects = rectsOf(state, span(pos('p', 1), pos('p', 2)),
          layoutPages(state, inlineSize: 800));
      expect(rects.length, 1);
      expect(rects[0].x, 8);
      expect(rects[0].width, 8);
    });
  });

  const verticalConfig = PrintLayoutConfig(
      pageSize: PrintPageSize(20, 1000),
      margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
      pageGap: 20);

  for (final wm in ['vertical-rl', 'vertical-lr']) {
    final mirrored = wm == 'vertical-rl';
    group(
        'selection-geometry.test.ts › P3.5c vertical SelectionRect projection — $wm',
        skip: _noVerticalLayout, () {
      late State state;
      late List<PageBox> pages;
      late List<AbsoluteLineBox> lines;
      setUp(() {
        state = verticalDoc(wm, 'aa bb cc');
        pages = layoutPages(state, config: verticalConfig);
        lines = pLines(pages);
      });

      test(
          mirrored
              ? 'layout sanity: three lines, block band mirrored along physical X (line0 far/high)'
              : 'layout sanity: three lines, block band ascending along physical X (no mirror)',
          () {
        expect(lines.length, 3);
        if (mirrored) {
          expect(lines[0].absoluteX, greaterThan(lines[1].absoluteX));
          expect(lines[1].absoluteX, greaterThan(lines[2].absoluteX));
          expect(lines[0].absoluteY, 0);
        } else {
          expect(lines[0].absoluteX, lessThan(lines[1].absoluteX));
          expect(lines[1].absoluteX, lessThan(lines[2].absoluteX));
        }
      });

      test(
          mirrored
              ? "multi-line selection: each rect's block band on physical X, inline span on physical Y"
              : 'multi-line selection: block band ascends on physical X, inline span on physical Y',
          () {
        final rects = rectsOf(state, span(pos('p', 0), pos('p', 8)), pages);
        expect(rects.length, 3);
        for (var i = 0; i < 3; i++) {
          expect(rects[i].x, lines[i].absoluteX);
          expect(rects[i].width, 16);
          expect(rects[i].y, 0);
          expect(rects[i].height, i < 2 ? 20 : 16);
        }
        expect(rects[0].pageIndex, 0);
        if (mirrored) {
          expect(rects[0].x, greaterThan(rects[1].x));
          expect(rects[1].x, greaterThan(rects[2].x));
        } else {
          expect(rects[0].x, lessThan(rects[1].x));
          expect(rects[1].x, lessThan(rects[2].x));
        }
      });

      test(
          mirrored
              ? 'partial single-line selection: sub-span inline extent on physical Y, block band on physical X'
              : 'partial single-line selection: sub-span inline extent on physical Y',
          () {
        final rects = rectsOf(state, span(pos('p', 0), pos('p', 1)), pages);
        expect(rects.length, 1);
        expect(rects[0].x, lines[0].absoluteX);
        expect(rects[0].width, 16);
        expect(rects[0].y, 0);
        expect(rects[0].height, 8);
      });
    });
  }

  group(
      'selection-geometry.test.ts › P3.7 vertical bidi SelectionRect — range crossing an LTR↔RTL boundary on inline-Y',
      skip: _noVerticalLayout, () {
    const wide = PrintLayoutConfig(
        pageSize: PrintPageSize(800, 1000),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 20);
    for (final wm in ['vertical-lr', 'vertical-rl']) {
      test(
          '$wm: two disjoint rects projected onto physical Y, block band on physical X',
          () {
        final state = verticalDoc(wm, 'abאב');
        final pages = layoutPages(state, config: wide);
        final lines = pLines(pages);
        expect(lines.length, 1);
        final blockX = lines[0].absoluteX;
        final rects = rectsOf(state, span(pos('p', 1), pos('p', 3)), pages);
        expect(rects.length, 2);
        for (final r in rects) {
          expect(r.x, blockX);
          expect(r.width, 16);
        }
        final byY = [...rects]..sort((a, b) => a.y.compareTo(b.y));
        expect(byY[0].y, 8);
        expect(byY[0].height, 8);
        expect(byY[1].y, 24);
        expect(byY[1].height, 8);
      });
    }
  });

  group(
      'selection-geometry.test.ts › computeSelectionRects — table cells (#P8.S4.T3 audit)',
      () {
    test(
        'selection across two cells emits a per-cell rect, each within its own column',
        () {
      final state = buildDoc([
        const B('doc', 'document'),
        const B('tbl', 'table', parent: 'doc', attrs: {
          'columnWidths': [0.5, 0.5]
        }),
        const B('row', 'table-row', parent: 'tbl'),
        const B('cA', 'table-cell', parent: 'row'),
        const B('cB', 'table-cell', parent: 'row'),
        B('pA', 'paragraph', parent: 'cA', inline: txt('AAAA')),
        B('pB', 'paragraph', parent: 'cB', inline: txt('BBBB')),
      ]);
      final rects = rectsOf(state, span(pos('pA', 1), pos('pB', 2)),
          layoutPages(state, inlineSize: 400));
      expect(rects, hasLength(2));
      final rA = rects[0];
      final rB = rects[1];
      expect(rA.x, greaterThanOrEqualTo(0));
      expect(rA.x + rA.width, lessThanOrEqualTo(200));
      expect(rB.x, greaterThanOrEqualTo(200));
      expect(rB.x + rB.width, lessThanOrEqualTo(400));
    });
  });

  // ── selection-geometry-context.test.ts ────────────────────────────────────
  const ctxConfig = PrintLayoutConfig(
      pageSize: PrintPageSize(320, 400),
      margins: PrintPageMargins(top: 60, bottom: 60, left: 0, right: 0),
      pageGap: 24);

  State slotDoc(List<String> body, List<String> header, List<String>? footer) =>
      buildDoc([
        B('doc', 'document', attrs: {
          'headerBlockId': 'hdr-root',
          if (footer != null) 'footerBlockId': 'ftr-root',
        }),
        for (var i = 0; i < body.length; i++)
          B('bp$i', 'paragraph', parent: 'doc', inline: txt(body[i])),
      ], templateContents: [
        const B('hdr-root', 'template-body'),
        for (var i = 0; i < header.length; i++)
          B(i == 0 ? 'hdr-p1' : 'hdr-p2', 'paragraph',
              parent: 'hdr-root', inline: txt(header[i])),
        if (footer != null) ...[
          const B('ftr-root', 'template-body'),
          B('ftr-p1', 'paragraph', parent: 'ftr-root', inline: txt(footer[0])),
        ],
      ]);

  final multiPageBody = [for (var i = 0; i < 40; i++) 'body line $i'];

  group(
      'selection-geometry-context.test.ts › selection-geometry — context isolation (rects don\'t bleed into slots)',
      () {
    test(
        'precondition: a multi-page body interleaves header/footer slot lines between pages',
        () {
      final state = slotDoc(multiPageBody, ['header'], ['footer']);
      final pages = layoutPages(state, config: ctxConfig);
      expect(pages.length, greaterThan(1));
      final all = getPagesLineIndex(pages).all;
      BlockId? ctx(AbsoluteLineBox l) =>
          selectionContextOf(state, l.ownerBlockId);
      expect(
          all.where((l) => ctx(l) == bid('hdr-root')).length, greaterThan(1));
      expect(
          all.where((l) => ctx(l) == bid('ftr-root')).length, greaterThan(1));
      expect(all.where((l) => ctx(l) == state.rootId).length, greaterThan(1));
    });

    test(
        'a body select-all produces rects ONLY for body lines (no header/footer band)',
        () {
      final state = slotDoc(multiPageBody, ['header'], ['footer']);
      final pages = layoutPages(state, config: ctxConfig);
      final rects = rectsOf(state,
          span(pos('bp0', 0), pos('bp39', multiPageBody.last.length)), pages);
      expect(rects, isNotEmpty);
      final filterBody = makeContextFilter(state, state.rootId);
      final slotLines = [
        for (final l in getPagesLineIndex(pages).all)
          if (filterBody([l]).isEmpty) l,
      ];
      expect(slotLines, isNotEmpty);
      var bleed = 0;
      for (final r in rects) {
        for (final slot in slotLines) {
          final samePage = r.pageIndex == slot.pageIndex;
          final overlap = r.y < slot.absoluteY + slot.line.blockSize &&
              r.y + r.height > slot.absoluteY;
          if (samePage && overlap) bleed++;
        }
      }
      expect(bleed, 0, reason: 'body rects bled into header/footer slot bands');
    });

    test(
        'a header select-all produces rects ONLY in the header band (no body lines)',
        () {
      final state = slotDoc(['body line one', 'body line two'],
          ['header one', 'header two'], ['footer']);
      final pages = layoutPages(state, config: ctxConfig);
      final rects = rectsOf(state,
          span(pos('hdr-p1', 0), pos('hdr-p2', 'header two'.length)), pages);
      expect(rects, isNotEmpty);
      final filterHdr = makeContextFilter(state, bid('hdr-root'));
      final others = [
        for (final l in getPagesLineIndex(pages).all)
          if (filterHdr([l]).isEmpty) l,
      ];
      for (final r in rects) {
        for (final o in others) {
          final samePage = r.pageIndex == o.pageIndex;
          final overlap = r.y < o.absoluteY + o.line.blockSize &&
              r.y + r.height > o.absoluteY;
          expect(samePage && overlap, isFalse,
              reason: 'header rect at page ${r.pageIndex} y=${r.y} bled');
        }
      }
    });
  });

  group(
      'selection-geometry-context.test.ts › selection-geometry — main-only doc unchanged (no context filter effect)',
      () {
    test(
        'a single-paragraph main-doc span yields the same rects as before the filter',
        () {
      final state = singleParagraph('hello world');
      final rects =
          rectsOf(state, span(pos('p', 1), pos('p', 4)), layoutPages(state));
      expect(rects.length, 1);
      expect(rects[0].x, 8);
      expect(rects[0].width, 24);
    });
  });

  // ── selection-geometry-object.test.ts ─────────────────────────────────────
  State floatImageDoc() => buildDoc([
        const B('doc', 'document'),
        const B('float-img', 'image', parent: 'doc', attrs: {
          'src': 'float.png',
          'width': 100,
          'height': 60,
          'wrap': 'left',
        }),
        B('para', 'paragraph',
            parent: 'doc',
            inline: txt(
                'the quick brown fox jumps over the lazy dog again and again')),
        B('plain', 'paragraph',
            parent: 'doc', inline: txt('plain paragraph text here')),
      ]);
  const objConfig = PrintLayoutConfig(
      pageSize: PrintPageSize(500, 600),
      margins: PrintPageMargins(top: 0, bottom: 0, left: 0, right: 0),
      pageGap: 24);

  group('selection-geometry-object.test.ts › computeObjectSelectionRect (#525)',
      () {
    test("returns the atomic image's absolute bbox as a SelectionRect", () {
      final state = floatImageDoc();
      final page0 = layoutPages(state, config: objConfig).first;
      final rect = computeObjectSelectionRect(state, bid('float-img'), page0);
      expect(rect, isNotNull);
      final fixture = _absRectOf(page0, 'float-img');
      expect(fixture, isNotNull);
      expect(rect, fixture);
      expect(rect!.width, 100);
      expect(rect.height, 60);
    });

    test('returns null for a non-atomic block (a paragraph)', () {
      final state = floatImageDoc();
      final page0 = layoutPages(state, config: objConfig).first;
      expect(computeObjectSelectionRect(state, bid('para'), page0), isNull);
    });

    test('returns null for a blockId absent from the layout', () {
      final state = floatImageDoc();
      final page0 = layoutPages(state, config: objConfig).first;
      expect(computeObjectSelectionRect(state, bid('gone'), page0), isNull);
    });

    test(
        'computeSelectionRects on the same collapsed-on-atomic span returns [] (why a separate fn is needed)',
        () {
      final state = floatImageDoc();
      final page0 = layoutPages(state, config: objConfig).first;
      final p = pos('float-img', 0);
      expect(rectsOf(state, span(p, p), page0), isEmpty);
    });
  });

  // "abcd" | object | "" (the TS editor fixture, built directly).
  State objectRangeDoc(String kind, {int rows = 1}) => buildDoc([
        const B('doc', 'document'),
        B('text', 'paragraph', parent: 'doc', inline: txt('abcd')),
        if (kind == 'rule') const B('object', 'horizontal-line', parent: 'doc'),
        if (kind == 'image')
          const B('object', 'image',
              parent: 'doc',
              attrs: {'src': 'x.png', 'width': 50, 'height': 40}),
        if (kind == 'table') ...[
          const B('object', 'table', parent: 'doc'),
          for (var r = 0; r < rows; r++) ...[
            B('row$r', 'table-row', parent: 'object'),
            B('cell$r', 'table-cell', parent: 'row$r'),
            B('cp$r', 'paragraph', parent: 'cell$r', inline: txt('')),
          ],
        ],
        B('after', 'paragraph', parent: 'doc', inline: txt('')),
      ]);

  /// The object's box fragments on [page] — an independent page-tree walk
  /// (keys `<id>` or paginated `<id>-fragment-N`).
  List<PageSelectionRect> boxesOf(State state, PageBox page, String id) =>
      _absRectsOf(page, RegExp('^${RegExp.escape(id)}(-fragment-\\d+)*\$'));

  const bcdWithPilcrow =
      PageSelectionRect(x: 8, y: 0, width: 40, height: 16, pageIndex: 0);
  const bcd =
      PageSelectionRect(x: 8, y: 0, width: 24, height: 16, pageIndex: 0);

  group(
      'selection-geometry-object.test.ts › range selections paint covered object blocks whole',
      () {
    for (final kind in ['rule', 'image', 'table']) {
      test('$kind: across / starting on / ending on it (either direction)', () {
        final state = objectRangeDoc(kind);
        final pages = layoutPages(state);
        final page = pages.first;
        final obj = boxesOf(state, page, 'object');
        // TS pins the box at {0, 24, 800, h} (its paragraph margins / rule
        // height); the Dart layout places it differently, so the box is
        // cross-checked against the page tree instead.
        expect(obj, [_absRectOf(page, 'object')]);
        expect(rectsOf(state, span(pos('text', 1), pos('after', 0)), pages),
            [bcdWithPilcrow, ...obj]);
        expect(rectsOf(state, span(pos('object', 0), pos('after', 0)), pages),
            obj);
        expect(rectsOf(state, span(pos('after', 0), pos('object', 0)), pages),
            obj);
        expect(rectsOf(state, span(pos('text', 1), pos('object', 0)), pages),
            [bcd, ...obj]);
        expect(rectsOf(state, span(pos('object', 0), pos('text', 1)), pages),
            [bcd, ...obj]);
      });
    }

    test(
        'a drag from text into a table cell paints the whole table (core lifts the endpoint)',
        () {
      final state = objectRangeDoc('table');
      final dragged = normalizeSelectionForObjects(
          state, span(pos('text', 1), pos('cp0', 0)));
      expect(dragged.focus, pos('object', 0));
      final pages = layoutPages(state);
      expect(rectsOf(state, dragged, pages),
          [bcd, ...boxesOf(state, pages.first, 'object')]);
    });

    test('a range inside one table\'s cells does not highlight the table', () {
      final state = buildDoc([
        const B('doc', 'document'),
        B('text', 'paragraph', parent: 'doc', inline: txt('abcd')),
        const B('object', 'table', parent: 'doc'),
        const B('row0', 'table-row', parent: 'object'),
        const B('cell0', 'table-cell', parent: 'row0'),
        B('cp0', 'paragraph', parent: 'cell0', inline: txt('xy')),
        B('after', 'paragraph', parent: 'doc', inline: txt('')),
      ]);
      final rects = rectsOf(
          state, span(pos('cp0', 0), pos('cp0', 2)), layoutPages(state));
      expect(rects, hasLength(1));
      expect(rects[0].width, 16);
    });

    test('a table split across pages is highlighted on every page it spans',
        () {
      const config = PrintLayoutConfig(
          pageSize: PrintPageSize(320, 96),
          margins: PrintPageMargins(top: 0, bottom: 0, left: 0, right: 0),
          pageGap: 24);
      final state = objectRangeDoc('table', rows: 8);
      final tree = virtualTree(state, config: config);
      final plan = CursorPagePlan(VirtualTreePageSource(tree));
      final tspan = plan.pageSpanOfBlock(bid('object'));
      expect(tspan, isNotNull);
      expect(tspan!.first != tspan.last, isTrue,
          reason: 'expected the table to span pages');
      final fragments = <PageSelectionRect>[
        for (var i = tspan.first; i <= tspan.last; i++)
          ...boxesOf(state, tree.getPage(i), 'object'),
      ];
      expect({for (final r in fragments) r.pageIndex}.length,
          tspan.last - tspan.first + 1);
      List<PageSelectionRect> across(Position a, Position f) =>
          computeSelectionRectsAcrossPages(state, span(a, f), tree,
              shaper: mockShaper);
      expect(across(pos('text', 1), pos('object', 0)), [bcd, ...fragments]);
      expect(across(pos('object', 0), pos('after', 0)), fragments);
      final startPos = resolvePixelPosition(state, pos('text', 1), tree)!;
      final endPos = resolvePixelPosition(state, pos('after', 0), tree)!;
      final perPage = <PageSelectionRect>[
        for (var i = startPos.pageIndex; i <= endPos.pageIndex; i++)
          ...computeSelectionRectsForPage(
              state,
              span(pos('text', 1), pos('after', 0)),
              tree.getPage(i),
              i,
              startPos,
              endPos,
              shaper: mockShaper),
      ];
      expect(perPage, [bcdWithPilcrow, ...fragments]);
    });
  });

  // ── selection-geometry-virtual.test.ts ────────────────────────────────────
  group(
      'selection-geometry-virtual.test.ts › computeSelectionRectsForPage equivalence vs the positioned-tree oracle',
      () {
    const config = PrintLayoutConfig(
        pageSize: PrintPageSize(800, 64),
        margins: PrintPageMargins(top: 0, bottom: 0, left: 0, right: 0),
        pageGap: 24);
    final texts = [for (var i = 0; i < 16; i++) 'para $i'];
    final cases = <(String, (int, int), (int, int))>[
      ('same line', (2, 1), (2, 4)),
      ('same page, two paragraphs', (1, 2), (2, 3)),
      ('adjacent pages (last of p0 → first of p1)', (3, 1), (4, 2)),
      ('across an intermediate full page (p0 → p2)', (1, 2), (9, 3)),
      ('whole document', (0, 0), (15, 6)),
    ];
    for (final c in cases) {
      test(c.$1, () {
        final state = paragraphs(texts);
        final tree = virtualTree(state, config: config);
        final bridge = layoutPages(state, config: config);
        final s =
            span(pos('p${c.$2.$1}', c.$2.$2), pos('p${c.$3.$1}', c.$3.$2));
        final startPos = resolvePixelPosition(state, s.anchor, tree)!;
        final endPos = resolvePixelPosition(state, s.focus, tree)!;
        final perPage = <PageSelectionRect>[
          for (var p = 0; p < tree.pageCount; p++)
            ...computeSelectionRectsForPage(
                state, s, tree.getPage(p), p, startPos, endPos,
                shaper: mockShaper),
        ];
        expect(perPage, rectsOf(state, s, bridge));
      });
    }
  });
}

/// Independent page-tree walk: page-relative rects of the outermost boxes
/// whose key matches [key].
List<PageSelectionRect> _absRectsOf(PageBox page, RegExp key) {
  final out = <PageSelectionRect>[];
  void walk(LayoutBox box, double px, double py) {
    if (box is TextRunBox || box is MarkerBox || box is LineBox) return;
    final x = px + box.x;
    final y = py + box.y;
    if (key.hasMatch(box.key)) {
      out.add(PageSelectionRect(
          x: x,
          y: y,
          width: box.width,
          height: box.height,
          pageIndex: page.pageIndex));
      return;
    }
    for (final child in cursorChildrenOf(box)) {
      walk(child, x, y);
    }
  }

  for (final child in page.children) {
    walk(child, 0, 0);
  }
  return out;
}

/// Independent page-tree walk: the page-relative rect of the box keyed [key].
PageSelectionRect? _absRectOf(PageBox page, String key) {
  PageSelectionRect? walk(LayoutBox box, double px, double py) {
    if (box is TextRunBox || box is MarkerBox) return null;
    final x = px + box.x;
    final y = py + box.y;
    if (box.key == key && box is! LineBox) {
      return PageSelectionRect(
          x: x,
          y: y,
          width: box.width,
          height: box.height,
          pageIndex: page.pageIndex);
    }
    for (final child in cursorChildrenOf(box)) {
      final r = walk(child, x, y);
      if (r != null) return r;
    }
    return null;
  }

  for (final child in page.children) {
    final r = walk(child, 0, 0);
    if (r != null) return r;
  }
  return null;
}
