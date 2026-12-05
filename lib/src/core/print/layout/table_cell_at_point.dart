/// Positioned-tree table-cell locator: find the table cell whose physical rect
/// contains a page-local point `(x, y)`.
///
/// Port of `packages/print/src/layout/table-cell-at-point.ts`.
library;

import 'layout_box.dart';
import 'page_box.dart';

/// A cell located by a positioned-tree walk, with its absolute (page-local)
/// origin.
class LocatedTableCell {
  /// The owning cell.
  final TableCellBox cell;

  /// The cell's absolute physical inline-axis origin (matches the absolute X
  /// produced by line-box collection).
  final double absX;

  /// The cell's absolute physical block-axis origin (matches the absolute Y
  /// produced by line-box collection).
  final double absY;

  const LocatedTableCell({
    required this.cell,
    required this.absX,
    required this.absY,
  });
}

/// Walk a positioned layout (sub)tree to find the table cell whose PHYSICAL
/// rect contains the point `(x, y)`, in the same page-local coordinate space
/// that line-box collection produces (absolute coords accumulate by summing
/// each box's physical `x` / `y`; pages reset the origin to `(0, 0)` and gate
/// on [pageIndex]).
///
/// Tests each positioned cell's physical rect directly rather than the §17.5
/// occupancy grid: a spanning cell's box already covers its full merged region
/// (rowSpan height / colSpan width) and cell rects tile the table without
/// overlap, so the first cell whose rect contains the point is the owner —
/// including a point in a rowSpan cell's lower region or a colSpan cell's
/// trailing region. Using physical rects keeps this writing-mode-agnostic.
/// Nested tables resolve to the innermost cell.
///
/// Returns the owning cell + its absolute origin, or `null` when the point is
/// in no table cell (outside any table, or a ragged empty grid slot).
LocatedTableCell? locateTableCellAtPoint(
  LayoutBox root,
  double x,
  double y, {
  int pageIndex = 0,
}) {
  late final LocatedTableCell? Function(LayoutBox, double, double) walk;

  LocatedTableCell? findCellInTable(
    TableBox table,
    double tableAbsX,
    double tableAbsY,
  ) {
    for (final row in table.children) {
      if (row is! TableRowBox) continue;
      final rowAbsX = tableAbsX + row.x;
      final rowAbsY = tableAbsY + row.y;
      for (final cell in row.children) {
        if (cell is! TableCellBox) continue;
        final cellAbsX = rowAbsX + cell.x;
        final cellAbsY = rowAbsY + cell.y;
        if (x >= cellAbsX &&
            x < cellAbsX + cell.width &&
            y >= cellAbsY &&
            y < cellAbsY + cell.height) {
          // Innermost wins: a nested table inside this cell takes precedence.
          for (final inner in cell.children) {
            final deeper = walk(inner, cellAbsX, cellAbsY);
            if (deeper != null) return deeper;
          }
          return LocatedTableCell(cell: cell, absX: cellAbsX, absY: cellAbsY);
        }
      }
    }
    return null;
  }

  LocatedTableCell? walkChildren(
    Iterable<LayoutBox> children,
    double absX,
    double absY,
  ) {
    for (final child in children) {
      final r = walk(child, absX, absY);
      if (r != null) return r;
    }
    return null;
  }

  walk = (LayoutBox box, double parentX, double parentY) {
    if (box is PageBox) {
      // Page-local coordinate space: only the target page's subtree, walked
      // from its own (0, 0) origin. Header/footer/footnote slots are named
      // PageBox fields kept out of `children`; walk them too so a table in a
      // slot resolves in the same coordinate space its lines are collected in.
      if (box.pageIndex != pageIndex) return null;
      return walkChildren([
        if (box.headerSlot != null) box.headerSlot!,
        ...box.children,
        if (box.footerSlot != null) box.footerSlot!,
        if (box.footnoteSlot != null) box.footnoteSlot!,
      ], 0, 0);
    }
    final absX = parentX + box.x;
    final absY = parentY + box.y;
    if (box is TableBox) {
      if (x < absX ||
          x >= absX + box.width ||
          y < absY ||
          y >= absY + box.height) {
        return null;
      }
      return findCellInTable(box, absX, absY);
    }
    // A MultiColumnBox is not a table — it is a container whose `columns`
    // (BlockBoxes) may themselves contain tables.
    if (box is MultiColumnBox) return walkChildren(box.columns, absX, absY);
    // Descend only into boxes that carry children; leaves (text-run, marker,
    // image) have nothing to descend into.
    return switch (box) {
      BlockBox(:final children) ||
      TableRowBox(:final children) ||
      TableCellBox(:final children) ||
      LineBox(:final children) =>
        walkChildren(children, absX, absY),
      _ => null,
    };
  };

  return walk(root, 0, 0);
}
