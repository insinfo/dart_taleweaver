// Parity port of the TS hit-test family
// (`packages/print/src/cursor/{hit-test,hit-test-region,hit-test-region-vertical,
// hit-test-footnote,hit-test-multicolumn,hit-test-object,transform-hit-test,
// atomic-box-index,comment-rects,suggestion-rects}.test.ts`).
//
// Layouts come from the real Dart pipeline (LayoutDriver + span IFC, mock
// shaper 8x16). Coordinates are page-relative (TS contract).
import 'package:taleweaver/src/core/cursor/cursor_ops.dart' show selectWord;
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/position_from_pixel.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/footnotes/collect_anchors.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/state/block_compare.dart'
    show selectionContextOf;
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/print/cursor/atomic_box_index.dart';
import 'package:taleweaver/src/core/print/cursor/comment_rects.dart';
import 'package:taleweaver/src/core/print/cursor/selection_geometry.dart';
import 'package:taleweaver/src/core/print/cursor/suggestion_rects.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/ops/comment_ops.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cascade/compose.dart' show composeComputed;
import 'package:taleweaver/src/core/print/layout/abs_pos_context.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/styles/column_config.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart' as css;
import 'package:taleweaver/src/core/styles/position.dart'
    show
        StackingContextRole,
        TransformFn,
        TransformOrigin,
        computeStackingContextRole;
import 'package:taleweaver/src/core/styles/property_meta.dart'
    show initialComputedStyle;
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

/// Position-only view of [resolvePositionFromPixel] (TS `resolveHitPosition`).
Position? hitPos(State state, Object layout, double x, double y,
        [int pageIndex = 0]) =>
    resolvePositionFromPixel(state, layout, x, y,
            pageIndex: pageIndex, shaper: mockShaper)
        ?.position;

PixelHit? hitRaw(State state, Object layout, double x, double y,
        [int pageIndex = 0]) =>
    resolvePositionFromPixel(state, layout, x, y,
        pageIndex: pageIndex, shaper: mockShaper);

List<AbsoluteLineBox> linesOf(List<PageBox> pages, String id) =>
    getPagesLineIndex(pages).linesOf(BlockId(id));

