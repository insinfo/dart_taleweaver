import 'package:taleweaver/taleweaver_core.dart';
import 'package:taleweaver/src/core/state/ops/comment_ops.dart';
import 'package:test/test.dart';

DigitalEditorController _withComment() {
  final controller = DigitalEditorController();
  controller.dispatch(const InsertTextAction('Texto revisado aqui'));
  final block = controller.editor.selection.focus.blockId;
  controller.dispatch(SetSelectionAction(Selection(
    anchor: Position(blockId: block, offset: 0),
    focus: Position(blockId: block, offset: 5),
  )));
  controller.dispatch(const AddCommentAction('c1', 'Ana', 'Original', 1000));
  controller
      .dispatch(const AddReplyAction('c1', 'r1', 'Bruno', 'Concordo', 2000));
  return controller;
}

void main() {
  group('comment edit ops', () {
    test('editComment replaces the body as one undoable step', () {
      final controller = _withComment();
      controller.dispatch(ApplyOperationAction(
          (state) => editComment(state, const CommentId('c1'), 'Revisado')));
      expect(getComments(controller.editor.state).single.body, 'Revisado');
      controller.dispatch(const UndoAction());
      expect(getComments(controller.editor.state).single.body, 'Original');
    });

    test('editComment is an identity no-op for an unknown or same body', () {
      final controller = _withComment();
      final state = controller.editor.state;
      expect(
          identical(
              editComment(state, const CommentId('nope'), 'x').state, state),
          isTrue);
      expect(
          identical(editComment(state, const CommentId('c1'), 'Original').state,
              state),
          isTrue);
    });

    test('editReply and deleteReply change only the targeted reply', () {
      final controller = _withComment();
      controller.dispatch(ApplyOperationAction((state) =>
          editReply(state, const CommentId('c1'), 'r1', 'Discordo')));
      var comment = getComments(controller.editor.state).single;
      expect(comment.replies.single.body, 'Discordo');
      expect(comment.body, 'Original');

      controller.dispatch(ApplyOperationAction(
          (state) => deleteReply(state, const CommentId('c1'), 'r1')));
      comment = getComments(controller.editor.state).single;
      expect(comment.replies, isEmpty);
      expect(comment.range.orphaned, isFalse);

      controller.dispatch(const UndoAction());
      expect(getComments(controller.editor.state).single.replies.single.body,
          'Discordo');
    });
  });

  group('runtime track changes', () {
    test('withSuggestingAuthor keeps every other config field', () {
      int now() => 42;
      final base = EditorConfig(containerWidth: 640, now: now);
      final on = base.withSuggestingAuthor('Ana');
      expect(on.suggestingAuthor, 'Ana');
      expect(on.containerWidth, 640);
      expect(on.now, same(now));
      expect(on.withSuggestingAuthor(null).suggestingAuthor, isNull);
    });

    test('switching the controller config records later edits as suggestions',
        () {
      final controller = DigitalEditorController();
      controller.dispatch(const InsertTextAction('a'));
      expect(getSuggestions(controller.editor.state), isEmpty);

      controller.config = controller.config.withSuggestingAuthor('Revisora');
      controller.dispatch(const InsertTextAction('b'));
      final suggestions = getSuggestions(controller.editor.state);
      expect(suggestions, hasLength(1));
      expect(suggestions.single.kind, 'insertion');
      expect(suggestions.single.author, 'Revisora');

      controller.config = controller.config.withSuggestingAuthor(null);
      controller.dispatch(const InsertTextAction('c'));
      expect(getSuggestions(controller.editor.state), hasLength(1));
    });
  });
}
