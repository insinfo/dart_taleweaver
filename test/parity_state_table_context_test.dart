// Port of `state/table-context.test.ts`, `state/table-grid-core.test.ts`,
// `state/table-cell-range.test.ts`, `state/table-cell-span.test.ts` and
// `state/table-column-widths.test.ts`.
//
// Grid model (upstream): a missing row slot reads as an implicit cell
// (`row1|table:c1`), so a table is never ragged. The Dart linked-block store
// reports the implicit ids from `buildTableGrid` / `resolveTableContext`; the
// table ops materialize them (`ops/table_implicit_cells.dart`).
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_cell_range.dart';
import 'package:taleweaver/src/core/state/table_cell_span.dart';
import 'package:taleweaver/src/core/state/table_column_widths.dart';
import 'package:taleweaver/src/core/state/table_context.dart';
import 'package:taleweaver/src/core/state/table_grid_core.dart';

import 'support/document_builders.dart';
import 'support/state_tables_suggestions_helpers.dart';

Block cellB(String id, String row, String? prev, String? next, String para,
        [Map<String, dynamic>? attrs]) =>
    buildBlock(
        id: id,
        type: 'table-cell',
        parentId: row,
        prevSiblingId: prev,
        nextSiblingId: next,
        firstChildId: para,
        lastChildId: para,
        attrs: attrs);

Block paraB(String id, String parent) => buildBlock(
    id: id,
    type: 'paragraph',
    parentId: parent,
    inlineContent: inlineContent([]));

/// doc > table[0.5/0.5] > row0(cA,cB), row1(cC,cD).
State buildTableDocument(
    {Map<String, dynamic>? cAattrs, bool dropCellD = false}) {
  final blocks = <Block>[
    buildBlock(
        id: 'doc',
        type: 'document',
        firstChildId: 'table',
        lastChildId: 'table'),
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
        lastChildId: dropCellD ? 'cC' : 'cD'),
    cellB('cA', 'row0', null, 'cB', 'pA', cAattrs),
    cellB('cB', 'row0', 'cA', null, 'pB'),
    cellB('cC', 'row1', null, dropCellD ? null : 'cD', 'pC'),
    paraB('pA', 'cA'),
    paraB('pB', 'cB'),
    paraB('pC', 'cC'),
    if (!dropCellD) ...[
      cellB('cD', 'row1', 'cC', null, 'pD'),
      paraB('pD', 'cD')
    ],
  ];
  return buildDocument(rootId: 'doc', blocks: blocks);
}

State build2x2() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'table',
          lastChildId: 'table'),
      buildBlock(
          id: 'table',
          type: 'table',
          parentId: 'doc',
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
      cellB('cA', 'row0', null, 'cB', 'pA'),
      cellB('cB', 'row0', 'cA', null, 'pB'),
      cellB('cC', 'row1', null, 'cD', 'pC'),
      cellB('cD', 'row1', 'cC', null, 'pD'),
      paraB('pA', 'cA'),
      paraB('pB', 'cB'),
      paraB('pC', 'cC'),
      paraB('pD', 'cD'),
    ]);

Selection sel(String a, String f) => createSpan(
    Position(blockId: BlockId(a), offset: 0),
    Position(blockId: BlockId(f), offset: 0));

Map<String, Object?> assigned(AssignedCell c) => {
      'cellId': c.cellId.value,
      'gridRow': c.gridRow,
      'gridCol': c.gridCol,
      'rowSpan': c.rowSpan,
      'colSpan': c.colSpan,
    };

Map<String, Object?> cellMap(String id, int r, int c, int rs, int cs) => {
      'cellId': id,
      'gridRow': r,
      'gridCol': c,
      'rowSpan': rs,
      'colSpan': cs,
    };

GridCell gc(String id, [int rowSpan = 1, int colSpan = 1]) =>
    GridCell(cellId: BlockId(id), rowSpan: rowSpan, colSpan: colSpan);

List<List<String?>> occ(TableGrid g) => [
      for (final r in g.occupancy) [for (final c in r) c?.value]
    ];

CellRange range(int minRow, int minCol, int maxRow, int maxCol) => CellRange(
    tableId: const BlockId('table'),
    minRow: minRow,
    minCol: minCol,
    maxRow: maxRow,
    maxCol: maxCol);

double sum(List<double> a) => a.fold(0.0, (s, w) => s + w);

