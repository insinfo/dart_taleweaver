/// Section break operations.
///
/// Port of `ops/section-break.ts`.
library;

import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../block_traversal.dart';
import '../break_suggestions.dart';
import '../break_tags.dart';
import '../inline_content.dart';
import '../state.dart';
import '../suggestions.dart';
import '../tw_doc.dart';
import 'split_block.dart';

/// Result of [applySectionBreak]: the caret's block after the break (the tail
/// P of the split, or the block the caret was in when the break went before a
/// top-level object).
class SectionBreakResult {
  final OperationResult result;
  final BlockId newCursorBlockId;

  const SectionBreakResult(this.result, this.newCursorBlockId);
}

/// Pre-computed plan for [applySectionBreakInTx] (validation, snapshot reads
/// and id allocation done before any transaction):
///   - [split]: the caret is in a top-level paragraph — a split whose head's
///     ¶ ends the new section S′;
///   - otherwise (the caret is inside a top-level object, e.g. a table cell):
///     S′ is ended by a fresh empty paragraph [freshParagraphId] placed
///     before the [boundary] block.
///
/// [sectionId] is S′, which holds everything before the break and copies the
/// containing section's attrs ([sectionAttrs]); the containing section
/// ([containerId]) keeps its id and the content from [boundary] on. In a
/// section-less document (the root holds the blocks, [containerId] is the
/// root) the content from [boundary] on goes into a second new section
/// [finalSectionId] (Dart: a section-less root has no final section).
class SectionBreakPlan {
  final BlockId rootId;
  final BlockId containerId;
  final BlockId boundary;
  final SplitBlockPlan? split;
  final BlockId? freshParagraphId;
  final BlockId sectionId;
  final BlockId? finalSectionId;
  final ReadonlyAttrs sectionAttrs;

  const SectionBreakPlan({
    required this.rootId,
    required this.containerId,
    required this.boundary,
    required this.split,
    required this.freshParagraphId,
    required this.sectionId,
    required this.finalSectionId,
    required this.sectionAttrs,
  });

  /// The paragraph whose ¶ ends S′ (the section-end ¶).
  BlockId get sectionEndId => split?.newBlockId ?? freshParagraphId!;

  /// Upstream's plan kind: `split` or `before`.
  String get kind => split != null ? 'split' : 'before';
}

/// Insert a section break at [cursor] (Word), in ONE transaction: a SPLIT of
/// the caret's paragraph P whose new ¶ is a section-end — the head H `[0, k)`
/// (new id, P's type + attrs) ends the new section S′, which copies the
/// containing section's attrs; the tail keeps P and stays in the containing
/// section. A section therefore always ends with a paragraph; a break at a
/// paragraph start leaves an empty paragraph carrying it (Word). A caret
/// inside a top-level object (a table cell) breaks before that block (S′ ends
/// with a fresh empty paragraph). The caret stays in its block (offset 0 of
/// the tail).
SectionBreakResult applySectionBreak(
    State state, Position cursor, IdAllocator allocator) {
  final plan = buildSectionBreakPlan(state, cursor, allocator);
  final result = applyOperation(state, (doc) {
    applySectionBreakInTx(doc, plan);
  });
  return SectionBreakResult(result, cursor.blockId);
}

/// SECTION_BREAK in Suggesting mode (tracked): the same split as
/// [applySectionBreak], plus — in the same transaction —
/// `insertionSuggestionId` on the new section-end ¶ (the paragraph that ends
/// S′) and an `insertion` record. Reject deletes that ¶ (the paragraphs and
/// the sections merge, [deleteParagraphMark]); accept drops the key.
SectionBreakResult applySectionBreakAsSuggestion(
  State state,
  Position cursor,
  IdAllocator allocator,
  SuggestionMintInput input,
) {
  final plan = buildSectionBreakPlan(state, cursor, allocator);
  final result = applyOperation(state, (doc) {
    applySectionBreakInTx(doc, plan);
    writeBreakTagInTx(doc, plan.sectionEndId, insertionTagKey, input.id);
    writeSuggestionRecordInTx(
      doc,
      SuggestionRecord(
        id: input.id,
        kind: 'insertion',
        author: input.author,
        createdAt: input.createdAt,
        order: input.order,
        groupId: input.groupId,
        metadata: input.metadata,
      ),
    );
  });
  return SectionBreakResult(result, cursor.blockId);
}

