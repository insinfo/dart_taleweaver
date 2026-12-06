// Parity port of `editor/delete-word-line-body-context.test.ts` (#430).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

/// Tree-aware plain-text reader (main + embed + template trees).
String _bodyTextOf(State document, BlockId blockId) {
  final block = resolveBlock(document, blockId)?.block;
  if (block == null || block.inlineContent == null) return '';
  return block.inlineContent!.items
      .map((it) => it is TextItem ? it.text : '')
      .join();
}

(Editor, BlockId, int) _withFootnoteBodyText(String text) {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('abc'));
  editor.dispatch(const InsertFootnoteAction());
  editor.dispatch(InsertTextAction(text));
  final bodyId = editor.selection.focus.blockId;
  final block = resolveBlock(editor.document, bodyId)!.block;
  return (editor, bodyId, inlineContentLength(block.inlineContent!));
}

void main() {
  group(
      '#430 — DELETE_WORD deletes a non-collapsed range inside a footnote body',
      () {
    test(
        'DELETE_WORD with a selection inside the footnote body deletes the '
        'selected text', () {
      final (editor, bodyId, bodyLength) = _withFootnoteBodyText('hello world');
      expect(_bodyTextOf(editor.document, bodyId), 'hello world');
      withSelection(editor, span(bodyId, 0, bodyId, 6));
      editor.dispatch(const DeleteWordAction('backward'));
      expect(_bodyTextOf(editor.document, bodyId), 'world');
      expect(editor.selection.anchor, editor.selection.focus);
      expect(editor.selection.focus, pos(bodyId, 0));
      final block = resolveBlock(editor.document, bodyId)!.block;
      expect(inlineContentLength(block.inlineContent!), bodyLength - 6);
    });
  });

  group('#430 — main-tree DELETE_WORD selection delete unchanged', () {
    test('DELETE_WORD with a selection in the MAIN tree deletes the selection',
        () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('hello world'));
      final blockId = editor.selection.focus.blockId;
      withSelection(editor, span(blockId, 0, blockId, 6));
      editor.dispatch(const DeleteWordAction('backward'));
      expect(_bodyTextOf(editor.document, blockId), 'world');
      expect(editor.selection.anchor, editor.selection.focus);
      expect(editor.selection.focus, pos(blockId, 0));
    });
  });
}
