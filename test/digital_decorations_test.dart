import 'package:test/test.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/decorate_dom.dart';
import 'package:taleweaver/src/core/digital/selected_paragraphs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';

State _docWithLines(List<String> lines, IdAllocator alloc) {
  return buildDocumentFromTree(
    ContainerBlockNode(
      type: 'document',
      attrs: const {},
      children: [
        for (final line in lines)
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {},
            inlineContent: line.isEmpty
                ? InlineContent.empty
                : InlineContent([TextItem(text: line)]),
          ),
      ],
    ),
    const {},
    alloc,
  );
}

void main() {
  group('SelectedParagraphsTracker', () {
    test('tracks forward, backward, and collapsed selections incrementally',
        () {
      final alloc = createTestAllocator('sp');
      final state = _docWithLines(['p0', 'p1', 'p2', 'p3'], alloc);
      final blocks = iterateLeafBlocksInDocumentOrder(state).toList();
      final events = <(BlockId, bool)>[];
      final tracker = SelectedParagraphsTracker(
        onChange: (id, selected) => events.add((id, selected)),
      );

      // Collapsed selection -> nothing marked.
      var delta = tracker.sync(
        state,
        Selection(
          anchor: Position(blockId: blocks[0].id, offset: 0),
          focus: Position(blockId: blocks[0].id, offset: 1),
        ),
      );
      expect(tracker.marked, isEmpty);
      expect(delta.isEmpty, isTrue);

      // Forward selection p0 -> p2 covers paragraph ends of p0 and p1.
      delta = tracker.sync(
        state,
        Selection(
          anchor: Position(blockId: blocks[0].id, offset: 0),
          focus: Position(blockId: blocks[2].id, offset: 1),
        ),
      );
      expect(tracker.marked, {blocks[0].id, blocks[1].id});
      expect(delta.added, {blocks[0].id, blocks[1].id});
      expect(delta.removed, isEmpty);

      // Extend focus to p3 -> adds p2 only.
      delta = tracker.sync(
        state,
        Selection(
          anchor: Position(blockId: blocks[0].id, offset: 0),
          focus: Position(blockId: blocks[3].id, offset: 0),
        ),
      );
      expect(tracker.marked, {blocks[0].id, blocks[1].id, blocks[2].id});
      expect(delta.added, {blocks[2].id});
      expect(delta.removed, isEmpty);

      // Backward selection p3 -> p1 covers p1 and p2 (removes p0).
      delta = tracker.sync(
        state,
        Selection(
          anchor: Position(blockId: blocks[3].id, offset: 1),
          focus: Position(blockId: blocks[1].id, offset: 0),
        ),
      );
      expect(tracker.marked, {blocks[1].id, blocks[2].id});
      expect(delta.added, isEmpty);
      expect(delta.removed, {blocks[0].id});
      expect(events, isNotEmpty);

      tracker.reset();
      expect(tracker.marked, isEmpty);
    });

    test('incrementally re-judges dirty blocks after splitBlock', () {
      final alloc = createTestAllocator('sp2');
      final state = _docWithLines(['alpha', 'beta', 'gamma'], alloc);
      final blocks = iterateLeafBlocksInDocumentOrder(state).toList();
      final tracker = SelectedParagraphsTracker();

      // Select across alpha -> gamma (marks alpha, beta).
      tracker.sync(
        state,
        Selection(
          anchor: Position(blockId: blocks[0].id, offset: 0),
          focus: Position(blockId: blocks[2].id, offset: 2),
        ),
      );
      expect(tracker.marked, {blocks[0].id, blocks[1].id});

      // Split beta into beta1 + beta2; keep selection alpha -> gamma.
      final splitRes = splitBlockAtPosition(
        state,
        Position(blockId: blocks[1].id, offset: 2),
        alloc,
      );
      final afterBlocks =
          iterateLeafBlocksInDocumentOrder(splitRes.state).toList();
      expect(afterBlocks, hasLength(4));

      final delta = tracker.sync(
        splitRes.state,
        Selection(
          anchor: Position(blockId: afterBlocks[0].id, offset: 0),
          focus: Position(blockId: afterBlocks[3].id, offset: 2),
        ),
        dirtyIds: splitRes.dirtyIds,
        previousDocument: state,
      );

      expect(
        tracker.marked,
        {afterBlocks[0].id, afterBlocks[1].id, afterBlocks[2].id},
      );
      // The split's NEW block is the head ("be"); "ta" keeps beta's id.
      expect(afterBlocks[2].id, blocks[1].id);
      expect(delta.added, contains(afterBlocks[1].id));
    });

    test('blocksBetween respects maxSteps budget', () {
      final alloc = createTestAllocator('bt');
      final state = _docWithLines(['a', 'b', 'c', 'd', 'e'], alloc);
      final blocks = iterateLeafBlocksInDocumentOrder(state).toList();

      expect(
        blocksBetween(state, blocks[0].id, blocks[3].id),
        [blocks[0].id, blocks[1].id, blocks[2].id],
      );
      expect(
        blocksBetween(state, blocks[0].id, blocks[4].id, maxSteps: 1),
        isNull,
      );
    });
  });

  group('decorate_dom pure planning & sanitization', () {
    test('filters reserved and unsafe decoration attribute names', () {
      expect(isAllowedDecorationAttribute('data-comment-id'), isTrue);
      expect(isAllowedDecorationAttribute('aria-label'), isTrue);
      expect(isAllowedDecorationAttribute('title'), isTrue);

      expect(isAllowedDecorationAttribute('data-tw-deco'), isFalse);
      expect(isAllowedDecorationAttribute('data-tw-widget'), isFalse);
      expect(isAllowedDecorationAttribute('data-block-id'), isFalse);
      expect(isAllowedDecorationAttribute('data-inline-embed'), isFalse);
      expect(isAllowedDecorationAttribute('contenteditable'), isFalse);
      expect(isAllowedDecorationAttribute('class'), isFalse);
      expect(isAllowedDecorationAttribute('style'), isFalse);
      expect(isAllowedDecorationAttribute('onclick'), isFalse);
      expect(isAllowedDecorationAttribute('ONMOUSEOVER'), isFalse);
      expect(isAllowedDecorationAttribute('123bad'), isFalse);

      final filtered = filterDecorationAttributes({
        'data-comment-id': 'c1',
        'onclick': 'alert(1)',
        'data-tw-marker': 'x',
        'aria-label': 'Note',
      });
      expect(filtered, {'data-comment-id': 'c1', 'aria-label': 'Note'});
    });

    test('computes CSS properties from DecorationStyle', () {
      const deco = InlineDecoration(
        id: 'd1',
        from: Position(blockId: BlockId('p'), offset: 0),
        to: Position(blockId: BlockId('p'), offset: 3),
        style: DecorationStyle(
          backgroundColor: 'rgba(255, 235, 59, 0.4)',
          underline: DecorationUnderline(color: 'red', style: 'wavy'),
        ),
      );
      expect(decorationInlineStyles(deco), {
        'background-color': 'rgba(255, 235, 59, 0.4)',
        'text-decoration-line': 'underline',
        'text-decoration-style': 'wavy',
        'text-decoration-color': 'red',
        'text-decoration-skip-ink': 'none',
      });
    });

    test(
        'splitTextForDecorations handles overlapping, nested, and clamped ranges',
        () {
      const p = BlockId('p0');
      const d1 = InlineDecoration(
        id: 'd1',
        from: Position(blockId: p, offset: 2),
        to: Position(blockId: p, offset: 8),
      );
      const d2 = InlineDecoration(
        id: 'd2',
        from: Position(blockId: p, offset: 5),
        to: Position(blockId: p, offset: 15),
      );

      final segments = splitTextForDecorations('0123456789', const [
        InlineSegment(decoration: d1, start: 2, end: 8),
        InlineSegment(decoration: d2, start: 5, end: 15), // clamped to 10
        InlineSegment(decoration: d1, start: 4, end: 4), // empty -> ignored
      ]);

      expect(segments.map((s) => s.text).toList(), ['01', '234', '567', '89']);
      expect(segments[0].decorations, isEmpty);
      expect(segments[1].decorations.map((d) => d.id), ['d1']);
      expect(segments[2].decorations.map((d) => d.id), ['d1', 'd2']);
      expect(segments[3].decorations.map((d) => d.id), ['d2']);
    });

    test(
        'planWidgetSlots sorts by offset asc and Assoc.before before Assoc.after',
        () {
      const p = BlockId('p0');
      final widgets = [
        const WidgetDecoration(
          id: 'after-5',
          at: Position(blockId: p, offset: 5),
          side: Assoc.after,
          text: ']',
        ),
        const WidgetDecoration(
          id: 'clamped',
          at: Position(blockId: p, offset: 99),
          side: Assoc.after,
          text: 'end',
        ),
        const WidgetDecoration(
          id: 'before-5',
          at: Position(blockId: p, offset: 5),
          side: Assoc.before,
          text: '[',
        ),
        const WidgetDecoration(
          id: 'at-0',
          at: Position(blockId: p, offset: 0),
          side: Assoc.before,
          text: '^',
        ),
      ];

      final slots = planWidgetSlots(widgets, 10);
      expect(
        slots.map((s) => (s.widget.id, s.offset, s.sideAttribute)).toList(),
        [
          ('at-0', 0, '-1'),
          ('before-5', 5, '-1'),
          ('after-5', 5, '1'),
          ('clamped', 10, '1'),
        ],
      );
    });

    test('planBlockDecorationsFromSet integrates with DecorationSet', () {
      final alloc = createTestAllocator('ds');
      final state = _docWithLines(['Hello world'], alloc);
      final p = iterateLeafBlocksInDocumentOrder(state).first;

      final set = createDecorationSet(state, [
        InlineDecoration(
          id: 'match-1',
          from: Position(blockId: p.id, offset: 0),
          to: Position(blockId: p.id, offset: 5),
          cssClass: 'tw-search-match',
        ),
        WidgetDecoration(
          id: 'caret-1',
          at: Position(blockId: p.id, offset: 5),
          side: Assoc.after,
          text: '|',
        ),
        BlockDecoration(
          id: 'blk-1',
          blockId: p.id,
          cssClass: 'tw-active-block',
        ),
      ]);

      final plan = planBlockDecorationsFromSet(state, p.id, set);
      expect(plan.isEmpty, isFalse);
      expect(plan.segments.map((s) => s.text).toList(), ['Hello', ' world']);
      expect(plan.segments[0].decorations.single.id, 'match-1');
      expect(plan.segments[1].decorations, isEmpty);
      expect(plan.widgets.single.widget.id, 'caret-1');
      expect(plan.widgets.single.offset, 5);
      expect(plan.blockDecorations.single.id, 'blk-1');
    });
  });
}
