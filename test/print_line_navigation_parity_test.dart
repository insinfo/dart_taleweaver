// Parity port of the TS line-navigation suites:
//   packages/print/src/cursor/line-navigation.test.ts
//   packages/print/src/cursor/line-navigation-context.test.ts
//   packages/print/src/cursor/line-navigation-multicolumn.test.ts
//   packages/print/src/cursor/line-nav-empty-page-clamp.test.ts
//
// Layouts come from the real Dart pipeline (LayoutDriver / VirtualLayoutTree
// + span IFC, mock shaper 8×16). TS `moveToLineBoundary` returns a Position;
// the Dart one returns a [LineMoveResult], so its `.position` is compared.
//
// Positioned vs virtual: the TS "positioned tree" (one LayoutBox holding every
// page) maps to a materialized `List<PageBox>` (flat line walk); the TS
// `VirtualLayoutTree` maps to a [CursorPageSource] (page-by-page walk through
// the page plan).
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/line_navigation.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/section_column_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/block_compare.dart'
    show selectionContextOf;
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

Position pos(String id, int offset) =>
    Position(blockId: bid(id), offset: offset);

LineMoveResult? down(State s, Position p, Object layout, {double? targetX}) =>
    moveToLine(s, p, layout, 'down', targetX: targetX, shaper: mockShaper);

LineMoveResult? up(State s, Position p, Object layout, {double? targetX}) =>
    moveToLine(s, p, layout, 'up', targetX: targetX, shaper: mockShaper);

/// "abcdefghi " × [reps] in one paragraph `p` (TS `softWrappingDocument`).
State softWrappingDocument([int reps = 20]) =>
    singleParagraph('abcdefghi ' * reps);

/// [A] / [empty…] / [B] paragraphs.
State withEmpties(List<String> ids, List<String> texts) =>
    paragraphs(texts, ids: ids);

void main() {
  _lineNavigation();
  _lineNavigationContext();
  _lineNavigationMulticolumn();
  _emptyPageClamp();
}

// ---------------------------------------------------------------------------
// line-navigation.test.ts
// ---------------------------------------------------------------------------

