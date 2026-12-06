/// Vertical line navigation (ArrowUp/ArrowDown) and Home/End line-boundary
/// motion.
///
/// Port of `packages/print/src/cursor/line-navigation.ts`, built on the flat
/// page-relative line index ([getLineIndex]), [resolvePixelPosition] and
/// [resolvePositionFromPixel].
///
/// Layout input: a positioned tree (a [LayoutBox] or a `List<PageBox>`,
/// walked as one flat line list) or a lazily paged layout
/// ([VirtualLayoutTree] / [CursorPageSource], resolved page-by-page through
/// the page plan, with spanning-block, header/footer, footnote and nested
/// table-cell handling).
///
/// Dart extension: [caretAffinity] (default `null` = TS behavior) pins a
/// caret sitting at a soft-wrap end with `'before'` affinity to the line it
/// renders on.
library;

import 'cursor_dev_mode.dart';
import '../../cursor/selection.dart';
import '../../layout/text_shaper.dart';
import '../../state/block_compare.dart' show selectionContextOf;
import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/block_traversal.dart';
import '../../state/inline_content.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import 'block_line_collector.dart';
import 'cursor_position.dart';
import 'line_flatten.dart';
import 'position_from_pixel.dart';

/// Result of a vertical line move or line-boundary jump.
class LineMoveResult {
  final Position position;

  /// Sticky inline-axis goal column (page-relative; pages share x).
  final double targetX;
  final CaretAffinity caretAffinity;

  const LineMoveResult({
    required this.position,
    required this.targetX,
    required this.caretAffinity,
  });

  @override
  String toString() =>
      'LineMoveResult($position, targetX: $targetX, $caretAffinity)';
}

/// Move the caret to the visual line above (`'up'`) or below (`'down'`)
/// [position], preserving the inline goal [targetX] across consecutive
/// moves (TS `moveToLine`).
///
/// Navigation stays inside the caret's editing context (body vs a
/// header/footer/footnote body). At the first/last body line the caret goes
/// to the start/end of the document; in a slot context it stops (`null`).
LineMoveResult? moveToLine(
  State state,
  Position position,
  Object layout,
  String direction, {
  double? targetX,
  CaretAffinity? caretAffinity,
  int? caretPageHint,
  TextShaper? shaper,
}) {
  final source = cursorPageSourceOf(layout);
  if (source != null) {
    return _moveToLineVirtual(state, position, CursorPagePlan(source),
        direction, targetX, caretPageHint, caretAffinity, shaper);
  }
  return _moveToLineInPositioned(
      state, position, layout, direction, targetX, caretAffinity, shaper);
}

LineIndex _indexOf(Object layout) => switch (layout) {
      List<PageBox>() => getPagesLineIndex(layout),
      LayoutBox() => getLineIndex(layout),
      _ => throw ArgumentError.value(layout, 'layout', 'unsupported layout'),
    };

LineMoveResult? _moveToLineInPositioned(
  State state,
  Position position,
  Object layout,
  String direction,
  double? targetX,
  CaretAffinity? caretAffinity,
  TextShaper? shaper,
) {
  final current = resolvePixelPosition(state, position, layout,
      shaper: shaper, caretAffinity: caretAffinity);
  if (current == null) return null;
  final x = targetX ?? current.x;
  final context = selectionContextOf(state, position.blockId);
  final lines = makeContextFilter(state, context)(_indexOf(layout).all);
  if (lines.isEmpty) return null;
  final idx = pickSoftWrapLine(lines, position, caretAffinity);
  if (idx < 0) return null;

  if (direction == 'up') {
    if (idx == 0) {
      return context == state.rootId ? _startOfDocument(state, x) : null;
    }
    return _resolveTargetLine(state, layout, x, lines[idx - 1], shaper);
  }
  if (idx == lines.length - 1) {
    return context == state.rootId ? _endOfDocument(state, x) : null;
  }
  return _resolveTargetLine(state, layout, x, lines[idx + 1], shaper);
}

LineMoveResult? _moveToLineVirtual(
  State state,
  Position position,
  CursorPagePlan plan,
  String direction,
  double? targetX,
  int? caretPageHint,
  CaretAffinity? caretAffinity,
  TextShaper? shaper,
) {
  final endPage = plan.pageIndexOfBlock(position.blockId);
  final span = plan.pageSpanOfBlock(position.blockId);
  if (endPage < 0) {
    final templatePage =
        _templatePageWithLines(state, plan, position.blockId, caretPageHint);
    final page = templatePage >= 0
        ? templatePage
        : _firstNonNegative([
            () => resolveFootnoteBlockPage(state, plan, position),
            () => resolveNestedMainTreeBlockPage(state, plan, position),
          ]);
    if (page < 0) {
      // Stale-caret programmer error: dev-throw; prod no-op (TS).
      devThrowUnmappedCaret('moveToLineVirtual', position.blockId.value);
      return null;
    }
    return _moveToLineOnPage(
        state, position, plan, direction, targetX, page, caretAffinity, shaper);
  }
  if (span != null && span.first != span.last) {
    return _moveToLineInSpanningBlock(
        state, position, plan, direction, targetX, span, caretAffinity, shaper);
  }
  final current = resolvePixelPosition(state, position, plan.source,
      shaper: shaper, caretAffinity: caretAffinity);
  if (current == null) return null;
  return _moveToLineOnPage(state, position, plan, direction, targetX,
      current.pageIndex, caretAffinity, shaper);
}

