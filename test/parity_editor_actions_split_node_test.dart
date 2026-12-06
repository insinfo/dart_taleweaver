// Parity port of packages/core/src/editor/actions/split-node.test.ts.
//
// Divergence: no implicit final section — after SECTION_BREAK the head is
// found as the leaf just before the caret paragraph in document order.
library;

import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

Editor _typeString(Editor editor, String t) => typeChars(editor, t);

BlockId _firstBlockId(Editor e) => firstChildId(e.document)!;

void main() {
  group('SPLIT_NODE — follow-on block type (Enter at end of heading)', () {
    test(
        'Enter at the END of a heading creates a paragraph; the heading keeps '
        'its type + level', () {
      final editor = createEditor(makeConfig());
      final headingId = _firstBlockId(editor);
      editor.dispatch(const SetHeadingLevelAction(1));
      _typeString(editor, 'Title');
      expect(getBlock(editor.document, headingId)?.type, 'heading');
      editor.dispatch(const SplitNodeAction());
      final created = getBlock(editor.document, headingId)!;
      expect(created.type, 'paragraph');
      expect(created.attrs, isEmpty);
      final headId = created.prevSiblingId;
      expect(headId, isNotNull);
      final head = getBlock(editor.document, headId!)!;
      expect(head.type, 'heading');
      expect(head.attrs, {'level': 1});
      expect(editor.selection.focus, createPosition(headingId, 0));
    });

    test('Enter in the MIDDLE of a heading keeps BOTH halves as heading', () {
      final editor = createEditor(makeConfig());
      final headingId = _firstBlockId(editor);
      editor.dispatch(const SetHeadingLevelAction(2));
      _typeString(editor, 'Title');
      editor.dispatch(SetSelectionAction(caret(headingId, 2)));
      editor.dispatch(const SplitNodeAction());
      final tail = getBlock(editor.document, headingId)!;
      expect(tail.type, 'heading');
      expect(tail.attrs, {'level': 2});
      final head = getBlock(editor.document, tail.prevSiblingId!)!;
      expect(head.type, 'heading');
      expect(head.attrs, {'level': 2});
    });

    test('Enter at the END of a paragraph creates a paragraph', () {
      final editor = createEditor(makeConfig());
      final paragraphId = _firstBlockId(editor);
      _typeString(editor, 'hello');
      editor.dispatch(const SplitNodeAction());
      final tail = getBlock(editor.document, paragraphId)!;
      expect(tail.type, 'paragraph');
      expect(tail.prevSiblingId, isNotNull);
      expect(getBlock(editor.document, tail.prevSiblingId!)?.type, 'paragraph');
    });
  });

  group("SPLIT_NODE — the head's ¶ character props", () {
    test('Enter mid bold text: the new head carries the inclusive props', () {
      final editor = createEditor(makeConfig());
      final pId = _firstBlockId(editor);
      editor.dispatch(const ToggleStyleAction('bold'));
      _typeString(editor, 'abcd');
      editor.dispatch(SetSelectionAction(caret(pId, 2)));
      editor.dispatch(const SplitNodeAction());
      final headId = getBlock(editor.document, pId)!.prevSiblingId;
      expect(headId, isNotNull);
      expect(getBlock(editor.document, headId!)?.markAttrs, {'bold': true});
    });
  });

  group("splits made by other actions write the head's ¶ character props", () {
    (Editor, BlockId) boldAbcd() {
      final editor = createEditor(makeConfig());
      final pId = _firstBlockId(editor);
      editor.dispatch(const ToggleStyleAction('bold'));
      _typeString(editor, 'abcd');
      editor.dispatch(SetSelectionAction(caret(pId, 2)));
      return (editor, pId);
    }

    test('SECTION_BREAK mid bold text', () {
      final (editor, pId) = boldAbcd();
      editor.dispatch(const SectionBreakAction());
      final leaves = [
        for (final b in iterateLeafBlocksInDocumentOrder(editor.document))
          if (b.inlineContent != null) b.id,
      ];
      final at = leaves.indexOf(editor.selection.focus.blockId);
      expect(at, greaterThan(0));
      final headId = leaves[at - 1];
      expect(headId, isNot(pId));
      expect(getBlock(editor.document, headId)?.markAttrs, {'bold': true});
    });

    test('INSERT_TABLE mid bold text', () {
      final (editor, pId) = boldAbcd();
      editor.dispatch(const InsertTableAction(1, 1));
      final tableId = getBlock(editor.document, pId)!.prevSiblingId!;
      final headId = getBlock(editor.document, tableId)!.prevSiblingId!;
      expect(getBlock(editor.document, headId)?.markAttrs, {'bold': true});
    });
  });
}
