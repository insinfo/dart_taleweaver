/// Table context logic.
///
/// Port of `table-context.ts`.
library;

import 'block_id.dart';
import 'block_traversal.dart';
import 'state.dart';
import 'table_cell_span.dart';
import 'table_grid_core.dart';

/// The table-editing context derived from a caret position.
///
/// Grid model (upstream): a grid slot no real cell covers reads as an
/// IMPLICIT 1×1 cell (`implicitCellId`), so [cellIdsByRow] and [grid] list it
/// and a table is never [ragged] (the field stays as the defensive gate for a
/// grid that cannot be built). Table ops materialize the implicit cells they
/// touch as real blocks inside their own transaction.
class TableContext {
  final BlockId tableId;
  final BlockId rowId;
  final BlockId cellId;
  final int rowIndex;
  final int colIndex;
  final List<BlockId> rowIds;
  final List<List<BlockId>> cellIdsByRow;
  final bool spanned;
  final bool ragged;
  final bool hasSpans;
  final TableGrid? grid;

  const TableContext({
    required this.tableId,
    required this.rowId,
    required this.cellId,
    required this.rowIndex,
    required this.colIndex,
    required this.rowIds,
    required this.cellIdsByRow,
    required this.spanned,
    required this.ragged,
    required this.hasSpans,
    this.grid,
  });
}

List<BlockId> getChildIds(State state, BlockId parentId) {
  final parent = getBlock(state, parentId);
  if (parent == null) return const [];
  final out = <BlockId>[];
  final maxSteps = blockCount(state) + 1;
  int steps = 0;
  var cur = parent.firstChildId;
  while (cur != null) {
    if (++steps > maxSteps) {
      throw StateError('getChildIds: cycle');
    }
    final child = getBlock(state, cur);
    if (child == null) break;
    out.add(cur);
    cur = child.nextSiblingId;
  }
  return out;
}

TableContext? resolveTableContext(State state, BlockId blockId) {
  // `ancestorChain` resolves across ALL trees, but the type check uses
  // `getBlock` (MAIN-TREE-ONLY): a cell in a header/footer/footnote body never
  // matches (the main-tree guard). A missing block has no context.
  final start = resolveBlock(state, blockId)?.block;
  if (start == null) return null;
  BlockId? cellId;
  for (final id in ancestorChain(state, start).map((b) => b.id)) {
    if (getBlock(state, id)?.type == 'table-cell') {
      cellId = id;
      break;
    }
  }
  if (cellId == null) return null;

  final cell = getBlock(state, cellId);
  final rowId = cell?.parentId;
  if (rowId == null || getBlock(state, rowId)?.type != 'table-row') return null;

  final tableId = getBlock(state, rowId)?.parentId;
  if (tableId == null || getBlock(state, tableId)?.type != 'table') return null;

  final rowIds = getChildIds(state, tableId)
      .where((id) => getBlock(state, id)?.type == 'table-row')
      .toList();
  final grid = buildTableGrid(state, tableId);
  // Grid model: a slot no real cell covers reads as an IMPLICIT cell, listed
  // in its row at its grid-column position (upstream `row|col` read model).
  final cellIdsByRow = <List<BlockId>>[
    for (var r = 0; r < rowIds.length; r++)
      _rowCellIds(state, rowIds[r], r, grid),
  ];

  final rowIndex = rowIds.indexOf(rowId);
  final caretRowCells = rowIndex >= 0 ? cellIdsByRow[rowIndex] : null;
  final colIndex = caretRowCells != null ? caretRowCells.indexOf(cellId) : -1;
  if (rowIndex < 0 || colIndex < 0 || caretRowCells == null) return null;

  final spanned = cellIdsByRow.any((cells) => cells.any((cid) {
        final c = getBlock(state, cid);
        return c != null &&
            (isSpan(c.attrs['rowSpan']) || isSpan(c.attrs['colSpan']));
      }));

  final ragged = grid == null
      ? cellIdsByRow.any((cells) => cells.length != caretRowCells.length)
      : grid.occupancy.any((row) => row.any((slot) => slot == null));

  return TableContext(
    tableId: tableId,
    rowId: rowId,
    cellId: cellId,
    rowIndex: rowIndex,
    colIndex: colIndex,
    rowIds: rowIds,
    cellIdsByRow: cellIdsByRow,
    spanned: spanned,
    ragged: ragged,
    hasSpans: ragged || spanned,
    grid: grid,
  );
}