void main() {
  group('hit-test.test.ts: resolvePositionFromPixel (new)', () {
    test('returns offset 0 for click at top-left of single paragraph', () {
      final s = singleParagraph('hello');
      final r = hitPos(s, layoutPages(s), 0, 0);
      expect(r, isNotNull);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 0);
    });

    test('returns offset 3 for click mid-text via measurer binary search', () {
      final s = singleParagraph('hello');
      final r = hitPos(s, layoutPages(s), 24, 0);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 3);
    });

    test('returns end-of-line offset for click past line end', () {
      final s = singleParagraph('hello');
      final r = hitPos(s, layoutPages(s), 1000, 0);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 5);
    });

    test('returns last position for click below all text (match legacy)', () {
      final s = singleParagraph('hello');
      final r = hitPos(s, layoutPages(s), 0, 1000);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 0);
    });

    test("returns a position in p2 for click in p2's text area", () {
      final s = paragraphs(['hi', 'world'], ids: ['p1', 'p2']);
      // Dart paragraphs carry no default margins: p2 sits at y=16..32. TS
      // clicks y=50 (below p2 with its 8px margins) which also lands on the
      // last line — keep the TS coordinate.
      final r = hitPos(s, layoutPages(s), 8, 50);
      expect(r!.blockId, bid('p2'));
      expect(r.offset, 1);
    });

    test('resolves a click near the embed boundary', () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              TextItem(text: 'ab'),
              EmbedItem(
                  embedType: 'fn-anchor', properties: {'contentBlockId': 'fn'}),
              TextItem(text: 'cd'),
            ])),
      ], embedContents: [
        B('fn', 'paragraph', inline: txt('body')),
      ]);
      final pages = layoutPages(s);
      final inAb = hitPos(s, pages, 4, 0);
      expect(inAb!.blockId, bid('p'));
      expect(inAb.offset, inInclusiveRange(0, 1));
      final inCd = hitPos(s, pages, 20, 0);
      expect(inCd!.blockId, bid('p'));
      expect(inCd.offset, inInclusiveRange(3, 4));
    });

    test('respects pageIndex arg in a paginated document', () {
      final s = paragraphs(['line1', 'line2', 'line3', 'line4', 'line5'],
          ids: ['p1', 'p2', 'p3', 'p4', 'p5']);
      final pages = layoutPages(s,
          config: const PrintLayoutConfig(
              pageSize: PrintPageSize(800, 60),
              margins: PrintPageMargins(top: 10, bottom: 10, left: 0, right: 0),
              pageGap: 0));
      final r = hitPos(s, pages, 0, 0, 1);
      expect(r, isNotNull);
      expect([bid('p3'), bid('p4'), bid('p5')], contains(r!.blockId));
    });

    test(
        'resolves to offset 0 of the empty paragraph for a click in its strut line',
        () {
      final s = singleParagraph('');
      final r = hitPos(s, layoutPages(s), 0, 0);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 0);
    });

    test(
        'resolves click on an empty paragraph between two non-empty ones to offset 0 of the empty block',
        () {
      final s = paragraphs(['A', '', 'B'], ids: ['pA', 'pEmpty', 'pB']);
      final pages = layoutPages(s);
      // Dart has no default 8px paragraph margins: pEmpty's strut is
      // y=[16,32). The TS click (y=30) is inside it in both layouts.
      final r = hitPos(s, pages, 8, 30);
      expect(r!.blockId, bid('pEmpty'));
      expect(r.offset, 0);
    });

    test(
        'still resolves to a non-empty paragraph when the click is on its line (synthetic does not override real)',
        () {
      final s = paragraphs(['AAAA', '', 'BBBB'], ids: ['pA', 'pEmpty', 'pB']);
      final pages = layoutPages(s);
      expect(hitPos(s, pages, 8, 0)!.blockId, bid('pA'));
      // TS clicks y=50 inside pB's line (margins push it to y=48); Dart's
      // pB line is y=[32,48) and y=50 is past it — still clamps to pB.
      expect(hitPos(s, pages, 8, 50)!.blockId, bid('pB'));
    });

    test(
        'returns offset 0 of the empty last paragraph for a click below all text',
        () {
      final s = paragraphs(['hello', ''], ids: ['pA', 'pEmpty']);
      final r = hitPos(s, layoutPages(s), 0, 1000);
      expect(r!.blockId, bid('pEmpty'));
      expect(r.offset, 0);
    });
  });

  group('hit-test.test.ts: P4-C.2.2a — RTL-aware hit-test OFFSET', () {
    test(
        "round-trip with C.2.1 (uniform RTL 'אבג'): click at caret X of offset k returns offset k",
        () {
      final s = singleParagraph('אבג');
      final pages = layoutPages(s);
      final k0 = hitPos(s, pages, 23, 0);
      expect(k0?.blockId, bid('p'));
      expect(k0?.offset, 0);
      expect(hitPos(s, pages, 15, 0)?.offset, 1);
      expect(hitPos(s, pages, 7, 0)?.offset, 2);
      expect(hitPos(s, pages, 1, 0)?.offset, 3);
    });

    test(
        "uniform RTL 'אבג': click near visual-LEFT edge → logical-LAST offset (3); near visual-RIGHT → offset 0 (OPPOSITE of LTR)",
        () {
      final s = singleParagraph('אבג');
      final pages = layoutPages(s);
      final nearLeft = hitPos(s, pages, 1, 0);
      expect(nearLeft?.blockId, bid('p'));
      expect(nearLeft?.offset, 3);
      final nearRight = hitPos(s, pages, 23, 0);
      expect(nearRight?.blockId, bid('p'));
      expect(nearRight?.offset, 0);
    });

    test(
        "mixed 'abcאבג': click in the Latin run → a Latin offset; click in the Hebrew run → a Hebrew offset (visual→logical leaf mapping)",
        () {
      final s = singleParagraph('abcאבג');
      final pages = layoutPages(s);
      final inLatin = hitPos(s, pages, 10, 0);
      expect(inLatin?.blockId, bid('p'));
      expect(inLatin?.offset, 1);
      expect(hitPos(s, pages, 47, 0)?.offset, 3);
      expect(hitPos(s, pages, 25, 0)?.offset, 6);
    });

    test(
        "mixed 'abc אבג' (with space): a click in each run resolves to that run's logical offset",
        () {
      final s = singleParagraph('abc אבג');
      final pages = layoutPages(s);
      expect(hitPos(s, pages, 2, 0)?.offset, 0);
      expect(hitPos(s, pages, 33, 0)?.offset, 7);
      expect(hitPos(s, pages, 55, 0)?.offset, 4);
      expect(hitPos(s, pages, 47, 0)?.offset, 5);
    });
  });

  group(
      'hit-test.test.ts: P4-C.2.2b — caret-affinity SEED (hit-leaf-owner rule)',
      () {
    test('returns the { position, caretAffinity } shape', () {
      final s = singleParagraph('hello');
      final hit = hitRaw(s, layoutPages(s), 0, 0);
      expect(hit, isNotNull);
      expect(hit!.position.blockId, bid('p'));
      expect(hit.position.offset, 0);
      expect(hit.caretAffinity, 'after');
    });

    test(
        "clicking the LATIN side of the boundary seeds 'before' (offset 3 == Latin leaf's trailing edge)",
        () {
      final s = singleParagraph('abcאבג');
      final hit = hitRaw(s, layoutPages(s), 23, 0);
      expect(hit?.position.offset, 3);
      expect(hit?.caretAffinity, 'before');
    });

    test(
        "clicking the HEBREW side of the boundary seeds 'after' (offset 3 is the Hebrew leaf's LEADING edge)",
        () {
      final s = singleParagraph('abcאבג');
      final hit = hitRaw(s, layoutPages(s), 47, 0);
      expect(hit?.position.offset, 3);
      expect(hit?.caretAffinity, 'after');
    });

    test("a mid-run click seeds 'after' (interior offset is inert)", () {
      final s = singleParagraph('abcאבג');
      final hit = hitRaw(s, layoutPages(s), 10, 0);
      expect(hit?.position.offset, 1);
      expect(hit?.caretAffinity, 'after');
    });

    test(
        "pure-LTR click at line END seeds 'before' (end-of-run is the only run's trailing edge) — still inert at render",
        () {
      final s = singleParagraph('hello');
      final hit = hitRaw(s, layoutPages(s), 1000, 0);
      expect(hit?.position.offset, 5);
      expect(hit?.caretAffinity, 'before');
    });

    test("empty line seeds 'after'", () {
      final s = singleParagraph('');
      final hit = hitRaw(s, layoutPages(s), 0, 0);
      expect(hit?.position.offset, 0);
      expect(hit?.caretAffinity, 'after');
    });

    test(
        "synthetic-glyph regression (C.2.2a): a click past EVERY line's end returns that line's inlineOffsetEnd, NEVER inlineOffsetEnd + 1",
        () {
      final s = singleParagraph('aaaa bbbb cccc dddd', whiteSpace: 'normal');
      final pages = layoutPages(s, inlineSize: 40);
      final lines = linesOf(pages, 'p');
      expect(lines.length, greaterThan(1));
      for (final al in lines) {
        final hit = hitRaw(s, pages, 1000, al.absoluteY);
        expect(hit?.position.offset, al.inlineOffsetEnd);
        expect(hit?.position.offset, isNot(al.inlineOffsetEnd + 1));
      }
    });
  });

  group(
      'hit-test.test.ts: editor default white-space: break-spaces (multiple spaces render)',
      () {
    test("'a  b' renders both spaces: line owns all 4 chars and is 32px wide",
        () {
      final s = singleParagraph('a  b');
      final pLines = linesOf(layoutPages(s), 'p');
      expect(pLines.length, 1);
      final al = pLines.first;
      expect(al.inlineOffsetStart, 0);
      expect(al.inlineOffsetEnd, 4);
      final leaves = collectLineLeaves(al.line, al.absoluteX, al.absoluteY);
      expect(leaves.fold<double>(0, (sum, l) => sum + l.width), 32);
    });

    test("selectWord on 'b' after the two spaces selects just 'b' [3,4)", () {
      final s = singleParagraph('a  b');
      final r = hitPos(s, layoutPages(s), 25, 0);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 3);
      final span = selectWord(s, r);
      expect(span.anchor.blockId, bid('p'));
      expect(span.focus.blockId, bid('p'));
      expect(span.anchor.offset, 3);
      expect(span.focus.offset, 4);
    });
  });

  group(
      'hit-test.test.ts: text-transform hit-test: display→state reverse remap',
      () {
    State transformed(String text, String transform) => buildDoc([
          const B('doc', 'document'),
          B('p', 'paragraph',
              parent: 'doc',
              inline: InlineContent([
                TextItem(text: text, attrs: {'textTransform': transform})
              ])),
        ]);

    test(
        "'aß' uppercase: click in 'a' → state offset 0; mid-'SS' → nearest source boundary (1 or 2); past end → 2",
        () {
      final s = transformed('aß', 'uppercase');
      final pages = layoutPages(s);
      expect(hitPos(s, pages, 2, 0)?.offset, 0);
      expect([1, 2], contains(hitPos(s, pages, 22, 0)?.offset));
      expect(hitPos(s, pages, 30, 0)?.offset, 2);
    });

    test(
        "'ab' uppercase (1:1, sourceDisplayLengths undefined): click in 'b' resolves normally to state offset 1",
        () {
      final s = transformed('ab', 'uppercase');
      expect(hitPos(s, layoutPages(s), 10, 0)?.offset, 1);
    });

    test(
        "'aß' none (untransformed): click resolves normally, state offset === index",
        () {
      final s = transformed('aß', 'none');
      expect(hitPos(s, layoutPages(s), 10, 0)?.offset, 1);
    });
  });

  group(
      'hit-test.test.ts: collapsed-whitespace offset drift (double-click third word after double space)',
      () {
    const sentence = 'dsajidosja idoajs  dsajiodj saoidj';

    test('click at rendered start of word3 resolves to STATE offset 19', () {
      final s = singleParagraph(sentence, whiteSpace: 'normal');
      final r = hitPos(s, layoutPages(s), 146, 0);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 19);
    });

    test('selectWord at the resolved offset selects word3 [19, 27)', () {
      final s = singleParagraph(sentence, whiteSpace: 'normal');
      final r = hitPos(s, layoutPages(s), 146, 0)!;
      final span = selectWord(s, r);
      expect(span.anchor.offset, 19);
      expect(span.focus.offset, 27);
    });

    test('single-space sentence: word offsets are unaffected (no regression)',
        () {
      final s = singleParagraph('dsajidosja idoajs dsajiodj saoidj');
      final r = hitPos(s, layoutPages(s), 146, 0)!;
      expect(r.offset, 18);
      final span = selectWord(s, r);
      expect(span.anchor.offset, 18);
      expect(span.focus.offset, 26);
    });
  });

  group(
      'hit-test.test.ts: #308 — click at x=0 of a line with leading collapsed whitespace lands at offset 0',
      () {
    test(
        "'   hello' under normal: click past end reaches offset 8 (was 5 pre-fix); click at x=0 lands at the rendered glyph (offset 3)",
        () {
      final s = singleParagraph('   hello', whiteSpace: 'normal');
      final pages = layoutPages(s);
      final rEnd = hitPos(s, pages, 100, 0)!;
      expect(rEnd.offset, 8);
      final r0 = hitPos(s, pages, 0, 0)!;
      expect(r0.offset, 3);
    });

    test(
        "'   ' (all-whitespace) under normal: click past end clamps to offset 3 (was 0 strut bug)",
        () {
      final s = singleParagraph('   ', whiteSpace: 'normal');
      final pages = layoutPages(s);
      final rEnd = hitPos(s, pages, 100, 0)!;
      expect(rEnd.blockId, bid('p'));
      expect(rEnd.offset, 3);
      final r0 = hitPos(s, pages, 0, 0)!;
      expect(r0.offset, inInclusiveRange(0, 3));
    });
  });

  _verticalGroups();
  _tableGroup();
  _regionGroups();
  _regionVerticalGroups();
  _footnoteGroups();
  _multicolumnGroup();
  _objectGroup();
  _transformGroup();
  _atomicGroup();
  _commentRectsGroup();
  _suggestionRectsGroup();
}

// ---------------------------------------------------------------------------
// P3.5b / P3.7 — vertical-mode body hit-test
// ---------------------------------------------------------------------------

const _verticalConfig = PrintLayoutConfig(
    pageSize: PrintPageSize(20, 1000),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 20);

State _verticalDoc(String wm, String text) => buildDoc([
      B('doc', 'document', attrs: {'writingMode': wm}),
      B('p', 'paragraph',
          parent: 'doc', attrs: {'writingMode': wm}, inline: txt(text)),
    ]);

