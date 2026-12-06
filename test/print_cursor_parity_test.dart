// Parity port of the TS cursor suites
//   packages/print/src/cursor/line-flatten.test.ts
//   packages/print/src/cursor/block-line-collector.test.ts
//   packages/print/src/cursor/line-bidi.test.ts
//   packages/print/src/cursor/visual-motion.test.ts
//
// Layouts come from the real Dart pipeline (LayoutDriver + span IFC with the
// 8×16 mock shaper); boxes are hand-built only where the TS test hand-builds
// them. TS `layoutTree(root, W)` (non-paginated) is one tall zero-margin page.
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cursor/grapheme_utils.dart';
import 'package:taleweaver/src/core/print/cursor/block_line_collector.dart';
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_bidi.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/position_from_pixel.dart';
import 'package:taleweaver/src/core/print/cursor/visual_motion.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart' as css;
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Lines of the whole layout (TS `collectLineBoxes(root, 0, 0, out)`).
List<AbsoluteLineBox> collect(List<PageBox> pages) {
  final out = <AbsoluteLineBox>[];
  for (final page in pages) {
    collectLineBoxes(page, 0, 0, out);
  }
  return out;
}

/// The single body line of block "p" (TS `bodyLine`).
AbsoluteLineBox bodyLine(List<PageBox> pages) {
  final lines = getPagesLineIndex(pages).linesOf(bid('p'));
  expect(lines, isNotEmpty);
  return lines.first;
}

/// Single-paragraph doc `p` whose inline content is [items].
State paraItems(List<InlineItem> items, {Map<String, dynamic>? attrs}) =>
    buildDoc([
      const B('doc', 'document'),
      B('p', 'paragraph',
          parent: 'doc',
          inline: InlineContent(items),
          attrs: attrs ?? const {}),
    ]);

BidiGraphemeStepper stepperFor(String blockText) =>
    (offset, direction) => direction == 'forward'
        ? nextGraphemeBoundary(blockText, offset)
        : prevGraphemeBoundary(blockText, offset);

String fmt(MoveVisuallyResult r) =>
    r.isExit ? 'exit:${r.exit}' : '${r.offset}/${r.caretAffinity}';

TextRunBox _run(String key, double relX, double width, String text,
        {double height = 16}) =>
    TextRunBox(
      key: key,
      inlineOffset: relX,
      blockOffset: 0,
      inlineSize: width,
      blockSize: height,
      x: relX,
      y: 0,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      text: text,
      offsetLength: text.length,
      logicalOffsetStart: 0,
    );

LineBox _line(String key, double x, double y, double width,
        List<LayoutBox> runs, BlockId owner,
        {int offsetStart = 0}) =>
    LineBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: 16,
      x: x,
      y: y,
      width: width,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: runs,
      baseline: 16,
      ownerBlockId: owner,
      offsetStart: offsetStart,
    );

BlockBox _block(String key, double x, double y, double width, double height,
        List<LayoutBox> children) =>
    BlockBox(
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
      children: children,
    );

/// TS `layoutBlock(cascadePass(tree), 0, 0, makeRootContext(INITIAL, w))`:
/// the hand-built render tree cascaded and laid out by the Dart BFC.
BlockBox _layoutTree(ElementBox raw, double width) => layoutBlockTree(
      root: cascadePass(raw) as ElementBox,
      shaper: mockShaper,
      inlineSize: width,
      fallbackStyle: initialComputedStyle,
    );

List<AbsoluteLineBox> _collectBox(LayoutBox box) {
  final out = <AbsoluteLineBox>[];
  collectLineBoxes(box, 0, 0, out);
  return out;
}

const _block_ = Style(display: Display.block);
const _inline_ = Style(display: Display.inline);

/// `p` holding `outer ` + an inline-block `ib` (own BFC: block `ib-p`
/// holding `inner`) [+ ` after`].
ElementBox _outerWithInlineBlock({bool after = true}) =>
    createElementBox('doc', _block_, [
      createElementBox('p', _block_, [
        createTextBox('t1', _inline_, 'outer '),
        createElementBox(
            'ib',
            const Style(
                display: Display.inlineBlock, inlineSize: 60, blockSize: 32),
            [
              createElementBox('ib-p', _block_,
                  [createTextBox('ib-t', const Style(), 'inner')]),
            ]),
        if (after) createTextBox('t2', _inline_, ' after'),
      ]),
    ]);

