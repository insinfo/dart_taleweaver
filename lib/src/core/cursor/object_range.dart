/// Object-range selection normalization and stepping off object endpoints.
///
/// Port of `cursor/object-range.ts`.
library;

import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import 'cursor_ops.dart';

/// Keep a range selection from partly covering a table: an endpoint inside a
/// table that does not also contain the other endpoint is lifted to the
/// outermost such table `(tableId, 0)`.
Span normalizeSelectionForObjects(Document document, Span selection) {
  if (positionsEqual(selection.anchor, selection.focus)) return selection;
  final anchorBlock = resolveBlock(document, selection.anchor.blockId)?.block;
  final focusBlock = resolveBlock(document, selection.focus.blockId)?.block;
  if (anchorBlock == null || focusBlock == null) return selection;

  final anchorChain =
      ancestorChain(document, anchorBlock).map((b) => b.id).toList();
  final focusChain =
      ancestorChain(document, focusBlock).map((b) => b.id).toList();

  if (_holdsOther(selection.anchor, focusChain)) {
    return Span(anchor: selection.focus, focus: selection.focus);
  }
  if (_holdsOther(selection.focus, anchorChain)) {
    return Span(anchor: selection.anchor, focus: selection.anchor);
  }

  final anchor =
      _liftOutOfTables(document, selection.anchor, anchorChain, focusChain);
  final focus =
      _liftOutOfTables(document, selection.focus, focusChain, anchorChain);
  return identical(anchor, selection.anchor) &&
          identical(focus, selection.focus)
      ? selection
      : Span(anchor: anchor, focus: focus);
}

bool _holdsOther(Position pos, List<BlockId> otherChain) =>
    pos.offset == 0 &&
    otherChain.isNotEmpty &&
    otherChain.first != pos.blockId &&
    otherChain.contains(pos.blockId);

Position _liftOutOfTables(
  Document document,
  Position pos,
  List<BlockId> chain,
  List<BlockId> otherChain,
) {
  for (var i = chain.length - 1; i >= 0; i--) {
    final id = chain[i];
    if (otherChain.contains(id)) continue;
    if (resolveBlock(document, id)?.block.type != 'table') continue;
    return id == pos.blockId && pos.offset == 0
        ? pos
        : Position(blockId: id, offset: 0);
  }
  return pos;
}

/// Result of [stepOffObject]: either not on an object (`isObject == false`),
/// or stepped off an object (`position` is null at document edge).
class StepOffObjectResult {
  final bool isObject;
  final Position? position;

  const StepOffObjectResult({required this.isObject, this.position});
}

/// Where a range's focus goes when extended off an object endpoint
/// `(objectId, 0)` in [direction] (`'forward'` or `'backward'`).
///
/// Returns `StepOffObjectResult(isObject: false)` when [focus] is not an object
/// endpoint; `StepOffObjectResult(isObject: true, position: null)` at the
/// document edge; otherwise the target text [Position].
StepOffObjectResult stepOffObject(
  Document document,
  Position focus,
  String direction,
) {
  final block = resolveBlock(document, focus.blockId)?.block;
  if (block == null || focus.offset != 0 || !isObjectBlock(block)) {
    return const StepOffObjectResult(isObject: false);
  }
  if (direction == 'forward') {
    return StepOffObjectResult(
      isObject: true,
      position: firstTextAfter(document, block.id),
    );
  }
  final prev = findPrevContentBlock(document, block.id);
  final content =
      prev == null ? null : resolveBlock(document, prev)?.block.inlineContent;
  if (prev == null || content == null) {
    return const StepOffObjectResult(isObject: true, position: null);
  }
  return StepOffObjectResult(
    isObject: true,
    position: Position(blockId: prev, offset: inlineContentLength(content)),
  );
}