void _lineNavigation() {
  group('line-navigation.test.ts › moveToLine (new)', () {
    test('moves down from line 0 to line 1, preserving x', () {
      final state = softWrappingDocument();
      final layout = layoutPages(state, inlineSize: 800);
      final result = down(state, pos('p', 5), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, greaterThan(5));
      expect(result.targetX, 40);
    });

    test('moves up from line 1 to line 0', () {
      final state = softWrappingDocument();
      final layout = layoutPages(state, inlineSize: 800);
      final result = up(state, pos('p', 105), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, lessThan(105));
    });

    test(
        "ArrowUp landing on a soft-wrap line-END offset threads 'before' affinity so the caret renders on the PRIOR line (#500)",
        () {
      final state = softWrappingDocument();
      final layout = layoutPages(state, inlineSize: 800);
      final lines = getPagesLineIndex(layout).linesOf(bid('p'));
      expect(lines.length, greaterThanOrEqualTo(2));
      final line0 = lines[0];
      final line1 = lines[1];
      expect(line1.inlineOffsetStart, line0.inlineOffsetEnd);
      final result = up(state, pos('p', line1.inlineOffsetStart + 3), layout,
          targetX: 100000);
      expect(result, isNotNull);
      expect(result!.position.offset, line0.inlineOffsetEnd);
      expect(result.caretAffinity, 'before');
      final pixel = resolvePixelPosition(state, result.position, layout,
          shaper: mockShaper, caretAffinity: result.caretAffinity);
      expect(pixel, isNotNull);
      expect(pixel!.y, line0.absoluteY);
      expect(pixel.y, lessThan(line1.absoluteY));
    });

    test('moves down across a paragraph break', () {
      final state = paragraphs(['hello', 'world'], ids: ['p1', 'p2']);
      final layout = layoutPages(state);
      final result = down(state, pos('p1', 2), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p2'));
    });

    test(
        'ArrowDown into an empty paragraph lands at offset 0 of that paragraph',
        () {
      final state = withEmpties(['pA', 'pEmpty', 'pB'], ['A', '', 'B']);
      final layout = layoutPages(state);
      final result = down(state, pos('pA', 1), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('pEmpty'));
      expect(result.position.offset, 0);
    });

    test('ArrowUp into an empty paragraph lands at offset 0 of that paragraph',
        () {
      final state = withEmpties(['pA', 'pEmpty', 'pB'], ['A', '', 'B']);
      final layout = layoutPages(state);
      final result = up(state, pos('pB', 1), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('pEmpty'));
      expect(result.position.offset, 0);
    });

    test('multi-empty: ArrowUp steps through each empty paragraph in turn', () {
      final state = withEmpties(['pA', 'pE1', 'pE2', 'pB'], ['A', '', '', 'B']);
      final layout = layoutPages(state);
      final step1 = up(state, pos('pB', 1), layout);
      expect(step1, isNotNull);
      expect(step1!.position.blockId, bid('pE2'));
      expect(step1.position.offset, 0);

      final step2 = up(state, step1.position, layout, targetX: step1.targetX);
      expect(step2, isNotNull);
      expect(step2!.position.blockId, bid('pE1'));
      expect(step2.position.offset, 0);

      final step3 = up(state, step2.position, layout, targetX: step2.targetX);
      expect(step3, isNotNull);
      expect(step3!.position.blockId, bid('pA'));
    });

    test('at last line moving down returns end-of-doc (last block, max offset)',
        () {
      final state = singleParagraph('hello');
      final layout = layoutPages(state);
      final result = down(state, pos('p', 2), layout);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, 5);
    });
  });

  group('line-navigation.test.ts › moveToLineBoundary (new)', () {
    test('returns offset at line start (Home)', () {
      final state = softWrappingDocument();
      final layout = layoutPages(state, inlineSize: 800);
      final result = moveToLineBoundary(state, pos('p', 50), layout, 'start');
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, 0);
    });

    test(
        'Home/End on a wrapped MIDDLE line go to the VISUAL-line boundary, not the block boundary',
        () {
      final state = softWrappingDocument(30);
      final layout = layoutPages(state, inlineSize: 800);
      Position? homeOf(int o) =>
          moveToLineBoundary(state, pos('p', o), layout, 'start')?.position;
      Position? endOf(int o) =>
          moveToLineBoundary(state, pos('p', o), layout, 'end')?.position;

      final home150 = homeOf(150);
      final end150 = endOf(150);
      expect(home150, isNotNull);
      expect(end150, isNotNull);

      expect(home150!.offset, greaterThan(0));
      expect(home150.offset, lessThanOrEqualTo(150));
      expect(end150!.offset, lessThan(300));
      expect(end150.offset, greaterThanOrEqualTo(150));

      expect(homeOf(130)?.offset, home150.offset);
      expect(endOf(130)?.offset, end150.offset);

      expect(homeOf(40)?.offset, 0);
    });

    test('returns offset at line end (End)', () {
      final state = singleParagraph('hello');
      final layout = layoutPages(state);
      final result = moveToLineBoundary(state, pos('p', 2), layout, 'end');
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, 5);
    });

    test(
        "'end' returns the line's `inlineOffsetEnd` (a valid state-model boundary, never mid-surrogate)",
        () {
      final state = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([TextItem(text: '🌟'), TextItem(text: 'b')])),
      ]);
      final layout = layoutPages(state, inlineSize: 8);
      final result = moveToLineBoundary(state, pos('p', 0), layout, 'end');
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p'));
      expect(result.position.offset, isNot(1));
      expect({0, 2, 3}.contains(result.position.offset), isTrue);
    });
  });

  _verticalLineNavigation();
}

// ---------------------------------------------------------------------------
// line-navigation.test.ts › P3.6 — vertical-mode line navigation (ArrowUp/Down
// on the BLOCK axis, goal coord preserved on the INLINE axis)
// ---------------------------------------------------------------------------
//
// "aa bb cc" on a 20px-inline page (PrintPageSize width = inline size,
// height = block size), page block-size 1000:
//   vertical-rl: line0 absX=984, line1 absX=968, line2 absX=952 (absY=0 each).
//   vertical-lr: line0 absX=0,  line1 absX=16,  line2 absX=32  (absY=0 each).

const _vPageConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(20, 1000),
  margins: PrintPageMargins(top: 0, bottom: 0, left: 0, right: 0),
  pageGap: 20,
);

State _vDoc(String wm) => buildDoc([
      B('doc', 'document', attrs: {'writingMode': wm}),
      B('p', 'paragraph',
          parent: 'doc', attrs: {'writingMode': wm}, inline: txt('aa bb cc')),
    ]);

