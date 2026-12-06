// Port of `packages/core/src/state/ops/apply-attrs.test.ts` and
// `apply-attrs-identity.test.ts`.
//
// Divergences: removal is spelled `null` (Dart has no `undefined`); the Yjs
// relative-position character-survival probes of apply-attrs-identity have
// no TwDoc counterpart — those cases keep their content assertions only.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/apply_attrs.dart';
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

Span _span(int a, int b, [BlockId ab = _p, BlockId? fb]) =>
    createSpan(createPosition(ab, a), createPosition(fb ?? ab, b));

List<InlineItem> _items(State s, [BlockId id = _p]) =>
    getBlock(s, id)!.inlineContent!.items;

Matcher _t(String text, [Map<String, dynamic> attrs = const {}]) =>
    isA<TextItem>()
        .having((i) => i.text, 'text', text)
        .having((i) => i.attrs, 'attrs', equals(attrs));

Matcher _e(String type,
        {Map<String, dynamic>? properties, Map<String, dynamic>? attrs}) =>
    isA<EmbedItem>()
        .having((i) => i.embedType, 'embedType', type)
        .having((i) => i.properties, 'properties',
            properties == null ? anything : equals(properties))
        .having(
            (i) => i.attrs, 'attrs', attrs == null ? anything : equals(attrs));

Matcher _throwsMsg(Pattern p) =>
    throwsA(predicate((e) => '$e'.contains(p), 'message matching $p'));

State _three() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('hello')])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          nextSiblingId: 'p3',
          inlineContent: inlineContent([text('world')])),
      buildBlock(
          id: 'p3',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p2',
          inlineContent: inlineContent([text('!')])),
    ]);

const _p1 = BlockId('p1');
const _p2 = BlockId('p2');
const _p3 = BlockId('p3');