void _verticalGroups() {
  group('hit-test.test.ts: P3.5b vertical hit-test — vertical-rl', () {
    final s = _verticalDoc('vertical-rl', 'aa bb cc');
    final pages = layoutPages(s, config: _verticalConfig);
    final lines = linesOf(pages, 'p');

    test('layout sanity: three lines, descending physical X, absY=0', () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, greaterThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, greaterThan(lines[2].absoluteX));
      expect(lines[0].absoluteY, 0);
    });

    test(
        "click in line 1's block band, mid-'b' → offset 4 (RED: old code → line 0 / offset 0)",
        () {
      final r = hitPos(s, pages, 975, 4);
      expect(r!.blockId, bid('p'));
      expect(r.offset, 4);
    });

    test(
        "click in line 2's block band, line-start inline → offset 6 (start of 'cc')",
        () {
      expect(hitPos(s, pages, 958, 1)?.offset, 6);
      final snap = hitPos(s, pages, 968.2, 1);
      expect(snap?.blockId, bid('p'));
      expect(snap?.offset, 6);
    });

    test(
        "pixel→offset→pixel round-trips offset 7 (mid 'cc') against resolvePixelPosition",
        () {
      final px = resolvePixelPosition(
          s, Position(blockId: bid('p'), offset: 7), pages)!;
      expect(px.x, 8);
      expect(px.y, lines[2].absoluteX);
      final r = hitPos(s, pages, px.y, px.x);
      expect(r!.offset, 7);
    });

    test(
        'edge: click before the first line (block-X past content start) → line 0 start (offset 0)',
        () {
      expect(hitPos(s, pages, 5000, 0)?.offset, 0);
    });

    test(
        "edge: click after the last line (block-X past content end) → last line (offset 6 start of 'cc')",
        () {
      expect(hitPos(s, pages, 0, 1)?.offset, 6);
    });

    test(
        'edge: before-first-leaf (inline-Y < 0) → line start; after-last-leaf (inline-Y past end) → line end',
        () {
      final before = hitPos(s, pages, 990, -5);
      expect(before?.offset, lines[0].inlineOffsetStart);
      expect(before?.offset, 0);
      final after = hitPos(s, pages, 990, 1000);
      expect(after?.offset, lines[0].inlineOffsetEnd);
    });
  });

  group('hit-test.test.ts: P3.5b vertical hit-test — vertical-lr', () {
    final s = _verticalDoc('vertical-lr', 'aa bb cc');
    final pages = layoutPages(s, config: _verticalConfig);
    final lines = linesOf(pages, 'p');

    test('layout sanity: three lines, ascending physical X, absY=0', () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, lessThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, lessThan(lines[2].absoluteX));
      expect(lines[0].absoluteY, 0);
    });

    test(
        "click in line 1's block band, mid-'b' → offset 4 (RED: old code → line 0 / offset 2)",
        () {
      expect(hitPos(s, pages, 20, 4)?.offset, 4);
    });

    test(
        "pixel→offset→pixel round-trips offset 7 (mid 'cc') against resolvePixelPosition",
        () {
      final px = resolvePixelPosition(
          s, Position(blockId: bid('p'), offset: 7), pages)!;
      expect(px.x, 8);
      expect(px.y, lines[2].absoluteX);
      expect(hitPos(s, pages, px.y, px.x)?.offset, 7);
    });

    test(
        'edge: click after the last line (block-X past content end) → last line',
        () {
      expect(hitPos(s, pages, 5000, 1)?.offset, 6);
    });

    test(
        'edge: click before the first line (block-X negative) → first line start (offset 0)',
        () {
      expect(hitPos(s, pages, -5, 0)?.offset, 0);
    });
  });

  group(
      'hit-test.test.ts: P3.7 vertical bidi hit-test — RTL run on the inline (physical-Y) axis',
      () {
    const wide = PrintLayoutConfig(
        pageSize: PrintPageSize(800, 1000),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 20);
    for (final wm in ['vertical-lr', 'vertical-rl']) {
      test('$wm: click→offset inverts correctly inside the RTL run on inline-Y',
          () {
        final s = _verticalDoc(wm, 'abאב');
        final pages = layoutPages(s, config: wide);
        final lines = linesOf(pages, 'p');
        expect(lines.length, 1);
        final blockX = lines[0].absoluteX + 1;
        int? off(double y) => hitPos(s, pages, blockX, y)?.offset;
        expect(off(1), 0);
        expect(off(9), 1);
        expect(off(17), 4);
        expect(off(25), 3);
        expect(off(31), 2);
      });
    }
  });
}

void _tableGroup() {
  group('hit-test.test.ts: resolvePositionFromPixel — table cell awareness',
      () {
    test(
        'a click in column B resolves into column B (was: column A — flat band-pick is column-unaware)',
        () {
      final s = buildDoc([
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
      final pages = layoutPages(s, inlineSize: 400);
      expect(hitPos(s, pages, 8, 4)?.blockId, bid('pA'));
      expect(hitPos(s, pages, 230, 4)?.blockId, bid('pB'));
      final end = hitPos(s, pages, 398, 4);
      expect(end?.blockId, bid('pB'));
      expect(end?.offset, 4);
    });
  });
}

// ---------------------------------------------------------------------------
// hit-test-region.test.ts — #331 / #332 slot-zone classification
// ---------------------------------------------------------------------------

const _hdrRoot = 'hdr-root';
const _hdrP1 = 'hdr-p1';
const _ftrRoot = 'ftr-root';
const _ftrP1 = 'ftr-p1';
const _charW = 8.0;

const _regionConfig = PrintLayoutConfig(
    pageSize: PrintPageSize(320, 400),
    margins: PrintPageMargins(top: 60, bottom: 60, left: 0, right: 0),
    pageGap: 24);

/// A single-page doc with a short body and optional header/footer CONTAINER
/// bodies (`template-body` roots whose paragraph children carry the lines).
({State state, List<PageBox> pages}) _regionDoc(
    {required List<String> bodyParas, String? headerPara, String? footerPara}) {
  final state = buildDoc([
    B('doc', 'document', attrs: {
      if (headerPara != null) 'headerBlockId': _hdrRoot,
      if (footerPara != null) 'footerBlockId': _ftrRoot,
    }),
    for (var i = 0; i < bodyParas.length; i++)
      B('bp$i', 'paragraph', parent: 'doc', inline: txt(bodyParas[i])),
  ], templateContents: [
    if (headerPara != null) ...[
      const B(_hdrRoot, 'template-body'),
      B(_hdrP1, 'paragraph', parent: _hdrRoot, inline: txt(headerPara)),
    ],
    if (footerPara != null) ...[
      const B(_ftrRoot, 'template-body'),
      B(_ftrP1, 'paragraph', parent: _ftrRoot, inline: txt(footerPara)),
    ],
  ]);
  return (state: state, pages: layoutPages(state, config: _regionConfig));
}

class _Bands {
  final List<AbsoluteLineBox> body;
  final List<AbsoluteLineBox> header;
  final List<AbsoluteLineBox> footer;
  final List<AbsoluteLineBox> footnote;
  _Bands(this.body, this.header, this.footer, this.footnote);

  double get bodyMaxBottom =>
      body.map((l) => l.absoluteY + l.line.blockSize).reduce(_max);
  double get bodyMinY => body.map((l) => l.absoluteY).reduce(_min);
  double get footerTop => footer.isEmpty
      ? double.infinity
      : footer.map((l) => l.absoluteY).reduce(_min);
  double get headerBottom => header.isEmpty
      ? double.negativeInfinity
      : header.map((l) => l.absoluteY + l.line.blockSize).reduce(_max);
}

double _max(double a, double b) => a > b ? a : b;
double _min(double a, double b) => a < b ? a : b;

_Bands _bands(State state, List<PageBox> pages,
    {String footnoteRoot = 'fn-body'}) {
  final all = getPagesLineIndex(pages).all;
  List<AbsoluteLineBox> ctx(String id) => [
        for (final l in all)
          if (selectionContextOf(state, l.ownerBlockId) == BlockId(id)) l,
      ];
  return _Bands(
      ctx(state.rootId.value), ctx(_hdrRoot), ctx(_ftrRoot), ctx(footnoteRoot));
}

({double contentTop, double contentBottom, double blockSize}) _edges(
        PageBox page) =>
    (
      contentTop: page.effectiveTopInset,
      contentBottom: page.blockSize - page.effectiveBottomInset,
      blockSize: page.blockSize,
    );

ResolvedBlockKind? _kind(State state, Position? pos) =>
    pos == null ? null : resolveBlock(state, pos.blockId)?.kind;

void _regionGroups() {
  group(
      'hit-test-region.test.ts: #331 — body-tail click clamps to body, footer band enters footer',
      () {
    test(
        'precondition: there is a GAP between the last body line and the footer band',
        () {
      final d = _regionDoc(
          bodyParas: ['body one', 'body two'], footerPara: 'the footer');
      final g = _bands(d.state, d.pages);
      expect(g.body.length, 2);
      expect(g.footer.length, 1);
      expect(g.footerTop, greaterThan(g.bodyMaxBottom + 1));
    });

    test(
        'CASE 1 (THE BUG): body-tail click → END of the LAST body block (NOT the footer)',
        () {
      final d = _regionDoc(
          bodyParas: ['body one', 'body two'], footerPara: 'the footer');
      final g = _bands(d.state, d.pages);
      final y = (g.bodyMaxBottom + g.footerTop) / 2;
      expect(y, greaterThan(g.bodyMaxBottom));
      expect(y, lessThan(g.footerTop));
      final pos = hitPos(d.state, d.pages, 1000, y);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp1'));
      expect(pos.blockId, isNot(bid(_ftrP1)));
      expect(pos.offset, 'body two'.length);
    });

    test(
        'CASE 2: footer-band click → the footer body block (footer stays reachable)',
        () {
      final d = _regionDoc(
          bodyParas: ['body one', 'body two'], footerPara: 'the footer');
      final footer = _bands(d.state, d.pages).footer.first;
      final pos = hitPos(d.state, d.pages, footer.absoluteX + _charW * 2,
          footer.absoluteY + footer.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_ftrP1));
    });

    test('CASE 3: body-line click → that body line (no-regression)', () {
      final d = _regionDoc(
          bodyParas: ['body one', 'body two'], footerPara: 'the footer');
      final first = _bands(d.state, d.pages).body.first;
      final pos = hitPos(d.state, d.pages, first.absoluteX + _charW + 1,
          first.absoluteY + first.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp0'));
      expect(pos.offset, 1);
    });

    test(
        'CASE 4 (header band): top-band click → header body block (NOT a body block)',
        () {
      final d = _regionDoc(
          bodyParas: ['body one', 'body two'],
          headerPara: 'the header',
          footerPara: 'the footer');
      final g = _bands(d.state, d.pages);
      expect(g.header.length, 1);
      final header = g.header.first;
      expect(g.headerBottom, lessThanOrEqualTo(g.bodyMinY));
      final pos = hitPos(d.state, d.pages, header.absoluteX + _charW * 2,
          header.absoluteY + header.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_hdrP1));
    });

    test(
        'CASE 5 (no slots): body-tail click on a plain doc → last body line (unchanged)',
        () {
      final d = _regionDoc(bodyParas: ['body one', 'body two']);
      final all = getPagesLineIndex(d.pages).all;
      expect(all.length, 2);
      final last = all.last;
      final pos = hitPos(
          d.state, d.pages, 1000, last.absoluteY + last.line.blockSize + 200);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp1'));
      expect(pos.offset, 'body two'.length);
    });
  });

  group(
      'hit-test-region.test.ts: #332 — full top/bottom MARGIN is the header/footer zone (not just slot text)',
      () {
    ({State state, List<PageBox> pages}) full() => _regionDoc(
        bodyParas: ['body one', 'body two'],
        headerPara: 'the header',
        footerPara: 'the footer');

    test(
        'precondition: a real GAP exists between the header text and the body content area',
        () {
      final d = full();
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      expect(g.header.length, 1);
      expect(e.contentTop, greaterThan(g.headerBottom + 1));
      expect(g.bodyMinY, greaterThanOrEqualTo(e.contentTop - 0.5));
    });

    test(
        'CASE 1 (THE BUG): header-gap click (below header text, in the top margin) → header',
        () {
      final d = full();
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      final header = g.header.first;
      final y = (g.headerBottom + e.contentTop) / 2;
      expect(y, greaterThan(g.headerBottom));
      expect(y, lessThan(e.contentTop));
      final pos = hitPos(d.state, d.pages, header.absoluteX + _charW * 2, y);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_hdrP1));
    });

    test('CASE 2: header-text click → header (no-regression)', () {
      final d = full();
      final header = _bands(d.state, d.pages).header.first;
      final pos = hitPos(d.state, d.pages, header.absoluteX + _charW * 2,
          header.absoluteY + header.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_hdrP1));
    });

    test(
        'CASE 3: body empty-tail click → END of last body block (#331 preserved under new geometry)',
        () {
      final d = full();
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      final y = (g.bodyMaxBottom + e.contentBottom) / 2;
      expect(y, greaterThan(g.bodyMaxBottom));
      expect(y, lessThan(e.contentBottom));
      final pos = hitPos(d.state, d.pages, 1000, y);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp1'));
      expect(pos.offset, 'body two'.length);
    });

    test(
        'CASE 4: footer-band click BELOW the footer text → footer (full bottom margin is footer zone)',
        () {
      final d = full();
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      final footer = g.footer.first;
      final footerBottom = footer.absoluteY + footer.line.blockSize;
      final y = _max(e.contentBottom + 1, footerBottom + 1);
      expect(y, greaterThanOrEqualTo(e.contentBottom));
      expect(y, greaterThan(footerBottom));
      expect(y, lessThan(e.blockSize));
      final pos = hitPos(d.state, d.pages, footer.absoluteX + _charW * 2, y);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_ftrP1));
    });

    test('CASE 5: body-line click → that body line (unchanged)', () {
      final d = full();
      final first = _bands(d.state, d.pages).body.first;
      final pos = hitPos(d.state, d.pages, first.absoluteX + _charW + 1,
          first.absoluteY + first.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp0'));
      expect(pos.offset, 1);
    });

    test(
        'CASE 6 (no-regression no-slot doc): body-tail click clamps to last line',
        () {
      final d = _regionDoc(bodyParas: ['body one', 'body two']);
      final all = getPagesLineIndex(d.pages).all;
      expect(all.length, 2);
      final last = all.last;
      final pos = hitPos(
          d.state, d.pages, 1000, last.absoluteY + last.line.blockSize + 200);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp1'));
      expect(pos.offset, 'body two'.length);
    });
  });
}

