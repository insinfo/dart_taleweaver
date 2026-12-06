// Port of `packages/core/src/state/ops/insert-text.test.ts`.
//
// Divergences: the Yjs relative-position "character survival" probes
// (`relAt` / `survives`) have no TwDoc counterpart — those cases keep only
// their resulting-content assertions. The Y.Map observe probe ("no entry
// update") is checked through the unchanged `markAttrs` instead.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _p = BlockId('p');

State _single(List<InlineItem> items) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items)),
    ]);

List<InlineItem> _items(State s, [BlockId id = _p]) =>
    getBlock(s, id)!.inlineContent!.items;

Matcher _text(String t, [Map<String, dynamic>? attrs]) => isA<TextItem>()
    .having((i) => i.text, 'text', t)
    .having((i) => i.attrs, 'attrs', attrs ?? isA<Map>());

Matcher _textExact(String t, [Map<String, dynamic> attrs = const {}]) =>
    isA<TextItem>()
        .having((i) => i.text, 'text', t)
        .having((i) => i.attrs, 'attrs', equals(attrs));

Matcher _embed(String type) =>
    isA<EmbedItem>().having((i) => i.embedType, 'embedType', type);

void main() {
  group('insertText — middle of single text item', () {
    State fixture() => _single([text('hello world')]);

    test(
        'inserts the text into the middle of the existing item, preserving attrs',
        () {
      final r = insertText(fixture(), createPosition(_p, 5), ' beautiful', {});
      final items = _items(r.state);
      expect(items, hasLength(1));
      expect(items[0], _textExact('hello beautiful world'));
    });

    test('returns dirtyIds containing only the modified block', () {
      final r = insertText(fixture(), createPosition(_p, 5), ' beautiful', {});
      expect(r.dirtyIds, {_p});
    });

    test(
        'preserves immutability (original snapshots and state not mutated; '
        'modified block produces a fresh snapshot)', () {
      final document = fixture();
      final beforeP = getBlock(document, _p);
      final beforeDoc = getBlock(document, const BlockId('doc'));
      final r = insertText(document, createPosition(_p, 5), ' x', {});
      expect(identical(r.state, document), isFalse);
      expect(identical(getBlock(r.state, _p), beforeP), isFalse);
      expect(beforeP!.inlineContent!.items[0], _text('hello world'));
      expect(identical(getBlock(r.state, const BlockId('doc')), beforeDoc),
          isTrue);
    });

    test(
        'normalizes already-unnormalized inline content (merges adjacent '
        'same-attrs text items in input)', () {
      final document = _single([text('a'), text('b'), text('c')]);
      final r = insertText(document, createPosition(_p, 1), 'X', {});
      final items = _items(r.state);
      expect(items, hasLength(1));
      expect(items[0], _textExact('aXbc'));
    });
  });

  group('insertText — offset 0 (beginning of block)', () {
    test(
        'prepends text in front of the existing first item (different attrs → '
        'new run)', () {
      final r = insertText(_single([text('world')]), createPosition(_p, 0),
          'hello ', {'bold': true});
      final items = _items(r.state);
      expect(items, hasLength(2));
      expect(items[0], _textExact('hello ', {'bold': true}));
      expect(items[1], _textExact('world'));
    });

    test('merges with the first item when attrs are equal', () {
      final r = insertText(
          _single([text('world')]), createPosition(_p, 0), 'hello ', {});
      expect(_items(r.state), [_textExact('hello world')]);
    });
  });

  group('insertText — end of block (offset === inlineContentLength)', () {
    test('appends text after the last item (different attrs → new run)', () {
      final r = insertText(_single([text('hello')]), createPosition(_p, 5), '!',
          {'italic': true});
      expect(_items(r.state), [
        _textExact('hello'),
        _textExact('!', {'italic': true})
      ]);
    });

    test('merges with the last item when attrs are equal', () {
      final r =
          insertText(_single([text('hello')]), createPosition(_p, 5), '!', {});
      expect(_items(r.state), [_textExact('hello!')]);
    });
  });

  group('insertText — empty block', () {
    test('creates the first text item in an empty block', () {
      final r =
          insertText(_single([]), createPosition(_p, 0), 'hi', {'bold': true});
      expect(_items(r.state), [
        _textExact('hi', {'bold': true})
      ]);
    });
  });

  group('insertText — split a different-attrs text item', () {
    test(
        'splits the affected text item into prefix + new + suffix when attrs '
        'differ', () {
      final r = insertText(_single([text('helloworld')]), createPosition(_p, 5),
          'BOLD', {'bold': true});
      expect(_items(r.state), [
        _textExact('hello'),
        _textExact('BOLD', {'bold': true}),
        _textExact('world'),
      ]);
    });
  });

  group('insertText — at boundary between two text items', () {
    State fixture() => _single([
          text('hello'),
          text('world', {'bold': true})
        ]);

    test(
        'merges with the previous item when boundary attrs match the prev item',
        () {
      final r = insertText(fixture(), createPosition(_p, 5), ' ', {});
      expect(_items(r.state), [
        _textExact('hello '),
        _textExact('world', {'bold': true}),
      ]);
    });

    test('creates a new run when boundary attrs match neither side', () {
      final r =
          insertText(fixture(), createPosition(_p, 5), 'X', {'italic': true});
      expect(_items(r.state), [
        _textExact('hello'),
        _textExact('X', {'italic': true}),
        _textExact('world', {'bold': true}),
      ]);
    });

    test(
        'does NOT merge two same-attrs runs across a different-attrs insert '
        '(contract pin)', () {
      final r = insertText(
          _single([
            text('a', {'bold': true}),
            text('b', {'bold': true})
          ]),
          createPosition(_p, 1),
          'X',
          {'italic': true});
      expect(_items(r.state), [
        _textExact('a', {'bold': true}),
        _textExact('X', {'italic': true}),
        _textExact('b', {'bold': true}),
      ]);
    });
  });

  group('insertText — adjacent to embed items', () {
    State fixture() => _single([text('a'), embed('image'), text('b')]);

    test('inserts immediately before an embed when offset === embed start', () {
      final r = insertText(fixture(), createPosition(_p, 1), 'X', {});
      expect(_items(r.state), [_text('aX'), _embed('image'), _text('b')]);
    });

    test('inserts immediately after an embed when offset === embed end', () {
      final r = insertText(fixture(), createPosition(_p, 2), 'Y', {});
      expect(_items(r.state), [_text('a'), _embed('image'), _text('Yb')]);
    });

    test('inserts at the start of a block whose first item is an embed', () {
      final r = insertText(
          _single([embed('image'), text('b')]), createPosition(_p, 0), 'X', {});
      expect(_items(r.state), [_text('X'), _embed('image'), _text('b')]);
    });
  });

  group('insertText — empty text', () {
    test('returns the original state with empty dirtyIds', () {
      final document = _single([text('hello')]);
      final r = insertText(document, createPosition(_p, 2), '', {});
      expect(identical(r.state, document), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('insertText — character survival (one offset insert)', () {
    test('same-attrs insert keeps every character', () {
      final r =
          insertText(_single([text('hello')]), createPosition(_p, 3), 'X', {});
      expect(_items(r.state), [_textExact('helXlo')]);
    });

    test(
        'a DIFFERENT-attrs insert inside a run keeps every character of the run',
        () {
      final r = insertText(_single([text('helloworld')]), createPosition(_p, 5),
          'BOLD', {'bold': true});
      expect(_items(r.state), [
        _textExact('hello'),
        _textExact('BOLD', {'bold': true}),
        _textExact('world'),
      ]);
    });

    test('inserts with COMPLETE attrs: typing {} after a bold run is not bold',
        () {
      final r = insertText(
          _single([
            text('hello', {'bold': true})
          ]),
          createPosition(_p, 5),
          '!',
          {});
      expect(_items(r.state), [
        _textExact('hello', {'bold': true}),
        _textExact('!'),
      ]);
    });

    test('an insert next to an embed keeps the neighbouring characters', () {
      final r = insertText(
          _single([
            text('a'),
            embed('image', {}),
            text('hello', {'italic': true})
          ]),
          createPosition(_p, 3),
          'X',
          {'italic': true});
      expect(_items(r.state), [
        _textExact('a'),
        _embed('image'),
        _textExact('hXello', {'italic': true}),
      ]);
    });
  });

  group('insertText — error cases', () {
    test('throws when the block does not exist', () {
      final document = buildDocument(
          rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);
      expect(
          () => insertText(
              document, createPosition(const BlockId('missing'), 0), 'x', {}),
          throwsA(predicate((e) => '$e'.contains('not found'))));
    });

    test('throws when the block is a container (no inlineContent)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 's'),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p',
            lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([])),
      ]);
      expect(
          () => insertText(
              document, createPosition(const BlockId('s'), 0), 'x', {}),
          throwsA(predicate((e) => '$e'.contains('not a leaf'))));
    });

    test('throws when offset is negative', () {
      expect(
          () => insertText(
              _single([text('hi')]), createPosition(_p, -1), 'x', {}),
          throwsA(predicate((e) => '$e'.contains('out of range'))));
    });

    test('throws when offset exceeds inline-content length', () {
      expect(
          () =>
              insertText(_single([text('hi')]), createPosition(_p, 3), 'x', {}),
          throwsA(predicate((e) => '$e'.contains('out of range'))));
    });
  });

  group('insertTextInTx — transaction guard', () {
    test('throws when called outside any Y.Doc transaction', () {
      final document = _single([text('hi')]);
      final plan = planInsertText(document, createPosition(_p, 0), 'X', {});
      expect(
          () => insertTextInTx(document.doc, plan),
          throwsA(predicate((e) => '$e'
              .contains('insertText: must be called inside Y.Doc.transact'))));
    });
  });

  group(
      "insertText — the ¶'s character props follow typing at the paragraph end",
      () {
    State flowDoc(List<FlowSpec> c) => withTestAttrs(buildFlowDoc(c));
    Map<String, dynamic>? marks(State s, String b) =>
        getBlock(s, BlockId(b))?.markAttrs;

    test(
        "typing at (P, len) gives ¶P the inclusive subset of the typed run's "
        'attrs (no link, no provenance)', () {
      final s0 = flowDoc([const P('P', 'ab'), const P('Q', 'z')]);
      final s1 = insertText(s0, createPosition(const BlockId('P'), 2), 'c', {
        'bold': true,
        'link': 'x',
        'insertionSuggestionId': 's1',
      }).state;
      expect(marks(s1, 'P'), {'bold': true});
      final s2 = insertText(flowDoc([const P('E', '')]),
          createPosition(const BlockId('E'), 0), 'x', {'italic': true}).state;
      expect(marks(s2, 'E'), {'italic': true});
    });

    test(
        'typing before the end, or a keystroke with unchanged attrs, writes no '
        'entry update (O(1))', () {
      final s0 = flowDoc([
        const P('P', 'ab', null, null, {'bold': true})
      ]);
      final mid = insertText(
              s0, createPosition(const BlockId('P'), 1), 'x', {'italic': true})
          .state;
      expect(marks(mid, 'P'), {'bold': true});
      final same = insertText(mid, createPosition(const BlockId('P'), 3), 'y',
          {'bold': true, 'link': 'u'}).state;
      expect(marks(same, 'P'), {'bold': true});
    });

    test(
        'Enter after bold text at the end leaves a bold EMPTY line (the tail '
        'keeps ¶B)', () {
      final s0 = flowDoc([const P('B', 'ab')]);
      final typed = insertText(
          s0, createPosition(const BlockId('B'), 2), 'c', {'bold': true}).state;
      final split = splitBlockAtPosition(typed,
              createPosition(const BlockId('B'), 3), createTestAllocator('n'))
          .state;
      expect(
          getBlock(split, const BlockId('B'))!.inlineContent!.items, isEmpty);
      expect(marks(split, 'B'), {'bold': true});
      expect(marks(split, 'n-0'), {'bold': true});
    });

    test(
        'suggesting-style typing at (P, len) then Enter: the empty line carries '
        'no suggestion attr and no link', () {
      final s0 = flowDoc([const P('B', 'ab')]);
      final typed = insertText(s0, createPosition(const BlockId('B'), 2), 'c',
          {'insertionSuggestionId': 's1', 'link': 'x'}).state;
      final split = splitBlockAtPosition(typed,
              createPosition(const BlockId('B'), 3), createTestAllocator('n'))
          .state;
      final m = marks(split, 'B');
      expect(m == null || m.isEmpty, isTrue);
    });
  });
}
