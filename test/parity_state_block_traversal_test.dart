// Port of `packages/core/src/state/block-traversal.test.ts`,
// `document-order.test.ts` and `document-order-all-trees.test.ts`.
//
// Dart divergences:
// - no implicit final section: the root's children are the top-level blocks
//   (upstream inserts the final section between them — `fin(document)`);
// - the traversal helpers take/return `Block`s, not ids (id-based wrappers
//   below mirror the upstream "missing id → null / []" contract).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/document_order.dart'
    show iterateAllBlocksInDocumentOrder;
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

String? _next(State d, String id) {
  final b = getBlock(d, BlockId(id));
  return b == null ? null : nextBlockInDocOrder(d, b)?.id;
}

String? _prev(State d, String id) {
  final b = getBlock(d, BlockId(id));
  return b == null ? null : prevBlockInDocOrder(d, b)?.id;
}

List<String> _chain(State d, String id) {
  final b = getBlock(d, BlockId(id));
  return b == null ? [] : [for (final x in ancestorChain(d, b)) x.id];
}

String? _firstLeaf(State d, String id) {
  final b = getBlock(d, BlockId(id));
  return b == null ? null : firstLeafBlock(d, b).id;
}

String? _lastLeaf(State d, String id) {
  final b = getBlock(d, BlockId(id));
  return b == null ? null : lastLeafBlock(d, b).id;
}

State _docOnly() => buildDocument(
    rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);

State _docP1() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p1'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hi')])),
    ]);

State _docP1P2() => buildDocument(rootId: 'doc', blocks: [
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

// doc > [section1 > [p1, p2], section2 > [p3]]
State _twoSections() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 's1', lastChildId: 's2'),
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
          lastChildId: 'p3'),
      buildBlock(
          id: 'p3',
          type: 'paragraph',
          parentId: 's2',
          inlineContent: inlineContent(const [])),
    ]);

// doc > section > [p1, p2]
State _sectionP1P2() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 's', lastChildId: 's'),
      buildBlock(
          id: 's',
          type: 'section',
          parentId: 'doc',
          firstChildId: 'p1',
          lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 's',
          nextSiblingId: 'p2',
          inlineContent: inlineContent(const [])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 's',
          prevSiblingId: 'p1',
          inlineContent: inlineContent(const [])),
    ]);

List<String> _ids(Iterable<Block> it) => [for (final b in it) b.id];