// ---------------------------------------------------------------------------
// hit-test-region-vertical.test.ts — #438 (vertical slot zones)
// ---------------------------------------------------------------------------

// A 400-inline × 1000-block page (PrintPageSize width = inline size,
// height = block size) with block margins 120/120 and inline-start 200: all
// text sits at a large inline (physical-Y) coordinate, INSIDE the block-axis
// content band, so an h-tb-path classification (click physical Y against the
// block edges) would put every click in the body.
const _regionVerticalConfig = PrintLayoutConfig(
    pageSize: PrintPageSize(400, 1000),
    margins: PrintPageMargins(top: 120, right: 0, bottom: 120, left: 200),
    pageGap: 24);

({State state, List<PageBox> pages}) _regionVerticalDoc(String wm,
    {required List<String> bodyParas,
    required String headerPara,
    required String footerPara}) {
  final state = buildDoc([
    B('doc', 'document', attrs: {
      'writingMode': wm,
      'headerBlockId': _hdrRoot,
      'footerBlockId': _ftrRoot,
    }),
    for (var i = 0; i < bodyParas.length; i++)
      B('bp$i', 'paragraph',
          parent: 'doc', attrs: {'writingMode': wm}, inline: txt(bodyParas[i])),
  ], templateContents: [
    B(_hdrRoot, 'template-body', attrs: {'writingMode': wm}),
    B(_hdrP1, 'paragraph',
        parent: _hdrRoot, attrs: {'writingMode': wm}, inline: txt(headerPara)),
    B(_ftrRoot, 'template-body', attrs: {'writingMode': wm}),
    B(_ftrP1, 'paragraph',
        parent: _ftrRoot, attrs: {'writingMode': wm}, inline: txt(footerPara)),
  ]);
  return (
    state: state,
    pages: layoutPages(state, config: _regionVerticalConfig)
  );
}

void _regionVerticalGroups() {
  for (final wm in ['vertical-lr', 'vertical-rl']) {
    group(
        'hit-test-region-vertical.test.ts: #438 $wm — slot-zone classification on the block (physical-X) axis',
        () {
      final d = _regionVerticalDoc(wm,
          bodyParas: ['body one', 'body two'],
          headerPara: 'the header',
          footerPara: 'the footer');
      final g = _bands(d.state, d.pages);

      test(
          'layout sanity: header sits at the block-START margin, footer at the block-END margin',
          () {
        expect(g.header.length, 1);
        expect(g.footer.length, 1);
        expect(g.body.length, 2);
        final headerX = g.header[0].absoluteX;
        final footerX = g.footer[0].absoluteX;
        final bodyXs = [for (final l in g.body) l.absoluteX];
        final bodyMinX = bodyXs.reduce(_min);
        final bodyMaxX = bodyXs.reduce(_max);
        if (wm == 'vertical-rl') {
          expect(headerX, greaterThan(bodyMaxX));
          expect(footerX, lessThan(bodyMinX));
        } else {
          expect(headerX, lessThan(bodyMinX));
          expect(footerX, greaterThan(bodyMaxX));
        }
      });

      test('header-margin click → HEADER context (not body)', () {
        final header = g.header[0];
        final x = header.absoluteX + header.line.blockSize / 2;
        final y = header.absoluteY + 8 * 2;
        final pos = hitPos(d.state, d.pages, x, y);
        expect(_kind(d.state, pos), ResolvedBlockKind.template);
        expect(pos!.blockId, bid(_hdrP1));
      });

      test('footer-margin click → FOOTER context (not body)', () {
        final footer = g.footer[0];
        final x = footer.absoluteX + footer.line.blockSize / 2;
        final y = footer.absoluteY + 8 * 2;
        final pos = hitPos(d.state, d.pages, x, y);
        expect(_kind(d.state, pos), ResolvedBlockKind.template);
        expect(pos!.blockId, bid(_ftrP1));
      });

      test('body-content click → BODY context (no slot capture)', () {
        final first = g.body[0];
        final x = first.absoluteX + first.line.blockSize / 2;
        final y = first.absoluteY + 8 * 1 + 1;
        final pos = hitPos(d.state, d.pages, x, y);
        expect(_kind(d.state, pos), ResolvedBlockKind.main);
        expect(pos!.blockId, bid('bp0'));
        expect(pos.offset, 1);
      });

      test(
          'body empty-tail click (block-end edge of content, near footer) → END of last body block, NOT footer',
          () {
        final edges = _edges(d.pages.first);
        final blockReversed = wm == 'vertical-rl';
        double logBlockOf(double absX, double blk) =>
            blockReversed ? edges.blockSize - (absX + blk) : absX;
        final bodyMaxBlockEnd = g.body
            .map((l) =>
                logBlockOf(l.absoluteX, l.line.blockSize) + l.line.blockSize)
            .reduce(_max);
        final logicalY = (bodyMaxBlockEnd + edges.contentBottom) / 2;
        expect(logicalY, greaterThan(bodyMaxBlockEnd));
        expect(logicalY, lessThan(edges.contentBottom));
        final x = blockReversed ? edges.blockSize - logicalY : logicalY;
        final pos = hitPos(d.state, d.pages, x, 5000);
        expect(_kind(d.state, pos), ResolvedBlockKind.main);
        expect(pos!.blockId, bid('bp1'));
        expect(pos.offset, 'body two'.length);
      });
    });
  }
}