void main() {
  group(
      'applyAttrsToRange — single-block sub-range (splits one item into '
      'prefix + middle + suffix)', () {
    State fixture() => _single([text('helloworld')]);

    test(
        'splits the affected text item into prefix + attrs-applied middle + '
        'suffix', () {
      final r = applyAttrsToRange(fixture(), _span(3, 7), {'bold': true});
      expect(_items(r.state), [
        _t('hel'),
        _t('lowo', {'bold': true}),
        _t('rld'),
      ]);
    });

    test('returns dirtyIds containing only the modified block', () {
      final r = applyAttrsToRange(fixture(), _span(3, 7), {'bold': true});
      expect(r.dirtyIds, {_p});
    });

    test(
        'preserves immutability + structural sharing (input snapshot '
        'unchanged; unmodified blocks share identity)', () {
      final document = fixture();
      final beforeP = getBlock(document, _p);
      final beforeDoc = getBlock(document, const BlockId('doc'));
      final r = applyAttrsToRange(document, _span(3, 7), {'bold': true});
      expect(identical(r.state, document), isFalse);
      expect(identical(getBlock(r.state, _p), beforeP), isFalse);
      expect(beforeP!.inlineContent!.items, [_t('helloworld')]);
      expect(identical(getBlock(r.state, const BlockId('doc')), beforeDoc),
          isTrue);
    });

    test('merges incoming attrs with existing attrs (does not replace)', () {
      final r = applyAttrsToRange(
          _single([
            text('helloworld', {'italic': true})
          ]),
          _span(3, 7),
          {'bold': true});
      expect(_items(r.state), [
        _t('hel', {'italic': true}),
        _t('lowo', {'italic': true, 'bold': true}),
        _t('rld', {'italic': true}),
      ]);
    });

    test(
        'partial overlap with value-equal attrs collapses back to a single '
        'item via post-pass merge', () {
      final r = applyAttrsToRange(
          _single([
            text('helloworld', {'bold': true})
          ]),
          _span(3, 7),
          {'bold': true});
      expect(_items(r.state), [
        _t('helloworld', {'bold': true})
      ]);
    });
  });

  group('applyAttrsToRange — single block, multi-item span', () {
    test(
        "applies attrs across two text items, merging with each item's "
        'existing attrs', () {
      final r = applyAttrsToRange(
          _single([
            text('hello'),
            text('world', {'italic': true})
          ]),
          _span(3, 8),
          {'bold': true});
      expect(_items(r.state), [
        _t('hel'),
        _t('lo', {'bold': true}),
        _t('wor', {'italic': true, 'bold': true}),
        _t('ld', {'italic': true}),
      ]);
    });

    test('applies attrs to a fully-covered text item without splitting', () {
      final r = applyAttrsToRange(
          _single([text('hello'), text('world')]), _span(0, 5), {'bold': true});
      expect(_items(r.state), [
        _t('hello', {'bold': true}),
        _t('world'),
      ]);
    });

    test(
        'leaves items entirely outside the range untouched (3-item block, '
        'range covers only the middle)', () {
      final r = applyAttrsToRange(
          _single([text('aaa'), text('bbb'), text('ccc')]),
          _span(3, 6),
          {'bold': true});
      expect(_items(r.state), [
        _t('aaa'),
        _t('bbb', {'bold': true}),
        _t('ccc'),
      ]);
    });
  });

  group('applyAttrsToRange — embed items in range', () {
    test("applies attrs to an embed's wrap-attrs (NOT its properties)", () {
      final r = applyAttrsToRange(
          _single([
            text('a'),
            embed('image', {'src': 'u'}),
            text('b')
          ]),
          _span(0, 3),
          {'link': 'http://x'});
      expect(_items(r.state), [
        _t('a', {'link': 'http://x'}),
        _e('image', properties: {'src': 'u'}, attrs: {'link': 'http://x'}),
        _t('b', {'link': 'http://x'}),
      ]);
    });

    test(
        "preserves an embed's pre-existing wrap-attrs and merges with incoming",
        () {
      final r = applyAttrsToRange(
          _single([
            embed('image', {'src': 'u'}, {'comment': 'c1'})
          ]),
          _span(0, 1),
          {'link': 'http://x'});
      expect(_items(r.state), [
        _e('image',
            properties: {'src': 'u'},
            attrs: {'comment': 'c1', 'link': 'http://x'}),
      ]);
    });

    test(
        'does NOT stamp inline-format attrs onto zero-width structural marker '
        'embeds (#465)', () {
      final r = applyAttrsToRange(
          _single([
            text('a'),
            embed('comment-start', {'commentId': 'c1'}),
            embed('comment-end', {'commentId': 'c1'}),
            text('b'),
          ]),
          _span(0, 4),
          {'bold': true});
      expect(_items(r.state), [
        _t('a', {'bold': true}),
        _e('comment-start', properties: {'commentId': 'c1'}, attrs: {}),
        _e('comment-end', properties: {'commentId': 'c1'}, attrs: {}),
        _t('b', {'bold': true}),
      ]);
    });

    test(
        'does NOT stamp a tracked-change provenance attr onto a marker embed '
        '(#465 dangling-ref root cause)', () {
      final r = applyAttrsToRange(
          _single([
            text('a'),
            embed('comment-end', {'commentId': 'c1'}),
            text('b'),
          ]),
          _span(0, 3),
          {'formattingSuggestionId:fs1': true});
      expect(_items(r.state)[1], _e('comment-end', attrs: {}));
    });
  });

  group('applyAttrsToRange — multi-block span', () {
    test(
        'applies attrs across two blocks: anchor block partial + focus block '
        'partial', () {
      final r =
          applyAttrsToRange(_three(), _span(2, 3, _p1, _p2), {'bold': true});
      expect(_items(r.state, _p1), [
        _t('he'),
        _t('llo', {'bold': true})
      ]);
      expect(_items(r.state, _p2), [
        _t('wor', {'bold': true}),
        _t('ld')
      ]);
      expect(_items(r.state, _p3), [_t('!')]);
      expect(r.dirtyIds, {_p1, _p2});
    });

    test(
        'applies attrs across three blocks: anchor partial, intervening leaf '
        'full, focus partial', () {
      final r =
          applyAttrsToRange(_three(), _span(1, 1, _p1, _p3), {'bold': true});
      expect(_items(r.state, _p1), [
        _t('h'),
        _t('ello', {'bold': true})
      ]);
      expect(_items(r.state, _p2), [
        _t('world', {'bold': true})
      ]);
      expect(_items(r.state, _p3), [
        _t('!', {'bold': true})
      ]);
      expect(r.dirtyIds, {_p1, _p2, _p3});
    });

    test(
        'preserves structural sharing: untouched blocks share identity across '
        'the operation', () {
      final document = _three();
      final beforeP3 = getBlock(document, _p3);
      final beforeDoc = getBlock(document, const BlockId('doc'));
      final r =
          applyAttrsToRange(document, _span(0, 5, _p1, _p2), {'bold': true});
      expect(identical(getBlock(r.state, _p3), beforeP3), isTrue);
      expect(identical(getBlock(r.state, const BlockId('doc')), beforeDoc),
          isTrue);
    });
  });

  group('applyAttrsToRange — removing attrs (undefined values)', () {
    test('removes a key from text items in range when value is undefined', () {
      final r = applyAttrsToRange(
          _single([
            text('hello world', {'bold': true, 'italic': true})
          ]),
          _span(3, 8),
          {'bold': null});
      expect(_items(r.state), [
        _t('hel', {'bold': true, 'italic': true}),
        _t('lo wo', {'italic': true}),
        _t('rld', {'bold': true, 'italic': true}),
      ]);
    });

    test(
        "removing a key that doesn't exist on an item is a no-op for that item",
        () {
      final r = applyAttrsToRange(
          _single([
            text('hello', {'italic': true})
          ]),
          _span(0, 5),
          {'bold': null});
      expect(_items(r.state), [
        _t('hello', {'italic': true})
      ]);
    });

    test('can add and remove attrs in the same call', () {
      final r = applyAttrsToRange(
          _single([
            text('hello', {'bold': true})
          ]),
          _span(0, 5),
          {'bold': null, 'italic': true});
      expect(_items(r.state), [
        _t('hello', {'italic': true})
      ]);
    });
  });

  group('applyAttrsToRange — same-attrs no-op (#358)', () {
    test(
        'applying attrs equal to existing returns empty dirtyIds (no spurious '
        'dirty)', () {
      final document = _single([
        text('hello world', {'bold': true})
      ]);
      final r = applyAttrsToRange(document, _span(0, 11), {'bold': true});
      expect(r.dirtyIds, isEmpty);
      expect(identical(r.state, document), isTrue);
    });

    test('applying attrs equal to existing on an embed returns empty dirtyIds',
        () {
      final document = _single([
        embed('image', {'src': 'x.png'}, {'caption': 'alt'})
      ]);
      final r = applyAttrsToRange(document, _span(0, 1), {'caption': 'alt'});
      expect(r.dirtyIds, isEmpty);
      expect(identical(r.state, document), isTrue);
    });

    test(
        'mixed range: skips items whose merged attrs are unchanged, dirties '
        'items that change', () {
      final r = applyAttrsToRange(
          _single([
            text('hello', {'bold': true}),
            text(' world')
          ]),
          _span(0, 11),
          {'bold': true});
      expect(r.dirtyIds.contains(_p), isTrue);
      expect(_items(r.state), [
        _t('hello world', {'bold': true})
      ]);
    });
  });

  group('applyAttrsToRange — empty span no-op', () {
    test('returns the original state with empty dirtyIds for a collapsed span',
        () {
      final document = _single([text('hello')]);
      final r = applyAttrsToRange(document, _span(2, 2), {'bold': true});
      expect(identical(r.state, document), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'returns the original state with empty dirtyIds when incoming attrs is '
        'empty {}', () {
      final document = _single([
        text('hello', {'bold': true})
      ]);
      final r = applyAttrsToRange(document, _span(0, 5), {});
      expect(identical(r.state, document), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('applyAttrsToRange — same-attrs merge post-pass', () {
    test(
        'collapses three adjacent text items when attrs converge to '
        'value-equal', () {
      final r = applyAttrsToRange(
          _single([
            text('a', {'bold': true}),
            text('b'),
            text('c', {'bold': true}),
          ]),
          _span(0, 3),
          {'bold': true});
      expect(_items(r.state), [
        _t('abc', {'bold': true})
      ]);
    });

    test('does NOT merge across an embed even when text neighbors share attrs',
        () {
      final r = applyAttrsToRange(
          _single([text('a'), embed('image'), text('b')]),
          _span(0, 3),
          {'bold': true});
      expect(_items(r.state), [
        _t('a', {'bold': true}),
        _e('image', attrs: {'bold': true}),
        _t('b', {'bold': true}),
      ]);
    });
  });

  group('applyAttrsToRange — error cases', () {
    test('throws when an endpoint references a missing block', () {
      expect(
          () => applyAttrsToRange(_single([text('hi')]),
              _span(0, 1, _p, const BlockId('missing')), {'bold': true}),
          _throwsMsg('not found'));
    });

    test('throws when an endpoint references a container block (not a leaf)',
        () {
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
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(
          () => applyAttrsToRange(
              document, _span(0, 1, const BlockId('s'), _p), {'bold': true}),
          _throwsMsg('container'));
    });

    test('throws when endpoints are in different selection contexts', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('hi')])),
      ], embedContents: [
        buildBlock(
            id: 'fn',
            type: 'footnote-body',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fn',
            inlineContent: inlineContent([text('footnote')])),
      ]);
      expect(
          () => applyAttrsToRange(
              document, _span(0, 1, _p, const BlockId('fnp')), {'bold': true}),
          _throwsMsg('different selection contexts'));
    });
  });

  group('applyAttrsToRange — plan/InTx split (composition primitive)', () {
    State fixture() => _single([text('helloworld')]);

    test(
        'planApplyAttrsToRange + applyAttrsToRangeInTx applies attrs through a '
        'transaction', () {
      final document = fixture();
      final plan = planApplyAttrsToRange(document, _span(3, 7))!;
      final r = applyOperation(
          document, (doc) => applyAttrsToRangeInTx(doc, plan, {'bold': true}));
      expect(_items(r.state), [
        _t('hel'),
        _t('lowo', {'bold': true}),
        _t('rld'),
      ]);
    });

    test('InTx merge post-pass collapses adjacent same-attrs items', () {
      final document = _single([
        text('hello'),
        text('world', {'italic': true})
      ]);
      final plan = planApplyAttrsToRange(document, _span(0, 10))!;
      final r = applyOperation(document,
          (doc) => applyAttrsToRangeInTx(doc, plan, {'italic': true}));
      expect(_items(r.state), [
        _t('helloworld', {'italic': true})
      ]);
    });

    test(
        'applyAttrsToRangeInTx throws when called outside any Y.Doc '
        'transaction', () {
      final document = fixture();
      final plan = planApplyAttrsToRange(document, _span(3, 7))!;
      expect(
          () => applyAttrsToRangeInTx(document.doc, plan, {'bold': true}),
          _throwsMsg(
              'applyAttrsToRange: must be called inside Y.Doc.transact'));
    });
  });

  group("applyAttrsToRange — formatting over a ¶ writes its character props",
      () {
    Map<String, dynamic>? marks(State s, String b) =>
        getBlock(s, BlockId(b))?.markAttrs;
    State doc2() =>
        withTestAttrs(buildFlowDoc([const P('P', 'abcd'), const P('N', 'xy')]));
    const pp = BlockId('P');
    const nn = BlockId('N');

    test(
        'a span covering ¶P (crossing into N) sets the inclusive keys on ¶P '
        'only', () {
      final s = applyAttrsToRange(
          doc2(), _span(1, 1, pp, nn), {'bold': true, 'link': 'u'}).state;
      expect(marks(s, 'P'), {'bold': true});
      expect(marks(s, 'N'), isNull);
    });

    test(
        'selecting exactly the ¶ — (P, len)–(N, 0) — formats it; a span ENDING '
        'at (P, len) does too', () {
      final only =
          applyAttrsToRange(doc2(), _span(4, 0, pp, nn), {'italic': true})
              .state;
      expect(marks(only, 'P'), {'italic': true});
      final ending =
          applyAttrsToRange(doc2(), _span(2, 4, pp), {'bold': true}).state;
      expect(marks(ending, 'P'), {'bold': true});
    });

    test(
        'a span stopping before the end leaves the ¶ alone; removing a key '
        'clears it from the ¶', () {
      final inner =
          applyAttrsToRange(doc2(), _span(0, 2, pp), {'bold': true}).state;
      expect(marks(inner, 'P'), isNull);
      final set = applyAttrsToRange(
          doc2(), _span(0, 4, pp), {'bold': true, 'italic': true}).state;
      final cleared =
          applyAttrsToRange(set, _span(0, 4, pp), {'bold': null}).state;
      expect(marks(cleared, 'P'), {'italic': true});
    });
  });

  group('applyAttrsToRange — character survival', () {
    test(
        'every character survives formatting, including where two runs '
        'converge', () {
      final r = applyAttrsToRange(
          _single([
            text('AB'),
            text('CD', {'bold': true})
          ]),
          _span(0, 2),
          {'bold': true});
      expect(_items(r.state), [
        _t('ABCD', {'bold': true})
      ]);
    });

    test(
        'every character survives a partial-run format (no run split '
        're-mints chars)', () {
      final r = applyAttrsToRange(
          _single([text('ABCDEF')]), _span(1, 4), {'italic': true});
      expect(_items(r.state), [
        _t('A'),
        _t('BCD', {'italic': true}),
        _t('EF'),
      ]);
    });
  });
}
