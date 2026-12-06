// Port of `state/ops/remove-block.test.ts` (and the skipped
// `state/ops/read-once.test.ts`).
//
// Divergence: no implicit final section — the "final section" of a
// section-less fixture is the root itself.
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

State _three() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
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
          nextSiblingId: 'p3',
          inlineContent: inlineContent(const [])),
      buildBlock(
          id: 'p3',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p2',
          inlineContent: inlineContent(const [])),
    ]);

Matcher _throwsMatching(String pattern) =>
    throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

void main() {
  group('removeBlock — middle child', () {
    test('removes the block from state.blocks', () {
      final r = removeBlock(_three(), id('p2'));
      expect(getBlock(r.document, id('p2')), isNull);
    });

    test('relinks adjacent siblings (p1.nextSiblingId, p3.prevSiblingId)', () {
      final r = removeBlock(_three(), id('p2'));
      expect(getBlock(r.document, id('p1'))!.nextSiblingId, id('p3'));
      expect(getBlock(r.document, id('p3'))!.prevSiblingId, id('p1'));
    });

    test(
        "does not change parent's firstChildId / lastChildId for a middle removal",
        () {
      final r = removeBlock(_three(), id('p2'));
      expect(getBlock(r.document, id('doc'))!.firstChildId, id('p1'));
      expect(getBlock(r.document, id('doc'))!.lastChildId, id('p3'));
    });

    test('returns dirtyIds for the removed block + adjacent siblings', () {
      final r = removeBlock(_three(), id('p2'));
      expect(r.dirtyIds, containsAll([id('p2'), id('p1'), id('p3')]));
    });
  });

  group('removeBlock — container block with children (subtree cascade)', () {
    State fixture() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'section',
              lastChildId: 'p3'),
          buildBlock(
              id: 'section',
              type: 'blockquote',
              parentId: 'doc',
              nextSiblingId: 'p3',
              firstChildId: 'p1',
              lastChildId: 'p2'),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 'section',
              nextSiblingId: 'p2',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 'p2',
              type: 'paragraph',
              parentId: 'section',
              prevSiblingId: 'p1',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 'p3',
              type: 'paragraph',
              parentId: 'doc',
              prevSiblingId: 'section',
              inlineContent: inlineContent(const [])),
        ]);

    test('deletes the named block AND its entire subtree from state.blocks',
        () {
      final r = removeBlock(fixture(), id('section'));
      expect(getBlock(r.document, id('section')), isNull);
      expect(getBlock(r.document, id('p1')), isNull);
      expect(getBlock(r.document, id('p2')), isNull);
      expect(getBlock(r.document, id('p3')), isNotNull);
      expect(getBlock(r.document, id('doc')), isNotNull);
    });

    test(
        'includes every id in the deleted subtree in dirtyIds, plus parent + sibling rewires',
        () {
      final r = removeBlock(fixture(), id('section'));
      expect(
          r.dirtyIds,
          containsAll(
              [id('section'), id('p1'), id('p2'), id('doc'), id('p3')]));
    });

    test('preserves the no-orphans invariant after a container removal', () {
      final r = removeBlock(fixture(), id('section'));
      for (final bid in ['doc', 'p3']) {
        final b = getBlock(r.document, id(bid));
        expect(b, isNotNull);
        if (id(bid) == r.document.rootId) continue;
        expect(b!.parentId, isNotNull);
        expect(getBlock(r.document, b.parentId!), isNotNull);
      }
    });
  });

  group('removeBlock — first child', () {
    test('updates parent.firstChildId when removing the first child', () {
      final r = removeBlock(_three(), id('p1'));
      expect(getBlock(r.document, id('doc'))!.firstChildId, id('p2'));
      expect(getBlock(r.document, id('doc'))!.lastChildId, id('p3'));
      expect(getBlock(r.document, id('p2'))!.prevSiblingId, isNull);
    });

    test(
        'includes the parent in dirtyIds (firstChildId changed) — boundary removal',
        () {
      final r = removeBlock(_three(), id('p1'));
      expect(r.dirtyIds, containsAll([id('p1'), id('p2'), id('doc')]));
    });
  });

  group(
      "removeBlock — the flow's last paragraph (Word: the final ¶ is never deleted — I2)",
      () {
    test(
        'removing the last child deletes its content and keeps its ¶: nothing merges',
        () {
      final d =
          buildFlowDoc(const [P('p1', 'a'), P('p2', 'b'), P('p3', 'end')]);
      final r = removeBlock(d, id('p3'));
      expect(flowShape(r.document, 'doc'), 'p1:"a" p2:"b" p3:""');
    });

    test('removing an already-empty last child changes nothing', () {
      final d = buildFlowDoc(const [P('p1', 'a'), P('p3', '')]);
      final r = removeBlock(d, id('p3'));
      expect(flowShape(r.document, 'doc'), 'p1:"a" p3:""');
      expect(r.dirtyIds, isEmpty);
    });

    test(
        "removing the only child leaves it as the document's one empty paragraph",
        () {
      final d = buildFlowDoc(const [P('p1', 'only')]);
      final r = removeBlock(d, id('p1'));
      expect(flowShape(r.document, 'doc'), 'p1:""');
      expect(getBlock(r.document, finalSectionOf(r.document)), isNotNull);
      expect(getBlock(r.document, id('doc'))!.firstChildId, id('p1'));
      expect(r.dirtyIds.contains(id('p1')), isTrue);
    });
  });

  group('removeBlock — error cases', () {
    test('throws when the block does not exist', () {
      final d = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(() => removeBlock(d, id('missing')), _throwsMatching('not found'));
    });

    test('throws when attempting to remove the document root', () {
      final d = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(() => removeBlock(d, id('doc')),
          _throwsMatching('cannot remove the document root'));
    });

    test(
        'a parentless non-root block is not in the read model (only flow-resident blocks exist)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(id: 'doc', type: 'document'),
        buildBlock(
            id: 'orphan',
            type: 'paragraph',
            inlineContent: inlineContent(const [])),
      ]);
      expect(() => removeBlock(d, id('orphan')), _throwsMatching('not found'));
    });
  });

  group('removeBlock — cascade-delete embed-content references', () {
    test('removes a referenced fn-body when its anchor block is removed', () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'p0',
              lastChildId: 'p1'),
          // Dart: a leading sibling so p1 is not the flow's only (kept) ¶.
          buildBlock(
              id: 'p0',
              type: 'paragraph',
              parentId: 'doc',
              nextSiblingId: 'p1',
              inlineContent: inlineContent(const [])),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 'doc',
              prevSiblingId: 'p0',
              inlineContent: inlineContent([
                text('hello'),
                embed('fn-anchor', {'contentBlockId': 'fn-body-1'}),
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn-body-1',
              type: 'fn-body',
              inlineContent: inlineContent([text('note')])),
        ],
      );
      expect(getEmbedContent(d, id('fn-body-1')), isNotNull);
      final r = removeBlock(d, id('p1'));
      expect(getEmbedContent(r.document, id('fn-body-1')), isNull);
      expect(r.dirtyIds.contains(id('fn-body-1')), isTrue);
    });

    test(
        'recursively removes nested embed-content references (footnote in footnote)',
        () {
      final d = buildDocument(
        rootId: 'doc',
        blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'p1',
              lastChildId: 'p1'),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([
                embed('fn-anchor', {'contentBlockId': 'outer'}),
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'outer',
              type: 'fn-body',
              inlineContent: inlineContent([
                embed('fn-anchor', {'contentBlockId': 'inner'}),
              ])),
          buildBlock(
              id: 'inner',
              type: 'fn-body',
              inlineContent: inlineContent([text('deep')])),
        ],
      );
      // p1 is the flow's last ¶: its content (the anchor) goes, cascading.
      final r = removeBlock(d, id('p1'));
      expect(getEmbedContent(r.document, id('outer')), isNull);
      expect(getEmbedContent(r.document, id('inner')), isNull);
      expect(r.dirtyIds.contains(id('outer')), isTrue);
      expect(r.dirtyIds.contains(id('inner')), isTrue);
    });
  });

  // Bookmarks (Word): upstream `removeEntity` deletes a paragraph through
  // `deleteUnits`, which keeps the markers of a bookmark it does not cover
  // ALL of at the collapse point.
  group('removeBlock — bookmark markers', () {
    EmbedItem start(String b) =>
        embed(bookmarkStartEmbedType, {'bookmarkId': b});
    EmbedItem end(String b) => embed(bookmarkEndEmbedType, {'bookmarkId': b});
    Block para(
            String pid, String? prev, String? next, List<InlineItem> items) =>
        buildBlock(
            id: pid,
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: prev,
            nextSiblingId: next,
            inlineContent: inlineContent(items));
    List<String> markers(State s, String pid) => [
          for (final it in getBlock(s, id(pid))!.inlineContent!.items)
            if (bookmarkIdOf(it) != null)
              '${(it as EmbedItem).embedType}:${bookmarkIdOf(it)}'
        ];

    test("a surviving bookmark's start marker joins the next paragraph", () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'a', lastChildId: 'b'),
        para('a', null, 'b', [text('x'), start('s'), text('y')]),
        para('b', 'a', null, [text('z'), end('s')]),
      ]);
      final r = removeBlock(d, id('a'));
      expect(getBlock(r.document, id('a')), isNull);
      expect(markers(r.document, 'b'), ['bookmark-start:s', 'bookmark-end:s']);
      expect(collectBookmarks(r.document)['s'], isNotNull);
      expect(r.dirtyIds, contains(id('b')));
    });

    test('a bookmark wholly inside the paragraph goes with it', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'a', lastChildId: 'b'),
        para('a', null, 'b', [start('s'), text('y'), end('s')]),
        para('b', 'a', null, [text('z')]),
      ]);
      final r = removeBlock(d, id('a'));
      expect(getBlock(r.document, id('a')), isNull);
      expect(markers(r.document, 'b'), isEmpty);
    });

    test(
        'before an object (no next paragraph) the paragraph stays, holding '
        'only the kept markers', () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'e'),
        para('p', null, 'a', [text('q'), start('s')]),
        para('a', 'p', 'img', [text('y'), end('s'), text('w')]),
        buildBlock(
            id: 'img',
            type: 'image',
            parentId: 'doc',
            prevSiblingId: 'a',
            nextSiblingId: 'e'),
        para('e', 'img', null, const []),
      ]);
      final r = removeBlock(d, id('a'));
      expect(getBlock(r.document, id('a'))!.inlineContent!.items, hasLength(1));
      expect(markers(r.document, 'a'), ['bookmark-end:s']);
      expect(collectBookmarks(r.document)['s'], isNotNull);
    });
  });

  group('multi-write ops read each block once (read-once.test.ts)', () {
    const reason = 'Yjs-internal: counts BlockText#toDelta reads inside Y.Doc '
        'transactions (tw_doc replaces the Yjs-backed document)';
    test('replace-all: one read for three matches in one block', () {},
        skip: reason);
    test("resolve: drops reuse the caller's snapshot (no read)", () {},
        skip: reason);
    test('deletion strike: one read however many own-insertion runs it drops',
        () {},
        skip: reason);
    test(
        'deleteComment: strips both markers from the planning snapshot (no read)',
        () {},
        skip: reason);
  });
}
