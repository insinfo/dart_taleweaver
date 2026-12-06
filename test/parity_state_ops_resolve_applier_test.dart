// Port of `state/ops/resolve-applier.test.ts` (#484) — direct unit tests for
// `applyResolveDecisionsInTx`.
//
// Divergences: the Dart applier takes one block per call
// (`blockId, kind, decisions`) instead of a list of writes; the Yjs
// relative-position `survives` (CRDT identity) halves are not ported — only
// the resulting layout is asserted.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

State oneBlock(InlineContent content) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p', type: 'paragraph', parentId: 'doc', inlineContent: content),
    ], embedContents: [
      // Dart: the footnote-anchor fixtures need their body (the dev-mode
      // orphan assert runs after every applyOperation).
      buildBlock(
          id: 'fn1',
          type: 'body-container',
          firstChildId: 'fn1p',
          lastChildId: 'fn1p'),
      buildBlock(
          id: 'fn1p',
          type: 'paragraph',
          parentId: 'fn1',
          inlineContent: inlineContent([text('note')])),
    ]);

/// Apply [decisions] (aligned to block p's current items); returns p's items.
List<InlineItem> resolveP(State document, List<ScanItemResult> decisions) {
  final after = applyOperation(document, (doc) {
    applyResolveDecisionsInTx(
        doc, const BlockId('p'), ResolvedBlockKind.main, decisions, null);
  }).state;
  return resolveBlock(after, const BlockId('p'))?.block.inlineContent?.items ??
      const [];
}

/// `(text, attrs)` / `(embedType, properties, attrs)` shape of [items].
List<Object> shape(List<InlineItem> items) => [
      for (final it in items)
        if (it is TextItem)
          ['text', it.text, it.attrs]
        else if (it is EmbedItem)
          ['embed', it.embedType, it.properties, it.attrs],
    ];

void main() {
  group('applyResolveDecisionsInTx', () {
    test(
        'a strip that makes neighbours equal reads back as one run; every character survives',
        () {
      final items = resolveP(
          oneBlock(inlineContent([
            text('a', {'ins': 's1'}),
            text('b', const {}),
            text('c', {'bold': true}),
          ])),
          const [ScanRewrite({}), ScanKeep(), ScanKeep()]);
      expect(shape(items), [
        ['text', 'ab', <String, dynamic>{}],
        [
          'text',
          'c',
          {'bold': true}
        ],
      ]);
    });

    test(
        'a rewrite is an in-place format (the rewritten characters keep their identity)',
        () {
      final items = resolveP(
          oneBlock(inlineContent([
            text('x', {'ins': 's1'}),
            text('y', {'bold': true}),
          ])),
          const [
            ScanRewrite({'italic': true}),
            ScanKeep()
          ]);
      expect(shape(items), [
        [
          'text',
          'x',
          {'italic': true}
        ],
        [
          'text',
          'y',
          {'bold': true}
        ],
      ]);
    });

    test('drop deletes exactly its item; kept characters survive', () {
      final items = resolveP(
          oneBlock(inlineContent([
            text('x', const {}),
            text('y', {'del': 's1'}),
            text('z', {'bold': true}),
          ])),
          const [ScanKeep(), ScanDrop(), ScanKeep()]);
      expect(shape(items), [
        ['text', 'x', <String, dynamic>{}],
        [
          'text',
          'z',
          {'bold': true}
        ],
      ]);
    });

    test('several drops in one block (descending offsets) empty it exactly',
        () {
      final items = resolveP(
          oneBlock(inlineContent([
            text('a', {'del': 's1'}),
            text('b', {'bold': true}),
            text('cd', {'del': 's2'}),
          ])),
          const [ScanDrop(), ScanKeep(), ScanDrop()]);
      expect(shape(items), [
        [
          'text',
          'b',
          {'bold': true}
        ],
      ]);
      final none = resolveP(
          oneBlock(inlineContent([
            text('a', {'del': 's1'}),
            text('b', {'x': 1}),
          ])),
          const [ScanDrop(), ScanDrop()]);
      expect(none, isEmpty);
    });

    test(
        "rewrites a visible embed's attrs in place, preserving embedType and properties",
        () {
      final items = resolveP(
          oneBlock(inlineContent([
            embed('footnote-anchor', {'contentBlockId': 'fn1'}, {'fmt': 's1'}),
          ])),
          const [ScanRewrite({})]);
      expect(shape(items), [
        [
          'embed',
          'footnote-anchor',
          {'contentBlockId': 'fn1'},
          <String, dynamic>{}
        ],
      ]);
    });
  });
}
