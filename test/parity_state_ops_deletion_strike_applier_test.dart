// Port of `state/ops/deletion-strike-applier.test.ts` (#491) — direct unit
// tests for `applyDeletionStrikeInTx`.
//
// Divergences: the Yjs relative-position `survives` (CRDT identity) halves
// are not ported — only the resulting layout is asserted; the "no write
// fired" check reads `applyOperation`'s identity no-op (no dirty ids) instead
// of a Y.Doc `afterTransaction` listener.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

const delId = SuggestionId('del-1');
const author = 'alice';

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

List<InlineItem> liveItems(State s) =>
    getBlock(s, const BlockId('p'))?.inlineContent?.items ?? const [];

/// `[text, attrs]` of every text item (compact assertions).
List<Object> yItems2(State s) => [
      for (final it in liveItems(s))
        if (it is TextItem) [it.text, it.attrs],
    ];

/// Run the applier on block p over [start, end); returns the post-state and
/// the applier's `tagged` flag.
(State, bool, OperationResult) strike(State document, int start, int end) {
  var tagged = false;
  final r = applyOperation(document, (doc) {
    tagged = applyDeletionStrikeInTx(doc, const BlockId('p'),
        ResolvedBlockKind.main, start, end, delId, author, null, 'test');
  });
  return (r.state, tagged, r);
}

/// Seed an `insertion` record by [author] for [id] (own insertion).
State seedOwnInsertion(State s, String id) => applyOperation(s, (doc) {
      writeSuggestionRecordInTx(
          doc,
          SuggestionRecord(
              id: SuggestionId(id),
              kind: 'insertion',
              author: author,
              createdAt: 0));
      doc.markDirty(s.rootId.value);
    }).state;

