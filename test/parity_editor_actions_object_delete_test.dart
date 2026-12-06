// Port of `editor/actions/object-delete.test.ts`, `object-edits.test.ts` and
// `object-selection-guards.test.ts` (#525).
//
// Dart has no standalone `deleteObjectSelection` / `replaceObjectWithText` /
// `moveOffObject` editor helpers: the object-edits cases are driven through
// the reducer actions that route to them upstream (DELETE_FORWARD,
// INSERT_TEXT, MOVE_WORD).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cursor/object_selection.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';
import 'support/editor_actions_object_helpers.dart';

Editor _editorFrom(State document, [EditorConfig? c]) {
  final editor =
      createEditor(c ?? config, document: document, selection: objectSel());
  expect(objectSelection(editor.document, editor.selection, componentRegistry),
      imageId);
  return editor;
}

void main() {
  group('DELETE_FORWARD / DELETE_BACKWARD on an object selection', () {
    test(
        "DELETE_FORWARD removes the image and lands the caret at the following block's start",
        () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, imageId), isNull);
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 0));
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test(
        'DELETE_FORWARD is one undo entry; undo restores the image AND the object selection',
        () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, imageId), isNull);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, imageId)?.type, 'image');
      expect(
          objectSelection(editor.document, editor.selection, componentRegistry),
          imageId);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, imageId)?.type, 'image');
      expect(
          objectSelection(editor.document, editor.selection, componentRegistry),
          imageId);
    });

    test(
        'DELETE_BACKWARD removes the image and lands the caret on the following block',
        () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, imageId), isNull);
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 0));
    });

    // Divergence (tw_doc storage): no implicit read-model paragraph follows
    // an image authored last, so the caret takes TS's fallback branch
    // (`caretAfterObjectDelete`: the previous block's end).
    test(
        'DELETE_BACKWARD on an image authored LAST lands the caret at the previous block end (no implicit ¶)',
        () {
      final editor = _editorFrom(imageLastDoc());
      expect(getBlock(editor.document, imageId)?.nextSiblingId, isNull);
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, imageId), isNull);
      expect(editor.selection.focus,
          Position(blockId: paraId, offset: 'above'.length));
    });

    test('SUGGESTING MODE: object DELETE_BACKWARD HARD-removes the image', () {
      final editor = _editorFrom(standardObjectDoc(), suggestingConfig());
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, imageId), isNull);
    });

    test('SUGGESTING MODE: object DELETE_FORWARD HARD-removes the image', () {
      final editor = _editorFrom(standardObjectDoc(), suggestingConfig());
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, imageId), isNull);
    });

    test(
        'REGRESSION: a normal text caret still deletes a char on DELETE_BACKWARD',
        () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(SetSelectionAction(caret(paraId, 5)));
      editor.dispatch(const DeleteBackwardAction());
      expect(getTextOf(editor.document, paraId), 'abov');
      expect(getBlock(editor.document, imageId)?.type, 'image');
    });
  });

  group('deleteObjectSelection (#525) — via DELETE_FORWARD', () {
    test(
        'keeps the empty-doc invariant when the image is the only content block',
        () {
      final editor = _editorFrom(imageOnlyDoc());
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, imageId), isNull);
      final caretBlock =
          getBlock(editor.document, editor.selection.focus.blockId);
      expect(caretBlock, isNotNull);
      expect(caretBlock!.inlineContent, isNotNull);
      expect(editor.selection.focus.blockId, isNot(editor.document.rootId));
      expect(editor.selection.focus.offset, 0);
    });
  });

  group('moveOffObject (#525) — via MOVE_WORD', () {
    test('forward: no new undo entry, state reference untouched', () {
      final editor = _editorFrom(standardObjectDoc());
      final canUndoBefore = editor.history.canUndo;
      final doc0 = editor.document;
      editor.dispatch(const MoveWordAction('forward'));
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 0));
      expect(editor.history.canUndo, canUndoBefore);
      expect(identical(editor.document, doc0), isTrue);
    });

    // Divergence (tw_doc storage): no implicit ¶ after an image authored
    // last — there is no following content block, so the caret stays.
    test('forward from an image authored last keeps the caret (no implicit ¶)',
        () {
      final editor = _editorFrom(imageLastDoc());
      final sel0 = editor.selection;
      editor.dispatch(const MoveWordAction('forward'));
      expect(editor.selection, sel0);
    });

    test(
        'backward with no preceding content block: keeps the caret on the object',
        () {
      final editor = _editorFrom(imageOnlyDoc());
      final doc0 = editor.document;
      final sel0 = editor.selection;
      editor.dispatch(const MoveWordAction('backward'));
      expect(identical(editor.document, doc0), isTrue);
      expect(editor.selection, sel0);
    });
  });

  group('object-selection action-handler guards (#525 T6)', () {
    test(
        'INSERT_TEXT replaces the object with the typed text (one undo entry), no throw',
        () {
      final editor = _editorFrom(standardObjectDoc());
      expect(
          () => editor.dispatch(const InsertTextAction('x')), returnsNormally);
      expect(getBlock(editor.document, imageId), isNull);
      expect(getTextOf(editor.document, trailingId).startsWith('x'), isTrue);
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 1));
      expect(editor.selection.anchor, editor.selection.focus);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, imageId)?.type, 'image');
      expect(getTextOf(editor.document, trailingId), '');
    });

    test('DELETE_WORD removes the selected object', () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const DeleteWordAction('forward'));
      expect(getBlock(editor.document, imageId), isNull);
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 0));
    });

    test('SPLIT_NODE (Enter) on an object selection is a no-op', () {
      final editor = _editorFrom(standardObjectDoc());
      final before = editor.snapshot();
      editor.dispatch(const SplitNodeAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
      expect(getBlock(editor.document, imageId)?.type, 'image');
    });

    test('DELETE_RANGE over the collapsed object span is a no-op', () {
      final editor = _editorFrom(standardObjectDoc());
      final before = editor.snapshot();
      editor.dispatch(DeleteRangeAction(editor.selection));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
      expect(getBlock(editor.document, imageId)?.type, 'image');
    });

    test('MOVE_WORD forward places the caret AFTER the image', () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const MoveWordAction('forward'));
      expect(getBlock(editor.document, imageId)?.type, 'image');
      expect(editor.selection.focus, Position(blockId: trailingId, offset: 0));
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test('MOVE_WORD backward places the caret BEFORE the image', () {
      final editor = _editorFrom(standardObjectDoc());
      editor.dispatch(const MoveWordAction('backward'));
      expect(getBlock(editor.document, imageId)?.type, 'image');
      expect(editor.selection.focus,
          Position(blockId: paraId, offset: 'above'.length));
      expect(editor.selection.anchor, editor.selection.focus);
    });
  });
}
