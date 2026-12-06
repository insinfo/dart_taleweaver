/// Delete the content within a Span (text, object endpoints, intervening
/// containers/tables, bookmark-aware).
///
/// Port of `ops/delete-range.ts`.
library;

import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../bookmarks.dart';
import '../embed_content_cascade.dart';
import '../grapheme_snap.dart';
import '../inline_content.dart';
import '../span_iteration.dart';
import '../state.dart';
import '../tw_doc.dart';
import 'merge_blocks.dart' show applyJoinFormattingInTx;

// ---------------------------------------------------------------------------
// Plan
// ---------------------------------------------------------------------------

/// Pre-computed mutation plan for [deleteRangeInTx].
sealed class DeleteRangePlan {
  const DeleteRangePlan();
}

class SameBlockDeletePlan extends DeleteRangePlan {
  final ResolvedBlockKind kind;
  final BlockId blockId;
  final List<InlineItem> mergedItems;
  final Set<BlockId> embedContentIds;

  /// The grapheme-snapped seam the delete leaves (TS `anchorOffset`): the
  /// span start WIDENED over a removed bookmark's start marker just before it
  /// (`bookmarkDeletionSpan`), so it is valid in [mergedItems].
  final int anchorOffset;

  const SameBlockDeletePlan({
    required this.kind,
    required this.blockId,
    required this.mergedItems,
    required this.embedContentIds,
    this.anchorOffset = 0,
  });
}

class CrossBlockDeletePlan extends DeleteRangePlan {
  final ResolvedBlockKind kind;

  /// Surviving block ID when at least one endpoint is a text block: the FOCUS
  /// when it is text (Word: the last ¶ the span needs — ¶A and the crossed ¶s
  /// are deleted), else the anchor (an object end has no text side). Null
  /// when both endpoints are object blocks and all covered blocks are removed.
  final BlockId? survivorId;
  final BlockId? prevSurvivorId;
  final BlockId? nextSurvivorId;
  final BlockId parentId;
  final List<InlineItem> mergedItems;
  final List<BlockId> deleteIds;
  final Set<BlockId> embedContentIds;

  /// Text-to-text spans: the anchor, whose ¶ is deleted — the merge-formatting
  /// rule ([applyJoinFormattingInTx]) writes its type + attrs + `markAttrs`
  /// onto the surviving focus unless the anchor is left an empty DEFAULT
  /// paragraph ([joinedAnchorLength] 0). The focus keeps its own ¶ keys.
  final BlockId? joinedAnchorId;

  /// The anchor's remaining length (`[0, anchor.offset)`) after the cut.
  final int joinedAnchorLength;

  /// Backwards-compatible getters for anchor/focus/intervening.
  BlockId get anchorId => survivorId ?? deleteIds.first;
  BlockId get focusId => deleteIds.last;

