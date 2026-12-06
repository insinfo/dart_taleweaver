// Port of `state/ops/merge-cells.test.ts`, `state/ops/split-cell.test.ts`,
// `state/ops/set-table-header-rows.test.ts` and
// `state/ops/table-header-rows.test.ts`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/ops/merge_cells.dart';
import 'package:taleweaver/src/core/state/ops/set_table_header_rows.dart';
import 'package:taleweaver/src/core/state/ops/split_cell.dart';
import 'package:taleweaver/src/core/state/ops/table_header_rows.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_cell_range.dart';
import 'package:taleweaver/src/core/state/table_context.dart';
import 'package:taleweaver/src/core/state/table_grid_core.dart';

import 'support/document_builders.dart';
import 'support/state_tables_suggestions_helpers.dart';

State build2x2Text(Map<String, String> t) =>
    buildDocument(rootId: 'doc', blocks: [
      tDocBlock(),
      tTableBlock('r0', 'r1', {
        'columnWidths': [0.5, 0.5]
      }),
      tRowBlock('r0', null, 'r1', 'A', 'B'),
      tRowBlock('r1', 'r0', null, 'C', 'D'),
      ...cellBlocks('A', 'r0', null, null, 'B', t['A']!),
      ...cellBlocks('B', 'r0', null, 'A', null, t['B']!),
      ...cellBlocks('C', 'r1', null, null, 'D', t['C']!),
      ...cellBlocks('D', 'r1', null, 'C', null, t['D']!),
    ]);

CellRange rangeOf(State d, String a, String b) {
  final r = resolveCellRange(
      d,
      createSpan(Position(blockId: BlockId(a), offset: 0),
          Position(blockId: BlockId(b), offset: 0)));
  if (r == null) throw StateError('expected a cell range');
  return r;
}

/// doc > table with `rowCount` 1×1 rows (single column).
State plainTable(int rowCount) {
  final blocks = <Block>[
    tDocBlock(),
    tTableBlock('r0', 'r${rowCount - 1}', {
      'columnWidths': [1]
    }),
  ];
  for (var r = 0; r < rowCount; r++) {
    blocks.addAll([
      tRowBlock('r$r', r == 0 ? null : 'r${r - 1}',
          r == rowCount - 1 ? null : 'r${r + 1}', 'c$r', 'c$r'),
      ...cellBlocks('c$r', 'r$r', null, null, null),
    ]);
  }
  return buildDocument(rootId: 'doc', blocks: blocks);
}

/// row0=[A], row1=[B(rowSpan 2)] covering row2, row3=[D].
State spanTable() => buildDocument(rootId: 'doc', blocks: [
      tDocBlock(),
      tTableBlock('r0', 'r3', {
        'columnWidths': [1]
      }),
      tRowBlock('r0', null, 'r1', 'A', 'A'),
      tRowBlock('r1', 'r0', 'r2', 'B', 'B'),
      tRowBlock('r2', 'r1', 'r3', null, null),
      tRowBlock('r3', 'r2', null, 'D', 'D'),
      ...cellBlocks('A', 'r0', null, null, null),
      ...cellBlocks('B', 'r1', {'rowSpan': 2}, null, null),
      ...cellBlocks('D', 'r3', null, null, null),
    ]);

Object? headerRowCountOf(State s) =>
    getBlock(s, const BlockId('table'))!.attrs['headerRowCount'];

TableGrid grid(List<List<(String, int, int)>> rows) => assignTableGrid([
      for (final row in rows)
        [
          for (final (id, rs, cs) in row)
            GridCell(cellId: BlockId(id), rowSpan: rs, colSpan: cs)
        ]
    ]);

