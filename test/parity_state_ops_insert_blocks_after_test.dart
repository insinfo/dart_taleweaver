// Port of `packages/core/src/state/ops/insert-blocks-after.test.ts`.
//
// Divergence (accepted): no implicit final section — top-level blocks are
// children of the root, which stands in for `finalSectionOf(document)`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_blocks_after.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

State _fixture() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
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
          nextSiblingId: 'p3',
          inlineContent: inlineContent([])),
      buildBlock(
          id: 'p3',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p2',
          inlineContent: inlineContent([])),
    ]);

const _doc = BlockId('doc');
const _p1 = BlockId('p1');
const _p2 = BlockId('p2');
const _p3 = BlockId('p3');

SiblingBlockInit _para([List<InlineItem> items = const []]) =>
    SiblingBlockInit(type: 'paragraph', inlineContent: inlineContent(items));

Matcher _throwsMsg(Pattern p) =>
    throwsA(predicate((e) => '$e'.contains(p), 'message matching $p'));

void main() {
  group('insertBlocksAfter — middle insert (one block)', () {
    test(
        "(a) splices one block after a middle child; the parent's ends are "
        'unchanged', () {
      final r = insertBlocksAfter(
          _fixture(), _p1, [_para()], createTestAllocator('new'));
      expect(r.newBlockIds, [const BlockId('new-0')]);
      final s = r.result.state;
      final nb = getBlock(s, const BlockId('new-0'))!;
      expect(nb.type, 'paragraph');
      expect(nb.parentId, _doc);
      expect(nb.prevSiblingId, _p1);
      expect(nb.nextSiblingId, _p2);
      expect(getBlock(s, _p1)!.nextSiblingId, const BlockId('new-0'));
      expect(getBlock(s, _p2)!.prevSiblingId, const BlockId('new-0'));
      expect(getBlock(s, _doc)!.firstChildId, _p1);
      expect(getBlock(s, _doc)!.lastChildId, _p3);
      expect(r.result.dirtyIds.contains(_doc), isFalse);
    });
  });

  group('insertBlocksAfter — append after last child (three blocks)', () {
    test(
        '(b) sets parent.lastChildId to run tail; chain correct; parent IN '
        'dirtyIds', () {
      final r = insertBlocksAfter(_fixture(), _p3, [_para(), _para(), _para()],
          createTestAllocator('new'));
      expect(r.newBlockIds, ['new-0', 'new-1', 'new-2']);
      final [n0, n1, n2] = r.newBlockIds;
      final s = r.result.state;
      expect(getBlock(s, _p3)!.nextSiblingId, n0);
      expect(getBlock(s, n0)!.prevSiblingId, _p3);
      expect(getBlock(s, n2)!.nextSiblingId, isNull);
      expect(getBlock(s, _doc)!.lastChildId, n2);
      expect(getBlock(s, _doc)!.firstChildId, _p1);
      expect(r.result.dirtyIds.contains(_doc), isTrue);
      for (final n in [n0, n1, n2]) {
        expect(getBlock(s, n)!.parentId, _doc);
      }
    });
  });

  group('insertBlocksAfter — order preserved', () {
    test('(c) newBlockIds[i].nextSiblingId === newBlockIds[i+1]', () {
      final r = insertBlocksAfter(_fixture(), _p1, [_para(), _para(), _para()],
          createTestAllocator('new'));
      final ids = r.newBlockIds;
      final s = r.result.state;
      for (var i = 0; i < ids.length - 1; i++) {
        expect(getBlock(s, ids[i])!.nextSiblingId, ids[i + 1]);
        expect(getBlock(s, ids[i + 1])!.prevSiblingId, ids[i]);
      }
      expect(getBlock(s, ids.first)!.prevSiblingId, _p1);
      expect(getBlock(s, ids.last)!.nextSiblingId, _p2);
    });
  });

  group('insertBlocksAfter — empty inits', () {
    test(
        '(d) returns same Document ref, empty newBlockIds, empty dirtyIds, no '
        'transaction', () {
      final document = _fixture();
      final r = insertBlocksAfter(
          document, _p1, const [], createTestAllocator('new'));
      expect(identical(r.result.state, document), isTrue);
      expect(r.newBlockIds, isEmpty);
      expect(r.result.dirtyIds, isEmpty);
    });
  });

  group('insertBlocksAfter — error cases', () {
    test('(e) throws when afterBlockId is missing', () {
      expect(
          () => insertBlocksAfter(
              _fixture(),
              const BlockId('missing'),
              const [SiblingBlockInit(type: 'paragraph')],
              createTestAllocator()),
          _throwsMsg('afterBlock "missing" not found'));
    });

    test('(e) throws when afterBlock has a null parent (the root)', () {
      expect(
          () => insertBlocksAfter(
              _fixture(),
              _doc,
              const [SiblingBlockInit(type: 'paragraph')],
              createTestAllocator()),
          _throwsMsg('afterBlock "doc" has null parent'));
    });
  });

  group('insertBlocksAfter — dirtyIds exactness', () {
    test('(f-middle) dirtyIds === {newIds, afterBlockId, oldNext}', () {
      final r = insertBlocksAfter(
          _fixture(), _p1, [_para()], createTestAllocator('new'));
      expect(r.result.dirtyIds, {const BlockId('new-0'), _p1, _p2});
    });

    test('(f-append) dirtyIds === {newIds, afterBlockId, parent}', () {
      final r = insertBlocksAfter(
          _fixture(), _p3, [_para()], createTestAllocator('new'));
      expect(r.result.dirtyIds, {const BlockId('new-0'), _p3, _doc});
    });
  });

  group('insertBlocksAfter — inlineContent passthrough', () {
    test('(g) round-trips inlineContent text', () {
      final r = insertBlocksAfter(
          _fixture(),
          _p1,
          [
            _para([text('hello world')])
          ],
          createTestAllocator('new'));
      final items = getBlock(r.result.state, const BlockId('new-0'))!
          .inlineContent!
          .items;
      expect(items, hasLength(1));
      expect((items.single as TextItem).text, 'hello world');
    });

    test(
        '(g2) omitted inlineContent defaults to null (container-shaped), '
        'matching insertBlock', () {
      final r = insertBlocksAfter(
          _fixture(),
          _p1,
          const [SiblingBlockInit(type: 'section')],
          createTestAllocator('new'));
      expect(getBlock(r.result.state, const BlockId('new-0'))!.inlineContent,
          isNull);
    });
  });

  group('planInsertBlocksAfter / insertBlocksAfterInTx — composition primitive',
      () {
    test(
        '(i) drives the run through an open transaction: ids, ordering, '
        'boundary relink', () {
      final document = _fixture();
      final plan = planInsertBlocksAfter(
          document, _p1, [_para(), _para()], createTestAllocator('new'))!;
      expect(plan.parentId, _doc);
      expect(plan.afterBlockId, _p1);
      expect(plan.oldNextId, _p2);
      expect(plan.entries.map((e) => e.id), ['new-0', 'new-1']);

      final next = applyOperation(document, (doc) {
        insertBlocksAfterInTx(doc, plan);
      }).state;
      final n0 = plan.entries[0].id;
      final n1 = plan.entries[1].id;
      expect(getBlock(next, _p1)!.nextSiblingId, n0);
      expect(getBlock(next, _p2)!.prevSiblingId, n1);
      expect(getBlock(next, n0)!.prevSiblingId, _p1);
      expect(getBlock(next, n0)!.nextSiblingId, n1);
      expect(getBlock(next, n1)!.prevSiblingId, n0);
      expect(getBlock(next, n1)!.nextSiblingId, _p2);
      expect(getBlock(next, n0)!.parentId, _doc);
      expect(getBlock(next, n1)!.parentId, _doc);
      expect(getBlock(next, _doc)!.firstChildId, _p1);
      expect(getBlock(next, _doc)!.lastChildId, _p3);
    });

    test('(i2) appended run rewires parent.lastChildId to the run tail', () {
      final document = _fixture();
      final plan = planInsertBlocksAfter(
          document, _p3, [_para()], createTestAllocator('new'))!;
      expect(plan.oldNextId, isNull);
      final next = applyOperation(document, (doc) {
        insertBlocksAfterInTx(doc, plan);
      }).state;
      final tail = plan.entries.last.id;
      expect(getBlock(next, _p3)!.nextSiblingId, tail);
      expect(getBlock(next, tail)!.nextSiblingId, isNull);
      expect(getBlock(next, _doc)!.lastChildId, tail);
    });

    test('(i3) planInsertBlocksAfter returns null for empty inits', () {
      expect(
          planInsertBlocksAfter(
              _fixture(), _p1, const [], createTestAllocator('new')),
          isNull);
    });

    test(
        '(i4) insertBlocksAfterInTx throws when called outside any Y.Doc '
        'transaction', () {
      final document = _fixture();
      final plan = planInsertBlocksAfter(
          document, _p1, [_para()], createTestAllocator('new'))!;
      expect(
          () => insertBlocksAfterInTx(document.doc, plan),
          _throwsMsg(
              'insertBlocksAfter: must be called inside Y.Doc.transact'));
    });
  });

  group('insertBlocksAfter — insert after the ONLY child of a parent', () {
    test(
        '(h) updates parent.lastChildId to run tail; firstChildId + '
        'only-child.prev untouched', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'sec',
            lastChildId: 'sec'),
        buildBlock(
            id: 'sec',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'only',
            lastChildId: 'only'),
        buildBlock(
            id: 'only',
            type: 'paragraph',
            parentId: 'sec',
            inlineContent: inlineContent([])),
      ]);
      const only = BlockId('only');
      const sec = BlockId('sec');
      final r = insertBlocksAfter(
          document, only, [_para(), _para()], createTestAllocator('new'));
      final [n0, n1] = r.newBlockIds;
      final s = r.result.state;
      expect(getBlock(s, sec)!.firstChildId, only);
      expect(getBlock(s, sec)!.lastChildId, n1);
      expect(getBlock(s, only)!.prevSiblingId, isNull);
      expect(getBlock(s, only)!.nextSiblingId, n0);
      expect(getBlock(s, n0)!.prevSiblingId, only);
      expect(getBlock(s, n1)!.nextSiblingId, isNull);
      expect(r.result.dirtyIds.contains(sec), isTrue);
    });
  });
}
