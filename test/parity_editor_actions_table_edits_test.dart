// Port of `editor/actions/table-edits.test.ts` (INSERT_TABLE_ROW /
// DELETE_TABLE / DELETE_TABLE_ROW / INSERT_TABLE_COLUMN /
// DELETE_TABLE_COLUMN / SPLIT_CELL / MERGE_CELLS).
//
// MERGE_CELLS dispatches the selection-derived form (`MergeCellsAction()`,
// TS `{ type: "MERGE_CELLS" }`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/table_context.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

BlockInit _cell([Map<String, dynamic> attrs = const {}]) => BlockInit(
      type: 'table-cell',
      attrs: attrs,
      children: const [
        BlockInit(type: 'paragraph', inlineContent: InlineContent.empty)
      ],
    );

BlockInit _row(List<BlockInit> cells) =>
    BlockInit(type: 'table-row', children: cells);

BlockInit _table(List<BlockInit> rows) => BlockInit(
      type: 'table',
      attrs: const {
        'columnWidths': [0.5, 0.5]
      },
      children: rows,
    );

/// A 2×2 table (50/50 columns), each cell holding one empty paragraph.
BlockInit _tableInit() => _table([
      _row([_cell(), _cell()]),
      _row([_cell(), _cell()])
    ]);

BlockInit _raggedInit() => _table([
      _row([_cell(), _cell()]),
      _row([_cell()])
    ]);

BlockInit _oneRowTableInit() => _table([
      _row([_cell(), _cell()])
    ]);

Editor _editorWith(BlockInit node) {
  final editor = newEditor();
  editor.dispatch(InsertNodeAction(node));
  return editor;
}

Editor _editorWithTable() => _editorWith(_tableInit());

BlockId _findTableId(State document) => topLevelBlockIds(document)
    .firstWhere((id) => getBlock(document, id)?.type == 'table');

BlockId _cellParagraph(State document, BlockId tableId, int r, int c) {
  final row = getChildIds(document, tableId)[r];
  final cell = getChildIds(document, row)[c];
  return getBlock(document, cell)!.firstChildId!;
}

BlockId _firstCellParagraph(State document, BlockId tableId) =>
    _cellParagraph(document, tableId, 0, 0);

void _selectInto(Editor editor, BlockId blockId) =>
    editor.dispatch(SetSelectionAction(caret(blockId, 0)));

const _b = BlockId.new;

Block _p(String id, String parent) => buildBlock(
    id: id,
    type: 'paragraph',
    parentId: parent,
    inlineContent: inlineContent([]));

/// row0=[A(rowSpan 2), B], row1=[C] → occupancy [[A,B],[A,C]].
State _rowSpanDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'table',
          lastChildId: 'table'),
      buildBlock(
          id: 'table',
          type: 'table',
          parentId: 'doc',
          firstChildId: 'r0',
          lastChildId: 'r1'),
      buildBlock(
          id: 'r0',
          type: 'table-row',
          parentId: 'table',
          nextSiblingId: 'r1',
          firstChildId: 'A',
          lastChildId: 'B'),
      buildBlock(
          id: 'r1',
          type: 'table-row',
          parentId: 'table',
          prevSiblingId: 'r0',
          firstChildId: 'C',
          lastChildId: 'C'),
      buildBlock(
          id: 'A',
          type: 'table-cell',
          parentId: 'r0',
          attrs: {'rowSpan': 2},
          nextSiblingId: 'B',
          firstChildId: 'Ap',
          lastChildId: 'Ap'),
      _p('Ap', 'A'),
      buildBlock(
          id: 'B',
          type: 'table-cell',
          parentId: 'r0',
          prevSiblingId: 'A',
          firstChildId: 'Bp',
          lastChildId: 'Bp'),
      _p('Bp', 'B'),
      buildBlock(
          id: 'C',
          type: 'table-cell',
          parentId: 'r1',
          firstChildId: 'Cp',
          lastChildId: 'Cp'),
      _p('Cp', 'C'),
    ]);

