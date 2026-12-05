/// Visual (bidi-aware) horizontal cursor motion and line resolution helpers.
///
/// Port of `packages/print/src/cursor/visual-motion.ts`.
library;

import '../../cursor/grapheme_utils.dart';
import '../../cursor/selection.dart';
import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/inline_content.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';

/// Object Replacement Character — one state unit per embed, for grapheme stepping.
const String _embedChar = '\uFFFC';

/// A laid-out [LineBox] with its owning [PageBox] and page-space coordinates.
class PlacedLine {
  final PageBox page;
  final LineBox line;
  final double x;
  final double y;

  const PlacedLine({
    required this.page,
    required this.line,
    required this.x,
    required this.y,
  });

  int get offsetStart => line.offsetStart;

  int get offsetEnd =>
      line.offsetStart +
      line.children
          .whereType<TextRunBox>()
          .fold<int>(0, (sum, r) => sum + r.offsetLength);
}

/// Step one grapheme boundary in [direction] (`'forward'` or `'backward'`)
/// from [offset].
typedef GraphemeStepper = int Function(int offset, String direction);

/// Resolve the [PlacedLine] containing [position], honoring [caretAffinity]
/// at soft-wrap boundaries.
PlacedLine? resolveLineForPosition(
  State state,
  Position position,
  List<PageBox> pages, {
  CaretAffinity caretAffinity = 'after',
}) {
  final ownLines = <PlacedLine>[];

  void walk(PageBox page, LayoutBox box, double parentX, double parentY) {
    final x = parentX + box.x;
    final y = parentY + box.y;
    if (box is LineBox) {
      if (box.ownerBlockId == position.blockId) {
        ownLines.add(PlacedLine(page: page, line: box, x: x, y: y));
      }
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

  if (ownLines.isEmpty) return null;

  final matches = <PlacedLine>[];
  for (final l in ownLines) {
    if (position.offset >= l.offsetStart && position.offset <= l.offsetEnd) {
      matches.add(l);
    }
  }
  if (matches.isEmpty) return ownLines.first;
  if (matches.length == 1) return matches.first;
  return caretAffinity == 'before' ? matches.first : matches.last;
}

/// Build the block's full state-indexed text: text items concatenated, each
/// embed represented as a single U+FFFC code unit.
String _blockDocumentText(State state, BlockId blockId) {
  final block = resolveBlock(state, blockId)?.block;
  if (block == null || block.inlineContent == null) return '';
  final buf = StringBuffer();
  for (final item in block.inlineContent!.items) {
    buf.write(item is TextItem ? item.text : _embedChar);
  }
  return buf.toString();
}

/// Return a [GraphemeStepper] over [blockId]'s state-indexed text, treating
/// every embed as one atomic unit.
GraphemeStepper buildBlockGraphemeStepper(State state, BlockId blockId) {
  final blockText = _blockDocumentText(state, blockId);
  return (int offset, String direction) => direction == 'forward'
      ? nextGraphemeBoundary(blockText, offset)
      : prevGraphemeBoundary(blockText, offset);
}

/// Move one visual grapheme `'left'` or `'right'` from [position] on its
/// current line, respecting bidi run direction (`Direction.rtl` reverses
/// logical progression relative to visual left/right).
///
/// Returns `null` when [position] cannot be resolved or is already at the
/// visual boundary of the line.
Position? moveVisuallyOnLine(
  State state,
  Position position,
  List<PageBox> pages,
  String visualDirection, {
  CaretAffinity caretAffinity = 'after',
}) {
  final placed = resolveLineForPosition(
    state,
    position,
    pages,
    caretAffinity: caretAffinity,
  );
  if (placed == null) return null;

  final stepper = buildBlockGraphemeStepper(state, position.blockId);
  final runs = placed.line.children.whereType<TextRunBox>().toList();
  if (runs.isEmpty) return null;

  // Determine the run containing `position.offset`.
  var accOffset = placed.offsetStart;
  var runIndex = -1;
  for (var i = 0; i < runs.length; i++) {
    final r = runs[i];
    final start = r.logicalOffsetStart ?? accOffset;
    final end = start + r.offsetLength;
    if (position.offset >= start && position.offset <= end) {
      runIndex = i;
      break;
    }
    accOffset = end;
  }
  if (runIndex < 0) return null;

  final run = runs[runIndex];
  final runStart = run.logicalOffsetStart ?? placed.offsetStart;
  final runEnd = runStart + run.offsetLength;
  final isRtl = run.direction == Direction.rtl;

  // In LTR: visual right = logical forward, visual left = logical backward.
  // In RTL: visual right = logical backward, visual left = logical forward.
  final movingRight = visualDirection == 'right';
  final logicalForward = isRtl ? !movingRight : movingRight;

  if (logicalForward) {
    if (position.offset < runEnd) {
      final next = stepper(position.offset, 'forward');
      return Position(
        blockId: position.blockId,
        offset: next.clamp(runStart, runEnd),
      );
    }
  } else {
    if (position.offset > runStart) {
      final prev = stepper(position.offset, 'backward');
      return Position(
        blockId: position.blockId,
        offset: prev.clamp(runStart, runEnd),
      );
    }
  }

  // Step into the adjacent visual run on the same line, if any.
  final nextRunIndex = movingRight ? runIndex + 1 : runIndex - 1;
  if (nextRunIndex < 0 || nextRunIndex >= runs.length) return null;

  final nextRun = runs[nextRunIndex];
  final nextStart = nextRun.logicalOffsetStart ?? placed.offsetStart;
  final nextEnd = nextStart + nextRun.offsetLength;
  final nextIsRtl = nextRun.direction == Direction.rtl;

  // Entering from the left edge of `nextRun` vs right edge of `nextRun`.
  final enterFromLeft = movingRight;
  final enterLogicalStart = nextIsRtl ? !enterFromLeft : enterFromLeft;
  final entryOffset = enterLogicalStart ? nextStart : nextEnd;
  final targetOffset = enterLogicalStart
      ? stepper(entryOffset, 'forward').clamp(nextStart, nextEnd)
      : stepper(entryOffset, 'backward').clamp(nextStart, nextEnd);

  return Position(blockId: position.blockId, offset: targetOffset);
}
