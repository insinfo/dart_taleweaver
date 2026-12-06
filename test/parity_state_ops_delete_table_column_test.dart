// Port of `state/ops/delete-table-column.test.ts`,
// `state/ops/delete-table-column-span-aware.test.ts` and
// `state/ops/delete-table-row-span-aware.test.ts`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/delete_table_column.dart';
import 'package:taleweaver/src/core/state/ops/delete_table_column_span_aware.dart';
import 'package:taleweaver/src/core/state/ops/delete_table_row_span_aware.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_context.dart';

import 'support/document_builders.dart';
import 'support/state_tables_suggestions_helpers.dart';

State build2x2(Map<String, dynamic> tableAttrs) {
  final blocks = <Block>[
    buildBlock(
        id: 'doc',
        type: 'document',
        firstChildId: 'table',
        lastChildId: 'table'),
    buildBlock(
        id: 'table',
        type: 'table',
        attrs: tableAttrs,
        parentId: 'doc',
        firstChildId: 'r0',
        lastChildId: 'r1'),
    buildBlock(
        id: 'r0',
        type: 'table-row',
        parentId: 'table',
        nextSiblingId: 'r1',
        firstChildId: 'r0c0',
        lastChildId: 'r0c1'),
    buildBlock(
        id: 'r1',
        type: 'table-row',
        parentId: 'table',
        prevSiblingId: 'r0',
        firstChildId: 'r1c0',
        lastChildId: 'r1c1'),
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

State build1x1() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'table',
          lastChildId: 'table'),
      buildBlock(
          id: 'table',
          type: 'table',
          attrs: {
            'columnWidths': [1]
          },
          parentId: 'doc',
          firstChildId: 'row',
          lastChildId: 'row'),
      buildBlock(
          id: 'row',
          type: 'table-row',
          parentId: 'table',
          firstChildId: 'cell',
          lastChildId: 'cell'),
      buildBlock(
          id: 'cell',
          type: 'table-cell',
          parentId: 'row',
          firstChildId: 'cp',
          lastChildId: 'cp'),
      buildBlock(
          id: 'cp',
          type: 'paragraph',
          parentId: 'cell',
          inlineContent: inlineContent([])),
    ]);

Block row(String id, String? prev, String? next, String? first, String? last,
        [Map<String, dynamic>? attrs]) =>
    buildBlock(
        id: id,
        type: 'table-row',
        parentId: 'table',
        prevSiblingId: prev,
        nextSiblingId: next,
        firstChildId: first,
        lastChildId: last,
        attrs: attrs);

Block tableBlock(String first, String last, [Map<String, dynamic>? attrs]) =>
    buildBlock(
        id: 'table',
        type: 'table',
        parentId: 'doc',
        attrs: attrs,
        firstChildId: first,
        lastChildId: last);

final Block docBlock = buildBlock(
    id: 'doc', type: 'document', firstChildId: 'table', lastChildId: 'table');

List<List<String?>> occupancy(State s) => [
      for (final r in buildTableGrid(s, const BlockId('table'))!.occupancy)
        [for (final c in r) c?.value]
    ];

/// row0=[A(colSpan n)]; row1=[C, D, …] (n 1×1 cells).
State buildHorizontalSpan(int n, [List<double>? columnWidths]) {
  final lastRow1 = String.fromCharCode(67 + n - 1);
  final blocks = <Block>[
    docBlock,
    tableBlock('r0', 'r1',
        columnWidths == null ? null : {'columnWidths': columnWidths}),
    row('r0', null, 'r1', 'A', 'A'),
    ...cellBlocks('A', 'r0', {'colSpan': n}, null, null),
    row('r1', 'r0', null, 'C', lastRow1),
  ];
  for (var c = 0; c < n; c++) {
    final id = String.fromCharCode(67 + c);
    final prev = c == 0 ? null : String.fromCharCode(67 + c - 1);
    final next = c == n - 1 ? null : String.fromCharCode(67 + c + 1);
    blocks.addAll(cellBlocks(id, 'r1', null, prev, next));
  }
  return buildDocument(rootId: 'doc', blocks: blocks);
}

/// row0=[A(rowSpan N), B], then single-cell rows r1..r{N-1}.
State buildVerticalSpan(int n) {
  final blocks = <Block>[
    docBlock,
    tableBlock('r0', 'r${n - 1}'),
    row('r0', null, 'r1', 'A', 'B'),
    ...cellBlocks('A', 'r0', {'rowSpan': n}, null, 'B'),
    ...cellBlocks('B', 'r0', null, 'A', null),
  ];
  for (var r = 1; r < n; r++) {
    final id = String.fromCharCode('C'.codeUnitAt(0) + (r - 1));
    blocks.addAll([
      row('r$r', 'r${r - 1}', r < n - 1 ? 'r${r + 1}' : null, id, id),
      ...cellBlocks(id, 'r$r', null, null, null),
    ]);
  }
  return buildDocument(rootId: 'doc', blocks: blocks);
}

