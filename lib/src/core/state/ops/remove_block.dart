/// Remove a block (and its entire subtree) from the document tree.
///
/// Port of `ops/remove-block.ts`.
library;

import '../block.dart';
import '../block_id.dart';
import '../block_schema.dart';
import '../bookmarks.dart';
import '../embed_content_cascade.dart';
import '../inline_content.dart';
import '../state.dart';
import '../tw_doc.dart';

// ---------------------------------------------------------------------------
// Plan
// ---------------------------------------------------------------------------

class RemoveBlockPlan {
  final BlockId blockId;
  final BlockId parentId;
  final BlockId? prevSiblingId;
  final BlockId? nextSiblingId;
  final bool removingFirstChild;
  final bool removingLastChild;
  final Set<BlockId> subtreeIds;
  final Set<BlockId> embedContentIds;

  /// The block is its flow's last paragraph (Word: the final ¶ is never
  /// deleted — upstream invariant I2): only its content goes, the paragraph
  /// stays in place.
  final bool keepsParagraph;

  /// Bookmark markers of a removed paragraph whose bookmark survives (the
  /// removal does not cover ALL its content): kept at the collapse point, as
  /// upstream `deleteUnits` keeps them in the flow — prepended to
  /// [markerTargetId] when set, else left in the kept (emptied) paragraph.
  final List<InlineItem> keptMarkers;

  /// The next paragraph of the flow the [keptMarkers] join (null: the
  /// paragraph stays, holding only them).
  final BlockId? markerTargetId;

