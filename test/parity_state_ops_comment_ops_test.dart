// Port of `packages/core/src/state/ops/comment-ops.test.ts`.
//
// Divergences: "output is frozen" checks the replies list is unmodifiable
// (Dart has no Object.freeze); the TS `history.beginEntry/commit(result)`
// pair is `beginCapture/commit` in the Dart History.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/comment_ops.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _cid = CommentId('c1');
const _p = BlockId('p');

State _oneBlock() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hello world')])),
    ]);

Span _worldSpan() => createSpan(createPosition(_p, 6), createPosition(_p, 11));

String _textOf(State s, String id) =>
    (getBlock(s, BlockId(id))?.inlineContent?.items ?? const [])
        .map((it) => it is TextItem ? it.text : '')
        .join();

String _pText(State s) => _textOf(s, 'p');

int _markerCount(State s, String blockId, CommentId cid) =>
    (getBlock(s, BlockId(blockId))?.inlineContent?.items ?? const [])
        .where((it) =>
            it is EmbedItem &&
            (it.embedType == commentStartEmbedType ||
                it.embedType == commentEndEmbedType) &&
            it.properties['commentId'] == cid.value)
        .length;

const _add = AddCommentInput(
    id: _cid, author: 'alice', body: 'look here', createdAt: 1000);