void main() {
  group('mergeCells', () {
    test(
        "merges a whole 2×2: survivor spans 2×2, others' content appended row-major, empty cell dropped (F9)",
        () {
      final document = build2x2Text({'A': 'a', 'B': 'b', 'C': '', 'D': 'd'});
      final result = mergeCells(document, rangeOf(document, 'Ap', 'Dp'));
      expect(identical(result.state, document), isFalse);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], 2);
      expect(a.attrs['colSpan'], 2);
      expect(childIds(result.state, 'A'), ['Ap', 'Bp', 'Dp']);
      for (final gone in ['B', 'C', 'D', 'Cp']) {
        expect(getBlock(result.state, BlockId(gone)), isNull, reason: gone);
      }
      expect(getBlock(result.state, const BlockId('Bp'))!.parentId, 'A');
      expect(childIds(result.state, 'r0'), ['A']);
      expect(childIds(result.state, 'r1'), isEmpty);
      expect(tOccupancy(result.state), [
        ['A', 'A'],
        ['A', 'A']
      ]);
    });

    test(
        'merges one row horizontally: survivor gets colSpan only, row below untouched',
        () {
      final document = build2x2Text({'A': 'a', 'B': 'b', 'C': 'c', 'D': 'd'});
      final result = mergeCells(document, rangeOf(document, 'Ap', 'Bp'));
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['colSpan'], 2);
      expect(a.attrs.containsKey('rowSpan'), isFalse);
      expect(childIds(result.state, 'A'), ['Ap', 'Bp']);
      expect(childIds(result.state, 'r0'), ['A']);
      expect(childIds(result.state, 'r1'), ['C', 'D']);
      expect(tOccupancy(result.state), [
        ['A', 'A'],
        ['C', 'D']
      ]);
    });

    test(
        'vertical 2×1 merge empties the lower row (covered by the survivor\'s rowSpan)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'A', 'A'),
        tRowBlock('r1', 'r0', null, 'B', 'B'),
        ...cellBlocks('A', 'r0', null, null, null, 'a'),
        ...cellBlocks('B', 'r1', null, null, null, 'b'),
      ]);
      final result = mergeCells(document, rangeOf(document, 'Ap', 'Bp'));
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], 2);
      expect(a.attrs.containsKey('colSpan'), isFalse);
      expect(childIds(result.state, 'A'), ['Ap', 'Bp']);
      expect(childIds(result.state, 'r1'), isEmpty);
      expect(tOccupancy(result.state), [
        ['A'],
        ['A']
      ]);
    });

    test(
        "keeps the survivor's own (empty) content first when it leads an otherwise non-empty merge",
        () {
      final document = build2x2Text({'A': '', 'B': 'b', 'C': 'c', 'D': 'd'});
      final result = mergeCells(document, rangeOf(document, 'Ap', 'Bp'));
      expect(childIds(result.state, 'A'), ['Ap', 'Bp']);
      expect(getBlock(result.state, const BlockId('Ap'))!.inlineContent!.items,
          isEmpty);
    });

    test(
        'preserves out-of-range cells flanking the merge in the same row (interior survivor)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'L', 'B'),
        tRowBlock('r1', 'r0', null, 'C', 'E'),
        ...cellBlocks('L', 'r0', null, null, 'A', 'l'),
        ...cellBlocks('A', 'r0', null, 'L', 'B', 'a'),
        ...cellBlocks('B', 'r0', null, 'A', null, 'b'),
        ...cellBlocks('C', 'r1', null, null, 'D', 'c'),
        ...cellBlocks('D', 'r1', null, 'C', 'E', 'd'),
        ...cellBlocks('E', 'r1', null, 'D', null, 'e'),
      ]);
      final result = mergeCells(document, rangeOf(document, 'Ap', 'Bp'));
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 2);
      expect(childIds(result.state, 'A'), ['Ap', 'Bp']);
      expect(childIds(result.state, 'r0'), ['L', 'A']);
      expect(getBlock(result.state, const BlockId('L'))!.nextSiblingId, 'A');
      expect(getBlock(result.state, const BlockId('A'))!.prevSiblingId, 'L');
      expect(childIds(result.state, 'r1'), ['C', 'D', 'E']);
      expect(tOccupancy(result.state), [
        ['L', 'A', 'A'],
        ['C', 'D', 'E']
      ]);
    });

    test('no-ops (same state ref) on a single-cell range', () {
      final document = build2x2Text({'A': 'a', 'B': 'b', 'C': 'c', 'D': 'd'});
      final ctx = ctxAt(document, 'Ap');
      final result = mergeCells(
          document,
          CellRange(
              tableId: ctx.tableId,
              minRow: 0,
              minCol: 0,
              maxRow: 0,
              maxCol: 0));
      expect(identical(result.state, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });
  });

  group('splitCell', () {
    OperationResult run(State d) =>
        splitCell(d, ctxAt(d, 'Ap'), createTestAllocator('nc'));

    test(
        'unmerges a colSpan-2 cell: drops the span attr, inserts one new cell after the survivor',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'A', 'B'),
        tRowBlock('r1', 'r0', null, 'C', 'E'),
        ...cellBlocks('A', 'r0', {'colSpan': 2}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
        ...cellBlocks('C', 'r1', null, null, 'D'),
        ...cellBlocks('D', 'r1', null, 'C', 'E'),
        ...cellBlocks('E', 'r1', null, 'D', null),
      ]);
      final result = run(document);
      expect(identical(result.state, document), isFalse);
      expect(
          getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], isNull);
      final r0 = childIds(result.state, 'r0');
      expect(r0.length, 3);
      expect(r0[0], 'A');
      expect(r0[2], 'B');
      final newId = r0[1];
      expect(newId, isNot('A'));
      expect(newId, isNot('B'));
      expect(getBlock(result.state, BlockId(newId))!.type, 'table-cell');
      expect(
          buildTableGrid(result.state, const BlockId('table'))!.columnCount, 3);
      expect(tOccupancy(result.state), [
        ['A', newId, 'B'],
        ['C', 'D', 'E']
      ]);
    });

    test(
        'unmerges a colSpan-2 cell at an INTERIOR column: splices after the survivor, before the right neighbor',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'X', 'Y'),
        tRowBlock('r1', 'r0', null, 'P', 'S'),
        ...cellBlocks('X', 'r0', null, null, 'A'),
        ...cellBlocks('A', 'r0', {'colSpan': 2}, 'X', 'Y'),
        ...cellBlocks('Y', 'r0', null, 'A', null),
        ...cellBlocks('P', 'r1', null, null, 'Q'),
        ...cellBlocks('Q', 'r1', null, 'P', 'R'),
        ...cellBlocks('R', 'r1', null, 'Q', 'S'),
        ...cellBlocks('S', 'r1', null, 'R', null),
      ]);
      final result = run(document);
      final r0 = childIds(result.state, 'r0');
      expect(r0.length, 4);
      expect(r0[0], 'X');
      expect(r0[1], 'A');
      expect(r0[3], 'Y');
      expect(getBlock(result.state, const BlockId('A'))!.nextSiblingId, r0[2]);
      expect(tOccupancy(result.state), [
        ['X', 'A', r0[2], 'Y'],
        ['P', 'Q', 'R', 'S']
      ]);
    });

    test(
        'unmerges a rowSpan-2 cell: inserts a new cell at the head of the next row',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'A', 'B'),
        tRowBlock('r1', 'r0', null, 'C', 'C'),
        ...cellBlocks('A', 'r0', {'rowSpan': 2}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
        ...cellBlocks('C', 'r1', null, null, null),
      ]);
      final result = run(document);
      expect(
          getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], isNull);
      final r1 = childIds(result.state, 'r1');
      expect(r1.length, 2);
      expect(r1[1], 'C');
      expect(tOccupancy(result.state), [
        ['A', 'B'],
        [r1[0], 'C']
      ]);
    });

    test(
        'unmerges a 2×2 block: fills the 3 remaining slots, splicing correctly around spanning neighbors',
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
      final result = run(document);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], isNull);
      expect(a.attrs['colSpan'], isNull);
      final r0 = childIds(result.state, 'r0');
      final r1 = childIds(result.state, 'r1');
      expect(r0[0], 'A');
      expect(r0[2], 'B');
      expect(r1[2], 'C');
      expect(
          buildTableGrid(result.state, const BlockId('table'))!.columnCount, 3);
      final n01 = r0[1], n10 = r1[0], n11 = r1[1];
      expect(tOccupancy(result.state), [
        ['A', n01, 'B'],
        [n10, n11, 'C']
      ]);
      expect({n01, n10, n11}.length, 3);
    });

    test(
        'no-ops (returns the same state) when the caret cell is not a real span',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r0'),
        tRowBlock('r0', null, null, 'A', 'B'),
        ...cellBlocks('A', 'r0', null, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
      ]);
      final result = run(document);
      expect(identical(result.state, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });

    test(
        'ignores a malformed (non-integer) span — agrees with spanValue (no-op)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r0'),
        tRowBlock('r0', null, null, 'A', 'B'),
        ...cellBlocks('A', 'r0', {'colSpan': 1.5}, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
      ]);
      expect(identical(run(document).state, document), isTrue);
    });
  });

  group('setTableHeaderRows', () {
    const table = BlockId('table');

    test('writes headerRowCount clamped to [0, rowCount]', () {
      final document = plainTable(3);
      final two = setTableHeaderRows(document, table, 2).state;
      expect(identical(two, document), isFalse);
      expect(headerRowCountOf(two), 2);
      expect(
          headerRowCountOf(setTableHeaderRows(plainTable(3), table, 9).state),
          3);
      expect(
          headerRowCountOf(setTableHeaderRows(two, table, -2).state), isNull);
    });

    test('clamps a straddling request DOWN to the clean boundary', () {
      final document = spanTable();
      expect(headerRowCountOf(setTableHeaderRows(document, table, 2).state), 1);
      expect(headerRowCountOf(setTableHeaderRows(document, table, 3).state), 3);
    });

    test('is a no-op (same state ref) when headerRowCount is already equal',
        () {
      final once = setTableHeaderRows(plainTable(3), table, 2).state;
      final twice = setTableHeaderRows(once, table, 2);
      expect(identical(twice.state, once), isTrue);
    });

    test('is a no-op when setting 0 on a table that has no headerRowCount', () {
      final document = plainTable(3);
      expect(identical(setTableHeaderRows(document, table, 0).state, document),
          isTrue);
    });

    test('throws on a non-table block id', () {
      final document = plainTable(3);
      expect(() => setTableHeaderRows(document, const BlockId('r0'), 1),
          throwsA(predicate((e) => e.toString().contains('table'))));
      expect(() => setTableHeaderRows(document, const BlockId('missing'), 1),
          throwsA(anything));
    });

    test('is one undo entry (a single applyOperation transaction)', () {
      final document = plainTable(3);
      final history = createHistory(document);
      final sel = createSpan(Position(blockId: const BlockId('c0p'), offset: 0),
          Position(blockId: const BlockId('c0p'), offset: 0));
      history.beginCapture(selectionBefore: sel);
      final result = setTableHeaderRows(document, table, 2);
      history.commit(selectionAfter: sel);
      expect(headerRowCountOf(result.state), 2);
      final undone = history.undo();
      expect(undone, isNotNull);
      expect(headerRowCountOf(freshDocument(result.state, undone!.dirtyIds)),
          isNull);
    });
  });

  group('largestCleanHeaderCount', () {
    test('returns the requested count when no cell spans (all 1×1)', () {
      final g = grid([
        [('a', 1, 1)],
        [('b', 1, 1)],
        [('c', 1, 1)]
      ]);
      expect(largestCleanHeaderCount(g, 2), 2);
      expect(largestCleanHeaderCount(g, 1), 1);
      expect(largestCleanHeaderCount(g, 0), 0);
    });

    test('clamps a rowSpan=2 cell in row 1 down to 1 when requested=2', () {
      final g = grid([
        [('A', 1, 1)],
        [('B', 2, 1)],
        []
      ]);
      expect(largestCleanHeaderCount(g, 2), 1);
      expect(largestCleanHeaderCount(g, 1), 1);
    });

    test('returns 0 when every candidate count > 0 straddles', () {
      final g = grid([
        [('A', 2, 1)],
        []
      ]);
      expect(largestCleanHeaderCount(g, 1), 0);
      expect(largestCleanHeaderCount(g, 0), 0);
    });

    test(
        'clamps requested above rowCount to rowCount then to the clean boundary',
        () {
      expect(
          largestCleanHeaderCount(
              grid([
                [('a', 1, 1)],
                [('b', 1, 1)]
              ]),
              5),
          2);
      expect(
          largestCleanHeaderCount(
              grid([
                [('A', 2, 1)],
                []
              ]),
              5),
          2);
    });
  });

  group('adjustHeaderRowCount', () {
    const ins = RowEditOp.insert, del = RowEditOp.delete;
    test('delete inside the header shrinks the count by 1', () {
      expect(adjustHeaderRowCount(2, del, 0), 1);
      expect(adjustHeaderRowCount(2, del, 1), 1);
    });
    test('delete of the last header row (count=1, r=0) turns the header off',
        () {
      expect(adjustHeaderRowCount(1, del, 0), 0);
    });
    test('delete at or past the boundary leaves the count unchanged', () {
      expect(adjustHeaderRowCount(2, del, 2), 2);
      expect(adjustHeaderRowCount(2, del, 3), 2);
    });
    test('insert inside the header grows the count by 1', () {
      expect(adjustHeaderRowCount(2, ins, 0), 3);
      expect(adjustHeaderRowCount(2, ins, 1), 3);
    });
    test('insert AT the boundary is a body row (unchanged)', () {
      expect(adjustHeaderRowCount(2, ins, 2), 2);
    });
    test('insert past the boundary leaves the count unchanged', () {
      expect(adjustHeaderRowCount(2, ins, 3), 2);
    });
    test('no-header (count=0) stays 0 for any insert/delete', () {
      expect(adjustHeaderRowCount(0, ins, 0), 0);
      expect(adjustHeaderRowCount(0, del, 0), 0);
    });
    test('result always satisfies 0 <= result <= newRowCount (property)', () {
      for (var rowCount = 1; rowCount <= 6; rowCount++) {
        for (var count = 0; count <= rowCount; count++) {
          for (var r = 0; r <= rowCount; r++) {
            for (final op in RowEditOp.values) {
              if (op == del && r >= rowCount) continue;
              final newRowCount = op == ins ? rowCount + 1 : rowCount - 1;
              final result = adjustHeaderRowCount(count, op, r);
              expect(result, greaterThanOrEqualTo(0));
              expect(result, lessThanOrEqualTo(newRowCount));
            }
          }
        }
      }
    });
  });
}
