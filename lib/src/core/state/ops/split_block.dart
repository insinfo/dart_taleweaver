/// Split a block into two adjacent siblings.
///
/// Port of `ops/split-block.ts`.
library;

import '../attrs.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../bookmarks.dart';
import '../break_suggestions.dart';
import '../break_tags.dart';
import '../inline_content.dart';
import '../mark_attrs.dart';
import '../one_shot_attrs.dart';
import '../state.dart';
import '../tw_doc.dart';
import '../suggestions.dart';

// ---------------------------------------------------------------------------
// Plan
// ---------------------------------------------------------------------------

/// The type / attrs written onto the split block B's own entry (the TAIL)
/// after the split.
class SplitTailEntry {
  final String type;
  final ReadonlyAttrs attrs;

  const SplitTailEntry({required this.type, required this.attrs});
}

/// Pre-computed mutation plan for [splitBlockAtPositionInTx] (plain data,
/// read off the pre-mutation snapshot):
///   - [blockId] / [kind] — B, the block split, and its owning tree;
///   - [newBlockId] — the HEAD's fresh id (allocated once, outside the
///     transaction);
///   - [headType] / [headAttrs] / [headMarkAttrs] — the head's entry: B's
///     type + attrs (one-shot attrs per the content rule) and its ¶'s
///     character props;
///   - [tail] — what is written onto B's own entry (type / attrs after the
///     split), or null when B's entry is unchanged;
///   - [offset] — the split offset (marker-bound).
class SplitBlockPlan {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final BlockId newBlockId;
  final String headType;
  final ReadonlyAttrs headAttrs;
  final ReadonlyAttrs? headMarkAttrs;
  final SplitTailEntry? tail;
  final int offset;

