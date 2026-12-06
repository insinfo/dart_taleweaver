// Port of `packages/core/src/state/word-count.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/word_count.dart';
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

State _two(String a, String b) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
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
          inlineContent: inlineContent([text(b)])),
    ]);

WordCount _wc(int w, int c, int e) =>
    WordCount(words: w, characters: c, charactersExcludingSpaces: e);

Span _span(String a, int ao, String b, int bo) =>
    createSpan(createPosition(BlockId(a), ao), createPosition(BlockId(b), bo));

void main() {
  group('getWordCount', () {
    test('counts words/characters/excl-spaces for a single block', () {
      expect(getWordCount(_single('hello world')), _wc(2, 11, 10));
    });
    test('sums across multiple blocks; words do NOT straddle block boundaries',
        () {
      expect(getWordCount(_two('hello world', 'foo')), _wc(3, 14, 13));
    });
    test(
        'treats two adjacent word-fragments across a block break as separate words',
        () {
      expect(getWordCount(_two('hel', 'lo')).words, 2);
    });
    test('ignores leading/trailing/multiple internal spaces (no empty words)',
        () {
      expect(getWordCount(_single('  a   b  ')), _wc(2, 9, 2));
    });
    test('returns all zeros for an empty block', () {
      expect(getWordCount(_single('')), _wc(0, 0, 0));
    });
    test('counts tab/hard-break embeds as whitespace', () {
      expect(getWordCount(_items([text('a'), embed('tab'), text('b')])),
          _wc(2, 3, 2));
    });
    test('counts a hard-break embed as whitespace within a block', () {
      expect(getWordCount(_items([text('a'), embed('hard-break'), text('b')])),
          _wc(2, 3, 2));
    });
    test('restricts the count to the given blockIds', () {
      expect(
          getWordCount(_two('hello world', 'foo bar baz'),
              const WordCountOptions(blockIds: [BlockId('p2')])),
          _wc(3, 11, 9));
    });
    test('honors blockIds order and counts each (sum is order-independent)',
        () {
      expect(
          getWordCount(_two('hello world', 'foo'),
              const WordCountOptions(blockIds: [BlockId('p2'), BlockId('p1')])),
          _wc(3, 14, 13));
    });
    test('skips blockIds without inline content (container/non-leaf)', () {
      expect(
          getWordCount(
              _two('hello world', 'foo'),
              const WordCountOptions(
                  blockIds: [BlockId('doc'), BlockId('p1')])),
          _wc(2, 11, 10));
    });
  });

  group('countText', () {
    test('counts words/characters/excl-spaces for a simple string', () {
      expect(countText('hello world'), _wc(2, 11, 10));
    });
    test('returns all zeros for the empty string', () {
      expect(countText(''), _wc(0, 0, 0));
    });
    test('ignores leading/trailing/repeated whitespace (no empty tokens)', () {
      expect(countText('  a  b  '), _wc(2, 8, 2));
    });
  });

  group('getSelectionWordCount', () {
    test(
        'counts a partial selection inside one block, partial tokens count as words',
        () {
      expect(
          getSelectionWordCount(_single('hello world'), _span('p', 3, 'p', 9)),
          _wc(2, 6, 5));
    });
    test('normalizes a backwards selection (anchor after focus)', () {
      expect(
          getSelectionWordCount(_single('hello world'), _span('p', 9, 'p', 3)),
          _wc(2, 6, 5));
    });
    test('over a full single block equals getWordCount of that block', () {
      final d = _single('hello world');
      expect(getSelectionWordCount(d, _span('p', 0, 'p', 11)),
          getWordCount(d, const WordCountOptions(blockIds: [BlockId('p')])));
    });
    test('spanning two blocks counts the inter-block newline separator', () {
      expect(
          getSelectionWordCount(
              _two('hello world', 'foo bar'), _span('p1', 6, 'p2', 3)),
          _wc(2, 9, 8));
    });
    test('returns all zeros for a collapsed selection', () {
      expect(
          getSelectionWordCount(_single('hello world'), _span('p', 4, 'p', 4)),
          _wc(0, 0, 0));
    });
  });

  group(
      'getWordCount / getSelectionWordCount — SuggestionView projection (5c-ii)',
      () {
    State build() => _items([
          text('alpha '),
          text('beta ', {'insertionSuggestionId': 's-ins'}),
          text('gamma', {'deletionSuggestionId': 's-del'}),
        ]);
    test('getWordCount defaults to the literal document (3 words)', () {
      expect(getWordCount(build()).words, 3);
    });
    test('getWordCount "final" excludes the deletion → "alpha beta " (2 words)',
        () {
      expect(
          getWordCount(
                  build(),
                  const WordCountOptions(
                      suggestionView: SuggestionView.finalView))
              .words,
          2);
    });
    test(
        'getWordCount "original" excludes the insertion → "alpha gamma" (2 words)',
        () {
      expect(
          getWordCount(
                  build(),
                  const WordCountOptions(
                      suggestionView: SuggestionView.originalView))
              .words,
          2);
    });
    test('getSelectionWordCount honors the view over the selected span', () {
      final d = build();
      final sel = _span('p', 0, 'p', 16);
      expect(getSelectionWordCount(d, sel).words, 3);
      expect(getSelectionWordCount(d, sel, SuggestionView.finalView).words, 2);
      expect(
          getSelectionWordCount(d, sel, SuggestionView.originalView).words, 2);
    });
  });
}
