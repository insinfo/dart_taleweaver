/// Multi-column hit-testing: locate which column track contains a physical
/// point `(x, y)` in page-local coordinates.
///
/// Port of `packages/print/src/layout/column-at-point.ts`.
library;

import 'layout_box.dart';
import 'page_box.dart';

/// A column located by walking a positioned layout tree, with its absolute
/// (page-local) physical origin and zero-based column index.
class LocatedColumn {
  /// The owning column track ([BlockBox] child of a [MultiColumnBox]).
  final BlockBox column;

  /// Zero-based index of [column] inside [multiColumnBox.columns].
  final int columnIndex;

  /// Owning [MultiColumnBox].
  final MultiColumnBox multiColumnBox;

  /// Absolute page-local physical X origin of [column].
  final double absX;

  /// Absolute page-local physical Y origin of [column].
  final double absY;

  const LocatedColumn({
    required this.column,
    required this.columnIndex,
    required this.multiColumnBox,
    required this.absX,
    required this.absY,
  });
}

/// Walk a positioned layout (sub)tree to find the multi-column track whose
/// physical rect contains `(x, y)` in page-local coordinates.
///
/// Returns `null` when `(x, y)` lies outside all columns (including in the
/// inter-column gap, or on a single-column page with no [MultiColumnBox]).
LocatedColumn? locateColumnAtPoint(
  LayoutBox root,
  double x,
  double y, {
  int pageIndex = 0,
}) {
  LocatedColumn? walk(LayoutBox box, double parentX, double parentY) {
    if (box is PageBox) {
      if (box.pageIndex != pageIndex) return null;
      if (box.headerSlot != null) {
        final hit = walk(box.headerSlot!, 0, 0);
        if (hit != null) return hit;
      }
      for (final child in box.children) {
        final hit = walk(child, 0, 0);
        if (hit != null) return hit;
      }
      if (box.footerSlot != null) {
        final hit = walk(box.footerSlot!, 0, 0);
        if (hit != null) return hit;
      }
      if (box.footnoteSlot != null) {
        final hit = walk(box.footnoteSlot!, 0, 0);
        if (hit != null) return hit;
      }
      return null;
    }

    final absX = parentX + box.x;
    final absY = parentY + box.y;

    if (box is MultiColumnBox) {
      for (var i = 0; i < box.columns.length; i++) {
        final col = box.columns[i];
        final colAbsX = absX + col.x;
        final colAbsY = absY + col.y;
        if (x >= colAbsX &&
            x < colAbsX + col.width &&
            y >= colAbsY &&
            y < colAbsY + col.height) {
          return LocatedColumn(
            column: col,
            columnIndex: i,
            multiColumnBox: box,
            absX: colAbsX,
            absY: colAbsY,
          );
        }
      }
      return null;
    }

    if (box is TextRunBox || box is MarkerBox || box is ImageBox) {
      return null;
    }

    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      LineBox(:final children) => children,
      _ => const <LayoutBox>[],
    };

    for (final child in children) {
      final hit = walk(child, absX, absY);
      if (hit != null) return hit;
    }
    return null;
  }

  return walk(root, 0, 0);
}
