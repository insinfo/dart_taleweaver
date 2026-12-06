// Port of `editor/actions/insert-horizontal-line.test.ts`,
// `insert-image.test.ts` and `insert-table-of-contents.test.ts` (the three
// "atomic block + trailing paragraph" inserts).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

void main() {
  group('handleInsertHorizontalLine — INSERT_HORIZONTAL_LINE (#L11.1)', () {
    test('inserts a horizontal-line + trailing paragraph after the caret block',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('above'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertHorizontalLineAction());
      final hrId = getBlock(editor.document, paraId)!.nextSiblingId;
      expect(hrId, isNotNull);
      final hr = getBlock(editor.document, hrId!)!;
      expect(hr.type, 'horizontal-line');
      final trailingId = hr.nextSiblingId;
      expect(trailingId, isNotNull);
      expect(getBlock(editor.document, trailingId!)!.type, 'paragraph');
      final first = getBlock(editor.document, paraId)!.inlineContent!.items[0];
      expect((first as TextItem).text, 'above');
    });

    test('places the caret at the start of the new trailing paragraph', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('x'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertHorizontalLineAction());
      final hrId = getBlock(editor.document, paraId)!.nextSiblingId!;
      final trailingId = getBlock(editor.document, hrId)!.nextSiblingId;
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test(
        'splices the rule + paragraph BETWEEN the focus block and its existing next sibling',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('a'));
      final para2 = firstChildId(editor.document)!;
      editor.dispatch(const SplitNodeAction());
      final para1 = getBlock(editor.document, para2)!.prevSiblingId;
      expect(para1, isNotNull);
      editor.dispatch(SetSelectionAction(caret(para1!, 1)));
      editor.dispatch(const InsertHorizontalLineAction());
      final hrId = getBlock(editor.document, para1)!.nextSiblingId!;
      expect(getBlock(editor.document, hrId)!.type, 'horizontal-line');
      final trailingId = getBlock(editor.document, hrId)!.nextSiblingId!;
      expect(getBlock(editor.document, trailingId)!.type, 'paragraph');
      expect(getBlock(editor.document, trailingId)!.nextSiblingId, para2);
      expect(editor.selection.focus.blockId, trailingId);
    });

    test('is a no-op when the caret is in a header body (not the main tree)',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertHeaderAction());
      expect(getBlock(editor.document, editor.selection.focus.blockId), isNull);
      final before = editor.snapshot();
      editor.dispatch(const InsertHorizontalLineAction());
      expect(identical(editor.document, before.document), isTrue);
    });

    test('undo removes the rule and the trailing paragraph', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('y'));
      final paraId = firstChildId(editor.document)!;
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
      editor.dispatch(const InsertHorizontalLineAction());
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNotNull);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
    });
  });

  group('handleInsertImage — INSERT_IMAGE (#P11.2)', () {
    test(
        'inserts an image (with src + dimensions) + trailing paragraph after the caret block',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('above'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(
          const InsertImageAction('https://x/i.png', width: 120, height: 80));
      final imgId = getBlock(editor.document, paraId)!.nextSiblingId;
      expect(imgId, isNotNull);
      final img = getBlock(editor.document, imgId!)!;
      expect(img.type, 'image');
      expect(img.attrs['src'], 'https://x/i.png');
      expect(img.attrs['width'], 120);
      expect(img.attrs['height'], 80);
      expect(getBlock(editor.document, img.nextSiblingId!)!.type, 'paragraph');
    });

    test(
        'omits width/height attrs when not provided (so the image sizes intrinsically)',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('x'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertImageAction('a.png'));
      final img = getBlock(
          editor.document, getBlock(editor.document, paraId)!.nextSiblingId!)!;
      expect(img.attrs['src'], 'a.png');
      expect(img.attrs.containsKey('width'), isFalse);
      expect(img.attrs.containsKey('height'), isFalse);
    });

    test('places the caret at the start of the new trailing paragraph', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('x'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertImageAction('a.png'));
      final imgId = getBlock(editor.document, paraId)!.nextSiblingId!;
      final trailingId = getBlock(editor.document, imgId)!.nextSiblingId;
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test('is a no-op when the caret is in a header body (not the main tree)',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertHeaderAction());
      expect(getBlock(editor.document, editor.selection.focus.blockId), isNull);
      final before = editor.snapshot();
      editor.dispatch(const InsertImageAction('a.png'));
      expect(identical(editor.document, before.document), isTrue);
    });

    test(
        'splices the image + paragraph BETWEEN the focus block and its existing next sibling',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('a'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('b'));
      final para1Id = firstChildId(editor.document)!;
      final para2Id = getBlock(editor.document, para1Id)!.nextSiblingId;
      expect(para2Id, isNotNull);
      editor.dispatch(SetSelectionAction(caret(para1Id, 1)));
      editor.dispatch(const InsertImageAction('a.png'));
      final img = getBlock(
          editor.document, getBlock(editor.document, para1Id)!.nextSiblingId!)!;
      expect(img.type, 'image');
      final trailingId = img.nextSiblingId!;
      final trailing = getBlock(editor.document, trailingId)!;
      expect(trailing.type, 'paragraph');
      expect(trailing.nextSiblingId, para2Id);
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
    });

    test('undo removes the image and the trailing paragraph', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('y'));
      final paraId = firstChildId(editor.document)!;
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
      editor.dispatch(const InsertImageAction('a.png'));
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNotNull);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
    });
  });

  group('handleInsertTableOfContents — INSERT_TABLE_OF_CONTENTS (TOC 1.3)', () {
    test(
        'inserts a table-of-contents + trailing paragraph after the caret block, caret collapsed in the paragraph',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('above'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertTableOfContentsAction());
      final tocId = getBlock(editor.document, paraId)!.nextSiblingId;
      expect(tocId, isNotNull);
      final toc = getBlock(editor.document, tocId!)!;
      expect(toc.type, 'table-of-contents');
      final trailingId = toc.nextSiblingId;
      expect(trailingId, isNotNull);
      expect(getBlock(editor.document, trailingId!)!.type, 'paragraph');
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
      expect(editor.selection.anchor, editor.selection.focus);
      final first = getBlock(editor.document, paraId)!.inlineContent!.items[0];
      expect((first as TextItem).text, 'above');
    });

    test('propagates DEFAULT_TOC_ATTRS onto the inserted TOC block', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('x'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertTableOfContentsAction());
      final tocId = getBlock(editor.document, paraId)!.nextSiblingId!;
      expect(getBlock(editor.document, tocId)!.attrs, {
        'levels': [1, 2, 3, 4, 5, 6],
        'leader': 'dot',
        'showPageNumbers': true,
        'indentStep': 18,
      });
    });

    test('undo removes BOTH the TOC and the trailing paragraph in one step',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('y'));
      final paraId = firstChildId(editor.document)!;
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
      editor.dispatch(const InsertTableOfContentsAction());
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNotNull);
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, paraId)!.nextSiblingId, isNull);
    });

    test(
        'Backspace at the start of the trailing paragraph deletes the TOC as a unit',
        () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('above'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertTableOfContentsAction());
      final BlockId tocId = getBlock(editor.document, paraId)!.nextSiblingId!;
      final BlockId trailingId =
          getBlock(editor.document, tocId)!.nextSiblingId!;
      expect(getBlock(editor.document, tocId)!.type, 'table-of-contents');
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, tocId), isNull);
      expect(getBlock(editor.document, paraId)!.nextSiblingId, trailingId);
      expect(getBlock(editor.document, trailingId)!.prevSiblingId, paraId);
      expect(editor.selection.focus.blockId, trailingId);
      expect(editor.selection.focus.offset, 0);
    });
  });
}
