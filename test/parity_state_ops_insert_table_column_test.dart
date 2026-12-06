// Port of `state/ops/insert-table-column.test.ts`,
// `state/ops/insert-table-column-span-aware.test.ts`,
// `state/ops/insert-table-row.test.ts` and
// `state/ops/insert-table-row-span-aware.test.ts`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/insert_table_column.dart';
import 'package:taleweaver/src/core/state/ops/insert_table_column_span_aware.dart';
import 'package:taleweaver/src/core/state/ops/insert_table_row.dart';
import 'package:taleweaver/src/core/state/ops/insert_table_row_span_aware.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_context.dart';

import 'support/document_builders.dart';
import 'support/state_tables_suggestions_helpers.dart';

/// 2×2 table r{0,1} × c{0,1}, paragraphs r{r}p{c}.
State build2x2(Map<String, dynamic> tableAttrs) {
  final blocks = <Block>[
    tDocBlock(),
    tTableBlock('r0', 'r1', tableAttrs),
    tRowBlock('r0', null, 'r1', 'r0c0', 'r0c1'),
    tRowBlock('r1', 'r0', null, 'r1c0', 'r1c1'),
  ];
  for (final r in ['r0', 'r1']) {
    blocks.addAll([
      buildBlock(
          id: '${r}c0',
          type: 'table-cell',
          parentId: r,
          nextSiblingId: '${r}c1',
          firstChildId: '${r}p0',
          lastChildId: '${r}p0'),
      buildBlock(
          id: '${r}c1',
          type: 'table-cell',
          parentId: r,
          prevSiblingId: '${r}c0',
          firstChildId: '${r}p1',
          lastChildId: '${r}p1'),
      buildBlock(
          id: '${r}p0',
          type: 'paragraph',
          parentId: '${r}c0',
          inlineContent: inlineContent([])),
      buildBlock(
          id: '${r}p1',
          type: 'paragraph',
          parentId: '${r}c1',
          inlineContent: inlineContent([])),
    ]);
  }
  return buildDocument(rootId: 'doc', blocks: blocks);
}

/// row0=[A(colSpan 2)], row1=[C, D].
State buildColSpanTable([Map<String, dynamic>? tableAttrs]) =>
    buildDocument(rootId: 'doc', blocks: [
      tDocBlock(),
      tTableBlock('r0', 'r1', tableAttrs),
      tRowBlock('r0', null, 'r1', 'A', 'A'),
      tRowBlock('r1', 'r0', null, 'C', 'D'),
      ...cellBlocks('A', 'r0', {'colSpan': 2}, null, null),
      ...cellBlocks('C', 'r1', null, null, 'D'),
      ...cellBlocks('D', 'r1', null, 'C', null),
    ]);

/// doc > table[0.5/0.5] > row0(cA,cB) / row1(cC,cD).
State tableDocument() => buildDocument(rootId: 'doc', blocks: [
      tDocBlock(),
      buildBlock(
          id: 'table',
          type: 'table',
          parentId: 'doc',
          attrs: {
            'columnWidths': [0.5, 0.5]
          },
          firstChildId: 'row0',
          lastChildId: 'row1'),
      buildBlock(
          id: 'row0',
          type: 'table-row',
          parentId: 'table',
          nextSiblingId: 'row1',
          firstChildId: 'cA',
          lastChildId: 'cB'),
      buildBlock(
          id: 'row1',
          type: 'table-row',
          parentId: 'table',
          prevSiblingId: 'row0',
          firstChildId: 'cC',
          lastChildId: 'cD'),
      for (final (c, row, prev, next) in [
        ('A', 'row0', null, 'cB'),
        ('B', 'row0', 'cA', null),
        ('C', 'row1', null, 'cD'),
        ('D', 'row1', 'cC', null),
      ]) ...[
        buildBlock(
            id: 'c$c',
            type: 'table-cell',
            parentId: row,
            prevSiblingId: prev,
            nextSiblingId: next,
            firstChildId: 'p$c',
            lastChildId: 'p$c'),
        buildBlock(
            id: 'p$c',
            type: 'paragraph',
            parentId: 'c$c',
            inlineContent: inlineContent([])),
      ],
    ]);