TableGrid? buildTableGrid(State state, BlockId tableId) {
  if (getBlock(state, tableId)?.type != 'table') return null;
  final rowIds = getChildIds(state, tableId)
      .where((rid) => getBlock(state, rid)?.type == 'table-row')
      .toList();
  final rows = rowIds
      .map((rid) => getChildIds(state, rid)
              .where((cid) => getBlock(state, cid)?.type == 'table-cell')
              .map((cid) {
            final attrs = getBlock(state, cid)?.attrs ?? const {};
            return GridCell(
              cellId: cid,
              rowSpan: spanValue(attrs['rowSpan']) ?? 1,
              colSpan: spanValue(attrs['colSpan']) ?? 1,
            );
          }).toList())
      .toList();
  return _withImplicitCells(state, tableId, rowIds, assignTableGrid(rows));
}

/// The id an implicit cell at grid slot ([gridRow] of [rowId], [gridCol]) of
/// [tableId] reads as: upstream's `${row}|${col}` with the tree-built column
/// id `${table}:c${index}`. A collision with an existing block (any tree) is
/// resolved deterministically with a `~n` suffix, so the read model and the
/// materialization (`materializeImplicitCells`) always agree.
BlockId implicitCellId(
    State state, BlockId tableId, BlockId rowId, int gridCol) {
  final base = '${rowId.value}|${tableId.value}:c$gridCol';
  return uniqueImplicitId(state, base);
}

/// The paragraph id an implicit cell's single empty paragraph reads as
/// (upstream's holder-start implicit paragraph `${holder}#i`).
BlockId implicitParagraphId(State state, BlockId cellId) =>
    uniqueImplicitId(state, '${cellId.value}#i');

/// [base] when no block (any tree) holds it, else the first free `base~n`.
BlockId uniqueImplicitId(State state, String base) {
  var candidate = BlockId(base);
  var n = 2;
  while (resolveBlock(state, candidate) != null) {
    candidate = BlockId('$base~$n');
    n++;
  }
  return candidate;
}

/// Fill every uncovered slot of [grid] with an implicit 1×1 cell: the
/// occupancy holds its id, [TableGrid.cells] lists it in row-major grid
/// order, and [TableGrid.implicitCells] names it.
TableGrid _withImplicitCells(
  State state,
  BlockId tableId,
  List<BlockId> rowIds,
  TableGrid grid,
) {
  final implicit = <AssignedCell>[];
  final occupancy = <List<BlockId?>>[];
  for (var r = 0; r < grid.occupancy.length; r++) {
    final row = List<BlockId?>.of(grid.occupancy[r]);
    for (var c = 0; c < row.length; c++) {
      if (row[c] != null) continue;
      final id = implicitCellId(state, tableId, rowIds[r], c);
      row[c] = id;
      implicit.add(AssignedCell(
        cellId: id,
        gridRow: r,
        gridCol: c,
        rowSpan: 1,
        colSpan: 1,
      ));
    }
    occupancy.add(row);
  }
  if (implicit.isEmpty) return grid;
  final cells = [...grid.cells, ...implicit]..sort((a, b) {
      final dr = a.gridRow.compareTo(b.gridRow);
      return dr != 0 ? dr : a.gridCol.compareTo(b.gridCol);
    });
  return TableGrid(
    cells: cells,
    columnCount: grid.columnCount,
    occupancy: occupancy,
    implicitCells: implicit,
  );
}

/// Row [rowId]'s cells in grid-column order: its real `table-cell` children
/// (document order) with the row's implicit cells merged in by grid column.
List<BlockId> _rowCellIds(
    State state, BlockId rowId, int gridRow, TableGrid? grid) {
  final real = getChildIds(state, rowId)
      .where((id) => getBlock(state, id)?.type == 'table-cell')
      .toList();
  if (grid == null || grid.implicitCells.isEmpty) return real;
  final implicit =
      grid.implicitCells.where((c) => c.gridRow == gridRow).toList();
  if (implicit.isEmpty) return real;
  final colOf = <BlockId, int>{
    for (final c in grid.cells)
      if (c.gridRow == gridRow) c.cellId: c.gridCol,
  };
  final out = <BlockId>[];
  var i = 0;
  for (final id in real) {
    final col = colOf[id];
    while (col != null && i < implicit.length && implicit[i].gridCol < col) {
      out.add(implicit[i++].cellId);
    }
    out.add(id);
  }
  while (i < implicit.length) {
    out.add(implicit[i++].cellId);
  }
  return out;
}
