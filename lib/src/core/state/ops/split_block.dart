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

class SplitBlockPlan {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final BlockId parentId;
  final BlockId? originalNextId;
  final BlockId newBlockId;
  final String newType;
  final ReadonlyAttrs newAttrs;
  final ReadonlyAttrs? headMarkAttrs;
  final int offset;

  const SplitBlockPlan({
    required this.blockId,
    required this.kind,
    required this.parentId,
    this.originalNextId,
    required this.newBlockId,
    required this.newType,
    required this.newAttrs,
    this.headMarkAttrs,
    required this.offset,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Split a leaf block at [position] into two adjacent siblings under the same parent.
OperationResult splitBlockAtPosition(
  State state,
  Position position,
  IdAllocator allocator, {
  String? newType,
  ReadonlyAttrs? newAttrs,
}) {
  final plan = planSplitBlockAtPosition(
    state,
    position,
    allocator,
    newType: newType,
    newAttrs: newAttrs,
  );
  return applyOperation(state, (doc) {
    splitBlockAtPositionInTx(doc, plan);
  });
}

void splitBlockAtPositionInTx(TwDoc doc, SplitBlockPlan plan) {
  final yOriginal = _getMap(doc, plan.blockId, plan.kind);
  if (yOriginal == null) {
    throw StateError('splitBlockAtPositionInTx: original block not found');
  }

  final inlineContent = yOriginal[BlockFields.inlineContent] as InlineContent?;
  if (inlineContent == null) {
    throw StateError(
        'splitBlockAtPositionInTx: original block has no inlineContent');
  }

  final (prefix, suffix) =
      splitInlineContentAtOffset(inlineContent, plan.offset);

  // Update original block (prefix / head)
  yOriginal[BlockFields.inlineContent] = InlineContent(prefix);
  yOriginal[BlockFields.nextSiblingId] = plan.newBlockId.value;
  // The split inserts a NEW ¶ ending the head (Word); the original ¶ — and any
  // tracked-change keys on it (`Block.breakSuggestion`) — now ends the tail.
  final movedBreak = breakSuggestionFromMap(yOriginal);
  yOriginal.remove(BlockFields.breakSuggestion);
  yOriginal.remove(insertionTagKey);
  yOriginal.remove(deletionTagKey);
  if (plan.headMarkAttrs != null) {
    if (plan.headMarkAttrs!.isEmpty) {
      yOriginal.remove(BlockFields.markAttrs);
    } else {
      yOriginal[BlockFields.markAttrs] =
          Map<String, dynamic>.of(plan.headMarkAttrs!);
    }
  }
  doc.markDirty(plan.blockId.value);

  // Create new block (suffix)
  final newBlockMap = <String, dynamic>{
    BlockFields.type: plan.newType,
    BlockFields.attrs: Map<String, dynamic>.of(plan.newAttrs),
    BlockFields.parentId: plan.parentId.value,
    BlockFields.prevSiblingId: plan.blockId.value,
    if (plan.originalNextId != null)
      BlockFields.nextSiblingId: plan.originalNextId!.value,
    BlockFields.inlineContent: InlineContent(suffix),
    if (movedBreak != null) BlockFields.breakSuggestion: movedBreak,
  };
  _setMap(doc, plan.newBlockId, plan.kind, newBlockMap);
  doc.markDirty(plan.newBlockId.value);

  // Rewire original next sibling
  if (plan.originalNextId != null) {
    final nextMap = _getMap(doc, plan.originalNextId!, plan.kind);
    if (nextMap != null) {
      nextMap[BlockFields.prevSiblingId] = plan.newBlockId.value;
      doc.markDirty(plan.originalNextId!.value);
    }
  }

  // Rewire parent if original was last child
  final parentMap = _getMap(doc, plan.parentId, plan.kind);
  if (parentMap != null &&
      parentMap[BlockFields.lastChildId] == plan.blockId.value) {
    parentMap[BlockFields.lastChildId] = plan.newBlockId.value;
    doc.markDirty(plan.parentId.value);
  }
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

SplitBlockPlan planSplitBlockAtPosition(
  State state,
  Position position,
  IdAllocator allocator, {
  String? newType,
  ReadonlyAttrs? newAttrs,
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

  // Marker binding: keep end markers with preceding text and start markers
  // with following text so bookmark/comment pairs stay intact across split.
  final k =
      splitOffsetBetweenMarkers(block.inlineContent!.items, position.offset);
  final newBlockId = allocator.allocate();

  // Strip one-shot attrs (`listCounterOverride` and any AttrRegistry key with
  // `inheritOnSplit == false`) on the new block unless explicit `newAttrs`
  // were provided.
  final resolvedNewAttrs =
      newAttrs ?? withoutOneShotAttrs(block.attrs, state.doc);

  // Propagate head ¶ character props (`headMarkAttrs`): inclusive formatting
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
    parentId: block.parentId!,
    originalNextId: block.nextSiblingId,
    newBlockId: newBlockId,
    newType: newType ?? block.type,
    newAttrs: resolvedNewAttrs,
    headMarkAttrs: headMarkAttrs,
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
      newAttrs: newBlockInit?['attrs'] as ReadonlyAttrs?);

  return applyOperation(state, (doc) {
    splitBlockAtPositionInTx(doc, plan);
    // The head (the original block, which keeps the text before the cut) ends
    // with the NEW ¶: key it as the suggested split.
    writeSplitSuggestionInTx(doc, plan.blockId, input);
  });
}

/// Key the just-created ¶ ending block [headId] as a suggested split and write
/// its `insertion` record. MUST run inside a transaction.
///
/// Port of `writeSplitSuggestionInTx` (`split-block.ts`). The Dart split keeps
/// the original id on the head, so the new ¶ is the head's own.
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
