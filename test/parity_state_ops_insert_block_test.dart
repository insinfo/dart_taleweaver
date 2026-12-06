// Port of `packages/core/src/state/ops/insert-block.test.ts`.
//
// Divergence (accepted): no implicit final section — top-level blocks are
// children of the root, so `finalSectionOf` stands for the root here, and an
// empty document holds no implicit paragraph (the "into an empty document"
// case appends as the root's only child).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/ops/insert_block.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _typeKinds = <String, Kind>{
  'document': Kind.container,
  'section': Kind.container,
  'list': Kind.container,
  'paragraph': Kind.inlineBearingLeaf,
  'heading': Kind.inlineBearingLeaf,
  'list-item': Kind.inlineBearingLeaf,
  'image': Kind.atomicLeaf,
  'horizontal-line': Kind.atomicLeaf,
};

class _Resolver implements BlockKindResolver {
  @override
  Kind? getBlockKind(String type) => _typeKinds[type];
}

final _resolver = _Resolver();

State _twoParas() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent([])),
    ]);

const _p1 = BlockId('p1');
const _p2 = BlockId('p2');
const _newId = BlockId('new-0');

Matcher _throwsMsg(Pattern p) =>
    throwsA(predicate((e) => '$e'.contains(p), 'message matching $p'));