/// row0=[A(rowSpan 2), B], row1=[C].
State buildRowSpanTable() => buildDocument(rootId: 'doc', blocks: [
      tDocBlock(),
      tTableBlock('r0', 'r1'),
      tRowBlock('r0', null, 'r1', 'A', 'B'),
      tRowBlock('r1', 'r0', null, 'C', 'C'),
      ...cellBlocks('A', 'r0', {'rowSpan': 2}, null, 'B'),
      ...cellBlocks('B', 'r0', null, 'A', null),
      ...cellBlocks('C', 'r1', null, null, null),
    ]);

Object? hrc(State s) =>
    getBlock(s, const BlockId('table'))!.attrs['headerRowCount'];

void main() {
  group('insertTableColumn', () {
    test("inserts a column to the LEFT of the caret's column in every row", () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = insertTableColumn(document, ctxAt(document, 'r0p0'),
              ColumnPosition.left, createTestAllocator('n'))
          .state;
      for (final r in ['r0', 'r1']) {
        final cells = childIds(next, r);
        expect(cells.length, 3);
        expect(cells[1], '${r}c0');
        expect(cells[2], '${r}c1');
        final newCell = getBlock(next, BlockId(cells[0]))!;
        expect(newCell.type, 'table-cell');
        expect(newCell.parentId, r);
        expect(newCell.prevSiblingId, isNull);
        final p = getBlock(next, newCell.firstChildId!)!;
        expect(p.type, 'paragraph');
        expect(p.inlineContent!.items, isEmpty);
      }
    });

    test(
        'inserts a column to the RIGHT (append) when the caret is in the last column',
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = insertTableColumn(document, ctxAt(document, 'r0p1'),
              ColumnPosition.right, createTestAllocator('n'))
          .state;
      for (final r in ['r0', 'r1']) {
        final cells = childIds(next, r);
        expect(cells.length, 3);
        expect(cells[0], '${r}c0');
        expect(cells[1], '${r}c1');
        expect(getBlock(next, BlockId(cells[2]))!.type, 'table-cell');
        expect(getBlock(next, BlockId(cells[2]))!.nextSiblingId, isNull);
        expect(getBlock(next, BlockId(r))!.lastChildId, cells[2]);
      }
    });

    test('re-splices columnWidths (present) to sum ≈ 1 with the new fraction',
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = insertTableColumn(document, ctxAt(document, 'r0p0'),
              ColumnPosition.left, createTestAllocator('n'))
          .state;
      final widths = (getBlock(next, const BlockId('table'))!
              .attrs['columnWidths'] as List)
          .cast<num>();
      expect(widths.length, 3);
      expect(widths.reduce((a, b) => a + b), closeTo(1, 1e-10));
      for (final w in widths) {
        expect(w, closeTo(1 / 3, 1e-10));
      }
    });

    test(
        'auto-layout (absent columnWidths) → cells added, NO columnWidths attr written',
        () {
      final document = build2x2({});
      final next = insertTableColumn(document, ctxAt(document, 'r0p0'),
              ColumnPosition.right, createTestAllocator('n'))
          .state;
      expect(childIds(next, 'r0').length, 3);
      expect(
          getBlock(next, const BlockId('table'))!
              .attrs
              .containsKey('columnWidths'),
          isFalse);
    });

    test(
        'dirtyIds covers the table, every touched row, and the new cells/paragraphs',
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final dirty = insertTableColumn(document, ctxAt(document, 'r0p0'),
              ColumnPosition.left, createTestAllocator('n'))
          .dirtyIds;
      for (final id in [
        'table',
        'r0',
        'r1',
        'r0c0',
        'r1c0',
        'n-0',
        'n-1',
        'n-2',
        'n-3'
      ]) {
        expect(dirty.contains(BlockId(id)), isTrue, reason: id);
      }
    });
  });

  group('insertTableColumnSpanAware', () {
    OperationResult run(State d, String caret, ColumnPosition pos) =>
        insertTableColumnSpanAware(
            d, ctxAt(d, caret), pos, createTestAllocator('nc'));

    test(
        'insert-right of a column that a colSpan crosses: the spanning cell grows, the rest gets a new cell',
        () {
      final document = buildColSpanTable();
      final result = run(document, 'Cp', ColumnPosition.right);
      expect(identical(result.state, document), isFalse);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 3);
      final r1 = childIds(result.state, 'r1');
      expect(r1.length, 3);
      expect(r1[0], 'C');
      expect(r1[2], 'D');
      final grid = buildTableGrid(result.state, const BlockId('table'))!;
      expect(grid.columnCount, 3);
      expect(tOccupancy(result.state), [
        ['A', 'A', 'A'],
        ['C', r1[1], 'D']
      ]);
    });

    test(
        'insert-left of the first column: a new cell in every row, no span crosses',
        () {
      final result = run(buildColSpanTable(), 'Cp', ColumnPosition.left);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 2);
      final r0 = childIds(result.state, 'r0');
      final r1 = childIds(result.state, 'r1');
      expect(r0.length, 2);
      expect(r0[1], 'A');
      expect(r1[0], isNot('C'));
      expect(
          buildTableGrid(result.state, const BlockId('table'))!.columnCount, 3);
      expect(tOccupancy(result.state), [
        [r0[0], 'A', 'A'],
        [r1[0], 'C', 'D']
      ]);
    });

    test(
        'insert-LEFT of an interior column a (non-caret) colSpan crosses: that cell bumps, caret row gets a new cell',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'B', 'X'),
        tRowBlock('r1', 'r0', null, 'C', 'E'),
        ...cellBlocks('B', 'r0', {'colSpan': 2}, null, 'X'),
        ...cellBlocks('X', 'r0', null, 'B', null),
        ...cellBlocks('C', 'r1', null, null, 'D'),
        ...cellBlocks('D', 'r1', null, 'C', 'E'),
        ...cellBlocks('E', 'r1', null, 'D', null),
      ]);
      final result = run(document, 'Dp', ColumnPosition.left);
      expect(getBlock(result.state, const BlockId('B'))!.attrs['colSpan'], 3);
      final r1 = childIds(result.state, 'r1');
      expect(r1.length, 4);
      expect(r1[0], 'C');
      expect(r1[2], 'D');
      expect(tOccupancy(result.state), [
        ['B', 'B', 'B', 'X'],
        ['C', r1[1], 'D', 'E']
      ]);
    });

    test(
        're-splices columnWidths when present (one undo reverts cells + widths)',
        () {
      final result = run(
          buildColSpanTable({
            'columnWidths': [0.5, 0.5]
          }),
          'Cp',
          ColumnPosition.right);
      final cw = (getBlock(result.state, const BlockId('table'))!
              .attrs['columnWidths'] as List)
          .cast<num>();
      expect(cw.length, 3);
      expect((cw.reduce((a, b) => a + b) - 1).abs(), lessThan(1e-9));
    });

    test('auto-layout table (no columnWidths) gets no attr change', () {
      final result = run(buildColSpanTable(), 'Cp', ColumnPosition.right);
      expect(
          getBlock(result.state, const BlockId('table'))!
              .attrs
              .containsKey('columnWidths'),
          isFalse);
    });

    test(
        'a 2×2 cell crossing the boundary bumps colSpan once (dedup over its 2 rows) and preserves rowSpan',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r2'),
        tRowBlock('r0', null, 'r1', 'A', 'B'),
        tRowBlock('r1', 'r0', 'r2', 'C', 'C'),
        tRowBlock('r2', 'r1', null, 'X', 'Z'),
        ...cellBlocks('A', 'r0', {'rowSpan': 2, 'colSpan': 2}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
        ...cellBlocks('C', 'r1', null, null, null),
        ...cellBlocks('X', 'r2', null, null, 'Y'),
        ...cellBlocks('Y', 'r2', null, 'X', 'Z'),
        ...cellBlocks('Z', 'r2', null, 'Y', null),
      ]);
      final result = run(document, 'Xp', ColumnPosition.right);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['colSpan'], 3);
      expect(a.attrs['rowSpan'], 2);
      final r2 = childIds(result.state, 'r2');
      expect(r2.length, 4);
      expect(
          buildTableGrid(result.state, const BlockId('table'))!.columnCount, 4);
      expect(tOccupancy(result.state), [
        ['A', 'A', 'A', 'B'],
        ['A', 'A', 'A', 'C'],
        ['X', r2[1], 'Y', 'Z'],
      ]);
    });
  });

  group('insertTableRow', () {
    test("inserts a row BELOW the caret's row with one empty cell per column",
        () {
      final document = tableDocument();
      final r = insertTableRow(document, ctxAt(document, 'pA'),
          RowPosition.below, createTestAllocator('n'));
      final next = r.result.state;
      final newRow = getBlock(next, r.newRowId)!;
      expect(newRow.type, 'table-row');
      expect(newRow.parentId, 'table');
      expect(newRow.prevSiblingId, 'row0');
      expect(newRow.nextSiblingId, 'row1');
      expect(getBlock(next, const BlockId('row0'))!.nextSiblingId, r.newRowId);
      expect(getBlock(next, const BlockId('row1'))!.prevSiblingId, r.newRowId);
      expect(getBlock(next, const BlockId('table'))!.firstChildId, 'row0');
      expect(getBlock(next, const BlockId('table'))!.lastChildId, 'row1');
      final c0 = newRow.firstChildId!;
      final c1 = newRow.lastChildId!;
      expect(c0, isNot(c1));
      final cell0 = getBlock(next, c0)!;
      expect(cell0.type, 'table-cell');
      expect(cell0.parentId, r.newRowId);
      expect(cell0.nextSiblingId, c1);
      final para0 = getBlock(next, cell0.firstChildId!)!;
      expect(para0.type, 'paragraph');
      expect(para0.parentId, c0);
      expect(para0.inlineContent!.items, isEmpty);
    });

    test(
        "inserts a row ABOVE the caret's row, updating the table's firstChild at the boundary",
        () {
      final document = tableDocument();
      final r = insertTableRow(document, ctxAt(document, 'pA'),
          RowPosition.above, createTestAllocator('n'));
      final next = r.result.state;
      final newRow = getBlock(next, r.newRowId)!;
      expect(newRow.prevSiblingId, isNull);
      expect(newRow.nextSiblingId, 'row0');
      expect(getBlock(next, const BlockId('table'))!.firstChildId, r.newRowId);
      expect(getBlock(next, const BlockId('row0'))!.prevSiblingId, r.newRowId);
    });

    test(
        "inserts below the LAST row, updating the table's lastChild at the boundary",
        () {
      final document = tableDocument();
      final r = insertTableRow(document, ctxAt(document, 'pD'),
          RowPosition.below, createTestAllocator('n'));
      final next = r.result.state;
      expect(getBlock(next, r.newRowId)!.nextSiblingId, isNull);
      expect(getBlock(next, const BlockId('table'))!.lastChildId, r.newRowId);
      expect(getBlock(next, const BlockId('row1'))!.nextSiblingId, r.newRowId);
    });

    test(
        'dirtyIds covers the new row + its cells + paragraphs + touched sibling rows',
        () {
      final document = tableDocument();
      final r = insertTableRow(document, ctxAt(document, 'pA'),
          RowPosition.below, createTestAllocator('n'));
      final next = r.result.state;
      final dirty = r.result.dirtyIds;
      expect(dirty.contains(r.newRowId), isTrue);
      expect(dirty.contains(const BlockId('row0')), isTrue);
      expect(dirty.contains(const BlockId('row1')), isTrue);
      final newRow = getBlock(next, r.newRowId)!;
      for (final cellId in [newRow.firstChildId!, newRow.lastChildId!]) {
        expect(dirty.contains(cellId), isTrue);
        expect(dirty.contains(getBlock(next, cellId)!.firstChildId!), isTrue);
      }
    });

    test(
        'keeps headerRowCount naming the leading block across an insert (#487)',
        () {
      State fourRowHeaderTable() => buildDocument(rootId: 'doc', blocks: [
            tDocBlock(),
            tTableBlock('r0', 'r3', {
              'columnWidths': [1],
              'headerRowCount': 2
            }),
            tRowBlock('r0', null, 'r1', 'c0', 'c0'),
            tRowBlock('r1', 'r0', 'r2', 'c1', 'c1'),
            tRowBlock('r2', 'r1', 'r3', 'c2', 'c2'),
            tRowBlock('r3', 'r2', null, 'c3', 'c3'),
            for (var i = 0; i < 4; i++) ...[
              buildBlock(
                  id: 'c$i',
                  type: 'table-cell',
                  parentId: 'r$i',
                  firstChildId: 'p$i',
                  lastChildId: 'p$i'),
              buildBlock(
                  id: 'p$i',
                  type: 'paragraph',
                  parentId: 'c$i',
                  inlineContent: inlineContent([])),
            ],
          ]);
      State ins(String caret, RowPosition pos) {
        final d = fourRowHeaderTable();
        return insertTableRow(d, ctxAt(d, caret), pos, createTestAllocator('n'))
            .result
            .state;
      }

      expect(hrc(ins('p1', RowPosition.above)), 3);
      expect(hrc(ins('p1', RowPosition.below)), 2);
      expect(hrc(ins('p2', RowPosition.below)), 2);
    });

    test('handles a 1-column table (single cell row; firstChild === lastChild)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r0', {
          'columnWidths': [1]
        }),
        tRowBlock('r0', null, null, 'c0', 'c0'),
        buildBlock(
            id: 'c0',
            type: 'table-cell',
            parentId: 'r0',
            firstChildId: 'p0',
            lastChildId: 'p0'),
        buildBlock(
            id: 'p0',
            type: 'paragraph',
            parentId: 'c0',
            inlineContent: inlineContent([])),
      ]);
      final r = insertTableRow(document, ctxAt(document, 'p0'),
          RowPosition.below, createTestAllocator('n'));
      final next = r.result.state;
      final newRow = getBlock(next, r.newRowId)!;
      expect(newRow.firstChildId, newRow.lastChildId);
      final cell = newRow.firstChildId!;
      expect(getBlock(next, cell)!.prevSiblingId, isNull);
      expect(getBlock(next, cell)!.nextSiblingId, isNull);
      expect(getBlock(next, const BlockId('table'))!.lastChildId, r.newRowId);
    });
  });

  group('insertTableRowSpanAware', () {
    OperationResult run(State d, String caret, RowPosition pos) =>
        insertTableRowSpanAware(
            d, ctxAt(d, caret), pos, createTestAllocator('nr'));

    test(
        'insert-below a row that a rowSpan crosses: the spanning cell grows, the rest gets a new cell',
        () {
      final document = buildRowSpanTable();
      final result = run(document, 'Bp', RowPosition.below);
      expect(identical(result.state, document), isFalse);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 3);
      final rows = childIds(result.state, 'table');
      expect(rows.length, 3);
      expect(rows[0], 'r0');
      expect(rows[2], 'r1');
      final newCells = childIds(result.state, rows[1]);
      expect(newCells.length, 1);
      expect(tOccupancy(result.state), [
        ['A', 'B'],
        ['A', newCells[0]],
        ['A', 'C']
      ]);
    });

    test(
        'insert-above the top row: a full fresh row, no span crosses (caret cell at the top edge)',
        () {
      final result = run(buildRowSpanTable(), 'Ap', RowPosition.above);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 2);
      final rows = childIds(result.state, 'table');
      expect(rows.length, 3);
      expect(rows[1], 'r0');
      final newCells = childIds(result.state, rows[0]);
      expect(newCells.length, 2);
      expect(tOccupancy(result.state), [
        [newCells[0], newCells[1]],
        ['A', 'B'],
        ['A', 'C']
      ]);
    });

    test(
        'insert-below the bottom of a rowSpan cell: a full fresh row past the span, no crossing',
        () {
      final result = run(buildRowSpanTable(), 'Cp', RowPosition.below);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 2);
      final rows = childIds(result.state, 'table');
      expect(rows.length, 3);
      expect(rows[2], isNot('r1'));
      final newCells = childIds(result.state, rows[2]);
      expect(newCells.length, 2);
      expect(tOccupancy(result.state), [
        ['A', 'B'],
        ['A', 'C'],
        [newCells[0], newCells[1]]
      ]);
    });

    test(
        'insert-ABOVE an interior row that a (non-caret) span crosses: that cell bumps, caret column gets a new cell',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r2'),
        tRowBlock('r0', null, 'r1', 'A', 'B'),
        tRowBlock('r1', 'r0', 'r2', 'C', 'C'),
        tRowBlock('r2', 'r1', null, 'E', 'D'),
        ...cellBlocks('A', 'r0', {'rowSpan': 2}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
        ...cellBlocks('C', 'r1', null, null, null),
        ...cellBlocks('E', 'r2', null, null, 'D'),
        ...cellBlocks('D', 'r2', null, 'E', null),
      ]);
      final result = run(document, 'Cp', RowPosition.above);
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 3);
      final rows = childIds(result.state, 'table');
      expect(rows.length, 4);
      expect(rows[0], 'r0');
      expect(rows[2], 'r1');
      final newCells = childIds(result.state, rows[1]);
      expect(newCells.length, 1);
      expect(tOccupancy(result.state), [
        ['A', 'B'],
        ['A', newCells[0]],
        ['A', 'C'],
        ['E', 'D']
      ]);
    });

    test(
        'keeps headerRowCount naming the leading block across a span-aware insert (#487)',
        () {
      State fourRowBodySpan() => buildDocument(rootId: 'doc', blocks: [
            tDocBlock(),
            tTableBlock('r0', 'r3', {'headerRowCount': 2}),
            tRowBlock('r0', null, 'r1', 'A', 'B'),
            tRowBlock('r1', 'r0', 'r2', 'C', 'D'),
            tRowBlock('r2', 'r1', 'r3', 'E', 'F'),
            tRowBlock('r3', 'r2', null, 'G', 'G'),
            ...cellBlocks('A', 'r0', null, null, 'B'),
            ...cellBlocks('B', 'r0', null, 'A', null),
            ...cellBlocks('C', 'r1', null, null, 'D'),
            ...cellBlocks('D', 'r1', null, 'C', null),
            ...cellBlocks('E', 'r2', {'rowSpan': 2}, null, 'F'),
            ...cellBlocks('F', 'r2', null, 'E', null),
            ...cellBlocks('G', 'r3', null, null, null),
          ]);
      expect(hrc(run(fourRowBodySpan(), 'Dp', RowPosition.above).state), 3);
      expect(hrc(run(fourRowBodySpan(), 'Dp', RowPosition.below).state), 2);
    });

    test(
        'a 2×2 cell crossing the boundary bumps rowSpan once (dedup) and preserves colSpan',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'A', 'B'),
        tRowBlock('r1', 'r0', null, 'C', 'C'),
        ...cellBlocks('A', 'r0', {'rowSpan': 2, 'colSpan': 2}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
        ...cellBlocks('C', 'r1', null, null, null),
      ]);
      final result = run(document, 'Bp', RowPosition.below);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], 3);
      expect(a.attrs['colSpan'], 2);
      final rows = childIds(result.state, 'table');
      final newCells = childIds(result.state, rows[1]);
      expect(newCells.length, 1);
      expect(tOccupancy(result.state), [
        ['A', 'A', 'B'],
        ['A', 'A', newCells[0]],
        ['A', 'A', 'C']
      ]);
    });
  });
}