  const SplitBlockPlan({
    required this.blockId,
    required this.kind,
    required this.newBlockId,
    required this.headType,
    required this.headAttrs,
    this.headMarkAttrs,
    this.tail,
    required this.offset,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Split a leaf block B at [position] (Word / Quill; port of
/// `splitBlockAtPosition`, `split-block.ts`): a fresh ¶ is inserted at the
/// caret. The NEW ¶ ends the HEAD `[0, k)`, which takes the new id from
/// [allocator] and B's type + attrs; the tail `[k, len)` keeps ¶B — B's id,
/// entry (`markAttrs`, tracked-change keys) and attrs. So Enter at offset 0
/// leaves the new empty paragraph above, and the caret's paragraph (the
/// tail) is always B.
///
/// - One-shot attrs (`listCounterOverride`, `inheritOnSplit: false`) follow
///   the content that carried them: `k > 0` (incl. `k = len`) → moved to the
///   head; `k = 0` on a non-empty B → they stay on B; an empty B → moved to
///   the head (the upper paragraph).
/// - [newType] / [newAttrs] ("style for the following paragraph") apply only
///   at `k = len` — written onto B (the empty tail); the head keeps the
///   original type + attrs. [initAtAnyOffset] applies them at any offset
///   (the Dart-only manual page break, whose tail starts the new page).
/// - The head's ¶ takes the INCLUSIVE formatting at the caret
///   (`markAttrs`): the inclusive keys of the run before the caret (at
///   offset 0, after it); an empty B passes its own ¶'s props.
///
/// The head's id is [OperationResult]-implicit: it is B's `prevSiblingId`
/// after the split (or [SplitBlockPlan.newBlockId] from the planner).
OperationResult splitBlockAtPosition(
  State state,
  Position position,
  IdAllocator allocator, {
  String? newType,
  ReadonlyAttrs? newAttrs,
  bool initAtAnyOffset = false,
}) {
  final plan = planSplitBlockAtPosition(
    state,
    position,
    allocator,
    newType: newType,
    newAttrs: newAttrs,
    initAtAnyOffset: initAtAnyOffset,
  );
  return applyOperation(state, (doc) {
    splitBlockAtPositionInTx(doc, plan);
  });
}

/// Applies a [SplitBlockPlan] inside an already-open transaction. Reads B's
/// LIVE entry (content, previous sibling, parent), so it composes after
/// prior in-tx ops on that block.
void splitBlockAtPositionInTx(TwDoc doc, SplitBlockPlan plan) {
  final yB = _getMap(doc, plan.blockId, plan.kind);
  if (yB == null) {
    throw StateError(
        'splitBlockAtPositionInTx: block "${plan.blockId}" not found');
  }
  final inlineContent = yB[BlockFields.inlineContent] as InlineContent?;
  if (inlineContent == null) {
    throw StateError(
        'splitBlockAtPositionInTx: block "${plan.blockId}" has no inlineContent');
  }
  final parentId = yB[BlockFields.parentId];
  if (parentId is! String) {
    throw StateError(
        'splitBlockAtPositionInTx: block "${plan.blockId}" has no parent');
  }
  if (_getMap(doc, plan.newBlockId, plan.kind) != null) {
    throw StateError(
        'splitBlockAtPositionInTx: id "${plan.newBlockId}" already exists');
  }

  final offset = plan.offset.clamp(0, inlineContentLength(inlineContent));
  final (prefix, suffix) = splitInlineContentAtOffset(inlineContent, offset);
  final prevId = yB[BlockFields.prevSiblingId];

  // The head: a NEW entry before B, ended by the new ¶.
  final headMarkAttrs = plan.headMarkAttrs;
  _setMap(doc, plan.newBlockId, plan.kind, <String, dynamic>{
    BlockFields.type: plan.headType,
    BlockFields.attrs: Map<String, dynamic>.of(plan.headAttrs),
    BlockFields.parentId: parentId,
    if (prevId is String) BlockFields.prevSiblingId: prevId,
    BlockFields.nextSiblingId: plan.blockId.value,
    BlockFields.inlineContent: InlineContent(prefix),
    if (headMarkAttrs != null && headMarkAttrs.isNotEmpty)
      BlockFields.markAttrs: Map<String, dynamic>.of(headMarkAttrs),
  });
  doc.markDirty(plan.newBlockId.value);

  // B: the tail, keeping its id, ¶ and entry.
  yB[BlockFields.inlineContent] = InlineContent(suffix);
  yB[BlockFields.prevSiblingId] = plan.newBlockId.value;
  final tail = plan.tail;
  if (tail != null) {
    yB[BlockFields.type] = tail.type;
    yB[BlockFields.attrs] = Map<String, dynamic>.of(tail.attrs);
  }
  doc.markDirty(plan.blockId.value);

  // Rewire the previous sibling (or the parent's first child).
  if (prevId is String) {
    final prevMap = _getMap(doc, BlockId(prevId), plan.kind);
    if (prevMap != null) {
      prevMap[BlockFields.nextSiblingId] = plan.newBlockId.value;
      doc.markDirty(prevId);
    }
  } else {
    final parentMap = _getMap(doc, BlockId(parentId), plan.kind);
    if (parentMap != null) {
      parentMap[BlockFields.firstChildId] = plan.newBlockId.value;
      doc.markDirty(parentId);
    }
  }
}

/// Split [blockId] at [offset] of its live content with the ORIGINAL id
/// kept on the head and the tail becoming the NEW block [newBlockId] (with
/// [newType] / [newAttrs]); the tail takes the block's ¶ and its
/// tracked-change keys. MUST run inside a transaction.
///
/// Dart-only primitive for the suggested-fragment op
/// (`replaceWithSuggestedFragment`), which grows its new lines BELOW the
/// start block; the editor split ([splitBlockAtPositionInTx]) follows the
/// upstream convention (the tail keeps the id).
void splitOffTailInTx(
  TwDoc doc,
  BlockId blockId,
  ResolvedBlockKind kind,
  int offset, {
  required BlockId newBlockId,
  required String newType,
  required ReadonlyAttrs newAttrs,
}) {
  final yOriginal = _getMap(doc, blockId, kind);
  if (yOriginal == null) {
    throw StateError('splitOffTailInTx: block "$blockId" not found');
  }
  final inlineContent = yOriginal[BlockFields.inlineContent] as InlineContent?;
  final parentId = yOriginal[BlockFields.parentId];
  if (inlineContent == null || parentId is! String) {
    throw StateError('splitOffTailInTx: block "$blockId" is not a leaf');
  }
  final nextId = yOriginal[BlockFields.nextSiblingId];
  final (prefix, suffix) = splitInlineContentAtOffset(inlineContent, offset);

  yOriginal[BlockFields.inlineContent] = InlineContent(prefix);
  yOriginal[BlockFields.nextSiblingId] = newBlockId.value;
  // The new ¶ ends the head; the original ¶ — and its tracked-change keys —
  // now ends the tail.
  final movedBreak = breakSuggestionFromMap(yOriginal);
  yOriginal.remove(BlockFields.breakSuggestion);
  yOriginal.remove(insertionTagKey);
  yOriginal.remove(deletionTagKey);
  doc.markDirty(blockId.value);

  _setMap(doc, newBlockId, kind, <String, dynamic>{
    BlockFields.type: newType,
    BlockFields.attrs: Map<String, dynamic>.of(newAttrs),
    BlockFields.parentId: parentId,
    BlockFields.prevSiblingId: blockId.value,
    if (nextId is String) BlockFields.nextSiblingId: nextId,
    BlockFields.inlineContent: InlineContent(suffix),
    if (movedBreak != null) BlockFields.breakSuggestion: movedBreak,
  });
  doc.markDirty(newBlockId.value);

  if (nextId is String) {
    final nextMap = _getMap(doc, BlockId(nextId), kind);
    if (nextMap != null) {
      nextMap[BlockFields.prevSiblingId] = newBlockId.value;
      doc.markDirty(nextId);
    }
  } else {
    final parentMap = _getMap(doc, BlockId(parentId), kind);
    if (parentMap != null) {
      parentMap[BlockFields.lastChildId] = newBlockId.value;
      doc.markDirty(parentId);
    }
  }
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

/// Validate [position] and produce the [SplitBlockPlan]. Throws on every
/// condition [splitBlockAtPosition] lists. Allocates the head's id once.
SplitBlockPlan planSplitBlockAtPosition(
  State state,
  Position position,
  IdAllocator allocator, {
  String? newType,
  ReadonlyAttrs? newAttrs,
  bool initAtAnyOffset = false,
}) {
  final resolved = resolveBlock(state, position.blockId);
  if (resolved == null) {
    throw StateError(
        'splitBlockAtPosition: block "${position.blockId}" not found');
  }
  final block = resolved.block;
  if (block.inlineContent == null || block.firstChildId != null) {
    throw StateError(
        'splitBlockAtPosition: block "${position.blockId}" is a container, not a leaf');
  }
  if (block.parentId == null) {
    throw StateError('splitBlockAtPosition: root block cannot be split');
  }

  final totalLen = inlineContentLength(block.inlineContent!);
  if (position.offset < 0 || position.offset > totalLen) {
    throw StateError('splitBlockAtPosition: offset out of range');
  }

  // Marker binding: the new ¶ goes after adjacent end markers and before
  // adjacent start markers — a bookmark / comment stays on its text.
  final k =
      splitOffsetBetweenMarkers(block.inlineContent!.items, position.offset);
  final newBlockId = allocator.allocate();

  // One-shot attrs follow the content: they stay on B only at k = 0 of a
  // non-empty B.
  final withoutOneShot = withoutOneShotAttrs(block.attrs, state.doc);
  final oneShotStays = k == 0 && totalLen > 0;
  final headAttrs = oneShotStays ? withoutOneShot : block.attrs;
  final applyInit = initAtAnyOffset || k == totalLen;
  final tailType = (applyInit ? newType : null) ?? block.type;
  final tailAttrs = (applyInit ? newAttrs : null) ??
      (oneShotStays ? block.attrs : withoutOneShot);
  final tail = tailType == block.type && identical(tailAttrs, block.attrs)
      ? null
      : SplitTailEntry(type: tailType, attrs: tailAttrs);

  // The head ¶'s character props (`headMarkAttrs`): inclusive formatting
  // keys of the run before the caret (at offset 0, after it), or the block's
  // own `markAttrs` when empty.
  final isInclusive = inclusiveKeysOf(state.doc);
  final ReadonlyAttrs? headMarkAttrs;
  if (totalLen == 0) {
    headMarkAttrs = block.markAttrs;
  } else if (isInclusive == null) {
    headMarkAttrs = null;
  } else {
    headMarkAttrs = _caretMarkAttrs(block.inlineContent!.items, k, isInclusive);
  }

  return SplitBlockPlan(
    blockId: position.blockId,
    kind: resolved.kind,
    newBlockId: newBlockId,
    headType: block.type,
    headAttrs: headAttrs,
    headMarkAttrs: headMarkAttrs,
    tail: tail,
    offset: k,
  );
}

/// The inclusive formatting of the text run before offset [k] (at 0, after it).
ReadonlyAttrs _caretMarkAttrs(
  List<InlineItem> items,
  int k,
  InclusiveKey isInclusive,
) {
  var pos = 0;
  ReadonlyAttrs? before;
  ReadonlyAttrs? after;
  for (final item in items) {
    final len = item is TextItem ? item.text.length : 1;
    if (item is TextItem) {
      if (pos < k) {
        before = item.attrs;
      } else {
        after ??= item.attrs;
      }
    }
    pos += len;
  }
  return markAttrsOfRun(before ?? after ?? const {}, isInclusive);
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

void _setMap(
    TwDoc doc, BlockId id, ResolvedBlockKind kind, Map<String, dynamic> data) {
  switch (kind) {
    case ResolvedBlockKind.main:
      doc.setBlockMap(id.value, data);
    case ResolvedBlockKind.embed:
      doc.setEmbedContentMap(id.value, data);
    case ResolvedBlockKind.template:
      doc.setTemplateContentMap(id.value, data);
  }
}

// ---------------------------------------------------------------------------
// splitWithSuggestion
// ---------------------------------------------------------------------------

OperationResult splitWithSuggestion(State state, Position position,
    IdAllocator allocator, SuggestionMintInput input,
    [Map<String, dynamic>? newBlockInit]) {
  final plan = planSplitBlockAtPosition(state, position, allocator,
      newType: newBlockInit?['type'] as String?,
      newAttrs: newBlockInit?['attrs'] as ReadonlyAttrs?,
      initAtAnyOffset: newBlockInit?['initAtAnyOffset'] == true);

  return applyOperation(state, (doc) {
    splitBlockAtPositionInTx(doc, plan);
    // The new ¶ ends the HEAD (the new block): key it as the suggested split.
    writeSplitSuggestionInTx(doc, plan.newBlockId, input);
  });
}

/// Key the just-created ¶ ending block [headId] (the split's new HEAD) as a
/// suggested split and write its `insertion` record. MUST run inside a
/// transaction. Port of `writeSplitSuggestionInTx` (`split-block.ts`).
void writeSplitSuggestionInTx(
  TwDoc doc,
  BlockId headId,
  SuggestionMintInput input,
) {
  writeBreakTagInTx(doc, headId, insertionTagKey, input.id);
  writeSuggestionRecordInTx(
    doc,
    SuggestionRecord(
      id: input.id,
      kind: 'insertion',
      author: input.author,
      createdAt: input.createdAt,
      order: input.order ?? nextSuggestionOrder(),
      groupId: input.groupId,
      metadata: input.metadata,
    ),
  );
}