/// Validate [cursor] and build the [SectionBreakPlan] (reads + id allocation
/// — the head first, then the section(s) — before any transaction). Throws
/// if the cursor block is not under the document root.
SectionBreakPlan buildSectionBreakPlan(
    State state, Position cursor, IdAllocator allocator) {
  final block = getBlock(state, cursor.blockId);
  if (block == null) {
    throw StateError(
        'applySectionBreak: cursor block "${cursor.blockId}" not found');
  }
  final chain = ancestorChain(state, block);
  if (!chain.any((b) => b.id == state.rootId)) {
    throw StateError('applySectionBreak: cursor block "${cursor.blockId}" '
        'not under document root');
  }

  Block? section;
  for (final b in chain) {
    if (b.type == 'section' && b.parentId == state.rootId) {
      section = b;
      break;
    }
  }
  final containerId = section?.id ?? state.rootId;

  // The top-level block holding the caret: the chain entry whose parent is
  // the containing section (or the root of a section-less document).
  Block? boundary;
  for (final b in chain) {
    if (b.parentId == containerId) {
      boundary = b;
      break;
    }
  }
  if (boundary == null) {
    throw StateError('applySectionBreak: could not resolve the top-level '
        'block holding "${cursor.blockId}"');
  }

  final sectionAttrs = section?.attrs ?? const <String, dynamic>{};
  // Allocation order as upstream: a split's head, then S′; a break before an
  // object takes S′ first (upstream mints the fresh ¶ in the transaction).
  SplitBlockPlan? split;
  BlockId? fresh;
  final BlockId sectionId;
  if (boundary.id == cursor.blockId && boundary.inlineContent != null) {
    split = planSplitBlockAtPosition(state, cursor, allocator);
    sectionId = allocator.allocate();
  } else {
    sectionId = allocator.allocate();
    fresh = allocator.allocate();
  }
  final finalSectionId = section == null ? allocator.allocate() : null;
  return SectionBreakPlan(
    rootId: state.rootId,
    containerId: containerId,
    boundary: boundary.id,
    split: split,
    freshParagraphId: fresh,
    sectionId: sectionId,
    finalSectionId: finalSectionId,
    sectionAttrs: sectionAttrs,
  );
}