void main() {
  group('deleteTableColumn', () {
    test(
        "removes the caret column's cell (column 0) in every row; survivor becomes first",
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = deleteTableColumn(document, ctxAt(document, 'r0p0')).state;
      for (final r in ['r0', 'r1']) {
        expect(childIds(next, r), ['${r}c1']);
        expect(getBlock(next, BlockId('${r}c0')), isNull);
        expect(getBlock(next, BlockId('${r}p0')), isNull);
        expect(getBlock(next, BlockId('${r}c1'))!.prevSiblingId, isNull);
        expect(getBlock(next, BlockId(r))!.firstChildId, '${r}c1');
        expect(getBlock(next, BlockId(r))!.lastChildId, '${r}c1');
      }
    });

    test(
        'removes the LAST column (column 1) in every row; survivor becomes last',
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = deleteTableColumn(document, ctxAt(document, 'r0p1')).state;
      for (final r in ['r0', 'r1']) {
        expect(childIds(next, r), ['${r}c0']);
        expect(getBlock(next, BlockId('${r}c1')), isNull);
        expect(getBlock(next, BlockId('${r}c0'))!.nextSiblingId, isNull);
        expect(getBlock(next, BlockId(r))!.lastChildId, '${r}c0');
      }
    });

    test('re-removes columnWidths (present) and renormalizes to sum ≈ 1', () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final next = deleteTableColumn(document, ctxAt(document, 'r0p0')).state;
      expect(
          getBlock(next, const BlockId('table'))!.attrs['columnWidths'], [1]);
    });

    test(
        'auto-layout (absent columnWidths) → cells removed, NO columnWidths attr written',
        () {
      final document = build2x2({});
      final next = deleteTableColumn(document, ctxAt(document, 'r0p1')).state;
      expect(childIds(next, 'r0').length, 1);
      expect(getBlock(next, const BlockId('table'))!.attrs['columnWidths'],
          isNull);
      expect(
          getBlock(next, const BlockId('table'))!
              .attrs
              .containsKey('columnWidths'),
          isFalse);
    });

    test(
        'throws on a single-column table (the caller must collapse the whole table)',
        () {
      final document = build1x1();
      expect(() => deleteTableColumn(document, ctxAt(document, 'cp')),
          throwsA(predicate((e) => e.toString().contains('last column'))));
    });

    test(
        'dirtyIds covers the table, every touched row, removed cells, and survivors',
        () {
      final document = build2x2({
        'columnWidths': [0.5, 0.5]
      });
      final dirty =
          deleteTableColumn(document, ctxAt(document, 'r0p0')).dirtyIds;
      for (final id in ['table', 'r0', 'r1', 'r0c0', 'r1c0', 'r0c1', 'r1c1']) {
        expect(dirty.contains(BlockId(id)), isTrue, reason: id);
      }
    });
  });

  group('deleteTableColumnSpanAware', () {
    OperationResult run(State d, String caret) =>
        deleteTableColumnSpanAware(d, ctxAt(d, caret));

    test(
        'delete a column a span COVERS from the left: the covering cell shrinks its colSpan',
        () {
      final document = buildHorizontalSpan(2);
      final result = run(document, 'Dp');
      expect(identical(result.state, document), isFalse);
      expect(
          getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], isNull);
      expect(getBlock(result.state, const BlockId('D')), isNull);
      expect(childIds(result.state, 'r1'), ['C']);
      expect(occupancy(result.state), [
        ['A'],
        ['C']
      ]);
    });

    test(
        'delete a column a span ORIGINATES in (colSpan>1): the cell shrinks in place, keeping its content',
        () {
      final document = buildHorizontalSpan(2);
      final result = run(document, 'Cp');
      expect(getBlock(result.state, const BlockId('C')), isNull);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['colSpan'], isNull);
      expect(a.parentId, 'r0');
      expect(childIds(result.state, 'r1'), ['D']);
      expect(occupancy(result.state), [
        ['A'],
        ['D']
      ]);
    });

    test(
        'caret INSIDE the colSpan>1 cell being shrunk: gc = its origin column, the cell shrinks',
        () {
      final document = buildHorizontalSpan(2);
      final result = run(document, 'Ap');
      expect(
          getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], isNull);
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(childIds(result.state, 'r1'), ['D']);
      expect(occupancy(result.state), [
        ['A'],
        ['D']
      ]);
    });

    test(
        'delete the origin column of a colSpan-3 cell: it shrinks in place with remaining span 2',
        () {
      final result = run(buildHorizontalSpan(3), 'Cp');
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 2);
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(childIds(result.state, 'r1'), ['D', 'E']);
      expect(occupancy(result.state), [
        ['A', 'A'],
        ['D', 'E']
      ]);
    });

    test(
        'delete a MIDDLE column a colSpan-3 cell covers: the covering cell shrinks to span 2',
        () {
      final result = run(buildHorizontalSpan(3), 'Dp');
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 2);
      expect(getBlock(result.state, const BlockId('D')), isNull);
      expect(childIds(result.state, 'r1'), ['C', 'E']);
      expect(occupancy(result.state), [
        ['A', 'A'],
        ['C', 'E']
      ]);
    });

    test(
        'a deleted column with a covering cell + an originating span + a removed 1×1 (all three buckets at once)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        docBlock,
        tableBlock('r0', 'r2'),
        row('r0', null, 'r1', 'A', 'A'),
        row('r1', 'r0', 'r2', 'P', 'B'),
        row('r2', 'r1', null, 'Q', 'R'),
        ...cellBlocks('A', 'r0', {'colSpan': 3}, null, null),
        ...cellBlocks('P', 'r1', null, null, 'B'),
        ...cellBlocks('B', 'r1', {'colSpan': 2}, 'P', null),
        ...cellBlocks('Q', 'r2', null, null, 'C'),
        ...cellBlocks('C', 'r2', null, 'Q', 'R'),
        ...cellBlocks('R', 'r2', null, 'C', null),
      ]);
      final result = run(document, 'Cp');
      expect(getBlock(result.state, const BlockId('A'))!.attrs['colSpan'], 2);
      expect(
          getBlock(result.state, const BlockId('B'))!.attrs['colSpan'], isNull);
      expect(getBlock(result.state, const BlockId('B'))!.parentId, 'r1');
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(childIds(result.state, 'r1'), ['P', 'B']);
      expect(childIds(result.state, 'r2'), ['Q', 'R']);
      expect(occupancy(result.state), [
        ['A', 'A'],
        ['P', 'B'],
        ['Q', 'R']
      ]);
    });

    test(
        "re-shrinks the table's columnWidths in the SAME op (one undo reverts cells + widths)",
        () {
      final result = run(buildHorizontalSpan(2, [0.5, 0.5]), 'Cp');
      expect(
          getBlock(result.state, const BlockId('table'))!.attrs['columnWidths'],
          [1]);
    });

    test(
        "no-ops (same state ref) on a single-column table (the last-column collapse is the handler's job)",
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        docBlock,
        tableBlock('r0', 'r1'),
        row('r0', null, 'r1', 'A', 'A'),
        ...cellBlocks('A', 'r0', null, null, null),
        row('r1', 'r0', null, 'B', 'B'),
        ...cellBlocks('B', 'r1', null, null, null),
      ]);
      final result = run(document, 'Ap');
      expect(identical(result.state, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });
  });

  group('deleteTableRowSpanAware', () {
    OperationResult run(State d, String caret) =>
        deleteTableRowSpanAware(d, ctxAt(d, caret));

    test(
        'delete a row a span COVERS from above: the covering cell shrinks its rowSpan',
        () {
      final document = buildVerticalSpan(2);
      final result = run(document, 'Cp');
      expect(identical(result.state, document), isFalse);
      expect(
          getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], isNull);
      expect(childIds(result.state, 'table'), ['r0']);
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(occupancy(result.state), [
        ['A', 'B']
      ]);
    });

    test(
        'delete a row a span ORIGINATES in: the cell re-homes one row down, keeping its content',
        () {
      final result = run(buildVerticalSpan(2), 'Bp');
      expect(getBlock(result.state, const BlockId('B')), isNull);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], isNull);
      expect(a.parentId, 'r1');
      expect(childIds(result.state, 'table'), ['r1']);
      expect(childIds(result.state, 'r1'), ['A', 'C']);
      expect(occupancy(result.state), [
        ['A', 'C']
      ]);
    });

    test(
        'delete the origin row of a rowSpan-3 cell: it re-homes with remaining span 2',
        () {
      final result = run(buildVerticalSpan(3), 'Bp');
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.attrs['rowSpan'], 2);
      expect(a.parentId, 'r1');
      expect(childIds(result.state, 'table'), ['r1', 'r2']);
      expect(childIds(result.state, 'r1'), ['A', 'C']);
      expect(occupancy(result.state), [
        ['A', 'C'],
        ['A', 'D']
      ]);
    });

    test(
        'delete a MIDDLE row a rowSpan-3 cell covers: the covering cell shrinks to span 2',
        () {
      final result = run(buildVerticalSpan(3), 'Cp');
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 2);
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(childIds(result.state, 'table'), ['r0', 'r2']);
      expect(occupancy(result.state), [
        ['A', 'B'],
        ['A', 'D']
      ]);
    });

    test(
        'a deleted row with a covering cell + a re-homing span + a removed 1×1 (all three buckets at once)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        docBlock,
        tableBlock('r0', 'r2'),
        row('r0', null, 'r1', 'A', 'Q'),
        row('r1', 'r0', 'r2', 'B', 'C'),
        row('r2', 'r1', null, 'R', 'R'),
        ...cellBlocks('A', 'r0', {'rowSpan': 3}, null, 'P'),
        ...cellBlocks('P', 'r0', null, 'A', 'Q'),
        ...cellBlocks('Q', 'r0', null, 'P', null),
        ...cellBlocks('B', 'r1', {'rowSpan': 2}, null, 'C'),
        ...cellBlocks('C', 'r1', null, 'B', null),
        ...cellBlocks('R', 'r2', null, null, null),
      ]);
      final result = run(document, 'Cp');
      expect(getBlock(result.state, const BlockId('A'))!.attrs['rowSpan'], 2);
      expect(
          getBlock(result.state, const BlockId('B'))!.attrs['rowSpan'], isNull);
      expect(getBlock(result.state, const BlockId('B'))!.parentId, 'r2');
      expect(getBlock(result.state, const BlockId('C')), isNull);
      expect(childIds(result.state, 'table'), ['r0', 'r2']);
      expect(childIds(result.state, 'r2'), ['B', 'R']);
      expect(occupancy(result.state), [
        ['A', 'P', 'Q'],
        ['A', 'B', 'R']
      ]);
    });

    test(
        're-homes a span into an INTERIOR position of the next row (between existing cells)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        docBlock,
        tableBlock('r0', 'r1'),
        row('r0', null, 'r1', 'P', 'Q'),
        row('r1', 'r0', null, 'X', 'Y'),
        ...cellBlocks('P', 'r0', null, null, 'A'),
        ...cellBlocks('A', 'r0', {'rowSpan': 2}, 'P', 'Q'),
        ...cellBlocks('Q', 'r0', null, 'A', null),
        ...cellBlocks('X', 'r1', null, null, 'Y'),
        ...cellBlocks('Y', 'r1', null, 'X', null),
      ]);
      final result = run(document, 'Pp');
      expect(getBlock(result.state, const BlockId('P')), isNull);
      expect(getBlock(result.state, const BlockId('Q')), isNull);
      final a = getBlock(result.state, const BlockId('A'))!;
      expect(a.parentId, 'r1');
      expect(a.prevSiblingId, 'X');
      expect(a.nextSiblingId, 'Y');
      expect(childIds(result.state, 'r1'), ['X', 'A', 'Y']);
      expect(occupancy(result.state), [
        ['X', 'A', 'Y']
      ]);
    });

    test(
        'keeps headerRowCount naming the leading block across a row delete (#487)',
        () {
      State fourRowBodySpan(int headerRowCount) =>
          buildDocument(rootId: 'doc', blocks: [
            docBlock,
            tableBlock('r0', 'r3', {'headerRowCount': headerRowCount}),
            row('r0', null, 'r1', 'A', 'B'),
            row('r1', 'r0', 'r2', 'C', 'D'),
            row('r2', 'r1', 'r3', 'E', 'F'),
            row('r3', 'r2', null, 'G', 'G'),
            ...cellBlocks('A', 'r0', null, null, 'B'),
            ...cellBlocks('B', 'r0', null, 'A', null),
            ...cellBlocks('C', 'r1', null, null, 'D'),
            ...cellBlocks('D', 'r1', null, 'C', null),
            ...cellBlocks('E', 'r2', {'rowSpan': 2}, null, 'F'),
            ...cellBlocks('F', 'r2', null, 'E', null),
            ...cellBlocks('G', 'r3', null, null, null),
          ]);
      Object? hrc(State s) =>
          getBlock(s, const BlockId('table'))!.attrs['headerRowCount'];
      expect(hrc(run(fourRowBodySpan(2), 'Ap').state), 1);
      expect(hrc(run(fourRowBodySpan(2), 'Ep').state), 2);
      expect(hrc(run(fourRowBodySpan(1), 'Ap').state), isNull);
    });

    test(
        "no-ops (same state ref) on a single-row table (the last-row collapse is the handler's job)",
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        docBlock,
        tableBlock('r0', 'r0'),
        row('r0', null, null, 'A', 'B'),
        ...cellBlocks('A', 'r0', null, null, 'B'),
        ...cellBlocks('B', 'r0', null, 'A', null),
      ]);
      final result = run(document, 'Ap');
      expect(identical(result.state, document), isTrue);
      expect(result.dirtyIds, isEmpty);
    });
  });
}
