/// Foreign change rebasing and transition mapping across [DocumentChange] chains.
///
/// Port of `editor/foreign-change.ts`.
library;

import '../cursor/grapheme_utils.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';
import 'document_change.dart';
import 'editor.dart';

/// Derive a valid initial collapsed selection at the start of [document].
Selection initialSelectionForDocument(Document document) {
  for (final block in iterateLeafBlocksInDocumentOrder(document)) {
    if (block.inlineContent != null) {
      final pos = Position(blockId: block.id, offset: 0);
      return Selection(anchor: pos, focus: pos);
    }
  }
  final fallback = Position(blockId: document.rootId, offset: 0);
  return Selection(anchor: fallback, focus: fallback);
}

/// Compose the [PositionMapping] from [beforeDoc] to [afterDoc] by walking
/// [lastChange]. Returns [identityMapping] when identical, or [unknownMapping]
/// if [beforeDoc] is not reachable in the change chain.
PositionMapping transitionMappingFromChange(
  Document beforeDoc,
  Document afterDoc,
  DocumentChange? lastChange,
) {
  if (identical(beforeDoc, afterDoc)) return identityMapping;
  final links = <DocumentChange>[];
  for (var c = lastChange; c != null; c = c.prior) {
    links.add(c);
    if (identical(c.from, beforeDoc)) {
      final forward = links.reversed.toList();
      final mappings = <PositionMapping>[];
      for (var i = 0; i < forward.length; i++) {
        final from = forward[i].from;
        final to = i + 1 < forward.length ? forward[i + 1].from : afterDoc;
        mappings.add(createPositionMapping(from, to, forward[i].dirtyIds));
      }
      return composeMappings(mappings);
    }
  }
  return unknownMapping;
}

/// The [PositionMapping] from `before.document` to `after.document`.
PositionMapping transitionMapping(EditorSnapshot before, Editor after) =>
    transitionMappingFromChange(
        before.document, after.document, after.lastChange);

/// Clamp [offset] to [items]'s UTF-16 length and snap back to a grapheme-cluster
/// boundary when [offset] lands strictly inside a surrogate pair or combining
/// sequence.
int snapOffsetToGrapheme(List<InlineItem> items, int offset) {
  final total = inlineContentLength(InlineContent(items));
  if (offset <= 0) return 0;
  if (offset >= total) return total;
  var pos = 0;
  for (final item in items) {
    if (item is TextItem) {
      final end = pos + item.text.length;
      if (offset < end) {
        final within = offset - pos;
        if (within > 0 && within < item.text.length) {
          final prev = prevGraphemeBoundary(item.text, within);
          final next = nextGraphemeBoundary(item.text, prev);
          if (next > within) {
            return pos + prev;
          }
        }
        return offset;
      }
      pos = end;
    } else {
      final end = pos + 1;
      if (offset < end) return pos;
      pos = end;
    }
  }
  return total;
}

Position? _clampInto(Document next, BlockId blockId, int offset) {
  final content = resolveBlock(next, blockId)?.block.inlineContent;
  if (content == null) return null;
  return Position(
    blockId: blockId,
    offset: snapOffsetToGrapheme(content.items, offset),
  );
}

const int _maxOffset = 0x3fffffff;

/// The nearest valid position for [pos] (from [prev]) in [next] when mapping
/// could not place it: the same block clamped; else the end of the closest
/// previous sibling that still exists; else the start of the closest next one;
/// else the document start.
Position _nearestValid(Document prev, Document next, Position pos) {
  final same = _clampInto(next, pos.blockId, pos.offset);
  if (same != null) return same;
  final old = peekBlock(prev, pos.blockId);
  for (var id = old?.prevSiblingId;
      id != null;
      id = peekBlock(prev, id)?.prevSiblingId) {
    final p = _clampInto(next, id, _maxOffset);
    if (p != null) return p;
  }
  for (var id = old?.nextSiblingId;
      id != null;
      id = peekBlock(prev, id)?.nextSiblingId) {
    final p = _clampInto(next, id, 0);
    if (p != null) return p;
  }
  return initialSelectionForDocument(next).focus;
}

bool _isForward(Document prev, Position anchor, Position focus) {
  if (anchor.blockId == focus.blockId) return anchor.offset <= focus.offset;
  try {
    return comparePositions(prev, anchor, focus) <= 0;
  } catch (_) {
    return true;
  }
}

/// Rebase [beforeSelection] from [beforeDoc] onto [afterDoc] through
/// [lastChange]: a collapsed caret sticks to the content before it (`Assoc.before`),
/// a range keeps its content (`Assoc.after` start, `Assoc.before` end).
Selection rebaseSelectionForState(
  Document beforeDoc,
  Selection beforeSelection,
  Document afterDoc,
  DocumentChange? lastChange,
) {
  final anchor = beforeSelection.anchor;
  final focus = beforeSelection.focus;
  final mapping = transitionMappingFromChange(beforeDoc, afterDoc, lastChange);
  final collapsed = anchor == focus;

  Position mapPos(Position p, Assoc assoc) {
    final mapped = mapping.map(p, assoc).position;
    if (mapped == null) return _nearestValid(beforeDoc, afterDoc, p);
    return _clampInto(afterDoc, mapped.blockId, mapped.offset) ?? mapped;
  }

  if (collapsed) {
    final caret = mapPos(focus, Assoc.before);
    return Selection(anchor: caret, focus: caret);
  }
  final forward = _isForward(beforeDoc, anchor, focus);
  final a = mapPos(anchor, forward ? Assoc.after : Assoc.before);
  final f = mapPos(focus, forward ? Assoc.before : Assoc.after);
  final ctxA = selectionContextOf(afterDoc, a.blockId);
  if (ctxA == null || ctxA != selectionContextOf(afterDoc, f.blockId)) {
    return Selection(anchor: f, focus: f);
  }
  return Selection(anchor: a, focus: f);
}

/// Rebase `before.selection` onto `after.document` through the transition.
Selection rebaseSelection(EditorSnapshot before, Editor after) =>
    rebaseSelectionForState(
      before.document,
      before.selection,
      after.document,
      after.lastChange,
    );