List<AbsoluteLineBox> _vLines(List<PageBox> layout) =>
    getPagesLineIndex(layout).linesOf(bid('p'));

void _verticalLineNavigation() {
  group('line-navigation.test.ts › P3.6 vertical line-navigation — vertical-rl',
      () {
    final document = _vDoc('vertical-rl');
    final layout = layoutPages(document, config: _vPageConfig);
    final lines = _vLines(layout);

    test('layout sanity: three lines, descending physical X, absY=0', () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, greaterThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, greaterThan(lines[2].absoluteX));
      expect(lines[0].absoluteY, 0);
    });

    test('ArrowDown preserves the inline column (line0 → line1 → line2)', () {
      final step1 = down(document, pos('p', 1), layout)!;
      expect(step1.position.blockId, bid('p'));
      expect(step1.position.offset, 4);
      expect(step1.targetX, 8);
      final step2 =
          down(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.blockId, bid('p'));
      expect(step2.position.offset, 7);
      expect(step2.targetX, 8);
    });

    test('ArrowUp preserves the inline column (line2 → line1 → line0)', () {
      final step1 = up(document, pos('p', 7), layout)!;
      expect(step1.position.offset, 4);
      expect(step1.targetX, 8);
      final step2 =
          up(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.offset, 1);
      expect(step2.targetX, 8);
    });
  });

  group('line-navigation.test.ts › P3.6 vertical line-navigation — vertical-lr',
      () {
    final document = _vDoc('vertical-lr');
    final layout = layoutPages(document, config: _vPageConfig);
    final lines = _vLines(layout);

    test('layout sanity: three lines, ascending physical X, absY=0', () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, lessThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, lessThan(lines[2].absoluteX));
      expect(lines[0].absoluteY, 0);
    });

    test(
        'ArrowDown preserves the inline column (block axis ascending physical-X)',
        () {
      final step1 = down(document, pos('p', 1), layout)!;
      expect(step1.position.offset, 4);
      expect(step1.targetX, 8);
      final step2 =
          down(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.offset, 7);
    });

    test('ArrowUp preserves the inline column', () {
      final step1 = up(document, pos('p', 7), layout)!;
      expect(step1.position.offset, 4);
      final step2 =
          up(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.offset, 1);
    });
  });

  group(
      'line-navigation.test.ts › P3.6 vertical line-navigation — goal-coord memory across a short line',
      () {
    State goalDocument(String wm) => buildDoc([
          B('doc', 'document', attrs: {'writingMode': wm}),
          B('p1', 'paragraph',
              parent: 'doc', attrs: {'writingMode': wm}, inline: txt('aaaa')),
          B('p2', 'paragraph',
              parent: 'doc', attrs: {'writingMode': wm}, inline: txt('b')),
          B('p3', 'paragraph',
              parent: 'doc', attrs: {'writingMode': wm}, inline: txt('cccc')),
        ]);
    const goalConfig = PrintLayoutConfig(
      pageSize: PrintPageSize(100, 1000),
      margins: PrintPageMargins(top: 0, bottom: 0, left: 0, right: 0),
      pageGap: 20,
    );

    test(
        'vertical-rl: column C is restored on the second long line after clamping to the short line',
        () {
      final document = goalDocument('vertical-rl');
      final layout = layoutPages(document, config: goalConfig);
      final step1 = down(document, pos('p1', 3), layout)!;
      expect(step1.position.blockId, bid('p2'));
      expect(step1.position.offset, 1);
      expect(step1.targetX, 24);
      final step2 =
          down(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.blockId, bid('p3'));
      expect(step2.position.offset, 3);
      expect(step2.targetX, 24);
    });

    test(
        'vertical-lr: column C is restored symmetrically (ArrowUp through the short line)',
        () {
      final document = goalDocument('vertical-lr');
      final layout = layoutPages(document, config: goalConfig);
      final step1 = up(document, pos('p3', 3), layout)!;
      expect(step1.position.blockId, bid('p2'));
      expect(step1.position.offset, 1);
      expect(step1.targetX, 24);
      final step2 =
          up(document, step1.position, layout, targetX: step1.targetX)!;
      expect(step2.position.blockId, bid('p1'));
      expect(step2.position.offset, 3);
    });
  });

  group(
      'line-navigation.test.ts › P3.6 vertical line-navigation — document edges',
      () {
    test('vertical-rl: ArrowUp at the top line returns start-of-document', () {
      final document = _vDoc('vertical-rl');
      final layout = layoutPages(document, config: _vPageConfig);
      final r = up(document, pos('p', 1), layout)!;
      expect(r.position.blockId, bid('p'));
      expect(r.position.offset, 0);
    });

    test('vertical-lr: ArrowDown at the bottom line returns end-of-document',
        () {
      final document = _vDoc('vertical-lr');
      final layout = layoutPages(document, config: _vPageConfig);
      final r = down(document, pos('p', 7), layout)!;
      expect(r.position.blockId, bid('p'));
      expect(r.position.offset, 8);
    });
  });
}

