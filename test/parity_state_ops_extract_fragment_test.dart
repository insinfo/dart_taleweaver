// Port of `packages/core/src/state/ops/extract-fragment.test.ts`.
//
// Divergence (accepted): no implicit final section — the fragment's
// top-level blocks are the root's children (`topLevelBlockIds`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/utils.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

BlockId _bid(String s) => BlockId(s);

Span _span(String a, int ao, String f, int fo) =>
    createSpan(createPosition(_bid(a), ao), createPosition(_bid(f), fo));

List<String> _types(State frag) =>
    [for (final id in topLevelBlockIds(frag)) getBlock(frag, id)?.type ?? '?'];

List<InlineItem> _blockItems(State frag, int n) {
  final ids = topLevelBlockIds(frag);
  if (n >= ids.length) return const [];
  return getBlock(frag, ids[n])?.inlineContent?.items ?? const [];
}

String _blockText(State frag, int n) =>
    _blockItems(frag, n).whereType<TextItem>().map((i) => i.text).join();

Iterable<InlineItem> _allTopItems(State frag) => [
      for (final id in topLevelBlockIds(frag))
        ...?getBlock(frag, id)?.inlineContent?.items
    ];

bool _hasEmbedContent(State frag) => _allTopItems(frag).any((item) =>
    item is EmbedItem &&
    item.properties['contentBlockId'] is String &&
    getEmbedContent(frag, _bid(item.properties['contentBlockId'] as String)) !=
        null);

bool _hasCommentEmbed(State frag) => _allTopItems(frag).any((item) =>
    item is EmbedItem &&
    (item.embedType == commentStartEmbedType ||
        item.embedType == commentEndEmbedType));

List<SuggestionRecord> _suggestionRecordsOf(State frag) {
  final ids = <SuggestionId>{
    for (final item in _allTopItems(frag)) ...suggestionIdsOnItem(item)
  };
  return [
    for (final id in ids)
      if (readSuggestionRecord(frag.doc, id) case final r?) r
  ];
}

