/// Vertical line navigation and Home/End line-boundary motion.
///
/// Port of `packages/print/src/cursor/line-navigation.ts`.
library;

import '../../cursor/selection.dart';
import '../../state/block_position.dart';
import '../../state/inline_content.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import 'hit_test.dart';

/// Result of a vertical line move or line-boundary jump.
class LineMoveResult {
  final Position position;
  final double targetX;
  final CaretAffinity caretAffinity;

  const LineMoveResult({
    required this.position,
    required this.targetX,
    required this.caretAffinity,
  });
}

class _AbsLine {
  final PageBox page;
  final LineBox line;
  final double x;
  final double y;

  const _AbsLine(this.page, this.line, this.x, this.y);

  int get offsetStart => line.offsetStart;

  int get offsetEnd =>
      line.offsetStart +
      line.children
          .whereType<TextRunBox>()
          .fold<int>(0, (sum, r) => sum + r.offsetLength);
}

List<_AbsLine> _collectAllLines(List<PageBox> pages) {
  final out = <_AbsLine>[];
  void walk(PageBox page, LayoutBox box, double parentX, double parentY) {
    final x = parentX + box.x;
    final y = parentY + box.y;
    if (box is LineBox && box.ownerBlockId != null) {
      out.add(_AbsLine(page, box, x, y));
      return;
    }
    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };
    for (final child in children) {
      walk(page, child, x, y);
    }
  }

  for (final page in pages) {
    for (final child in page.children) {
      walk(page, child, page.x, page.y);
    }
    for (final slot in [page.headerSlot, page.footerSlot, page.footnoteSlot]) {
      if (slot == null) continue;
      final flattened = slot.children
          .any((c) => page.children.any((existing) => identical(existing, c)));
      if (!flattened) walk(page, slot, page.x, page.y);
    }
  }
  return out;
}

int _findLineIndex(
  List<_AbsLine> lines,
  Position position,
  CaretAffinity affinity,
) {
  final matches = <int>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.line.ownerBlockId != position.blockId) continue;
    if (position.offset >= l.offsetStart && position.offset <= l.offsetEnd) {
      matches.add(i);
    }
  }
  if (matches.isEmpty) {
    // Fallback to nearest line belonging to the same block.
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].line.ownerBlockId == position.blockId) return i;
    }
    return -1;
  }
  if (matches.length == 1) return matches.first;
  // Soft-wrap seam: `'before'` stays on the earlier line, `'after'` moves to
  // the later line.
  return affinity == 'before' ? matches.first : matches.last;
}

/// Move cursor to the visual line above (`direction == 'up'`) or below
/// (`direction == 'down'`) [position], preserving the inline-axis column
/// [targetX] across consecutive vertical moves.
LineMoveResult? moveToLine(
  State state,
  Position position,
  List<PageBox> pages,
  String direction, {
  double? targetX,
  CaretAffinity caretAffinity = 'after',
}) {
  final lines = _collectAllLines(pages);
  if (lines.isEmpty) return null;

  final currentIdx = _findLineIndex(lines, position, caretAffinity);
  if (currentIdx < 0) return null;

  final current = lines[currentIdx];
  final vertical = current.line.writingMode != WritingMode.horizontalTb;
  final currentCaret =
      caretRectForPosition(current.page, position, caretAffinity);
  final goal = targetX ??
      (currentCaret != null
          ? (vertical ? currentCaret.y : currentCaret.x)
          : (vertical ? current.y : current.x));

  if (direction == 'up') {
    if (currentIdx == 0) {
      final first = lines.first;
      final firstId = first.line.ownerBlockId!;
      return LineMoveResult(
        position: Position(blockId: firstId, offset: 0),
        targetX: goal,
        caretAffinity: 'after',
      );
    }
    return _landOnLine(lines[currentIdx - 1], goal, vertical);
  }

  if (direction == 'down') {
    if (currentIdx == lines.length - 1) {
      final last = lines.last;
      final lastId = last.line.ownerBlockId!;
      final block = resolveBlock(state, lastId)?.block;
      final endOffset = block?.inlineContent != null
          ? inlineContentLength(block!.inlineContent!)
          : last.offsetEnd;
      return LineMoveResult(
        position: Position(blockId: lastId, offset: endOffset),
        targetX: goal,
        caretAffinity: 'before',
      );
    }
    return _landOnLine(lines[currentIdx + 1], goal, vertical);
  }

  return null;
}

LineMoveResult _landOnLine(_AbsLine target, double goal, bool vertical) {
  final px = vertical
      ? target.x + target.line.width / 2
      : goal.clamp(target.x, target.x + target.line.width);
  final py = vertical
      ? goal.clamp(target.y, target.y + target.line.height)
      : target.y + target.line.height / 2;

  final hit = hitTestPage(target.page, px, py);
  final pos = (hit != null && hit.blockId == target.line.ownerBlockId)
      ? Position(
          blockId: hit.blockId,
          offset: hit.offset.clamp(target.offsetStart, target.offsetEnd),
        )
      : Position(
          blockId: target.line.ownerBlockId!,
          offset: goal <= (vertical ? target.y : target.x)
              ? target.offsetStart
              : target.offsetEnd,
        );

  final affinity =
      pos.offset == target.offsetEnd && target.offsetEnd > target.offsetStart
          ? 'before'
          : 'after';

  return LineMoveResult(
    position: pos,
    targetX: goal,
    caretAffinity: affinity,
  );
}

/// Move cursor to the visual start (`boundary == 'start'`) or end
/// (`boundary == 'end'`) of the line containing [position].
LineMoveResult? moveToLineBoundary(
  State state,
  Position position,
  List<PageBox> pages,
  String boundary, {
  CaretAffinity caretAffinity = 'after',
}) {
  final lines = _collectAllLines(pages);
  if (lines.isEmpty) return null;

  final idx = _findLineIndex(lines, position, caretAffinity);
  if (idx < 0) return null;

  final current = lines[idx];
  final owner = current.line.ownerBlockId!;

  if (boundary == 'start') {
    return LineMoveResult(
      position: Position(blockId: owner, offset: current.offsetStart),
      targetX: current.x,
      caretAffinity: 'after',
    );
  }
  if (boundary == 'end') {
    return LineMoveResult(
      position: Position(blockId: owner, offset: current.offsetEnd),
      targetX: current.x + current.line.width,
      caretAffinity: 'before',
    );
  }
  return null;
}