// ---------------------------------------------------------------------------
// line-navigation-context.test.ts
// ---------------------------------------------------------------------------

const _ctxConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(320, 400),
  margins: PrintPageMargins(top: 60, bottom: 60, left: 0, right: 0),
  pageGap: 24,
);

/// Body paragraphs `bp0..` plus a header CONTAINER body (`hdr-root` holding
/// `hdr-p1`/`hdr-p2`) and optionally a footer (`ftr-root` › `ftr-p1`),
/// wired through the document's `headerBlockId`/`footerBlockId` attrs.
State _slotDoc(List<String> body, List<String> header,
        [List<String>? footer]) =>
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

/// TS `virtual` (page-by-page source) for a slot document. Dart's
/// [VirtualLayoutTree] does not materialize header/footer slots, so the
/// LayoutDriver pages are served through a [PageListSource].
CursorPageSource _virtualOf(State state) =>
    PageListSource(layoutPages(state, config: _ctxConfig));

void _lineNavigationContext() {
  group(
      'line-navigation-context.test.ts › #327 — line-navigation does NOT cross body↔header/footer (virtual tree)',
      () {
    test(
        'precondition: the header slot exists and its lines have a context distinct from the body',
        () {
      final state = _slotDoc(['body line one', 'body line two'], ['header']);
      final virtual = _virtualOf(state);
      expect(virtual.getPage(0).headerSlot, isNotNull);
      expect(selectionContextOf(state, bid('hdr-p1')), bid('hdr-root'));
      expect(selectionContextOf(state, bid('bp0')), state.rootId);
      expect(selectionContextOf(state, bid('hdr-p1')), isNot(state.rootId));
    });

    test(
        'ArrowUp from the body\'s FIRST line is a no-op (does NOT enter the header)',
        () {
      final state = _slotDoc(['body line one', 'body line two'], ['header']);
      final result = up(state, pos('bp0', 2), _virtualOf(state));
      if (result != null) {
        expect(
            selectionContextOf(state, result.position.blockId), state.rootId);
        expect(result.position.blockId, isNot(bid('hdr-p1')));
      }
    });

    test(
        'ArrowDown from the body\'s LAST line is a no-op (does NOT enter the footer)',
        () {
      final state =
          _slotDoc(['body line one', 'body line two'], ['header'], ['footer']);
      final result = down(state, pos('bp1', 2), _virtualOf(state));
      if (result != null) {
        expect(
            selectionContextOf(state, result.position.blockId), state.rootId);
        expect(result.position.blockId, isNot(bid('ftr-p1')));
      }
    });

    test(
        'ArrowDown WITHIN a 2-line header moves to the 2nd header line (same-context nav works)',
        () {
      final state = _slotDoc(['body'], ['header one', 'header two']);
      final result = down(state, pos('hdr-p1', 2), _virtualOf(state));
      expect(result, isNotNull);
      expect(
          selectionContextOf(state, result!.position.blockId), bid('hdr-root'));
      expect(result.position.blockId, bid('hdr-p2'));
    });

    test(
        'ArrowUp from the header\'s FIRST line is a no-op (does NOT exit to body)',
        () {
      final state = _slotDoc(
          ['body line one', 'body line two'], ['header one', 'header two']);
      final result = up(state, pos('hdr-p1', 2), _virtualOf(state));
      expect(result, isNull);
    });

    test('body-internal ArrowDown still moves between body lines', () {
      final state = _slotDoc(['body line one', 'body line two'], ['header']);
      final result = down(state, pos('bp0', 2), _virtualOf(state));
      expect(result, isNotNull);
      expect(selectionContextOf(state, result!.position.blockId), state.rootId);
      expect(result.position.blockId, bid('bp1'));
    });
  });

  group(
      'line-navigation-context.test.ts › #327 — line-navigation context isolation (positioned tree)',
      () {
    test(
        'ArrowUp from the body\'s first line does NOT enter the header (positioned path)',
        () {
      final state = _slotDoc(['body line one', 'body line two'], ['header']);
      final positioned = layoutPages(state, config: _ctxConfig);
      final idx = getPagesLineIndex(positioned);
      final hdr = idx.linesOf(bid('hdr-p1'));
      final body0 = idx.linesOf(bid('bp0'));
      expect(hdr.length, 1);
      expect(body0.length, 1);
      expect(hdr[0].absoluteY, lessThan(body0[0].absoluteY));

      final result = up(state, pos('bp0', 2), positioned);
      if (result != null) {
        expect(
            selectionContextOf(state, result.position.blockId), state.rootId);
        expect(result.position.blockId, isNot(bid('hdr-p1')));
      }
    });

    test(
        'ArrowDown WITHIN a 2-line header moves to the 2nd header line (positioned path)',
        () {
      final state = _slotDoc(['body'], ['header one', 'header two']);
      final positioned = layoutPages(state, config: _ctxConfig);
      final result = down(state, pos('hdr-p1', 2), positioned);
      expect(result, isNotNull);
      expect(
          selectionContextOf(state, result!.position.blockId), bid('hdr-root'));
      expect(result.position.blockId, bid('hdr-p2'));
    });
  });
}

