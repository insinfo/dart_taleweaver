// Port of `packages/core/src/state/comments.test.ts`,
// `bookmarks.test.ts` and `create-empty-document.test.ts`.
//
// `comment-anchor-survival.test.ts` (the slice-0 Y.RelativePosition spike) is
// not ported: it measures Yjs CRDT item survival, which the TwDoc-backed
// state does not have (accepted divergence). Its successor matrix — marker
// survival — is ported below.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/clone_pasted_subtree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_comment_markers.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const cid = CommentId('c1');
const _p = BlockId('p');

/// doc > [ p("hello world") ]
State oneBlock() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hello world')])),
    ]);

/// doc > [ p1("hello"), p2("world") ]
State twoBlocks() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('hello')])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent([text('world')])),
    ]);

Span span(String a, int ao, String b, int bo) =>
    createSpan(createPosition(BlockId(a), ao), createPosition(BlockId(b), bo));

/// Comment "world" in p ("hello world"): start at offset 6, end at offset 11.
State commentWorld(State document) =>
    insertCommentMarkers(document, span('p', 6, 'p', 11), cid).state;

CommentRange? resolveCommentRange(State s, CommentId id) =>
    buildCommentRangeIndex(s)[id];

void main() {
  group('insertCommentMarkers + scan — basic resolution', () {
    test('inserts paired markers and resolveCommentRange returns the range',
        () {
      final s = commentWorld(oneBlock());
      final range = resolveCommentRange(s, cid);
      expect(range, isNotNull);
      expect(range!.orphaned, isFalse);
      // The start marker sits at the original offset 6; the end marker at
      // 11 + 1 (the start marker shifted it right by one offset unit).
      expect(range.start, createPosition(_p, 6));
      expect(range.end, createPosition(_p, 12));

      final items = getBlock(s, _p)!.inlineContent!.items;
      final embeds = items.whereType<EmbedItem>().toList();
      expect(embeds.length, 2);
      expect([for (final e in embeds) e.embedType],
          [commentStartEmbedType, commentEndEmbedType]);
      for (final e in embeds) {
        expect(e.properties, {'commentId': 'c1'});
        expect(e.properties.containsKey('contentBlockId'), isFalse);
      }
    });

    test('comments a cross-block range (start in p1, end in p2)', () {
      final s =
          insertCommentMarkers(twoBlocks(), span('p1', 0, 'p2', 5), cid).state;
      final range = resolveCommentRange(s, cid);
      expect(range!.orphaned, isFalse);
      expect(range.start.blockId, 'p1');
      expect(range.end.blockId, 'p2');
    });

    test('buildCommentRangeIndex keys by commentId', () {
      final s = commentWorld(oneBlock());
      final index = buildCommentRangeIndex(s);
      expect([for (final k in index.keys) k.value], ['c1']);
      expect(index[cid]!.orphaned, isFalse);
    });
  });

  group('marker survival across structural ops (all survive)', () {
    test('insert-before SURVIVES — range stays live, shifted right', () {
      final s = commentWorld(oneBlock());
      final after = insertText(s, createPosition(_p, 0), 'XYZ', {}).state;
      final range = resolveCommentRange(after, cid);
      expect(range!.orphaned, isFalse);
      expect(range.start, createPosition(_p, 9));
      expect(range.end, createPosition(_p, 15));
    });

    test('delete-elsewhere SURVIVES — markers untouched by an unrelated delete',
        () {
      final s = commentWorld(oneBlock());
      final after = deleteRange(s, span('p', 0, 'p', 1)).state;
      final range = resolveCommentRange(after, cid);
      expect(range!.orphaned, isFalse);
      expect(range.start, createPosition(_p, 5));
      expect(range.end, createPosition(_p, 11));
    });

    test('split SURVIVES — markers ride into the new right block', () {
      final s = commentWorld(oneBlock());
      final after = splitBlockAtPosition(
              s, createPosition(_p, 6), createTestAllocator('p2'))
          .state;
      final range = resolveCommentRange(after, cid);
      expect(range!.orphaned, isFalse);
      expect(range.start.blockId, range.end.blockId);
    });

    test('merge SURVIVES — markers ride from the merged-in right block', () {
      final base =
          insertCommentMarkers(twoBlocks(), span('p2', 0, 'p2', 5), cid).state;
      expect(resolveCommentRange(base, cid)!.orphaned, isFalse);
      final merged =
          mergeAdjacentBlocks(base, const BlockId('p1'), const BlockId('p2'))
              .state;
      final range = resolveCommentRange(merged, cid);
      expect(range!.orphaned, isFalse);
      expect(range.start.blockId, 'p2');
      expect(range.end.blockId, 'p2');
    });
  });

  group('orphan derivation', () {
    test(
        'whole-range delete (removes BOTH markers) → orphaned / resolve '
        'returns null', () {
      final s = commentWorld(oneBlock());
      final after = deleteRange(s, span('p', 6, 'p', 13)).state;
      expect(buildCommentRangeIndex(after).containsKey(cid), isFalse);
      expect(resolveCommentRange(after, cid), isNull);
    });

    test('delete crossing exactly ONE marker → orphaned', () {
      final s = commentWorld(oneBlock());
      final after = deleteRange(s, span('p', 0, 'p', 7)).state;
      final range = resolveCommentRange(after, cid);
      expect(range, isNotNull);
      expect(range!.orphaned, isTrue);
    });
  });

  group('I-2 — markers excluded from text extraction', () {
    test('extractText (builtin serializer) omits the comment markers', () {
      final s = commentWorld(oneBlock());
      final out = extractText(s, span('p', 0, 'p', 13), builtinEmbedSerializer);
      expect(out, 'hello world');
      expect(out, isNot(contains('￼')));
    });
  });

  group('I-1 — paste strips comment markers', () {
    test('clonePastedSubtree drops comment markers (no duplicate commentId)',
        () {
      final s = commentWorld(oneBlock());
      final cloned = clonePastedSubtree(s, _p, createTestAllocator('clone'));
      final clonedRoot = cloned.blocks[cloned.rootId];
      expect(clonedRoot, isNotNull);
      final items = clonedRoot!.inlineContent?.items ?? const <InlineItem>[];
      final markers = items.where((it) =>
          it is EmbedItem &&
          (it.embedType == commentStartEmbedType ||
              it.embedType == commentEndEmbedType));
      expect(markers, isEmpty);
      expect(items.map((it) => it is TextItem ? it.text : '').join(),
          'hello world');
    });
  });

  group('insertCommentMarkers — validation', () {
    test('throws when an endpoint block does not resolve', () {
      expect(
          () => insertCommentMarkers(oneBlock(), span('nope', 0, 'p', 5), cid),
          throwsA(anything));
    });

    test('throws when an endpoint offset is out of range', () {
      expect(() => insertCommentMarkers(oneBlock(), span('p', 0, 'p', 99), cid),
          throwsA(anything));
    });

    test('dirties the host leaf block', () {
      final result =
          insertCommentMarkers(oneBlock(), span('p', 6, 'p', 11), cid);
      expect(result.dirtyIds, contains(_p));
    });
  });

  // ---- bookmarks.test.ts ----
  group('bookmarks', () {
    InlineItem s(String id) =>
        embed(bookmarkStartEmbedType, {'bookmarkId': id});
    InlineItem e(String id) => embed(bookmarkEndEmbedType, {'bookmarkId': id});

    test(
        'duplicate ids: the first start pairs with the first end after it; '
        'every other marker is inert', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'q'),
        buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'q',
          inlineContent: inlineContent([
            e('x'),
            text('a'),
            s('x'),
            text('b'),
            s('x'),
            text('c'),
            e('x'),
            text('d'),
            e('x')
          ]),
        ),
        buildBlock(
            id: 'q',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p',
            inlineContent: inlineContent([s('x'), text('e'), e('x'), s('y')])),
      ]);
      expect(collectBookmarks(document), {
        'x': BookmarkRange(
            start: createPosition(_p, 3), end: createPosition(_p, 6)),
      });
    });

    test(
        'a deletion removes a bookmark only by covering its start from the '
        'left and its end from the right', () {
      List<String> removed(List<InlineItem> items, int from, int to) =>
          bookmarksRemovedBy([DeletedPart(items: items, from: from, to: to)])
              .toList();
      final empty = [text('ab'), s('x'), e('x'), text('cd')];
      expect(removed(empty, 0, 2), isEmpty);
      expect(removed(empty, 4, 6), isEmpty);
      expect(removed([s('x'), text('ab'), e('x')], 1, 3), ['x']);
    });
  });

  // ---- create-empty-document.test.ts ----
  group('createEmptyDocument', () {
    test('returns a Document with a non-empty rootId', () {
      expect(createEmptyDocument().rootId.value, isNotEmpty);
    });

    test(
        'populates the root block as a document holding one empty paragraph '
        '(no implicit final section — accepted divergence)', () {
      final document = createEmptyDocument();
      final root = getBlock(document, document.rootId)!;
      expect(root.type, 'document');
      final child = getBlock(document, root.firstChildId!)!;
      expect(root.lastChildId, child.id);
      expect(child.type, 'paragraph');
      expect(child.parentId, root.id);
      expect(child.inlineContent!.items, isEmpty);
    });

    test('uses the provided allocator for new ids when supplied', () {
      final alloc = _Recording();
      final document = createEmptyDocument(allocator: alloc);
      expect(alloc.ids.length, greaterThanOrEqualTo(2));
      expect(document.rootId, alloc.ids.first);
    });
  });
}

class _Recording implements IdAllocator {
  final ids = <BlockId>[];
  @override
  BlockId allocate() {
    final id = BlockId('test-${ids.length}');
    ids.add(id);
    return id;
  }
}
