/// Flat, page-relative line index over a positioned layout tree.
///
/// Port of `packages/print/src/cursor/line-flatten.ts`.
///
/// Coordinate contract (same as TS): inside a [PageBox] every descendant is
/// walked from the page-local origin `(0, 0)` — the page's own `(x, y)` (its
/// document-strip offset) is NOT part of the descendant frame. A line's
/// `absoluteX/absoluteY` therefore equal `block.x + line.x` (page-relative,
/// margins included), and a run's absolute coord adds `run.x` on top (runs are
/// line-relative). Non-paginated subtrees are walked from the caller-supplied
/// origin.
///
/// Not ported (no Dart layout counterpart yet): `inverseTransform` (CSS
/// transforms are not laid out in Dart) and `absoluteChildren` (abs-pos
/// subtrees). The ancestor clip lives in `ancestor_clip.dart`.
library;

import '../../cursor/selection.dart';
import '../../state/block_compare.dart' show selectionContextOf;
import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';

/// UTF-16 / state offset span helpers for a Dart [LineBox] (TS `LineBox`
/// carries `inlineOffsetStart`/`inlineOffsetEnd` directly).
extension LineBoxOffsets on LineBox {
  /// First state offset this line owns (TS `inlineOffsetStart`).
  int get inlineOffsetStart => offsetStart;

  /// State offset just past the last one this line owns (TS
  /// `inlineOffsetEnd`): the start plus every run's `offsetLength`.
  int get inlineOffsetEnd {
    var end = offsetStart;
    for (final child in children) {
      if (child is TextRunBox) end += child.offsetLength;
    }
    return end;
  }
}

/// A [LineBox] paired with its absolute (page-relative) coordinates and the
/// page it lives on (TS `AbsoluteLineBox`). Line identity is [line] (the
/// LineBox reference itself).
class AbsoluteLineBox {
  final LineBox line;
  final double absoluteX;
  final double absoluteY;
  final int pageIndex;

  const AbsoluteLineBox({
    required this.line,
    required this.absoluteX,
    required this.absoluteY,
    required this.pageIndex,
  });

  BlockId get ownerBlockId => line.ownerBlockId!;
  int get inlineOffsetStart => line.inlineOffsetStart;
  int get inlineOffsetEnd => line.inlineOffsetEnd;
}

/// Children of a container box in paint/document order; `const []` for
/// leaves. [MultiColumnBox] columns are descended left-to-right (each column
/// holds a contiguous document-order run, so the concatenation IS reading
/// order).
List<LayoutBox> cursorChildrenOf(LayoutBox box) => switch (box) {
      BlockBox(:final children) => children,
      LineBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      MultiColumnBox(:final columns) => columns,
      _ => const <LayoutBox>[],
    };

/// Named slots of [page] that are NOT already flattened into its children
/// (legacy pages copied slot children into `children`).
List<BlockBox> _distinctSlots(PageBox page, Iterable<BlockBox?> slots) {
  final out = <BlockBox>[];
  for (final slot in slots) {
    if (slot == null) continue;
    final flattened = slot.children.any(
        (child) => page.children.any((existing) => identical(existing, child)));
    if (!flattened) out.add(slot);
  }
  return out;
}

