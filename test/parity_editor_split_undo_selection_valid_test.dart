// Parity port of `editor/split-undo-selection-valid.test.ts` (#419).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/active_formatting.dart';
import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

Editor _withFootnote() {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('abc'));
  editor.dispatch(const InsertFootnoteAction());
  return editor;
}

void _expectSelectionValidAndInContext(Editor editor) {
  final anchorCtx =
      selectionContextOf(editor.document, editor.selection.anchor.blockId);
  final focusCtx =
      selectionContextOf(editor.document, editor.selection.focus.blockId);
  expect(anchorCtx, isNotNull);
  expect(focusCtx, isNotNull);
  expect(anchorCtx, focusCtx);
  expect(
      resolveBlock(editor.document, editor.selection.focus.blockId), isNotNull);
  expect(resolveBlock(editor.document, editor.selection.anchor.blockId),
      isNotNull);
  expect(() => getActiveFormatting(editor.document, editor.selection),
      returnsNormally);
}

void main() {
  group('#419 — undo of a mid-line split restores a valid in-context selection',
      () {
    test(
        "main-tree mid-line split → undo → selection valid + consumer doesn't "
        'throw', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('hello world'));
      final blockId = editor.selection.focus.blockId;
      withSelection(editor, caret(blockId, 5));
      editor.dispatch(const SplitNodeAction());
      expect(editor.selection.focus.blockId, blockId);
      expect(resolveBlock(editor.document, blockId)?.block.prevSiblingId,
          isNotNull);
      editor.dispatch(const UndoAction());
      _expectSelectionValidAndInContext(editor);
    });

    test(
        'footnote-body mid-line split → undo → selection valid + in the '
        'footnote context', () {
      final editor = _withFootnote();
      editor.dispatch(const InsertTextAction('note body'));
      final bodyBlockId = editor.selection.focus.blockId;
      final bodyCtx = selectionContextOf(editor.document, bodyBlockId);
      expect(bodyCtx, isNotNull);
      withSelection(editor, caret(bodyBlockId, 4));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const UndoAction());
      _expectSelectionValidAndInContext(editor);
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          bodyCtx);
    });

    test(
        'split → undo → redo → undo keeps the selection valid + consumer safe '
        'at each step', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('hello world'));
      final blockId = editor.selection.focus.blockId;
      withSelection(editor, caret(blockId, 5));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const UndoAction());
      _expectSelectionValidAndInContext(editor);
      editor.dispatch(const RedoAction());
      _expectSelectionValidAndInContext(editor);
      editor.dispatch(const UndoAction());
      _expectSelectionValidAndInContext(editor);
    });
  });
}