// ---------------------------------------------------------------------------
// line-navigation-multicolumn.test.ts
// ---------------------------------------------------------------------------

class _Multicol {
  final State state;
  final List<PageBox> layout;
  final List<AbsoluteLineBox> col0Lines;
  final List<AbsoluteLineBox> col1Lines;

  _Multicol(this.state, this.layout, this.col0Lines, this.col1Lines);

  Set<BlockId> get col0Set => {for (final l in col0Lines) l.ownerBlockId};
  Set<BlockId> get col1Set => {for (final l in col1Lines) l.ownerBlockId};
}

/// Paragraphs `p0..` laid out as a 2-column (gap 40) 600×64 zero-margin
/// page sequence (TS `buildMulticolumnDoc`), lines partitioned into columns
/// geometrically by absoluteX within each column track.
_Multicol _buildMulticolumn(List<String> texts) {
  final state = paragraphs(texts);
  final tree = VirtualLayoutTree(
    state: state,
    driver: driverFor(pageConfig(width: 600, height: 64, pageGap: 20)),
    defaultColumns: const ColumnConfig(columnCount: 2, columnGap: 40),
  );
  final layout = [for (var i = 0; i < tree.pageCount; i++) tree.getPage(i)];
  final page0 = layout.first;
  final body = page0.children.first;
  if (body is! MultiColumnBox) {
    throw StateError('expected a MultiColumnBox body, got ${body.type}');
  }
  final col0 = body.columns[0];
  final col1 = body.columns[1];
  final ox = page0.x + body.x;
  bool inColumn(AbsoluteLineBox l, BlockBox col) =>
      l.pageIndex == 0 &&
      l.absoluteX >= ox + col.x &&
      l.absoluteX < ox + col.x + col.width;
  final all = getPagesLineIndex(layout).all;
  return _Multicol(state, layout, [
    for (final l in all)
      if (inColumn(l, col0)) l
  ], [
    for (final l in all)
      if (inColumn(l, col1)) l
  ]);
}

