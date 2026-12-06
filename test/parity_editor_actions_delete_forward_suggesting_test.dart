// Parity port of
// packages/core/src/editor/actions/delete-forward-suggesting.test.ts.
library;

import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

final _suggesting = suggestingConfig(config);

BlockId _bodyParaId(Editor e) => firstChildId(e.document)!;

Editor _caretAt(Editor editor, BlockId paraId, int offset) {
  editor.setConfig(_suggesting);
  editor.dispatch(SetSelectionAction(caret(paraId, offset)));
  return editor;
}

Editor _select(Editor editor, BlockId paraId, int start, int end) {
  editor.setConfig(_suggesting);
  editor.dispatch(SetSelectionAction(span(paraId, start, paraId, end)));
  return editor;
}

Editor _seed(String t) {
  final editor = createEditor(config);
  editor.dispatch(InsertTextAction(t));
  return editor;
}

void main() {
  group('handleDeleteForward — suggesting mode (slice 4c-ii)', () {
    test(
        'mid-block Delete: SOFT-deletes the char at the caret (caret AFTER it)',
        () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 0);
      placed.dispatch(const DeleteForwardAction());
      expect(getTextOf(placed.document, paraId), 'abc');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(suggestions[0].author, 'alice');
      expect(deletionIdAt(placed.document, paraId, 0), suggestions[0].id.value);
      expect(deletionIdAt(placed.document, paraId, 1), isNull);
      expect(placed.selection.anchor, placed.selection.focus);
      expect(placed.selection.focus, createPosition(paraId, 1));
    });

    test('repeated Delete advances and strikes SUCCESSIVE chars', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 0);
      placed.dispatch(const DeleteForwardAction());
      placed.dispatch(const DeleteForwardAction());
      expect(getTextOf(placed.document, paraId), 'abc');
      final id0 = deletionIdAt(placed.document, paraId, 0);
      final id1 = deletionIdAt(placed.document, paraId, 1);
      expect(id0, isNotNull);
      expect(id1, isNotNull);
      expect(deletionIdAt(placed.document, paraId, 2), isNull);
      expect(id1, id0);
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(placed.selection.focus.offset, 2);
    });

    test('is undoable: UNDO reverts the soft-delete', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 0);
      placed.dispatch(const DeleteForwardAction());
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(getTextOf(placed.document, paraId), 'abc');
      expect(deletionIdAt(placed.document, paraId, 0), isNull);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });

    test('expanded selection: SOFT-deletes every run (caret at span END)', () {
      final seeded = _seed('abcdef');
      final paraId = _bodyParaId(seeded);
      final selected = _select(seeded, paraId, 1, 4);
      selected.dispatch(const DeleteForwardAction());
      expect(getTextOf(selected.document, paraId), 'abcdef');
      final suggestions = getResolvedSuggestions(selected.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(suggestions[0].author, 'alice');
      for (final i in [1, 2, 3]) {
        expect(deletionIdAt(selected.document, paraId, i),
            suggestions[0].id.value);
      }
      expect(deletionIdAt(selected.document, paraId, 0), isNull);
      expect(deletionIdAt(selected.document, paraId, 4), isNull);
      expect(selected.selection.anchor, selected.selection.focus);
      expect(selected.selection.focus, createPosition(paraId, 4));
    });

    test('direct mode (regression): mid-block Delete REMOVES the char', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      seeded.dispatch(SetSelectionAction(caret(paraId, 0)));
      seeded.dispatch(const DeleteForwardAction());
      expect(getTextOf(seeded.document, paraId), 'bc');
      expect(seeded.selection.focus.offset, 0);
      expect(getResolvedSuggestions(seeded.document), isEmpty);
    });

    test(
        'block-end Delete at a PLAIN paragraph boundary marks a suggested '
        'JOIN (separate blocks, tag, record, caret unchanged, undoable)', () {
      final (:editor, :firstId, :secondId) = twoParagraphs();
      final placed = _caretAt(editor, firstId, 3);
      placed.dispatch(const DeleteForwardAction());
      expect(getBlock(placed.document, firstId)?.id, firstId);
      expect(getBlock(placed.document, secondId)?.id, secondId);
      expect(getTextOf(placed.document, firstId), 'abc');
      expect(getTextOf(placed.document, secondId), 'def');
      expect(joinTagged(placed.document, firstId), isTrue);
      expect(joinTagged(placed.document, secondId), isFalse);
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(suggestions[0].author, 'alice');
      expect(placed.selection.anchor, placed.selection.focus);
      expect(placed.selection.focus, createPosition(firstId, 3));
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(joinTagged(placed.document, firstId), isFalse);
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(getTextOf(placed.document, firstId), 'abc');
      expect(getTextOf(placed.document, secondId), 'def');
    });

    test('direct mode (regression): block-end Delete really MERGES', () {
      final (:editor, :firstId, :secondId) = twoParagraphs();
      editor.dispatch(SetSelectionAction(caret(firstId, 3)));
      editor.dispatch(const DeleteForwardAction());
      expect(getTextOf(editor.document, secondId), 'abcdef');
      expect(getBlock(editor.document, firstId), isNull);
      expect(editor.selection.focus, createPosition(secondId, 3));
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });
  });
}