int _firstNonNegative(List<int Function()> resolvers) {
  for (final resolve in resolvers) {
    final p = resolve();
    if (p >= 0) return p;
  }
  return -1;
}

LineMoveResult? _moveToLineInSpanningBlock(
  State state,
  Position position,
  CursorPagePlan plan,
  String direction,
  double? targetX,
  ({int first, int last}) span,
  CaretAffinity? caretAffinity,
  TextShaper? shaper,
) {
  final tree = plan.source;
  final blockLines = collectBlockLinesAcrossPages(tree, position.blockId, span);
  final idx = pickSoftWrapLine(blockLines, position, caretAffinity);
  if (idx < 0) {
    final current = resolvePixelPosition(state, position, tree,
        shaper: shaper, caretAffinity: caretAffinity);
    if (current == null) return null;
    return _moveToLineOnPage(state, position, plan, direction, targetX,
        current.pageIndex, caretAffinity, shaper);
  }
  final caretLine = blockLines[idx];
  final current = resolvePixelPosition(state, position, tree,
      shaper: shaper,
      caretPageHint: caretLine.pageIndex,
      caretAffinity: caretAffinity);
  if (current == null) return null;
  final x = targetX ?? current.x;
  if (direction == 'up') {
    if (idx > 0) {
      final target = blockLines[idx - 1];
      return _resolveTargetLine(
          state, tree.getPage(target.pageIndex), x, target, shaper);
    }
    return _moveToLineOnPage(state, position, plan, 'up', x,
        blockLines.first.pageIndex, caretAffinity, shaper);
  }
  if (idx < blockLines.length - 1) {
    final target = blockLines[idx + 1];
    return _resolveTargetLine(
        state, tree.getPage(target.pageIndex), x, target, shaper);
  }
  return _moveToLineOnPage(state, position, plan, 'down', x,
      blockLines.last.pageIndex, caretAffinity, shaper);
}

LineMoveResult? _moveToLineOnPage(
  State state,
  Position position,
  CursorPagePlan plan,
  String direction,
  double? targetX,
  int p,
  CaretAffinity? caretAffinity,
  TextShaper? shaper,
) {
  final tree = plan.source;
  final current = resolvePixelPosition(state, position, tree,
      shaper: shaper, caretPageHint: p, caretAffinity: caretAffinity);
  if (current == null) return null;
  final x = targetX ?? current.x;
  final context = selectionContextOf(state, position.blockId);
  final filter = makeContextFilter(state, context);
  final pageLines = filter(getLineIndex(tree.getPage(p)).all);
  final idx = pickSoftWrapLine(pageLines, position, caretAffinity);
  if (idx < 0) return null;

  if (direction == 'up') {
    if (idx > 0) {
      return _resolveTargetLine(
          state, tree.getPage(p), x, pageLines[idx - 1], shaper);
    }
    if (context != state.rootId) return null;
    if (p > 0) {
      final prev = filter(getLineIndex(tree.getPage(p - 1)).all);
      if (prev.isEmpty) return _startOfDocument(state, x);
      return _resolveTargetLine(
          state, tree.getPage(p - 1), x, prev.last, shaper);
    }
    return _startOfDocument(state, x);
  }
  if (idx < pageLines.length - 1) {
    return _resolveTargetLine(
        state, tree.getPage(p), x, pageLines[idx + 1], shaper);
  }
  if (context != state.rootId) return null;
  if (p < plan.pageCount - 1) {
    final next = filter(getLineIndex(tree.getPage(p + 1)).all);
    if (next.isEmpty) return _endOfDocument(state, x);
    return _resolveTargetLine(
        state, tree.getPage(p + 1), x, next.first, shaper);
  }
  return _endOfDocument(state, x);
}

/// The template page carrying [blockId]'s lines (hint first, then the
/// default carrying page), or `-1`.
int _templatePageWithLines(
  State state,
  CursorPagePlan plan,
  BlockId blockId,
  int? caretPageHint,
) {
  final page = resolveTemplateBlockPage(state, plan, blockId, caretPageHint);
  if (page < 0) return -1;
  if (getLineIndex(plan.source.getPage(page)).linesOf(blockId).isNotEmpty) {
    return page;
  }
  if (caretPageHint != null) {
    final defaultPage = resolveTemplateBlockPage(state, plan, blockId, null);
    if (defaultPage >= 0 &&
        defaultPage != page &&
        getLineIndex(plan.source.getPage(defaultPage))
            .linesOf(blockId)
            .isNotEmpty) {
      return defaultPage;
    }
  }
  return -1;
}