// ---------------------------------------------------------------------------
// hit-test-footnote.test.ts — FN-7.2 footnote-slot band
// ---------------------------------------------------------------------------

const _fnBody = 'fn-body';
const _fnBodyP = 'fn-body-p';

/// Single-page doc whose last body paragraph ends with a footnote anchor; the
/// footnote body lives in embedContents. The production [LayoutDriver] lays
/// the footnote body into the page's footnote slot (TS `resolveFootnotes`).
({State state, List<PageBox> pages}) _footnoteDoc(
    {required String footnoteText, String? footerPara}) {
  final state = buildDoc([
    const B('doc', 'document'),
    B('sec', 'section',
        parent: 'doc',
        attrs: {if (footerPara != null) 'footerBlockId': _ftrRoot}),
    B('bp0', 'paragraph', parent: 'sec', inline: txt('body one')),
    const B('bp1', 'paragraph',
        parent: 'sec',
        inline: InlineContent([
          TextItem(text: 'body two'),
          EmbedItem(
              embedType: footnoteAnchorEmbedType,
              properties: {'contentBlockId': _fnBody}),
        ])),
  ], embedContents: [
    const B(_fnBody, 'footnote-body'),
    B(_fnBodyP, 'paragraph', parent: _fnBody, inline: txt(footnoteText)),
  ], templateContents: [
    if (footerPara != null) ...[
      const B(_ftrRoot, 'template-body'),
      B(_ftrP1, 'paragraph', parent: _ftrRoot, inline: txt(footerPara)),
    ],
  ]);
  final anchors = collectFootnoteAnchors(state);
  expect(anchors.map((a) => a.contentBlockId), [bid(_fnBody)]);
  return (state: state, pages: layoutPages(state, config: _regionConfig));
}

({double slotTop, double slotBottom}) _slotEdges(PageBox page) => (
      slotTop: page.footnoteSlot!.blockOffset,
      slotBottom: page.footnoteSlot!.blockOffset + page.footnoteSlot!.blockSize,
    );