void main() {
  group('applyDeletionStrikeInTx', () {
    test(
        'tags a covered run in place — every struck character keeps its identity',
        () {
      final (s, tagged, _) = strike(
          oneBlock(inlineContent([
            text('xx', {'bold': true}),
            text('yy', {'italic': true}),
          ])),
          0,
          2);
      expect(tagged, isTrue);
      expect(yItems2(s), [
        [
          'xx',
          {'bold': true, deletionSuggestionAttr: delId.value}
        ],
        [
          'yy',
          {'italic': true}
        ],
      ]);
    });

    test('drops a whole-covered own-insertion run by index (not tagged)', () {
      final doc0 = seedOwnInsertion(
          oneBlock(inlineContent([
            text('ab', {insertionSuggestionAttr: 'i1'}),
            text('cd', {'bold': true}),
          ])),
          'i1');
      final (s, tagged, _) = strike(doc0, 0, 2);
      expect(tagged, isFalse);
      expect(yItems2(s), [
        [
          'cd',
          {'bold': true}
        ],
      ]);
    });

    test('splits a straddling run — before kept (orig attrs), middle tagged',
        () {
      final (s, tagged, _) = strike(
          oneBlock(inlineContent([
            text('abcd', {'bold': true})
          ])),
          2,
          4);
      expect(tagged, isTrue);
      expect(yItems2(s), [
        [
          'ab',
          {'bold': true}
        ],
        [
          'cd',
          {'bold': true, deletionSuggestionAttr: delId.value}
        ],
      ]);
    });

    test(
        'a range endpoint inside a surrogate pair is snapped OUT before tagging (no U+FFFD)',
        () {
      final (s, tagged, _) =
          strike(oneBlock(inlineContent([text('a😀b')])), 2, 4);
      expect(tagged, isTrue);
      expect(yItems2(s), [
        ['a', <String, dynamic>{}],
        [
          '😀b',
          {deletionSuggestionAttr: delId.value}
        ],
      ]);
    });

    test('partial own-insertion — before kept, middle OMITTED, after kept', () {
      final doc0 = seedOwnInsertion(
          oneBlock(inlineContent([
            text('abcdef', {insertionSuggestionAttr: 'i1'}),
            text('Z', {'bold': true}),
          ])),
          'i1');
      final (s, tagged, _) = strike(doc0, 2, 4);
      expect(tagged, isFalse);
      expect(yItems2(s), [
        [
          'abef',
          {insertionSuggestionAttr: 'i1'}
        ],
        [
          'Z',
          {'bold': true}
        ],
      ]);
    });

    test('keeps an embed in range untagged', () {
      final (s, _, _) = strike(
          oneBlock(inlineContent([
            text('ab', const {}),
            embed('footnote-anchor', {'contentBlockId': 'fn1'}, const {}),
            text('cd', const {}),
          ])),
          0,
          4);
      final embeds = liveItems(s).whereType<EmbedItem>().toList();
      expect(embeds.length, 1);
      expect(embeds.single.attrs, isEmpty);
    });

    test('coalesces a newly-tagged run into a same-id neighbor (post-pass)',
        () {
      final (s, _, _) = strike(
          oneBlock(inlineContent([
            text('ab', {deletionSuggestionAttr: delId.value}),
            text('cd', const {}),
          ])),
          2,
          4);
      expect(yItems2(s), [
        [
          'abcd',
          {deletionSuggestionAttr: delId.value}
        ],
      ]);
    });

    test(
        're-striking a run already carrying this exact id fires no change (no-op guard)',
        () {
      final doc0 = oneBlock(inlineContent([
        text('ab', {deletionSuggestionAttr: delId.value})
      ]));
      final (s, _, r) = strike(doc0, 0, 2);
      expect(r.dirtyIds, isEmpty);
      expect(identical(s, doc0), isTrue);
      expect(yItems2(s), [
        [
          'ab',
          {deletionSuggestionAttr: delId.value}
        ],
      ]);
    });

    test('zero-width range no-ops (rangeStart === rangeEnd)', () {
      final (s, tagged, _) =
          strike(oneBlock(inlineContent([text('ab', const {})])), 1, 1);
      expect(tagged, isFalse);
      expect(yItems2(s), [
        ['ab', <String, dynamic>{}],
      ]);
    });

    group(
        'oracle-diff against rebuildBlockForDeletion + mergeAdjacentTextItems',
        () {
      final cases = <(String, List<InlineItem>, int, int, List<String>)>[
        (
          'single-run partial strike',
          [
            text('hello world', {'bold': true})
          ],
          2,
          7,
          const [],
        ),
        (
          'multi-run strike spanning a boundary',
          [
            text('abc', const {}),
            text('def', {'bold': true}),
            text('ghi', const {})
          ],
          1,
          8,
          const [],
        ),
        (
          'MANDATED — whole-covered own-insertion precedes another in-range item (drop ab, tag c, keep d)',
          [
            text('ab', {insertionSuggestionAttr: 'i1'}),
            text('cd', const {}),
          ],
          0,
          3,
          const ['i1'],
        ),
        (
          'whole-span own-insertions (taggedAny false)',
          [
            text('ab', {insertionSuggestionAttr: 'i1'}),
            text('cd', {insertionSuggestionAttr: 'i1'}),
          ],
          0,
          4,
          const ['i1'],
        ),
        (
          'embed in range kept untagged',
          [
            text('ab', const {}),
            embed('footnote-anchor', {'contentBlockId': 'fn1'}, const {}),
            text('cd', const {}),
          ],
          0,
          4,
          const [],
        ),
        (
          'boundary straddlers on both edges',
          [
            text('abcdefgh', {'bold': true})
          ],
          3,
          5,
          const [],
        ),
        (
          'coalesce into a same-id neighbor',
          [
            text('ab', {deletionSuggestionAttr: delId.value}),
            text('cdef', const {}),
          ],
          2,
          4,
          const [],
        ),
      ];

      for (final (name, items, start, end, own) in cases) {
        test(name, () {
          var document = oneBlock(inlineContent([...items]));
          for (final id in own) {
            document = seedOwnInsertion(document, id);
          }
          final oracle = mergeAdjacentTextItems(rebuildBlockForDeletion(
                  items, start, end, delId, author, document.doc)
              .items);
          final (s, tagged, _) = strike(document, start, end);
          final expectedTagged = oracle.any((item) =>
              item is TextItem &&
              item.attrs[deletionSuggestionAttr] == delId.value);
          expect(tagged, expectedTagged);

          final live = liveItems(s);
          expect(live.length, oracle.length);
          for (var i = 0; i < oracle.length; i++) {
            final e = oracle[i];
            final a = live[i];
            expect(a.runtimeType, e.runtimeType);
            expect(a.attrs, e.attrs);
            if (e is TextItem && a is TextItem) {
              expect(a.text, e.text);
            } else if (e is EmbedItem && a is EmbedItem) {
              expect(a.embedType, e.embedType);
              expect(a.properties, e.properties);
            }
          }
        });
      }
    });
  });
}