/// row0=[A(colSpan 2)] (+ optional B), row1=[C, D].
State _colSpanDoc({bool withB = false, List<double>? widths}) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'table',
          lastChildId: 'table'),
      buildBlock(
          id: 'table',
          type: 'table',
          parentId: 'doc',
          attrs: widths == null ? const {} : {'columnWidths': widths},
          firstChildId: 'r0',
          lastChildId: 'r1'),
      buildBlock(
          id: 'r0',
          type: 'table-row',
          parentId: 'table',
          nextSiblingId: 'r1',
          firstChildId: 'A',
          lastChildId: withB ? 'B' : 'A'),
      buildBlock(
          id: 'r1',
          type: 'table-row',
          parentId: 'table',
          prevSiblingId: 'r0',
          firstChildId: 'C',
          lastChildId: 'D'),
      buildBlock(
          id: 'A',
          type: 'table-cell',
          parentId: 'r0',
          attrs: {'colSpan': 2},
          nextSiblingId: withB ? 'B' : null,
          firstChildId: 'Ap',
          lastChildId: 'Ap'),
      _p('Ap', 'A'),
      if (withB) ...[
        buildBlock(
            id: 'B',
            type: 'table-cell',
            parentId: 'r0',
            prevSiblingId: 'A',
            firstChildId: 'Bp',
            lastChildId: 'Bp'),
        _p('Bp', 'B'),
      ],
      buildBlock(
          id: 'C',
          type: 'table-cell',
          parentId: 'r1',
          nextSiblingId: 'D',
          firstChildId: 'Cp',
          lastChildId: 'Cp'),
      _p('Cp', 'C'),
      buildBlock(
          id: 'D',
          type: 'table-cell',
          parentId: 'r1',
          prevSiblingId: 'C',
          firstChildId: 'Dp',
          lastChildId: 'Dp'),
      _p('Dp', 'D'),
    ]);

/// A document whose only authored child is a 1×1 table.
State _soleTableDoc() => buildDocument(rootId: 'doc', blocks: [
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
      _p('cp', 'cell'),
    ]);

/// A single-column plain table with [rows] rows and `headerRowCount`.
State _plainTable(int rows, int headerRowCount) =>
    buildDocument(rootId: 'doc', blocks: [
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
            'columnWidths': [1],
            'headerRowCount': headerRowCount
          },
          firstChildId: 'r0',
          lastChildId: 'r${rows - 1}'),
      for (var i = 0; i < rows; i++) ...[
        buildBlock(
            id: 'r$i',
            type: 'table-row',
            parentId: 'table',
            prevSiblingId: i > 0 ? 'r${i - 1}' : null,
            nextSiblingId: i < rows - 1 ? 'r${i + 1}' : null,
            firstChildId: 'c$i',
            lastChildId: 'c$i'),
        buildBlock(
            id: 'c$i',
            type: 'table-cell',
            parentId: 'r$i',
            firstChildId: 'p$i',
            lastChildId: 'p$i'),
        _p('p$i', 'c$i'),
      ],
    ]);

Editor _at(State document, String para) =>
    createEditor(config, document: document, selection: caret(_b(para), 0));

void _expectNoOp(Editor editor, EditorAction action) {
  final before = editor.snapshot();
  editor.dispatch(action);
  expect(identical(editor.document, before.document), isTrue);
  expect(editor.selection, before.selection);
}

