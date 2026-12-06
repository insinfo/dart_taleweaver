/// Per-page spatial index for atomic object blocks (images, horizontal rules,
/// and other atomic-leaf boxes) used for object hit-testing and selection.
///
/// Port of `packages/print/src/cursor/atomic-box-index.ts`.
library;

import '../../state/block_id.dart';
import '../../state/span_iteration.dart';
import '../../state/state.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';

/// One indexed atomic box in page-local physical coordinates.
class AtomicBoxEntry {
  final BlockId blockId;
  final LayoutBox box;
  final double x;
  final double y;
  final double width;
  final double height;
  final int pageIndex;

  const AtomicBoxEntry({
    required this.blockId,
    required this.box,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.pageIndex,
  });

  bool contains(double px, double py) =>
      px >= x && px < x + width && py >= y && py < y + height;
}

/// Spatial index of atomic boxes on a single [PageBox], in paint order.
class AtomicBoxIndex {
  final int pageIndex;
  final List<AtomicBoxEntry> entries;
  final Map<BlockId, AtomicBoxEntry> byBlockId;

  const AtomicBoxIndex({
    required this.pageIndex,
    required this.entries,
    required this.byBlockId,
  });

  bool get isEmpty => entries.isEmpty;
  int get length => entries.length;
}

final Expando<AtomicBoxIndex> _pageAtomicIndexCache =
    Expando<AtomicBoxIndex>('atomicBoxIndex');

/// State-aware memo: the index last built for a page, keyed by the [State]
/// it was resolved against (states are immutable, so identity suffices).
final Expando<(State, AtomicBoxIndex)> _pageStateAtomicIndexCache =
    Expando<(State, AtomicBoxIndex)>('atomicBoxIndexWithState');

/// Build an [AtomicBoxIndex] for [page] in page-local physical coordinates.
///
/// Includes:
/// - Every [ImageBox] on [page] (including inside headers, footers, footnotes,
///   tables, and multi-column tracks).
/// - When [state] is supplied, any [BlockBox] or [TableBox] whose key resolves
///   to an object block (`image`, `horizontal-line`, or `isObjectBlock`).
/// - When [state] is omitted, indexes [ImageBox]es plus empty-child
///   horizontal-line [BlockBox]es (height <= 4 with an `ownerBlockId`).
///
/// Memoized by [page] identity (TS `getAtomicBoxIndex`); with [state] the
/// memo is also keyed by the state's identity, so a repeat call with the
/// same page and state returns the same instance.
AtomicBoxIndex buildAtomicBoxIndex(PageBox page, {State? state}) {
  if (state == null) {
    final cached = _pageAtomicIndexCache[page];
    if (cached != null) return cached;
  } else {
    final cached = _pageStateAtomicIndexCache[page];
    if (cached != null && identical(cached.$1, state)) return cached.$2;
  }

  final entries = <AtomicBoxEntry>[];
  final byBlockId = <BlockId, AtomicBoxEntry>{};

  void record(BlockId id, LayoutBox box, double x, double y) {
    final entry = AtomicBoxEntry(
      blockId: id,
      box: box,
      x: x,
      y: y,
      width: box.width,
      height: box.height,
      pageIndex: page.pageIndex,
    );
    entries.add(entry);
    byBlockId[id] = entry;
  }

  void walk(LayoutBox box, double parentX, double parentY) {
    if (box is TextRunBox || box is MarkerBox) return;

    final x = parentX + box.x;
    final y = parentY + box.y;

    if (box is ImageBox) {
      record(_blockIdOfKey(box.key), box, x, y);
      return;
    }

    if (state != null) {
      if (box is BlockBox || box is TableBox) {
        final id = _blockIdOfKey(box.key);
        final block = resolveBlock(state, id)?.block;
        if (block != null && isObjectBlock(block)) {
          record(block.id, box, x, y);
          // Atomic leaves have no nested objects; tables may hold images in cells.
          if (block.type != 'table') return;
        }
      }
    } else if (box is BlockBox &&
        box.children.isEmpty &&
        box.ownerBlockId != null &&
        box.height > 0 &&
        box.height <= 4) {
      // Heuristic for state-free horizontal-line BlockBoxes.
      record(box.ownerBlockId!, box, x, y);
      return;
    }

    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        walk(col, x, y);
      }
    } else {
      final children = switch (box) {
        BlockBox(:final children) => children,
        TableBox(:final children) => children,
        TableRowBox(:final children) => children,
        TableCellBox(:final children) => children,
        LineBox(:final children) => children,
        _ => const <LayoutBox>[],
      };
      for (final child in children) {
        walk(child, x, y);
      }
    }
    // Abs-pos descendants live in THIS box's frame, out of `children` (TS
    // `collect` mirrors `collectAbsoluteLineBoxes`), so an abs-pos atomic
    // leaf stays reachable.
    for (final child in box.absoluteChildren ?? const <LayoutBox>[]) {
      walk(child, x, y);
    }
  }

  if (page.headerSlot != null) walk(page.headerSlot!, 0, 0);
  for (final child in page.children) {
    walk(child, 0, 0);
  }
  if (page.footerSlot != null) walk(page.footerSlot!, 0, 0);
  if (page.footnoteSlot != null) walk(page.footnoteSlot!, 0, 0);

  final index = AtomicBoxIndex(
    pageIndex: page.pageIndex,
    entries: List.unmodifiable(entries),
    byBlockId: Map.unmodifiable(byBlockId),
  );
  if (state == null) {
    _pageAtomicIndexCache[page] = index;
  } else {
    _pageStateAtomicIndexCache[page] = (state, index);
  }
  return index;
}

/// Hit-test [index] at page-local coordinates `(x, y)`.
///
/// Searches in reverse paint order so the topmost overlapping box wins.
AtomicBoxEntry? hitTestAtomicIndex(
  AtomicBoxIndex index,
  double x,
  double y,
) {
  for (var i = index.entries.length - 1; i >= 0; i--) {
    final entry = index.entries[i];
    if (entry.contains(x, y)) return entry;
  }
  return null;
}

final RegExp _fragmentSuffix = RegExp(r'(-fragment-\d+)+$');

/// The block id a layout key belongs to: pagination keys a split table /
/// block fragment `<id>-fragment-N`.
BlockId _blockIdOfKey(String key) =>
    BlockId(key.replaceFirst(_fragmentSuffix, ''));