void main() {
  group('extractFragment', () {
    test('intra-block selection: trims to [start,end), preserves marks', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('ab'),
              text('cd', {'bold': true}),
              text('ef'),
            ])),
      ]);
      final frag = extractFragment(document, _span('p', 2, 'p', 4));
      expect(_types(frag), ['paragraph']);
      final items = _blockItems(frag, 0);
      expect(items, hasLength(1));
      expect((items[0] as TextItem).text, 'cd');
      expect(items[0].attrs, {'bold': true});
    });

    test('cross-leaf selection: first/last trimmed, interior whole, types kept',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'h1', lastChildId: 'p2'),
        buildBlock(
            id: 'h1',
            type: 'heading',
            parentId: 'doc',
            nextSiblingId: 'p1',
            inlineContent: inlineContent([text('Title')])),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'h1',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('body')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('tail')])),
      ]);
      final frag = extractFragment(document, _span('h1', 2, 'p2', 2));
      expect(_types(frag), ['heading', 'paragraph', 'paragraph']);
      expect(_blockText(frag, 0), 'tle');
      expect(_blockText(frag, 1), 'body');
      expect(_blockText(frag, 2), 'ta');
    });

    test(
        'whole-table selection clones the table subtree (rows/cells preserved)',
        () {
      // Divergence: the Dart store holds no implicit paragraph after a
      // trailing table, so the fixture carries an explicit one.
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'tbl',
            lastChildId: 'after'),
        buildBlock(
            id: 'tbl',
            type: 'table',
            parentId: 'doc',
            nextSiblingId: 'after',
            firstChildId: 'row',
            lastChildId: 'row'),
        buildBlock(
            id: 'row',
            type: 'table-row',
            parentId: 'tbl',
            firstChildId: 'cell',
            lastChildId: 'cell'),
        buildBlock(
            id: 'cell',
            type: 'table-cell',
            parentId: 'row',
            firstChildId: 'cp',
            lastChildId: 'cp'),
        buildBlock(
            id: 'cp',
            type: 'paragraph',
            parentId: 'cell',
            inlineContent: inlineContent([text('Hello')])),
        buildBlock(
            id: 'after',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'tbl',
            inlineContent: inlineContent([])),
      ]);
      final after = getBlock(document, _bid('tbl'))!.nextSiblingId!;
      final frag = extractFragment(document,
          createSpan(createPosition(_bid('tbl'), 0), createPosition(after, 0)));
      expect(_types(frag), ['table', 'paragraph']);
      final textOnly = extractFragment(document, _span('cp', 0, 'cp', 5));
      expect(_types(textOnly), ['paragraph']);
      final tbl = getBlock(frag, topLevelBlockIds(frag).first)!;
      expect(tbl.type, 'table');
      final row = getBlock(frag, tbl.firstChildId!)!;
      expect(row.type, 'table-row');
      final cell = getBlock(frag, row.firstChildId!)!;
      expect(cell.type, 'table-cell');
    });

    test(
        'an object endpoint — (objectId, 0), start or end — copies the whole '
        'object', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p1'),
        buildBlock(
            id: 'p0',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'hr',
            inlineContent: inlineContent([text('abcd')])),
        buildBlock(
            id: 'hr',
            type: 'horizontal-line',
            parentId: 'doc',
            prevSiblingId: 'p0',
            nextSiblingId: 'tbl'),
        buildBlock(
            id: 'tbl',
            type: 'table',
            parentId: 'doc',
            prevSiblingId: 'hr',
            nextSiblingId: 'p1',
            firstChildId: 'row',
            lastChildId: 'row'),
        buildBlock(
            id: 'row',
            type: 'table-row',
            parentId: 'tbl',
            firstChildId: 'cell',
            lastChildId: 'cell'),
        buildBlock(
            id: 'cell',
            type: 'table-cell',
            parentId: 'row',
            firstChildId: 'cp',
            lastChildId: 'cp'),
        buildBlock(
            id: 'cp',
            type: 'paragraph',
            parentId: 'cell',
            inlineContent: inlineContent([text('xy')])),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'tbl',
            inlineContent: inlineContent([text('efgh')])),
      ]);
      List<String> shape(State frag) {
        final ids = topLevelBlockIds(frag);
        return [
          for (var i = 0; i < ids.length; i++)
            if (getBlock(frag, ids[i])?.type == 'paragraph')
              '"${_blockText(frag, i)}"'
            else
              getBlock(frag, ids[i])?.type ?? '?'
        ];
      }

      // Divergence (accepted): TS pads an empty paragraph after each object
      // (Yjs-flow invariant I); the Dart fragment has no implicit paragraphs,
      // so the '""' padding entries are absent.
      expect(shape(extractFragment(document, _span('p0', 1, 'tbl', 0))),
          ['"bcd"', 'horizontal-line', 'table']);
      expect(shape(extractFragment(document, _span('hr', 0, 'p1', 2))),
          ['horizontal-line', 'table', '"ef"']);
      expect(shape(extractFragment(document, _span('p0', 1, 'hr', 0))),
          ['"bcd"', 'horizontal-line']);
    });

    test(
        'carries footnote bodies (embedContents) referenced by selected embeds',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('Hello '),
              embed('footnote-anchor', {'contentBlockId': 'fnbody'}),
              text(' World'),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fnbody',
            type: 'footnote-body',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fnbody',
            inlineContent: inlineContent([text('Footnote text')])),
      ]);
      final frag = extractFragment(document, _span('p', 0, 'p', 13));
      expect(_hasEmbedContent(frag), isTrue);
    });

    test('strips comment markers on the partial-block arm (M3)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('a'),
              embed(commentStartEmbedType, {'commentId': 'c1'}),
              text('bcd'),
              embed(commentEndEmbedType, {'commentId': 'c1'}),
              text('e'),
            ])),
      ]);
      final frag = extractFragment(document, _span('p', 1, 'p', 5));
      expect(_hasCommentEmbed(frag), isFalse);
    });

    test('carries referenced suggestion records into the fragment', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('hello', {insertionSuggestionAttr: 's1'})
            ])),
      ], suggestions: [
        const SuggestionRecord(
            id: SuggestionId('s1'),
            kind: 'insertion',
            author: 'Alice',
            createdAt: 0),
      ]);
      final frag = extractFragment(document, _span('p', 0, 'p', 5));
      expect(_suggestionRecordsOf(frag).map((r) => r.id.value), contains('s1'));
    });

    test(
        'cross-cell same-table span extracts spanned leaf paragraphs linearly '
        '(no crash)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'tbl',
            lastChildId: 'tbl'),
        buildBlock(
            id: 'tbl',
            type: 'table',
            parentId: 'doc',
            firstChildId: 'row',
            lastChildId: 'row'),
        buildBlock(
            id: 'row',
            type: 'table-row',
            parentId: 'tbl',
            firstChildId: 'cellA',
            lastChildId: 'cellB'),
        buildBlock(
            id: 'cellA',
            type: 'table-cell',
            parentId: 'row',
            nextSiblingId: 'cellB',
            firstChildId: 'pA',
            lastChildId: 'pA'),
        buildBlock(
            id: 'cellB',
            type: 'table-cell',
            parentId: 'row',
            prevSiblingId: 'cellA',
            firstChildId: 'pB',
            lastChildId: 'pB'),
        buildBlock(
            id: 'pA',
            type: 'paragraph',
            parentId: 'cellA',
            inlineContent: inlineContent([text('Alpha')])),
        buildBlock(
            id: 'pB',
            type: 'paragraph',
            parentId: 'cellB',
            inlineContent: inlineContent([text('Beta')])),
      ]);
      final frag = extractFragment(document, _span('pA', 1, 'pB', 2));
      expect(_types(frag), ['paragraph', 'paragraph']);
      expect(_blockText(frag, 0), 'lpha');
      expect(_blockText(frag, 1), 'Be');
    });

    test('encodeHtml accepts the fragment Document (valid mini-document)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('abcdef')])),
      ]);
      final frag = extractFragment(document, _span('p', 0, 'p', 6));
      expect(encodeHtml(frag), contains('<p>'));
    });
  });
}
