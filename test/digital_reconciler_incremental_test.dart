import 'package:test/test.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/decorate_dom.dart';
import 'package:taleweaver/src/core/digital/decoration_pointer.dart';
import 'package:taleweaver/src/core/digital/dom_reconciler.dart';
import 'package:taleweaver/src/core/digital/widget_caret.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';

void main() {
  group('Dirty-block incremental reconciler planning', () {
    test(
        'canIncrementalPatch allows bounded dirty sets and rejects unknown doc changes',
        () {
      expect(
        canIncrementalPatch(dirtyIds: null, documentChanged: false),
        isTrue,
      );
      expect(
        canIncrementalPatch(
          dirtyIds: const {BlockId('b1')},
          documentChanged: true,
        ),
        isTrue,
      );
      expect(
        canIncrementalPatch(dirtyIds: null, documentChanged: true),
        isFalse,
      );
    });

    test(
        'bounded dirtyIds skips untouched blocks and rerenders only dirty/inserted keys',
        () {
      final plan = planDirtyBlockReconcile(
        dirtyIds: const {BlockId('b2')},
        decorationDirtyIds: const {},
        prevKeys: const ['b1', 'b2', 'b3'],
        nextKeys: const ['b1', 'b2', 'b3', 'b4'],
      );

      expect(plan.fullRebuild, isFalse);
      expect(plan.isIncremental, isTrue);
      expect(plan.isEmpty, isFalse);
      expect(plan.rerenderKeys, {'b2', 'b4'});
      expect(plan.skipKeys, {'b1', 'b3'});
      expect(plan.keyPatches, hasLength(1));
      expect(plan.keyPatches.single.key, 'b4');
      expect(plan.keyPatches.single.inserted, isTrue);
      expect(plan.keyPatches.single.toIndex, 3);
    });

    test('decorationDirtyIds schedules rerender even when dirtyIds is empty',
        () {
      final plan = planDirtyBlockReconcile(
        dirtyIds: const {},
        decorationDirtyIds: const {BlockId('b3')},
        prevKeys: const ['b1', 'b2', 'b3'],
        nextKeys: const ['b1', 'b2', 'b3'],
      );

      expect(plan.fullRebuild, isFalse);
      expect(plan.rerenderKeys, {'b3'});
      expect(plan.skipKeys, {'b1', 'b2'});
      expect(plan.keyPatches, isEmpty);
    });

    test(
        'null dirtyIds triggers fullRebuild of every nextKey with empty skipKeys',
        () {
      final plan = planDirtyBlockReconcile(
        dirtyIds: null,
        decorationDirtyIds: const {},
        prevKeys: const ['b1', 'b2'],
        nextKeys: const ['b2', 'b3'],
      );

      expect(plan.fullRebuild, isTrue);
      expect(plan.isIncremental, isFalse);
      expect(plan.rerenderKeys, {'b2', 'b3'});
      expect(plan.skipKeys, isEmpty);
      expect(plan.keyPatches.any((p) => p.key == 'b1' && p.removed), isTrue);
      expect(plan.keyPatches.any((p) => p.key == 'b3' && p.inserted), isTrue);
    });

    test(
        'unchanged keys with empty dirty sets produce an empty incremental plan',
        () {
      final plan = planDirtyBlockReconcile(
        dirtyIds: const {},
        decorationDirtyIds: const {},
        prevKeys: const ['b1', 'b2'],
        nextKeys: const ['b1', 'b2'],
      );

      expect(plan.isIncremental, isTrue);
      expect(plan.isEmpty, isTrue);
      expect(plan.rerenderKeys, isEmpty);
      expect(plan.skipKeys, {'b1', 'b2'});
    });
  });

  group('widget_caret boundary hopping', () {
    test(
        'pastLeadingWidgets and beforeTrailingWidgets skip consecutive widgets',
        () {
      // [widget, widget, text, widget, text, widget, widget]
      const slots = [true, true, false, true, false, true, true];

      expect(pastLeadingWidgets(slots, 0), 2);
      expect(pastLeadingWidgets(slots, 2), 2);
      expect(pastLeadingWidgets(slots, 3), 4);
      expect(pastLeadingWidgets(slots, 5), 7);
      expect(pastLeadingWidgets(slots, 99), 7);

      expect(beforeTrailingWidgets(slots, 7), 5);
      expect(beforeTrailingWidgets(slots, 5), 5);
      expect(beforeTrailingWidgets(slots, 4), 3);
      expect(beforeTrailingWidgets(slots, 2), 0);
      expect(beforeTrailingWidgets(slots, -5), 0);
    });

    test(
        'hopWidgetBoundary hops forward/backward over widget runs and returns null for text',
        () {
      // [text, widget, widget, text]
      const slots = [false, true, true, false];

      // Moving forward from 0 faces text -> null.
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 0,
          direction: WidgetCaretDirection.forward,
        ),
        isNull,
      );
      // Moving forward from 1 faces 2 consecutive widgets -> hops to 3.
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 1,
          direction: WidgetCaretDirection.forward,
        ),
        3,
      );
      // Moving backward from 3 faces 2 consecutive widgets -> hops to 1.
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 3,
          direction: WidgetCaretDirection.backward,
        ),
        1,
      );
      // Moving backward from 1 faces text -> null.
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 1,
          direction: WidgetCaretDirection.backward,
        ),
        isNull,
      );
      // Boundaries at start/end never hop out of range.
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 0,
          direction: WidgetCaretDirection.backward,
        ),
        isNull,
      );
      expect(
        hopWidgetBoundary(
          isWidget: slots,
          index: 4,
          direction: WidgetCaretDirection.forward,
        ),
        isNull,
      );
    });
  });

  group('DecorationPointerTracker', () {
    test(
        'tracks enter, leave, click, overlapping block/inline decos, and sync()',
        () {
      final alloc = createTestAllocator('dp');
      final doc = buildDocumentFromTree(
        ContainerBlockNode(
          type: 'document',
          attrs: const {},
          children: [
            LeafBlockNode(
              type: 'paragraph',
              attrs: const {},
              inlineContent:
                  const InlineContent([TextItem(text: 'Hello world')]),
            ),
          ],
        ),
        const {},
        alloc,
      );
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;

      final inlineDeco = InlineDecoration(
        id: 'hl-1',
        from: Position(blockId: p0, offset: 0),
        to: Position(blockId: p0, offset: 5),
      );
      final blockDeco = BlockDecoration(id: 'blk-1', blockId: p0);
      var currentSet = createDecorationSet(doc, [inlineDeco, blockDeco]);

      final events = <DecorationPointerEvent>[];
      final tracker = DecorationPointerTracker(
        currentDecorations: () => currentSet,
        onEvent: events.add,
      );

      final spanNode = DecorationTargetNode.fromAttributes({
        decoIdAttr: 'hl-1',
      });
      final blockNode = DecorationTargetNode.fromAttributes({
        'data-block-id': p0.value,
        blockDecoAttr: 'blk-1',
      });

      // Move over inline span inside decorated block -> enters both.
      tracker.handleMove([spanNode, blockNode]);
      expect(tracker.hoveredIds, {'hl-1', 'blk-1'});
      expect(
        events.map((e) => '${e.type.name}:${e.decorationId}').toList(),
        ['enter:hl-1', 'enter:blk-1'],
      );

      // Moving within same decorations does not re-emit enter.
      events.clear();
      tracker.handleMove([spanNode, blockNode]);
      expect(events, isEmpty);

      // Click emits click for both overlapping decorations.
      tracker.handleClick([spanNode, blockNode]);
      expect(
        events.map((e) => '${e.type.name}:${e.decorationId}').toList(),
        ['click:hl-1', 'click:blk-1'],
      );

      // Move off inline span onto block only -> leaves hl-1, keeps blk-1.
      events.clear();
      tracker.handleMove([blockNode]);
      expect(tracker.hoveredIds, {'blk-1'});
      expect(
        events.map((e) => '${e.type.name}:${e.decorationId}').toList(),
        ['leave:hl-1'],
      );

      // Host removes blk-1 -> sync() emits leave with last-seen decoration.
      events.clear();
      currentSet = emptyDecorationSet;
      tracker.sync();
      expect(tracker.hoveredIds, isEmpty);
      expect(
        events.map((e) => '${e.type.name}:${e.decorationId}').toList(),
        ['leave:blk-1'],
      );

      // Re-enter and verify handleLeave + dispose.
      currentSet = createDecorationSet(doc, [inlineDeco]);
      events.clear();
      tracker.handleMove([spanNode, blockNode]);
      expect(tracker.hoveredIds, {'hl-1'});
      tracker.handleLeave();
      expect(tracker.hoveredIds, isEmpty);
      expect(events.last.type, DecorationPointerEventType.leave);

      events.clear();
      tracker.handleMove([spanNode, blockNode]);
      tracker.dispose();
      expect(tracker.hoveredIds, isEmpty);
    });
  });
}