void main() {
  group('getChildIds', () {
    test('returns the document-order child ids of a parent', () {
      final d = buildTableDocument();
      expect(childIds(d, 'table'), ['row0', 'row1']);
      expect(childIds(d, 'row0'), ['cA', 'cB']);
    });
    test('returns [] for a missing or childless block', () {
      final d = buildTableDocument();
      expect(childIds(d, 'nope'), isEmpty);
      expect(childIds(d, 'pA'), isEmpty);
    });
  });

  group('resolveTableContext', () {
    test(
        'resolves the full grid context from a caret inside a cell\'s paragraph',
        () {
      final ctx =
          resolveTableContext(buildTableDocument(), const BlockId('pD'))!;
      expect(ctx.tableId, 'table');
      expect(ctx.rowId, 'row1');
      expect(ctx.cellId, 'cD');
      expect(ctx.rowIndex, 1);
      expect(ctx.colIndex, 1);
      expect(ctx.rowIds, ['row0', 'row1']);
      expect(ctx.cellIdsByRow, [
        ['cA', 'cB'],
        ['cC', 'cD']
      ]);
      expect(ctx.hasSpans, isFalse);
      expect(ctx.spanned, isFalse);
      expect(ctx.ragged, isFalse);
    });

    test('resolves when given the cell id directly', () {
      final ctx =
          resolveTableContext(buildTableDocument(), const BlockId('cA'));
      expect(ctx?.colIndex, 0);
      expect(ctx?.rowIndex, 0);
    });

    test('returns null when the block is not inside a table', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        paraB('p', 'doc'),
      ]);
      expect(resolveTableContext(d, const BlockId('p')), isNull);
      expect(resolveTableContext(d, const BlockId('missing')), isNull);
    });

    test(
        'returns null for a table inside a NON-main tree (header/footer body) — ops are main-tree-only',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        paraB('p', 'doc'),
      ], templateContents: [
        buildBlock(
            id: 'tplBody',
            type: 'header-body',
            firstChildId: 'tplTable',
            lastChildId: 'tplTable'),
        buildBlock(
            id: 'tplTable',
            type: 'table',
            parentId: 'tplBody',
            firstChildId: 'tplRow',
            lastChildId: 'tplRow'),
        buildBlock(
            id: 'tplRow',
            type: 'table-row',
            parentId: 'tplTable',
            firstChildId: 'tplCell',
            lastChildId: 'tplCell'),
        cellB('tplCell', 'tplRow', null, null, 'tplPara'),
        paraB('tplPara', 'tplCell'),
      ]);
      expect(resolveTableContext(d, const BlockId('tplPara')), isNull);
    });

    test('flags hasSpans/spanned when any cell carries a real rowSpan/colSpan',
        () {
      // cA colSpan 2 on the 2×2 fixture: cB is pushed to grid col 2; row1's
      // slot (1,2) reads as an implicit cell (grid model), so the table is
      // spanned and never ragged.
      final ctx = resolveTableContext(
          buildTableDocument(cAattrs: {'colSpan': 2}), const BlockId('pA'));
      expect(ctx?.hasSpans, isTrue);
      expect(ctx?.spanned, isTrue);
      expect(ctx?.ragged, isFalse);
    });

    test(
        'a WELL-FORMED spanned table tiles fully: spanned=true, ragged=false (P15b runs)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        tDocBlock(),
        tTableBlock('r0', 'r1'),
        tRowBlock('r0', null, 'r1', 'A', 'A'),
        tRowBlock('r1', 'r0', null, 'C', 'D'),
        ...cellBlocks('A', 'r0', {'colSpan': 2}, null, null),
        ...cellBlocks('C', 'r1', null, null, 'D'),
        ...cellBlocks('D', 'r1', null, 'C', null),
      ]);
      final ctx = resolveTableContext(d, const BlockId('Ap'));
      expect(ctx?.spanned, isTrue);
      expect(ctx?.ragged, isFalse);
      expect(ctx?.hasSpans, isTrue);
    });

    test(
        'does NOT flag a malformed (non-integer) span — agrees with the component predicate',
        () {
      final ctx = resolveTableContext(
          buildTableDocument(cAattrs: {'colSpan': 1.5}), const BlockId('pA'));
      expect(ctx?.hasSpans, isFalse);
    });

    test(
        'a table cannot be ragged: a missing slot reads as an implicit cell (grid model)',
        () {
      // row1 written with 1 cell, row0 with 2.
      final ctx = resolveTableContext(
          buildTableDocument(dropCellD: true), const BlockId('pA'));
      expect(ctx, isNotNull);
      expect(ctx!.cellIdsByRow, [
        ['cA', 'cB'],
        ['cC', 'row1|table:c1']
      ]);
      expect(ctx.hasSpans, isFalse);
      expect(ctx.ragged, isFalse);
      expect(ctx.spanned, isFalse);
    });
  });

  group('buildTableGrid', () {
    test(
        'builds the occupancy grid for a uniform 2×2 table from the Document tree',
        () {
      final g = buildTableGrid(buildTableDocument(), const BlockId('table'))!;
      expect(g.columnCount, 2);
      expect(occ(g), [
        ['cA', 'cB'],
        ['cC', 'cD']
      ]);
      expect(g.cells.map(assigned).toList(), [
        cellMap('cA', 0, 0, 1, 1),
        cellMap('cB', 0, 1, 1, 1),
        cellMap('cC', 1, 0, 1, 1),
        cellMap('cD', 1, 1, 1, 1),
      ]);
    });

    test(
        'reads spans via spanValue: a colSpan-2 cell claims two grid columns (state-built grid matches layout)',
        () {
      final g = buildTableGrid(
          buildTableDocument(cAattrs: {'colSpan': 2}), const BlockId('table'))!;
      expect(g.columnCount, 3);
      // Grid model: row1's missing slot reads as the implicit cell
      // `${row}|${col}` (no ragged tail).
      expect(occ(g), [
        ['cA', 'cA', 'cB'],
        ['cC', 'cD', 'row1|table:c2']
      ]);
      expect(assigned(g.cells[0]), cellMap('cA', 0, 0, 1, 2));
    });

    test(
        "ignores a malformed (non-integer) span — agrees with the component's spanValue predicate",
        () {
      final g = buildTableGrid(buildTableDocument(cAattrs: {'colSpan': 2.9}),
          const BlockId('table'))!;
      expect(g.columnCount, 2);
      expect(g.cells[0].colSpan, 1);
    });

    test(
        'reads rowSpan via spanValue: a rowSpan-2 cell reserves its column into the next row',
        () {
      final g = buildTableGrid(
          buildTableDocument(cAattrs: {'rowSpan': 2}, dropCellD: true),
          const BlockId('table'))!;
      expect(g.columnCount, 2);
      expect(occ(g), [
        ['cA', 'cB'],
        ['cA', 'cC']
      ]);
      expect(assigned(g.cells[0]), cellMap('cA', 0, 0, 2, 1));
      expect(assigned(g.cells[2]), cellMap('cC', 1, 1, 1, 1));
    });

    test('returns null when the id is not a main-tree table block', () {
      final d = buildTableDocument();
      expect(buildTableGrid(d, const BlockId('row0')), isNull);
      expect(buildTableGrid(d, const BlockId('missing')), isNull);
    });
  });

  group('assignTableGrid (neutral core, #P15b)', () {
    test('assigns a uniform 2×2 grid (identity)', () {
      final g = assignTableGrid([
        [gc('a'), gc('b')],
        [gc('c'), gc('d')],
      ]);
      expect(g.columnCount, 2);
      expect(g.cells.map(assigned).toList(), [
        cellMap('a', 0, 0, 1, 1),
        cellMap('b', 0, 1, 1, 1),
        cellMap('c', 1, 0, 1, 1),
        cellMap('d', 1, 1, 1, 1),
      ]);
      expect(occ(g), [
        ['a', 'b'],
        ['c', 'd']
      ]);
    });

    test('banner: a top colSpan-2 cell over two cells below', () {
      final g = assignTableGrid([
        [gc('A', 1, 2)],
        [gc('B'), gc('C')],
      ]);
      expect(g.columnCount, 2);
      expect(g.cells.map(assigned).toList(), [
        cellMap('A', 0, 0, 1, 2),
        cellMap('B', 1, 0, 1, 1),
        cellMap('C', 1, 1, 1, 1),
      ]);
      expect(occ(g), [
        ['A', 'A'],
        ['B', 'C']
      ]);
    });

    test("sidebar: a left rowSpan-2 cell routes the next row's cell to col 1",
        () {
      final g = assignTableGrid([
        [gc('A', 2), gc('B')],
        [gc('C')],
      ]);
      expect(g.columnCount, 2);
      expect(g.cells.map(assigned).toList(), [
        cellMap('A', 0, 0, 2, 1),
        cellMap('B', 0, 1, 1, 1),
        cellMap('C', 1, 1, 1, 1),
      ]);
      expect(occ(g), [
        ['A', 'B'],
        ['A', 'C']
      ]);
    });

    test('ragged: a short row leaves trailing null slots', () {
      final g = assignTableGrid([
        [gc('a'), gc('b')],
        [gc('c')],
      ]);
      expect(g.columnCount, 2);
      expect(occ(g), [
        ['a', 'b'],
        ['c', null]
      ]);
    });

    test('clamps an overlong rowSpan to the remaining rows', () {
      final g = assignTableGrid([
        [gc('A', 5)],
        [gc('b')],
      ]);
      expect(g.columnCount, 2);
      expect(assigned(g.cells[0]), cellMap('A', 0, 0, 2, 1));
      expect(assigned(g.cells[1]), cellMap('b', 1, 1, 1, 1));
      expect(occ(g), [
        ['A', null],
        ['A', 'b']
      ]);
    });

    test('defensively clamps a sub-1 span to 1 (caller-contract backstop)', () {
      final g = assignTableGrid([
        [gc('a', 0, 0), gc('b')],
      ]);
      expect(g.columnCount, 2);
      expect(assigned(g.cells[0]), cellMap('a', 0, 0, 1, 1));
      expect(occ(g), [
        ['a', 'b']
      ]);
    });

    test(
        'dev-asserts on a malformed overlap (a colSpan cell colliding with a rowSpan from above)',
        () {},
        skip: 'The Dart port has no dev-mode switch in state/; it always '
            'takes the production first-writer-wins path (tested below).');

    test(
        'in production, a malformed overlap does NOT throw and never overwrites the first writer',
        () {
      final g = assignTableGrid([
        [gc('A'), gc('B', 2)],
        [gc('C', 1, 2)],
      ]);
      expect(occ(g)[1], ['C', 'B']);
    });

    test(
        "a malformed overlap does NOT shrink the winner's column reservation (3-row)",
        () {
      final g = assignTableGrid([
        [gc('A'), gc('B', 3)],
        [gc('C', 1, 2)],
        [gc('E'), gc('F')],
      ]);
      expect(g.columnCount, 3);
      expect(occ(g)[2], ['E', 'B', 'F']);
    });
  });

  group('resolveCellRange', () {
    test('a collapsed selection inside one cell → a single-cell range', () {
      expect(resolveCellRange(build2x2(), sel('pA', 'pA')), range(0, 0, 0, 0));
    });

    test('anchor + focus in opposite corner cells → the bounding rectangle',
        () {
      final r = resolveCellRange(build2x2(), sel('pA', 'pD'));
      expect(r, range(0, 0, 1, 1));
      expect(resolveCellRange(build2x2(), sel('pD', 'pA')), r);
    });

    test('returns null when an endpoint is not in a table', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'table',
            lastChildId: 'p'),
        buildBlock(
            id: 'table',
            type: 'table',
            parentId: 'doc',
            nextSiblingId: 'p',
            firstChildId: 'row0',
            lastChildId: 'row0'),
        buildBlock(
            id: 'row0',
            type: 'table-row',
            parentId: 'table',
            firstChildId: 'cA',
            lastChildId: 'cA'),
        cellB('cA', 'row0', null, null, 'pA'),
        paraB('pA', 'cA'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'table',
            inlineContent: inlineContent([])),
      ]);
      expect(resolveCellRange(d, sel('pA', 'p')), isNull);
      expect(resolveCellRange(d, sel('p', 'p')), isNull);
    });

    test('returns null when the endpoints are in two DIFFERENT tables', () {
      List<Block> oneCellTable(String s, String? prev, String? next) => [
            buildBlock(
                id: 't$s',
                type: 'table',
                parentId: 'doc',
                prevSiblingId: prev,
                nextSiblingId: next,
                firstChildId: 'r$s',
                lastChildId: 'r$s'),
            buildBlock(
                id: 'r$s',
                type: 'table-row',
                parentId: 't$s',
                firstChildId: 'c$s',
                lastChildId: 'c$s'),
            cellB('c$s', 'r$s', null, null, 'p$s'),
            paraB('p$s', 'c$s'),
          ];
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 't1', lastChildId: 't2'),
        ...oneCellTable('1', null, 't2'),
        ...oneCellTable('2', 't1', null),
      ]);
      expect(resolveCellRange(d, sel('p1', 'p2')), isNull);
    });

    test(
        'expands to whole span-rectangles: a merged cell partially in the bbox pulls the range out (F3)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'table',
            lastChildId: 'table'),
        buildBlock(
            id: 'table',
            type: 'table',
            parentId: 'doc',
            firstChildId: 'row0',
            lastChildId: 'row1'),
        buildBlock(
            id: 'row0',
            type: 'table-row',
            parentId: 'table',
            nextSiblingId: 'row1',
            firstChildId: 'cA',
            lastChildId: 'cC'),
        buildBlock(
            id: 'row1',
            type: 'table-row',
            parentId: 'table',
            prevSiblingId: 'row0',
            firstChildId: 'cM',
            lastChildId: 'cD'),
        cellB('cA', 'row0', null, 'cB', 'pA'),
        cellB('cB', 'row0', 'cA', 'cC', 'pB'),
        cellB('cC', 'row0', 'cB', null, 'pC'),
        cellB('cM', 'row1', null, 'cD', 'pM', {'colSpan': 2}),
        cellB('cD', 'row1', 'cM', null, 'pD'),
        paraB('pA', 'cA'),
        paraB('pB', 'cB'),
        paraB('pC', 'cC'),
        paraB('pM', 'cM'),
        paraB('pD', 'cD'),
      ]);
      expect(resolveCellRange(d, sel('pB', 'pD')), range(0, 0, 1, 2));
    });
  });

  group('table-cell-span — shared span predicate', () {
    test('treats a finite integer > 1 as a real span', () {
      expect(spanValue(2), 2);
      expect(spanValue(3), 3);
      expect(isSpan(2), isTrue);
    });

    test('treats 1 / 0 / absent as no-span (the HTML default + identity)', () {
      for (final v in [1, 0, null]) {
        expect(spanValue(v), isNull);
        expect(isSpan(v), isFalse);
      }
    });

    test(
        'treats malformed values (string, fractional, NaN, Infinity) as no-span',
        () {
      for (final v in [
        '2',
        'abc',
        1.5,
        double.nan,
        double.infinity,
        -2,
        <String, Object>{}
      ]) {
        expect(spanValue(v), isNull, reason: '$v');
        expect(isSpan(v), isFalse);
      }
    });

    test(
        'requires an integer — a fractional > 1 is no-span (so resolver/component/layout agree)',
        () {
      expect(spanValue(2.9), isNull);
    });
  });

  group('spliceColumnWidth', () {
    test(
        "inserts a 1/(n+1) column and preserves the others' proportions, sum 1",
        () {
      final out = spliceColumnWidth([0.5, 0.5], 1);
      expect(out, hasLength(3));
      expect(sum(out), closeTo(1, 1e-10));
      expect(out[1], closeTo(1 / 3, 1e-10));
      expect(out[0], closeTo(out[2], 1e-10));
    });

    test('inserts at the ends (0 and n) and clamps out-of-range', () {
      expect(spliceColumnWidth([1], 0), hasLength(2));
      expect(spliceColumnWidth([1], 5), hasLength(2));
      expect(sum(spliceColumnWidth([0.3, 0.7], 0)), closeTo(1, 1e-10));
    });

    test(
        'preserves unequal proportions (a 2:1 table stays 2:1 between the originals)',
        () {
      final out = spliceColumnWidth([2 / 3, 1 / 3], 2);
      expect(out[0] / out[1], closeTo(2, 1e-10));
    });

    test('empty input yields a single full-width column', () {
      expect(spliceColumnWidth([], 0), [1]);
    });
  });

  group('removeColumnWidth', () {
    test('drops the column and renormalizes to sum 1', () {
      final out = removeColumnWidth([0.25, 0.25, 0.5], 2);
      expect(out, hasLength(2));
      expect(sum(out), closeTo(1, 1e-10));
      expect(out[0], closeTo(0.5, 1e-10));
      expect(out[1], closeTo(0.5, 1e-10));
    });

    test(
        'out-of-range index returns a normalized copy summing to 1 (no structural change)',
        () {
      for (final at in [9, -1]) {
        final out = removeColumnWidth([0.5, 0.5], at);
        expect(out, hasLength(2));
        expect(sum(out), closeTo(1, 1e-10));
      }
    });

    test('removing the last fraction yields []', () {
      expect(removeColumnWidth([1], 0), isEmpty);
    });
  });

  group(
      'column-width helpers — sum stays ≈1 over many random ops (M2 drift guard)',
      () {
    test('does not accumulate float drift', () {
      var seed = 12345;
      double rand() {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return seed / 0x7fffffff;
      }

      var widths = <double>[0.5, 0.5];
      for (var i = 0; i < 200; i++) {
        if (widths.length <= 1 || rand() < 0.5) {
          widths =
              spliceColumnWidth(widths, (rand() * (widths.length + 1)).floor());
        } else {
          widths = removeColumnWidth(widths, (rand() * widths.length).floor());
        }
        expect(sum(widths), closeTo(1, 1e-9));
        expect(widths.every((w) => w > 0), isTrue);
      }
    });
  });
}
