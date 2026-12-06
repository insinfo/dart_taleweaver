// Port of `packages/core/src/state/block-compare.test.ts`.
import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _b = BlockId.new;

State twoParas() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent(const [])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent(const [])),
    ]);

void main() {
  group('compareBlocksInDocOrder', () {
    // doc > [section1 > [p1, p2], section2 > [p3, p4]]
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 's1',
              lastChildId: 's2'),
          buildBlock(
              id: 's1',
              type: 'section',
              parentId: 'doc',
              nextSiblingId: 's2',
              firstChildId: 'p1',
              lastChildId: 'p2'),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 's1',
              nextSiblingId: 'p2',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 'p2',
              type: 'paragraph',
              parentId: 's1',
              prevSiblingId: 'p1',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 's2',
              type: 'section',
              parentId: 'doc',
              prevSiblingId: 's1',
              firstChildId: 'p3',
              lastChildId: 'p4'),
          buildBlock(
              id: 'p3',
              type: 'paragraph',
              parentId: 's2',
              nextSiblingId: 'p4',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 'p4',
              type: 'paragraph',
              parentId: 's2',
              prevSiblingId: 'p3',
              inlineContent: inlineContent(const [])),
        ]);
    int cmp(State d, String a, String b) =>
        compareBlocksInDocOrder(d, _b(a), _b(b));

    test('returns 0 when comparing a block to itself', () {
      expect(cmp(fixture(), 'p1', 'p1'), 0);
    });

    test('returns negative when a comes before b at the same level (siblings)',
        () {
      expect(cmp(fixture(), 'p1', 'p2'), lessThan(0));
    });

    test('returns positive when a comes after b at the same level', () {
      expect(cmp(fixture(), 'p2', 'p1'), greaterThan(0));
    });

    test('returns negative when a is in an earlier subtree than b', () {
      final d = fixture();
      expect(cmp(d, 'p1', 'p3'), lessThan(0));
      expect(cmp(d, 'p2', 'p3'), lessThan(0));
    });

    test('returns positive when a is in a later subtree than b', () {
      expect(cmp(fixture(), 'p4', 'p1'), greaterThan(0));
    });

    test('returns negative when a is an ancestor of b (ancestor comes first)',
        () {
      final d = fixture();
      expect(cmp(d, 'doc', 'p1'), lessThan(0));
      expect(cmp(d, 's1', 'p1'), lessThan(0));
    });

    test(
        'returns positive when a is a descendant of b (descendant comes after)',
        () {
      final d = fixture();
      expect(cmp(d, 'p1', 'doc'), greaterThan(0));
      expect(cmp(d, 'p1', 's1'), greaterThan(0));
    });

    test('throws when one of the ids does not exist', () {
      final d = fixture();
      expect(() => cmp(d, 'missing', 'p1'), throwsA(anything));
      expect(() => cmp(d, 'p1', 'missing'), throwsA(anything));
    });

    test('throws when blocks are in disjoint subtrees (no common ancestor)',
        () {
      final d = buildDocument(rootId: 'a', blocks: [
        buildBlock(
            id: 'a', type: 'document', inlineContent: inlineContent(const [])),
        buildBlock(
            id: 'b', type: 'document', inlineContent: inlineContent(const [])),
      ]);
      expect(() => cmp(d, 'a', 'b'), throwsA(anything));
    });

    test(
        'compares correctly when one block is much deeper than the other '
        '(asymmetric chains)', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'shallow',
            lastChildId: 'outer'),
        buildBlock(
            id: 'shallow',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'outer',
            inlineContent: inlineContent(const [])),
        buildBlock(
            id: 'outer',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'shallow',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'outer',
            firstChildId: 'subsection',
            lastChildId: 'subsection'),
        buildBlock(
            id: 'subsection',
            type: 'section',
            parentId: 'section',
            firstChildId: 'deep',
            lastChildId: 'deep'),
        buildBlock(
            id: 'deep',
            type: 'paragraph',
            parentId: 'subsection',
            inlineContent: inlineContent(const [])),
      ]);
      expect(cmp(d, 'shallow', 'deep'), lessThan(0));
      expect(cmp(d, 'deep', 'shallow'), greaterThan(0));
    });
  });

  group('comparePositions', () {
    test('compares offsets within the same block', () {
      final d = twoParas();
      final a = createPosition(_b('p1'), 1);
      final b = createPosition(_b('p1'), 5);
      expect(comparePositions(d, a, b), lessThan(0));
      expect(comparePositions(d, b, a), greaterThan(0));
      expect(comparePositions(d, a, a), 0);
    });

    test('delegates to compareBlocksInDocOrder when blocks differ', () {
      final d = twoParas();
      final a = createPosition(_b('p1'), 5);
      final b = createPosition(_b('p2'), 0);
      expect(comparePositions(d, a, b), lessThan(0));
      expect(comparePositions(d, b, a), greaterThan(0));
    });
  });

  group('spanStart / spanEnd', () {
    test('returns anchor first / focus second when anchor precedes focus', () {
      final d = twoParas();
      final anchor = createPosition(_b('p1'), 1);
      final focus = createPosition(_b('p2'), 4);
      final span = createSpan(anchor, focus);
      expect(identical(spanStart(d, span), anchor), isTrue);
      expect(identical(spanEnd(d, span), focus), isTrue);
    });

    test('returns focus first / anchor second when focus precedes anchor', () {
      final d = twoParas();
      final anchor = createPosition(_b('p2'), 4);
      final focus = createPosition(_b('p1'), 1);
      final span = createSpan(anchor, focus);
      expect(identical(spanStart(d, span), focus), isTrue);
      expect(identical(spanEnd(d, span), anchor), isTrue);
    });
  });

  group('selectionContextOf', () {
    test('returns the root id when called on the root', () {
      final d = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(selectionContextOf(d, _b('doc')), 'doc');
    });

    test('walks parentId to find the context root', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 's'),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p',
            lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent(const [])),
      ]);
      expect(selectionContextOf(d, _b('p')), 'doc');
      expect(selectionContextOf(d, _b('s')), 'doc');
    });

    test('returns null when called on a non-existent id', () {
      final d = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(selectionContextOf(d, _b('missing')), isNull);
    });

    test(
        "returns the block's own root when it is an orphan (parentId === null)",
        () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: [buildBlock(id: 'doc', type: 'document')],
        embedContents: [
          buildBlock(
              id: 'orphan',
              type: 'footnote-body',
              inlineContent: inlineContent(const []))
        ],
      );
      expect(selectionContextOf(d, _b('orphan')), 'orphan');
    });
  });
}
