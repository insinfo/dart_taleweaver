// Parity port of
// packages/core/src/editor/actions/delete-word-suggesting.test.ts.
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
  group('handleDeleteWord — suggesting mode (slice 4c-iii)', () {
    test('backward word-delete: SOFT-deletes the word before the caret', () {
      final seeded = _seed('hello world');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 11);
      placed.dispatch(const DeleteWordAction('backward'));
      expect(getTextOf(placed.document, paraId), 'hello world');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(suggestions[0].author, 'alice');
      expect(deletionIdAt(placed.document, paraId, 6), suggestions[0].id.value);
      expect(
          deletionIdAt(placed.document, paraId, 10), suggestions[0].id.value);
      expect(deletionIdAt(placed.document, paraId, 5), isNull);
      expect(placed.selection.anchor, placed.selection.focus);
      expect(placed.selection.focus, createPosition(paraId, 6));
    });

    test(
        'forward word-delete: strikes the word after the caret AND advances '
        'past it', () {
      final seeded = _seed('hello world');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 0);
      placed.dispatch(const DeleteWordAction('forward'));
      expect(getTextOf(placed.document, paraId), 'hello world');
      expect(deletionIdAt(placed.document, paraId, 0), isNotNull);
      expect(deletionIdAt(placed.document, paraId, 4), isNotNull);
      expect(deletionIdAt(placed.document, paraId, 5), isNull);
      expect(placed.selection.focus.offset, 5);

      placed.dispatch(const DeleteWordAction('forward'));
      expect(getTextOf(placed.document, paraId), 'hello world');
      expect(deletionIdAt(placed.document, paraId, 6), isNotNull);
      expect(deletionIdAt(placed.document, paraId, 10), isNotNull);
      expect(deletionIdAt(placed.document, paraId, 6),
          deletionIdAt(placed.document, paraId, 0));
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(placed.selection.focus.offset, 11);
    });

    test('is undoable: UNDO reverts a suggesting word-delete', () {
      final seeded = _seed('hello world');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 11);
      placed.dispatch(const DeleteWordAction('backward'));
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(getTextOf(placed.document, paraId), 'hello world');
      expect(deletionIdAt(placed.document, paraId, 6), isNull);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });

    test('direct mode (regression): the SAME word-delete REMOVES the word', () {
      {
        final seeded = _seed('hello world');
        final paraId = _bodyParaId(seeded);
        seeded.dispatch(SetSelectionAction(caret(paraId, 11)));
        seeded.dispatch(const DeleteWordAction('backward'));
        expect(getTextOf(seeded.document, paraId), 'hello ');
        expect(seeded.selection.focus.offset, 6);
        expect(getResolvedSuggestions(seeded.document), isEmpty);
      }
      {
        final seeded = _seed('hello world');
        final paraId = _bodyParaId(seeded);
        seeded.dispatch(SetSelectionAction(caret(paraId, 0)));
        seeded.dispatch(const DeleteWordAction('forward'));
        expect(getTextOf(seeded.document, paraId), ' world');
        expect(seeded.selection.focus.offset, 0);
        expect(getResolvedSuggestions(seeded.document), isEmpty);
      }
    });

    test(
        'expanded-selection word-delete: forward → caret at span END, '
        'backward → caret at span START', () {
      {
        final seeded = _seed('abcdef');
        final paraId = _bodyParaId(seeded);
        final selected = _select(seeded, paraId, 1, 4);
        selected.dispatch(const DeleteWordAction('forward'));
        expect(getTextOf(selected.document, paraId), 'abcdef');
        final suggestions = getResolvedSuggestions(selected.document);
        expect(suggestions, hasLength(1));
        expect(suggestions[0].kind, 'deletion');
        expect(deletionIdAt(selected.document, paraId, 1),
            suggestions[0].id.value);
        expect(deletionIdAt(selected.document, paraId, 3),
            suggestions[0].id.value);
        expect(deletionIdAt(selected.document, paraId, 0), isNull);
        expect(deletionIdAt(selected.document, paraId, 4), isNull);
        expect(selected.selection.focus.offset, 4);
      }
      {
        final seeded = _seed('abcdef');
        final paraId = _bodyParaId(seeded);
        final selected = _select(seeded, paraId, 1, 4);
        selected.dispatch(const DeleteWordAction('backward'));
        expect(getTextOf(selected.document, paraId), 'abcdef');
        expect(deletionIdAt(selected.document, paraId, 1), isNotNull);
        expect(deletionIdAt(selected.document, paraId, 3), isNotNull);
        expect(selected.selection.focus.offset, 1);
      }
    });

    test('cross-block word-delete is a NO-OP in BOTH modes', () {
      final (editor: s, firstId: _, :secondId) = twoParagraphs();
      s.dispatch(SetSelectionAction(caret(secondId, 0)));
      final before = s.snapshot();
      s.dispatch(const DeleteWordAction('backward'));
      expect(identical(s.document, before.document), isTrue);
      expect(s.selection, before.selection);

      final placed = _caretAt(s, secondId, 0);
      final before2 = placed.snapshot();
      placed.dispatch(const DeleteWordAction('backward'));
      expect(identical(placed.document, before2.document), isTrue);
      expect(placed.selection, before2.selection);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });
  });
}
