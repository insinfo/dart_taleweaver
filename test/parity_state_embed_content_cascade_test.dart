// Port of `packages/core/src/state/embed-content-cascade.test.ts`.
//
// Divergences: a raw "bypass" write deletes the body from the TwDoc map (no
// Yjs registry), and a leaf body keeps its own inline content (upstream names
// the body's implicit first paragraph as the body-tree anchor owner).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/clone_pasted_subtree.dart';
import 'package:taleweaver/src/core/state/embed_content_cascade.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _b = BlockId.new;

Matcher throwsMatching(String pattern) =>
    throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

/// doc > [p1(items)] (+ optional p2(items2)).
State doc1(List<InlineItem> items,
        {List<InlineItem>? p2,
        List<Block>? embedContents,
        List<Block>? templateContents}) =>
    buildDocument(
      rootId: 'doc',
      blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'p1',
            lastChildId: p2 == null ? 'p1' : 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: p2 == null ? null : 'p2',
            inlineContent: inlineContent(items)),
        if (p2 != null)
          buildBlock(
              id: 'p2',
              type: 'paragraph',
              parentId: 'doc',
              prevSiblingId: 'p1',
              inlineContent: inlineContent(p2)),
      ],
      embedContents: embedContents,
      templateContents: templateContents,
    );

Block body(String id, List<InlineItem> items, [String type = 'fn-body']) =>
    buildBlock(id: id, type: type, inlineContent: inlineContent(items));

InlineItem anchor(String cb) => embed('fn-anchor', {'contentBlockId': cb});

