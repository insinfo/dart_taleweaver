// Port of `packages/core/src/state/ops/insert-items.test.ts` and
// `insert-new-blocks.test.ts`.
//
// Divergences: the Yjs relative-position survival probes (`relAt` /
// `survives`) have no TwDoc counterpart — those cases keep their content
// assertions only. `planInsertItemsAt` is `planInsertItemsSplitInPlace`
// (it takes the live items and the per-key `customEquals` instead of reading
// the attr registry bound to the doc).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_items.dart';
import 'package:taleweaver/src/core/state/ops/insert_new_blocks.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'support/document_builders.dart';

const _p = BlockId('p');

State _oneBlock(InlineContent content) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p', type: 'paragraph', parentId: 'doc', inlineContent: content),
    ]);

List<InlineItem> _apply(State s, int offset, List<InlineItem> items,
    [Map<String, AttrEqualsFn>? customEquals]) {
  final live = getBlock(s, _p)!.inlineContent!.items;
  final plan = planInsertItemsSplitInPlace(
      _p, ResolvedBlockKind.main, live, offset, items, customEquals);
  // TS drives a raw `runTransaction` (no applyOperation invariant checks).
  s.doc.transact(() => insertItemsInTx(s.doc, plan));
  final after = freshDocument(s, {_p});
  return resolveBlock(after, _p)?.block.inlineContent?.items ?? const [];
}

/// Structural view of items for deep equality.
List<Object> _shape(List<InlineItem> items) => [
      for (final i in items)
        switch (i) {
          TextItem() => ['t', i.text, i.attrs],
          EmbedItem() => ['e', i.embedType, i.properties, i.attrs],
        }
    ];

InlineContent _threeRuns() => inlineContent([
      text('aaa', {'a': 1}),
      text('bbb', {'b': 1}),
      text('ccc', {'c': 1}),
    ]);

class _CommentAttr extends AttrInterpreter {
  @override
  String get attrKey => 'comment';
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
  @override
  bool equals(dynamic a, dynamic b) =>
      a is Map && b is Map && a.containsKey('id') && a['id'] == b['id'];
}

