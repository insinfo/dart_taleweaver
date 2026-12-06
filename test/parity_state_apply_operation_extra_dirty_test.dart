// Port of `packages/core/src/state/apply-operation-extra-dirty.test.ts` and
// `packages/core/src/state/assert-same-tree.test.ts`.
import 'package:taleweaver/src/core/state/assert_same_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

State singleBlockDocument() => buildDocument(rootId: 'root', blocks: [
      buildBlock(
          id: 'root', type: 'doc', firstChildId: 'p1', lastChildId: 'p1'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'root',
          inlineContent: inlineContent(const [])),
    ]);

// Two trees: a main doc (doc > p) and a header body (hdr-root > hdr-c1, hdr-c2).
State buildMixed() => buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('body')])),
      ],
      templateContents: [
        buildBlock(
            id: 'hdr-root',
            type: 'header',
            firstChildId: 'hdr-c1',
            lastChildId: 'hdr-c2'),
        buildBlock(
            id: 'hdr-c1',
            type: 'paragraph',
            parentId: 'hdr-root',
            nextSiblingId: 'hdr-c2',
            inlineContent: inlineContent([text('alpha')])),
        buildBlock(
            id: 'hdr-c2',
            type: 'paragraph',
            parentId: 'hdr-root',
            prevSiblingId: 'hdr-c1',
            inlineContent: inlineContent([text('beta')])),
      ],
    );

void main() {
  group('applyOperation extra-dirty return channel', () {
    test(
        'unions ids returned by fn into dirtyIds even when the txn touched '
        'no blocks', () {
      final document = singleBlockDocument();
      final extra = <BlockId>{const BlockId('p1')};
      final result = applyOperation(document, (doc) {
        // Mutate a NON-block-tree map (mirrors a listDefs-only write).
        doc.listDefs['L1'] = <String, dynamic>{};
        return extra as dynamic;
      });
      expect(result.dirtyIds.contains(const BlockId('p1')), isTrue);
      expect(identical(result.document, document), isFalse);
    });

    test(
        'still short-circuits when fn returns no extra ids and touches nothing',
        () {
      final document = singleBlockDocument();
      final result = applyOperation(document, (_) {});
      expect(result.dirtyIds, isEmpty);
      expect(identical(result.document, document), isTrue);
    });

    test('unions extra ids with block-tree-captured ids', () {
      final document = singleBlockDocument();
      final result = applyOperation(document, (doc) {
        // writeBlockType → captured as dirty p1 by the txn.
        updateBlockField(doc, const BlockId('p1'), BlockFields.type, 'heading');
        return <BlockId>{const BlockId('root')} as dynamic;
      });
      expect(result.dirtyIds.contains(const BlockId('p1')), isTrue);
      expect(result.dirtyIds.contains(const BlockId('root')), isTrue);
    });
  });

  group('assertSameTree (dev-only single-tree invariant)', () {
    test('does not throw when every neighbor id resolves to the expected kind',
        () {
      final document = buildMixed();
      expect(
          () => assertNeighborsInTree(
                document,
                ResolvedBlockKind.template,
                const [BlockId('hdr-root'), BlockId('hdr-c2')],
                'splitBlockAtPosition',
              ),
          returnsNormally);
    });

    test('does not throw on a pure main-tree neighbor set', () {
      final document = buildMixed();
      expect(
          () => assertNeighborsInTree(document, ResolvedBlockKind.main,
              const [BlockId('doc'), BlockId('p')], 'mergeAdjacentBlocks'),
          returnsNormally);
    });

    test(
        'throws when a neighbor id belongs to a DIFFERENT tree (cross-tree '
        'write)', () {
      final document = buildMixed();
      expect(
          () => assertNeighborsInTree(
                document,
                ResolvedBlockKind.template,
                const [BlockId('hdr-c2'), BlockId('p')],
                'splitBlockAtPosition',
              ),
          throwsA(predicate((e) => '$e'.contains('splitBlockAtPosition'))));
    });

    test('throws when a neighbor id resolves to no tree at all', () {
      final document = buildMixed();
      expect(
          () => assertNeighborsInTree(
                document,
                ResolvedBlockKind.template,
                const [BlockId('hdr-c1'), BlockId('ghost')],
                'mergeAdjacentBlocks',
              ),
          throwsA(predicate((e) => '$e'.contains('mergeAdjacentBlocks'))));
    });

    test('ignores null neighbor ids (no sibling / no parent is valid)', () {
      final document = buildMixed();
      expect(
          () => assertNeighborsInTree(document, ResolvedBlockKind.template,
              const [null, BlockId('hdr-c2'), null], 'deleteRange'),
          returnsNormally);
    });
  });
}
