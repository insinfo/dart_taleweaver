// Parity port of
// packages/core/src/editor/actions/delete-backward-suggesting.test.ts.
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
  group('handleDeleteBackward — suggesting mode (slice 4c-i)', () {
    test('mid-block backspace: SOFT-deletes the prior char', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 3);
      placed.dispatch(const DeleteBackwardAction());
      expect(getTextOf(placed.document, paraId), 'abc');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(suggestions[0].author, 'alice');
      expect(deletionIdAt(placed.document, paraId, 2), suggestions[0].id.value);
      expect(deletionIdAt(placed.document, paraId, 0), isNull);
      expect(placed.selection.anchor, placed.selection.focus);
      expect(placed.selection.focus, createPosition(paraId, 2));
    });

    test('is undoable: UNDO reverts the soft-delete', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 3);
      placed.dispatch(const DeleteBackwardAction());
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(getTextOf(placed.document, paraId), 'abc');
      expect(deletionIdAt(placed.document, paraId, 2), isNull);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });

    test('expanded selection: SOFT-deletes every run in the span', () {
      final seeded = _seed('abcdef');
      final paraId = _bodyParaId(seeded);
      final selected = _select(seeded, paraId, 1, 4);
      selected.dispatch(const DeleteBackwardAction());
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
      expect(selected.selection.focus, createPosition(paraId, 1));
    });

    test('direct mode (regression): mid-block backspace REMOVES the char', () {
      final seeded = _seed('abc');
      final paraId = _bodyParaId(seeded);
      seeded.dispatch(SetSelectionAction(caret(paraId, 3)));
      seeded.dispatch(const DeleteBackwardAction());
      expect(getTextOf(seeded.document, paraId), 'ab');
      expect(getResolvedSuggestions(seeded.document), isEmpty);
    });

    test(
        'block-start backspace at a PLAIN paragraph boundary marks a '
        'suggested JOIN (separate blocks, tag, record, caret, undoable)', () {
      final (:editor, :firstId, :secondId) = twoParagraphs();
      final placed = _caretAt(editor, secondId, 0);
      placed.dispatch(const DeleteBackwardAction());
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
      expect(placed.selection.focus, createPosition(secondId, 0));
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(joinTagged(placed.document, firstId), isFalse);
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(getTextOf(placed.document, firstId), 'abc');
      expect(getTextOf(placed.document, secondId), 'def');
    });

    test('direct mode (regression): block-start backspace really MERGES', () {
      final (:editor, :firstId, :secondId) = twoParagraphs();
      editor.dispatch(SetSelectionAction(caret(secondId, 0)));
      editor.dispatch(const DeleteBackwardAction());
      expect(getTextOf(editor.document, secondId), 'abcdef');
      expect(getBlock(editor.document, firstId), isNull);
      expect(editor.selection.focus, createPosition(secondId, 3));
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });

    test(
        "backspacing over one's OWN suggested-insertion REMOVES it for real "
        '(no deletion record; the spent insertion record orphans)', () {
      final s = createEditor(_suggesting);
      s.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(s);
      final inserted = getResolvedSuggestions(s.document);
      expect(inserted, hasLength(1));
      expect(inserted[0].kind, 'insertion');
      expect(inserted[0].author, 'alice');
      final insId = inserted[0].id;
      for (var i = 0; i < 3; i++) {
        s.dispatch(const DeleteBackwardAction());
      }
      expect(getTextOf(s.document, paraId), '');
      final after = getResolvedSuggestions(s.document);
      expect(after.where((sg) => sg.kind == 'deletion'), isEmpty);
      expect(after.where((sg) => sg.id == insId), isEmpty);
    });

    test('block-start backspace in a LIST-ITEM still UNLISTS (not a join)', () {
      final s = createEditor(config);
      s.dispatch(const InsertTextAction('abc'));
      s.dispatch(const ToggleListAction('unordered'));
      final itemId = _bodyParaId(s);
      expect(getBlock(s.document, itemId)?.type, 'list-item');
      final placed = _caretAt(s, itemId, 0);
      placed.dispatch(const DeleteBackwardAction());
      expect(getBlock(placed.document, itemId)?.type, 'paragraph');
      expect(joinTagged(placed.document, itemId), isFalse);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });
  });

  group(
      'caret-only outcomes (already struck runs / steps): nothing written, '
      'caret moves, no undo entry', () {
    final bob = suggestingConfig(config, 'bob');

    test(
        'Backspace / Delete over a run struck by ANOTHER author writes '
        'nothing and moves the caret', () {
      final seeded = _seed('abc');
      final p = _bodyParaId(seeded);
      final struck = _caretAt(seeded, p, 2);
      struck.dispatch(const DeleteBackwardAction());
      final aliceId = deletionIdAt(struck.document, p, 1);
      expect(aliceId, isA<String>());
      struck.setConfig(bob);
      struck.dispatch(SetSelectionAction(caret(p, 2)));
      final before = struck.snapshot();
      struck.dispatch(const DeleteBackwardAction());
      expect(identical(struck.document, before.document), isTrue);
      expect(deletionIdAt(struck.document, p, 1), aliceId);
      expect(getResolvedSuggestions(struck.document), hasLength(1));
      expect(struck.selection.focus, createPosition(p, 1));
      struck.dispatch(SetSelectionAction(caret(p, 1)));
      final before2 = struck.snapshot();
      struck.dispatch(const DeleteForwardAction());
      expect(identical(struck.document, before2.document), isTrue);
      expect(struck.selection.focus, createPosition(p, 2));
    });

    test(
        'Backspace / Delete on a ¶ that carries a live deletion writes '
        'nothing, moves across the ¶, and adds NO undo entry', () {
      final (:editor, :firstId, :secondId) = twoParagraphs();
      final joined = _caretAt(editor, secondId, 0);
      joined.dispatch(const DeleteBackwardAction());
      expect(joinTagged(joined.document, firstId), isTrue);
      joined.setConfig(bob);
      joined.dispatch(SetSelectionAction(caret(secondId, 0)));
      final before = joined.snapshot();
      joined.dispatch(const DeleteBackwardAction());
      expect(identical(joined.document, before.document), isTrue);
      expect(joined.selection.focus, createPosition(firstId, 3));
      joined.dispatch(SetSelectionAction(caret(firstId, 3)));
      final before2 = joined.snapshot();
      joined.dispatch(const DeleteForwardAction());
      expect(identical(joined.document, before2.document), isTrue);
      expect(joined.selection.focus, createPosition(secondId, 0));
      joined.dispatch(const UndoAction());
      expect(joinTagged(joined.document, firstId), isFalse);
    });
  });
}