void _footnoteGroups() {
  group(
      'hit-test-footnote.test.ts: FN-7.2 — click into the footnote-slot band resolves to the footnote body',
      () {
    test(
        'precondition: the footnote slot sits below the body content with a gap, inside the content band',
        () {
      final d = _footnoteDoc(footnoteText: 'the footnote');
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      final slot = _slotEdges(d.pages.first);
      expect(g.body.length, 2);
      expect(g.footnote.length, greaterThanOrEqualTo(1));
      expect(slot.slotTop, greaterThan(e.contentTop));
      expect(slot.slotBottom, lessThanOrEqualTo(e.contentBottom + 0.5));
      expect(slot.slotTop, greaterThan(g.bodyMaxBottom + 1));
    });

    test(
        'CASE 1 (THE BUG): a click in the footnote-slot band → INSIDE the footnote body (NOT the nearest body line)',
        () {
      final d = _footnoteDoc(footnoteText: 'the footnote');
      final fnLine = _bands(d.state, d.pages).footnote.first;
      final pos = hitPos(d.state, d.pages, fnLine.absoluteX + _charW * 3,
          fnLine.absoluteY + fnLine.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.embed);
      expect(pos!.blockId, bid(_fnBodyP));
      expect(pos.blockId, isNot(bid('bp1')));
      expect(pos.offset, 3);
    });

    test(
        'CASE 2: a click in the body ABOVE the slot still resolves to a body position',
        () {
      final d = _footnoteDoc(footnoteText: 'the footnote');
      final first = _bands(d.state, d.pages).body.first;
      final pos = hitPos(d.state, d.pages, first.absoluteX + _charW + 1,
          first.absoluteY + first.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp0'));
      expect(pos.offset, 1);
    });

    test(
        'CASE 3: the body\'s empty TAIL (above the slot) still clamps to the END of the last body block (no footnote capture)',
        () {
      final d = _footnoteDoc(footnoteText: 'the footnote');
      final g = _bands(d.state, d.pages);
      final slot = _slotEdges(d.pages.first);
      final y = (g.bodyMaxBottom + slot.slotTop) / 2;
      expect(y, greaterThan(g.bodyMaxBottom));
      expect(y, lessThan(slot.slotTop));
      final pos = hitPos(d.state, d.pages, 1000, y);
      expect(_kind(d.state, pos), ResolvedBlockKind.main);
      expect(pos!.blockId, bid('bp1'));
      expect(pos.offset, 'body two'.length + 1);
    });

    test(
        'CASE 4: with BOTH a footnote slot and a footer, a click in the FOOTER band still resolves to the footer (no regression)',
        () {
      final d =
          _footnoteDoc(footnoteText: 'the footnote', footerPara: 'the footer');
      final g = _bands(d.state, d.pages);
      final e = _edges(d.pages.first);
      final slot = _slotEdges(d.pages.first);
      expect(g.footer.length, 1);
      final footer = g.footer.first;
      expect(footer.absoluteY, greaterThanOrEqualTo(e.contentBottom - 0.5));
      expect(footer.absoluteY, greaterThanOrEqualTo(slot.slotBottom - 0.5));
      final pos = hitPos(d.state, d.pages, footer.absoluteX + _charW * 2,
          footer.absoluteY + footer.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.template);
      expect(pos!.blockId, bid(_ftrP1));
    });

    test(
        'CASE 6 (the marker-after caret bug): clicking the RIGHT half of the footnote call-marker lands the caret AFTER it, not before',
        () {
      final d = _footnoteDoc(footnoteText: 'the footnote');
      final bp1Lines = linesOf(d.pages, 'bp1');
      expect(bp1Lines.length, 1);
      final line = bp1Lines.first;
      final leaves =
          collectLineLeaves(line.line, line.absoluteX, line.absoluteY);
      final marker =
          leaves.where((l) => l.kind == LineLeafKind.inlineBlock).firstOrNull;
      expect(marker, isNotNull);
      expect(marker!.offsetContribution, 1);
      final y = line.absoluteY + line.line.blockSize / 2;
      final right =
          hitPos(d.state, d.pages, marker.absoluteX + marker.width * 0.9, y);
      expect(right!.blockId, bid('bp1'));
      expect(right.offset, 'body two'.length + 1);
      final left =
          hitPos(d.state, d.pages, marker.absoluteX + marker.width * 0.1, y);
      expect(left!.blockId, bid('bp1'));
      expect(left.offset, 'body two'.length);
    });

    test(
        'CASE 5: with BOTH a slot and a footer, a click in the FOOTNOTE band still resolves to the footnote (footnote wins over body, footer untouched)',
        () {
      final d =
          _footnoteDoc(footnoteText: 'the footnote', footerPara: 'the footer');
      final fnLine = _bands(d.state, d.pages).footnote.first;
      final pos = hitPos(d.state, d.pages, fnLine.absoluteX + _charW,
          fnLine.absoluteY + fnLine.line.blockSize / 2);
      expect(_kind(d.state, pos), ResolvedBlockKind.embed);
      expect(pos!.blockId, bid(_fnBodyP));
    });
  });
}

// ---------------------------------------------------------------------------
// Shared box walkers (TS `findBlockBoxByKey` / `absRectOf`). Dart images are
// [ImageBox]es (TS: a `BlockBox` carrying `metadata.image`), so both walkers
// match a [BlockBox] OR an [ImageBox] by key.
// ---------------------------------------------------------------------------

typedef _Rect = ({double x, double y, double width, double height});

List<LayoutBox> _childrenOf(LayoutBox box) => switch (box) {
      MultiColumnBox(:final columns) => columns,
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      LineBox(:final children) => children,
      _ => const <LayoutBox>[],
    };

bool _keyed(LayoutBox box, String key) =>
    (box is BlockBox || box is ImageBox) && box.key == key;

LayoutBox? _findBoxByKey(LayoutBox box, String key) {
  if (box is PageBox) {
    for (final b in [
      box.headerSlot,
      ...box.children,
      box.footerSlot,
      box.footnoteSlot,
    ]) {
      if (b == null) continue;
      final r = _findBoxByKey(b, key);
      if (r != null) return r;
    }
    return null;
  }
  if (box is TextRunBox || box is MarkerBox) return null;
  if (_keyed(box, key)) return box;
  for (final c in _childrenOf(box)) {
    final r = _findBoxByKey(c, key);
    if (r != null) return r;
  }
  return null;
}

/// Absolute physical rect of the box keyed [key], walking from the page
/// (slots at the page-local origin) and accumulating `x`/`y` — an
/// independent cross-check of the atomic index's own accumulation.
_Rect? _absRectOf(LayoutBox box, String key, double absX, double absY) {
  if (box is PageBox) {
    for (final b in [
      box.headerSlot,
      ...box.children,
      box.footerSlot,
      box.footnoteSlot,
    ]) {
      if (b == null) continue;
      final r = _absRectOf(b, key, 0, 0);
      if (r != null) return r;
    }
    return null;
  }
  if (box is TextRunBox || box is MarkerBox) return null;
  final x = absX + box.x;
  final y = absY + box.y;
  if (_keyed(box, key)) {
    return (x: x, y: y, width: box.width, height: box.height);
  }
  for (final c in _childrenOf(box)) {
    final r = _absRectOf(c, key, x, y);
    if (r != null) return r;
  }
  return null;
}

// ---------------------------------------------------------------------------
// hit-test-multicolumn.test.ts — column-X filter (slice 3a)
// ---------------------------------------------------------------------------

void _multicolumnGroup() {
  group(
      'hit-test-multicolumn.test.ts: hit-test — multi-column column-X filter '
      '(slice 3a)', () {
    // 8 one-line paragraphs, 2 columns, a 64px page body → 4 lines/column:
    // columns 0 and 1 each hold 4 DISTINCT blocks sharing the Y band [0, 64).
    const lineH = 16.0;
    const columnGap = 40.0;

    ({
      State state,
      VirtualLayoutTree tree,
      MultiColumnBox mc,
      BlockBox col0,
      BlockBox col1
    }) geometry() {
      final state = paragraphs([for (var i = 0; i < 8; i++) 'para$i']);
      final tree = VirtualLayoutTree(
        state: state,
        driver: driverFor(const PrintLayoutConfig(
            pageSize: PrintPageSize(600, 64),
            margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
            pageGap: 20)),
        defaultColumns:
            const ColumnConfig(columnCount: 2, columnGap: columnGap),
      );
      final page0 = tree.getPage(0);
      final body = page0.children[0];
      expect(body, isA<MultiColumnBox>(),
          reason: 'expected a MultiColumnBox body');
      final mc = body as MultiColumnBox;
      return (
        state: state,
        tree: tree,
        mc: mc,
        col0: mc.columns[0],
        col1: mc.columns[1],
      );
    }

    test(
        'a single 2-column page splits content into two columns with distinct blocks at the same Y',
        () {
      final g = geometry();
      expect(g.col0.children, isNotEmpty);
      expect(g.col1.children, isNotEmpty);
    });

    test(
        'a click in column 1 (right) at a shared Y resolves to a column-1 block, not column 0',
        () {
      final g = geometry();
      final allLines = getLineIndex(g.tree.getPage(0)).all;
      bool inColumn(AbsoluteLineBox l, BlockBox col) =>
          l.absoluteX >= g.mc.x + col.x &&
          l.absoluteX < g.mc.x + col.x + col.width;
      final col0Blocks = {
        for (final l in allLines)
          if (inColumn(l, g.col0)) l.ownerBlockId,
      };
      final col1Blocks = {
        for (final l in allLines)
          if (inColumn(l, g.col1)) l.ownerBlockId,
      };
      expect(col0Blocks, isNotEmpty);
      expect(col1Blocks, isNotEmpty);

      final sharedY = g.mc.blockOffset + lineH / 2;
      final col1X = g.mc.x + g.col1.x + g.col1.width / 2;
      final col0X = g.mc.x + g.col0.x + g.col0.width / 2;

      final hitCol1 = hitPos(g.state, g.tree, col1X, sharedY, 0);
      expect(hitCol1, isNotNull);
      expect(col1Blocks.contains(hitCol1!.blockId), isTrue);
      expect(col0Blocks.contains(hitCol1.blockId), isFalse);

      final hitCol0 = hitPos(g.state, g.tree, col0X, sharedY, 0);
      expect(hitCol0, isNotNull);
      expect(col0Blocks.contains(hitCol0!.blockId), isTrue);
      expect(col1Blocks.contains(hitCol0.blockId), isFalse);
    });
  });
}

// ---------------------------------------------------------------------------
// hit-test-object.test.ts — object-selection (#525)
// ---------------------------------------------------------------------------

const _imgW = 100.0;
const _imgH = 60.0;

const _objectConfig = PrintLayoutConfig(
    pageSize: PrintPageSize(500, 600),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 24);

/// `[floated image] [paragraph beside the float] [plain paragraph]`.
State _docWithFloatImage() => buildDoc([
      const B('doc', 'document'),
      const B('float-img', 'image', parent: 'doc', attrs: {
        'src': 'float.png',
        'width': _imgW,
        'height': _imgH,
        'wrap': 'left',
      }),
      B('para', 'paragraph',
          parent: 'doc',
          inline: txt(
              'the quick brown fox jumps over the lazy dog again and again')),
      B('plain', 'paragraph',
          parent: 'doc', inline: txt('plain paragraph text here')),
    ]);

({State state, PageBox page0}) _buildObject(State Function() doc) {
  final state = doc();
  final tree =
      VirtualLayoutTree(state: state, driver: driverFor(_objectConfig));
  return (state: state, page0: tree.getPage(0));
}

PixelHit? _objHit(State s, PageBox page, double x, double y,
        {required bool resolver}) =>
    resolvePositionFromPixel(s, page, x, y,
        pageIndex: 0, shaper: mockShaper, objectSelection: resolver);

void _objectGroup() {
  group(
      'hit-test-object.test.ts: resolvePositionFromPixel — object-selection '
      '(#525)', () {
    test(
        "a click INSIDE the floated image's rect selects the image as an object",
        () {
      final b = _buildObject(_docWithFloatImage);
      final rect = buildAtomicBoxIndex(b.page0, state: b.state)
          .byBlockId[bid('float-img')];
      expect(rect, isNotNull, reason: 'float-img not indexed');
      final cx = rect!.x + rect.width / 2;
      final cy = rect.y + rect.height / 2;
      final hit = _objHit(b.state, b.page0, cx, cy, resolver: true);
      expect(hit, isNotNull);
      expect(hit!.position.blockId, bid('float-img'));
      expect(hit.position.offset, 0);
      expect(hit.caretAffinity, 'after');
    });

    test(
        'a click in the wrapped text BESIDE the floated image resolves to text',
        () {
      // NOTE: the Dart LayoutDriver has no float wrapping yet — the image
      // stacks above `para` instead of `para` flowing beside it. The click
      // (same y as the image, past its right edge) still misses the image
      // rect and clamps to the nearest line, which is `para`'s first line.
      final b = _buildObject(_docWithFloatImage);
      final rect = buildAtomicBoxIndex(b.page0, state: b.state)
          .byBlockId[bid('float-img')];
      expect(rect, isNotNull, reason: 'float-img not indexed');
      final tx = rect!.x + rect.width + 10;
      final ty = rect.y + rect.height / 2;
      final hit = _objHit(b.state, b.page0, tx, ty, resolver: true);
      expect(hit, isNotNull);
      expect(hit!.position.blockId, bid('para'));
    });

    test(
        'a click on a plain paragraph (resolver passed) is an unchanged text hit',
        () {
      final b = _buildObject(_docWithFloatImage);
      final plainBox = _findBoxByKey(b.page0, 'plain');
      expect(plainBox, isNotNull, reason: 'plain box missing');
      final plainRect = _absRectOf(b.page0, 'plain', 0, 0);
      expect(plainRect, isNotNull, reason: 'plain geometry missing');
      final px = plainRect!.x + _imgW + 4;
      final py = plainRect.y + plainRect.height / 2;
      final withResolver = _objHit(b.state, b.page0, px, py, resolver: true);
      final withoutResolver =
          _objHit(b.state, b.page0, px, py, resolver: false);
      expect(withResolver, isNotNull);
      expect(withResolver!.position.blockId, bid('plain'));
      expect(withResolver.position, withoutResolver!.position);
      expect(withResolver.caretAffinity, withoutResolver.caretAffinity);
    });

    test(
        'WITHOUT a resolver, a click over the image falls through to text (no regression)',
        () {
      final b = _buildObject(_docWithFloatImage);
      final rect = buildAtomicBoxIndex(b.page0, state: b.state)
          .byBlockId[bid('float-img')];
      expect(rect, isNotNull, reason: 'float-img not indexed');
      final cx = rect!.x + rect.width / 2;
      final cy = rect.y + rect.height / 2;
      final hit = _objHit(b.state, b.page0, cx, cy, resolver: false);
      expect(hit, isNotNull);
      expect(hit!.position.blockId, isNot(bid('float-img')));
    });
  });
}

// ---------------------------------------------------------------------------
// transform-hit-test.test.ts — CSS transforms (approach b)
// ---------------------------------------------------------------------------

/// Lay out `doc > p(pStyle) > "content"` through the real BFC (TS
/// `layoutDoc`): the mock shaper makes every glyph 8×16.
LayoutBox _layoutTransformDoc(Style pStyle, [String content = 'hello world']) =>
    layoutBlockTree(
      root: cascadePass(
          createElementBox('doc', const Style(display: Display.block), [
        createElementBox(
            'p', pStyle, [createTextBox('t', const Style(), content)]),
      ])) as ElementBox,
      shaper: mockShaper,
      inlineSize: 500,
      fallbackStyle: initialComputedStyle,
    );

/// A block-display style carrying [transform] (and an optional origin).
Style _tf(List<TransformFn> transform, {TransformOrigin? origin}) => Style(
    display: Display.block, transform: transform, transformOrigin: origin);

const _originZero = TransformOrigin(x: Length.px(0), y: Length.px(0));

/// A computed style equal to the initial one but for [specified].
ComputedStyle _csWith(Style specified) => composeComputed(specified, null);

void _transformGroup() {
  group('transform-hit-test.test.ts: transform hit-test (approach b)', () {
    test('an untransformed doc bakes NO inverseTransform (identity fast-path)',
        () {
      final lines =
          getLineIndex(_layoutTransformDoc(const Style(display: Display.block)))
              .all;
      expect(lines, isNotEmpty);
      for (final l in lines) {
        expect(l.inverseTransform, isNull);
        expect(l.isSingularTransform, isFalse);
      }
    });

    test(
        'a translateX(40) paragraph bakes a Mat2D inverseTransform on its lines',
        () {
      final lines = getLineIndex(_layoutTransformDoc(
          _tf([const TransformFn.translateX(Length.px(40))]))).all;
      final withTransform = lines.where((l) => l.hasTransform).toList();
      expect(withTransform, isNotEmpty);
      for (final l in withTransform) {
        expect(l.isSingularTransform, isFalse);
        // The inverse of a +40 x-translate is a −40 x-translate.
        expect(l.inverseTransform!.e, closeTo(-40, 1e-6));
      }
    });

    test(
        'click inside a translateX(40) paragraph resolves to the correct offset',
        () {
      final s = singleParagraph('hello world');
      final untransformed =
          _layoutTransformDoc(const Style(display: Display.block));
      final transformed = _layoutTransformDoc(
          _tf([const TransformFn.translateX(Length.px(40))]));
      final base = hitRaw(s, untransformed, 34, 8);
      expect(base, isNotNull);
      // The SAME glyph is painted 40px to the right.
      final shifted = hitRaw(s, transformed, 34 + 40, 8);
      expect(shifted, isNotNull);
      expect(shifted!.position.offset, base!.position.offset);
      expect(shifted.position.blockId, base.position.blockId);
    });

    test('click inside a scale(2) paragraph resolves to the correct offset',
        () {
      final s = singleParagraph('hello world');
      final untransformed =
          _layoutTransformDoc(const Style(display: Display.block));
      // scale 2 about the top-left: pre-transform x maps to painted 2x.
      final transformed = _layoutTransformDoc(
          _tf([const TransformFn.scale(2, 2)], origin: _originZero));
      final base = hitRaw(s, untransformed, 20, 8);
      expect(base, isNotNull);
      final scaled = hitRaw(s, transformed, 40, 16);
      expect(scaled, isNotNull);
      expect(scaled!.position.offset, base!.position.offset);
    });

    test('scale(0) → singular → line is skipped (no hit, no throw)', () {
      final s = singleParagraph('hello world');
      final layout = _layoutTransformDoc(_tf([const TransformFn.scale(0, 0)]));
      final lines = getLineIndex(layout).all;
      expect(lines.where((l) => l.isSingularTransform), isNotEmpty);
      expect(() => hitRaw(s, layout, 10, 10), returnsNormally);
    });

    test('an untransformed hit-test is byte-identical to pre-slice behavior',
        () {
      // TS lays out at inline size 500 through `layoutBlock`; same here.
      final s = singleParagraph('hello world');
      final layout = layoutPages(s, inlineSize: 500);
      final a = hitRaw(s, layout, 18, 8);
      final b = hitRaw(s, layout, 18, 8);
      expect(a, isNotNull);
      expect(a!.position.offset, b?.position.offset);
      expect(a.position.offset, inInclusiveRange(2, 3));
    });

    test(
        'nested transforms compose (outer translateX(100) ∘ inner translateX(10))',
        () {
      final root = layoutBlockTree(
        root: cascadePass(
            createElementBox('doc', const Style(display: Display.block), [
          createElementBox(
              'outer', _tf([const TransformFn.translateX(Length.px(100))]), [
            createElementBox(
                'p', _tf([const TransformFn.translateX(Length.px(10))]), [
              createTextBox('t', const Style(), 'hi'),
            ]),
          ]),
        ])) as ElementBox,
        shaper: mockShaper,
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
      );
      final tl = getLineIndex(root)
          .all
          .where((l) => l.inverseTransform != null)
          .firstOrNull;
      expect(tl, isNotNull);
      expect(tl!.inverseTransform!.e, closeTo(-110, 1e-6));
    });
  });

  group(
      'transform-hit-test.test.ts: abs-pos descendant inside a transformed box '
      'is hit-test-reachable', () {
    test(
        'an abs child under a transformed root carries the inverseTransform on its lines',
        () {
      final abs = createElementBox(
          'abs',
          const Style(
            display: Display.block,
            position: css.Position.absolute,
            insetInlineStart: LengthValue(Length.px(5)),
            insetBlockStart: LengthValue(Length.px(5)),
          ),
          [createTextBox('at', const Style(), 'ab')]);
      final root = createElementBox(
          'root',
          _tf([const TransformFn.translateX(Length.px(30))],
              origin: _originZero),
          [abs]);
      final laid = layoutBlockTree(
        root: cascadePass(createElementBox(
            'doc', const Style(display: Display.block), [root])) as ElementBox,
        shaper: mockShaper,
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
      );
      final absLine = getLineIndex(laid)
          .all
          .where((l) => l.line.ownerBlockId!.value.startsWith('abs'))
          .firstOrNull;
      expect(absLine, isNotNull);
      expect(absLine!.inverseTransform, isNotNull);
      expect(absLine.isSingularTransform, isFalse);
      expect(absLine.inverseTransform!.e, closeTo(-30, 1e-6));
    });
  });

  group(
      'transform-hit-test.test.ts: transform establishes abc + stacking context '
      '(slice 3/4 verify)', () {
    test('a non-empty transform establishes an absolute containing block', () {
      final cs = _csWith(
          const Style(transform: [TransformFn.translateX(Length.px(5))]));
      expect(establishesAbsoluteContainingBlock(cs), isTrue);
      // Empty transform does NOT establish one.
      expect(establishesAbsoluteContainingBlock(initialComputedStyle), isFalse);
    });

    test("a non-empty transform makes the box a stacking context (role 'self')",
        () {
      final cs = _csWith(const Style(transform: [TransformFn.rotate(0.5)]));
      expect(computeStackingContextRole(cs), StackingContextRole.self);
      expect(computeStackingContextRole(initialComputedStyle), isNull);
    });
  });
}

// ---------------------------------------------------------------------------
// atomic-box-index.test.ts — getAtomicBoxIndex (#525)
// ---------------------------------------------------------------------------

/// `[para "above"] [floated image] [in-flow image]` under the doc root.
State _docWithImages() => buildDoc([
      const B('doc', 'document'),
      B('para', 'paragraph', parent: 'doc', inline: txt('above')),
      const B('float-img', 'image', parent: 'doc', attrs: {
        'src': 'float.png',
        'width': _imgW,
        'height': _imgH,
        'wrap': 'left',
      }),
      const B('inflow-img', 'image', parent: 'doc', attrs: {
        'src': 'inflow.png',
        'width': _imgW,
        'height': _imgH,
      }),
    ]);

/// A single-page doc whose header body (a `template-body` container in
/// templateContents) holds one atomic image (`hdr-img`).
({State state, PageBox page0}) _buildWithHeaderImage() {
  final state = buildDoc([
    const B('doc', 'document'),
    B('p', 'paragraph', parent: 'doc', inline: txt('body')),
  ], rootAttrs: {
    'headerBlockId': 'hdr-root'
  }, templateContents: [
    const B('hdr-root', 'template-body'),
    const B('hdr-img', 'image', parent: 'hdr-root', attrs: {
      'src': 'hdr.png',
      'width': _imgW,
      'height': _imgH,
    }),
  ]);
  // TS hand-tags page 0's plan entry with the header root. Dart's
  // VirtualLayoutTree does not materialize header/footer slots yet, so the
  // page comes from the LayoutDriver, which places the header slot itself.
  final pages = layoutPages(state,
      config: const PrintLayoutConfig(
          pageSize: PrintPageSize(500, 600),
          margins: PrintPageMargins(top: 80, bottom: 40, left: 0, right: 0),
          pageGap: 24));
  return (state: state, page0: pages[0]);
}

void _expectIndexed(AtomicBoxIndex index, String id, _Rect expected) {
  final e = index.byBlockId[bid(id)];
  expect(e, isNotNull, reason: '$id not indexed');
  expect((
    x: e!.x,
    y: e.y,
    width: e.width,
    height: e.height,
    pageIndex: e.pageIndex
  ), (
    x: expected.x,
    y: expected.y,
    width: expected.width,
    height: expected.height,
    pageIndex: 0
  ));
}

void _atomicGroup() {
  group('atomic-box-index.test.ts: getAtomicBoxIndex (#525)', () {
    test('maps the in-flow image block id to its absolute physical rect', () {
      final b = _buildObject(_docWithImages);
      final index = buildAtomicBoxIndex(b.page0, state: b.state);
      // Sanity: the in-flow image box exists (TS: carries `metadata.image`;
      // Dart: an ImageBox).
      final imgBox = _findBoxByKey(b.page0, 'inflow-img');
      expect(imgBox, isA<ImageBox>());
      final expected = _absRectOf(b.page0, 'inflow-img', 0, 0);
      expect(expected, isNotNull, reason: 'inflow-img geometry missing');
      _expectIndexed(index, 'inflow-img', expected!);
    });

    test('maps the floated image block id to its float-placement absolute rect',
        () {
      final b = _buildObject(_docWithImages);
      final index = buildAtomicBoxIndex(b.page0, state: b.state);
      final expected = _absRectOf(b.page0, 'float-img', 0, 0);
      expect(expected, isNotNull, reason: 'float-img geometry missing');
      _expectIndexed(index, 'float-img', expected!);
    });

    test('does NOT index inline-bearing (paragraph) blocks', () {
      final b = _buildObject(_docWithImages);
      final index = buildAtomicBoxIndex(b.page0, state: b.state);
      expect(index.byBlockId.containsKey(bid('para')), isFalse);
    });

    test('memoizes by page-box identity (same reference on repeat calls)', () {
      final b = _buildObject(_docWithImages);
      final a = buildAtomicBoxIndex(b.page0, state: b.state);
      final c = buildAtomicBoxIndex(b.page0, state: b.state);
      expect(identical(a, c), isTrue);
    });

    test('indexes an atomic image living in a header (templateContents) slot',
        () {
      final b = _buildWithHeaderImage();
      final index = buildAtomicBoxIndex(b.page0, state: b.state);
      expect(b.page0.headerSlot, isNotNull);
      final imgBox = _findBoxByKey(b.page0, 'hdr-img');
      expect(imgBox, isA<ImageBox>());
      final expected = _absRectOf(b.page0, 'hdr-img', 0, 0);
      expect(expected, isNotNull, reason: 'hdr-img geometry missing');
      _expectIndexed(index, 'hdr-img', expected!);
    });
  });
}

// ---------------------------------------------------------------------------
// comment-rects.test.ts / suggestion-rects.test.ts — host highlight queries.
// The TS-parity queries are `getCommentRangePageRects` /
// `getSuggestionRangePageRects` (page-relative rects with `pageIndex`); the
// legacy `getCommentRangeRects` / `getSuggestionRangeRects` keep returning
// document-strip rects for the painter.
// ---------------------------------------------------------------------------

const _cid = CommentId('c1');
const _sid = SuggestionId('s1');
const _add = AddCommentInput(
    id: _cid, author: 'alice', body: 'look here', createdAt: 1000);

Position _p(String id, int offset) =>
    Position(blockId: bid(id), offset: offset);

/// Five single-line paragraphs on tiny pages (60px, 10px block margins) →
/// each paragraph on its own page.
const _tinyPages = PrintLayoutConfig(
    pageSize: PrintPageSize(800, 60),
    margins: PrintPageMargins(top: 10, bottom: 10, left: 0, right: 0),
    pageGap: 0);

String _twentyWords() => List.filled(20, 'abcdefghi ').join(); // 200 chars

void _commentRectsGroup() {
  group('comment-rects.test.ts: getCommentRangeRects', () {
    test('returns rects covering exactly the commented glyphs (single line)',
        () {
      final s = addComment(singleParagraph('hello world'),
              createSpan(_p('p', 6), _p('p', 11)), _add)
          .state;
      final layout = layoutPages(s);
      final rects =
          getCommentRangePageRects(s, layout, _cid, shaper: mockShaper);
      expect(rects.length, 1);
      final r = rects[0];
      expect(r.x, 48);
      expect(r.width, 40);
      expect(r.pageIndex, 0);

      final plainRects = computeSelectionRects(
          s, createSpan(_p('p', 6), _p('p', 12)), layout,
          shaper: mockShaper);
      expect(rects, plainRects);
    });

    test('returns one rect per line for a range crossing a soft-wrap boundary',
        () {
      final s = addComment(singleParagraph(_twentyWords()),
              createSpan(_p('p', 50), _p('p', 150)), _add)
          .state;
      final rects =
          getCommentRangePageRects(s, layoutPages(s), _cid, shaper: mockShaper);
      expect(rects.length, greaterThanOrEqualTo(2));
      expect({for (final r in rects) r.y}.length, greaterThanOrEqualTo(2));
    });

    test('returns rects on each page for a range crossing a page boundary', () {
      final s0 = paragraphs(['line1', 'line2', 'line3', 'line4', 'line5'],
          ids: ['p1', 'p2', 'p3', 'p4', 'p5']);
      final s =
          addComment(s0, createSpan(_p('p1', 0), _p('p5', 5)), _add).state;
      final rects = getCommentRangePageRects(
          s, layoutPages(s, config: _tinyPages), _cid,
          shaper: mockShaper);
      expect(
          {for (final r in rects) r.pageIndex}.length, greaterThanOrEqualTo(2));
    });

    test('returns [] for an orphaned comment (one marker deleted)', () {
      var s = addComment(singleParagraph('hello world'),
              createSpan(_p('p', 6), _p('p', 11)), _add)
          .state;
      s = deleteRange(s, createSpan(_p('p', 6), _p('p', 7))).state;
      expect(
          getCommentRangePageRects(s, layoutPages(s), _cid, shaper: mockShaper),
          isEmpty);
    });

    test(
        'returns [] for an INVERTED orphaned comment (end-before-start, non-collapsed)',
        () {
      final s = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              const TextItem(text: 'he'),
              const EmbedItem(
                  embedType: commentEndEmbedType,
                  properties: {'commentId': 'c1'}), // offset 2
              const TextItem(text: 'llo wo'),
              const EmbedItem(
                  embedType: commentStartEmbedType,
                  properties: {'commentId': 'c1'}), // offset 9
              const TextItem(text: 'rld'),
            ])),
      ]);
      final range = buildCommentRangeIndex(s)[_cid];
      expect(range, isNotNull);
      expect(range!.orphaned, isTrue);
      expect(range.start.offset, isNot(range.end.offset));
      expect(
          getCommentRangePageRects(s, layoutPages(s), _cid, shaper: mockShaper),
          isEmpty);
    });

    test('returns [] for a fully-deleted comment (both markers gone)', () {
      var s = addComment(singleParagraph('hello world'),
              createSpan(_p('p', 6), _p('p', 11)), _add)
          .state;
      s = deleteRange(s, createSpan(_p('p', 6), _p('p', 13))).state;
      expect(
          getCommentRangePageRects(s, layoutPages(s), _cid, shaper: mockShaper),
          isEmpty);
    });

    test('returns [] for an absent commentId', () {
      final s = addComment(singleParagraph('hello world'),
              createSpan(_p('p', 6), _p('p', 11)), _add)
          .state;
      expect(
          getCommentRangePageRects(s, layoutPages(s), const CommentId('nope'),
              shaper: mockShaper),
          isEmpty);
    });
  });
}