void main() {
  group('nextBlockInDocOrder', () {
    test('returns the first child when the block has children', () {
      expect(_next(_docP1(), 'doc'), 'p1');
    });

    test('returns the next sibling when no children but has a next sibling',
        () {
      expect(_next(_docP1P2(), 'p1'), 'p2');
    });

    test(
        "ascends to find the parent's next sibling when at the end of a "
        'subtree', () {
      expect(_next(_twoSections(), 'p2'), 's2');
    });

    test('returns null at the end of the document', () {
      expect(_next(_docP1(), 'p1'), isNull);
    });

    test('returns null when called on a non-existent id', () {
      expect(_next(_docOnly(), 'missing'), isNull);
    });
  });

  group('prevBlockInDocOrder', () {
    test('returns the parent when this block is the first child', () {
      expect(_prev(_docP1(), 'p1'), 'doc');
    });

    test(
        "returns the previous sibling's deepest last leaf when there is a "
        'prev sibling', () {
      expect(_prev(_twoSections(), 's2'), 'p2');
    });

    test('returns null at the start of the document', () {
      expect(_prev(_docOnly(), 'doc'), isNull);
    });

    test('returns null when called on a non-existent id', () {
      expect(_prev(_docOnly(), 'missing'), isNull);
    });

    test(
        'returns the parent when this is the first child of root with '
        'siblings present', () {
      expect(_prev(_docP1P2(), 'p1'), 'doc');
    });
  });

  group('ancestorChain', () {
    test('returns [self] for the root block', () {
      expect(_chain(_docOnly(), 'doc'), ['doc']);
    });

    test('returns the chain from the block up to the root', () {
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
      expect(_chain(d, 'p'), ['p', 's', 'doc']);
    });

    test('returns an empty array for a non-existent id', () {
      expect(_chain(_docOnly(), 'missing'), isEmpty);
    });
  });

  group('firstLeafBlock', () {
    State leaf() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent(const [])),
        ]);

    test('returns the block itself when it is a leaf (no children)', () {
      expect(_firstLeaf(leaf(), 'p'), 'p');
    });

    test('descends to the first leaf via firstChildId', () {
      expect(_firstLeaf(_sectionP1P2(), 'doc'), 'p1');
    });

    test('returns null when called on a non-existent id', () {
      expect(_firstLeaf(_docOnly(), 'missing'), isNull);
    });

    // lastLeafBlock
    test('lastLeafBlock: returns the block itself when it is a leaf', () {
      expect(_lastLeaf(leaf(), 'p'), 'p');
    });

    test('lastLeafBlock: descends to the last leaf via lastChildId', () {
      expect(_lastLeaf(_sectionP1P2(), 'doc'), 'p2');
    });

    test('lastLeafBlock: returns null when called on a non-existent id', () {
      expect(_lastLeaf(_docOnly(), 'missing'), isNull);
    });
  });

  // ---- document-order.test.ts ----
  group('iterateBlocksInDocumentOrder', () {
    test('yields blocks depth-first: parent, children, then next sibling', () {
      // root → [a (with child a1), b]
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(
            id: 'root', type: 'doc', firstChildId: 'a', lastChildId: 'b'),
        buildBlock(
            id: 'a',
            type: 'blockquote',
            parentId: 'root',
            nextSiblingId: 'b',
            firstChildId: 'a1',
            lastChildId: 'a1'),
        buildBlock(
            id: 'a1',
            type: 'paragraph',
            parentId: 'a',
            inlineContent: inlineContent(const [])),
        buildBlock(
            id: 'b',
            type: 'paragraph',
            parentId: 'root',
            prevSiblingId: 'a',
            inlineContent: inlineContent(const [])),
      ]);
      expect(_ids(iterateBlocksInDocumentOrder(d)), ['root', 'a', 'a1', 'b']);
    });

    test('walks a long flat chain in linear time', () {
      const n = 10000;
      final blocks = [
        buildBlock(
            id: 'root',
            type: 'doc',
            firstChildId: 'p0',
            lastChildId: 'p${n - 1}'),
        for (var i = 0; i < n; i++)
          buildBlock(
            id: 'p$i',
            type: 'paragraph',
            parentId: 'root',
            prevSiblingId: i > 0 ? 'p${i - 1}' : null,
            nextSiblingId: i < n - 1 ? 'p${i + 1}' : null,
            inlineContent: inlineContent(const []),
          ),
      ];
      final sw = Stopwatch()..start();
      expect(
          iterateBlocksInDocumentOrder(
                  buildDocument(rootId: 'root', blocks: blocks))
              .length,
          n + 1); // (no implicit final section)
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });

    test(
        'yields the root, its final section and the one empty paragraph of a '
        'childless doc',
        () {},
        skip: 'Accepted divergence: no implicit final section / no creator-'
            'written paragraph in a childless fixture doc');
  });

  group('iterateLeafBlocksInDocumentOrder', () {
    test(
        'yields only leaf blocks (no firstChildId) in document order, '
        'skipping containers', () {
      final d = buildDocument(rootId: 'root', blocks: [
        buildBlock(
            id: 'root', type: 'doc', firstChildId: 'a', lastChildId: 'b'),
        buildBlock(
            id: 'a',
            type: 'section',
            parentId: 'root',
            nextSiblingId: 'b',
            firstChildId: 'a1',
            lastChildId: 'a1'),
        buildBlock(
            id: 'a1',
            type: 'paragraph',
            parentId: 'a',
            inlineContent: inlineContent(const [])),
        buildBlock(
            id: 'b',
            type: 'paragraph',
            parentId: 'root',
            prevSiblingId: 'a',
            inlineContent: inlineContent(const [])),
      ]);
      expect(_ids(iterateLeafBlocksInDocumentOrder(d)), ['a1', 'b']);
    });
  });

  // ---- document-order-all-trees.test.ts ----
  group('iterateAllBlocksInDocumentOrder', () {
    List<Block> mainP(String t) => [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([text(t)])),
        ];

    State threeTree() => buildDocument(
          rootId: 'doc',
          blocks: mainP('main'),
          embedContents: [
            buildBlock(
                id: 'fn',
                type: 'body-container',
                firstChildId: 'fnp',
                lastChildId: 'fnp'),
            buildBlock(
                id: 'fnp',
                type: 'paragraph',
                parentId: 'fn',
                inlineContent: inlineContent([text('note')])),
          ],
          templateContents: [
            buildBlock(
                id: 'hd',
                type: 'body-container',
                firstChildId: 'hdp',
                lastChildId: 'hdp'),
            buildBlock(
                id: 'hdp',
                type: 'paragraph',
                parentId: 'hd',
                inlineContent: inlineContent([text('hdr')])),
          ],
        );

    test(
        'yields the main tree, then embed bodies, then template bodies (in '
        'document order)', () {
      expect(_ids(iterateAllBlocksInDocumentOrder(threeTree())),
          ['doc', 'p', 'fn', 'fnp', 'hd', 'hdp']);
    });

    test(
        'the single-tree iterator stays MAIN-TREE-ONLY (the body trees are '
        'NOT yielded)', () {
      expect(_ids(iterateBlocksInDocumentOrder(threeTree())), ['doc', 'p']);
    });

    test('equals the single-tree walk when there are no embed/template bodies',
        () {
      final d = buildDocument(rootId: 'doc', blocks: mainP('only'));
      expect(_ids(iterateAllBlocksInDocumentOrder(d)),
          _ids(iterateBlocksInDocumentOrder(d)));
    });

    test('enumerates MULTIPLE embed roots, each with a fresh active-path guard',
        () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: mainP('m'),
        embedContents: [
          buildBlock(
              id: 'fn1',
              type: 'body-container',
              firstChildId: 'fn1p',
              lastChildId: 'fn1p'),
          buildBlock(
              id: 'fn1p',
              type: 'paragraph',
              parentId: 'fn1',
              inlineContent: inlineContent([text('1')])),
          buildBlock(
              id: 'fn2',
              type: 'body-container',
              firstChildId: 'fn2p',
              lastChildId: 'fn2p'),
          buildBlock(
              id: 'fn2p',
              type: 'paragraph',
              parentId: 'fn2',
              inlineContent: inlineContent([text('2')])),
        ],
      );
      final got = _ids(iterateAllBlocksInDocumentOrder(d));
      expect(got.sublist(0, 2), ['doc', 'p']);
      expect(got.toSet(), {'doc', 'p', 'fn1', 'fn1p', 'fn2', 'fn2p'});
      expect(got, hasLength(6));
      expect(got.indexOf('fn1p'), got.indexOf('fn1') + 1);
      expect(got.indexOf('fn2p'), got.indexOf('fn2') + 1);
    });

    test(
        'descends into nested body children (depth-first within each body '
        'subtree)', () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: mainP('m'),
        embedContents: [
          buildBlock(
              id: 'fn',
              type: 'body-container',
              firstChildId: 'a',
              lastChildId: 'b'),
          buildBlock(
              id: 'a',
              type: 'paragraph',
              parentId: 'fn',
              nextSiblingId: 'b',
              inlineContent: inlineContent([text('a')])),
          buildBlock(
              id: 'b',
              type: 'paragraph',
              parentId: 'fn',
              prevSiblingId: 'a',
              inlineContent: inlineContent([text('b')])),
        ],
      );
      expect(_ids(iterateAllBlocksInDocumentOrder(d)),
          ['doc', 'p', 'fn', 'a', 'b']);
    });
  });
}
