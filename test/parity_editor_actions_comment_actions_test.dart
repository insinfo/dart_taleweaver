/// Parity port of `packages/core/src/editor/actions/comment-actions.test.ts`.
///
/// Already covered in `editor_state_test.dart`: "adding a comment keeps the
/// selected text and direction outside markers" (the SAME-BLOCK backward
/// case), not repeated here.
library;

import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

const _cid = 'c1';

BlockId _bodyParaId(Editor e) {
  final id = firstChildId(e.document);
  if (id == null) throw StateError('document root has no first child');
  return id;
}

int _markerCount(Editor e, BlockId blockId, String id) {
  var n = 0;
  for (final it in getBlock(e.document, blockId)?.inlineContent?.items ??
      const <InlineItem>[]) {
    if (it is! EmbedItem) continue;
    if (it.embedType != commentStartEmbedType &&
        it.embedType != commentEndEmbedType) {
      continue;
    }
    if (it.properties['commentId'] == id) n += 1;
  }
  return n;
}

({Editor editor, BlockId paraId}) _withText(String t) {
  final initial = createEditor(config);
  initial.dispatch(InsertTextAction(t));
  return (editor: initial, paraId: _bodyParaId(initial));
}

Editor _selectRange(Editor e, BlockId paraId, int a, int f) {
  e.dispatch(SetSelectionAction(span(paraId, a, paraId, f)));
  return e;
}

AddCommentAction _addComment(String id) =>
    AddCommentAction(id, 'alice', 'needs work', 1000);

int _paraLen(Editor e, BlockId id) =>
    (getBlock(e.document, id)?.inlineContent?.items ?? const <InlineItem>[])
        .fold(0, (n, it) => n + (it is TextItem ? it.text.length : 1));

Editor _withComment() {
  final (:editor, :paraId) = _withText('abcdef');
  return _selectRange(editor, paraId, 1, 4)..dispatch(_addComment(_cid));
}