  const CrossBlockDeletePlan({
    required this.kind,
    required this.survivorId,
    required this.prevSurvivorId,
    required this.nextSurvivorId,
    required this.parentId,
    required this.mergedItems,
    required this.deleteIds,
    required this.embedContentIds,
    this.joinedAnchorId,
    this.joinedAnchorLength = 0,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Delete the content within [span].
///
/// Cross-block text-to-text spans delete ¶A and every crossed ¶: the FOCUS
/// block survives (its id, ¶ and tracked-change keys) holding
/// `anchor[0, anchor.offset) ⊕ focus[focus.offset..)`, and the merge-formatting
/// rule runs once — the anchor's type + attrs + `markAttrs` are written onto
/// the focus unless the anchor is left an empty DEFAULT paragraph (Google
/// Docs / Quill; port of `deleteRange`, `delete-range.ts`). Supports object
/// endpoints (`isObjectBlock`: removed whole, no join) and intervening
/// containers/tables (deleting their entire subtrees), and keeps
/// partially-covered bookmarks intact.
OperationResult deleteRange(
  State state,
  Span span, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  if (span.anchor.blockId == span.focus.blockId &&
      span.anchor.offset == span.focus.offset) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final plan = planDeleteRange(state, span, customEquals: customEquals);
  if (plan == null) {
    return OperationResult(state: state, dirtyIds: {});
  }

  return applyOperation(state, (doc) {
    deleteRangeInTx(doc, plan);
  });
}

/// THE span a deletion — and a copy (`extractFragment`) — of [span] acts on
/// (Word): [span] normalized, widened over the markers just outside it of the
/// bookmarks it covers ALL the content of ([bookmarksRemovedBy], one
/// computation over every block of the span), with that removed set. So the
/// seam (and the caret) is where a removed start marker was, and a cut of
/// exactly a bookmark's text carries the pair. A collapsed span is returned
/// normalized with nothing removed. O(span).
///
/// Port of `bookmarkDeletionSpan` (`delete-range.ts`).
({Span span, Set<String> removed}) bookmarkDeletionSpan(
    State state, Span span) {
  final n = normalizeSpan(state, span);
  if (positionsEqual(n.anchor, n.focus)) {
    return (span: n, removed: <String>{});
  }
  final removed = bookmarksRemovedBy([
    for (final r in iterateSpan(state, n))
      DeletedPart(
        items: r.block.inlineContent?.items ?? const [],
        from: r.rangeStart,
        to: r.rangeEnd,
      ),
  ]);
  if (removed.isEmpty) return (span: n, removed: removed);
  List<InlineItem> itemsOf(BlockId id) =>
      resolveBlock(state, id)?.block.inlineContent?.items ?? const [];
  final from = widenOverBookmarkMarkers(
      itemsOf(n.anchor.blockId), n.anchor.offset, 'backward', removed);
  final to = widenOverBookmarkMarkers(
      itemsOf(n.focus.blockId), n.focus.offset, 'forward', removed);
  return (
    span: Span(
      anchor: Position(blockId: n.anchor.blockId, offset: from),
      focus: Position(blockId: n.focus.blockId, offset: to),
    ),
    removed: removed,
  );
}

/// Where a direct [deleteRange] of [span] leaves the caret — the seam, where
/// the surviving text joins: within one block the span start; cross-block
/// (end block, start offset) — the end block survives; an OBJECT endpoint
/// (removed whole) has no text side, so an object start gives (end block, 0),
/// an object end the start position, two object endpoints the first text block
/// after the span. A removed bookmark's marker just before the cut goes with
/// it. Null only when two object endpoints have no text block after them.
Position? deleteRangeSeam(State state, Span span) {
  final normalized = normalizeSpan(state, span);
  final anchor = resolveBlock(state, normalized.anchor.blockId)?.block;
  final focus = resolveBlock(state, normalized.focus.blockId)?.block;
  if (anchor == null || focus == null) return null;

  if (anchor.id == focus.id) {
    if (anchor.inlineContent == null) return firstTextAfter(state, anchor.id);
    final items = anchor.inlineContent!.items;
    final removed = bookmarksRemovedBy([
      DeletedPart(
        items: items,
        from: normalized.anchor.offset,
        to: normalized.focus.offset,
        id: anchor.id.value,
      ),
    ]);
    final deletedUnits = unitsDeletedBy(
      items,
      normalized.anchor.offset,
      normalized.focus.offset,
      removed,
    );
    final deletedBefore =
        deletedUnits.where((u) => u < normalized.anchor.offset).length;
    return Position(
      blockId: anchor.id,
      offset: normalized.anchor.offset - deletedBefore,
    );
  }

  if (anchor.inlineContent != null && focus.inlineContent != null) {
    // The focus survives; the seam follows the anchor's remaining prefix.
    var offset = normalized.anchor.offset;
    try {
      final plan = planDeleteRange(state, normalized);
      if (plan is CrossBlockDeletePlan && plan.joinedAnchorId != null) {
        offset = plan.joinedAnchorLength;
      }
    } on StateError {
      // An undeletable span: the caller refuses it; the plain offset stands.
    }
    return Position(blockId: focus.id, offset: offset);
  }
  if (anchor.inlineContent != null) {
    return Position(blockId: anchor.id, offset: normalized.anchor.offset);
  }
  if (focus.inlineContent != null) {
    return Position(blockId: focus.id, offset: 0);
  }
  return firstTextAfter(state, focus.id);
}

void deleteRangeInTx(TwDoc doc, DeleteRangePlan plan) {
  if (!doc.inTransaction) {
    throw StateError('deleteRange: must be called inside Y.Doc.transact');
  }
  if (plan is SameBlockDeletePlan) {
    final map = _getMap(doc, plan.blockId, plan.kind);
    if (map != null) {
      map[BlockFields.inlineContent] = InlineContent(plan.mergedItems);
      doc.markDirty(plan.blockId.value);
    }
    for (final id in plan.embedContentIds) {
      doc.deleteEmbedContent(id.value);
    }
  } else if (plan is CrossBlockDeletePlan) {
    if (plan.survivorId != null) {
      final survivorMap = _getMap(doc, plan.survivorId!, plan.kind);
      if (survivorMap != null) {
        survivorMap[BlockFields.inlineContent] =
            InlineContent(plan.mergedItems);
        if (plan.prevSurvivorId != null) {
          survivorMap[BlockFields.prevSiblingId] = plan.prevSurvivorId!.value;
        } else {
          survivorMap.remove(BlockFields.prevSiblingId);
        }
        if (plan.nextSurvivorId != null) {
          survivorMap[BlockFields.nextSiblingId] = plan.nextSurvivorId!.value;
        } else {
          survivorMap.remove(BlockFields.nextSiblingId);
        }
        final joinedAnchor = plan.joinedAnchorId == null
            ? null
            : _getMap(doc, plan.joinedAnchorId!, plan.kind);
        if (joinedAnchor != null) {
          applyJoinFormattingInTx(survivorMap, joinedAnchor,
              leftLength: plan.joinedAnchorLength);
        }
        doc.markDirty(plan.survivorId!.value);
      }

      // Only links that change are written (an untouched neighbour or
      // parent stays clean — upstream dirties exactly the rewired blocks).
      void link(Map<String, dynamic>? map, BlockId id, String field) {
        if (map == null || map[field] == plan.survivorId!.value) return;
        map[field] = plan.survivorId!.value;
        doc.markDirty(id.value);
      }

      if (plan.prevSurvivorId != null) {
        link(_getMap(doc, plan.prevSurvivorId!, plan.kind),
            plan.prevSurvivorId!, BlockFields.nextSiblingId);
      } else {
        link(_getMap(doc, plan.parentId, plan.kind), plan.parentId,
            BlockFields.firstChildId);
      }

      if (plan.nextSurvivorId != null) {
        link(_getMap(doc, plan.nextSurvivorId!, plan.kind),
            plan.nextSurvivorId!, BlockFields.prevSiblingId);
      } else {
        link(_getMap(doc, plan.parentId, plan.kind), plan.parentId,
            BlockFields.lastChildId);
      }
    } else {
      // No survivor: link prevSurvivorId <-> nextSurvivorId directly.
      if (plan.prevSurvivorId != null) {
        final prevMap = _getMap(doc, plan.prevSurvivorId!, plan.kind);
        if (prevMap != null) {
          if (plan.nextSurvivorId != null) {
            prevMap[BlockFields.nextSiblingId] = plan.nextSurvivorId!.value;
          } else {
            prevMap.remove(BlockFields.nextSiblingId);
          }
          doc.markDirty(plan.prevSurvivorId!.value);
        }
      } else {
        final parentMap = _getMap(doc, plan.parentId, plan.kind);
        if (parentMap != null) {
          if (plan.nextSurvivorId != null) {
            parentMap[BlockFields.firstChildId] = plan.nextSurvivorId!.value;
          } else {
            parentMap.remove(BlockFields.firstChildId);
          }
          doc.markDirty(plan.parentId.value);
        }
      }

      if (plan.nextSurvivorId != null) {
        final nextMap = _getMap(doc, plan.nextSurvivorId!, plan.kind);
        if (nextMap != null) {
          if (plan.prevSurvivorId != null) {
            nextMap[BlockFields.prevSiblingId] = plan.prevSurvivorId!.value;
          } else {
            nextMap.remove(BlockFields.prevSiblingId);
          }
          doc.markDirty(plan.nextSurvivorId!.value);
        }
      } else {
        final parentMap = _getMap(doc, plan.parentId, plan.kind);
        if (parentMap != null) {
          if (plan.prevSurvivorId != null) {
            parentMap[BlockFields.lastChildId] = plan.prevSurvivorId!.value;
          } else {
            parentMap.remove(BlockFields.lastChildId);
          }
          doc.markDirty(plan.parentId.value);
        }
      }
    }

    for (final id in plan.deleteIds) {
      _deleteFromTree(doc, id, plan.kind);
    }

    for (final id in plan.embedContentIds) {
      doc.deleteEmbedContent(id.value);
    }
  }
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

void assertDeleteRangeEndpoints(State state, Span span) {
  final sameBlock = span.anchor.blockId == span.focus.blockId;
  final rawAnchor = resolveBlock(state, span.anchor.blockId)?.block;
  if (rawAnchor == null) {
    throw StateError(
      sameBlock
          ? 'deleteRange: block "${span.anchor.blockId}" not found'
          : 'deleteRange: anchor block "${span.anchor.blockId}" not found',
    );
  }
  if (!_isTextOrObject(rawAnchor)) {
    throw StateError(
      sameBlock
          ? 'deleteRange: block "${span.anchor.blockId}" is a container, not a leaf'
          : 'deleteRange: anchor block "${span.anchor.blockId}" is a container, not a leaf',
    );
  }
  if (!sameBlock) {
    final rawFocus = resolveBlock(state, span.focus.blockId)?.block;
    if (rawFocus == null) {
      throw StateError(
          'deleteRange: focus block "${span.focus.blockId}" not found');
    }
    if (!_isTextOrObject(rawFocus)) {
      throw StateError(
        'deleteRange: focus block "${span.focus.blockId}" is a container, not a leaf',
      );
    }
  }
}

void _collectSubtreeIds(
  State state,
  Block root,
  List<BlockId> outIds,
  Set<BlockId> embedContentIds,
) {
  outIds.add(root.id);
  if (root.inlineContent != null) {
    collectEmbedContentSubtreeFromInlineContent(
      state,
      root.inlineContent!,
      embedContentIds,
    );
  }
  var childId = root.firstChildId;
  while (childId != null) {
    final child = resolveBlock(state, childId)?.block;
    if (child == null) break;
    _collectSubtreeIds(state, child, outIds, embedContentIds);
    childId = child.nextSiblingId;
  }
}

/// The bookmark markers a cross-block delete KEEPS from a block it removes
/// whole ([root]): every marker whose bookmark is not in [removed], document
/// order (upstream `deleteUnits` keeps them in the flow, so they land at the
/// span's collapse point). An object's own flows (a table's cells) go with it,
/// as upstream's container entry does.
List<InlineItem> _keptMarkersOfSubtree(
  State state,
  Block root,
  Set<String> removed,
) {
  final out = <InlineItem>[];
  void walk(Block block) {
    final content = block.inlineContent;
    if (content != null) {
      for (final it in content.items) {
        final id = bookmarkIdOf(it);
        if (id != null && !removed.contains(id)) out.add(it);
      }
    }
    if (isObjectBlock(block)) return;
    var childId = block.firstChildId;
    while (childId != null) {
      final child = resolveBlock(state, childId)?.block;
      if (child == null) break;
      walk(child);
      childId = child.nextSiblingId;
    }
  }

  walk(root);
  return out;
}

void _collectDeletedPartsFromSubtree(
  State state,
  Block root,
  List<DeletedPart> parts,
) {
  if (root.inlineContent != null) {
    final items = root.inlineContent!.items;
    parts.add(DeletedPart(
      items: items,
      from: 0,
      to: inlineContentLength(root.inlineContent!),
      id: root.id.value,
    ));
  }
  var childId = root.firstChildId;
  while (childId != null) {
    final child = resolveBlock(state, childId)?.block;
    if (child == null) break;
    _collectDeletedPartsFromSubtree(state, child, parts);
    childId = child.nextSiblingId;
  }
}

DeleteRangePlan? planDeleteRange(
  State state,
  Span span, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  assertDeleteRangeEndpoints(state, span);
  final normalized = normalizeSpan(state, span);

  if (normalized.anchor.blockId == normalized.focus.blockId) {
    final resolved = resolveBlock(state, normalized.anchor.blockId)!;
    final block = resolved.block;
    if (block.inlineContent == null) return null;
    final totalLen = inlineContentLength(block.inlineContent!);
    if (normalized.anchor.offset < 0 || normalized.anchor.offset > totalLen) {
      throw StateError(
        'deleteRange: anchor offset ${normalized.anchor.offset} out of range '
        '[0, $totalLen] for block "${normalized.anchor.blockId}"',
      );
    }
    if (normalized.focus.offset < 0 || normalized.focus.offset > totalLen) {
      throw StateError(
        'deleteRange: focus offset ${normalized.focus.offset} out of range '
        '[0, $totalLen] for block "${normalized.anchor.blockId}"',
      );
    }
    if (normalized.anchor.offset == normalized.focus.offset) return null;

    final items = block.inlineContent!.items;
    // Widen over the removed bookmarks' edge markers (TS
    // `bookmarkDeletionSpan`), then snap the range OUT to grapheme boundaries
    // ONCE; every later step uses it.
    final wide = bookmarkDeletionSpan(state, normalized);
    final (startOffset, endOffset) =
        snapRange(items, wide.span.anchor.offset, wide.span.focus.offset);
    final removedBookmarks = wide.removed;

    final res = deleteKeepingBookmarksItems(
      items,
      startOffset,
      endOffset,
      removedBookmarks,
    );
    final merged =
        mergeAdjacentTextItems(res.remaining, customEquals: customEquals);

    final embedContentIds = <BlockId>{};
    collectEmbedContentSubtreeFromInlineContent(
      state,
      InlineContent(res.deleted),
      embedContentIds,
    );

    return SameBlockDeletePlan(
      kind: resolved.kind,
      blockId: block.id,
      mergedItems: merged,
      embedContentIds: embedContentIds,
      anchorOffset: startOffset,
    );
  }

  final anchorResolved = resolveBlock(state, normalized.anchor.blockId)!;
  final anchorBlock = anchorResolved.block;
  final focusBlock = resolveBlock(state, normalized.focus.blockId)!.block;

  if (anchorBlock.parentId != focusBlock.parentId) {
    throw StateError(
      'deleteRange: cross-parent spans are not supported in this phase '
      '(anchor parent="${anchorBlock.parentId}", focus '
      'parent="${focusBlock.parentId}"). Action handlers should decompose '
      'into per-parent operations.',
    );
  }

  final parentId = anchorBlock.parentId;
  if (parentId == null) throw StateError('deleteRange: null parent (corrupt)');

  final anchorLen = anchorBlock.inlineContent == null
      ? 0
      : inlineContentLength(anchorBlock.inlineContent!);
  if (normalized.anchor.offset < 0 || normalized.anchor.offset > anchorLen) {
    throw StateError(
      'deleteRange: anchor offset ${normalized.anchor.offset} out of range '
      '[0, $anchorLen] for block "${normalized.anchor.blockId}"',
    );
  }
  final focusLen = focusBlock.inlineContent == null
      ? 0
      : inlineContentLength(focusBlock.inlineContent!);
  if (normalized.focus.offset < 0 || normalized.focus.offset > focusLen) {
    throw StateError(
      'deleteRange: focus offset ${normalized.focus.offset} out of range '
      '[0, $focusLen] for block "${normalized.focus.blockId}"',
    );
  }
  // Both endpoints snap OUT to grapheme boundaries ONCE (anchor backward,
  // focus forward), so the cuts and the seam agree.
  final anchorCut = anchorBlock.inlineContent == null
      ? 0
      : snapOffset(anchorBlock.inlineContent!.items, normalized.anchor.offset);
  final focusCut = focusBlock.inlineContent == null
      ? 0
      : snapOffset(focusBlock.inlineContent!.items, normalized.focus.offset, 1);

  final interveningBlocks = <Block>[];
  var cur = anchorBlock.nextSiblingId;
  while (cur != null && cur != focusBlock.id) {
    final node = resolveBlock(state, cur)?.block;
    if (node == null) {
      throw StateError('deleteRange: intervening sibling "$cur" not found');
    }
    interveningBlocks.add(node);
    cur = node.nextSiblingId;
  }

  if (cur != focusBlock.id) {
    throw StateError('deleteRange: focus not reachable from anchor');
  }

  // Collect deleted parts for bookmark removal analysis.
  final deletedParts = <DeletedPart>[];
  if (anchorBlock.inlineContent != null) {
    deletedParts.add(DeletedPart(
      items: anchorBlock.inlineContent!.items,
      from: anchorCut,
      to: inlineContentLength(anchorBlock.inlineContent!),
      id: anchorBlock.id.value,
    ));
  } else {
    _collectDeletedPartsFromSubtree(state, anchorBlock, deletedParts);
  }
  for (final mid in interveningBlocks) {
    _collectDeletedPartsFromSubtree(state, mid, deletedParts);
  }
  if (focusBlock.inlineContent != null) {
    deletedParts.add(DeletedPart(
      items: focusBlock.inlineContent!.items,
      from: 0,
      to: focusCut,
      id: focusBlock.id.value,
    ));
  } else {
    _collectDeletedPartsFromSubtree(state, focusBlock, deletedParts);
  }
  final removedBookmarks = bookmarksRemovedBy(deletedParts);

  // ONE removed set for the whole span: a marker of a surviving bookmark in a
  // block removed whole (an object endpoint, a crossed block) is kept at the
  // collapse point, as upstream `deleteUnits` keeps it in the flow.
  final keptMarkers = <InlineItem>[
    if (anchorBlock.inlineContent == null)
      ..._keptMarkersOfSubtree(state, anchorBlock, removedBookmarks),
    for (final mid in interveningBlocks)
      ..._keptMarkersOfSubtree(state, mid, removedBookmarks),
    if (focusBlock.inlineContent == null)
      ..._keptMarkersOfSubtree(state, focusBlock, removedBookmarks),
  ];

  final deleteIds = <BlockId>[];
  final embedContentIds = <BlockId>{};

  for (final mid in interveningBlocks) {
    _collectSubtreeIds(state, mid, deleteIds, embedContentIds);
  }

  final anchorIsText = anchorBlock.inlineContent != null;
  final focusIsText = focusBlock.inlineContent != null;

  if (anchorIsText && focusIsText) {
    // The FOCUS survives holding [anchorRemaining, focusRemaining]: ¶A and
    // the crossed ¶s are deleted (port of `deleteRangeInTx` + `joinWithNext`).
    final aItems = anchorBlock.inlineContent!.items;
    final aLen = inlineContentLength(anchorBlock.inlineContent!);
    final aRes = deleteKeepingBookmarksItems(
      aItems,
      anchorCut,
      aLen,
      removedBookmarks,
    );
    final fItems = focusBlock.inlineContent!.items;
    final fRes = deleteKeepingBookmarksItems(
      fItems,
      0,
      focusCut,
      removedBookmarks,
    );
    collectEmbedContentSubtreeFromInlineContent(
        state, InlineContent(aRes.deleted), embedContentIds);
    collectEmbedContentSubtreeFromInlineContent(
        state, InlineContent(fRes.deleted), embedContentIds);
    deleteIds.add(anchorBlock.id);

    final mergedItems = mergeAdjacentTextItems(
      [...aRes.remaining, ...keptMarkers, ...fRes.remaining],
      customEquals: customEquals,
    );
    return CrossBlockDeletePlan(
      kind: anchorResolved.kind,
      survivorId: focusBlock.id,
      prevSurvivorId: anchorBlock.prevSiblingId,
      nextSurvivorId: focusBlock.nextSiblingId,
      parentId: parentId,
      mergedItems: mergedItems,
      deleteIds: deleteIds,
      embedContentIds: embedContentIds,
      joinedAnchorId: anchorBlock.id,
      joinedAnchorLength: inlineContentLength(InlineContent(aRes.remaining)),
    );
  }

  if (anchorIsText && !focusIsText) {
    // Anchor survives with its kept prefix; focus object subtree is deleted.
    final aItems = anchorBlock.inlineContent!.items;
    final aLen = inlineContentLength(anchorBlock.inlineContent!);
    final aRes = deleteKeepingBookmarksItems(
      aItems,
      anchorCut,
      aLen,
      removedBookmarks,
    );
    collectEmbedContentSubtreeFromInlineContent(
        state, InlineContent(aRes.deleted), embedContentIds);
    _collectSubtreeIds(state, focusBlock, deleteIds, embedContentIds);
    final mergedItems = mergeAdjacentTextItems(
        [...aRes.remaining, ...keptMarkers],
        customEquals: customEquals);
    return CrossBlockDeletePlan(
      kind: anchorResolved.kind,
      survivorId: anchorBlock.id,
      prevSurvivorId: anchorBlock.prevSiblingId,
      nextSurvivorId: focusBlock.nextSiblingId,
      parentId: parentId,
      mergedItems: mergedItems,
      deleteIds: deleteIds,
      embedContentIds: embedContentIds,
    );
  }

  if (!anchorIsText && focusIsText) {
    // Focus survives with its kept suffix; anchor object subtree is deleted.
    _collectSubtreeIds(state, anchorBlock, deleteIds, embedContentIds);
    final fItems = focusBlock.inlineContent!.items;
    final fRes = deleteKeepingBookmarksItems(
      fItems,
      0,
      focusCut,
      removedBookmarks,
    );
    collectEmbedContentSubtreeFromInlineContent(
        state, InlineContent(fRes.deleted), embedContentIds);
    final mergedItems = mergeAdjacentTextItems(
        [...keptMarkers, ...fRes.remaining],
        customEquals: customEquals);
    return CrossBlockDeletePlan(
      kind: anchorResolved.kind,
      survivorId: focusBlock.id,
      prevSurvivorId: anchorBlock.prevSiblingId,
      nextSurvivorId: focusBlock.nextSiblingId,
      parentId: parentId,
      mergedItems: mergedItems,
      deleteIds: deleteIds,
      embedContentIds: embedContentIds,
    );
  }

  // Both endpoints are objects: delete anchor, intervening, and focus whole.
  _collectSubtreeIds(state, anchorBlock, deleteIds, embedContentIds);
  _collectSubtreeIds(state, focusBlock, deleteIds, embedContentIds);
  return CrossBlockDeletePlan(
    kind: anchorResolved.kind,
    survivorId: null,
    prevSurvivorId: anchorBlock.prevSiblingId,
    nextSurvivorId: focusBlock.nextSiblingId,
    parentId: parentId,
    mergedItems: const [],
    deleteIds: deleteIds,
    embedContentIds: embedContentIds,
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

Map<String, dynamic>? _getMap(TwDoc doc, BlockId id, ResolvedBlockKind kind) {
  switch (kind) {
    case ResolvedBlockKind.main:
      return doc.getBlockMap(id.value);
    case ResolvedBlockKind.embed:
      return doc.getEmbedContentMap(id.value);
    case ResolvedBlockKind.template:
      return doc.getTemplateContentMap(id.value);
  }
}

/// A span endpoint `deleteRange` accepts: a text leaf, or an object
/// (`isObjectBlock`) covered whole. A section / row / cell / the document is
/// never an endpoint, even when childless.
bool _isTextOrObject(Block block) =>
    (block.inlineContent != null && block.firstChildId == null) ||
    (isObjectBlock(block) &&
        !const {'document', 'section', 'table-row', 'table-cell'}
            .contains(block.type));

void _deleteFromTree(TwDoc doc, BlockId id, ResolvedBlockKind kind) {
  switch (kind) {
    case ResolvedBlockKind.main:
      doc.deleteBlock(id.value);
    case ResolvedBlockKind.embed:
      doc.deleteEmbedContent(id.value);
    case ResolvedBlockKind.template:
      doc.deleteTemplateContent(id.value);
  }
}
