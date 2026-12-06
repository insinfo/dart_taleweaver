// Port of `packages/core/src/state/find-matches.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

State _items(List<InlineItem> items) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

State _single(String t) => _items([text(t)]);

State _three(String a, String b, String c) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text(a)])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          nextSiblingId: 'p3',
          inlineContent: inlineContent([text(b)])),
      buildBlock(
          id: 'p3',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p2',
          inlineContent: inlineContent([text(c)])),
    ]);

/// `{blockId, start, end}` projection of the matches.
List<(String, int, int)> _m(List<TextMatch> ms) =>
    [for (final m in ms) (m.blockId.value, m.start, m.end)];

void main() {
  group('findMatches', () {
    test('finds a single match in one block with correct blockId/start/end',
        () {
      expect(_m(findMatches(_single('hello world'), 'world')), [('p', 6, 11)]);
    });
    test('finds multiple NON-OVERLAPPING matches in one block', () {
      expect(
          _m(findMatches(_single('aaaa'), 'aa')), [('p', 0, 2), ('p', 2, 4)]);
    });
    test("yields exactly one match for 'aa' in 'aaa' (non-overlapping)", () {
      expect(_m(findMatches(_single('aaa'), 'aa')), [('p', 0, 2)]);
    });
    test('returns matches across multiple blocks in document order', () {
      expect(_m(findMatches(_three('cat one', 'cat two', 'cat three'), 'cat')),
          [('p1', 0, 3), ('p2', 0, 3), ('p3', 0, 3)]);
    });
    test("is case-insensitive by default ('the' matches 'The')", () {
      expect(_m(findMatches(_single('The theatre'), 'the')),
          [('p', 0, 3), ('p', 4, 7)]);
    });
    test('caseSensitive:true does an exact match', () {
      expect(
          _m(findMatches(_single('The theatre'), 'the',
              const FindMatchesOptions(caseSensitive: true))),
          [('p', 4, 7)]);
    });
    test('wholeWord:true matches a standalone word but not a substring', () {
      expect(
          _m(findMatches(_single('a cat sat near category'), 'cat',
              const FindMatchesOptions(wholeWord: true))),
          [('p', 2, 5)]);
    });
    test("default (wholeWord:false) matches inside 'category'", () {
      expect(_m(findMatches(_single('category'), 'cat')), [('p', 0, 3)]);
    });
    test('returns [] for the empty query', () {
      expect(findMatches(_single('anything at all'), ''), isEmpty);
    });
    test('returns [] when the query is longer than any text / not found', () {
      final d = _single('short');
      expect(findMatches(d, 'this is way longer than the text'), isEmpty);
      expect(findMatches(d, 'absent'), isEmpty);
    });
    test("finds whitespace matches (a ' ' query is a valid search)", () {
      expect(
          _m(findMatches(_single('a b c'), ' ')), [('p', 1, 2), ('p', 3, 4)]);
    });
    test('restricts the search to the given blockIds', () {
      expect(
          _m(findMatches(
              _three('cat one', 'cat two', 'cat three'),
              'cat',
              const FindMatchesOptions(
                  blockIds: [BlockId('p3'), BlockId('p1')]))),
          [('p3', 0, 3), ('p1', 0, 3)]);
    });
    test('skips blockIds that have no inline content (container/non-leaf)', () {
      expect(
          _m(findMatches(
              _three('cat one', 'cat two', 'cat three'),
              'cat',
              const FindMatchesOptions(
                  blockIds: [BlockId('doc'), BlockId('p2')]))),
          [('p2', 0, 3)]);
    });
    test(
        'counts an embed as length 1 — match offsets stay aligned with the Position model (#407)',
        () {
      final d = _items([text('abc'), embed('hard-break'), text('def')]);
      expect(_m(findMatches(d, 'def')), [('p', 4, 7)]);
      expect(_m(findMatches(d, 'abc')), [('p', 0, 3)]);
      expect(_m(findMatches(d, '\n')), [('p', 3, 4)]);
    });
    test(
        'a ZERO-WIDTH comment marker counts as length 1 — match offsets stay 1:1 with the Position model (#407 / B1)',
        () {
      final d = _items([
        text('hello '),
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        text('world'),
      ]);
      expect(_m(findMatches(d, 'world')), [('p', 7, 12)]);
      expect(_m(findMatches(d, 'hello')), [('p', 0, 5)]);
      expect(_m(findMatches(d, 'hello world')), [('p', 0, 12)]);
    });
    test(
        'a match wrapped EXACTLY by a comment excludes the trailing end-marker from the span (#463)',
        () {
      final d = _items([
        text('see '),
        embed(commentStartEmbedType, {'commentId': 'c1'}),
        text('here'),
        embed(commentEndEmbedType, {'commentId': 'c1'}),
        text(' now'),
      ]);
      expect(_m(findMatches(d, 'here')), [('p', 5, 9)]);
    });
  });
}