void main() {
  group('handleAddComment — ADD_COMMENT', () {
    test(
        'adds a comment over an expanded main-body range; record live, '
        'markers present', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      final before = placed.snapshot();
      placed.dispatch(_addComment(_cid));

      expect(identical(placed.document, before.document), isFalse);
      final comments = getComments(placed.document);
      expect(comments, hasLength(1));
      expect(comments[0].id.value, _cid);
      expect(comments[0].resolved, isFalse);
      expect(comments[0].range.orphaned, isFalse);
      expect(_markerCount(placed, paraId, _cid), 2);
    });

    test(
        'no-ops on a COLLAPSED selection (returns the same editor reference; '
        'no comment)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 2, 2);
      final before = placed.snapshot();
      placed.dispatch(_addComment(_cid));

      expect(identical(placed.document, before.document), isTrue);
      expect(identical(placed.selection, before.selection), isTrue);
      expect(getComments(placed.document), isEmpty);
    });

    test(
        'no-ops when the selection is NOT in the main body (caret in a '
        'footnote body)', () {
      final (:editor, paraId: _) = _withText('abc');
      editor.dispatch(const InsertFootnoteAction());
      final fnPara = editor.selection.focus.blockId;
      editor.dispatch(const InsertTextAction('note'));
      editor.dispatch(SetSelectionAction(span(fnPara, 0, fnPara, 4)));
      final before = editor.snapshot();
      editor.dispatch(_addComment(_cid));

      expect(identical(editor.document, before.document), isTrue);
      expect(identical(editor.selection, before.selection), isTrue);
      expect(getComments(editor.document), isEmpty);
    });

    test(
        'preserves the visible selection across the +2 markers — SAME-BLOCK, '
        'forward', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      placed.dispatch(_addComment(_cid));
      expect(placed.selection.anchor, createPosition(paraId, 2));
      expect(placed.selection.focus, createPosition(paraId, 5));
    });

    test('preserves the visible selection across the +2 markers — CROSS-BLOCK',
        () {
      final initial = createEditor(config);
      initial.dispatch(const InsertTextAction('abc'));
      initial.dispatch(const SplitNodeAction());
      final firstId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('def'));
      final secondId = initial.selection.focus.blockId;
      expect(secondId, isNot(firstId));

      initial.dispatch(SetSelectionAction(span(firstId, 1, secondId, 2)));
      initial.dispatch(_addComment(_cid));

      expect(initial.selection.anchor, createPosition(firstId, 2));
      expect(initial.selection.focus, createPosition(secondId, 2));
      expect(_markerCount(initial, firstId, _cid), 1);
      expect(_markerCount(initial, secondId, _cid), 1);
    });

    test('no-ops on a cross-context selection (body ↔ footnote-body span)', () {
      final (:editor, paraId: _) = _withText('abc');
      editor.dispatch(const InsertFootnoteAction());
      final bodyId = _bodyParaId(editor);
      final fnPara = editor.selection.focus.blockId;
      // Divergence: no EDITOR_INTERNAL backdoor — a hand-built editor whose
      // selection straddles the two contexts (bypassing SET_SELECTION) plays
      // the same role.
      final crossEditor = createEditor(config,
          document: editor.document, selection: span(bodyId, 0, fnPara, 0));
      final before = crossEditor.snapshot();
      crossEditor.dispatch(_addComment(_cid));

      expect(identical(crossEditor.document, before.document), isTrue);
      expect(getComments(crossEditor.document), isEmpty);
    });

    test('UNDO of ADD_COMMENT removes BOTH markers AND the record', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      placed.dispatch(_addComment(_cid));
      expect(getComments(placed.document), hasLength(1));
      expect(_markerCount(placed, paraId, _cid), 2);

      placed.dispatch(const UndoAction());
      expect(getComments(placed.document), isEmpty);
      expect(_markerCount(placed, paraId, _cid), 0);
    });

    test(
        "does not swallow a later text edit into the comment's undo unit "
        '(own undo entry)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      placed.dispatch(_addComment(_cid));
      final atEnd = _selectRange(placed, paraId, 8, 8);
      atEnd.dispatch(const InsertTextAction('Z'));
      expect(getComments(atEnd.document), hasLength(1));

      atEnd.dispatch(const UndoAction());
      expect(getComments(atEnd.document), hasLength(1));
      atEnd.dispatch(const UndoAction());
      expect(getComments(atEnd.document), isEmpty);
    });
  });

  group('handleResolveComment / handleReopenComment', () {
    test('RESOLVE flips resolved → true; REOPEN flips it back; both undoable',
        () {
      final added = _withComment();
      expect(getComments(added.document)[0].resolved, isFalse);

      added.dispatch(const ResolveCommentAction(_cid));
      expect(getComments(added.document)[0].resolved, isTrue);

      added.dispatch(const ReopenCommentAction(_cid));
      expect(getComments(added.document)[0].resolved, isFalse);

      added.dispatch(const UndoAction());
      expect(getComments(added.document)[0].resolved, isTrue);
      added.dispatch(const UndoAction());
      expect(getComments(added.document)[0].resolved, isFalse);
    });

    test(
        'RESOLVE on an already-resolved comment is an identity no-op (same '
        'state ref)', () {
      final added = _withComment();
      added.dispatch(const ResolveCommentAction(_cid));
      final before = added.snapshot();
      added.dispatch(const ResolveCommentAction(_cid));
      expect(identical(added.document, before.document), isTrue);
    });

    test('RESOLVE on an absent comment is an identity no-op (same editor ref)',
        () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      final before = placed.snapshot();
      placed.dispatch(const ResolveCommentAction('nope'));
      expect(identical(placed.document, before.document), isTrue);
      expect(identical(placed.selection, before.selection), isTrue);
    });

    test(
        'REOPEN on an already-open comment is an identity no-op (same state '
        'ref)', () {
      final added = _withComment();
      final before = added.snapshot();
      added.dispatch(const ReopenCommentAction(_cid));
      expect(identical(added.document, before.document), isTrue);
    });
  });

  group('handleDeleteComment — DELETE_COMMENT', () {
    test(
        'removes the comment (record + markers) and is undoable (redo '
        're-adds)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      placed.dispatch(_addComment(_cid));
      expect(getComments(placed.document), hasLength(1));
      expect(_markerCount(placed, paraId, _cid), 2);

      placed.dispatch(const DeleteCommentAction(_cid));
      expect(getComments(placed.document), isEmpty);
      expect(_markerCount(placed, paraId, _cid), 0);

      placed.dispatch(const UndoAction());
      expect(getComments(placed.document), hasLength(1));
      expect(_markerCount(placed, paraId, _cid), 2);

      placed.dispatch(const RedoAction());
      expect(getComments(placed.document), isEmpty);
    });

    test('no-ops when the id is absent (same editor reference)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      final before = placed.snapshot();
      placed.dispatch(const DeleteCommentAction('nope'));
      expect(identical(placed.document, before.document), isTrue);
      expect(identical(placed.selection, before.selection), isTrue);
    });

    test(
        'leaves a VALID selection when the caret sits in an UNRELATED block '
        '(sidebar-driven)', () {
      final initial = createEditor(config);
      initial.dispatch(const InsertTextAction('abc'));
      initial.dispatch(const SplitNodeAction());
      final firstId = _bodyParaId(initial);
      initial.dispatch(const InsertTextAction('defgh'));
      final secondId = initial.selection.focus.blockId;

      initial.dispatch(SetSelectionAction(span(firstId, 1, firstId, 3)));
      initial.dispatch(_addComment(_cid));

      initial.dispatch(SetSelectionAction(caret(secondId, 3)));
      initial.dispatch(const DeleteCommentAction(_cid));

      expect(getComments(initial.document), isEmpty);
      expect(initial.selection.focus, createPosition(secondId, 3));
      expect(initial.selection.focus.offset,
          lessThanOrEqualTo(_paraLen(initial, secondId)));
    });

    test(
        'remaps the caret through the stripped markers when it sits IN the '
        'marked block (M-1)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      placed.dispatch(_addComment(_cid));
      expect(_markerCount(placed, paraId, _cid), 2);

      placed.dispatch(SetSelectionAction(caret(paraId, 8)));
      placed.dispatch(const DeleteCommentAction(_cid));

      expect(getComments(placed.document), isEmpty);
      expect(_markerCount(placed, paraId, _cid), 0);
      final paraLen = _paraLen(placed, paraId);
      expect(paraLen, 6);
      expect(placed.selection.focus, createPosition(paraId, 6));
      expect(placed.selection.anchor, createPosition(paraId, 6));
    });
  });

  group('handleAddReply — ADD_REPLY', () {
    test("appends a reply to the record's replies", () {
      final placed = _withComment();
      expect(getComments(placed.document)[0].replies, isEmpty);

      placed.dispatch(const AddReplyAction(_cid, 'r1', 'bob', 'agreed', 2000));
      final replies = getComments(placed.document)[0].replies;
      expect(replies, hasLength(1));
      expect(replies[0].id, 'r1');
      expect(replies[0].author, 'bob');
      expect(replies[0].body, 'agreed');
      expect(replies[0].createdAt, 2000);
    });

    test('no-ops when the comment is absent (same editor reference)', () {
      final (:editor, :paraId) = _withText('abcdef');
      final placed = _selectRange(editor, paraId, 1, 4);
      final before = placed.snapshot();
      placed.dispatch(const AddReplyAction('nope', 'r1', 'bob', 'x', 2000));
      expect(identical(placed.document, before.document), isTrue);
      expect(identical(placed.selection, before.selection), isTrue);
    });

    test('is undoable — UNDO removes the reply, leaving the comment', () {
      final placed = _withComment();
      placed.dispatch(const AddReplyAction(_cid, 'r1', 'bob', 'agreed', 2000));
      expect(getComments(placed.document)[0].replies, hasLength(1));

      placed.dispatch(const UndoAction());
      final comments = getComments(placed.document);
      expect(comments, hasLength(1));
      expect(comments[0].replies, isEmpty);
    });
  });
}
