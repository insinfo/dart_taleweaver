// Port of `editor/actions/insert-table.test.ts` (INSERT_TABLE).
//
// Divergence: no implicit final section — the body root is the document root.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

BlockId _bodyParaId(Editor e) =>
    getBlock(e.document, bodyRootOf(e.document))!.firstChildId!;

List<String> _topLevelTypes(Editor e) =>
    childTypes(e.document, bodyRootOf(e.document));

List<String> _ancestorTypes(Editor e, BlockId blockId) {
  final out = <String>[];
  BlockId? id = blockId;
  while (id != null) {
    final b = getBlock(e.document, id);
    if (b == null) break;
    out.add(b.type);
    id = b.parentId;
  }
  return out;
}

BlockId _theTableId(Editor e) {
  final tables = [
    for (final id in childIds(e.document, bodyRootOf(e.document)))
      if (getBlock(e.document, id)!.type == 'table') id
  ];
  expect(tables, hasLength(1));
  return tables.single;
}

void main() {
  group('handleInsertTable — INSERT_TABLE', () {
    test('inserts a table in an empty doc and lands the caret in cell (0,0)',
        () {
      final initial = newEditor();
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 0)));
      final before = initial.snapshot();
      initial.dispatch(const InsertTableAction(2, 3));
      expect(identical(initial.document, before.document), isFalse);

      expect(_topLevelTypes(initial), ['table', 'paragraph']);
      final tableId = _theTableId(initial);
      expect(getBlock(initial.document, tableId)!.attrs['columnWidths'],
          [1 / 3, 1 / 3, 1 / 3]);

      final caretBlock = initial.selection.focus.blockId;
      expect(initial.selection.focus.offset, 0);
      expect(_ancestorTypes(initial, caretBlock).sublist(0, 4),
          ['paragraph', 'table-cell', 'table-row', 'table']);
      final cell = getBlock(
          initial.document, getBlock(initial.document, caretBlock)!.parentId!)!;
      final row = getBlock(initial.document, cell.parentId!)!;
      expect(row.firstChildId, cell.id);
      expect(getBlock(initial.document, tableId)!.firstChildId, row.id);
    });

    test(
        'splits a mid-paragraph caret and threads the table between the halves',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertTableAction(2, 2));
      expect(_topLevelTypes(initial), ['paragraph', 'table', 'paragraph']);
      expect(getTextOf(initial.document, paraId), 'def');
      expect(getTextOf(initial.document, _bodyParaId(initial)), 'abc');
      expect(
          _ancestorTypes(initial, initial.selection.focus.blockId)
              .sublist(0, 2),
          ['paragraph', 'table-cell']);
    });

    test(
        'inserts the whole table as ONE undo step (undo removes it and heals the split)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertTableAction(2, 2));
      expect(_topLevelTypes(initial), ['paragraph', 'table', 'paragraph']);
      initial.dispatch(const UndoAction());
      expect(_topLevelTypes(initial), ['paragraph']);
      expect(getTextOf(initial.document, paraId), 'abcdef');
    });

    test(
        'replaces a non-collapsed selection (deletes it) before inserting, as one undo step',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(span(paraId, 2, paraId, 4)));
      initial.dispatch(const InsertTableAction(1, 1));
      expect(getTextOf(initial.document, paraId), 'ef');
      expect(getTextOf(initial.document, _bodyParaId(initial)), 'ab');
      expect(_topLevelTypes(initial), ['paragraph', 'table', 'paragraph']);
      initial.dispatch(const UndoAction());
      expect(getTextOf(initial.document, paraId), 'abcdef');
      expect(_topLevelTypes(initial), ['paragraph']);
    });

    test('refuses (no-op) when the caret is inside a footnote body', () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      initial.dispatch(const InsertFootnoteAction());
      expect(
          resolveBlock(initial.document, initial.selection.focus.blockId)?.kind,
          ResolvedBlockKind.embed);
      final before = initial.snapshot();
      initial.dispatch(const InsertTableAction(2, 2));
      expect(identical(initial.document, before.document), isTrue);
    });

    test('is a no-op for rows < 1 or cols < 1', () {
      final initial = newEditor();
      final before = initial.snapshot();
      initial.dispatch(const InsertTableAction(0, 3));
      expect(identical(initial.document, before.document), isTrue);
      final before2 = initial.snapshot();
      initial.dispatch(const InsertTableAction(2, 0));
      expect(identical(initial.document, before2.document), isTrue);
    });
  });
}
