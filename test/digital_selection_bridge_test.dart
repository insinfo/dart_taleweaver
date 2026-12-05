import 'package:test/test.dart';
import 'package:taleweaver/src/core/digital/selection_bridge.dart';
import 'package:taleweaver/src/core/digital/dom_reconciler.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';

void main() {
  test('selection bridge preserves block ids and UTF-16 offsets', () {
    final selection = selectionFromDomPoints(
        const DomSelectionPoint('p-1', 2), const DomSelectionPoint('p-1', 5));
    expect(selection, isNotNull);
    final points = selectionToDomPoints(selection!);
    expect(points.anchor.blockId, 'p-1');
    expect(points.focus.offset, 5);
  });

  test('selection bridge rejects negative DOM offsets', () {
    expect(
        selectionFromDomPoints(
            const DomSelectionPoint('p', -1), const DomSelectionPoint('p', 0)),
        isNull);
  });

  test('keyed reconciler emits removals, insertions and moves', () {
    final patches = reconcileKeys(['a', 'b', 'c'], ['c', 'a', 'd']);
    expect(patches.where((p) => p.removed).map((p) => p.key), ['b']);
    expect(patches.where((p) => p.inserted).map((p) => p.key), ['d']);
    final moved = patches.firstWhere((p) => p.key == 'c');
    expect(moved.fromIndex, 2);
    expect(moved.toIndex, 0);
  });

  test('object blocks normalize to (blockId, 0) and outer element boundaries',
      () {
    final alloc = createTestAllocator('obj');
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        attrs: {},
        children: [
          LeafBlockNode(
            type: 'paragraph',
            attrs: {},
            inlineContent: InlineContent([TextItem(text: 'before')]),
          ),
          ContainerBlockNode(
            type: 'image',
            attrs: {'src': 'https://example.com/a.png'},
            children: [],
          ),
          ContainerBlockNode(
            type: 'horizontal-line',
            attrs: {},
            children: [],
          ),
          ContainerBlockNode(
            type: 'table-of-contents',
            attrs: {},
            children: [],
          ),
          ContainerBlockNode(
            type: 'table',
            attrs: {},
            children: [
              ContainerBlockNode(
                type: 'table-row',
                attrs: {},
                children: [
                  ContainerBlockNode(
                    type: 'table-cell',
                    attrs: {},
                    children: [
                      LeafBlockNode(
                        type: 'paragraph',
                        attrs: {},
                        inlineContent: InlineContent([TextItem(text: 'cell')]),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      const {},
      alloc,
    );

    final topIds = topLevelBlockIds(state);
    final paraId = topIds[0];
    final imgId = topIds[1];
    final hrId = topIds[2];
    final tocId = topIds[3];
    final tableId = topIds[4];

    for (final objId in [imgId, hrId, tocId, tableId]) {
      final norm = normalizeSelectionPosition(
        state,
        Position(blockId: objId, offset: 4),
      );
      expect(norm, Position(blockId: objId, offset: 0));

      expect(
        resolveObjectBoundaryStop(state, objId, RangeEdge.start),
        Position(blockId: objId, offset: 0),
      );
      expect(
        resolveObjectBoundaryStop(state, objId, RangeEdge.end),
        Position(blockId: objId, offset: 0),
      );

      final startBound = objectBlockBoundaryOffset(
        state,
        Position(blockId: objId, offset: 0),
        2,
        isCollapsed: false,
        isStart: true,
      );
      expect(startBound.isObjectBoundary, isTrue);
      expect(startBound.childOffset, 2);

      final endBound = objectBlockBoundaryOffset(
        state,
        Position(blockId: objId, offset: 0),
        2,
        isCollapsed: false,
        isStart: false,
      );
      expect(endBound.isObjectBoundary, isTrue);
      expect(endBound.childOffset, 3);

      final collapsedBound = objectBlockBoundaryOffset(
        state,
        Position(blockId: objId, offset: 0),
        2,
        isCollapsed: true,
        isStart: true,
      );
      expect(collapsedBound.isObjectBoundary, isFalse);
    }

    // Text block stops & container root stops.
    expect(
      resolveObjectBoundaryStop(state, paraId, RangeEdge.start),
      Position(blockId: paraId, offset: 0),
    );
    expect(
      resolveObjectBoundaryStop(state, paraId, RangeEdge.end),
      Position(blockId: paraId, offset: 6),
    );
    expect(
      resolveObjectBoundaryStop(state, state.rootId, RangeEdge.start),
      Position(blockId: paraId, offset: 0),
    );
    expect(
      resolveObjectBoundaryStop(state, state.rootId, RangeEdge.end),
      Position(blockId: tableId, offset: 0),
    );
  });

  test(
      'selectionFromDomPointsNormalized advances past leading structural markers',
      () {
    final alloc = createTestAllocator('mk');
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        attrs: {},
        children: [
          LeafBlockNode(
            type: 'paragraph',
            attrs: {},
            inlineContent: InlineContent([
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                attrs: {},
                properties: {'bookmarkId': 'bm1'},
              ),
              TextItem(text: 'hello'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                attrs: {},
                properties: {'bookmarkId': 'bm1'},
              ),
            ]),
          ),
        ],
      ),
      const {},
      alloc,
    );

    final p = iterateLeafBlocksInDocumentOrder(state).first;
    final sel = selectionFromDomPointsNormalized(
      state,
      DomSelectionPoint(p.id.value, 0),
      DomSelectionPoint(p.id.value, 0),
    );
    expect(sel, isNotNull);
    expect(sel!.anchor.offset, 1);
    expect(sel.focus.offset, 1);
  });
}