void main() {
  // =========================================================================
  // line-flatten.test.ts
  // =========================================================================
  group('line-flatten — collectLineBoxes', () {
    test("collects a single block's lines with absolute coordinates", () {
      final pages =
          layoutPages(singleParagraph('hello world'), inlineSize: 500);
      final out = collect(pages);
      expect(out.length, 1);
      expect(out[0].line.type, 'line');
      expect(out[0].line.ownerBlockId, bid('p'));
      expect(out[0].pageIndex, 0);
      expect(out[0].absoluteX, greaterThanOrEqualTo(0));
      expect(out[0].absoluteY, greaterThanOrEqualTo(0));
    });

    test('collects lines from multiple sibling blocks in document order', () {
      final pages = layoutPages(
          paragraphs(['first paragraph', 'second paragraph', 'third paragraph'],
              ids: ['p1', 'p2', 'p3']),
          inlineSize: 500);
      final out = collect(pages);
      expect(out.length, 3);
      expect(out[0].line.ownerBlockId, bid('p1'));
      expect(out[1].line.ownerBlockId, bid('p2'));
      expect(out[2].line.ownerBlockId, bid('p3'));
      expect(out[1].absoluteY, greaterThan(out[0].absoluteY));
      expect(out[2].absoluteY, greaterThan(out[1].absoluteY));
    });

    test('collects lines from a wrapped paragraph (one entry per visual line)',
        () {
      final out = _collectBox(_layoutTree(
          createElementBox('doc', _block_, [
            createElementBox('p', _block_,
                [createTextBox('t', const Style(), 'a b c d e f g h i j')]),
          ]),
          30));
      expect(out.length, greaterThan(1));
      // All entries reference the same source block.
      final firstOwner = out[0].line.ownerBlockId;
      for (final e in out) {
        expect(e.line.ownerBlockId, firstOwner);
      }
      // Last entry is the block's boundary line; no other entry is.
      expect(out.last.line.isBlockBoundaryLine, isTrue);
      for (var i = 0; i < out.length - 1; i++) {
        expect(out[i].line.isBlockBoundaryLine, isFalse);
      }
    });

    test(
        'uses LineBox reference identity (two collections of the same tree '
        'return same line refs)', () {
      final pages = layoutPages(singleParagraph('hello'), inlineSize: 500);
      final out1 = collect(pages);
      final out2 = collect(pages);
      expect(out1.length, out2.length);
      for (var i = 0; i < out1.length; i++) {
        expect(identical(out2[i].line, out1[i].line), isTrue);
      }
    });

    test('multicolumn: emits lines in column order (col0 then col1)', () {
      const blockId = BlockId('b');
      BlockBox para(String key, double blockOffset) =>
          _block(key, 0, blockOffset, 240, 16, [
            _line(
                '$key-line', 0, 0, 240, [_run('$key-run', 0, 40, 'x')], blockId)
          ]);
      final col0 =
          _block('col0', 0, 0, 240, 400, [para('c0p0', 0), para('c0p1', 20)]);
      final col1 = _block('col1', 260, 0, 240, 400, [para('c1p0', 0)]);
      final mc = MultiColumnBox(
        key: 'mc',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 500,
        blockSize: 400,
        x: 0,
        y: 0,
        width: 500,
        height: 400,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        columns: [col0, col1],
      );
      final body = _block('body', 0, 0, 500, 400, [mc]);
      final out = <AbsoluteLineBox>[];
      collectLineBoxes(body, 0, 0, out);
      expect(out.map((e) => e.line.key).toList(),
          ['c0p0-line', 'c0p1-line', 'c1p0-line']);
      expect(out[0].absoluteX, 0);
      expect(out[1].absoluteX, 0);
      expect(out[2].absoluteX, 260);
      expect(out[2].absoluteX, greaterThan(out[0].absoluteX));
    });

    test(
        'handles paginated trees: pageIndex propagates to children, '
        'coordinates page-relative', () {
      final pages = layoutPages(
          paragraphs(['first', 'second', 'third'], ids: ['p1', 'p2', 'p3']),
          config: pageConfig(width: 500, height: 40));
      final out = collect(pages);
      expect(out.length, 3);
      expect(out.map((e) => e.pageIndex).toSet().length, greaterThan(1));
      for (final e in out) {
        expect(e.pageIndex, greaterThanOrEqualTo(0));
      }
      // Page-relative: every page's first line starts at the content top.
      for (final e in out) {
        expect(e.absoluteY, lessThan(40));
      }
    });

    test(
        'emits only LineBoxes — text-runs and markers are not in the output '
        '(even though within-line descent occurs for inline-block-nested lines)',
        () {
      final pages = layoutPages(singleParagraph('abc'), inlineSize: 500);
      final out = collect(pages);
      expect(out.length, 1);
      expect(out[0].line.type, 'line');
      expect(out[0].line.children, isNotEmpty);
    });

    test("collects lines from nested inline-blocks' own IFCs", () {
      // An inline-block with block children creates its own BlockBox / IFC;
      // lines inside the inline-block are collected too.
      final out = _collectBox(_layoutTree(_outerWithInlineBlock(), 500));
      expect(out.length, greaterThanOrEqualTo(2));
      final ownerIds = {for (final e in out) e.line.ownerBlockId};
      expect(ownerIds, contains(bid('p')));
      expect(ownerIds, contains(bid('ib-p')));
    });
  });

  group('line-flatten — collectLineBoxes descends absoluteChildren (slice 3)',
      () {
    // A relative root with one normal paragraph + one abs paragraph (offset
    // down so its line sits at a known y). The abs text is DIRECT inline
    // content so the IFC stamps `ownerBlockId == "pabs"`.
    BlockBox relativeRootWithAbs() => _layoutTree(
        createElementBox(
            'doc',
            const Style(
                display: Display.block, position: css.Position.relative),
            [
              createElementBox('pnorm', _block_,
                  [createTextBox('tn', const Style(), 'normal text')]),
              createElementBox(
                  'pabs',
                  const Style(
                    display: Display.block,
                    position: css.Position.absolute,
                    insetInlineStart: LengthValue(Length.px(30)),
                    insetBlockStart: LengthValue(Length.px(100)),
                  ),
                  [createTextBox('ta', const Style(), 'absolute text')]),
            ]),
        500);

    test(
        "the abs paragraph's line IS present in getLineIndex().all at its "
        'resolved abs coords', () {
      final all = getLineIndex(relativeRootWithAbs()).all;
      final absLine =
          all.where((al) => al.line.ownerBlockId == bid('pabs')).firstOrNull;
      expect(absLine, isNotNull, reason: 'abs line missing from LineIndex');
      expect(absLine!.absoluteX, 30);
      expect(absLine.absoluteY, 100);
    });

    test(
        'a click inside the abs paragraph resolves to the correct caret offset '
        '(reachability)', () {
      final root = relativeRootWithAbs();
      final state = buildDoc([
        const B('doc', 'document'),
        B('pnorm', 'paragraph', parent: 'doc', inline: txt('normal text')),
        B('pabs', 'paragraph', parent: 'doc', inline: txt('absolute text')),
      ]);
      // x = 30 (line start) + 3*8 + 1 = 55 → the 4th glyph cell → offset 3.
      final hit =
          resolvePositionFromPixel(state, root, 55, 108, shaper: mockShaper);
      expect(hit, isNotNull,
          reason: 'hit-test returned null inside abs paragraph');
      expect(hit!.position.blockId, bid('pabs'));
      expect(hit.position.offset, 3);
    });
  });

  group('line-flatten — getLineIndex (L-PERF-D)', () {
    PageBox buildLayoutTree() =>
        layoutPages(paragraphs(['hello', 'world'], ids: ['p1', 'p2']),
                inlineSize: 500)
            .single;

    test('byBlock returns the lines owned by the given BlockId', () {
      final index = getLineIndex(buildLayoutTree());
      final p1 = index.byBlock[bid('p1')];
      final p2 = index.byBlock[bid('p2')];
      expect(p1?.length, greaterThan(0));
      expect(p2?.length, greaterThan(0));
      expect(p1!.every((al) => al.line.ownerBlockId == bid('p1')), isTrue);
      expect(p2!.every((al) => al.line.ownerBlockId == bid('p2')), isTrue);
    });

    test('all is the same flat list collectLineBoxes would produce', () {
      final root = buildLayoutTree();
      final indexAll = getLineIndex(root).all;
      final direct = <AbsoluteLineBox>[];
      collectLineBoxes(root, 0, 0, direct);
      expect(indexAll.length, direct.length);
      for (var i = 0; i < direct.length; i++) {
        expect(identical(indexAll[i].line, direct[i].line), isTrue);
      }
    });

    test(
        'returns the SAME index instance for repeated calls on the same root '
        '(WeakMap cache)', () {
      final root = buildLayoutTree();
      final a = getLineIndex(root);
      final b = getLineIndex(root);
      expect(identical(a, b), isTrue);
      expect(identical(a.all, b.all), isTrue);
      expect(identical(a.byBlock, b.byBlock), isTrue);
    });

    test(
        'byBlock.get for an unknown BlockId returns undefined (caller falls '
        'back to [])', () {
      final index = getLineIndex(buildLayoutTree());
      expect(index.byBlock[bid('nope')], isNull);
      expect(index.linesOf(bid('nope')), isEmpty);
    });

    test(
        'returns a DIFFERENT index instance for a different root (cache miss '
        'across layout cycles)', () {
      final root1 = buildLayoutTree();
      final root2 = buildLayoutTree();
      expect(identical(root1, root2), isFalse);
      expect(identical(getLineIndex(root1), getLineIndex(root2)), isFalse);
    });

    test(
        'byBlock partitions outer-block and inline-block-internal lines into '
        'separate buckets', () {
      final index =
          getLineIndex(_layoutTree(_outerWithInlineBlock(after: false), 500));
      // Every line in every bucket is owned by that bucket's key.
      for (final entry in index.byBlock.entries) {
        for (final al in entry.value) {
          expect(al.line.ownerBlockId, entry.key);
        }
      }
      expect(index.byBlock.keys, contains(bid('p')));
      expect(index.byBlock.keys, contains(bid('ib-p')));
    });
  });

  group('line-flatten — findLineForPosition', () {
    List<AbsoluteLineBox> singleLineFixture() =>
        collect(layoutPages(singleParagraph('hello'), inlineSize: 500));

    List<AbsoluteLineBox> multiLineFixture() => collect(
        layoutPages(singleParagraph('a b c d e f g h i j'), inlineSize: 30));

    test('returns index of line containing position in a single-line block',
        () {
      final lines = singleLineFixture();
      final owner = lines[0].line.ownerBlockId!;
      expect(
          findLineForPosition(lines, Position(blockId: owner, offset: 2)), 0);
    });

    test('returns -1 for an unknown blockId', () {
      final lines = singleLineFixture();
      expect(
          findLineForPosition(
              lines, Position(blockId: bid('not-a-block'), offset: 0)),
          -1);
    });

    test('returns the last same-block candidate for offset past block end', () {
      final lines = multiLineFixture();
      expect(lines.length, greaterThan(1));
      final owner = lines[0].line.ownerBlockId!;
      expect(findLineForPosition(lines, Position(blockId: owner, offset: 9999)),
          lines.length - 1);
    });

    test('at soft-wrap boundary, prefers the next same-block line', () {
      final lines = multiLineFixture();
      expect(lines.length, greaterThanOrEqualTo(2));
      final owner = lines[0].line.ownerBlockId!;
      final line0End = lines[0].line.inlineOffsetEnd;
      expect(
          findLineForPosition(
              lines, Position(blockId: owner, offset: line0End)),
          1);
    });

    test(
        'with inline-block-interleaved lines, walks past foreign lines to find '
        'later same-block lines', () {
      // The outer paragraph wraps; the inline-block's nested IFC lines are
      // interleaved in the collected output. A position past the end must
      // still resolve to the LAST outer line.
      final lines = _collectBox(_layoutTree(
          createElementBox('doc', _block_, [
            createElementBox('p', _block_, [
              createTextBox('t1', _inline_, 'a '),
              createElementBox(
                  'ib',
                  const Style(
                      display: Display.inlineBlock,
                      inlineSize: 20,
                      blockSize: 16),
                  [
                    createElementBox('ib-p', _block_,
                        [createTextBox('ib-t', const Style(), 'x')]),
                  ]),
              createTextBox('t2', _inline_, ' b c d e f g h i j k l m n o p'),
            ]),
          ]),
          40));
      final outer =
          lines.where((l) => l.line.ownerBlockId == bid('p')).toList();
      expect(outer.length, greaterThan(1));
      expect(lines.any((l) => l.line.ownerBlockId == bid('ib-p')), isTrue);
      final idx =
          findLineForPosition(lines, Position(blockId: bid('p'), offset: 9999));
      expect(identical(lines[idx].line, outer.last.line), isTrue);
    });
  });

  group(
      'line-flatten — collectLineLeaves offsetContribution = state span '
      '(collapsed whitespace)', () {
    test(
        "text-run leaf offsetContribution equals the run's offsetLength, not "
        'rendered text.length', () {
      // "idoajs  dsajiodj" under white-space: normal: the double space
      // collapses to ONE rendered space that owns both source chars. TS
      // emits one leaf per wrap unit ("idoajs " = 7 rendered / 8 owned);
      // the Dart IFC merges same-style atoms into one run, so the single
      // leaf renders 15 chars and owns all 16 — the same invariant.
      final lines = _collectBox(_layoutTree(
          createElementBox('doc', _block_, [
            createElementBox('p', _block_,
                [createTextBox('t', const Style(), 'idoajs  dsajiodj')]),
          ]),
          800));
      expect(lines.length, 1);
      final leaves = collectLineLeaves(
          lines[0].line, lines[0].absoluteX, lines[0].absoluteY);
      final textLeaves =
          leaves.where((l) => l.kind == LineLeafKind.textRun).toList();
      final run = textLeaves.firstWhere((l) => l.box.text.contains('idoajs'));
      final box = run.box;
      expect(box.text, 'idoajs dsajiodj');
      expect(box.text.length, 15);
      expect(box.offsetLength, 16);
      expect(run.offsetContribution, 16);
      // Sum of contributions equals the line's state span.
      final total = leaves.fold<int>(0, (s, l) => s + l.offsetContribution);
      expect(total,
          lines[0].line.inlineOffsetEnd - lines[0].line.inlineOffsetStart);
      expect(total, 'idoajs  dsajiodj'.length);
    });
  });

  group("line-flatten — collectLineLeaves no double-count of the line's own x",
      () {
    LineBox buildLine(double lineX,
        List<({String key, double relX, double width, String text})> children) {
      final runs = [
        for (final c in children) _run(c.key, c.relX, c.width, c.text),
      ];
      return _line('line', lineX, 0, 200 - lineX, runs, const BlockId('owner'));
    }

    final twoRuns = [
      (key: 'a', relX: 0.0, width: 40.0, text: 'abcde'),
      (key: 'b', relX: 40.0, width: 40.0, text: 'fghij'),
    ];

    test(
        'nonzero line.x: leaves resolve to lineAbsX + childRelX, NOT lineAbsX + '
        'line.x + childRelX', () {
      final line = buildLine(50, twoRuns);
      expect(line.x, 50);
      final leaves = collectLineLeaves(line, 50, 0);
      expect(leaves, hasLength(2));
      expect(leaves[0].absoluteX, 50);
      expect(leaves[1].absoluteX, 90);
    });

    test(
        'line.x === 0 (start-aligned): leaves resolve to the passed lineAbsX '
        '(no-regression guard)', () {
      final line = buildLine(0, twoRuns);
      expect(line.x, 0);
      final leaves = collectLineLeaves(line, 0, 0);
      expect(leaves, hasLength(2));
      expect(leaves[0].absoluteX, 0);
      expect(leaves[1].absoluteX, 40);
    });

    test(
        'nonzero line.x with a nonzero block origin: leaves track lineAbsX '
        '(not lineAbsX + line.x)', () {
      final line = buildLine(30, twoRuns);
      expect(line.x, 30);
      final leaves = collectLineLeaves(line, 130, 0);
      expect(leaves[0].absoluteX, 130);
      expect(leaves[1].absoluteX, 170);
    });
  });

  // =========================================================================
  // block-line-collector.test.ts
  // =========================================================================
  group('block-line-collector — collectBlockLinesAcrossPages', () {
    const spanningId = BlockId('spanning-p');
    // TS `buildSpanningTree`: 5 lines per 80px page, 600 wide, zero margins,
    // gap 20; one `white-space: pre` paragraph of "x\n" * (pages*5) lines.
    PrintLayoutConfig spanningConfig() =>
        pageConfig(width: 600, height: 80, pageGap: 20);
    State spanningDoc(int pages) => buildDoc([
          const B('root', 'document'),
          B('spanning-p', 'paragraph',
              parent: 'root',
              attrs: const {'whiteSpace': 'pre', 'marginBlockEnd': 0},
              inline: txt(List.filled(pages * 5, 'x').join('\n'))),
        ]);
    CursorPageSource spanningTree(int pages) => VirtualTreePageSource(
        virtualTree(spanningDoc(pages), config: spanningConfig()));

    test("concatenates a spanning block's per-page fragments in page order",
        () {
      final tree = spanningTree(2);
      final span = CursorPagePlan(tree).pageSpanOfBlock(spanningId);
      expect(span, isNotNull);
      expect(span!.first, 0);
      expect(span.last, 1);
      final page0 = getLineIndex(tree.getPage(0)).byBlock[spanningId];
      final page1 = getLineIndex(tree.getPage(1)).byBlock[spanningId];
      expect(page0, isNotNull);
      expect(page1, isNotNull);
      expect(page0!.length, greaterThan(0));
      expect(page1!.length, greaterThan(0));
      final collected = collectBlockLinesAcrossPages(tree, spanningId, span);
      expect(collected, [...page0, ...page1]);
      for (var i = 1; i < collected.length; i++) {
        expect(collected[i].pageIndex,
            greaterThanOrEqualTo(collected[i - 1].pageIndex));
      }
    });

    test(
        "yields the same line count + offset sequence as paginateRoot's "
        'positioned tree', () {
      final tree = spanningTree(2);
      final span = CursorPagePlan(tree).pageSpanOfBlock(spanningId)!;
      final collected = collectBlockLinesAcrossPages(tree, spanningId, span);
      // Oracle: the same doc through the eager LayoutDriver pagination.
      final oracle = getPagesLineIndex(
              layoutPages(spanningDoc(2), config: spanningConfig()))
          .byBlock[spanningId];
      expect(oracle, isNotNull);
      expect(collected.length, oracle!.length);
      List<(int, int)> offsetsOf(List<AbsoluteLineBox> lines) => [
            for (final l in lines) (l.inlineOffsetStart, l.inlineOffsetEnd),
          ];
      expect(offsetsOf(collected), offsetsOf(oracle));
    });

    test("a non-spanning block returns exactly that page's byBlock lines", () {
      final tree = spanningTree(1);
      final span = CursorPagePlan(tree).pageSpanOfBlock(spanningId)!;
      expect(span.first, span.last);
      final collected = collectBlockLinesAcrossPages(tree, spanningId, span);
      final page0 =
          getLineIndex(tree.getPage(span.first)).byBlock[spanningId] ?? [];
      expect(collected, [...page0]);
      expect(collected.length, greaterThan(0));
    });

    test('a blockId absent from a page contributes nothing and does not throw',
        () {
      final tree = spanningTree(2);
      final collected = collectBlockLinesAcrossPages(
          tree, bid('no-such-block'), (first: 0, last: 1));
      expect(collected, isEmpty);
    });
  });

  // =========================================================================
  // line-bidi.test.ts
  // =========================================================================
  group('line-bidi — buildLineBidiView', () {
    test(
        'LTR-only line: single leaf, level 0, contiguous state span from '
        'inlineOffsetStart', () {
      final alb = bodyLine(layoutPages(singleParagraph('abc')));
      final view = buildLineBidiView(alb);
      expect(view.isEmpty, isFalse);
      expect(view.paragraphDirection, Direction.ltr);
      expect(view.logicalLeaves.length, 1);
      expect(view.visualLeaves.length, 1);
      final leaf = view.logicalLeaves[0];
      expect(leaf.level, 0);
      expect(leaf.logStart, alb.line.inlineOffsetStart);
      expect(leaf.logEnd, alb.line.inlineOffsetEnd);
    });

    test(
        'mixed Latin+Hebrew: logical order ascending sourceStart, contiguous '
        'spans, level parity per run', () {
      final alb = bodyLine(layoutPages(singleParagraph('abc אבג')));
      final view = buildLineBidiView(alb);
      expect(view.isEmpty, isFalse);
      expect(view.paragraphDirection, Direction.ltr);
      expect(view.logicalLeaves.length, greaterThanOrEqualTo(2));
      final ss = [
        for (final l in view.logicalLeaves) l.leaf.box.logicalOffsetStart!,
      ];
      for (var k = 1; k < ss.length; k++) {
        expect(ss[k], greaterThan(ss[k - 1]));
      }
      expect(view.logicalLeaves.first.logStart, alb.line.inlineOffsetStart);
      for (var k = 1; k < view.logicalLeaves.length; k++) {
        expect(
            view.logicalLeaves[k].logStart, view.logicalLeaves[k - 1].logEnd);
      }
      expect(view.logicalLeaves.last.logEnd, alb.line.inlineOffsetEnd);
      final latin = view.logicalLeaves.firstWhere((l) =>
          l.leaf.kind == LineLeafKind.textRun && l.leaf.box.text.contains('a'));
      final hebrew = view.logicalLeaves.firstWhere((l) =>
          l.leaf.kind == LineLeafKind.textRun && l.leaf.box.text.contains('א'));
      expect(latin.level % 2, 0);
      expect(hebrew.level % 2, 1);
    });

    test(
        'visualLeaves and logicalLeaves reference the SAME BidiViewLeaf objects',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc אבג'))));
      for (final lv in view.logicalLeaves) {
        expect(view.visualLeaves.any((v) => identical(v, lv)), isTrue);
      }
      expect(view.visualLeaves.length, view.logicalLeaves.length);
    });

    test(
        'uniform Hebrew (RTL run in LTR paragraph): single leaf, odd level, '
        'contiguous span', () {
      final alb = bodyLine(layoutPages(singleParagraph('אבג')));
      final view = buildLineBidiView(alb);
      expect(view.isEmpty, isFalse);
      expect(view.logicalLeaves.length, 1);
      expect(view.logicalLeaves[0].level % 2, 1);
      expect(view.logicalLeaves[0].logStart, alb.line.inlineOffsetStart);
      expect(view.logicalLeaves[0].logEnd, alb.line.inlineOffsetEnd);
    });

    test('empty line (strut only): isEmpty true, no leaves', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph(''))));
      expect(view.isEmpty, isTrue);
      expect(view.logicalLeaves, isEmpty);
      expect(view.visualLeaves, isEmpty);
    });

    test(
        'text-transform: uppercase ß→SS MIXED with Hebrew: logical order by '
        'SOURCE, span = STATE length (C-1 regression)', () {
      // "aß אב" uppercase: "ß" expands to "SS" in the DISPLAY string, but the
      // leaf's STATE span must equal its SOURCE length. (Dart has no
      // paragraph-level textTransform attr, so the transform rides the text
      // item's mark attr — same cascaded style.)
      final alb = bodyLine(layoutPages(paraItems([
        const TextItem(text: 'aß אב', attrs: {'textTransform': 'uppercase'}),
      ])));
      final view = buildLineBidiView(alb);
      expect(view.isEmpty, isFalse);
      // Logical order ascending sourceStart.
      final ss = [
        for (final l in view.logicalLeaves) l.leaf.box.logicalOffsetStart!,
      ];
      for (var k = 1; k < ss.length; k++) {
        expect(ss[k], greaterThan(ss[k - 1]));
      }
      // Contiguous, covering the full STATE range.
      expect(view.logicalLeaves.first.logStart, alb.line.inlineOffsetStart);
      for (var k = 1; k < view.logicalLeaves.length; k++) {
        expect(
            view.logicalLeaves[k].logStart, view.logicalLeaves[k - 1].logEnd);
      }
      expect(view.logicalLeaves.last.logEnd, alb.line.inlineOffsetEnd);
      // The Latin leaf holding the ß renders "ASS" but owns the SOURCE span.
      // TS splits per wrap unit ("aß" → span 2); the Dart IFC merges the
      // same-style, same-level trailing space into the leaf ("ASS " → span
      // 3 = "aß "), so the state span is 3, NOT the display length 4.
      final latin = view.logicalLeaves.firstWhere((l) =>
          l.leaf.kind == LineLeafKind.textRun &&
          RegExp('[A-Za-zß]').hasMatch(l.leaf.box.text));
      final box = latin.leaf.box;
      expect(box.text, 'ASS ');
      expect(latin.logEnd - latin.logStart, 3);
      expect(box.sourceDisplayLengths, [1, 2, 1]);
      expect(box.sourceDisplayLengths!.length, box.offsetLength);
    });

    test('hyphenated line: synthetic hyphen run excluded from leaves', () {
      final state = buildDoc([
        const B('doc', 'document'),
        B('p', 'paragraph',
            parent: 'doc',
            attrs: const {'hyphens': 'auto', 'lang': 'en'},
            inline: txt('hyphenation')),
      ]);
      final lines = getPagesLineIndex(layoutPages(state, inlineSize: 40))
          .linesOf(bid('p'));
      expect(lines, isNotEmpty);
      for (final alb in lines) {
        final view = buildLineBidiView(alb);
        for (final lv in view.logicalLeaves) {
          final synthetic = lv.leaf.kind == LineLeafKind.textRun &&
              lv.leaf.box.offsetLength == 0 &&
              lv.leaf.box.logicalOffsetStart == null;
          expect(synthetic, isFalse);
        }
      }
    });
  });

  group('line-bidi — findLeafOwner', () {
    List<BidiViewLeaf> mixedLeaves() {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc אבג'))));
      expect(view.logicalLeaves.length, greaterThanOrEqualTo(2));
      return view.logicalLeaves;
    }

    test("'before' at an interior leaf boundary returns the leaf ENDING there",
        () {
      final leaves = mixedLeaves();
      final ending = leaves[0];
      final next = leaves[1];
      final boundary = ending.logEnd;
      expect(boundary, next.logStart);
      expect(
          identical(findLeafOwner(leaves, boundary, 'before'), ending), isTrue);
    });

    test(
        "'after' (and undefined) at the same boundary returns the leaf "
        'STARTING there', () {
      final leaves = mixedLeaves();
      final next = leaves[1];
      final boundary = leaves[0].logEnd;
      expect(identical(findLeafOwner(leaves, boundary, 'after'), next), isTrue);
      expect(identical(findLeafOwner(leaves, boundary), next), isTrue);
    });

    test(
        'an interior (non-boundary) offset returns the single owning leaf '
        'unambiguously', () {
      final leaves = mixedLeaves();
      final first = leaves[0];
      expect(first.logEnd - first.logStart, greaterThan(1));
      final interior = first.logStart + 1;
      expect(
          identical(findLeafOwner(leaves, interior, 'before'), first), isTrue);
      expect(
          identical(findLeafOwner(leaves, interior, 'after'), first), isTrue);
      expect(identical(findLeafOwner(leaves, interior), first), isTrue);
    });

    test(
        'at the very last offset (no next leaf) returns the last leaf '
        'regardless of affinity', () {
      final leaves = mixedLeaves();
      final last = leaves.last;
      expect(identical(findLeafOwner(leaves, last.logEnd, 'before'), last),
          isTrue);
      expect(
          identical(findLeafOwner(leaves, last.logEnd, 'after'), last), isTrue);
      expect(identical(findLeafOwner(leaves, last.logEnd), last), isTrue);
    });
  });

  group('line-bidi — inlineCoordForOffset', () {
    LineBidiView fixture() =>
        buildLineBidiView(bodyLine(layoutPages(singleParagraph('ab זאב cd'))));

    test("offset 3 'after' resolves to the Hebrew run's right visual edge (48)",
        () {
      expect(inlineCoordForOffset(fixture(), 3, 'after'), 48);
    });

    test("offset 3 'before' resolves to the Latin space's right edge (24)", () {
      expect(inlineCoordForOffset(fixture(), 3, 'before'), 24);
    });

    test(
        "offset 4 'before' is one glyph into the Hebrew run from the visual "
        'right (40)', () {
      final view = fixture();
      expect(inlineCoordForOffset(view, 4, 'before'), 40);
      expect(inlineCoordForOffset(view, 4, 'after'), 40);
    });

    test(
        'pure-LTR offset equals caretInlineCoordInLeaf computed directly (clamp '
        'adds nothing)', () {
      final view = fixture();
      final owner = findLeafOwner(view.logicalLeaves, 1, 'after');
      final direct = caretInlineCoordInLeaf(owner, 1, view.axisMap);
      expect(inlineCoordForOffset(view, 1, 'after'), direct);
      expect(direct, 8);
    });

    test('empty (strut-only) line returns the defensive 0', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph(''))));
      expect(view.isEmpty, isTrue);
      expect(inlineCoordForOffset(view, 0, null), 0);
    });
  });

  group('line-bidi — caretInlineCoordInLeaf / offsetInLeaf', () {
    test('LTR run: caret X strictly increasing in stateOffset; round-trips',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc'))));
      final leaf = view.logicalLeaves[0];
      final xs = [
        for (var off = leaf.logStart; off <= leaf.logEnd; off++)
          caretInlineCoordInLeaf(leaf, off, view.axisMap),
      ];
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], greaterThan(xs[i - 1]));
      }
      for (var off = leaf.logStart; off <= leaf.logEnd; off++) {
        final x = caretInlineCoordInLeaf(leaf, off, view.axisMap);
        expect(offsetInLeaf(leaf, x - leaf.leaf.absoluteX, view.axisMap), off);
      }
    });

    test(
        'RTL run (uniform Hebrew): caret X strictly DECREASING in stateOffset; '
        'round-trips', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('אבג'))));
      final leaf = view.logicalLeaves[0];
      expect(leaf.level % 2, 1);
      final xs = [
        for (var off = leaf.logStart; off <= leaf.logEnd; off++)
          caretInlineCoordInLeaf(leaf, off, view.axisMap),
      ];
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], lessThan(xs[i - 1]));
      }
      for (var off = leaf.logStart; off <= leaf.logEnd; off++) {
        final x = caretInlineCoordInLeaf(leaf, off, view.axisMap);
        expect(offsetInLeaf(leaf, x - leaf.leaf.absoluteX, view.axisMap), off);
      }
    });

    test(
        'caretInlineCoordInLeaf RTL endpoints: logStart at leaf right edge, '
        'logEnd at left edge', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('אבג'))));
      final leaf = view.logicalLeaves[0];
      final xStart = caretInlineCoordInLeaf(leaf, leaf.logStart, view.axisMap);
      final xEnd = caretInlineCoordInLeaf(leaf, leaf.logEnd, view.axisMap);
      expect(xStart, closeTo(leaf.leaf.absoluteX + leaf.leaf.width, 1e-5));
      expect(xEnd, closeTo(leaf.leaf.absoluteX, 1e-5));
    });

    test(
        'inline-block leaf: caretInlineCoordInLeaf returns the two edges; '
        'offsetInLeaf maps by midpoint', () {
      // A footnote anchor is ONE atomic inline token (Dart: a TextRunBox with
      // an embedKey) — built through the real render + IFC pipeline.
      final state = buildDoc(
        [
          const B('doc', 'document'),
          const B('p', 'paragraph',
              parent: 'doc',
              inline: InlineContent([
                TextItem(text: 'ab'),
                EmbedItem(
                    embedType: footnoteAnchorEmbedType,
                    properties: {'contentBlockId': 'fn-body'}),
              ])),
        ],
        embedContents: [
          const B('fn-body', 'footnote-body'),
          B('fn-body-p', 'paragraph', parent: 'fn-body', inline: txt('note')),
        ],
      );
      final pages = layoutPages(state,
          config: const PrintLayoutConfig(
              pageSize: PrintPageSize(320, 400),
              margins: PrintPageMargins(top: 60, right: 0, bottom: 60, left: 0),
              pageGap: 24));
      final lines = getPagesLineIndex(pages).linesOf(bid('p'));
      expect(lines.length, 1);
      final view = buildLineBidiView(lines[0]);
      final ib = view.logicalLeaves
          .where((l) => l.leaf.kind == LineLeafKind.inlineBlock)
          .toList();
      expect(ib, isNotEmpty);
      final leaf = ib.first;
      expect(leaf.logEnd - leaf.logStart, 1);
      expect(caretInlineCoordInLeaf(leaf, leaf.logStart, view.axisMap),
          closeTo(leaf.leaf.absoluteX, 1e-5));
      expect(caretInlineCoordInLeaf(leaf, leaf.logEnd, view.axisMap),
          closeTo(leaf.leaf.absoluteX + leaf.leaf.width, 1e-5));
      expect(offsetInLeaf(leaf, leaf.leaf.width * 0.25, view.axisMap),
          leaf.logStart);
      expect(offsetInLeaf(leaf, leaf.leaf.width * 0.75, view.axisMap),
          leaf.logEnd);
    });
  });

  group('line-bidi — selectionRectsForLineRange', () {
    test('pure-LTR range: ONE interval [startX, endX], xLo <= xHi', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc'))));
      final segs = selectionRectsForLineRange(view, 0, 2);
      expect(segs.length, 1);
      expect(segs[0].xLo, 0);
      expect(segs[0].xHi, 16);
      expect(segs[0].level % 2, 0);
    });

    test(
        'uniform-RTL range: ONE interval with non-negative extent (endpoints '
        'swapped)', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('אבג'))));
      final segs = selectionRectsForLineRange(view, 0, 3);
      expect(segs.length, 1);
      expect(segs[0].xLo, 0);
      expect(segs[0].xHi, 24);
      expect(segs[0].xHi, greaterThanOrEqualTo(segs[0].xLo));
      expect(segs[0].level % 2, 1);
    });

    test(
        'boundary-crossing range: TWO intervals, NOT coalesced across the '
        'direction boundary', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abcאבג'))));
      final segs = selectionRectsForLineRange(view, 2, 5);
      expect(segs.length, 2);
      expect(segs[0].xLo, 16);
      expect(segs[0].xHi, 24);
      expect(segs[0].level % 2, 0);
      expect(segs[1].xLo, 32);
      expect(segs[1].xHi, 48);
      expect(segs[1].level % 2, 1);
      for (final s in segs) {
        expect(s.xHi, greaterThanOrEqualTo(s.xLo));
      }
    });

    test(
        'within-RTL sub-range: endpoints swap (logically-later offset → lower x)',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abcאבג'))));
      final segs = selectionRectsForLineRange(view, 4, 6);
      expect(segs.length, 1);
      expect(segs[0].xLo, 24);
      expect(segs[0].xHi, 40);
    });

    test('same-parity adjacent runs coalesce into ONE interval', () {
      final state = paraItems(const [
        TextItem(text: 'ab', attrs: {'fontWeight': 'bold'}),
        TextItem(text: 'cd'),
      ]);
      final view = buildLineBidiView(bodyLine(layoutPages(state)));
      for (final lv in view.logicalLeaves) {
        expect(lv.level % 2, 0);
      }
      final segs = selectionRectsForLineRange(view, 0, 4);
      expect(segs.length, 1);
      expect(segs[0].xLo, 0);
      expect(segs[0].xHi, 32);
    });

    test('empty range and strut line yield no intervals', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc'))));
      expect(selectionRectsForLineRange(view, 2, 2), isEmpty);
      final emptyView =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph(''))));
      expect(emptyView.isEmpty, isTrue);
      expect(selectionRectsForLineRange(emptyView, 0, 0), isEmpty);
    });
  });

  group('line-bidi — moveVisually', () {
    test('pure-LTR ArrowRight = logical-forward (byte-identical to offset+1)',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc'))));
      final step = stepperFor('abc');
      for (var off = 0; off < 3; off++) {
        final r = moveVisually(view, off, null, 'right', step);
        expect(r.isExit, isFalse);
        expect(r.offset, off + 1);
      }
      final exit = moveVisually(view, 3, null, 'right', step);
      expect((exit.exit, exit.exitLogicalDir), ('right', 'forward'));
    });

    test('pure-LTR ArrowLeft = logical-backward (byte-identical to offset−1)',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abc'))));
      final step = stepperFor('abc');
      for (var off = 3; off > 0; off--) {
        final r = moveVisually(view, off, null, 'left', step);
        expect(r.isExit, isFalse);
        expect(r.offset, off - 1);
      }
      final exit = moveVisually(view, 0, null, 'left', step);
      expect((exit.exit, exit.exitLogicalDir), ('left', 'backward'));
    });

    test(
        'uniform-RTL ArrowRight moves toward logical START (offset−1); exits at '
        'offset 0', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('אבג'))));
      expect(view.logicalLeaves[0].level % 2, 1);
      final step = stepperFor('אבג');
      final seq = <String>[];
      var off = 3;
      for (var i = 0; i < 5; i++) {
        final r = moveVisually(view, off, 'after', 'right', step);
        seq.add(fmt(r));
        if (r.isExit) break;
        off = r.offset!;
      }
      expect(seq, ['2/after', '1/after', '0/after', 'exit:right']);
    });

    test(
        'uniform-RTL ArrowLeft moves toward logical END (offset+1); exits at '
        'logEnd', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('אבג'))));
      final step = stepperFor('אבג');
      final seq = <String>[];
      var off = 0;
      for (var i = 0; i < 5; i++) {
        final r = moveVisually(view, off, 'after', 'left', step);
        seq.add(fmt(r));
        if (r.isExit) break;
        off = r.offset!;
      }
      expect(seq, ['1/before', '2/before', '3/before', 'exit:left']);
    });

    test(
        'mixed LTR+RTL ArrowRight: full visual sequence incl. the dual-caret flip',
        () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abcאבג'))));
      final step = stepperFor('abcאבג');
      expect(view.visualLeaves.length, 2);
      expect(view.visualLeaves[0].level % 2, 0);
      expect(view.visualLeaves[1].level % 2, 1);
      expect(view.visualLeaves[0].logStart, 0);
      expect(view.visualLeaves[1].logStart, 3);
      final seq = <String>[];
      var off = 0;
      String? aff;
      for (var i = 0; i < 9; i++) {
        final r = moveVisually(view, off, aff, 'right', step);
        seq.add(fmt(r));
        if (r.isExit) break;
        off = r.offset!;
        aff = r.caretAffinity;
      }
      expect(seq, [
        '1/before',
        '2/before',
        '3/before',
        '6/before',
        '5/after',
        '4/after',
        '3/after',
        'exit:right',
      ]);
    });

    test('mixed LTR+RTL ArrowLeft from the end mirrors ArrowRight', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph('abcאבג'))));
      final step = stepperFor('abcאבג');
      expect(fmt(moveVisually(view, 3, 'after', 'left', step)), '4/before');
      expect(fmt(moveVisually(view, 2, 'before', 'left', step)), '1/after');
      final exit = moveVisually(view, 0, 'after', 'left', step);
      expect((exit.exit, exit.exitLogicalDir), ('left', 'backward'));
      expect(fmt(moveVisually(view, 6, 'before', 'left', step)), '3/before');
    });

    test('same-parity boundary (two adjacent LTR runs) advances with NO flip',
        () {
      final state = paraItems(const [
        TextItem(text: 'ab', attrs: {'fontWeight': 'bold'}),
        TextItem(text: 'cd'),
      ]);
      final view = buildLineBidiView(bodyLine(layoutPages(state)));
      final step = stepperFor('abcd');
      for (final lv in view.logicalLeaves) {
        expect(lv.level % 2, 0);
      }
      final r = moveVisually(view, 2, 'before', 'right', step);
      expect(r.isExit, isFalse);
      expect(r.offset, 3);
      expect(r.offset, isNot(2));
    });

    test('empty (strut-only) line exits in the press direction', () {
      final view =
          buildLineBidiView(bodyLine(layoutPages(singleParagraph(''))));
      expect(view.isEmpty, isTrue);
      final step = stepperFor('');
      final right = moveVisually(view, 0, null, 'right', step);
      expect((right.exit, right.exitLogicalDir), ('right', 'forward'));
      final left = moveVisually(view, 0, null, 'left', step);
      expect((left.exit, left.exitLogicalDir), ('left', 'backward'));
    });
  });

  // =========================================================================
  // visual-motion.test.ts
  // =========================================================================
  group(
      'visual-motion — resolveLineForPosition soft-wrap line-pick honors '
      'caretAffinity (CUR-1)', () {
    State wrapping(String word, {Map<String, dynamic>? attrs}) =>
        singleParagraph(List.filled(20, word).join(), attrs: attrs);

    test(
        "picks line N's END for 'before' and line N+1's START for "
        "'after'/undefined", () {
      final state = wrapping('abcdefghi ');
      final layout = layoutPages(state);
      final pos = Position(blockId: bid('p'), offset: 100);

      final before = resolveAbsoluteLineForPosition(state, pos, layout,
          caretAffinity: 'before');
      expect(before, isNotNull);
      expect(before!.line.inlineOffsetEnd, 100);
      expect(before.line.inlineOffsetStart, 0);

      final after = resolveAbsoluteLineForPosition(state, pos, layout,
          caretAffinity: 'after');
      expect(after, isNotNull);
      expect(after!.line.inlineOffsetStart, 100);

      final none = resolveAbsoluteLineForPosition(state, pos, layout);
      expect(none, isNotNull);
      expect(none!.line.inlineOffsetStart, 100);

      final beforePixel =
          resolvePixelPosition(state, pos, layout, caretAffinity: 'before');
      final afterPixel =
          resolvePixelPosition(state, pos, layout, caretAffinity: 'after');
      expect(beforePixel?.lineY, before.absoluteY);
      expect(afterPixel?.lineY, after.absoluteY);
      expect(identical(before.line, after.line), isFalse);
    });

    test(
        'the picked line tracks the caret across a wrapped RTL line end '
        '(browser-gated visual)', () {
      // TS passes `direction: rtl` (ignored by its registry too: no
      // `direction` block attr) — the Hebrew content still wraps at 100.
      final state = wrapping('אבגדהוזחט ', attrs: const {'direction': 'rtl'});
      final layout = layoutPages(state);
      final pos = Position(blockId: bid('p'), offset: 100);
      final before = resolveAbsoluteLineForPosition(state, pos, layout,
          caretAffinity: 'before');
      final after = resolveAbsoluteLineForPosition(state, pos, layout,
          caretAffinity: 'after');
      expect(before, isNotNull);
      expect(after, isNotNull);
      expect(before!.line.inlineOffsetEnd, 100);
      expect(after!.line.inlineOffsetStart, 100);
      expect(identical(before.line, after.line), isFalse);
    });
  });
}
