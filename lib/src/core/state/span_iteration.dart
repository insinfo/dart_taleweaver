/// Span iteration, normalization, and object-block helpers.
///
/// Port of `span-iteration.ts`.
library;

import 'block.dart';
import 'block_compare.dart';
import 'block_id.dart';
import 'block_position.dart';
import 'block_traversal.dart';
import 'inline_content.dart';
import 'state.dart';

/// A block a range covers WHOLE or not at all: an atomic leaf (no inline
/// content, no children — image, horizontal line, TOC) or a table.
bool isObjectBlock(Block block) =>
    block.inlineContent == null &&
    (block.firstChildId == null || block.type == 'table');

/// Normalize a span so anchor comes before focus in document order.
Span normalizeSpan(State state, Span span) {
  if (comparePositions(state, span.anchor, span.focus) <= 0) return span;
  return Span(anchor: span.focus, focus: span.anchor);
}

/// Per-leaf-block range yielded by [iterateSpan].
class BlockRange {
  final Block block;
  final int rangeStart;
  final int rangeEnd;

  const BlockRange(this.block, this.rangeStart, this.rangeEnd);
}

/// Yield per-leaf-block ranges for a span in document order.
///
/// Supports object endpoints ([isObjectBlock]): an object start has no range of
/// its own (a table start's cell paragraphs are yielded as intervening leaves);
/// an object end covers its whole subtree (a table end's cell paragraphs are
/// yielded fully). A collapsed span on an object yields nothing.
Iterable<BlockRange> iterateSpan(State state, Span span) sync* {
  final anchorBlockRaw = resolveBlock(state, span.anchor.blockId)?.block;
  final focusBlockRaw = resolveBlock(state, span.focus.blockId)?.block;

  if (anchorBlockRaw == null) {
    throw StateError(
        'iterateSpan: anchor block "${span.anchor.blockId}" not found');
  }
  if (focusBlockRaw == null) {
    throw StateError(
        'iterateSpan: focus block "${span.focus.blockId}" not found');
  }
  if (anchorBlockRaw.inlineContent == null && !isObjectBlock(anchorBlockRaw)) {
    throw StateError(
        'iterateSpan: anchor block "${span.anchor.blockId}" is a container, not a leaf');
  }
  if (focusBlockRaw.inlineContent == null && !isObjectBlock(focusBlockRaw)) {
    throw StateError(
        'iterateSpan: focus block "${span.focus.blockId}" is a container, not a leaf');
  }

  final anchorCtx = selectionContextOf(state, span.anchor.blockId);
  final focusCtx = selectionContextOf(state, span.focus.blockId);
  if (anchorCtx != focusCtx) {
    throw StateError(
      'iterateSpan: anchor and focus are in different selection contexts '
      '("$anchorCtx" vs "$focusCtx")',
    );
  }

  final normalized = normalizeSpan(state, span);

  if (normalized.anchor.blockId == normalized.focus.blockId) {
    final block = resolveBlock(state, normalized.anchor.blockId)?.block;
    if (block == null) throw StateError('iterateSpan: block not found');
    if (block.inlineContent == null) return; // collapsed span on an object
    yield BlockRange(block, normalized.anchor.offset, normalized.focus.offset);
    return;
  }

  final anchorBlock = resolveBlock(state, normalized.anchor.blockId)?.block;
  final focusBlock = resolveBlock(state, normalized.focus.blockId)?.block;
  if (anchorBlock == null) throw StateError('iterateSpan: block not found');
  if (focusBlock == null) throw StateError('iterateSpan: block not found');

  if (anchorBlock.inlineContent != null) {
    yield BlockRange(
      anchorBlock,
      normalized.anchor.offset,
      inlineContentLength(anchorBlock.inlineContent!),
    );
  }

  final maxSteps = blockCount(state) + 1;
  var steps = 0;
  var current = nextBlockInDocOrder(state, anchorBlock);
  while (current != null && current.id != normalized.focus.blockId) {
    if (++steps > maxSteps) {
      throw StateError('iterateSpan: step bound exceeded');
    }
    if (current.inlineContent != null) {
      yield BlockRange(
        current,
        0,
        inlineContentLength(current.inlineContent!),
      );
    }
    current = nextBlockInDocOrder(state, current);
  }

  if (current == null || current.id != normalized.focus.blockId) {
    throw StateError(
        'iterateSpan: walked to end of context without reaching focus block');
  }

  if (focusBlock.inlineContent != null) {
    yield BlockRange(focusBlock, 0, normalized.focus.offset);
    return;
  }

  // Object end covers its whole subtree (e.g. a table's cell paragraphs).
  final after = nextBlockAfterSubtree(state, focusBlock);
  var inner = nextBlockInDocOrder(state, focusBlock);
  while (inner != null && (after == null || inner.id != after.id)) {
    if (++steps > maxSteps) {
      throw StateError('iterateSpan: step bound exceeded');
    }
    if (inner.inlineContent != null) {
      yield BlockRange(inner, 0, inlineContentLength(inner.inlineContent!));
    }
    inner = nextBlockInDocOrder(state, inner);
  }
}