void main() {
  group('planInsertItemsAt + insertItemsInTx', () {
    test('boundary insert: [A,B,C] + [X] at A|B → [A, X, B, C]', () {
      expect(
          _shape(_apply(_oneBlock(_threeRuns()), 3, [
            text('X', {'x': 1})
          ])),
          _shape([
            text('aaa', {'a': 1}),
            text('X', {'x': 1}),
            text('bbb', {'b': 1}),
            text('ccc', {'c': 1}),
          ]));
    });

    test(
        'mid-run insert keeps EVERY existing character (the straddled run is '
        'not re-minted)', () {
      expect(
          _shape(_apply(_oneBlock(_threeRuns()), 4, [
            text('X', {'x': 1})
          ])),
          _shape([
            text('aaa', {'a': 1}),
            text('b', {'b': 1}),
            text('X', {'x': 1}),
            text('bb', {'b': 1}),
            text('ccc', {'c': 1}),
          ]));
    });

    test('end-of-content append and empty block', () {
      expect(
          _shape(_apply(_oneBlock(inlineContent([text('aaa')])), 3, [
            text('X', {'x': 1}),
            text('Y', {'y': 1}),
          ])),
          _shape([
            text('aaa'),
            text('X', {'x': 1}),
            text('Y', {'y': 1}),
          ]));
      expect(
          _shape(_apply(_oneBlock(inlineContent([])), 0, [
            text('X', {'x': 1})
          ])),
          _shape([
            text('X', {'x': 1})
          ]));
    });

    test('embed-adjacent insert leaves the embed untouched', () {
      final s = _oneBlock(inlineContent([
        embed('footnote-anchor', {'contentBlockId': 'fn'}),
        text('ab'),
      ]));
      expect(
          _shape(_apply(s, 1, [
            text('X', {'x': 1})
          ])),
          _shape([
            embed('footnote-anchor', {'contentBlockId': 'fn'}),
            text('X', {'x': 1}),
            text('ab'),
          ]));
    });

    test(
        'an inserted item with deep-equal attrs reads back as one run with its '
        'neighbour', () {
      final s = _oneBlock(inlineContent([
        text('a', {'k': 1})
      ]));
      expect(
          _shape(_apply(s, 1, [
            text('b', {'k': 1})
          ])),
          _shape([
            text('ab', {'k': 1})
          ]));
    });

    test(
        "registry-equal attrs are written as the neighbour's stored value "
        '(canonical storage)', () {
      final registry = AttrRegistry()..register(_CommentAttr());
      final customEquals = <String, AttrEqualsFn>{
        'comment': registry.get('comment')!.equals,
      };
      final s = withTestAttrs(
          _oneBlock(inlineContent([
            text('a', {
              'comment': {'id': 'c1', 'ts': 1}
            })
          ])),
          registry);
      expect(
          _shape(_apply(
              s,
              1,
              [
                text('b', {
                  'comment': {'id': 'c1', 'ts': 2}
                })
              ],
              customEquals)),
          _shape([
            text('ab', {
              'comment': {'id': 'c1', 'ts': 1}
            })
          ]));
      final s2 = _oneBlock(inlineContent([
        text('a', {
          'comment': {'id': 'c1', 'ts': 1}
        })
      ]));
      expect(
          _apply(s2, 1, [
            text('b', {
              'comment': {'id': 'c1', 'ts': 2}
            })
          ]),
          hasLength(2));
    });
  });

  group('insertNewBlocksInTx — materialize pre-linked new blocks (PF-0)', () {
    test(
        'writes a run of new MAIN-tree blocks with verbatim pre-linked pointers',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('x')])),
      ]);
      const f = BlockId('doc');
      final specs = [
        NewBlockSpec(
            id: const BlockId('n1'),
            kind: ResolvedBlockKind.main,
            type: 'paragraph',
            attrs: const {},
            items: [text('a')],
            parentId: f,
            prevSiblingId: _p,
            nextSiblingId: const BlockId('n2')),
        NewBlockSpec(
            id: const BlockId('n2'),
            kind: ResolvedBlockKind.main,
            type: 'paragraph',
            attrs: const {},
            items: [text('b')],
            parentId: f,
            prevSiblingId: const BlockId('n1')),
      ];
      final next = applyOperation(document, (doc) {
        insertNewBlocksInTx(doc, specs);
        doc.getBlockMap('p')!['nextSiblingId'] = 'n1';
        doc.getBlockMap('doc')!['lastChildId'] = 'n2';
      }).state;
      final n1 = resolveBlock(next, const BlockId('n1'))!.block;
      final n2 = resolveBlock(next, const BlockId('n2'))!.block;
      expect(n1.parentId, f);
      expect(n1.prevSiblingId, _p);
      expect(n1.nextSiblingId, const BlockId('n2'));
      expect(
          n1.inlineContent!.items
              .whereType<TextItem>()
              .map((i) => i.text)
              .join(),
          'a');
      expect(n2.prevSiblingId, const BlockId('n1'));
      expect(n2.nextSiblingId, isNull);
    });

    test('routes writes into the EMBED tree when kind = embedContent', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('m')])),
      ], embedContents: [
        buildBlock(
            id: 'fn',
            type: 'body-container',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fn',
            inlineContent: inlineContent([text('body')])),
      ]);
      final specs = [
        NewBlockSpec(
            id: const BlockId('e1'),
            kind: ResolvedBlockKind.embed,
            type: 'paragraph',
            attrs: const {},
            items: [text('z')],
            parentId: const BlockId('fn'),
            prevSiblingId: const BlockId('fnp')),
      ];
      final next = applyOperation(document, (doc) {
        insertNewBlocksInTx(doc, specs);
        doc.getEmbedContentMap('fnp')!['nextSiblingId'] = 'e1';
        doc.getEmbedContentMap('fn')!['lastChildId'] = 'e1';
      }).state;
      final e1 = resolveBlock(next, const BlockId('e1'));
      expect(e1?.kind, ResolvedBlockKind.embed);
      expect(e1?.block.parentId, const BlockId('fn'));
    });

    test('throws on an id collision with an existing block (dev defense)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('x')])),
      ]);
      final specs = [
        const NewBlockSpec(
            id: _p,
            kind: ResolvedBlockKind.main,
            type: 'paragraph',
            attrs: {},
            items: [],
            parentId: BlockId('doc'),
            prevSiblingId: BlockId('doc')),
      ];
      expect(
          () => applyOperation(
              document, (doc) => insertNewBlocksInTx(doc, specs)),
          throwsA(anything));
    });
  });
}
