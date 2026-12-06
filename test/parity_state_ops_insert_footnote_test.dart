// Port of `packages/core/src/state/ops/insert-footnote.test.ts`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/clone_pasted_subtree.dart';
import 'package:taleweaver/src/core/state/embed_content_cascade.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _p = BlockId('p');

State _fixture() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hello world')])),
    ]);

Matcher _throwsMsg(Pattern p) =>
    throwsA(predicate((e) => '$e'.contains(p), 'message matching $p'));

void main() {
  group('insertFootnote', () {
    test(
        'creates a CONTAINER body root + one empty paragraph child in '
        'embedContents', () {
      final r = insertFootnote(
          _fixture(), createPosition(_p, 5), createTestAllocator('fn'));
      final body = getEmbedContent(r.state, r.bodyRootId)!;
      expect(body.type, 'footnote-body');
      expect(body.parentId, isNull);
      expect(body.inlineContent, isNull);
      expect(body.firstChildId, r.firstParagraphId);
      expect(body.lastChildId, r.firstParagraphId);
      final para = getEmbedContent(r.state, r.firstParagraphId)!;
      expect(para.type, 'paragraph');
      expect(para.parentId, r.bodyRootId);
      expect(para.prevSiblingId, isNull);
      expect(para.nextSiblingId, isNull);
      expect(para.firstChildId, isNull);
      expect(para.lastChildId, isNull);
      expect(para.inlineContent!.items, isEmpty);
    });

    test(
        'inserts a footnote-anchor EmbedItem at the position referencing the '
        'body root', () {
      final r = insertFootnote(
          _fixture(), createPosition(_p, 5), createTestAllocator('fn'));
      final items = getBlock(r.state, _p)!.inlineContent!.items;
      expect(items, hasLength(3));
      expect((items[0] as TextItem).text, 'hello');
      final anchor = items[1] as EmbedItem;
      expect(anchor.embedType, 'footnote-anchor');
      expect(anchor.properties['contentBlockId'], r.bodyRootId);
      expect(anchor.attrs, isEmpty);
      expect((items[2] as TextItem).text, ' world');
      expect(
          inlineContentLength(InlineContent(items)), 'hello world'.length + 1);
    });

    test('inserts an anchor at offset 0 and at end-of-content', () {
      final atStart = insertFootnote(
          _fixture(), createPosition(_p, 0), createTestAllocator('fn'));
      final startItems = getBlock(atStart.state, _p)!.inlineContent!.items;
      expect(startItems[0], isA<EmbedItem>());
      expect((startItems[1] as TextItem).text, 'hello world');

      final atEnd = insertFootnote(_fixture(),
          createPosition(_p, 'hello world'.length), createTestAllocator('fn2'));
      final endItems = getBlock(atEnd.state, _p)!.inlineContent!.items;
      expect(endItems.last, isA<EmbedItem>());
      expect((endItems[0] as TextItem).text, 'hello world');
    });

    test(
        "dirtyIds covers the body root, the paragraph child, and the anchor's "
        'leaf', () {
      final r = insertFootnote(
          _fixture(), createPosition(_p, 5), createTestAllocator('fn'));
      expect(r.dirtyIds.contains(r.bodyRootId), isTrue);
      expect(r.dirtyIds.contains(r.firstParagraphId), isTrue);
      expect(r.dirtyIds.contains(_p), isTrue);
    });

    test(
        'enumerates exactly the body root (not its child) as an embedContent '
        'ROOT', () {
      final r = insertFootnote(
          _fixture(), createPosition(_p, 5), createTestAllocator('fn'));
      final rootIds = getEmbedContentIds(r.state);
      expect(rootIds, contains(r.bodyRootId));
      expect(rootIds, isNot(contains(r.firstParagraphId)));
      expect(rootIds, hasLength(1));
    });

    test(
        'upholds the orphan + shared invariants after insert (1:1 anchor↔body)',
        () {
      final r = insertFootnote(
          _fixture(), createPosition(_p, 5), createTestAllocator('fn'));
      expect(() => assertNoOrphanedEmbedContent(r.state, 'insertFootnote.test'),
          returnsNormally);
      expect(() => assertNoSharedEmbedContent(r.state, 'insertFootnote.test'),
          returnsNormally);
    });

    test('is atomic: ONE undo restores to before — both anchor AND body gone',
        () {
      final document = _fixture();
      final history = createHistory(document);
      final sel = createSpan(createPosition(_p, 5), createPosition(_p, 5));
      history.beginCapture(selectionBefore: sel);
      final r = insertFootnote(
          document, createPosition(_p, 5), createTestAllocator('fn'));
      history.commit(selectionAfter: sel);
      expect(getEmbedContent(r.state, r.bodyRootId), isNotNull);

      final undone = history.undo();
      expect(undone, isNotNull);
      final after = freshState(r.state);
      final items = getBlock(after, _p)!.inlineContent!.items;
      expect(items, hasLength(1));
      expect((items.single as TextItem).text, 'hello world');
      expect((items.single as TextItem).attrs, isEmpty);
      expect(getEmbedContent(after, r.bodyRootId), isNull);
      expect(getEmbedContent(after, r.firstParagraphId), isNull);
      expect(history.canUndo, isFalse);
    });

    test("throws when the position's block does not exist", () {
      expect(
          () => insertFootnote(
              _fixture(),
              createPosition(const BlockId('missing'), 0),
              createTestAllocator()),
          throwsA(anything));
    });

    test("throws when the position's block is not a leaf (no inlineContent)",
        () {
      expect(
          () => insertFootnote(_fixture(),
              createPosition(const BlockId('doc'), 0), createTestAllocator()),
          _throwsMsg(RegExp('leaf|inlineContent')));
    });

    test('throws when the offset is out of range', () {
      expect(
          () => insertFootnote(
              _fixture(), createPosition(_p, 999), createTestAllocator()),
          _throwsMsg(RegExp('range|offset')));
    });
  });

  group('insertFootnote — cascade-delete (regression: existing machinery)', () {
    test(
        "removing the anchor's containing block cascade-deletes the footnote "
        'body', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('anchor here')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('other')])),
      ]);
      final inserted = insertFootnote(document,
          createPosition(const BlockId('p1'), 6), createTestAllocator('fn'));
      expect(getEmbedContent(inserted.state, inserted.bodyRootId), isNotNull);
      final removed = removeBlock(inserted.state, const BlockId('p1'));
      expect(getEmbedContent(removed.state, inserted.bodyRootId), isNull);
      expect(getEmbedContent(removed.state, inserted.firstParagraphId), isNull);
      expect(
          () => assertNoOrphanedEmbedContent(
              removed.state, 'insertFootnote.test'),
          returnsNormally);
    });

    test(
        'deleteRange directly over the anchor cascade-deletes the footnote '
        'body (primary backspace/delete path)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('anchor here')])),
      ]);
      const p1 = BlockId('p1');
      final inserted = insertFootnote(
          document, createPosition(p1, 6), createTestAllocator('fn'));
      expect(getEmbedContent(inserted.state, inserted.bodyRootId), isNotNull);
      final deleted = deleteRange(inserted.state,
          createSpan(createPosition(p1, 6), createPosition(p1, 7)));
      final leaf = getBlock(deleted.state, p1)!;
      expect(
          leaf.inlineContent!.items.any((i) =>
              i is EmbedItem &&
              i.properties['contentBlockId'] == inserted.bodyRootId),
          isFalse);
      expect(getEmbedContent(deleted.state, inserted.bodyRootId), isNull);
      expect(getEmbedContent(deleted.state, inserted.firstParagraphId), isNull);
      expect(
          () => assertNoOrphanedEmbedContent(
              deleted.state, 'insertFootnote.test'),
          returnsNormally);
    });
  });

  group(
      'insertFootnote — paste duplicates the body (regression: '
      'clonePastedSubtree)', () {
    test(
        'cloning a subtree containing a footnote anchor duplicates the body '
        'with a fresh id', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('note here')])),
      ]);
      final inserted = insertFootnote(
          document, createPosition(_p, 4), createTestAllocator('fn'));
      final originalBodyId = inserted.bodyRootId;
      final cloned =
          clonePastedSubtree(inserted.state, _p, createTestAllocator('clone'));
      final clonedAnchor = cloned.blocks.values
          .expand((b) => b.inlineContent?.items ?? const <InlineItem>[])
          .whereType<EmbedItem>()
          .firstWhere((it) => it.embedType == 'footnote-anchor');
      final clonedBodyId = clonedAnchor.properties['contentBlockId'] as String;
      expect(clonedBodyId, isNot(originalBodyId));
      expect(cloned.embedContents.containsKey(BlockId(clonedBodyId)), isTrue);
    });
  });
}