/// Pure document-mutation primitive: applies a [SectionBreakPlan] inside an
/// already-open transaction.
void applySectionBreakInTx(TwDoc doc, SectionBreakPlan plan) {
  if (!doc.inTransaction) {
    throw StateError('applySectionBreak: must be called inside Y.Doc.transact');
  }
  // 1. The section-end paragraph E: the split's head, or a fresh empty
  //    paragraph right before the boundary object.
  final split = plan.split;
  if (split != null) {
    splitBlockAtPositionInTx(doc, split);
  } else {
    _insertEmptyParagraphBefore(
        doc, plan.containerId, plan.boundary, plan.freshParagraphId!);
  }
  final endId = plan.sectionEndId;

  // 2. The container's live children, cut after E.
  final children = _liveChildren(doc, plan.containerId);
  final cut = children.indexOf(endId.value) + 1;
  if (cut <= 0 || cut >= children.length) {
    throw StateError('applySectionBreak: section end not found');
  }
  final head = children.sublist(0, cut);
  final tail = children.sublist(cut);

  // 3. S′ holds the head run.
  doc.setBlockMap(plan.sectionId.value, <String, dynamic>{
    BlockFields.type: 'section',
    BlockFields.attrs: Map<String, dynamic>.of(plan.sectionAttrs),
    BlockFields.parentId: plan.rootId.value,
    BlockFields.firstChildId: head.first,
    BlockFields.lastChildId: head.last,
  });
  for (final id in head) {
    doc.getBlockMap(id)?[BlockFields.parentId] = plan.sectionId.value;
    doc.markDirty(id);
  }
  doc.getBlockMap(head.last)?.remove(BlockFields.nextSiblingId);
  doc.getBlockMap(tail.first)?.remove(BlockFields.prevSiblingId);
  doc.markDirty(tail.first);

  final root = doc.getBlockMap(plan.rootId.value)!;
  final finalSectionId = plan.finalSectionId;
  if (finalSectionId == null) {
    // Explicit: S keeps the tail; S′ goes right before S in the root chain.
    final sId = plan.containerId.value;
    final s = doc.getBlockMap(sId)!;
    s[BlockFields.firstChildId] = tail.first;
    final sPrev = s[BlockFields.prevSiblingId];
    final sPrime = doc.getBlockMap(plan.sectionId.value)!;
    sPrime[BlockFields.nextSiblingId] = sId;
    if (sPrev is String) {
      sPrime[BlockFields.prevSiblingId] = sPrev;
      doc.getBlockMap(sPrev)?[BlockFields.nextSiblingId] = plan.sectionId.value;
      doc.markDirty(sPrev);
    } else {
      root[BlockFields.firstChildId] = plan.sectionId.value;
    }
    s[BlockFields.prevSiblingId] = plan.sectionId.value;
    doc.markDirty(sId);
  } else {
    // Implicit (a section-less root): the tail goes into a second section.
    doc.setBlockMap(finalSectionId.value, <String, dynamic>{
      BlockFields.type: 'section',
      BlockFields.attrs: <String, dynamic>{},
      BlockFields.parentId: plan.rootId.value,
      BlockFields.prevSiblingId: plan.sectionId.value,
      BlockFields.firstChildId: tail.first,
      BlockFields.lastChildId: tail.last,
    });
    for (final id in tail) {
      doc.getBlockMap(id)?[BlockFields.parentId] = finalSectionId.value;
      doc.markDirty(id);
    }
    doc.getBlockMap(plan.sectionId.value)![BlockFields.nextSiblingId] =
        finalSectionId.value;
    root[BlockFields.firstChildId] = plan.sectionId.value;
    root[BlockFields.lastChildId] = finalSectionId.value;
  }
  doc.markDirty(plan.rootId.value);
  doc.markDirty(plan.sectionId.value);
}

/// A fresh empty paragraph [id] right before [beforeId] (a child of
/// [parentId]).
void _insertEmptyParagraphBefore(
    TwDoc doc, BlockId parentId, BlockId beforeId, BlockId id) {
  final before = doc.getBlockMap(beforeId.value)!;
  final prev = before[BlockFields.prevSiblingId];
  doc.setBlockMap(id.value, <String, dynamic>{
    BlockFields.type: 'paragraph',
    BlockFields.attrs: <String, dynamic>{},
    BlockFields.parentId: parentId.value,
    if (prev is String) BlockFields.prevSiblingId: prev,
    BlockFields.nextSiblingId: beforeId.value,
    BlockFields.inlineContent: InlineContent.empty,
  });
  before[BlockFields.prevSiblingId] = id.value;
  doc.markDirty(beforeId.value);
  if (prev is String) {
    doc.getBlockMap(prev)?[BlockFields.nextSiblingId] = id.value;
    doc.markDirty(prev);
  } else {
    doc.getBlockMap(parentId.value)?[BlockFields.firstChildId] = id.value;
    doc.markDirty(parentId.value);
  }
}

/// [parentId]'s children in the live (in-transaction) document.
List<String> _liveChildren(TwDoc doc, BlockId parentId) {
  final out = <String>[];
  var cur = doc.getBlockMap(parentId.value)?[BlockFields.firstChildId];
  final max = doc.blocks.length + 1;
  while (cur is String) {
    if (out.length > max) {
      throw StateError('applySectionBreak: cycle detected');
    }
    out.add(cur);
    cur = doc.getBlockMap(cur)?[BlockFields.nextSiblingId];
  }
  return out;
}
