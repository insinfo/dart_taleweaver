/// Implicit table cells — materialization for the table ops.
///
/// Upstream (`table-storage.ts` / `flow-read.ts` grid model) a grid slot no
/// real cell covers reads as an IMPLICIT cell `${row}|${col}` holding one
/// empty paragraph, so a table is never ragged and every table op runs on a
/// full rectangle (writes create the implicit cells they touch). The Dart
/// linked-block store has no read-model synthesis: `buildTableGrid` /
/// `resolveTableContext` report the implicit cells under the same ids, and
/// [runTableOpWithImplicitCells] materializes them as real blocks inside the
/// op's own transaction before the op plans against the rectangular table.
library;

import '../block_id.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../state.dart';
import '../table_context.dart';
import '../table_grid_core.dart';
import '../tw_doc.dart';

class _ImplicitCellEntry {
  final BlockId rowId;
  final BlockId cellId;
  final BlockId paragraphId;

  /// The real cell this one is linked before (null = appended to the row).
  final BlockId? beforeId;

  const _ImplicitCellEntry({
    required this.rowId,
    required this.cellId,
    required this.paragraphId,
    required this.beforeId,
  });
}

/// The plan to materialize every implicit cell of one table.
class MaterializeImplicitCellsPlan {
  final BlockId tableId;
  final List<_ImplicitCellEntry> _cells;

  const MaterializeImplicitCellsPlan._(this.tableId, this._cells);

  bool get isEmpty => _cells.isEmpty;

  /// The materialized cell ids, row-major.
  List<BlockId> get cellIds => [for (final c in _cells) c.cellId];
}

/// Plan the materialization of [tableId]'s implicit cells, or null when the
/// table has none (or is not a main-tree table).
MaterializeImplicitCellsPlan? planMaterializeImplicitCells(
  State state,
  BlockId tableId, [
  TableGrid? grid,
]) {
  final g = grid ?? buildTableGrid(state, tableId);
  if (g == null || g.implicitCells.isEmpty) return null;
  final rowIds = getChildIds(state, tableId)
      .where((id) => getBlock(state, id)?.type == 'table-row')
      .toList();
  final implicitIds = {for (final c in g.implicitCells) c.cellId};
  final ordered = [...g.implicitCells]..sort((a, b) {
      final dr = a.gridRow.compareTo(b.gridRow);
      return dr != 0 ? dr : a.gridCol.compareTo(b.gridCol);
    });
  final entries = <_ImplicitCellEntry>[];
  for (final cell in ordered) {
    if (cell.gridRow >= rowIds.length) continue;
    // Linked before the first REAL cell anchored in the same row at a later
    // grid column, so the re-assigned grid places it exactly at its slot.
    BlockId? beforeId;
    for (final real in g.cells) {
      if (real.gridRow != cell.gridRow || implicitIds.contains(real.cellId)) {
        continue;
      }
      if (real.gridCol > cell.gridCol) {
        beforeId = real.cellId;
        break;
      }
    }
    entries.add(_ImplicitCellEntry(
      rowId: rowIds[cell.gridRow],
      cellId: cell.cellId,
      paragraphId: implicitParagraphId(state, cell.cellId),
      beforeId: beforeId,
    ));
  }
  if (entries.isEmpty) return null;
  return MaterializeImplicitCellsPlan._(tableId, entries);
}