InlineContent _tagged(String text) => InlineContent([
      TextItem(text: text, attrs: {deletionSuggestionAttr: 's1'})
    ]);

void _suggestionRectsGroup() {
  group('suggestion-rects.test.ts: getSuggestionRangeRects', () {
    test('returns rects covering exactly the tagged glyphs (single line)', () {
      final s = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              const TextItem(text: 'hello '),
              const TextItem(
                  text: 'world', attrs: {deletionSuggestionAttr: 's1'}),
            ])),
      ]);
      final layout = layoutPages(s);
      final rects =
          getSuggestionRangePageRects(s, layout, _sid, shaper: mockShaper);
      expect(rects.length, 1);
      final rect = rects[0];
      expect(rect.x, 48);
      expect(rect.width, 40);
      expect(rect.pageIndex, 0);
      expect(
          rects,
          computeSelectionRects(s, createSpan(_p('p', 6), _p('p', 11)), layout,
              shaper: mockShaper));
    });

    test('returns one rect per line for a range crossing a soft-wrap boundary',
        () {
      final s = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph', parent: 'doc', inline: _tagged(_twentyWords())),
      ]);
      final rects = getSuggestionRangePageRects(s, layoutPages(s), _sid,
          shaper: mockShaper);
      expect(rects.length, greaterThanOrEqualTo(2));
      expect({for (final r in rects) r.y}.length, greaterThanOrEqualTo(2));
    });

    test('returns rects on each page for a range crossing a page boundary', () {
      final s = buildDoc([
        const B('doc', 'document'),
        B('p1', 'paragraph', parent: 'doc', inline: _tagged('line1')),
        B('p2', 'paragraph', parent: 'doc', inline: txt('line2')),
        B('p3', 'paragraph', parent: 'doc', inline: txt('line3')),
        B('p4', 'paragraph', parent: 'doc', inline: txt('line4')),
        B('p5', 'paragraph', parent: 'doc', inline: _tagged('line5')),
      ]);
      final rects = getSuggestionRangePageRects(
          s, layoutPages(s, config: _tinyPages), _sid,
          shaper: mockShaper);
      expect(
          {for (final r in rects) r.pageIndex}.length, greaterThanOrEqualTo(2));
    });

    test('returns [] for a suggestion id with no tagged content (absent)', () {
      final s = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph', parent: 'doc', inline: _tagged('hello world')),
      ]);
      expect(
          getSuggestionRangePageRects(
              s, layoutPages(s), const SuggestionId('nope'),
              shaper: mockShaper),
          isEmpty);
    });
  });
}