void main() {
  group('addComment — insert markers + write record in ONE tracked op', () {
    test(
        'appears in getComments with author/body/resolved=false + a live range',
        () {
      final s = addComment(_oneBlock(), _worldSpan(), _add).state;
      final comments = getComments(s);
      expect(comments, hasLength(1));
      final c = comments.single;
      expect(c.id, _cid);
      expect(c.author, 'alice');
      expect(c.body, 'look here');
      expect(c.resolved, isFalse);
      expect(c.replies, isEmpty);
      expect(c.range.orphaned, isFalse);
      expect(c.range.start, createPosition(_p, 6));
      expect(c.range.end, createPosition(_p, 12));
    });

    test(
        'markers are inserted into content (buildCommentRangeIndex sees the '
        'pair)', () {
      final s = addComment(_oneBlock(), _worldSpan(), _add).state;
      expect(buildCommentRangeIndex(s)[_cid]?.orphaned, isFalse);
      expect(_pText(s), 'hello world');
    });

    test('output is frozen', () {
      final s = addComment(_oneBlock(), _worldSpan(), _add).state;
      final comments = getComments(s);
      expect(() => (comments as List).add(comments.first), throwsA(anything));
      expect(
          () => comments.first.replies.add(const CommentReply(
              id: 'x', author: 'a', body: 'b', createdAt: 0)),
          throwsA(anything));
    });

    test(
        're-adding an EXISTING id is an identity no-op — no duplicate marker '
        'pair (M-2)', () {
      final s1 = addComment(_oneBlock(), _worldSpan(), _add).state;
      expect(getComments(s1), hasLength(1));
      expect(_markerCount(s1, 'p', _cid), 2);
      final r2 = addComment(s1, _worldSpan(), _add);
      expect(identical(r2.state, s1), isTrue);
      expect(r2.dirtyIds, isEmpty);
      expect(getComments(r2.state), hasLength(1));
      expect(_markerCount(r2.state, 'p', _cid), 2);
    });
  });

  group('resolveComment / reopenComment', () {
    test('resolveComment flips resolved=true; reopenComment flips it back', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = resolveComment(s, _cid).state;
      expect(getComments(s).single.resolved, isTrue);
      s = reopenComment(s, _cid).state;
      expect(getComments(s).single.resolved, isFalse);
    });

    test(
        'resolving an already-resolved comment is an identity no-op (same '
        'Document ref)', () {
      final s = resolveComment(
              addComment(_oneBlock(), _worldSpan(), _add).state, _cid)
          .state;
      final r = resolveComment(s, _cid);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('reopening an already-open comment is an identity no-op', () {
      final s = addComment(_oneBlock(), _worldSpan(), _add).state;
      expect(identical(reopenComment(s, _cid).state, s), isTrue);
    });

    test('resolving an absent comment is an identity no-op', () {
      final s = _oneBlock();
      expect(identical(resolveComment(s, const CommentId('nope')).state, s),
          isTrue);
    });
  });

  group('addReply', () {
    test('pushes a reply onto the thread', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = addReply(
              s,
              _cid,
              const AddReplyInput(
                  replyId: 'r1',
                  author: 'bob',
                  body: 'agreed',
                  createdAt: 2000))
          .state;
      final replies = getComments(s).single.replies;
      expect(replies.map((r) => r.toJson()), [
        {'id': 'r1', 'author': 'bob', 'body': 'agreed', 'createdAt': 2000}
      ]);
    });

    test('appends multiple replies in order', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = addReply(
              s,
              _cid,
              const AddReplyInput(
                  replyId: 'r1', author: 'bob', body: 'one', createdAt: 2000))
          .state;
      s = addReply(
              s,
              _cid,
              const AddReplyInput(
                  replyId: 'r2', author: 'cat', body: 'two', createdAt: 3000))
          .state;
      expect(getComments(s).single.replies.map((r) => r.id), ['r1', 'r2']);
    });

    test('replying to an absent comment is an identity no-op', () {
      final s = _oneBlock();
      final r = addReply(
          s,
          const CommentId('nope'),
          const AddReplyInput(
              replyId: 'r1', author: 'bob', body: 'x', createdAt: 2000));
      expect(identical(r.state, s), isTrue);
    });
  });

  group('deleteComment', () {
    test('removes the record AND both markers from content', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      expect(getComments(s), hasLength(1));
      s = deleteComment(s, _cid).state;
      expect(getComments(s), isEmpty);
      expect(buildCommentRangeIndex(s).containsKey(_cid), isFalse);
      expect(_pText(s), 'hello world');
    });

    test('deleting an absent comment is an identity no-op', () {
      final s = _oneBlock();
      expect(identical(deleteComment(s, const CommentId('nope')).state, s),
          isTrue);
    });

    test('strips a one-sided surviving marker (orphaned comment)', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = deleteRange(
              s, createSpan(createPosition(_p, 12), createPosition(_p, 13)))
          .state;
      final idx = buildCommentRangeIndex(s);
      expect(idx.containsKey(_cid), isTrue);
      expect(idx[_cid]!.orphaned, isTrue);
      s = deleteComment(s, _cid).state;
      expect(getComments(s), isEmpty);
      expect(buildCommentRangeIndex(s).containsKey(_cid), isFalse);
      expect(_pText(s), 'hello world');
    });

    test(
        'removes the record when both markers are already gone '
        '(orphaned-by-absence)', () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = deleteRange(
              s, createSpan(createPosition(_p, 6), createPosition(_p, 13)))
          .state;
      expect(buildCommentRangeIndex(s).containsKey(_cid), isFalse);
      expect(getComments(s), hasLength(1));
      expect(getComments(s).single.range.orphaned, isTrue);
      expect(_pText(s), 'hello ');

      final result = deleteComment(s, _cid);
      expect(identical(result.state, s), isFalse);
      expect(result.dirtyIds, isNotEmpty);
      s = result.state;
      expect(getComments(s), isEmpty);
      expect(_pText(s), 'hello ');
    });

    test(
        'orphaned-by-absence delete is UNDOABLE (tracked even with no markers)',
        () {
      var s = addComment(_oneBlock(), _worldSpan(), _add).state;
      s = deleteRange(
              s, createSpan(createPosition(_p, 6), createPosition(_p, 13)))
          .state;
      expect(getComments(s), hasLength(1));

      final history = createHistory(s);
      history.beginCapture();
      final del = deleteComment(s, _cid);
      history.commit();
      expect(getComments(del.state), isEmpty);
      expect(history.canUndo, isTrue);
      expect(history.undo(), isNotNull);
      expect(getComments(freshState(del.state)), hasLength(1));
    });

    test(
        'strips a DUPLICATE marker in a NON-endpoint block — strip scope '
        "matches the resolver's scan (audit comments I-1)", () {
      var s = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p2'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('hello world')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p',
            inlineContent: inlineContent([
              text('x'),
              embed(commentStartEmbedType, {'commentId': _cid.value}),
              text('y'),
            ])),
      ]);
      s = addComment(s, _worldSpan(), _add).state;
      expect(_markerCount(s, 'p', _cid), 2);
      expect(_markerCount(s, 'p2', _cid), 1);
      s = deleteComment(s, _cid).state;
      expect(getComments(s), isEmpty);
      expect(_markerCount(s, 'p', _cid), 0);
      expect(_markerCount(s, 'p2', _cid), 0);
      expect(_textOf(s, 'p2'), 'xy');
    });
  });

  group('undo atomicity (§2 — undoable-as-content)', () {
    test(
        'undo of addComment removes BOTH markers and the record; redo restores '
        'both', () {
      final s0 = _oneBlock();
      final history = createHistory(s0);
      history.beginCapture();
      final added = addComment(s0, _worldSpan(), _add);
      history.commit();
      final s1 = added.state;
      expect(getComments(s1), hasLength(1));
      expect(buildCommentRangeIndex(s1)[_cid]?.orphaned, isFalse);

      expect(history.undo(), isNotNull);
      final s2 = freshState(s1);
      expect(getComments(s2), isEmpty);
      expect(buildCommentRangeIndex(s2).containsKey(_cid), isFalse);
      expect(_pText(s2), 'hello world');

      expect(history.redo(), isNotNull);
      final s3 = freshState(s2);
      expect(getComments(s3), hasLength(1));
      expect(buildCommentRangeIndex(s3)[_cid]?.orphaned, isFalse);
    });

    test('undo of a pure text edit does NOT touch an existing comment', () {
      final s0 = _oneBlock();
      final history = createHistory(s0);
      history.beginCapture();
      final added = addComment(s0, _worldSpan(), _add);
      history.commit();
      final s1 = added.state;

      history.beginCapture();
      final typed = insertText(s1, createPosition(_p, 0), 'X', {});
      history.commit();
      final s2 = typed.state;
      expect(_pText(s2), 'Xhello world');
      expect(getComments(s2), hasLength(1));

      expect(history.undo(), isNotNull);
      final s3 = freshState(s2);
      expect(_pText(s3), 'hello world');
      expect(getComments(s3), hasLength(1));
      expect(getComments(s3).single.range.orphaned, isFalse);
    });
  });
}