void main() {
  group('handleInsertTableRow — INSERT_TABLE_ROW (P15a.S2)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const InsertTableRowAction('below'));
    });

    test('a table written with a missing slot is never ragged — the op runs',
        () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.snapshot();
      editor.dispatch(const InsertTableRowAction('below'));
      expect(identical(editor.document, before.document), isFalse);
      final rows = getChildIds(editor.document, tableId);
      expect(rows, hasLength(3));
      expect(getChildIds(editor.document, rows[1]), hasLength(2));
    });

    test("inserts a row below the caret's row; the table grows from 2 to 3",
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.selection;
      editor.dispatch(const InsertTableRowAction('below'));
      final rows = getChildIds(editor.document, tableId);
      expect(rows, hasLength(3));
      final cells = getChildIds(editor.document, rows[1]);
      expect(cells, hasLength(2));
      expect(getBlock(editor.document, cells[0])?.type, 'table-cell');
      final p = getBlock(editor.document, cells[0])!.firstChildId!;
      expect(getBlock(editor.document, p)?.type, 'paragraph');
      expect(editor.selection, before);
    });

    test('inserts a row above; one undo entry restores the 2-row table', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const InsertTableRowAction('above'));
      expect(getChildIds(editor.document, tableId), hasLength(3));
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, tableId), hasLength(2));
    });

    test(
        'routes a WELL-FORMED SPANNED table to the span-aware op: a crossing rowSpan grows',
        () {
      final editor = _at(_rowSpanDoc(), 'Bp');
      final before = editor.snapshot();
      editor.dispatch(const InsertTableRowAction('below'));
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['rowSpan'], 3);
      expect(getChildIds(editor.document, _b('table')), hasLength(3));
      expect(editor.selection.focus.blockId, _b('Bp'));
    });
  });

  group('handleDeleteTable — DELETE_TABLE (P15a.S3)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const DeleteTableAction());
    });

    test('deletes the whole table; caret lands on the paragraph after it', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final seededPara = getBlock(editor.document, tableId)!.nextSiblingId;
      expect(seededPara, isNotNull);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const DeleteTableAction());
      expect(getBlock(editor.document, tableId), isNull);
      expect(editor.selection.focus.blockId, seededPara);
    });

    test('is span-agnostic: deletes a spanned table', () {
      final editor = _editorWith(_table([
        _row([
          _cell({'colSpan': 2})
        ])
      ]));
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.snapshot();
      editor.dispatch(const DeleteTableAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, tableId), isNull);
    });

    test('one undo entry restores the table', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const DeleteTableAction());
      expect(getBlock(editor.document, tableId), isNull);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, tableId)?.type, 'table');
    });

    test('sole-child table → caret lands on the paragraph left in its place',
        () {
      final editor = _at(_soleTableDoc(), 'cp');
      editor.dispatch(const DeleteTableAction());
      expect(getBlock(editor.document, _b('table')), isNull);
      final body = topLevelBlockIds(editor.document);
      expect(body, hasLength(1));
      expect(getBlock(editor.document, body.single)?.type, 'paragraph');
      expect(editor.selection.focus.blockId, body.single);
    });
  });

  group('handleDeleteTableRow — DELETE_TABLE_ROW (P15a.S4)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const DeleteTableRowAction());
    });

    test('a table written with a missing slot is never ragged — the op runs',
        () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.snapshot();
      editor.dispatch(const DeleteTableRowAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getChildIds(editor.document, tableId), hasLength(1));
    });

    test(
        'routes a WELL-FORMED SPANNED table to the span-aware op: a covering rowSpan shrinks + caret lands',
        () {
      final editor = _at(_rowSpanDoc(), 'Cp');
      final before = editor.snapshot();
      editor.dispatch(const DeleteTableRowAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['rowSpan'], isNull);
      expect(getChildIds(editor.document, _b('table')), [_b('r0')]);
      expect(getBlock(editor.document, _b('C')), isNull);
      expect(editor.selection.focus.blockId, _b('Bp'));
    });

    test(
        "deletes the caret's row; caret moves to the same column in the NEXT row",
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final target = _cellParagraph(editor.document, tableId, 1, 0);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      editor.dispatch(const DeleteTableRowAction());
      expect(getChildIds(editor.document, tableId), hasLength(1));
      expect(editor.selection.focus.blockId, target);
    });

    test(
        'deleting the LAST row moves the caret to the same column in the PREVIOUS row',
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final target = _cellParagraph(editor.document, tableId, 0, 1);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 1, 1));
      editor.dispatch(const DeleteTableRowAction());
      expect(getChildIds(editor.document, tableId), hasLength(1));
      expect(editor.selection.focus.blockId, target);
    });

    test(
        'deleting the ONLY row collapses the whole table; caret → surviving sibling',
        () {
      final editor = _editorWith(_oneRowTableInit());
      final tableId = _findTableId(editor.document);
      final seededPara = getBlock(editor.document, tableId)!.nextSiblingId;
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const DeleteTableRowAction());
      expect(getBlock(editor.document, tableId), isNull);
      expect(editor.selection.focus.blockId, seededPara);
    });

    test(
        'deleting the only row of a sole-child table → caret on the paragraph left in its place',
        () {
      final editor = _at(_soleTableDoc(), 'cp');
      editor.dispatch(const DeleteTableRowAction());
      expect(getBlock(editor.document, _b('table')), isNull);
      final body = topLevelBlockIds(editor.document);
      expect(body, hasLength(1));
      expect(getBlock(editor.document, body.single)?.type, 'paragraph');
      expect(editor.selection.focus.blockId, body.single);
    });

    test('one undo entry restores the deleted row', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      editor.dispatch(const DeleteTableRowAction());
      expect(getChildIds(editor.document, tableId), hasLength(1));
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, tableId), hasLength(2));
    });

    test(
        'keeps headerRowCount naming the leading block across a plain row delete (#487)',
        () {
      Object? hrc(State s) => getBlock(s, _b('table'))!.attrs['headerRowCount'];
      final e1 = _at(_plainTable(3, 2), 'p0');
      e1.dispatch(const DeleteTableRowAction());
      expect(getChildIds(e1.document, _b('table')), hasLength(2));
      expect(hrc(e1.document), 1);
      final e2 = _at(_plainTable(3, 2), 'p2');
      e2.dispatch(const DeleteTableRowAction());
      expect(hrc(e2.document), 2);
    });

    test(
        'deleting the last header row of a headerRowCount=1 plain table turns the header off (#487)',
        () {
      final editor = _at(_plainTable(2, 1), 'p0');
      editor.dispatch(const DeleteTableRowAction());
      expect(getBlock(editor.document, _b('table'))!.attrs['headerRowCount'],
          isNull);
    });
  });

  group('handleInsertTableColumn — INSERT_TABLE_COLUMN (P15a.S5)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const InsertTableColumnAction('right'));
    });

    test('a table written with a missing slot is never ragged — the op runs',
        () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.snapshot();
      editor.dispatch(const InsertTableColumnAction('right'));
      expect(identical(editor.document, before.document), isFalse);
      for (final row in getChildIds(editor.document, tableId)) {
        expect(getChildIds(editor.document, row), hasLength(3));
      }
    });

    test(
        'routes a WELL-FORMED SPANNED table to the span-aware op: a crossing colSpan grows',
        () {
      final editor = _at(_colSpanDoc(), 'Cp');
      final before = editor.snapshot();
      editor.dispatch(const InsertTableColumnAction('right'));
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], 3);
      expect(getChildIds(editor.document, _b('r1')), hasLength(3));
      expect(editor.selection.focus.blockId, _b('Cp'));
    });

    test(
        "inserts a column right of the caret's column in every row; caret unchanged",
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      final before = editor.selection;
      editor.dispatch(const InsertTableColumnAction('right'));
      for (final row in getChildIds(editor.document, tableId)) {
        expect(getChildIds(editor.document, row), hasLength(3));
      }
      expect(editor.selection, before);
    });

    test('one undo entry reverts BOTH the new cells AND the columnWidths', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      editor.dispatch(const InsertTableColumnAction('left'));
      final row0 = getChildIds(editor.document, tableId)[0];
      expect(getChildIds(editor.document, row0), hasLength(3));
      expect(getBlock(editor.document, tableId)!.attrs['columnWidths'] as List,
          hasLength(3));
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, row0), hasLength(2));
      expect(getBlock(editor.document, tableId)!.attrs['columnWidths'],
          [0.5, 0.5]);
    });
  });

  group('handleDeleteTableColumn — DELETE_TABLE_COLUMN (P15a.S6)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const DeleteTableColumnAction());
    });

    test('a table written with a missing slot is never ragged — the op runs',
        () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      final before = editor.snapshot();
      editor.dispatch(const DeleteTableColumnAction());
      expect(identical(editor.document, before.document), isFalse);
      for (final row in getChildIds(editor.document, tableId)) {
        expect(getChildIds(editor.document, row), hasLength(1));
      }
    });

    test(
        'routes a WELL-FORMED SPANNED table to the span-aware op: covering colSpan shrinks, the 1×1 is removed, caret lands',
        () {
      final editor = _at(_colSpanDoc(), 'Dp');
      final before = editor.snapshot();
      editor.dispatch(const DeleteTableColumnAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], isNull);
      expect(getChildIds(editor.document, _b('table')), [_b('r0'), _b('r1')]);
      expect(getBlock(editor.document, _b('D')), isNull);
      expect(getChildIds(editor.document, _b('r1')), [_b('C')]);
      expect(editor.selection.focus.blockId, _b('Cp'));
    });

    test(
        "deletes the caret's column; caret moves to the same row's NEXT column",
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final target = _cellParagraph(editor.document, tableId, 0, 1);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      editor.dispatch(const DeleteTableColumnAction());
      for (final row in getChildIds(editor.document, tableId)) {
        expect(getChildIds(editor.document, row), hasLength(1));
      }
      expect(editor.selection.focus.blockId, target);
    });

    test(
        "deleting the LAST column moves the caret to the same row's PREVIOUS column",
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final target = _cellParagraph(editor.document, tableId, 1, 0);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 1, 1));
      editor.dispatch(const DeleteTableColumnAction());
      for (final row in getChildIds(editor.document, tableId)) {
        expect(getChildIds(editor.document, row), hasLength(1));
      }
      expect(editor.selection.focus.blockId, target);
    });

    test(
        'deleting the ONLY column collapses the whole table; caret → surviving sibling',
        () {
      final editor = _editorWith(_oneRowTableInit());
      var tableId = _findTableId(editor.document);
      final seededPara = getBlock(editor.document, tableId)!.nextSiblingId;
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const DeleteTableColumnAction());
      tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const DeleteTableColumnAction());
      expect(getBlock(editor.document, tableId), isNull);
      expect(editor.selection.focus.blockId, seededPara);
    });

    test('one undo entry restores BOTH the deleted column AND the columnWidths',
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 0));
      editor.dispatch(const DeleteTableColumnAction());
      final row0 = getChildIds(editor.document, tableId)[0];
      expect(getChildIds(editor.document, row0), hasLength(1));
      expect(getBlock(editor.document, tableId)!.attrs['columnWidths'], [1]);
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, row0), hasLength(2));
      expect(getBlock(editor.document, tableId)!.attrs['columnWidths'],
          [0.5, 0.5]);
    });
  });

  group('handleSplitCell — SPLIT_CELL (P15b.S2)', () {
    Editor spanned() => _at(_colSpanDoc(widths: [0.5, 0.5]), 'Ap');

    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const SplitCellAction());
    });

    test('no-ops when the caret cell is a plain 1×1', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      _expectNoOp(editor, const SplitCellAction());
    });

    test("a 'holed' table is never ragged — SPLIT_CELL runs", () {
      final editor = _at(_colSpanDoc(withB: true), 'Ap');
      final before = editor.snapshot();
      editor.dispatch(const SplitCellAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], isNull);
      expect(getChildIds(editor.document, _b('r0')), hasLength(3));
    });

    test(
        'unmerges a colSpan-2 cell: row0 grows to 2 cells, the survivor drops its span, caret stays',
        () {
      final editor = spanned();
      final before = editor.snapshot();
      editor.dispatch(const SplitCellAction());
      expect(identical(editor.document, before.document), isFalse);
      final r0 = getChildIds(editor.document, _b('r0'));
      expect(r0, hasLength(2));
      expect(r0[0], _b('A'));
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], isNull);
      expect(getBlock(editor.document, r0[1])?.type, 'table-cell');
      expect(editor.selection.focus.blockId, _b('Ap'));
      expect(editor.selection.anchor.blockId, _b('Ap'));
    });

    test('is one undo entry: UNDO restores the merged cell', () {
      final editor = spanned();
      editor.dispatch(const SplitCellAction());
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, _b('r0')), hasLength(1));
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], 2);
    });
  });

  group('handleMergeCells — MERGE_CELLS (P15b.S3)', () {
    test('no-ops when the caret is not inside a table', () {
      _expectNoOp(newEditor(), const MergeCellsAction());
    });

    test('no-ops on a single-cell (collapsed) selection', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      _expectNoOp(editor, const MergeCellsAction());
    });

    test(
        'merges a 2×2 selection: survivor spans 2×2, row1 empties, caret lands in the survivor',
        () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final rows = getChildIds(editor.document, tableId);
      final survivor = getChildIds(editor.document, rows[0])[0];
      final p00 = _cellParagraph(editor.document, tableId, 0, 0);
      final p11 = _cellParagraph(editor.document, tableId, 1, 1);
      editor.dispatch(SetSelectionAction(span(p00, 0, p11, 0)));
      expect(editor.selection.anchor.blockId, p00);
      expect(editor.selection.focus.blockId, p11);
      final before = editor.snapshot();
      editor.dispatch(const MergeCellsAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, survivor)!.attrs['rowSpan'], 2);
      expect(getBlock(editor.document, survivor)!.attrs['colSpan'], 2);
      expect(getChildIds(editor.document, rows[0]), [survivor]);
      expect(getChildIds(editor.document, rows[1]), isEmpty);
      expect(editor.selection, caret(p00, 0));
    });

    test('is one undo entry: UNDO restores the 4 separate cells', () {
      final editor = _editorWithTable();
      final tableId = _findTableId(editor.document);
      final r0 = getChildIds(editor.document, tableId)[0];
      final survivor = getChildIds(editor.document, r0)[0];
      final p00 = _cellParagraph(editor.document, tableId, 0, 0);
      final p11 = _cellParagraph(editor.document, tableId, 1, 1);
      editor.dispatch(SetSelectionAction(span(p00, 0, p11, 0)));
      editor.dispatch(const MergeCellsAction());
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, r0), hasLength(2));
      expect(getBlock(editor.document, survivor)!.attrs['rowSpan'], isNull);
      expect(getBlock(editor.document, survivor)!.attrs['colSpan'], isNull);
    });

    test("a 'holed' table is never ragged — MERGE_CELLS runs", () {
      final editor = createEditor(config,
          document: _colSpanDoc(withB: true),
          selection: span(_b('Ap'), 0, _b('Dp'), 0));
      final before = editor.snapshot();
      editor.dispatch(const MergeCellsAction());
      expect(identical(editor.document, before.document), isFalse);
      expect(getBlock(editor.document, _b('A'))!.attrs['colSpan'], 2);
      expect(getBlock(editor.document, _b('A'))!.attrs['rowSpan'], 2);
    });
  });

  // Dart-side coverage of the grid model's implicit cells: the table ops
  // materialize them inside their own transaction.
  group('implicit cells (grid model)', () {
    test('a no-op on a holed table stays a true no-op (nothing materialized)',
        () {
      final editor = _at(_colSpanDoc(withB: true), 'Cp');
      final grid = buildTableGrid(editor.document, _b('table'))!;
      final implicit = grid.implicitCells.single.cellId;
      _expectNoOp(editor, const SplitCellAction());
      expect(getBlock(editor.document, implicit), isNull);
      expect(getChildIds(editor.document, _b('r1')), [_b('C'), _b('D')]);
    });

    test('the op materializes the implicit cell at its grid slot', () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      final rows = getChildIds(editor.document, tableId);
      final implicit = resolveTableContext(
              editor.document, _firstCellParagraph(editor.document, tableId))!
          .cellIdsByRow[1][1];
      expect(implicit.value, '${rows[1].value}|${tableId.value}:c1');
      expect(getBlock(editor.document, implicit), isNull);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const InsertTableColumnAction('right'));
      final row1 = getChildIds(editor.document, rows[1]);
      expect(row1, hasLength(3));
      // The implicit (1,1) slot is now a real cell holding one empty ¶,
      // pushed right by the inserted column.
      expect(row1[2], implicit);
      final cell = getBlock(editor.document, implicit)!;
      expect(cell.type, 'table-cell');
      final para = getBlock(editor.document, cell.firstChildId!)!;
      expect(para.type, 'paragraph');
      expect(para.inlineContent!.items, isEmpty);
      final grid = buildTableGrid(editor.document, tableId)!;
      expect(grid.implicitCells, isEmpty);
    });

    test('one undo entry: UNDO restores the hole along with the edit', () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      final rows = getChildIds(editor.document, tableId);
      _selectInto(editor, _firstCellParagraph(editor.document, tableId));
      editor.dispatch(const InsertTableColumnAction('right'));
      expect(getChildIds(editor.document, rows[1]), hasLength(3));
      editor.dispatch(const UndoAction());
      expect(getChildIds(editor.document, rows[1]), hasLength(1));
      expect(buildTableGrid(editor.document, tableId)!.implicitCells,
          hasLength(1));
    });

    test('DELETE_TABLE_ROW lands the caret in the materialized implicit cell',
        () {
      final editor = _editorWith(_raggedInit());
      final tableId = _findTableId(editor.document);
      final rows = getChildIds(editor.document, tableId);
      _selectInto(editor, _cellParagraph(editor.document, tableId, 0, 1));
      editor.dispatch(const DeleteTableRowAction());
      expect(getChildIds(editor.document, tableId), [rows[1]]);
      final cells = getChildIds(editor.document, rows[1]);
      expect(cells, hasLength(2));
      expect(editor.selection.focus.blockId,
          getBlock(editor.document, cells[1])!.firstChildId);
    });
  });
}
