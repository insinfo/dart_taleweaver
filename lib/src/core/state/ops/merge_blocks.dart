/// Merge two adjacent leaf siblings into one block.
///
/// Port of `ops/merge-blocks.ts`.
library;

import '../assert_same_tree.dart';
import '../attrs.dart';
import '../block_id.dart';
import '../block_schema.dart';
import '../break_suggestions.dart';
import '../break_tags.dart';
import '../inline_content.dart';
import '../paragraph_neighbour.dart';
import '../state.dart';
import '../suggestions.dart';
import '../tw_doc.dart';
import 'merge_section.dart';
import 'remove_block.dart';

// ---------------------------------------------------------------------------
// Plan
// ---------------------------------------------------------------------------

class MergeBlocksPlan {
  final BlockId leftId;
  final BlockId rightId;
  final ResolvedBlockKind kind;
  final BlockId parentId;
  final BlockId? rightNextId;

  const MergeBlocksPlan({
    required this.leftId,
    required this.rightId,
    required this.kind,
    required this.parentId,
    this.rightNextId,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Merge two adjacent leaf siblings into one block. Left wins.
OperationResult mergeAdjacentBlocks(
  State state,
  BlockId leftId,
  BlockId rightId, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final plan = planMergeAdjacentBlocks(state, leftId, rightId);
  return applyOperation(state, (doc) {
    mergeAdjacentBlocksInTx(doc, plan, customEquals: customEquals);
  });
}

void mergeAdjacentBlocksInTx(
  TwDoc doc,
  MergeBlocksPlan plan, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final leftMap = _getMap(doc, plan.leftId, plan.kind);
  final rightMap = _getMap(doc, plan.rightId, plan.kind);
  if (leftMap == null || rightMap == null) return;

  final leftItems = (leftMap[BlockFields.inlineContent] as InlineContent).items;
  final rightItems =
      (rightMap[BlockFields.inlineContent] as InlineContent).items;

  final merged = mergeAdjacentTextItems(
    [...leftItems, ...rightItems],
    customEquals: customEquals,
  );

  leftMap[BlockFields.inlineContent] = InlineContent(merged);
  leftMap[BlockFields.nextSiblingId] = plan.rightNextId?.value;
  // ¶L is deleted (its tracked-change keys with it); the merged paragraph ends
  // with ¶R, so the survivor takes R's keys.
  takeBreakSuggestionOf(leftMap, rightMap);
  doc.markDirty(plan.leftId.value);

  if (plan.rightNextId != null) {
    final nextMap = _getMap(doc, plan.rightNextId!, plan.kind);
    if (nextMap != null) {
      nextMap[BlockFields.prevSiblingId] = plan.leftId.value;
      doc.markDirty(plan.rightNextId!.value);
    }
  } else {
    final parentMap = _getMap(doc, plan.parentId, plan.kind);
    if (parentMap != null) {
      parentMap[BlockFields.lastChildId] = plan.leftId.value;
      doc.markDirty(plan.parentId.value);
    }
  }

  _deleteFromTree(doc, plan.rightId, plan.kind);
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

MergeBlocksPlan planMergeAdjacentBlocks(
  State state,
  BlockId leftId,
  BlockId rightId,
) {
  if (leftId == rightId) {
    throw StateError(
        'mergeAdjacentBlocks: left and right are the same block "$leftId"');
  }

  final leftResolved = resolveBlock(state, leftId);
  if (leftResolved == null) {
    throw StateError('mergeAdjacentBlocks: left block "$leftId" not found');
  }
  final left = leftResolved.block;
  final kind = leftResolved.kind;

  final right = resolveBlock(state, rightId)?.block;
  if (right == null) {
    throw StateError('mergeAdjacentBlocks: right block "$rightId" not found');
  }

  if (left.inlineContent == null || left.firstChildId != null) {
    throw StateError(
        'mergeAdjacentBlocks: left block "$leftId" is a container, not a leaf');
  }
  if (right.inlineContent == null || right.firstChildId != null) {
    throw StateError(
        'mergeAdjacentBlocks: right block "$rightId" is a container, not a leaf');
  }

  if (left.parentId != right.parentId) {
    throw StateError('mergeAdjacentBlocks: blocks have different parents');
  }

  if (left.nextSiblingId != rightId || right.prevSiblingId != leftId) {
    throw StateError('mergeAdjacentBlocks: blocks are not adjacent siblings');
  }

  if (left.parentId == null) {
    throw StateError('mergeAdjacentBlocks: blocks have null parent');
  }

  assertSameTree(state, leftId, rightId, opName: 'mergeAdjacentBlocks');

  return MergeBlocksPlan(
    leftId: leftId,
    rightId: rightId,
    kind: kind,
    parentId: left.parentId!,
    rightNextId: right.nextSiblingId,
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

// ---------------------------------------------------------------------------
// Join suggestion (tracked paragraph-mark deletion)
// ---------------------------------------------------------------------------

/// Result of [markParagraphMarkDeletion].
class JoinSuggestionResult {
  final State state;
  final Set<BlockId> dirtyIds;

  /// Set when ¶L was the author's own pending insertion and was removed for
  /// real instead of being tagged: the surviving block + the caret offset
  /// where the two paragraphs now meet.
  final ({BlockId survivorId, int offset})? removedBoundary;

  const JoinSuggestionResult({
    required this.state,
    required this.dirtyIds,
    this.removedBoundary,
  });

  /// Upstream alias for [state].
  Document get document => state;
}

/// Suggested deletion of ¶[leftBlockId] (Word's tracked ¶ deletion) in one
/// tracked transaction without destroying the block while pending:
/// - author's own pending insertion → removes ¶L for real ([JoinSuggestionResult.removedBoundary]);
/// - live deletion already present (any author) → identity no-op;
/// - ¶ not deletable on the final projection ([markDeletableInFinal]) → identity no-op;
/// - otherwise tags `Block.breakSuggestion.deletionId` + writes a `deletion` [SuggestionRecord].
JoinSuggestionResult markParagraphMarkDeletion(
  State state,
  BlockId leftBlockId,
  SuggestionMintInput input, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final none = JoinSuggestionResult(
    state: state,
    dirtyIds: const {},
    removedBoundary: null,
  );

  final resolved = resolveBlock(state, leftBlockId);
  if (resolved == null) return none;
  final left = resolved.block;
  if (left.inlineContent == null) return none;

  final rule = markDeletionOf(state, left, input.author);
  if (rule == MarkDeletion.keep) return none;

  if (rule == MarkDeletion.remove) {
    // The author's own pending ¶: deleted for real (the merge rule), its
    // spent insertion record with it.
    final insId = left.breakSuggestion?.insertionId;
    final removal =
        deleteParagraphMark(state, left.id, customEquals: customEquals);
    if (!removal.deleted) return none;
    final dirty = <BlockId>{...removal.result.dirtyIds};
    var next = removal.result.state;
    if (insId != null && next.doc.suggestions.containsKey(insId.value)) {
      final cleaned = applyOperation(next, (doc) {
        doc.suggestions.remove(insId.value);
        doc.markDirty(next.rootId.value);
      });
      next = cleaned.state;
      dirty.addAll(cleaned.dirtyIds);
    }
    return JoinSuggestionResult(
      state: next,
      dirtyIds: dirty,
      removedBoundary: removal.survivorId == null
          ? null
          : (survivorId: removal.survivorId!, offset: removal.offset),
    );
  }

  if (!markDeletableInFinal(state, left)) return none;

  final r = applyOperation(state, (doc) {
    writeBreakTagInTx(doc, left.id, deletionTagKey, input.id);
    writeSuggestionRecordInTx(
      doc,
      SuggestionRecord(
        id: input.id,
        kind: 'deletion',
        author: input.author,
        createdAt: input.createdAt,
        order: input.order,
        groupId: input.groupId,
        metadata: input.metadata,
      ),
    );
  });

  return JoinSuggestionResult(
    state: r.state,
    dirtyIds: r.dirtyIds,
    removedBoundary: null,
  );
}

/// Outcome of [deleteParagraphMark].
class ParagraphMarkRemoval {
  final OperationResult result;

  /// Whether ¶owner was deleted (false: invariant I keeps it; `result` is the
  /// identity no-op).
  final bool deleted;

  /// The paragraph the caret goes to when two paragraphs joined (or the
  /// object after a removed empty paragraph), with the caret [offset]; null
  /// when the paragraphs stay separate (a section-end ¶: only the sections
  /// merge).
  final BlockId? survivorId;
  final int offset;

  const ParagraphMarkRemoval({
    required this.result,
    required this.deleted,
    this.survivorId,
    this.offset = 0,
  });
}

/// Delete ¶[ownerId] for real (port of `deleteParagraphMarkInTx`): the merge
/// rule when a paragraph follows (the survivor keeps [ownerId], takes the next
/// paragraph's ¶ and its keys); an EMPTY paragraph before an object that does
/// not follow an object is removed; a section-end ¶ removes the section break
/// (the sections merge). The Dart section break never splits a paragraph, so
/// undoing a suggested break (an insertion reject, the author's own pending
/// break) keeps the boundary paragraphs separate, while a deleted section-end
/// ¶ ([joinParagraphsAtSection], an accepted deletion) also merges them, as
/// upstream's `deleteSectionBreak`. ¶owner's keys go with it. Identity no-op at
/// a flow's last ¶ or when invariant I keeps the ¶.
ParagraphMarkRemoval deleteParagraphMark(
  State state,
  BlockId ownerId, {
  bool joinParagraphsAtSection = false,
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final none = ParagraphMarkRemoval(
    result: OperationResult(state: state, dirtyIds: const {}),
    deleted: false,
  );
  final owner = resolveBlock(state, ownerId)?.block;
  if (owner == null || owner.inlineContent == null) return none;
  final after = blockAfter(state, owner);
  if (after == null) return none;

  if (after.sectionBreak != null) {
    final nextSectionId = after.block.parentId;
    if (nextSectionId == null) return none;
    final cleared = applyOperation(state, (doc) {
      setBreakSuggestionTagInTx(doc, owner.id,
          clearInsertion: true, clearDeletion: true);
    });
    final merged = mergeSectionWithPrevious(cleared.state, nextSectionId);
    final sectionsOnly = ParagraphMarkRemoval(
      result: OperationResult(
        state: merged.state,
        dirtyIds: {...cleared.dirtyIds, ...merged.dirtyIds},
      ),
      deleted: true,
    );
    if (!joinParagraphsAtSection) return sectionsOnly;
    final left = resolveBlock(merged.state, owner.id)?.block;
    final right = resolveBlock(merged.state, after.block.id)?.block;
    if (left == null ||
        right == null ||
        left.inlineContent == null ||
        right.inlineContent == null ||
        left.nextSiblingId != right.id) {
      return sectionsOnly;
    }
    final joined = mergeAdjacentBlocks(merged.state, left.id, right.id,
        customEquals: customEquals);
    return ParagraphMarkRemoval(
      result: OperationResult(
        state: joined.state,
        dirtyIds: {...sectionsOnly.result.dirtyIds, ...joined.dirtyIds},
      ),
      deleted: true,
      survivorId: left.id,
      offset: inlineContentLength(left.inlineContent!),
    );
  }

  final next = after.block;
  if (next.inlineContent != null) {
    if (owner.parentId != next.parentId || owner.nextSiblingId != next.id) {
      return none;
    }
    final joinOffset = inlineContentLength(owner.inlineContent!);
    final r = mergeAdjacentBlocks(state, owner.id, next.id,
        customEquals: customEquals);
    return ParagraphMarkRemoval(
      result: r,
      deleted: true,
      survivorId: owner.id,
      offset: joinOffset,
    );
  }

  // An object follows: only an EMPTY paragraph that does not follow an object
  // goes (invariant I).
  final prevId = owner.prevSiblingId;
  final prev = prevId == null ? null : resolveBlock(state, prevId)?.block;
  if (inlineContentLength(owner.inlineContent!) != 0 ||
      (prev != null && prev.inlineContent == null)) {
    return none;
  }
  final r = removeBlock(state, owner.id);
  if (identical(r.state, state)) return none;
  return ParagraphMarkRemoval(
    result: r,
    deleted: true,
    survivorId: next.id,
    offset: 0,
  );
}
