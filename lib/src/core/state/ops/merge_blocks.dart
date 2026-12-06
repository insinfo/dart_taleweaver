/// Merge two adjacent leaf siblings into one block.
///
/// Port of `ops/merge-blocks.ts` (+ `joinWithNext`, `flow-ops.ts`).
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

/// Pre-computed mutation plan for [mergeAdjacentBlocksInTx] (plain data): the
/// two blocks + their tree.
class MergeBlocksPlan {
  final BlockId leftId;
  final BlockId rightId;
  final ResolvedBlockKind kind;

  const MergeBlocksPlan({
    required this.leftId,
    required this.rightId,
    required this.kind,
  });
}

/// [mergeAdjacentBlocks]' result: the surviving block R (the caret's home).
class MergeBlocksResult extends OperationResult {
  final BlockId survivorId;

  const MergeBlocksResult({
    required super.state,
    required super.dirtyIds,
    required this.survivorId,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Merge two adjacent leaf siblings (Word): delete ¶L. The survivor is R —
/// the paragraph whose ¶ now ends the joined content `[...L, ...R]`; L leaves
/// the read model. L's type + attrs + ¶ character props (`markAttrs`) are
/// written onto R as a key-wise diff (Google Docs / Quill: the first
/// paragraph's formatting wins — which also covers an empty R), except when L
/// is an EMPTY DEFAULT paragraph: it is removed and R keeps its formatting.
/// R keeps its id, its ¶ and the ¶'s tracked-change keys
/// (`Block.breakSuggestion`); ¶L's keys go with it.
///
/// Throws if either block does not exist, `leftId == rightId`, either is a
/// container, they have different parents, or they are not adjacent siblings.
///
/// Composition: [mergeAdjacentBlocksInTx] runs inside a caller's transaction.
MergeBlocksResult mergeAdjacentBlocks(
  State state,
  BlockId leftId,
  BlockId rightId, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final plan = planMergeAdjacentBlocks(state, leftId, rightId);
  final r = applyOperation(state, (doc) {
    mergeAdjacentBlocksInTx(doc, plan, customEquals: customEquals);
  });
  return MergeBlocksResult(
    state: r.state,
    dirtyIds: r.dirtyIds,
    survivorId: plan.rightId,
  );
}

/// Applies a pre-computed [MergeBlocksPlan] inside an already-open
/// transaction (it does NOT open one). Reads both blocks' LIVE entries, so it
/// composes after prior in-tx ops on either block.
void mergeAdjacentBlocksInTx(
  TwDoc doc,
  MergeBlocksPlan plan, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  joinWithNextInTx(doc, plan.leftId, plan.kind, customEquals: customEquals);
}

/// MERGE [leftId] with the text block after it (port of `joinWithNext`,
/// `flow-ops.ts`, on the Dart block tree): delete ¶L. The survivor is R, L's
/// next sibling, holding `[...L, ...R]` (adjacent equal-attrs runs read as
/// one); L is removed from its tree and R takes L's place in the sibling
/// chain. The merge-formatting rule ([applyJoinFormattingInTx]) writes L's
/// type + attrs + `markAttrs` onto R unless L is an EMPTY DEFAULT paragraph.
/// R keeps its ¶'s tracked-change keys. Returns R's id, or null when nothing
/// merged (L is not a text leaf, or no text leaf follows it in its parent).
/// MUST run inside a transaction.
BlockId? joinWithNextInTx(
  TwDoc doc,
  BlockId leftId,
  ResolvedBlockKind kind, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final leftMap = _getMap(doc, leftId, kind);
  final leftContent = leftMap?[BlockFields.inlineContent];
  if (leftMap == null || leftContent is! InlineContent) return null;
  final rightIdVal = leftMap[BlockFields.nextSiblingId];
  if (rightIdVal is! String) return null;
  final rightId = BlockId(rightIdVal);
  final rightMap = _getMap(doc, rightId, kind);
  final rightContent = rightMap?[BlockFields.inlineContent];
  if (rightMap == null ||
      rightContent is! InlineContent ||
      rightMap[BlockFields.firstChildId] is String) {
    return null;
  }

  rightMap[BlockFields.inlineContent] = InlineContent(mergeAdjacentTextItems(
    [...leftContent.items, ...rightContent.items],
    customEquals: customEquals,
  ));
  applyJoinFormattingInTx(rightMap, leftMap,
      leftLength: inlineContentLength(leftContent));
  doc.markDirty(rightId.value);

  // R takes L's place in the sibling chain.
  final prevId = leftMap[BlockFields.prevSiblingId];
  if (prevId is String) {
    rightMap[BlockFields.prevSiblingId] = prevId;
    final prevMap = _getMap(doc, BlockId(prevId), kind);
    if (prevMap != null) {
      prevMap[BlockFields.nextSiblingId] = rightId.value;
      doc.markDirty(prevId);
    }
  } else {
    rightMap.remove(BlockFields.prevSiblingId);
    final parentId = leftMap[BlockFields.parentId];
    if (parentId is String) {
      final parentMap = _getMap(doc, BlockId(parentId), kind);
      if (parentMap != null) {
        parentMap[BlockFields.firstChildId] = rightId.value;
        doc.markDirty(parentId);
      }
    }
  }

  _deleteFromTree(doc, leftId, kind);
  return rightId;
}

/// The merge-formatting rule of a join (port of `joinWithNext`'s `lWins`,
/// Google Docs / Quill): the FIRST paragraph's formatting wins — L's type,
/// attrs and ¶ character props (`markAttrs`) are written onto the survivor
/// (raw block maps, inside an open transaction) key-wise, the survivor's keys
/// L lacks cleared — except when L is an EMPTY DEFAULT paragraph (a plain
/// `paragraph` with no block attrs and [leftLength] 0): then the survivor
/// keeps its own formatting. The survivor's ¶ keys are never touched.
void applyJoinFormattingInTx(
  Map<String, dynamic> survivor,
  Map<String, dynamic> left, {
  required int leftLength,
}) {
  final lType = left[BlockFields.type];
  final lAttrs = _attrsRecord(left[BlockFields.attrs]);
  final lWins = leftLength > 0 ||
      (lType ?? 'paragraph') != 'paragraph' ||
      lAttrs.isNotEmpty;
  if (!lWins) return;
  if (lType is String && survivor[BlockFields.type] != lType) {
    survivor[BlockFields.type] = lType;
  }
  survivor[BlockFields.attrs] = lAttrs;
  final lMark = _attrsRecord(left[BlockFields.markAttrs]);
  if (lMark.isEmpty) {
    survivor.remove(BlockFields.markAttrs);
  } else {
    survivor[BlockFields.markAttrs] = Map<String, dynamic>.unmodifiable(lMark);
  }
}

/// A raw attrs bag as a plain record (null values dropped, as
/// `diffWriteAttrs`).
Map<String, dynamic> _attrsRecord(Object? raw) {
  if (raw is! Map) return <String, dynamic>{};
  return <String, dynamic>{
    for (final e in raw.entries)
      if (e.value != null) e.key as String: e.value,
  };
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

/// Validate the requested merge against the pre-mutation [state] and produce
/// a [MergeBlocksPlan]. Throws on every condition [mergeAdjacentBlocks] lists.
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
    throw StateError('mergeAdjacentBlocks: blocks "$leftId" and "$rightId" '
        'have different parents ("${left.parentId}" vs "${right.parentId}")');
  }

  if (left.nextSiblingId != rightId || right.prevSiblingId != leftId) {
    throw StateError('mergeAdjacentBlocks: blocks "$leftId" and "$rightId" '
        'are not adjacent siblings');
  }

  if (left.parentId == null) {
    throw StateError('mergeAdjacentBlocks: blocks have null parent');
  }

  assertSameTree(state, leftId, rightId, opName: 'mergeAdjacentBlocks');

  return MergeBlocksPlan(leftId: leftId, rightId: rightId, kind: kind);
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
/// rule when a paragraph follows ([joinWithNextInTx]: the NEXT paragraph
/// survives with its id, ¶ and keys, holding [ownerId]'s content first, and
/// takes [ownerId]'s formatting unless that is an empty default paragraph);
/// an EMPTY paragraph before an object that does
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
      survivorId: joined.survivorId,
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
      survivorId: r.survivorId,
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