/// [span] clipped to its TEXT outside every object block.
Span clipSpanToText(Document document, Span span) {
  final n = normalizeSpan(document, span);
  final start = resolveBlock(document, n.anchor.blockId)?.block;
  final end = resolveBlock(document, n.focus.blockId)?.block;
  if (start == null || end == null) return n;
  if (start.inlineContent != null && end.inlineContent != null) return n;

  Position? first = start.inlineContent != null ? n.anchor : null;
  Position? last = start.inlineContent != null
      ? Position(
          blockId: start.id,
          offset: inlineContentLength(start.inlineContent!),
        )
      : null;

  final maxSteps = blockCount(document) + 1;
  var steps = 0;

  Block? stepNext(Block b) => isObjectBlock(b)
      ? nextBlockAfterSubtree(document, b)
      : nextBlockInDocOrder(document, b);

  var cur = stepNext(start);
  while (cur != null && cur.id != end.id) {
    if (++steps > maxSteps) {
      throw StateError('clipSpanToText: step bound exceeded');
    }
    if (cur.inlineContent != null) {
      first ??= Position(blockId: cur.id, offset: 0);
      last = Position(
        blockId: cur.id,
        offset: inlineContentLength(cur.inlineContent!),
      );
    }
    cur = stepNext(cur);
  }

  if (end.inlineContent != null) {
    return Span(
      anchor: first ?? Position(blockId: end.id, offset: 0),
      focus: n.focus,
    );
  }
  if (first != null && last != null) {
    return Span(anchor: first, focus: last);
  }
  final after = firstTextAfter(document, end.id);
  return after == null ? n : Span(anchor: after, focus: after);
}

/// The start of the first text block after [blockId]'s subtree (objects skipped),
/// or null.
Position? firstTextAfter(Document document, BlockId blockId) {
  final start = resolveBlock(document, blockId)?.block;
  if (start == null) return null;
  final maxSteps = blockCount(document) + 1;
  var steps = 0;
  var cur = nextBlockAfterSubtree(document, start);
  while (cur != null) {
    if (++steps > maxSteps) {
      throw StateError('firstTextAfter: step bound exceeded');
    }
    if (cur.inlineContent != null) {
      return Position(blockId: cur.id, offset: 0);
    }
    cur = isObjectBlock(cur)
        ? nextBlockAfterSubtree(document, cur)
        : nextBlockInDocOrder(document, cur);
  }
  return null;
}

/// Yield each block (leaf or container) overlapped by [span], in document order.
/// An object end covers its whole subtree.
Iterable<Block> iterateBlocksInSpan(State state, Span span) sync* {
  if (resolveBlock(state, span.anchor.blockId) == null) {
    throw StateError('iterateBlocksInSpan: anchor block not found');
  }
  if (resolveBlock(state, span.focus.blockId) == null) {
    throw StateError('iterateBlocksInSpan: focus block not found');
  }

  final anchorCtx = selectionContextOf(state, span.anchor.blockId);
  final focusCtx = selectionContextOf(state, span.focus.blockId);
  if (anchorCtx != focusCtx) {
    throw StateError(
        'iterateBlocksInSpan: anchor and focus are in different selection contexts');
  }

  final normalized = normalizeSpan(state, span);

  final anchorBlock = resolveBlock(state, normalized.anchor.blockId)?.block;
  if (anchorBlock == null) {
    throw StateError('iterateBlocksInSpan: block not found');
  }
  yield anchorBlock;

  if (normalized.anchor.blockId == normalized.focus.blockId) return;

  final maxSteps = blockCount(state) + 1;
  var steps = 0;
  var current = nextBlockInDocOrder(state, anchorBlock);
  while (current != null) {
    if (++steps > maxSteps) {
      throw StateError('iterateBlocksInSpan: step bound exceeded');
    }
    yield current;
    if (current.id == normalized.focus.blockId) {
      if (!isObjectBlock(current)) return;
      final after = nextBlockAfterSubtree(state, current);
      var inner = nextBlockInDocOrder(state, current);
      while (inner != null && (after == null || inner.id != after.id)) {
        if (++steps > maxSteps) {
          throw StateError('iterateBlocksInSpan: step bound exceeded');
        }
        yield inner;
        inner = nextBlockInDocOrder(state, inner);
      }
      return;
    }
    current = nextBlockInDocOrder(state, current);
  }

  throw StateError(
      'iterateBlocksInSpan: walked to end of context without reaching focus block');
}