/// Write [plan]'s implicit cells as real `table-cell` blocks (one empty
/// paragraph each). Returns the pre-write copies of every existing block it
/// relinked, for [_restoreInTx].
Map<String, Map<String, dynamic>?> materializeImplicitCellsInTx(
  TwDoc doc,
  MaterializeImplicitCellsPlan plan,
) {
  final saved = <String, Map<String, dynamic>?>{};
  void save(String? id) {
    if (id == null || saved.containsKey(id)) return;
    final map = doc.getBlockMap(id);
    saved[id] = map == null ? null : Map<String, dynamic>.of(map);
  }

  void setLink(String id, String field, String? value) {
    final map = doc.getBlockMap(id);
    if (map == null) return;
    save(id);
    if (value == null) {
      map.remove(field);
    } else {
      map[field] = value;
    }
    doc.markDirty(id);
  }

  for (final cell in plan._cells) {
    final row = doc.getBlockMap(cell.rowId.value);
    if (row == null) continue;
    save(cell.cellId.value);
    save(cell.paragraphId.value);
    final before =
        cell.beforeId == null ? null : doc.getBlockMap(cell.beforeId!.value);
    final prevId = before != null
        ? before[BlockFields.prevSiblingId] as String?
        : row[BlockFields.lastChildId] as String?;
    final nextId = before != null ? cell.beforeId!.value : null;

    doc.setBlockMap(cell.cellId.value, {
      BlockFields.type: 'table-cell',
      BlockFields.attrs: <String, dynamic>{},
      BlockFields.parentId: cell.rowId.value,
      if (prevId != null) BlockFields.prevSiblingId: prevId,
      if (nextId != null) BlockFields.nextSiblingId: nextId,
      BlockFields.firstChildId: cell.paragraphId.value,
      BlockFields.lastChildId: cell.paragraphId.value,
    });
    doc.setBlockMap(cell.paragraphId.value, {
      BlockFields.type: 'paragraph',
      BlockFields.attrs: <String, dynamic>{},
      BlockFields.parentId: cell.cellId.value,
      BlockFields.inlineContent: const InlineContent([]),
    });

    if (prevId != null) {
      setLink(prevId, BlockFields.nextSiblingId, cell.cellId.value);
    } else {
      setLink(cell.rowId.value, BlockFields.firstChildId, cell.cellId.value);
    }
    if (nextId != null) {
      setLink(nextId, BlockFields.prevSiblingId, cell.cellId.value);
    } else {
      setLink(cell.rowId.value, BlockFields.lastChildId, cell.cellId.value);
    }
  }
  return saved;
}

/// Undo [materializeImplicitCellsInTx] inside the SAME transaction: every
/// block it touched gets its pre-write copy back (or is removed), so the
/// enclosing transaction diffs as a no-op.
void _restoreInTx(TwDoc doc, Map<String, Map<String, dynamic>?> saved) {
  for (final entry in saved.entries) {
    final original = entry.value;
    if (original == null) {
      if (doc.getBlockMap(entry.key) != null) doc.deleteBlock(entry.key);
    } else {
      doc.setBlockMap(entry.key, original);
    }
  }
}

/// Materialize [tableId]'s implicit cells as real blocks (its own operation).
OperationResult materializeImplicitCells(State state, BlockId tableId) {
  final plan = planMaterializeImplicitCells(state, tableId);
  if (plan == null) return OperationResult(state: state, dirtyIds: {});
  return applyOperation(state, (doc) {
    materializeImplicitCellsInTx(doc, plan);
  });
}

/// Run a table op on [tableId] under the grid model.
///
/// When the table has no implicit cells this is `applyOperation(state, ...)`
/// of [plan] → [apply] (a null plan is the op's no-op). Otherwise ONE
/// transaction first materializes the implicit cells, then plans against the
/// materialized (rectangular) table — [plan] receives a fresh [State] reading
/// it — and applies. A null plan (or a throw) restores the pre-materialization
/// blocks inside the same transaction, so a no-op stays a true no-op (same
/// [State] back, no dirty ids, nothing for undo to capture).
OperationResult runTableOpWithImplicitCells<P extends Object>(
  State state,
  BlockId tableId,
  P? Function(State state) plan,
  void Function(TwDoc doc, P plan) apply,
) {
  final materialize = planMaterializeImplicitCells(state, tableId);
  if (materialize == null) {
    final p = plan(state);
    if (p == null) return OperationResult(state: state, dirtyIds: {});
    return applyOperation(state, (doc) => apply(doc, p));
  }
  Object? error;
  StackTrace? trace;
  final result = applyOperation(state, (doc) {
    final saved = materializeImplicitCellsInTx(doc, materialize);
    P? p;
    try {
      p = plan(freshDocumentFromDoc(state));
    } catch (e, s) {
      error = e;
      trace = s;
    }
    if (p == null) {
      _restoreInTx(doc, saved);
      return;
    }
    apply(doc, p);
  });
  if (error != null) Error.throwWithStackTrace(error!, trace!);
  return result;
}

/// [runTableOpWithImplicitCells] for a caret-context op: [plan] receives
/// [ctx] itself on the unmaterialized path, else [ctx]'s caret cell
/// re-resolved against the materialized table (implicit ids now real).
OperationResult runTableContextOp<P extends Object>(
  State state,
  TableContext ctx,
  P? Function(State state, TableContext ctx) plan,
  void Function(TwDoc doc, P plan) apply,
) {
  return runTableOpWithImplicitCells<P>(
    state,
    ctx.tableId,
    (s) => plan(s,
        identical(s, state) ? ctx : resolveTableContext(s, ctx.cellId) ?? ctx),
    apply,
  );
}
