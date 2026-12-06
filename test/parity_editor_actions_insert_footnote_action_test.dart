// Port of `editor/actions/insert-footnote-action.test.ts` (INSERT_FOOTNOTE).
//
// Divergence: no implicit final section — the body root is the document root.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/footnotes/collect_anchors.dart';
import 'package:taleweaver/src/core/footnotes/numbering.dart';
import 'package:taleweaver/src/core/footnotes/types.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

String _joinText(List<InlineItem>? items) => (items ?? const <InlineItem>[])
    .whereType<TextItem>()
    .map((t) => t.text)
    .join();

BlockId _bodyParaId(Editor e) =>
    getBlock(e.document, bodyRootOf(e.document))!.firstChildId!;

List<BlockId> _anchorsOf(Editor e, BlockId blockId) => [
      for (final it in getBlock(e.document, blockId)?.inlineContent?.items ??
          const <InlineItem>[])
        if (it is EmbedItem &&
            it.embedType == footnoteAnchorEmbedType &&
            it.properties['contentBlockId'] is String)
          BlockId(it.properties['contentBlockId'] as String)
    ];

const _continuous =
    FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal');

void main() {
  group('handleInsertFootnote — INSERT_FOOTNOTE', () {
    test(
        'replaces a non-collapsed selection (deletes it) before inserting the anchor, as one undo step',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abcdef'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(span(paraId, 2, paraId, 4)));
      initial.dispatch(const InsertFootnoteAction());
      expect(getTextOf(initial.document, paraId), 'abef');
      expect(_anchorsOf(initial, paraId).length, 1);
      initial.dispatch(const UndoAction());
      expect(getTextOf(initial.document, paraId), 'abcdef');
      expect(_anchorsOf(initial, paraId).length, 0);
    });

    test(
        'splices a footnote-anchor at the caret, creates the body, and carets into the body paragraph',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 1)));
      final before = initial.snapshot();
      initial.dispatch(const InsertFootnoteAction());
      expect(identical(initial.document, before.document), isFalse);
      final anchors = _anchorsOf(initial, paraId);
      expect(anchors.length, 1);
      final bodyRootId = anchors[0];
      final bodyRoot = getEmbedContent(initial.document, bodyRootId);
      expect(bodyRoot, isNotNull);
      expect(bodyRoot!.type, 'footnote-body');
      expect(bodyRoot.parentId, isNull);
      expect(bodyRoot.inlineContent, isNull);
      final firstParagraphId = bodyRoot.firstChildId;
      expect(firstParagraphId, isNotNull);
      final bodyPara = resolveBlock(initial.document, firstParagraphId!)!.block;
      expect(bodyPara.type, 'paragraph');
      expect(bodyPara.parentId, bodyRootId);
      expect(initial.selection.anchor.blockId, firstParagraphId);
      expect(initial.selection.anchor.offset, 0);
      expect(initial.selection.focus.blockId, firstParagraphId);
      expect(initial.selection.focus.offset, 0);
    });

    test(
        'typing a character after INSERT_FOOTNOTE lands in the footnote body (routes via resolveBlock)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('x'));
      initial.dispatch(const InsertFootnoteAction());
      final firstParagraphId = initial.selection.focus.blockId;
      initial.dispatch(const InsertTextAction('Hi'));
      final bodyPara = resolveBlock(initial.document, firstParagraphId)!.block;
      expect(_joinText(bodyPara.inlineContent?.items), 'Hi');
      expect(initial.selection.focus.blockId, firstParagraphId);
      expect(initial.selection.focus.offset, 2);
    });

    test('one undo reverts BOTH the anchor and the body (one history entry)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(const InsertFootnoteAction());
      final anchors = _anchorsOf(initial, paraId);
      expect(anchors.length, 1);
      final bodyRootId = anchors[0];
      expect(getEmbedContent(initial.document, bodyRootId), isNotNull);
      initial.dispatch(const UndoAction());
      expect(_anchorsOf(initial, paraId).length, 0);
      expect(getEmbedContent(initial.document, bodyRootId), isNull);
      expect(
          _joinText(getBlock(initial.document, paraId)!.inlineContent!.items),
          'abc');
    });

    test(
        'a SECOND INSERT_FOOTNOTE adds a 2nd anchor; markers renumber 1,2 (computeFootnoteNumbers)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertFootnoteAction());
      initial.dispatch(SetSelectionAction(caret(paraId, 0)));
      initial.dispatch(const InsertFootnoteAction());
      final anchors = _anchorsOf(initial, paraId);
      expect(anchors.length, 2);
      final ordered = collectFootnoteAnchors(initial.document);
      expect(ordered.length, 2);
      final numbers = footnoteNumbers(ordered, _continuous);
      expect(numbers[ordered[0].contentBlockId]!.formatted, '1');
      expect(numbers[ordered[1].contentBlockId]!.formatted, '2');
      expect(numbers[anchors[0]]!.value, 1);
      expect(numbers[anchors[1]]!.value, 2);
    });

    test(
        'a SECOND INSERT_FOOTNOTE with the caret JUST AFTER the first marker inserts cleanly (no crash); markers renumber 1,2',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertFootnoteAction());
      initial.dispatch(SetSelectionAction(caret(paraId, 4)));
      initial.dispatch(const InsertFootnoteAction());
      expect(_anchorsOf(initial, paraId).length, 2);
      final items = getBlock(initial.document, paraId)!.inlineContent!.items;
      expect(
          items
              .where((it) =>
                  it is EmbedItem && it.embedType == footnoteAnchorEmbedType)
              .length,
          2);
      final ordered = collectFootnoteAnchors(initial.document);
      expect(ordered.length, 2);
      final numbers = footnoteNumbers(ordered, _continuous);
      expect(numbers[ordered[0].contentBlockId]!.formatted, '1');
      expect(numbers[ordered[1].contentBlockId]!.formatted, '2');
    });

    test(
        'refuses a nested footnote: with the caret already in a footnote body, INSERT_FOOTNOTE returns the editor unchanged',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      initial.dispatch(const InsertFootnoteAction());
      final before = initial.snapshot();
      initial.dispatch(const InsertFootnoteAction());
      expect(identical(initial.document, before.document), isTrue);
      expect(_anchorsOf(initial, _bodyParaId(initial)).length, 1);
    });

    test(
        'refuses a footnote with the caret in a header body (cross-context guard)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      final before = initial.snapshot();
      initial.dispatch(const InsertFootnoteAction());
      expect(identical(initial.document, before.document), isTrue);
      expect(collectFootnoteAnchors(initial.document).length, 0);
    });

    test(
        'DELETE_BACKWARD over the anchor removes BOTH the anchor and the body (FN-1 cascade through the editor)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertFootnoteAction());
      final anchors = _anchorsOf(initial, paraId);
      expect(anchors.length, 1);
      final bodyRootId = anchors[0];
      expect(getEmbedContent(initial.document, bodyRootId), isNotNull);
      initial.dispatch(SetSelectionAction(caret(paraId, 4)));
      initial.dispatch(const DeleteBackwardAction());
      expect(_anchorsOf(initial, paraId).length, 0);
      expect(getEmbedContent(initial.document, bodyRootId), isNull);
      expect(
          _joinText(getBlock(initial.document, paraId)!.inlineContent!.items),
          'abc');
    });
  });

  group(
      'nav + selection across an inline-block footnote marker (Bug-A siblings)',
      () {
    (Editor, BlockId) markerFixture(int caretOffset) {
      final initial = newEditor();
      initial.dispatch(const InsertTextAction('abc'));
      final paraId = _bodyParaId(initial);
      initial.dispatch(SetSelectionAction(caret(paraId, 3)));
      initial.dispatch(const InsertFootnoteAction());
      expect(_anchorsOf(initial, paraId).length, 1);
      initial.dispatch(SetSelectionAction(caret(paraId, caretOffset)));
      expect(initial.selection.focus.blockId, paraId);
      expect(initial.selection.focus.offset, caretOffset);
      return (initial, paraId);
    }

    test(
        'MOVE_WORD forward stops at the marker boundary (offset 3), then steps the embed to 4; never crashes/skips',
        () {
      final (editor, paraId) = markerFixture(0);
      editor.dispatch(const MoveWordAction('forward'));
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 3);
      editor.dispatch(const MoveWordAction('forward'));
      expect(editor.selection.focus.offset, 4);
    });

    test(
        'MOVE_WORD backward from offset 4 (after marker) retreats over the 1-unit embed to offset 3',
        () {
      final (editor, paraId) = markerFixture(4);
      editor.dispatch(const MoveWordAction('backward'));
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 3);
    });

    test(
        'DELETE_BACKWARD from offset 4 (after marker) deletes the marker + cascades the body',
        () {
      final (editor, paraId) = markerFixture(4);
      final anchors = _anchorsOf(editor, paraId);
      expect(anchors.length, 1);
      final bodyRootId = anchors[0];
      expect(getEmbedContent(editor.document, bodyRootId), isNotNull);
      editor.dispatch(const DeleteBackwardAction());
      expect(_anchorsOf(editor, paraId).length, 0);
      expect(getEmbedContent(editor.document, bodyRootId), isNull);
      expect(_joinText(getBlock(editor.document, paraId)!.inlineContent!.items),
          'abc');
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 3);
    });
  });
}
