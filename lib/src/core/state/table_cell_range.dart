/// Cell range.
///
/// Port of `table-cell-range.ts`.
library;

import 'block_id.dart';
import 'block_position.dart';
import 'state.dart';
import 'table_context.dart';
import 'table_grid_core.dart';

/// A rectangular cell range in GRID coordinates within one table (inclusive
/// bounds). A single-cell range has `minRow == maxRow && minCol == maxCol`.
class CellRange {
  final BlockId tableId;
  final int minRow;
  final int maxRow;
  final int minCol;
  final int maxCol;

  const CellRange({
    required this.tableId,
    required this.minRow,
    required this.maxRow,
    required this.minCol,
    required this.maxCol,
  });

  @override
  bool operator ==(Object other) =>
      other is CellRange &&
      other.tableId == tableId &&
      other.minRow == minRow &&
      other.maxRow == maxRow &&
      other.minCol == minCol &&
      other.maxCol == maxCol;

  @override
  int get hashCode => Object.hash(tableId, minRow, maxRow, minCol, maxCol);

  @override
  String toString() => 'CellRange($tableId, rows $minRow..$maxRow, '
      'cols $minCol..$maxCol)';
}

/// Resolve the rectangular cell range spanned by a linear [selection] whose
/// anchor and focus sit in cells of the SAME main-tree table, or null.
///
/// Bounding-boxes the endpoint cells' grid rectangles, then expands to whole
/// span-rectangles to a fixpoint (a merge region never bisects a merged cell).
CellRange? resolveCellRange(State state, Selection selection) {
  final anchorCtx = resolveTableContext(state, selection.anchor.blockId);
  final focusCtx = resolveTableContext(state, selection.focus.blockId);
  if (anchorCtx == null || focusCtx == null) return null;
  if (anchorCtx.tableId != focusCtx.tableId) return null;

  final grid = buildTableGrid(state, anchorCtx.tableId);
  if (grid == null) return null;
  final cellById = <BlockId, AssignedCell>{
    for (final c in grid.cells) c.cellId: c,
  };
  final anchorCell = cellById[anchorCtx.cellId];
  final focusCell = cellById[focusCtx.cellId];
  if (anchorCell == null || focusCell == null) return null;

  var minRow = anchorCell.gridRow < focusCell.gridRow
      ? anchorCell.gridRow
      : focusCell.gridRow;
  var minCol = anchorCell.gridCol < focusCell.gridCol
      ? anchorCell.gridCol
      : focusCell.gridCol;
  var maxRow = _max(anchorCell.gridRow + anchorCell.rowSpan - 1,
      focusCell.gridRow + focusCell.rowSpan - 1);
  var maxCol = _max(anchorCell.gridCol + anchorCell.colSpan - 1,
      focusCell.gridCol + focusCell.colSpan - 1);

  final maxIters = grid.occupancy.length * grid.columnCount + 1;
  for (var iter = 0; iter < maxIters; iter++) {
    var changed = false;
    for (var r = minRow; r <= maxRow; r++) {
      if (r >= grid.occupancy.length) continue;
      final row = grid.occupancy[r];
      for (var c = minCol; c <= maxCol; c++) {
        final owner = c < row.length ? row[c] : null;
        if (owner == null) continue;
        final cell = cellById[owner];
        if (cell == null) continue;
        if (cell.gridRow < minRow) {
          minRow = cell.gridRow;
          changed = true;
        }
        if (cell.gridCol < minCol) {
          minCol = cell.gridCol;
          changed = true;
        }
        if (cell.gridRow + cell.rowSpan - 1 > maxRow) {
          maxRow = cell.gridRow + cell.rowSpan - 1;
          changed = true;
        }
        if (cell.gridCol + cell.colSpan - 1 > maxCol) {
          maxCol = cell.gridCol + cell.colSpan - 1;
          changed = true;
        }
      }
    }
    if (!changed) break;
  }

  return CellRange(
    tableId: anchorCtx.tableId,
    minRow: minRow,
    minCol: minCol,
    maxRow: maxRow,
    maxCol: maxCol,
  );
}

int _max(int a, int b) => a > b ? a : b;