void main() {
  group('insertBlock — between siblings', () {
    test('inserts a new block between two siblings, splicing the linked list',
        () {
      final document = _twoParas();
      final f = document.rootId;
      final r = insertBlock(
        document,
        f,
        _p2,
        InsertBlockArgs(type: 'paragraph', inlineContent: inlineContent([])),
        createTestAllocator('new'),
      );
      final nb = getBlock(r.state, _newId)!;
      expect(nb.type, 'paragraph');
      expect(nb.parentId, f);
      expect(nb.prevSiblingId, _p1);
      expect(nb.nextSiblingId, _p2);
      expect(getBlock(r.state, _p1)!.nextSiblingId, _newId);
      expect(getBlock(r.state, _p2)!.prevSiblingId, _newId);
      expect(getBlock(r.state, f)!.firstChildId, _p1);
      expect(getBlock(r.state, f)!.lastChildId, _p2);
    });

    test(
        'returns dirtyIds for new block + both adjacent siblings only — parent '
        'unchanged on middle insert', () {
      final document = _twoParas();
      final r = insertBlock(document, document.rootId, _p2,
          const InsertBlockArgs(type: 'paragraph'), createTestAllocator('new'));
      expect(r.dirtyIds, containsAll([_newId, _p1, _p2]));
    });
  });

  group('insertBlock — prepend (no prev sibling)', () {
    test("inserts before the first child and updates parent's firstChildId",
        () {
      final document = _twoParas();
      final f = document.rootId;
      final r = insertBlock(document, f, _p1,
          const InsertBlockArgs(type: 'paragraph'), createTestAllocator('new'));
      final nb = getBlock(r.state, _newId)!;
      expect(nb.prevSiblingId, isNull);
      expect(nb.nextSiblingId, _p1);
      expect(getBlock(r.state, _p1)!.prevSiblingId, _newId);
      expect(getBlock(r.state, f)!.firstChildId, _newId);
      expect(getBlock(r.state, f)!.lastChildId, _p2);
      expect(r.dirtyIds, containsAll([_newId, f, _p1]));
    });
  });

  group('insertBlock — append (beforeSiblingId === null)', () {
    test("appends after the last child and updates parent's lastChildId", () {
      final document = _twoParas();
      final f = document.rootId;
      final r = insertBlock(document, f, null,
          const InsertBlockArgs(type: 'paragraph'), createTestAllocator('new'));
      final nb = getBlock(r.state, _newId)!;
      expect(nb.prevSiblingId, _p2);
      expect(nb.nextSiblingId, isNull);
      expect(getBlock(r.state, _p2)!.nextSiblingId, _newId);
      expect(getBlock(r.state, f)!.firstChildId, _p1);
      expect(getBlock(r.state, f)!.lastChildId, _newId);
      expect(r.dirtyIds, containsAll([_newId, f, _p2]));
    });
  });

  group('insertBlock — into an empty document', () {
    test("appends after the empty document's one paragraph", () {
      // Divergence: the Dart read model synthesizes no final section / ¶ —
      // the appended block becomes the root's only child.
      final document = buildDocument(
          rootId: 's', blocks: [buildBlock(id: 's', type: 'document')]);
      const f = BlockId('s');
      final r = insertBlock(
          document,
          f,
          null,
          InsertBlockArgs(type: 'paragraph', inlineContent: inlineContent([])),
          createTestAllocator('new'));
      expect(getBlock(r.state, _newId)!.parentId, f);
      expect(getBlock(r.state, _newId)!.prevSiblingId, isNull);
      expect(getBlock(r.state, f)!.firstChildId, _newId);
      expect(getBlock(r.state, f)!.lastChildId, _newId);
    });
  });

  group('insertBlock — error cases', () {
    test('throws when the parent does not exist', () {
      final document = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(
          () => insertBlock(document, const BlockId('missing'), null,
              const InsertBlockArgs(type: 'paragraph'), createTestAllocator()),
          _throwsMsg('parent "missing" not found'));
    });

    test('throws when beforeSiblingId is not a child of parent', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'bq'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'bq',
            inlineContent: inlineContent([])),
        buildBlock(
            id: 'bq',
            type: 'blockquote',
            parentId: 'doc',
            prevSiblingId: 'p1',
            firstChildId: 'p2',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'bq',
            inlineContent: inlineContent([])),
      ]);
      expect(
          () => insertBlock(document, const BlockId('doc'), _p2,
              const InsertBlockArgs(type: 'paragraph'), createTestAllocator()),
          _throwsMsg('not a child of parent'));
    });

    test('throws when beforeSiblingId references a missing block', () {
      final document = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(
          () => insertBlock(
              document,
              const BlockId('doc'),
              const BlockId('missing-sibling'),
              const InsertBlockArgs(type: 'paragraph'),
              createTestAllocator()),
          _throwsMsg(RegExp(r'beforeSibling.*not found')));
    });

    test(
        'throws when a resolver is provided and the parent is a leaf (not a '
        'container)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      expect(
          () => insertBlock(
              document,
              _p1,
              null,
              InsertBlockArgs(
                  type: 'paragraph', inlineContent: inlineContent([])),
              createTestAllocator(),
              _resolver),
          _throwsMsg('is not a container'));
    });

    test(
        "throws when a resolver is provided and the parent's type is "
        'unregistered (kind resolves to null)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'mystery',
            lastChildId: 'mystery'),
        buildBlock(id: 'mystery', type: 'mystery', parentId: 'doc'),
      ]);
      expect(
          () => insertBlock(
              document,
              const BlockId('mystery'),
              null,
              InsertBlockArgs(
                  type: 'paragraph', inlineContent: inlineContent([])),
              createTestAllocator(),
              _resolver),
          _throwsMsg('is not a container (kind "null")'));
    });

    test('succeeds when a resolver is provided and the parent IS a container',
        () {
      final document = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      const f = BlockId('doc');
      final r = insertBlock(
          document,
          f,
          null,
          InsertBlockArgs(type: 'paragraph', inlineContent: inlineContent([])),
          createTestAllocator('new'),
          _resolver);
      expect(getBlock(r.state, _newId)!.parentId, f);
    });

    test(
        'throws on a leaf parent even without a resolver (a text block holds '
        'no flow)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      expect(
          () => insertBlock(
              document,
              _p1,
              null,
              InsertBlockArgs(
                  type: 'paragraph', inlineContent: inlineContent([])),
              createTestAllocator()),
          _throwsMsg('holds no flow'));
    });

    test(
        'throws when the allocator returns a colliding id (already exists in '
        'blocks)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'collide-0',
            lastChildId: 'collide-0'),
        buildBlock(
            id: 'collide-0',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      expect(
          () => insertBlock(
              document,
              const BlockId('doc'),
              null,
              const InsertBlockArgs(type: 'paragraph'),
              createTestAllocator('collide')),
          _throwsMsg('allocator returned a colliding id "collide-0"'));
    });
  });
}
