// Parity port of `editor/caret-page-hint.test.ts` (#323 Cycle A, P4-C.2.2b).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_position.dart';

import 'support/editor_core_helpers.dart';

void main() {
  group('#323 Cycle A — caretPageHint lifecycle', () {
    test('createEditor seeds caretPageHint undefined', () {
      final editor = createEditor(config);
      expect(editor.caretPageHint, isNull);
      expect(editor.caretAffinity, isNull);
    });

    test('SET_SELECTION with caretPageHint sets it', () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      editor.dispatch(
          SetSelectionAction(createSpan(first, first), caretPageHint: 1));
      expect(editor.caretPageHint, 1);
    });

    test(
        'SET_SELECTION without caretPageHint clears it (body click → undefined)',
        () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      final sel = createSpan(first, first);
      editor.dispatch(SetSelectionAction(sel, caretPageHint: 2));
      expect(editor.caretPageHint, 2);
      editor.dispatch(SetSelectionAction(sel));
      expect(editor.caretPageHint, isNull);
    });

    test(
        'INSERT_TEXT preserves caretPageHint (per-handler spread, NOT '
        'centrally cleared)', () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      editor.dispatch(
          SetSelectionAction(createSpan(first, first), caretPageHint: 1));
      expect(editor.caretPageHint, 1);
      editor.dispatch(const InsertTextAction('x'));
      expect(editor.caretPageHint, 1);
    });

    test(
        'a caret-only Backspace (over a struck character, suggesting mode) '
        'preserves caretPageHint', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('abc'));
      editor.setConfig(configWith(suggestingAuthor: 'alice'));
      editor.dispatch(const DeleteBackwardAction());
      final focus = editor.selection.focus;
      final blockId = focus.blockId;
      final offset = focus.offset;
      editor.dispatch(
          SetSelectionAction(caret(blockId, offset + 1), caretPageHint: 1));
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection.focus.offset, offset);
      expect(editor.caretPageHint, 1);
    });

    test('UNDO clears caretPageHint (post-undo page is ambiguous)', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('hello'));
      final first = editor.selection.focus;
      editor.dispatch(
          SetSelectionAction(createSpan(first, first), caretPageHint: 1));
      expect(editor.caretPageHint, 1);
      editor.dispatch(const UndoAction());
      expect(editor.caretPageHint, isNull);
    });

    test('REDO clears caretPageHint', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('hello'));
      editor.dispatch(const UndoAction());
      final first = editor.selection.focus;
      editor.dispatch(
          SetSelectionAction(createSpan(first, first), caretPageHint: 1));
      expect(editor.caretPageHint, 1);
      editor.dispatch(const RedoAction());
      expect(editor.caretPageHint, isNull);
    });
  });

  group('P4-C.2.2b — caretAffinity lifecycle (central-reset model)', () {
    test("SET_SELECTION with caretAffinity:'before' sets editor.caretAffinity",
        () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      editor.dispatch(SetSelectionAction(createSpan(first, first),
          caretAffinity: 'before'));
      expect(editor.caretAffinity, 'before');
    });

    test(
        'a programmatic SET_SELECTION WITHOUT caretAffinity clears it to '
        'undefined', () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      final sel = createSpan(first, first);
      editor.dispatch(SetSelectionAction(sel, caretAffinity: 'before'));
      expect(editor.caretAffinity, 'before');
      editor.dispatch(SetSelectionAction(sel));
      expect(editor.caretAffinity, isNull);
    });

    test(
        'INSERT_TEXT (a non-managing action) RESETS caretAffinity — the '
        'central reset', () {
      final editor = createEditor(config);
      final first = editor.selection.focus;
      editor.dispatch(SetSelectionAction(createSpan(first, first),
          caretAffinity: 'before'));
      expect(editor.caretAffinity, 'before');
      editor.dispatch(const InsertTextAction('x'));
      expect(editor.caretAffinity, isNull);
    });
  });
}