  const RemoveBlockPlan({
    required this.blockId,
    required this.parentId,
    this.prevSiblingId,
    this.nextSiblingId,
    required this.removingFirstChild,
    required this.removingLastChild,
    required this.subtreeIds,
    required this.embedContentIds,
    this.keepsParagraph = false,
    this.keptMarkers = const [],
    this.markerTargetId,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

OperationResult removeBlock(State state, BlockId blockId) {
  final plan = planRemoveBlock(state, blockId);
  return applyOperation(state, (doc) {
    removeBlockInTx(doc, plan);
  });
}

void removeBlockInTx(TwDoc doc, RemoveBlockPlan plan) {
  // Cascade delete embed contents
  for (final id in plan.embedContentIds) {
    doc.deleteEmbedContent(id.value);
  }

  // The flow's last paragraph keeps its ¶: only its content goes (a
  // surviving bookmark's markers stay in it).
  if (plan.keepsParagraph) {
    final map = doc.getBlockMap(plan.blockId.value);
    final content = map?[BlockFields.inlineContent];
    if (map != null &&
        content is InlineContent &&
        content.items.length != plan.keptMarkers.length) {
      map[BlockFields.inlineContent] = InlineContent(List.of(plan.keptMarkers));
      doc.markDirty(plan.blockId.value);
    }
    return;
  }

  // A surviving bookmark's markers join the next paragraph at its start (the
  // collapse point once this ¶ is gone).
  if (plan.keptMarkers.isNotEmpty && plan.markerTargetId != null) {
    final target = doc.getBlockMap(plan.markerTargetId!.value);
    final content = target?[BlockFields.inlineContent];
    if (target != null && content is InlineContent) {
      target[BlockFields.inlineContent] =
          InlineContent([...plan.keptMarkers, ...content.items]);
      doc.markDirty(plan.markerTargetId!.value);
    }
  }

  // Rewire prev sibling
  if (plan.prevSiblingId != null) {
    final prevMap = doc.getBlockMap(plan.prevSiblingId!.value);
    if (prevMap != null) {
      prevMap[BlockFields.nextSiblingId] = plan.nextSiblingId?.value;
      doc.markDirty(plan.prevSiblingId!.value);
    }
  }

  // Rewire next sibling
  if (plan.nextSiblingId != null) {
    final nextMap = doc.getBlockMap(plan.nextSiblingId!.value);
    if (nextMap != null) {
      nextMap[BlockFields.prevSiblingId] = plan.prevSiblingId?.value;
      doc.markDirty(plan.nextSiblingId!.value);
    }
  }

  // Update parent if at boundary
  if (plan.removingFirstChild || plan.removingLastChild) {
    final parentMap = doc.getBlockMap(plan.parentId.value);
    if (parentMap != null) {
      if (plan.removingFirstChild) {
        parentMap[BlockFields.firstChildId] = plan.nextSiblingId?.value;
      }
      if (plan.removingLastChild) {
        parentMap[BlockFields.lastChildId] = plan.prevSiblingId?.value;
      }
      doc.markDirty(plan.parentId.value);
    }
  }

  // Delete from main tree
  for (final id in plan.subtreeIds) {
    doc.deleteBlock(id.value);
  }
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

RemoveBlockPlan planRemoveBlock(State state, BlockId blockId) {
  final block = getBlock(state, blockId);
  if (block == null) {
    throw StateError('removeBlock: block "$blockId" not found');
  }
  if (blockId == state.rootId) {
    throw StateError('removeBlock: cannot remove the document root "$blockId"');
  }
  final parentId = block.parentId;
  if (parentId == null) {
    // Upstream's read model holds only flow-resident blocks: a parentless
    // non-root block is not found.
    throw StateError(
        'removeBlock: block "$blockId" not found (no parentId: orphan)');
  }
  final parent = getBlock(state, parentId);
  if (parent == null) {
    throw StateError('removeBlock: parent "$parentId" not found');
  }

  final subtreeIds = <BlockId>{};
  _collectSubtreeIds(state, blockId, subtreeIds);

  final embedContentIds = <BlockId>{};
  for (final id in subtreeIds) {
    final subBlock = getBlock(state, id);
    if (subBlock?.inlineContent != null) {
      collectEmbedContentSubtreeFromInlineContent(
        state,
        subBlock!.inlineContent!,
        embedContentIds,
      );
    }
  }

  var keepsParagraph =
      block.inlineContent != null && _isFlowLastParagraph(state, blockId);

  // Bookmarks (Word): removing a paragraph removes a bookmark's markers only
  // when it holds ALL the content between them; any other marker is kept at
  // the collapse point — the start of the next paragraph of the flow. Before
  // an object (no next paragraph) the paragraph stays, holding only them
  // (upstream invariant I1: its ¶ still terminates units).
  var keptMarkers = const <InlineItem>[];
  BlockId? markerTargetId;
  final content = block.inlineContent;
  if (content != null && block.firstChildId == null) {
    final removed = bookmarksRemovedBy([
      DeletedPart(
        items: content.items,
        from: 0,
        to: inlineContentLength(content),
        id: blockId.value,
      ),
    ]);
    keptMarkers = [
      for (final it in content.items)
        if (bookmarkIdOf(it) case final id? when !removed.contains(id)) it,
    ];
    if (keptMarkers.isNotEmpty && !keepsParagraph) {
      final next = _nextFlowBlock(state, block);
      if (next != null &&
          next.inlineContent != null &&
          next.firstChildId == null) {
        markerTargetId = next.id;
      } else {
        keepsParagraph = true;
      }
    }
  }

  return RemoveBlockPlan(
    blockId: blockId,
    parentId: parentId,
    prevSiblingId: block.prevSiblingId,
    nextSiblingId: block.nextSiblingId,
    removingFirstChild: parent.firstChildId == blockId,
    removingLastChild: parent.lastChildId == blockId,
    subtreeIds: subtreeIds,
    embedContentIds: embedContentIds,
    keepsParagraph: keepsParagraph,
    keptMarkers: keptMarkers,
    markerTargetId: markerTargetId,
  );
}

/// The next block of [block]'s flow: its next sibling, or — at a section's
/// end — the next section's first child (a section's content is part of the
/// root's flow).
Block? _nextFlowBlock(State state, Block block) {
  var cur = block;
  while (true) {
    final nextId = cur.nextSiblingId;
    if (nextId != null) {
      var next = getBlock(state, nextId);
      while (
          next != null && next.type == 'section' && next.firstChildId != null) {
        next = getBlock(state, next.firstChildId!);
      }
      return next;
    }
    final parentId = cur.parentId;
    if (parentId == null) return null;
    final parent = getBlock(state, parentId);
    if (parent == null || parent.type != 'section') return null;
    cur = parent;
  }
}

/// Whether [blockId] ends its holder's flow: no next sibling up through its
/// enclosing sections (a section's content is part of the root's flow).
bool _isFlowLastParagraph(State state, BlockId blockId) {
  var cur = getBlock(state, blockId);
  while (cur != null) {
    if (cur.nextSiblingId != null) return false;
    final parentId = cur.parentId;
    if (parentId == null) return true;
    final parent = getBlock(state, parentId);
    if (parent == null || parent.type != 'section') return true;
    cur = parent;
  }
  return false;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _collectSubtreeIds(State state, BlockId rootId, Set<BlockId> out) {
  if (out.contains(rootId)) return;
  final block = getBlock(state, rootId);
  if (block == null) return;
  out.add(rootId);
  var current = block.firstChildId;
  while (current != null) {
    if (out.contains(current)) break;
    _collectSubtreeIds(state, current, out);
    final c = getBlock(state, current);
    current = c?.nextSiblingId;
  }
}
