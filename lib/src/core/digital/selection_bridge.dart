/// Serializable selection bridge helpers and pure-Dart object-block /
/// marker-normalization utilities (VM-safe, zero DOM imports).
library;

import '../cursor/cursor_ops.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';

/// Which end of a range a DOM point represents when resolving a boundary
/// between blocks (e.g. inside a container or beside an object block).
enum RangeEdge {
  start,
  end,
}

/// The small, serializable portion of a browser Selection needed by the
/// editor. A DOM adapter resolves its nodes to `data-block-id` before calling
/// [selectionFromDomPoints].
class DomSelectionPoint {
  final String blockId;
  final int offset;
  const DomSelectionPoint(this.blockId, this.offset);
}

Selection? selectionFromDomPoints(
    DomSelectionPoint anchor, DomSelectionPoint focus) {
  if (anchor.offset < 0 || focus.offset < 0) return null;
  return Selection(
    anchor: Position(blockId: BlockId(anchor.blockId), offset: anchor.offset),
    focus: Position(blockId: BlockId(focus.blockId), offset: focus.offset),
  );
}

({DomSelectionPoint anchor, DomSelectionPoint focus}) selectionToDomPoints(
        Selection selection) =>
    (
      anchor: DomSelectionPoint(
          selection.anchor.blockId.value, selection.anchor.offset),
      focus: DomSelectionPoint(
          selection.focus.blockId.value, selection.focus.offset),
    );

/// Normalizes a [Position] against [state]:
/// - Object blocks (`image`, `horizontal-line`, `table`, `table-of-contents`)
///   always normalize to `(blockId, 0)`.
/// - Text blocks normalize past leading structural markers via
///   [caretAfterMarkers].
Position normalizeSelectionPosition(State state, Position position) {
  final block = resolveBlock(state, position.blockId)?.block;
  if (block == null) return position;
  if (isObjectBlock(block)) {
    return Position(blockId: block.id, offset: 0);
  }
  if (block.inlineContent != null) {
    return caretAfterMarkers(state, position);
  }
  return position;
}

/// Resolves [DomSelectionPoint]s to a [Selection] and normalizes both
/// endpoints against [state] (object blocks -> offset 0; text blocks ->
/// [caretAfterMarkers]).
Selection? selectionFromDomPointsNormalized(
  State state,
  DomSelectionPoint anchor,
  DomSelectionPoint focus,
) {
  final raw = selectionFromDomPoints(anchor, focus);
  if (raw == null) return null;
  return Selection(
    anchor: normalizeSelectionPosition(state, raw.anchor),
    focus: normalizeSelectionPosition(state, raw.focus),
  );
}

/// Resolves the range-endpoint [Position] offered by [blockId]'s subtree at
/// [edge]:
/// - Text block: `(id, 0)` for [RangeEdge.start], `(id, len)` for
///   [RangeEdge.end].
/// - Object block (`image`, `horizontal-line`, `table`, `table-of-contents`):
///   `(id, 0)` for both edges.
/// - Container block: walks its children in forward ([RangeEdge.start]) or
///   reverse ([RangeEdge.end]) order to find the first/last stop.
Position? resolveObjectBoundaryStop(
  State state,
  BlockId blockId,
  RangeEdge edge,
) {
  final block = resolveBlock(state, blockId)?.block;
  if (block == null) return null;
  return _stopInBlock(state, block, edge);
}

Position? _stopInBlock(State state, Block block, RangeEdge edge) {
  if (block.inlineContent != null) {
    return Position(
      blockId: block.id,
      offset: edge == RangeEdge.start
          ? 0
          : inlineContentLength(block.inlineContent!),
    );
  }
  if (isObjectBlock(block)) {
    return Position(blockId: block.id, offset: 0);
  }
  final children = <Block>[];
  var childId = block.firstChildId;
  while (childId != null) {
    final child = getBlock(state, childId);
    if (child == null) break;
    children.add(child);
    childId = child.nextSiblingId;
  }
  final ordered = edge == RangeEdge.end ? children.reversed : children;
  for (final child in ordered) {
    final stop = _stopInBlock(state, child, edge);
    if (stop != null) return stop;
  }
  return null;
}

/// Computes the outer-element child offset in a parent container when mapping
/// a non-collapsed range endpoint on an object block (`image`,
/// `horizontal-line`, `table`, `table-of-contents`) to the DOM.
///
/// For a non-collapsed range whose endpoint is an object block, returns
/// `isObjectBoundary: true` and `childOffset: elementIndexInParent` (for range
/// start) or `elementIndexInParent + 1` (for range end).
({bool isObjectBoundary, int? childOffset}) objectBlockBoundaryOffset(
  State state,
  Position position,
  int elementIndexInParent, {
  required bool isCollapsed,
  required bool isStart,
}) {
  if (isCollapsed) {
    return (isObjectBoundary: false, childOffset: null);
  }
  final block = resolveBlock(state, position.blockId)?.block;
  if (block == null || !isObjectBlock(block)) {
    return (isObjectBoundary: false, childOffset: null);
  }
  return (
    isObjectBoundary: true,
    childOffset: isStart ? elementIndexInParent : elementIndexInParent + 1,
  );
}
