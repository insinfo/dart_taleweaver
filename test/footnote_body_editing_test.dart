// Editing inside a foot/endnote body (the in-place note surfaces of the Word
// shell): typing, Enter, multi-line paste, undo and the anchor cascade.
library;

import 'package:test/test.dart';
import 'package:taleweaver/taleweaver_core.dart';

List<String> _bodyLines(State state, BlockId root) {
  final out = <String>[];
  var id = getEmbedContent(state, root)?.firstChildId;
  while (id != null) {
    final block = getEmbedContent(state, id)!;
    out.add(block.inlineContent?.items
            .whereType<TextItem>()
            .map((t) => t.text)
            .join() ??
        '');
    id = block.nextSiblingId;
  }
  return out;
}

BlockId _onlyNote(Editor editor) {
  final anchors = collectNoteAnchors(editor.document);
  expect(anchors, hasLength(1));
  return anchors.single.contentBlockId;
}

Editor _withNote({bool endnote = false}) {
  final editor = createEditor(EditorConfig(
      componentRegistry: createDefaultComponentRegistry(),
      containerWidth: 200));
  editor.dispatch(const InsertTextAction('abc'));
  editor.dispatch(
      endnote ? const InsertEndnoteAction() : const InsertFootnoteAction());
  return editor;
}

void main() {
  test('inserting a note puts the caret in its body; typing stays there', () {
    final editor = _withNote();
    final note = _onlyNote(editor);
    expect(getEmbedContent(editor.document, editor.selection.focus.blockId),
        isNotNull);
    editor.dispatch(const InsertTextAction('nota'));
    editor.dispatch(const SplitNodeAction());
    editor.dispatch(const InsertTextAction('linha 2'));
    expect(_bodyLines(editor.document, note), ['nota', 'linha 2']);
    final main = iterateLeafBlocksInDocumentOrder(editor.document).first;
    expect(main.inlineContent!.items.whereType<TextItem>().single.text, 'abc');
  });

  test('multi-line plain paste splits paragraphs inside a note body', () {
    final editor = _withNote();
    final note = _onlyNote(editor);
    editor.dispatch(const InsertTextAction('x'));
    editor.dispatch(const PasteTextAction('um\ndois\n\ntres'));
    expect(_bodyLines(editor.document, note), ['xum', 'dois', '', 'tres']);
    final focus = editor.selection.focus;
    expect(_bodyLines(editor.document, note).last, 'tres');
    expect(focus.offset, 4);
    editor.dispatch(const UndoAction());
    expect(_bodyLines(editor.document, note), ['x']);
  });

  test('multi-line plain paste splits paragraphs inside a header', () {
    final editor = createEditor(EditorConfig(
        componentRegistry: createDefaultComponentRegistry(),
        containerWidth: 200));
    editor.dispatch(const InsertTextAction('corpo'));
    editor.dispatch(const EditHeaderFooterAction('header'));
    final root =
        templateRootOf(editor.document, editor.selection.focus.blockId)!;
    editor.dispatch(const PasteTextAction('a\nb'));
    final lines = <String>[];
    var id = getTemplateContent(editor.document, root.id)!.firstChildId;
    while (id != null) {
      final block = getTemplateContent(editor.document, id)!;
      lines.add(block.inlineContent?.items
              .whereType<TextItem>()
              .map((t) => t.text)
              .join() ??
          '');
      id = block.nextSiblingId;
    }
    expect(lines, ['a', 'b']);
  });

  test('deleting the reference deletes the note; undo restores both', () {
    final editor = _withNote(endnote: true);
    final note = _onlyNote(editor);
    editor.dispatch(const InsertTextAction('texto'));
    final host = iterateLeafBlocksInDocumentOrder(editor.document).first;
    final after = Position(blockId: host.id, offset: 4);
    editor.dispatch(SetSelectionAction(Selection(anchor: after, focus: after)));
    editor.dispatch(const DeleteBackwardAction());
    expect(collectNoteAnchors(editor.document), isEmpty);
    expect(getEmbedContent(editor.document, note), isNull);
    editor.dispatch(const UndoAction());
    expect(_onlyNote(editor), note);
    expect(_bodyLines(editor.document, note), ['texto']);
  });
}
