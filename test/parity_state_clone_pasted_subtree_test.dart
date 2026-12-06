// Port of `packages/core/src/state/clone-pasted-subtree.test.ts`.
//
// Accepted divergences (the Dart read model has no implicit paragraphs):
// - a leaf footnote body keeps its own inline content (upstream reads it as
//   the body's implicit leading paragraph, cloning body + paragraph), so each
//   such body clones as ONE embed-content block here;
// - a section ending in a container gets no terminating ¶, and an empty
//   container clones childless.
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/clone_pasted_subtree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _b = BlockId.new;

/// The first inline item of a cloned body: its own (leaf body) or its first
/// child paragraph's.
InlineItem? bodyFirstItem(Map<BlockId, Block> embedContents, BlockId bodyId) {
  final body = embedContents[bodyId];
  if (body == null) return null;
  final first = body.firstChildId;
  final holder = first == null ? body : embedContents[first];
  final items = holder?.inlineContent?.items;
  return items == null || items.isEmpty ? null : items.first;
}

String? textOf(InlineItem? i) => i is TextItem ? i.text : null;

State onePara(String id, List<InlineItem> items,
        {Map<String, dynamic>? attrs, String type = 'paragraph'}) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: id, lastChildId: id),
      buildBlock(
          id: id,
          type: type,
          attrs: attrs,
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

void main() {
  group('clonePastedSubtree — basic single-leaf clone', () {
    test('clones a single leaf block with text content', () {
      final src =
          onePara('p', [text('hello world')], attrs: {'textAlign': 'left'});
      final result =
          clonePastedSubtree(src, _b('p'), createTestAllocator('clone'));
      expect(result.rootId, 'clone-0');
      expect(result.blocks.length, 1);
      final r = result.blocks[_b('clone-0')]!;
      expect(r.id, 'clone-0');
      expect(r.type, 'paragraph');
      expect(r.attrs, {'textAlign': 'left'});
      expect(r.parentId, isNull);
      expect(r.prevSiblingId, isNull);
      expect(r.nextSiblingId, isNull);
      expect(r.firstChildId, isNull);
      expect(r.lastChildId, isNull);
      expect(r.inlineContent!.items, hasLength(1));
      expect(textOf(r.inlineContent!.items[0]), 'hello world');
    });
  });

  group('clonePastedSubtree — tree shapes', () {
    test('clones a parent with two children, mapping all internal refs', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p1',
            lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'section',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('first')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'section',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('second')])),
      ]);
      final result =
          clonePastedSubtree(src, _b('section'), createTestAllocator('c'));
      expect(result.blocks.length, 3);
      final sec = result.blocks[result.rootId]!;
      expect(sec.type, 'section');
      expect(sec.parentId, isNull);
      expect(sec.firstChildId, isNotNull);
      expect(sec.lastChildId, isNotNull);
      expect(sec.firstChildId, isNot(sec.lastChildId));
      final p1 = result.blocks[sec.firstChildId]!;
      final p2 = result.blocks[sec.lastChildId]!;
      expect(p1.type, 'paragraph');
      expect(p1.parentId, result.rootId);
      expect(p1.nextSiblingId, p2.id);
      expect(p1.prevSiblingId, isNull);
      expect(textOf(p1.inlineContent!.items[0]), 'first');
      expect(p2.parentId, result.rootId);
      expect(p2.prevSiblingId, p1.id);
      expect(p2.nextSiblingId, isNull);
      expect(textOf(p2.inlineContent!.items[0]), 'second');
    });

    test('clones a deeply nested tree (3+ levels)', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'table',
            lastChildId: 'table'),
        buildBlock(
            id: 'table',
            type: 'blockquote',
            parentId: 'section',
            firstChildId: 'i1',
            lastChildId: 'i2'),
        buildBlock(
            id: 'i1',
            type: 'list-item',
            parentId: 'table',
            nextSiblingId: 'i2',
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'i2',
            type: 'list-item',
            parentId: 'table',
            prevSiblingId: 'i1',
            inlineContent: inlineContent([text('b')])),
      ]);
      final result =
          clonePastedSubtree(src, _b('section'), createTestAllocator('c'));
      // section + blockquote + i1 + i2 (upstream adds the section's
      // terminating ¶ — divergence).
      expect(result.blocks.length, 4);
      final sec = result.blocks[result.rootId]!;
      final list = result.blocks[sec.firstChildId]!;
      expect(list.type, 'blockquote');
      expect(list.parentId, result.rootId);
      final i1 = result.blocks[list.firstChildId]!;
      expect(i1.type, 'list-item');
      expect(textOf(i1.inlineContent!.items[0]), 'a');
      expect(i1.parentId, sec.firstChildId);
      final i2 = result.blocks[i1.nextSiblingId]!;
      expect(textOf(i2.inlineContent!.items[0]), 'b');
      expect(i2.prevSiblingId, i1.id);
    });

    test('clones a single-child tree (firstChildId === lastChildId)', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p_only',
            lastChildId: 'p_only'),
        buildBlock(
            id: 'p_only',
            type: 'paragraph',
            parentId: 'section',
            inlineContent: inlineContent([text('alone')])),
      ]);
      final result =
          clonePastedSubtree(src, _b('section'), createTestAllocator('c'));
      expect(result.blocks.length, 2);
      final sec = result.blocks[result.rootId]!;
      expect(sec.firstChildId, sec.lastChildId);
      final only = result.blocks[sec.firstChildId]!;
      expect(textOf(only.inlineContent!.items[0]), 'alone');
      expect(only.prevSiblingId, isNull);
      expect(only.nextSiblingId, isNull);
    });

    test('clones an empty container (no children)', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'empty_section',
            lastChildId: 'p'),
        buildBlock(
            id: 'empty_section',
            type: 'blockquote',
            parentId: 'doc',
            nextSiblingId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'empty_section',
            inlineContent: inlineContent(const [])),
      ]);
      final result = clonePastedSubtree(
          src, _b('empty_section'), createTestAllocator('c'));
      // Divergence: no implicit empty paragraph — the container clones alone.
      expect(result.blocks.length, 1);
      final e = result.blocks[result.rootId]!;
      expect(e.type, 'blockquote');
      expect(e.inlineContent, isNull);
      expect(e.firstChildId, isNull);
      expect(e.lastChildId, isNull);
    });
  });

  group('clonePastedSubtree — embed-content cloning', () {
    test(
        "clones an embed's content block (footnote body) and rewrites "
        'contentBlockId', () {
      final src = buildDocument(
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
                text('see'),
                embed('footnote-anchor', {'contentBlockId': 'fn-body'}),
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn-body',
              type: 'footnote-body',
              inlineContent: inlineContent([text('the footnote text')])),
        ],
      );
      final result =
          clonePastedSubtree(src, _b('p1'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.embedContents.length, 1); // (upstream: body + ¶ = 2)
      final p1 = result.blocks[result.rootId]!;
      expect(p1.type, 'paragraph');
      expect(p1.inlineContent!.items, hasLength(2));
      expect(textOf(p1.inlineContent!.items[0]), 'see');
      final e = p1.inlineContent!.items[1] as EmbedItem;
      final newCb = e.properties['contentBlockId'];
      expect(newCb, isA<String>());
      expect(newCb, isNot('fn-body'));
      expect(result.blocks.containsKey(_b(newCb as String)), isFalse);
      final body = result.embedContents[_b(newCb)]!;
      expect(body.type, 'footnote-body');
      expect(textOf(bodyFirstItem(result.embedContents, _b(newCb))),
          'the footnote text');
      expect(body.parentId, isNull);
    });

    test('clones multiple embed-content references', () {
      final src = buildDocument(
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
                text('a'),
                embed('footnote-anchor', {'contentBlockId': 'fn-a'}),
                text('b'),
                embed('footnote-anchor', {'contentBlockId': 'fn-b'}),
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn-a',
              type: 'footnote-body',
              inlineContent: inlineContent([text('body a')])),
          buildBlock(
              id: 'fn-b',
              type: 'footnote-body',
              inlineContent: inlineContent([text('body b')])),
        ],
      );
      final result =
          clonePastedSubtree(src, _b('p1'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.embedContents.length, 2); // (upstream: 4)
      final items = result.blocks[result.rootId]!.inlineContent!.items;
      expect(items, hasLength(4));
      final a =
          _b((items[1] as EmbedItem).properties['contentBlockId'] as String);
      final b =
          _b((items[3] as EmbedItem).properties['contentBlockId'] as String);
      expect(a, isNot(b));
      expect(a, isNot('fn-a'));
      expect(b, isNot('fn-b'));
      expect(textOf(bodyFirstItem(result.embedContents, a)), 'body a');
      expect(textOf(bodyFirstItem(result.embedContents, b)), 'body b');
    });

    test(
        'clones nested embed-content (footnote body containing its own '
        'footnote anchor)', () {
      final src = buildDocument(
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
                embed('footnote-anchor', {'contentBlockId': 'fn-outer'})
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn-outer',
              type: 'footnote-body',
              inlineContent: inlineContent([
                embed('footnote-anchor', {'contentBlockId': 'fn-inner'})
              ])),
          buildBlock(
              id: 'fn-inner',
              type: 'footnote-body',
              inlineContent: inlineContent([text('deep')])),
        ],
      );
      final result =
          clonePastedSubtree(src, _b('p1'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.embedContents.length, 2); // (upstream: 4)
      final outerEmbed =
          result.blocks[result.rootId]!.inlineContent!.items[0] as EmbedItem;
      final outerId = _b(outerEmbed.properties['contentBlockId'] as String);
      expect(outerId, isNot('fn-outer'));
      expect(result.embedContents[outerId], isNotNull);
      final innerEmbed =
          bodyFirstItem(result.embedContents, outerId) as EmbedItem;
      final innerId = _b(innerEmbed.properties['contentBlockId'] as String);
      expect(innerId, isNot('fn-inner'));
      expect(result.embedContents[innerId], isNotNull);
      expect(textOf(bodyFirstItem(result.embedContents, innerId)), 'deep');
      expect(result.blocks.containsKey(outerId), isFalse);
      expect(result.blocks.containsKey(innerId), isFalse);
    });

    test(
        'cloned tree block lands in result.blocks, not result.embedContents '
        '(segregation)', () {
      final src = onePara('p', [text('hi')]);
      final result = clonePastedSubtree(src, _b('p'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.embedContents, isEmpty);
      expect(result.blocks.containsKey(result.rootId), isTrue);
      expect(result.embedContents.containsKey(result.rootId), isFalse);
    });

    test(
        "an embed-content block's children are also cloned into "
        'result.embedContents', () {
      final src = buildDocument(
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
                embed('footnote-anchor', {'contentBlockId': 'fn-body'})
              ])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn-body',
              type: 'footnote-body',
              firstChildId: 'fn-child',
              lastChildId: 'fn-child'),
          buildBlock(
              id: 'fn-child',
              type: 'paragraph',
              parentId: 'fn-body',
              inlineContent: inlineContent([text('inside the body')])),
        ],
      );
      final result =
          clonePastedSubtree(src, _b('p1'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.embedContents.length, 2);
      final e =
          result.blocks[result.rootId]!.inlineContent!.items[0] as EmbedItem;
      final bodyId = _b(e.properties['contentBlockId'] as String);
      final body = result.embedContents[bodyId]!;
      expect(body.firstChildId, isNotNull);
      final child = result.embedContents[body.firstChildId]!;
      expect(child.type, 'paragraph');
      expect(child.parentId, bodyId);
      expect(textOf(child.inlineContent!.items[0]), 'inside the body');
    });
  });

  group('clonePastedSubtree — block-level invariants', () {
    test('does not mutate the source state', () {
      final src = onePara('p', [text('hello')]);
      final beforeP = getBlock(src, _b('p'));
      final beforeDoc = getBlock(src, _b('doc'));
      clonePastedSubtree(src, _b('p'), createTestAllocator('c'));
      expect(identical(getBlock(src, _b('p')), beforeP), isTrue);
      expect(identical(getBlock(src, _b('doc')), beforeDoc), isTrue);
      expect(getBlock(src, _b('c-0')), isNull);
    });

    test(
        'the cloned root has parentId/sibling pointers all null, even when '
        'the source did not', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            nextSiblingId: 'p3',
            inlineContent: inlineContent([text('b')])),
        buildBlock(
            id: 'p3',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p2',
            inlineContent: inlineContent([text('c')])),
      ]);
      final result =
          clonePastedSubtree(src, _b('p2'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      final p2 = result.blocks[result.rootId]!;
      expect(p2.parentId, isNull);
      expect(p2.prevSiblingId, isNull);
      expect(p2.nextSiblingId, isNull);
      expect(textOf(p2.inlineContent!.items[0]), 'b');
    });

    test(
        'preserves type, attrs, text content, and embed properties exactly '
        '(excluding rewritten contentBlockId)', () {
      final src = onePara(
        'li',
        [
          text('hello', {'bold': true, 'color': 'red'}),
          embed('image', {'src': 'img.png', 'width': 200},
              {'link': 'https://example.com'}),
        ],
        type: 'list-item',
        attrs: {
          'level': 2,
          'ordered': true,
          'custom': {'meta': 'x'}
        },
      );
      final result =
          clonePastedSubtree(src, _b('li'), createTestAllocator('c'));
      final li = result.blocks[result.rootId]!;
      expect(li.type, 'list-item');
      expect(li.attrs, {
        'level': 2,
        'ordered': true,
        'custom': {'meta': 'x'}
      });
      final items = li.inlineContent!.items;
      expect(textOf(items[0]), 'hello');
      expect(items[0].attrs, {'bold': true, 'color': 'red'});
      final img = items[1] as EmbedItem;
      expect(img.embedType, 'image');
      expect(img.properties, {'src': 'img.png', 'width': 200});
      expect(img.attrs, {'link': 'https://example.com'});
    });

    test(
        'all internal references in the result point to ids in '
        'result.blocks or result.embedContents (no leaked source ids)', () {
      final src = buildDocument(
        rootId: 'doc',
        blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'section',
              lastChildId: 'section'),
          buildBlock(
              id: 'section',
              type: 'section',
              parentId: 'doc',
              firstChildId: 'p1',
              lastChildId: 'p2'),
          buildBlock(
              id: 'p1',
              type: 'paragraph',
              parentId: 'section',
              nextSiblingId: 'p2',
              inlineContent: inlineContent([
                text('first'),
                embed('footnote-anchor', {'contentBlockId': 'fn'})
              ])),
          buildBlock(
              id: 'p2',
              type: 'paragraph',
              parentId: 'section',
              prevSiblingId: 'p1',
              inlineContent: inlineContent([text('second')])),
        ],
        embedContents: [
          buildBlock(
              id: 'fn',
              type: 'footnote-body',
              inlineContent: inlineContent([text('footnote text')])),
        ],
      );
      final result =
          clonePastedSubtree(src, _b('section'), createTestAllocator('c'));
      expect(result.blocks.length, 3);
      expect(result.embedContents.length, 1); // (upstream: 2)
      final allIds = {...result.blocks.keys, ...result.embedContents.keys};
      for (final b in [
        ...result.blocks.values,
        ...result.embedContents.values
      ]) {
        for (final ref in [
          b.parentId,
          b.prevSiblingId,
          b.nextSiblingId,
          b.firstChildId,
          b.lastChildId
        ]) {
          if (ref != null) expect(allIds.contains(ref), isTrue);
        }
        for (final item in b.inlineContent?.items ?? const <InlineItem>[]) {
          if (item is EmbedItem) {
            final cb = item.properties['contentBlockId'];
            if (cb is String) expect(allIds.contains(_b(cb)), isTrue);
          }
        }
      }
    });
  });

  group('clonePastedSubtree — edge cases', () {
    test('clones a leaf with empty inlineContent.items', () {
      final result = clonePastedSubtree(
          onePara('p', const []), _b('p'), createTestAllocator('c'));
      expect(result.blocks.length, 1);
      expect(result.blocks[result.rootId]!.inlineContent!.items, isEmpty);
    });

    test('clones an embed item without a contentBlockId (no recursion needed)',
        () {
      final result = clonePastedSubtree(
          onePara('p', [
            embed('image', {'src': 'x.png'})
          ]),
          _b('p'),
          createTestAllocator('c'));
      expect(result.blocks.length, 1);
      final item =
          result.blocks[result.rootId]!.inlineContent!.items[0] as EmbedItem;
      expect(item.embedType, 'image');
      expect(item.properties, {'src': 'x.png'});
    });

    test('each clonePastedSubtree call uses fresh allocator-produced ids', () {
      final src = onePara('p', [text('hi')]);
      final r1 = clonePastedSubtree(src, _b('p'), createTestAllocator('first'));
      final r2 =
          clonePastedSubtree(src, _b('p'), createTestAllocator('second'));
      expect(r1.rootId, 'first-0');
      expect(r2.rootId, 'second-0');
      expect(r1.rootId, isNot(r2.rootId));
    });
  });

  group('clonePastedSubtree — error cases', () {
    Matcher throwsMatching(String pattern) =>
        throwsA(predicate((e) => RegExp(pattern).hasMatch('$e')));

    test('throws when sourceRootId is not in sourceState.blocks', () {
      expect(
          () => clonePastedSubtree(onePara('p', [text('hi')]), _b('missing'),
              createTestAllocator('c')),
          throwsMatching(r'source root ".+" not found'));
    });

    test("throws when an embed's contentBlockId references a missing block",
        () {
      expect(
          () => clonePastedSubtree(
              onePara('p', [
                embed('footnote-anchor', {'contentBlockId': 'ghost'})
              ]),
              _b('p'),
              createTestAllocator('c')),
          throwsMatching(r'block ".+" not found'));
    });

    test(
        'throws when the allocator returns a colliding id (already exists in '
        'source state)', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'c-0'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'c-0',
            inlineContent: inlineContent([text('hello')])),
        buildBlock(
            id: 'c-0',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p',
            inlineContent: inlineContent(const [])),
      ]);
      expect(() => clonePastedSubtree(src, _b('p'), createTestAllocator('c')),
          throwsMatching(r'allocator returned a colliding id "c-0"'));
    });
  });

  group('clonePastedSubtree — id-collision check namespace (S-B4)', () {
    State sourceFixture() => onePara('p', [text('x')]);

    test(
        'checks newly-allocated ids against the DESTINATION namespace, not '
        'the source', () {
      final dest = buildDocument(rootId: 'root', blocks: [
        buildBlock(
            id: 'root',
            type: 'document',
            firstChildId: 'clone-0',
            lastChildId: 'clone-0'),
        buildBlock(
            id: 'clone-0',
            type: 'paragraph',
            parentId: 'root',
            inlineContent: inlineContent(const [])),
      ]);
      expect(
          () => clonePastedSubtree(
              sourceFixture(), _b('p'), createTestAllocator('clone'),
              destinationDocument: dest),
          throwsA(predicate((e) => '$e'.contains('colliding id "clone-0"'))));
    });

    test(
        'same-document clone (no destination arg) defaults to source and '
        'still works', () {
      final result = clonePastedSubtree(
          sourceFixture(), _b('p'), createTestAllocator('clone'));
      expect(result.rootId, 'clone-0');
      expect(result.blocks.length, 1);
    });
  });

  group("clonePastedSubtree — bookmarks (Word's paste rule)", () {
    State source() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'section',
              lastChildId: 'section'),
          buildBlock(
              id: 'section',
              type: 'section',
              parentId: 'doc',
              firstChildId: 'h',
              lastChildId: 'p'),
          buildBlock(
              id: 'h',
              type: 'heading',
              parentId: 'section',
              nextSiblingId: 'p',
              attrs: {'level': 1},
              inlineContent: inlineContent([
                embed('bookmark-start', {'bookmarkId': 'b'}),
                text('Title'),
                embed('bookmark-end', {'bookmarkId': 'b'}),
              ])),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'section',
              prevSiblingId: 'h',
              inlineContent: inlineContent([
                text('see '),
                embed(
                    'cross-reference', {'bookmarkId': 'b', 'refMode': 'text'}),
              ])),
        ]);
    List<String> kinds(Block? b) => [
          for (final i in b?.inlineContent?.items ?? const <InlineItem>[])
            i is EmbedItem ? i.embedType : (i as TextItem).text
        ];
    Block? byType(Map<BlockId, Block> blocks, String type) =>
        blocks.values.where((b) => b.type == type).firstOrNull;

    test(
        'a copy within the document drops the bookmark (its original is '
        'live); the field keeps its id', () {
      final r = clonePastedSubtree(
          source(), _b('section'), createTestAllocator('clone'));
      expect(kinds(byType(r.blocks, 'heading')), ['Title']);
      final field =
          byType(r.blocks, 'paragraph')!.inlineContent!.items[1] as EmbedItem;
      expect(field.properties, {'bookmarkId': 'b', 'refMode': 'text'});
    });

    test(
        'a destination with no live pair of the id (cut + paste, another '
        'document) keeps the bookmark', () {
      final empty = onePara('q', [text('x')]);
      final r = clonePastedSubtree(
          source(), _b('section'), createTestAllocator('clone'),
          destinationDocument: empty);
      expect(kinds(byType(r.blocks, 'heading')),
          ['bookmark-start', 'Title', 'bookmark-end']);
    });
  });
}