/// Land on [target] at inline goal [x] (clamped into the line) by
/// hit-testing the line's block-start edge on its page.
LineMoveResult? _resolveTargetLine(
  State state,
  Object pageOrLayout,
  double x,
  AbsoluteLineBox target,
  TextShaper? shaper,
) {
  final am = axisMapFor(target.line.writingMode, target.line.direction);
  final start = lineCoordOf(target, am.inline);
  final extent = lineSizeAlong(target, am.inline);
  final goal = x < start ? start : (x > start + extent ? start + extent : x);
  final reversed = target.line.writingMode == WritingMode.verticalRl;
  final blockCoord = reversed
      ? lineCoordOf(target, am.block) + lineSizeAlong(target, am.block)
      : lineCoordOf(target, am.block);
  final clickX = am.inline == 'x' ? goal : blockCoord;
  final clickY = am.inline == 'y' ? goal : blockCoord;
  final hit = resolvePositionFromPixel(state, pageOrLayout, clickX, clickY,
      pageIndex: target.pageIndex, shaper: shaper);
  if (hit == null) return null;
  return LineMoveResult(
      position: hit.position, targetX: x, caretAffinity: hit.caretAffinity);
}

LineMoveResult? _startOfDocument(State state, double x) {
  final root = getBlock(state, state.rootId);
  if (root == null) return null;
  final first = firstLeafBlock(state, root);
  return LineMoveResult(
      position: Position(blockId: first.id, offset: 0),
      targetX: x,
      caretAffinity: 'after');
}

LineMoveResult? _endOfDocument(State state, double x) {
  final root = getBlock(state, state.rootId);
  if (root == null) return null;
  final last = lastLeafBlock(state, root);
  final content = last.inlineContent;
  return LineMoveResult(
      position: Position(
          blockId: last.id,
          offset: content == null ? 0 : inlineContentLength(content)),
      targetX: x,
      caretAffinity: 'before');
}

/// Move to the logical start (`'start'`) or end (`'end'`) of the visual line
/// containing [position] (TS `moveToLineBoundary`). Home/End are LOGICAL:
/// `inlineOffsetStart` / `inlineOffsetEnd` in both directions; the result's
/// affinity (`'after'` / `'before'`) renders it at the right visual edge.
LineMoveResult? moveToLineBoundary(
  State state,
  Position position,
  Object layout,
  String boundary, {
  CaretAffinity? caretAffinity,
  int? caretPageHint,
}) {
  final source = cursorPageSourceOf(layout);
  AbsoluteLineBox? line;
  if (source != null) {
    final plan = CursorPagePlan(source);
    var p = plan.pageIndexOfBlock(position.blockId);
    final span = plan.pageSpanOfBlock(position.blockId);
    if (p >= 0 && span != null && span.first != span.last) {
      final lines =
          collectBlockLinesAcrossPages(source, position.blockId, span);
      final idx = pickSoftWrapLine(lines, position, caretAffinity);
      if (idx < 0) return _stay(position);
      line = lines[idx];
    } else {
      if (p < 0) {
        p = _templatePageWithLines(
            state, plan, position.blockId, caretPageHint);
        if (p < 0) {
          p = _firstNonNegative([
            () => resolveFootnoteBlockPage(state, plan, position),
            () => resolveNestedMainTreeBlockPage(state, plan, position),
          ]);
        }
        if (p < 0) {
          // Stale-caret programmer error: dev-throw; prod Home/End no-op.
          devThrowUnmappedCaret('moveToLineBoundary', position.blockId.value);
          return _stay(position);
        }
      }
      final pageLines = getLineIndex(source.getPage(p)).all;
      final idx = pickSoftWrapLine(pageLines, position, caretAffinity);
      if (idx < 0) return _stay(position);
      line = pageLines[idx];
    }
  } else {
    final lines = _indexOf(layout).all;
    if (lines.isEmpty) return null;
    final idx = pickSoftWrapLine(lines, position, caretAffinity);
    if (idx < 0) return null;
    line = lines[idx];
  }
  final am = axisMapFor(line.line.writingMode, line.line.direction);
  final start = lineCoordOf(line, am.inline);
  if (boundary == 'start') {
    return LineMoveResult(
      position:
          Position(blockId: line.ownerBlockId, offset: line.inlineOffsetStart),
      targetX: start,
      caretAffinity: 'after',
    );
  }
  if (boundary == 'end') {
    return LineMoveResult(
      position:
          Position(blockId: line.ownerBlockId, offset: line.inlineOffsetEnd),
      targetX: start + lineSizeAlong(line, am.inline),
      caretAffinity: 'before',
    );
  }
  return null;
}

LineMoveResult _stay(Position position) =>
    LineMoveResult(position: position, targetX: 0, caretAffinity: 'after');