void _lineNavigationMulticolumn() {
  group(
      'line-navigation-multicolumn.test.ts › line-navigation — multi-column column-aware ArrowUp/Down (slice 3b)',
      () {
    final texts = [for (var i = 0; i < 8; i++) 'para$i'];

    test(
        'the fixture splits content into two columns with distinct blocks (precondition)',
        () {
      final g = _buildMulticolumn(texts);
      expect(g.col0Set.length, greaterThan(0));
      expect(g.col1Set.length, greaterThan(0));
      for (final b in g.col0Set) {
        expect(g.col1Set.contains(b), isFalse);
      }
    });

    test(
        'ArrowDown from the LAST line of column 0 crosses into a column-1 block (not back into column 0, not the next page)',
        () {
      final g = _buildMulticolumn(texts);
      final lastCol0 = g.col0Lines.last;
      final caret = Position(
          blockId: lastCol0.ownerBlockId, offset: lastCol0.inlineOffsetStart);
      final result =
          down(g.state, caret, g.layout, targetX: lastCol0.absoluteX + 1);
      expect(result, isNotNull);
      expect(g.col1Set.contains(result!.position.blockId), isTrue);
      expect(g.col0Set.contains(result.position.blockId), isFalse);
    });

    test(
        'ArrowUp from the FIRST line of column 1 crosses into a column-0 block',
        () {
      final g = _buildMulticolumn(texts);
      final firstCol1 = g.col1Lines.first;
      final caret = Position(
          blockId: firstCol1.ownerBlockId, offset: firstCol1.inlineOffsetStart);
      final result =
          up(g.state, caret, g.layout, targetX: firstCol1.absoluteX + 1);
      expect(result, isNotNull);
      expect(g.col0Set.contains(result!.position.blockId), isTrue);
      expect(g.col1Set.contains(result.position.blockId), isFalse);
    });

    test(
        'ArrowDown WITHIN column 0 stays in column 0 (no single-column-style regression)',
        () {
      final g = _buildMulticolumn(texts);
      expect(g.col0Lines.length, greaterThanOrEqualTo(2));
      final firstCol0 = g.col0Lines.first;
      final caret = Position(
          blockId: firstCol0.ownerBlockId, offset: firstCol0.inlineOffsetStart);
      final result =
          down(g.state, caret, g.layout, targetX: firstCol0.absoluteX + 1);
      expect(result, isNotNull);
      expect(g.col0Set.contains(result!.position.blockId), isTrue);
      expect(result.position.blockId, g.col0Lines[1].ownerBlockId);
    });

    test(
        'Down across the boundary then Up returns to a column-0 block (original-targetX preservation)',
        () {
      final g = _buildMulticolumn(texts);
      final lastCol0 = g.col0Lines.last;
      final caret = Position(
          blockId: lastCol0.ownerBlockId, offset: lastCol0.inlineOffsetStart);
      final goalX = lastCol0.absoluteX + 1;
      final d = down(g.state, caret, g.layout, targetX: goalX);
      expect(d, isNotNull);
      expect(g.col1Set.contains(d!.position.blockId), isTrue);
      expect(d.targetX, goalX);

      final u = up(g.state, d.position, g.layout, targetX: d.targetX);
      expect(u, isNotNull);
      expect(g.col0Set.contains(u!.position.blockId), isTrue);
    });
  });

  group(
      'line-navigation-multicolumn.test.ts › line-navigation — multi-column WITHIN-BLOCK column boundary (same block id in both columns)',
      () {
    final tall = List.filled(40, 'word').join(' ');

    test(
        "precondition: one paragraph 'p0' spans BOTH columns (same block id in each)",
        () {
      final g = _buildMulticolumn([tall]);
      expect(g.col0Lines, isNotEmpty);
      expect(g.col1Lines, isNotEmpty);
      expect(g.col0Lines.every((l) => l.ownerBlockId == bid('p0')), isTrue);
      expect(g.col1Lines.every((l) => l.ownerBlockId == bid('p0')), isTrue);
    });

    test(
        'ArrowDown from the LAST line of column 0 lands on the FIRST line of column 1 (same block, next visual line, larger offset)',
        () {
      final g = _buildMulticolumn([tall]);
      final lastCol0 = g.col0Lines.last;
      final firstCol1 = g.col1Lines.first;
      final caret = Position(
          blockId: lastCol0.ownerBlockId, offset: lastCol0.inlineOffsetStart);
      final result =
          down(g.state, caret, g.layout, targetX: lastCol0.absoluteX + 1);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p0'));
      expect(result.position.offset,
          greaterThanOrEqualTo(firstCol1.inlineOffsetStart));
      expect(
          result.position.offset, lessThanOrEqualTo(firstCol1.inlineOffsetEnd));
      expect(result.position.offset, greaterThan(lastCol0.inlineOffsetEnd - 1));
    });

    test(
        'ArrowUp from the FIRST line of column 1 lands back in COLUMN 0 (same block) — FOUND BUG: caret stays in column 1',
        () {
      final g = _buildMulticolumn([tall]);
      final firstCol1 = g.col1Lines.first;
      final lastCol0 = g.col0Lines.last;
      final caret = Position(
          blockId: firstCol1.ownerBlockId, offset: firstCol1.inlineOffsetStart);
      final result =
          up(g.state, caret, g.layout, targetX: firstCol1.absoluteX + 1);
      expect(result, isNotNull);
      expect(result!.position.blockId, bid('p0'));
      expect(
          result.position.offset, lessThanOrEqualTo(lastCol0.inlineOffsetEnd));
      expect(result.position.offset,
          greaterThanOrEqualTo(lastCol0.inlineOffsetStart));
      expect(result.caretAffinity, 'before');
      final col1MinX =
          g.col1Lines.map((l) => l.absoluteX).reduce((a, b) => a < b ? a : b);
      final pixel = resolvePixelPosition(g.state, result.position, g.layout,
          shaper: mockShaper, caretAffinity: result.caretAffinity);
      expect(pixel, isNotNull);
      expect(pixel!.x, lessThan(col1MinX));
    });
  });
}

