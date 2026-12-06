// Gap-fill port of `state/ops/merge-blocks.test.ts` (the rest lives in
// test/merge_convention_parity_test.dart) and
// `state/ops/merge-blocks-identity.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

Matcher _throwsMatching(String pattern) =>
    throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

void main() {
  group('mergeAdjacentBlocks — error cases (gap fill)', () {
    test(
        'throws when the left block has null inlineContent (independent of firstChildId)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 'p'),
        buildBlock(
            id: 's', type: 'section', parentId: 'doc', nextSiblingId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(
          () => mergeAdjacentBlocks(
              document, const BlockId('s'), const BlockId('p')),
          _throwsMatching(r'left block ".+" is a container'));
    });

    test('throws when the right block is a container (firstChildId set)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 's'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'p',
            firstChildId: 'inner',
            lastChildId: 'inner'),
        buildBlock(
            id: 'inner',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([text('inside')])),
      ]);
      expect(
          () => mergeAdjacentBlocks(
              document, const BlockId('p'), const BlockId('s')),
          _throwsMatching(r'right block ".+" is a container'));
    });
  });

  group('mergeAdjacentBlocks — character survival', () {
    test(
        'every character survives, LEFT and RIGHT (a merge deletes the mark only — nothing is re-minted)',
        () {},
        skip: 'Yjs-internal: relative-position survival of CRDT characters '
            '(tw_doc replaces the Yjs-backed document)');
  });
}
