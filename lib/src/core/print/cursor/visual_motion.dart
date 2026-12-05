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
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import 'cursor_position.dart';
import 'line_bidi.dart';
import 'line_flatten.dart';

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

/// Resolve the [AbsoluteLineBox] (page-relative) the caret at [position]
/// renders on (TS `resolveLineForPosition`): the block's own lines with the
/// shared soft-wrap rule; for a paged layout only the caret's page (resolved
/// via [resolvePixelPosition], honoring [caretPageHint]) is consulted.
AbsoluteLineBox? resolveAbsoluteLineForPosition(
  State state,
  Position position,
  Object layout, {
  int? caretPageHint,
  CaretAffinity? caretAffinity,
}) {
  final List<AbsoluteLineBox> ownLines;
  final source = cursorPageSourceOf(layout);
  if (source != null) {
    final pixel = resolvePixelPosition(state, position, source,
        caretPageHint: caretPageHint, caretAffinity: caretAffinity);
    if (pixel == null) return null;
    ownLines =
        getLineIndex(source.getPage(pixel.pageIndex)).linesOf(position.blockId);
  } else if (layout is List<PageBox>) {
    ownLines = getPagesLineIndex(layout).linesOf(position.blockId);
  } else if (layout is LayoutBox) {
    ownLines = getLineIndex(layout).linesOf(position.blockId);
  } else {
    throw ArgumentError.value(layout, 'layout', 'unsupported layout');
  }
  if (ownLines.isEmpty) return null;
  final idx = pickSoftWrapLine(ownLines, position, caretAffinity);
  return ownLines[idx >= 0 ? idx : 0];
}

/// One visual caret step (`'left'` / `'right'`) from [position] on the line
/// it renders on (TS `moveVisually` over `buildLineBidiView`): bidi-aware,
/// with the dual-caret flip at direction boundaries. Returns `null` when the
/// line cannot be resolved; an exit across the line edge is reported as
/// [MoveVisuallyResult.isExit].
MoveVisuallyResult? moveVisuallyInLayout(
  State state,
  Position position,
  Object layout,
  String visualDirection, {
  CaretAffinity? caretAffinity,
  int? caretPageHint,
}) {
  final line = resolveAbsoluteLineForPosition(state, position, layout,
      caretPageHint: caretPageHint, caretAffinity: caretAffinity);
  if (line == null) return null;
  final step = buildBlockGraphemeStepper(state, position.blockId);
  return moveVisually(buildLineBidiView(line), position.offset, caretAffinity,
      visualDirection, step);
}

/// Move one visual grapheme `'left'` or `'right'` from [position] on its
/// current line (legacy position-only form of [moveVisuallyInLayout]).
///
/// Returns `null` when [position] cannot be resolved or the motion exits the
/// line's visual edge.
Position? moveVisuallyOnLine(
  State state,
  Position position,
  List<PageBox> pages,
  String visualDirection, {
  CaretAffinity caretAffinity = 'after',
}) {
  final result = moveVisuallyInLayout(state, position, pages, visualDirection,
      caretAffinity: caretAffinity);
  if (result == null || result.isExit) return null;
  return Position(blockId: position.blockId, offset: result.offset!);
}