void main() {
  group('assertNoOrphanedEmbedContent', () {
    group('happy paths', () {
      test('no-throw on a state with no EmbedItems at all', () {
        expect(
            () => assertNoOrphanedEmbedContent(doc1([text('hello')]), 'test'),
            returnsNormally);
      });

      test(
          'no-throw on a valid footnote anchor (EmbedItem -> existing '
          'embedContent root)', () {
        final d = doc1([
          text('hello'),
          anchor('fn-body-1')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'test'), returnsNormally);
      });

      test(
          'no-throw when the EmbedItem has no contentBlockId (inline-data embed)',
          () {
        final d = doc1([text('a'), embed('hard-break', {})]);
        expect(() => assertNoOrphanedEmbedContent(d, 'test'), returnsNormally);
      });

      test('no-throw on a valid nested embed (footnote inside a footnote)', () {
        final d = doc1([
          anchor('outer')
        ], embedContents: [
          body('outer', [anchor('inner')]),
          body('inner', [text('deep')]),
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'test'), returnsNormally);
      });

      test('no-throw on a valid EmbedItem in a templateContents body', () {
        final d = doc1([
          text('body')
        ], templateContents: [
          body('header-1', [anchor('header-fn')], 'header-template'),
        ], embedContents: [
          body('header-fn', [text('h-note')]),
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'test'), returnsNormally);
      });
    });

    group('negative paths (synthesized orphans)', () {
      test(
          "throws when an EmbedItem's contentBlockId references a missing "
          'embedContent root', () {
        final d = doc1([anchor('missing-id')]);
        expect(() => assertNoOrphanedEmbedContent(d, 'test-op'),
            throwsMatching('test-op'));
        expect(() => assertNoOrphanedEmbedContent(d, 'test-op'),
            throwsMatching('missing-id'));
        expect(() => assertNoOrphanedEmbedContent(d, 'test-op'),
            throwsMatching('p1'));
      });

      test(
          'throws when a nested EmbedItem (inside an embedContent body) '
          'references a missing root', () {
        final d = doc1([
          anchor('outer')
        ], embedContents: [
          body('outer', [anchor('gone')])
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'nested-test'),
            throwsMatching('gone'));
      });

      test(
          "throws when a templateContents body's EmbedItem references a "
          'missing root', () {
        final d = doc1([
          text('body')
        ], templateContents: [
          body('header-1', [anchor('missing-header-fn')], 'header-template'),
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'template-test'),
            throwsMatching('missing-header-fn'));
      });
    });

    group('integration via real ops', () {
      test('passes after removeBlock cascade-deletes the embedContent body',
          () {
        final d = doc1([
          text('anchor'),
          anchor('fn-body-1')
        ], p2: [
          text('after')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        expect(() => assertNoOrphanedEmbedContent(d, 'pre'), returnsNormally);
        final result = removeBlock(d, _b('p1'));
        expect(() => assertNoOrphanedEmbedContent(result.state, 'post'),
            returnsNormally);
      });

      test("passes after a typing op that doesn't touch embeds", () {
        final d = doc1([
          text('hello'),
          anchor('fn-body-1')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        final result = insertText(d, createPosition(_b('p1'), 0), 'X', {});
        expect(() => assertNoOrphanedEmbedContent(result.state, 'insertText'),
            returnsNormally);
        expect(getBlock(result.state, _b('p1'))!.inlineContent!.items[0],
            isA<TextItem>());
      });
    });

    group('bypass detection (simulate the failure mode)', () {
      State withBody() => doc1([
            anchor('fn-body-1')
          ], embedContents: [
            body('fn-body-1', [text('note')])
          ]);

      test(
          'throws when an embedContent root is removed without removing its '
          'anchor (via direct call on the bad state)', () {
        final document = withBody();
        expect(() => assertNoOrphanedEmbedContent(document, 'pre'),
            returnsNormally);
        final doc = document.doc;
        doc.transact(() => doc.deleteEmbedContent('fn-body-1'));
        final bad = freshDocumentFromDoc(document);
        expect(() => assertNoOrphanedEmbedContent(bad, 'bypass-op'),
            throwsMatching('fn-body-1'));
        expect(() => assertNoOrphanedEmbedContent(bad, 'bypass-op'),
            throwsMatching('bypass-op'));
      });

      test(
          'auto-fires from applyOperation when a transaction would leave the '
          'state with an orphan', () {
        final document = withBody();
        expect(
            () => applyOperation(
                document, (doc) => doc.deleteEmbedContent('fn-body-1')),
            throwsMatching('fn-body-1'));
      });
    });
  });

  group('assertNoSharedEmbedContent', () {
    group('happy paths', () {
      test('no-throw on a state with no EmbedItems at all', () {
        expect(() => assertNoSharedEmbedContent(doc1([text('hello')]), 'test'),
            returnsNormally);
      });

      test(
          'no-throw on a valid 1:1 anchor->body state (single anchor owns its '
          'body)', () {
        final d = doc1([
          anchor('fn-a')
        ], p2: [
          anchor('fn-b')
        ], embedContents: [
          body('fn-a', [text('a')]),
          body('fn-b', [text('b')]),
        ]);
        expect(() => assertNoSharedEmbedContent(d, 'test'), returnsNormally);
      });

      test(
          'no-throw when the EmbedItem has no contentBlockId (inline-data embed)',
          () {
        final d = doc1([embed('hard-break', {}), embed('hard-break', {})]);
        expect(() => assertNoSharedEmbedContent(d, 'test'), returnsNormally);
      });

      test('no-throw on a valid nested embed (distinct bodies at each level)',
          () {
        final d = doc1([
          anchor('outer')
        ], embedContents: [
          body('outer', [anchor('inner')]),
          body('inner', [text('deep')]),
        ]);
        expect(() => assertNoSharedEmbedContent(d, 'test'), returnsNormally);
      });
    });

    group('negative paths (synthesized shared bodies)', () {
      test(
          'throws naming both owning blocks + the contentBlockId when two '
          'anchors in different blocks share one body', () {
        final d = doc1([
          anchor('shared')
        ], p2: [
          anchor('shared')
        ], embedContents: [
          body('shared', [text('body')])
        ]);
        for (final p in ['share-op', 'shared', 'p1', 'p2']) {
          expect(() => assertNoSharedEmbedContent(d, 'share-op'),
              throwsMatching(p));
        }
      });

      test('throws when two anchors WITHIN the same block share one body', () {
        final d = doc1([
          anchor('shared'),
          text(' and '),
          anchor('shared')
        ], embedContents: [
          body('shared', [text('body')])
        ]);
        for (final p in ['same-block-op', 'shared', 'p1']) {
          expect(() => assertNoSharedEmbedContent(d, 'same-block-op'),
              throwsMatching(p));
        }
      });

      test(
          'throws when a body is shared across a body-tree anchor and a '
          'main-tree anchor', () {
        final d = doc1([
          anchor('shared')
        ], embedContents: [
          body('outer', [anchor('shared')]),
          body('shared', [text('body')]),
        ]);
        for (final p in ['cross-tree-op', 'shared', 'p1', 'outer']) {
          expect(() => assertNoSharedEmbedContent(d, 'cross-tree-op'),
              throwsMatching(p));
        }
      });
    });

    group('integration via real paste (clonePastedSubtree)', () {
      test(
          'a pasted anchor gets its own distinct body — no sharing after paste',
          () {
        final source = doc1([
          text('anchor'),
          anchor('fn-body-1')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        final cloned =
            clonePastedSubtree(source, _b('p1'), createTestAllocator('paste'));
        final clonedEmbed = cloned.blocks[cloned.rootId]!.inlineContent!.items
            .whereType<EmbedItem>()
            .first;
        final cb = clonedEmbed.properties['contentBlockId'];
        expect(cb, isA<String>());
        expect(cb, isNot('fn-body-1'));
        expect(cloned.embedContents.containsKey(_b(cb as String)), isTrue);

        final combined = doc1([
          text('anchor'),
          anchor('fn-body-1')
        ], p2: [
          text('anchor'),
          anchor(cb)
        ], embedContents: [
          body('fn-body-1', [text('note')]),
          body(cb, [text('note')]),
        ]);
        expect(() => assertNoSharedEmbedContent(combined, 'paste'),
            returnsNormally);
      });
    });

    group('scope-down (dirtyIds fast path)', () {
      test(
          'a plain insertText op (no embed in the dirty block) does not throw '
          'and leaves a separate valid embed untouched', () {
        final d = doc1([
          text('plain')
        ], p2: [
          text('has-embed'),
          anchor('fn-body-1')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        final result = insertText(d, createPosition(_b('p1'), 0), 'X', {});
        expect(
            () => assertNoSharedEmbedContent(result.state, 'insertText',
                dirtyIds: result.dirtyIds),
            returnsNormally);
        final e = getBlock(result.state, _b('p2'))!
            .inlineContent!
            .items
            .whereType<EmbedItem>()
            .first;
        expect(e.properties['contentBlockId'], 'fn-body-1');
      });

      test(
          'passes when the op IS embed-touching but introduces no duplicate '
          '(full sweep path, clean)', () {
        final d = doc1([
          anchor('fn-body-1')
        ], embedContents: [
          body('fn-body-1', [text('note')])
        ]);
        expect(
            () => assertNoSharedEmbedContent(d, 'embed-touching',
                dirtyIds: {_b('p1')}),
            returnsNormally);
      });

      test(
          'fires from the full sweep even via the dirtyIds path when a dirty '
          'block introduces a duplicate', () {
        final d = doc1([
          anchor('shared')
        ], p2: [
          anchor('shared')
        ], embedContents: [
          body('shared', [text('body')])
        ]);
        expect(
            () => assertNoSharedEmbedContent(d, 'dup-op', dirtyIds: {_b('p2')}),
            throwsMatching('shared'));
      });
    });
  });
}