/// Walk a layout tree, appending every owned [LineBox] with absolute
/// coordinates to [out] (TS `collectLineBoxes`).
///
/// A [PageBox] is a frame: its header slot, body children, footer slot and
/// footnote slot are walked (in that order) from the page-local origin
/// `(0, 0)` and stamped with the page's `pageIndex`. Lines without an owner
/// block are not caret targets and are skipped.
void collectLineBoxes(
  LayoutBox box,
  double parentX,
  double parentY,
  List<AbsoluteLineBox> out, {
  int pageIndex = 0,
}) {
  if (box is TextRunBox || box is MarkerBox || box is ImageBox) return;
  if (box is PageBox) {
    for (final slot in _distinctSlots(box, [box.headerSlot])) {
      collectLineBoxes(slot, 0, 0, out, pageIndex: box.pageIndex);
    }
    for (final child in box.children) {
      collectLineBoxes(child, 0, 0, out, pageIndex: box.pageIndex);
    }
    for (final slot
        in _distinctSlots(box, [box.footerSlot, box.footnoteSlot])) {
      collectLineBoxes(slot, 0, 0, out, pageIndex: box.pageIndex);
    }
    return;
  }
  final absX = parentX + box.x;
  final absY = parentY + box.y;
  if (box is LineBox) {
    if (box.ownerBlockId != null) {
      out.add(AbsoluteLineBox(
          line: box, absoluteX: absX, absoluteY: absY, pageIndex: pageIndex));
    }
    // Descend for nested lines of inline-block descendants (none of the
    // run/marker leaves emit anything).
    for (final child in box.children) {
      collectLineBoxes(child, absX, absY, out, pageIndex: pageIndex);
    }
    return;
  }
  for (final child in cursorChildrenOf(box)) {
    collectLineBoxes(child, absX, absY, out, pageIndex: pageIndex);
  }
}

/// Indexed view of every [AbsoluteLineBox] in a layout tree (TS `LineIndex`):
/// [all] in document order, [byBlock] grouped by owner preserving order.
class LineIndex {
  final List<AbsoluteLineBox> all;
  final Map<BlockId, List<AbsoluteLineBox>> byBlock;

  const LineIndex({required this.all, required this.byBlock});

  factory LineIndex.of(List<AbsoluteLineBox> all) {
    final byBlock = <BlockId, List<AbsoluteLineBox>>{};
    for (final al in all) {
      (byBlock[al.ownerBlockId] ??= <AbsoluteLineBox>[]).add(al);
    }
    return LineIndex(all: List.unmodifiable(all), byBlock: byBlock);
  }

  /// The lines owned by [blockId] (empty when none).
  List<AbsoluteLineBox> linesOf(BlockId blockId) =>
      byBlock[blockId] ?? const <AbsoluteLineBox>[];
}

final Expando<LineIndex> _lineIndexCache = Expando<LineIndex>('lineIndex');

/// The [LineIndex] of a layout-tree root, built on first access and memoized
/// by reference (TS `getLineIndex`'s `WeakMap`). Layout boxes are immutable,
/// so a new layout cycle (new root) naturally misses the cache.
LineIndex getLineIndex(LayoutBox root) {
  final cached = _lineIndexCache[root];
  if (cached != null) return cached;
  final all = <AbsoluteLineBox>[];
  collectLineBoxes(root, 0, 0, all);
  final index = LineIndex.of(all);
  _lineIndexCache[root] = index;
  return index;
}

/// The [LineIndex] of a paginated layout given as its page list — the Dart
/// counterpart of TS `getLineIndex(paginatedRoot)`. Per-page indexes are
/// memoized, so this only concatenates.
LineIndex getPagesLineIndex(List<PageBox> pages) {
  if (pages.length == 1) return getLineIndex(pages.single);
  final all = <AbsoluteLineBox>[
    for (final page in pages) ...getLineIndex(page).all,
  ];
  return LineIndex.of(all);
}

/// Context filter: constrain a flat line list to ONE editing context (TS
/// `makeContextFilter`). The page body and each header/footer/footnote body
/// are isolated contexts; a line is kept only when its owner's selection
/// context equals [context]. Returns the SAME list when every line already
/// matches.
List<AbsoluteLineBox> Function(List<AbsoluteLineBox>) makeContextFilter(
  State state,
  BlockId? context,
) {
  final memo = <BlockId, BlockId?>{};
  BlockId? ctxOf(BlockId id) =>
      memo.putIfAbsent(id, () => _safeContextOf(state, id));
  return (lines) {
    var allSame = true;
    for (final l in lines) {
      if (ctxOf(l.ownerBlockId) != context) {
        allSame = false;
        break;
      }
    }
    if (allSame) return lines;
    return [
      for (final l in lines)
        if (ctxOf(l.ownerBlockId) == context) l,
    ];
  };
}