// ---------------------------------------------------------------------------
// line-nav-empty-page-clamp.test.ts
// ---------------------------------------------------------------------------

/// Wraps [inner] so `getPage(emptyPage)` returns a page with no children and
/// no slots (TS `withEmptiedPage`).
class _EmptiedPageSource implements CursorPageSource {
  final CursorPageSource inner;
  final int emptyPage;

  _EmptiedPageSource(this.inner, this.emptyPage);

  @override
  int get pageCount => inner.pageCount;

  @override
  PageBox getPage(int index) {
    final page = inner.getPage(index);
    if (index != emptyPage) return page;
    return PageBox(
      key: page.key,
      inlineOffset: page.inlineOffset,
      blockOffset: page.blockOffset,
      inlineSize: page.inlineSize,
      blockSize: page.blockSize,
      x: page.x,
      y: page.y,
      width: page.width,
      height: page.height,
      writingMode: page.writingMode,
      direction: page.direction,
      pageIndex: page.pageIndex,
      effectiveTopInset: page.effectiveTopInset,
      effectiveBottomInset: page.effectiveBottomInset,
    );
  }
}

void _emptyPageClamp() {
  const cfg = PrintLayoutConfig(
    pageSize: PrintPageSize(320, 120),
    margins: PrintPageMargins(top: 10, bottom: 10, left: 0, right: 0),
    pageGap: 24,
  );
  final texts = [for (var i = 0; i < 12; i++) 'para $i'];
  final ids = [for (var i = 0; i < 12; i++) 'bp$i'];

  ({State state, VirtualLayoutTree tree}) buildTwoPageDoc() {
    final state = paragraphs(texts, ids: ids);
    return (state: state, tree: virtualTree(state, config: cfg));
  }

  group(
      'line-nav-empty-page-clamp.test.ts › empty-adjacent-page guard clamps to a document boundary (per-page only)',
      () {
    test('precondition: the doc paginates to ≥ 2 pages', () {
      final d = buildTwoPageDoc();
      expect(d.tree.pageCount, greaterThanOrEqualTo(2));
    });

    test('ArrowDown into an empty NEXT page clamps to end-of-document', () {
      final d = buildTwoPageDoc();
      final plan = CursorPagePlan(VirtualTreePageSource(d.tree));
      final guarded = _EmptiedPageSource(VirtualTreePageSource(d.tree), 1);
      final page0LastBlock = ids.reversed
          .map(bid)
          .firstWhere((id) => plan.pageIndexOfBlock(id) == 0);
      final moved =
          down(d.state, Position(blockId: page0LastBlock, offset: 0), guarded);
      expect(moved, isNotNull);
      final lastLeaf =
          lastLeafBlock(d.state, getBlock(d.state, d.state.rootId)!);
      expect(moved?.position.blockId, lastLeaf.id);
    });

    test('ArrowUp into an empty PREVIOUS page clamps to start-of-document', () {
      final d = buildTwoPageDoc();
      final plan = CursorPagePlan(VirtualTreePageSource(d.tree));
      final guarded = _EmptiedPageSource(VirtualTreePageSource(d.tree), 0);
      final page1FirstBlock =
          ids.map(bid).firstWhere((id) => plan.pageIndexOfBlock(id) == 1);
      final moved =
          up(d.state, Position(blockId: page1FirstBlock, offset: 0), guarded);
      expect(moved, isNotNull);
      final firstLeaf =
          firstLeafBlock(d.state, getBlock(d.state, d.state.rootId)!);
      expect(moved?.position.blockId, firstLeaf.id);
      expect(moved?.position.offset, 0);
    });
  });
}
