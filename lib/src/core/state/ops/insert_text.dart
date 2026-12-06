/// Insert text into a block's inline content.
///
/// Port of `ops/insert-text.ts`.
library;

import '../attrs.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../mark_attrs.dart';
import '../state.dart';
import '../tw_doc.dart';

// ---------------------------------------------------------------------------
// Plan
// ---------------------------------------------------------------------------

/// Pre-computed mutation plan for `insertTextInTx`.
class InsertTextPlan {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final List<InlineItem> items;

  /// The typed run's attrs, written into the ¶'s `markAttrs` when [atEnd].
  final ReadonlyAttrs attrs;

  /// Whether the insert lands at the block's end (typing at (P, len)).
  final bool atEnd;

  const InsertTextPlan({
    required this.blockId,
    required this.kind,
    required this.items,
    this.attrs = const {},
    this.atEnd = false,
  });
}

// ---------------------------------------------------------------------------
// Operation
// ---------------------------------------------------------------------------

/// Insert text into a leaf block's inlineContent at [position].
///
/// Returns an [OperationResult] with `dirtyIds = {position.blockId}`.
OperationResult insertText(
  State state,
  Position position,
  String text,
  ReadonlyAttrs attrs, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  if (text.isEmpty) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final plan = planInsertText(
    state,
    position,
    text,
    attrs,
    customEquals: customEquals,
  );

  return applyOperation(state, (doc) {
    insertTextInTx(doc, plan);
  });
}

/// Apply a pre-computed [InsertTextPlan] to [doc].
///
/// MUST run inside an already-open transaction.
void insertTextInTx(TwDoc doc, InsertTextPlan plan) {
  if (!doc.inTransaction) {
    throw StateError('insertText: must be called inside Y.Doc.transact');
  }
  Map<String, dynamic>? map;
  switch (plan.kind) {
    case ResolvedBlockKind.main:
      map = doc.getBlockMap(plan.blockId.value);
    case ResolvedBlockKind.embed:
      map = doc.getEmbedContentMap(plan.blockId.value);
    case ResolvedBlockKind.template:
      map = doc.getTemplateContentMap(plan.blockId.value);
  }

  if (map != null) {
    map[BlockFields.inlineContent] = InlineContent(plan.items);
    doc.markDirty(plan.blockId.value);
    // Typing at (P, len): the ¶ takes the typed run's inclusive formatting
    // (Word / GDocs keep the ¶'s rPr in step with the text it ends).
    if (plan.atEnd) _writeTypedMarkAttrs(doc, map, plan.blockId, plan.attrs);
  }
}

/// Port of `writeTypedMarkAttrs` (flow-ops.ts): the ¶'s `markAttrs` become
/// exactly the inclusive subset of the typed run's attrs; nothing is written
/// when they already match (or no attr registry is bound to [doc]).
void _writeTypedMarkAttrs(
  TwDoc doc,
  Map<String, dynamic> map,
  BlockId blockId,
  ReadonlyAttrs runAttrs,
) {
  final isInclusive = inclusiveKeysOf(doc);
  if (isInclusive == null) return;
  final next = markAttrsOfRun(runAttrs, isInclusive);
  final raw = map[BlockFields.markAttrs];
  final current =
      raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
  if (attrsEqual(current, next)) return;
  if (next.isEmpty) {
    map.remove(BlockFields.markAttrs);
  } else {
    map[BlockFields.markAttrs] = next;
  }
  doc.markDirty(blockId.value);
}

// ---------------------------------------------------------------------------
// Planner
// ---------------------------------------------------------------------------

/// Validate [position] + [text] against [state] and produce an [InsertTextPlan].
InsertTextPlan planInsertText(
  State state,
  Position position,
  String text,
  ReadonlyAttrs attrs, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final resolved = resolveBlock(state, position.blockId);
  if (resolved == null) {
    throw StateError('insertText: block "${position.blockId}" not found');
  }
  final block = resolved.block;
  if (block.inlineContent == null) {
    throw StateError(
      'insertText: block "${position.blockId}" is not a leaf (no inlineContent)',
    );
  }

  final totalLen = inlineContentLength(block.inlineContent!);
  if (position.offset < 0 || position.offset > totalLen) {
    throw StateError(
      'insertText: offset ${position.offset} out of range [0, $totalLen] '
      'for block "${position.blockId}"',
    );
  }

  return planInsertTextFullReplace(
    position.blockId,
    resolved.kind,
    block.inlineContent!.items,
    position.offset,
    text,
    attrs,
    customEquals: customEquals,
  );
}

/// Build a `full-replace` InsertTextPlan against a pre-computed `items` array.
///
/// Unlike Yjs which needs careful in-place surgery to preserve CRDT identity,
/// our Dart data model just replaces the immutable list of items.
InsertTextPlan planInsertTextFullReplace(
  BlockId blockId,
  ResolvedBlockKind kind,
  List<InlineItem> items,
  int offset,
  String text,
  ReadonlyAttrs attrs, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final atEnd = offset == inlineContentLength(InlineContent(items));
  final (left, right) =
      splitInlineContentAtOffset(InlineContent(items), offset);
  final newRun = TextItem(text: text, attrs: attrs);
  final merged = mergeAdjacentTextItems(
    [...left, newRun, ...right],
    customEquals: customEquals,
  );

  return InsertTextPlan(
    blockId: blockId,
    kind: kind,
    items: merged,
    attrs: attrs,
    atEnd: atEnd,
  );
}