BlockId? _safeContextOf(State state, BlockId id) {
  try {
    return selectionContextOf(state, id);
  } on StateError {
    return null;
  }
}

/// Kind of a [LineLeaf]: a text run, or an atomic inline (inline-block /
/// embed — a Dart [TextRunBox] carrying an `embedKey`).
enum LineLeafKind { textRun, inlineBlock }

/// A caret-relevant leaf of a line with absolute coordinates (TS `LineLeaf`).
class LineLeaf {
  final LineLeafKind kind;
  final TextRunBox box;
  final double absoluteX;
  final double absoluteY;
  final double width;
  final double height;

  /// STATE-offset span this leaf owns (`offsetLength`; 1 for an atom).
  final int offsetContribution;

  const LineLeaf({
    required this.kind,
    required this.box,
    required this.absoluteX,
    required this.absoluteY,
    required this.width,
    required this.height,
    required this.offsetContribution,
  });
}

/// The leaf's coordinate along a PHYSICAL axis (`'x'` / `'y'`).
double coordOf(LineLeaf leaf, String axis) =>
    axis == 'x' ? leaf.absoluteX : leaf.absoluteY;

/// The leaf's extent along a PHYSICAL axis.
double sizeAlong(LineLeaf leaf, String axis) =>
    axis == 'x' ? leaf.width : leaf.height;

/// A line's start coordinate along a PHYSICAL axis.
double lineCoordOf(AbsoluteLineBox line, String axis) =>
    axis == 'x' ? line.absoluteX : line.absoluteY;

/// A line's PHYSICAL extent along an axis (logical sizes projected through
/// the line's own axis map).
double lineSizeAlong(AbsoluteLineBox line, String axis) {
  final lb = line.line;
  final am = axisMapFor(lb.writingMode, lb.direction);
  return am.inline == axis ? lb.inlineSize : lb.blockSize;
}

/// Walk one line's leaves in VISUAL (post-bidi-reorder) order with absolute
/// coordinates (TS `collectLineLeaves`). [lineAbsX]/[lineAbsY] are the
/// line's absolute origin; run geometry is line-relative so each leaf is at
/// `lineAbs + run.x/y`.
List<LineLeaf> collectLineLeaves(
    LineBox line, double lineAbsX, double lineAbsY) {
  final out = <LineLeaf>[];
  for (final child in line.children) {
    if (child is! TextRunBox) continue;
    final atom = child.embedKey != null;
    out.add(LineLeaf(
      kind: atom ? LineLeafKind.inlineBlock : LineLeafKind.textRun,
      box: child,
      absoluteX: lineAbsX + child.x,
      absoluteY: lineAbsY + child.y,
      width: child.width,
      height: child.height,
      offsetContribution: child.offsetLength,
    ));
  }
  return out;
}

/// THE soft-wrap line picker (TS `pickSoftWrapLine`): index of the line in
/// [lines] owning [position], or `-1` when no line belongs to its block.
///
/// Only `position.blockId`'s own lines are candidates. At an exact line-end
/// boundary with a next same-block line the caret prefers that next line's
/// start, unless [caretAffinity] is `'before'` (which pins it to this line's
/// end). A past-block-end offset returns the last own line.
int pickSoftWrapLine(
  List<AbsoluteLineBox> lines,
  Position position, [
  CaretAffinity? caretAffinity,
]) {
  var candidate = -1;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i].line;
    if (l.ownerBlockId != position.blockId) continue;
    candidate = i;
    if (position.offset < l.inlineOffsetStart) return i;
    final end = l.inlineOffsetEnd;
    if (position.offset <= end) {
      if (position.offset == end && caretAffinity != 'before') {
        for (var j = i + 1; j < lines.length; j++) {
          if (lines[j].line.ownerBlockId == position.blockId) return j;
        }
      }
      return i;
    }
  }
  return candidate;
}

/// Affinity-blind soft-wrap pick (TS `findLineForPosition`).
int findLineForPosition(List<AbsoluteLineBox> lines, Position position) =>
    pickSoftWrapLine(lines, position);
