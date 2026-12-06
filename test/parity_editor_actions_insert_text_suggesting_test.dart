// Parity port of
// packages/core/src/editor/actions/insert-text-suggesting.test.ts.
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

Editor _selectIn(Editor editor, BlockId paraId, int s, int e) {
  editor.setConfig(_suggesting);
  editor.dispatch(SetSelectionAction(span(paraId, s, paraId, e)));
  return editor;
}

ResolvedSuggestion? _ofKind(State d, String kind) =>
    getResolvedSuggestions(d).where((s) => s.kind == kind).firstOrNull;

void main() {
  group('handleInsertText — suggesting mode (slice 4b)', () {
    test('collapsed caret: inserts AND mints ONE insertion suggestion', () {
      final initial = createEditor(_suggesting);
      final paraId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('hi'));
      expect(getTextOf(initial.document, paraId), 'hi');
      final suggestions = getResolvedSuggestions(initial.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].author, 'alice');
      final textItem = textItemsOf(initial.document, paraId).first;
      expect(textItem.attrs['insertionSuggestionId'], suggestions[0].id.value);
    });

    test('is undoable: UNDO reverts both the text and the record', () {
      final initial = createEditor(_suggesting);
      final paraId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('hi'));
      expect(initial.history.canUndo, isTrue);
      initial.dispatch(const UndoAction());
      expect(getTextOf(initial.document, paraId), '');
      expect(getResolvedSuggestions(initial.document), isEmpty);
    });

    test('coalesces consecutive adjacent inserts into ONE insertion', () {
      final initial = createEditor(_suggesting);
      final paraId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('a'));
      initial.dispatch(const InsertTextAction('b'));
      expect(getTextOf(initial.document, paraId), 'ab');
      final suggestions = getResolvedSuggestions(initial.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].author, 'alice');
    });

    test('direct mode (suggestingAuthor unset): plain text, NO suggestion', () {
      final initial = createEditor(config);
      final paraId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('hi'));
      expect(getTextOf(initial.document, paraId), 'hi');
      expect(getResolvedSuggestions(initial.document), isEmpty);
    });

    test('collapsed insert at a non-start caret covers only the new run', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(seeded);
      final placed = _caretAt(seeded, paraId, 3);
      placed.dispatch(const InsertTextAction('Z'));
      expect(getTextOf(placed.document, paraId), 'abcZdef');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].author, 'alice');
    });
  });

  group('handleInsertText — type over a selection, suggesting mode', () {
    test(
        'soft-deletes the selection AND inserts the text as a tracked '
        'insertion at its start', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(seeded);
      final selected = _selectIn(seeded, paraId, 1, 4);
      selected.dispatch(const InsertTextAction('X'));
      expect(getTextOf(selected.document, paraId), 'aXbcdef');
      final suggestions = getResolvedSuggestions(selected.document);
      expect(suggestions, hasLength(2));
      final insertion = _ofKind(selected.document, 'insertion')!;
      final deletion = _ofKind(selected.document, 'deletion')!;
      expect(insertion.author, 'alice');
      expect(deletion.author, 'alice');
      expect(insertion.createdAt, deletion.createdAt);
      final d = selected.document;
      expect(insertionIdAt(d, paraId, 1), insertion.id.value);
      expect(deletionIdAt(d, paraId, 2), deletion.id.value);
      expect(deletionIdAt(d, paraId, 4), deletion.id.value);
      expect(insertionIdAt(d, paraId, 0), isNull);
      expect(deletionIdAt(d, paraId, 0), isNull);
      expect(deletionIdAt(d, paraId, 5), isNull);
      expect(selected.selection.anchor, selected.selection.focus);
      expect(selected.selection.focus, createPosition(paraId, 2));
    });

    test('is ONE undo unit: UNDO reverts the whole composite', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(seeded);
      final selected = _selectIn(seeded, paraId, 1, 4);
      selected.dispatch(const InsertTextAction('X'));
      expect(selected.history.canUndo, isTrue);
      selected.dispatch(const UndoAction());
      expect(getTextOf(selected.document, paraId), 'abcdef');
      expect(getResolvedSuggestions(selected.document), isEmpty);
    });

    test('direct mode (regression): the SAME type-over REMOVES the selection',
        () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(seeded);
      seeded.dispatch(SetSelectionAction(span(paraId, 1, paraId, 4)));
      seeded.dispatch(const InsertTextAction('X'));
      expect(getTextOf(seeded.document, paraId), 'aXef');
      expect(getResolvedSuggestions(seeded.document), isEmpty);
      expect(seeded.selection.anchor, seeded.selection.focus);
      expect(seeded.selection.focus.offset, 2);
    });

    test(
        'multi-block type-over: strikes the p1 tail + p2 head, inserts X at '
        'p1, one insertion + one deletion', () {
      final (editor: s, firstId: p1, secondId: p2) = twoParagraphs();
      s.setConfig(_suggesting);
      s.dispatch(SetSelectionAction(span(p1, 1, p2, 2)));
      s.dispatch(const InsertTextAction('X'));
      expect(getTextOf(s.document, p1), 'aXbc');
      expect(getTextOf(s.document, p2), 'def');
      expect(getResolvedSuggestions(s.document), hasLength(2));
      final insertion = _ofKind(s.document, 'insertion')!;
      final deletion = _ofKind(s.document, 'deletion')!;
      expect(insertion.author, 'alice');
      expect(deletion.author, 'alice');
      final d = s.document;
      expect(insertionIdAt(d, p1, 1), insertion.id.value);
      expect(deletionIdAt(d, p1, 2), deletion.id.value);
      expect(deletionIdAt(d, p1, 3), deletion.id.value);
      expect(deletionIdAt(d, p2, 0), deletion.id.value);
      expect(deletionIdAt(d, p2, 1), deletion.id.value);
      expect(deletionIdAt(d, p1, 0), isNull);
      expect(deletionIdAt(d, p2, 2), isNull);
      expect(s.selection.anchor, s.selection.focus);
      expect(s.selection.focus, createPosition(p1, 2));
    });
  });

  group("suggesting typing keeps ¶P's markAttrs", () {
    test(
        'bold typing at (P, len) writes the inclusive set on ¶P; Enter gives '
        'a bold empty line with no suggestion attr or link', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('ab'));
      final p = _bodyParaId(editor);
      expect(getBlock(editor.document, p)?.markAttrs, isNull);
      editor.setConfig(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      editor.dispatch(const InsertTextAction('c'));
      expect(getBlock(editor.document, p)?.markAttrs, {'bold': true});
      editor.dispatch(const SplitNodeAction());
      final tail = getBlock(editor.document, editor.selection.focus.blockId);
      expect(tail?.markAttrs, {'bold': true});
    });
  });
}
