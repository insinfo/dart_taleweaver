// Port of `packages/core/src/state/inline-content.test.ts`.
//
// Divergence: Dart's `mergeAdjacentTextItems` takes a `customEquals` map
// (attrKey → equality) instead of an `AttrRegistry`; the T-C cases thread the
// same comment-id equality through it.
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

(int, int) _at(InlineContent c, int o) {
  final r = findItemAtOffset(c, o);
  return (r.itemIndex, r.withinItem);
}

Matcher _text(String t, [Map<String, dynamic>? attrs]) => isA<TextItem>()
    .having((i) => i.text, 'text', t)
    .having((i) => i.attrs, 'attrs', attrs ?? anything);

Matcher _embed(String type) =>
    isA<EmbedItem>().having((i) => i.embedType, 'embedType', type);

void main() {
  group('inlineContentLength', () {
    test('returns 0 for empty content', () {
      expect(inlineContentLength(inlineContent([])), 0);
    });
    test('sums text lengths in UTF-16 code units', () {
      expect(
          inlineContentLength(inlineContent([text('hello'), text(' world')])),
          11);
    });
    test('counts each embed item as exactly 1', () {
      expect(
          inlineContentLength(inlineContent(
              [text('a'), embed('image'), text('b'), embed('mention')])),
          4);
    });
    test('counts non-BMP characters as their UTF-16 code-unit length', () {
      expect(inlineContentLength(inlineContent([text('a😀b')])), 4);
    });
  });

  group('findItemAtOffset', () {
    final content =
        inlineContent([text('hello'), embed('image'), text('world')]);
    test('returns the text item containing offset 0', () {
      expect(_at(content, 0), (0, 0));
    });
    test('returns the text item with the offset position within it', () {
      expect(_at(content, 3), (0, 3));
    });
    test('returns the embed item when offset lands on the embed', () {
      expect(_at(content, 5), (1, 0));
    });
    test('returns the next text item when offset is past the embed', () {
      expect(_at(content, 6), (2, 0));
    });
    test('returns end-of-block when offset equals total length', () {
      expect(_at(content, 11), (3, 0));
    });
    test('returns end-of-block for empty content at offset 0', () {
      expect(_at(inlineContent([]), 0), (0, 0));
    });
    test('throws when offset is strictly greater than the total length', () {
      expect(
          () => findItemAtOffset(inlineContent([text('abc')]), 100),
          throwsA(
              predicate((e) => e.toString().contains('out of range [0, 3]'))));
    });
    test('throws when offset is negative', () {
      expect(
          () => findItemAtOffset(inlineContent([text('abc')]), -1),
          throwsA(
              predicate((e) => e.toString().contains('out of range [0, 3]'))));
    });
    test('does NOT throw when offset equals total length (end-of-content)', () {
      expect(_at(inlineContent([text('abc')]), 3), (1, 0));
    });
  });

  group('mergeAdjacentTextItems', () {
    test('returns the input as a fresh array when there is one item or fewer',
        () {
      expect(mergeAdjacentTextItems([]), isEmpty);
      final single = <InlineItem>[
        text('hello', {'bold': true})
      ];
      final result = mergeAdjacentTextItems(single);
      expect(result, [
        _text('hello', {'bold': true})
      ]);
      expect(identical(result, single), isFalse);
    });
    test('merges two adjacent text items with equal attrs into one', () {
      final result = mergeAdjacentTextItems([
        text('hel', {'bold': true}),
        text('lo', {'bold': true}),
      ]);
      expect(result, [
        _text('hello', {'bold': true})
      ]);
    });
    test('preserves two adjacent text items with different attrs', () {
      final result = mergeAdjacentTextItems([
        text('hel', {'bold': true}),
        text('lo', {'italic': true}),
      ]);
      expect(result, [
        _text('hel', {'bold': true}),
        _text('lo', {'italic': true}),
      ]);
    });
    test(
        'does not merge text items across an embed even when their attrs match',
        () {
      final result = mergeAdjacentTextItems([
        text('a', {'bold': true}),
        embed('img'),
        text('b', {'bold': true}),
      ]);
      expect(result, [
        _text('a', {'bold': true}),
        _embed('img'),
        _text('b', {'bold': true}),
      ]);
    });
    test('does not mutate the input array', () {
      final items = <InlineItem>[
        text('hel', {'bold': true}),
        text('lo', {'bold': true}),
      ];
      final before = List.of(items);
      mergeAdjacentTextItems(items);
      expect(items, before);
    });
    test('merges runs of three or more same-attrs text items into one', () {
      final result = mergeAdjacentTextItems([
        text('a', {'bold': true}),
        text('b', {'bold': true}),
        text('c', {'bold': true}),
      ]);
      expect(result, [
        _text('abc', {'bold': true})
      ]);
    });
    test('drops a sole zero-length text item', () {
      expect(mergeAdjacentTextItems([text('', {})]), isEmpty);
    });
    test('drops a leading zero-length text item', () {
      expect(mergeAdjacentTextItems([text('', {}), text('a', {})]),
          [_text('a', {})]);
    });
    test('drops a trailing zero-length text item', () {
      expect(mergeAdjacentTextItems([text('a', {}), text('', {})]),
          [_text('a', {})]);
    });
    test(
        'drops an empty bridge text item, allowing the two same-attrs neighbors to merge',
        () {
      final result = mergeAdjacentTextItems([
        text('a', {'bold': true}),
        text('', {}),
        text('b', {'bold': true}),
      ]);
      expect(result, [
        _text('ab', {'bold': true})
      ]);
    });
    test(
        'drops an empty text item between an embed and a text item without breaking embed barrier',
        () {
      final result = mergeAdjacentTextItems([
        text('a', {'bold': true}),
        embed('img'),
        text('', {'bold': true}),
        text('b', {'bold': true}),
      ]);
      expect(result, [
        _text('a', {'bold': true}),
        _embed('img'),
        _text('b', {'bold': true}),
      ]);
    });
    test(
        'drops an empty text item between two embeds without merging the embeds',
        () {
      final result =
          mergeAdjacentTextItems([embed('img1'), text('', {}), embed('img2')]);
      expect(result, [_embed('img1'), _embed('img2')]);
    });

    group('AttrRegistry opt-in equality (T-C)', () {
      bool commentEquals(dynamic a, dynamic b) {
        if (a is! Map || b is! Map) return false;
        if (a['id'] is! String || b['id'] is! String) return false;
        return a['id'] == b['id'];
      }

      final custom = <String, AttrEqualsFn>{'comment': commentEquals};

      test(
          'does NOT merge two text items with comment-id-equal-but-timestamp-different attrs WITHOUT a registry',
          () {
        final result = mergeAdjacentTextItems([
          text('hel', {
            'comment': {'id': 'c1', 'timestamp': 100}
          }),
          text('lo', {
            'comment': {'id': 'c1', 'timestamp': 200}
          }),
        ]);
        expect(result, hasLength(2));
      });
      test(
          'MERGES two text items with comment-id-equal-but-timestamp-different attrs WHEN registry has custom equals',
          () {
        final result = mergeAdjacentTextItems([
          text('hel', {
            'comment': {'id': 'c1', 'timestamp': 100}
          }),
          text('lo', {
            'comment': {'id': 'c1', 'timestamp': 200}
          }),
        ], customEquals: custom);
        expect(result, hasLength(1));
        final merged = result.single as TextItem;
        expect(merged.text, 'hello');
        expect(merged.attrs['comment']['id'], 'c1');
        expect(merged.attrs['comment']['timestamp'], 100);
      });
      test('still does NOT merge two text items with different comment ids',
          () {
        final result = mergeAdjacentTextItems([
          text('hel', {
            'comment': {'id': 'c1', 'timestamp': 100}
          }),
          text('lo', {
            'comment': {'id': 'c2', 'timestamp': 100}
          }),
        ], customEquals: custom);
        expect(result, hasLength(2));
      });
    });
  });

  group('splitInlineContentAtOffset', () {
    test('returns [[], []] for an empty inline content at offset 0', () {
      final (l, r) = splitInlineContentAtOffset(inlineContent([]), 0);
      expect(l, isEmpty);
      expect(r, isEmpty);
    });
    test('returns [[], allItems] for offset 0 of non-empty content', () {
      final (l, r) = splitInlineContentAtOffset(
          inlineContent([
            text('hello'),
            text(' world', {'italic': true})
          ]),
          0);
      expect(l, isEmpty);
      expect(r, [
        _text('hello'),
        _text(' world', {'italic': true})
      ]);
    });
    test('returns [allItems, []] for offset === total length', () {
      final (l, r) =
          splitInlineContentAtOffset(inlineContent([text('hello')]), 5);
      expect(l, [_text('hello')]);
      expect(r, isEmpty);
    });
    test('clean-cuts at a text-item boundary', () {
      final (l, r) = splitInlineContentAtOffset(
          inlineContent([text('hello'), text(' world')]), 5);
      expect(l, [_text('hello')]);
      expect(r, [_text(' world')]);
    });
    test('splits a text item mid-text, preserving attrs on both halves', () {
      final (l, r) = splitInlineContentAtOffset(
          inlineContent([
            text('hello', {'bold': true})
          ]),
          3);
      expect(l, [
        _text('hel', {'bold': true})
      ]);
      expect(r, [
        _text('lo', {'bold': true})
      ]);
    });
    test('clean-cuts at an embed leading edge', () {
      final (l, r) = splitInlineContentAtOffset(
          inlineContent([text('a'), embed('img'), text('b')]), 1);
      expect(l, [_text('a')]);
      expect(r, [_embed('img'), _text('b')]);
    });
    test('clean-cuts at an embed trailing edge', () {
      final (l, r) = splitInlineContentAtOffset(
          inlineContent([text('a'), embed('img'), text('b')]), 2);
      expect(l, [_text('a'), _embed('img')]);
      expect(r, [_text('b')]);
    });
    test(
        'does NOT throw at offset === inlineContentLength (end-of-block split, T32)',
        () {
      final (l, r) =
          splitInlineContentAtOffset(inlineContent([text('abc')]), 3);
      expect(l, [_text('abc')]);
      expect(r, isEmpty);
    });
  });
}
