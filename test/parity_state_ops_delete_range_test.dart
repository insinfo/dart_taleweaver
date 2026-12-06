// Port of `packages/core/src/state/ops/delete-range.test.ts` and
// `delete-range-identity.test.ts`.
//
// Divergences (accepted): no implicit final section — the root stands for
// `fin(document)`; `flowShape` reads the TwDoc block tree (no Yjs flow);
// `assertInvariantI` is not ported (Yjs-flow storage check). The
// relative-position survival probes of delete-range-identity are Yjs-only.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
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

Span _span(String a, int ao, String f, int fo) =>
    createSpan(createPosition(BlockId(a), ao), createPosition(BlockId(f), fo));

List<InlineItem> _items(State s, [BlockId id = _p]) =>
    getBlock(s, id)!.inlineContent!.items;

Matcher _t(String text, [Map<String, dynamic>? attrs]) => isA<TextItem>()
    .having((i) => i.text, 'text', text)
    .having((i) => i.attrs, 'attrs', attrs == null ? anything : equals(attrs));

Matcher _throwsMsg(Pattern p) =>
    throwsA(predicate((e) => '$e'.contains(p), 'message matching $p'));

Block? _any(State s, BlockId id) =>
    getBlock(s, id) ?? resolveBlock(s, id)?.block;

/// The holder's leaves as `id:"text"` (objects as `[id]`), sections walked.
String _flowShape(State s, String holderId) {
  final out = <String>[];
  void walk(BlockId? first) {
    for (var c = first; c != null;) {
      final b = _any(s, c);
      if (b == null) break;
      if (b.type == 'section') {
        walk(b.firstChildId);
      } else if (b.inlineContent != null) {
        final t = [
          for (final it in b.inlineContent!.items)
            if (it is TextItem) it.text else '￼'
        ].join();
        out.add('${b.id}:"$t"');
      } else {
        out.add('[${b.id}]');
      }
      c = b.nextSiblingId;
    }
  }

  walk(_any(s, BlockId(holderId))!.firstChildId);
  return out.join(' ');
}

State _flow(List<P> ps) => buildFlowDoc(ps);

void main() {
  group('deleteRange — basic same-block range delete', () {
    test('deletes the range from a single text item, keeping prefix and suffix',
        () {
      final r =
          deleteRange(_single([text('hello world')]), _span('p', 3, 'p', 7));
      expect(_items(r.state), [_t('helorld')]);
      expect(r.dirtyIds, {_p});
    });
  });

  group('deleteRange — same-block: item shapes and edges', () {
    test(
        'deletes a range that exactly covers a text item (clean removal at '
        'boundary)', () {
      final r = deleteRange(
          _single([text('hello'), text(' world')]), _span('p', 0, 'p', 5));
      expect(_items(r.state), [_t(' world')]);
    });

    test(
        'deletes a range that spans multiple text items, splitting both '
        'endpoints', () {
      final r = deleteRange(
          _single([text('ab'), text('cd'), text('ef')]), _span('p', 1, 'p', 5));
      expect(_items(r.state), [_t('af', {})]);
    });

    test('deletes an embed item in the range', () {
      final r = deleteRange(
          _single([text('a'), embed('img'), text('b')]), _span('p', 1, 'p', 2));
      expect(_items(r.state), [_t('ab')]);
    });

    test('preserves attrs on both halves when splitting a styled item mid-text',
        () {
      final r = deleteRange(
          _single([
            text('hello world', {'bold': true})
          ]),
          _span('p', 3, 'p', 7));
      expect(_items(r.state), [
        _t('helorld', {'bold': true})
      ]);
    });

    test('does NOT merge text across an embed at the seam', () {
      final r = deleteRange(
          _single([
            text('a', {'bold': true}),
            embed('img'),
            text('X'),
            text('b', {'bold': true}),
          ]),
          _span('p', 2, 'p', 3));
      final items = _items(r.state);
      expect(items, hasLength(3));
      expect(items[0], _t('a', {'bold': true}));
      expect((items[1] as EmbedItem).embedType, 'img');
      expect(items[2], _t('b', {'bold': true}));
    });
  });

  group(
      'deleteRange — cross-block (same-parent): the FOCUS survives (Word: ¶A '
      'and the crossed ¶s are deleted)', () {
    test(
        'adjacent pair: the anchor prefix + the focus suffix read as the focus; '
        'links + dirty ids', () {
      final document = _flow([P('p1', 'hello'), P('p2', ' world')]);
      const f = BlockId('doc');
      final r = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(_flowShape(r.state, 'doc'), 'p2:"herld"');
      expect(getBlock(r.state, const BlockId('p1')), isNull);
      expect(getBlock(r.state, f)!.firstChildId, const BlockId('p2'));
      expect(r.dirtyIds,
          containsAll([const BlockId('p1'), const BlockId('p2'), f]));
    });

    test('intervening leaves go with their ¶s', () {
      final r = deleteRange(
          _flow([P('p1', 'hello'), P('p2', 'middle'), P('p3', 'world')]),
          _span('p1', 2, 'p3', 2));
      expect(_flowShape(r.state, 'doc'), 'p3:"herld"');
      expect(
          r.dirtyIds,
          containsAll(
              [const BlockId('p1'), const BlockId('p2'), const BlockId('p3')]));
    });

    test(
        'removes an intervening TABLE whole — its subtree and the footnote '
        'bodies its cells reference', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'tbl',
            inlineContent: inlineContent([text('hello')])),
        buildBlock(
            id: 'tbl',
            type: 'table',
            parentId: 'doc',
            prevSiblingId: 'p1',
            nextSiblingId: 'p2',
            firstChildId: 'r',
            lastChildId: 'r'),
        buildBlock(
            id: 'r',
            type: 'table-row',
            parentId: 'tbl',
            firstChildId: 'c',
            lastChildId: 'c'),
        buildBlock(
            id: 'c',
            type: 'table-cell',
            parentId: 'r',
            firstChildId: 'cp',
            lastChildId: 'cp'),
        buildBlock(
            id: 'cp',
            type: 'paragraph',
            parentId: 'c',
            inlineContent: inlineContent([
              text('item'),
              embed('fn-anchor', {'contentBlockId': 'fn'})
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'tbl',
            inlineContent: inlineContent([text('world')])),
      ], embedContents: [
        buildBlock(
            id: 'fn',
            type: 'fn-body',
            inlineContent: inlineContent([text('F')])),
      ]);
      final r = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(_flowShape(r.state, 'doc'), 'p2:"held"');
      expect(getBlock(r.state, const BlockId('tbl')), isNull);
      expect(getBlock(r.state, const BlockId('cp')), isNull);
      expect(getEmbedContent(r.state, const BlockId('fn')), isNull);
    });

    test('normalizes a reverse-order cross-block span before deleting', () {
      final r = deleteRange(_flow([P('p1', 'hello'), P('p2', ' world')]),
          _span('p2', 3, 'p1', 2));
      expect(_flowShape(r.state, 'doc'), 'p2:"herld"');
    });

    test(
        'a middle pair rewires the previous sibling onto the survivor; the '
        "parent's ends are unchanged", () {
      final document = _flow([
        P('p0', 'zero'),
        P('p1', 'hello'),
        P('p2', 'world'),
        P('p3', 'end')
      ]);
      const f = BlockId('doc');
      final r = deleteRange(document, _span('p1', 2, 'p2', 2));
      expect(_flowShape(r.state, 'doc'), 'p0:"zero" p2:"herld" p3:"end"');
      expect(getBlock(r.state, const BlockId('p0'))!.nextSiblingId,
          const BlockId('p2'));
      expect(getBlock(r.state, const BlockId('p3'))!.prevSiblingId,
          const BlockId('p2'));
      expect(getBlock(r.state, f)!.firstChildId, const BlockId('p0'));
      expect(getBlock(r.state, f)!.lastChildId, const BlockId('p3'));
    });

    test(
        "deleting both blocks' whole content leaves one empty paragraph (the "
        'focus)', () {
      final r = deleteRange(
          _flow([P('p1', 'a'), P('p2', 'b')]), _span('p1', 0, 'p2', 1));
      expect(_flowShape(r.state, 'doc'), 'p2:""');
    });

    test(
        "inside an explicit section: the section's first child becomes the "
        'survivor', () {
      final document = buildFlowDoc([
        const Sec('section', [P('p1', 'hello'), P('p2', 'world')])
      ]);
      final r = deleteRange(document, _span('p1', 2, 'p2', 2));
      expect(getBlock(r.state, const BlockId('section'))!.firstChildId,
          const BlockId('p2'));
      expect(getBlock(r.state, const BlockId('section'))!.lastChildId,
          const BlockId('p2'));
      expect(getBlock(r.state, const BlockId('doc'))!.firstChildId,
          const BlockId('section'));
    });
  });

  group(
      "deleteRange — formatting of the survivor (the span's first paragraph → "
      'the survivor; Google Docs / Quill)', () {
    test(
        'the anchor keeps content: its type + attrs are written onto the '
        'surviving focus', () {
      final document = _flow([
        P('p', 'hello'),
        P('h', ' world', 'heading', {'level': 2})
      ]);
      final r = deleteRange(document, _span('p', 2, 'h', 2));
      expect(getBlock(r.state, const BlockId('h'))!.type, 'paragraph');
      expect(getBlock(r.state, const BlockId('h'))!.attrs, isEmpty);
    });

    test('an anchor left EMPTY still wins unless it is a default paragraph',
        () {
      final document = _flow([
        P('li1', 'a', 'list-item', {'level': 2}),
        P('li2', 'b', 'list-item', {'level': 3}),
      ]);
      final r = deleteRange(document, _span('li1', 0, 'li2', 1));
      expect(getBlock(r.state, const BlockId('li2'))!.attrs, {'level': 2});
      final plain = _flow([
        P('a', 'x'),
        P('h', 'yz', 'heading', {'level': 1})
      ]);
      final r2 = deleteRange(plain, _span('a', 0, 'h', 1));
      expect(getBlock(r2.state, const BlockId('h'))!.type, 'heading');
      expect(getBlock(r2.state, const BlockId('h'))!.attrs, {'level': 1});
    });

    test(
        'preserves embed-referenced content blocks carried by the surviving '
        'focus suffix', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('see')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([
              embed('footnote-anchor', {'contentBlockId': 'fn-body'})
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn-body',
            type: 'footnote-body',
            inlineContent: inlineContent([text('footnote text')])),
      ]);
      final r = deleteRange(document, _span('p1', 0, 'p2', 0));
      expect(getEmbedContent(r.state, const BlockId('fn-body')), isNotNull);
      final items = _items(r.state, const BlockId('p2'));
      expect(items, hasLength(1));
      expect((items.single as EmbedItem).embedType, 'footnote-anchor');
      expect(
          (items.single as EmbedItem).properties['contentBlockId'], 'fn-body');
    });

    test('does not mutate the original state', () {
      final document =
          buildFlowDoc([const P('p1', 'hello'), const P('p2', ' world')]);
      final before = getBlock(document, const BlockId('p1'));
      final r = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(identical(r.state, document), isFalse);
      expect(
          identical(getBlock(document, const BlockId('p1')), before), isTrue);
      expect(before!.nextSiblingId, const BlockId('p2'));
    });
  });

  group(
      'deleteRange — cascade-delete embed-content references in the DELETED '
      'portion', () {
    test(
        'same-block: deleting a span that covers an embed cascade-deletes its '
        'fn-body', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('a'),
              embed('fn-anchor', {'contentBlockId': 'fn-body'}),
              text('b'),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn-body',
            type: 'fn-body',
            inlineContent: inlineContent([text('note')])),
      ]);
      expect(getEmbedContent(document, const BlockId('fn-body')), isNotNull);
      final r = deleteRange(document, _span('p', 1, 'p', 2));
      expect(getEmbedContent(r.state, const BlockId('fn-body')), isNull);
      expect(r.dirtyIds.contains(const BlockId('fn-body')), isTrue);
    });

    test(
        'same-block: recursively cascade-deletes nested embed-content '
        '(footnote in footnote)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              embed('fn-anchor', {'contentBlockId': 'outer'})
            ])),
      ], embedContents: [
        buildBlock(
            id: 'outer',
            type: 'fn-body',
            inlineContent: inlineContent([
              embed('fn-anchor', {'contentBlockId': 'inner'})
            ])),
        buildBlock(
            id: 'inner',
            type: 'fn-body',
            inlineContent: inlineContent([text('deep')])),
      ]);
      final r = deleteRange(document, _span('p', 0, 'p', 1));
      expect(getEmbedContent(r.state, const BlockId('outer')), isNull);
      expect(getEmbedContent(r.state, const BlockId('inner')), isNull);
      expect(r.dirtyIds,
          containsAll([const BlockId('outer'), const BlockId('inner')]));
    });

    test(
        'cross-block: cascade-deletes embeds in anchor suffix, intervening '
        'leaves, and focus prefix', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('x'),
              embed('fn-anchor', {'contentBlockId': 'fn-a'})
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            nextSiblingId: 'p3',
            inlineContent: inlineContent([
              embed('fn-anchor', {'contentBlockId': 'fn-b'})
            ])),
        buildBlock(
            id: 'p3',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p2',
            inlineContent: inlineContent([
              embed('fn-anchor', {'contentBlockId': 'fn-c'}),
              text('y')
            ])),
      ], embedContents: [
        for (final id in ['fn-a', 'fn-b', 'fn-c'])
          buildBlock(
              id: id,
              type: 'fn-body',
              inlineContent: inlineContent([text(id)])),
      ]);
      final r = deleteRange(document, _span('p1', 1, 'p3', 1));
      for (final id in ['fn-a', 'fn-b', 'fn-c']) {
        expect(getEmbedContent(r.state, BlockId(id)), isNull);
        expect(r.dirtyIds.contains(BlockId(id)), isTrue);
      }
    });

    test(
        'cross-block: preserves embed in transferred focus suffix; '
        'cascade-deletes embed in deleted focus prefix', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('x')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([
              embed('fn-anchor', {'contentBlockId': 'drop'}),
              embed('fn-anchor', {'contentBlockId': 'keep'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'drop',
            type: 'fn-body',
            inlineContent: inlineContent([text('drop')])),
        buildBlock(
            id: 'keep',
            type: 'fn-body',
            inlineContent: inlineContent([text('keep')])),
      ]);
      final r = deleteRange(document, _span('p1', 1, 'p2', 1));
      expect(getEmbedContent(r.state, const BlockId('drop')), isNull);
      expect(getEmbedContent(r.state, const BlockId('keep')), isNotNull);
      expect(r.dirtyIds.contains(const BlockId('drop')), isTrue);
    });
  });

  group('deleteRange — edge offsets and special cases', () {
    test(
        'collapsed span (anchor === focus) is a no-op (returns same state, '
        'empty dirtyIds)', () {
      final document = _single([text('hello')]);
      final r = deleteRange(document, _span('p', 2, 'p', 2));
      expect(identical(r.state, document), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('same-block delete with anchor.offset === 0 (delete from start)', () {
      final r = deleteRange(_single([text('hello')]), _span('p', 0, 'p', 3));
      expect(_items(r.state), [_t('lo')]);
    });

    test(
        'same-block delete with focus.offset === inlineContentLength (delete to '
        'end)', () {
      final r = deleteRange(_single([text('hello')]), _span('p', 2, 'p', 5));
      expect(_items(r.state), [_t('he')]);
    });

    test(
        'same-block delete spanning [0, inlineContentLength] (delete entire '
        'block content)', () {
      final r = deleteRange(_single([text('hello')]), _span('p', 0, 'p', 5));
      expect(_items(r.state), isEmpty);
    });

    test(
        'reverse-order span normalizes correctly (focus before anchor in doc '
        'order)', () {
      final r =
          deleteRange(_single([text('hello world')]), _span('p', 7, 'p', 3));
      expect(_items(r.state), [_t('helorld')]);
    });
  });

  group('deleteRange — error cases', () {
    State hi() => _single([text('hi')]);

    test('throws when the anchor block does not exist (cross-block)', () {
      expect(() => deleteRange(hi(), _span('missing', 0, 'p', 1)),
          _throwsMsg(RegExp(r'anchor block ".+" not found')));
    });

    test('throws when the focus block does not exist (cross-block)', () {
      expect(() => deleteRange(hi(), _span('p', 0, 'missing', 1)),
          _throwsMsg(RegExp(r'focus block ".+" not found')));
    });

    test('throws when the same-block target does not exist', () {
      expect(() => deleteRange(hi(), _span('missing', 0, 'missing', 1)),
          _throwsMsg(RegExp(r'block ".+" not found')));
    });

    test(
        'throws when an endpoint references a container block (firstChildId '
        'set)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 'p'),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'p',
            firstChildId: 'inner',
            lastChildId: 'inner'),
        buildBlock(
            id: 'inner',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([text('inside')])),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(() => deleteRange(document, _span('s', 0, 'p', 1)),
          _throwsMsg(RegExp(r'anchor block ".+" is a container')));
    });

    test(
        'throws when an endpoint has null inlineContent (independent of '
        'firstChildId)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 'p'),
        buildBlock(
            id: 's', type: 'section', parentId: 'doc', nextSiblingId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(() => deleteRange(document, _span('s', 0, 'p', 1)),
          _throwsMsg(RegExp(r'anchor block ".+" is a container')));
    });

    test('throws when the focus block is a container (firstChildId set)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 's'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 's',
            inlineContent: inlineContent([text('hi')])),
        buildBlock(
            id: 's',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'p',
            firstChildId: 'inner',
            lastChildId: 'inner'),
        buildBlock(
            id: 'inner',
            type: 'paragraph',
            parentId: 's',
            inlineContent: inlineContent([text('inside')])),
      ]);
      expect(() => deleteRange(document, _span('p', 0, 's', 1)),
          _throwsMsg(RegExp(r'focus block ".+" is a container')));
    });

    test(
        'an OBJECT focus covers its whole block at offset 0 (removed, no '
        'join); any other offset is out of range', () {
      State state() => buildDocument(rootId: 'doc', blocks: [
            buildBlock(
                id: 'doc',
                type: 'document',
                firstChildId: 'p',
                lastChildId: 'q'),
            buildBlock(
                id: 'p',
                type: 'paragraph',
                parentId: 'doc',
                nextSiblingId: 's',
                inlineContent: inlineContent([text('hi')])),
            buildBlock(
                id: 's',
                type: 'horizontal-line',
                parentId: 'doc',
                prevSiblingId: 'p',
                nextSiblingId: 'q'),
            buildBlock(
                id: 'q',
                type: 'paragraph',
                parentId: 'doc',
                prevSiblingId: 's',
                inlineContent: inlineContent([text('yo')])),
          ]);
      expect(() => deleteRange(state(), _span('p', 0, 's', 1)),
          _throwsMsg('focus offset 1 out of range'));
      final r = deleteRange(state(), _span('p', 1, 's', 0));
      expect(_flowShape(r.state, 'doc'), 'p:"h" q:"yo"');
    });

    test(
        'throws when the cross-block span has different parents (cross-parent '
        'not supported)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section1',
            lastChildId: 'section2'),
        buildBlock(
            id: 'section1',
            type: 'section',
            parentId: 'doc',
            nextSiblingId: 'section2',
            firstChildId: 'p_a',
            lastChildId: 'p_a'),
        buildBlock(
            id: 'p_a',
            type: 'paragraph',
            parentId: 'section1',
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'section2',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'section1',
            firstChildId: 'p_b',
            lastChildId: 'p_b'),
        buildBlock(
            id: 'p_b',
            type: 'paragraph',
            parentId: 'section2',
            inlineContent: inlineContent([text('b')])),
      ]);
      expect(() => deleteRange(document, _span('p_a', 0, 'p_b', 1)),
          _throwsMsg('cross-parent spans are not supported'));
    });

    test(
        'throws when the cross-block span endpoints are in different selection '
        'contexts', () {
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
      expect(() => deleteRange(document, _span('p', 0, 'fnp', 1)),
          _throwsMsg('have no common ancestor'));
    });

    test('throws when anchor offset is negative (same-block)', () {
      expect(() => deleteRange(hi(), _span('p', -1, 'p', 1)),
          _throwsMsg('out of range'));
    });

    test('throws when focus offset exceeds inlineContentLength (same-block)',
        () {
      expect(() => deleteRange(hi(), _span('p', 0, 'p', 999)),
          _throwsMsg('out of range'));
    });

    test('throws when anchor offset exceeds inlineContentLength (cross-block)',
        () {
      final document =
          buildFlowDoc([const P('p1', 'hi'), const P('p2', 'hello')]);
      expect(() => deleteRange(document, _span('p1', 999, 'p2', 1)),
          _throwsMsg('out of range'));
    });
  });

  group('deleteRangeInTx — transaction guard', () {
    test('throws when called outside any Y.Doc transaction', () {
      final document = _single([text('hello')]);
      final plan = planDeleteRange(document, _span('p', 0, 'p', 5))!;
      expect(() => deleteRangeInTx(document.doc, plan),
          _throwsMsg('deleteRange: must be called inside Y.Doc.transact'));
    });
  });

  group('deleteRange — cross-block focus inside a surrogate pair', () {
    test(
        'snaps the focus OUT once: the moved suffix starts after the whole '
        'cluster', () {
      final document =
          buildFlowDoc([const P('b1', 'ab'), const P('b2', '😀cd')]);
      final r = deleteRange(document, _span('b1', 1, 'b2', 1));
      expect(_items(r.state, const BlockId('b2')), [_t('acd')]);
    });
  });

  // delete-range-identity.test.ts — the RelativePosition probes are Yjs-only;
  // the resulting content (and undo restoring it) is asserted instead.
  group('same-block deleteRange — character survival', () {
    test(
        'a position in the PREFIX / SUFFIX / before an intra-run deletion '
        'survives (content kept)', () {
      final r = deleteRange(_single([text('ABCDEF')]), _span('p', 2, 'p', 4));
      expect(_items(r.state), [_t('ABEF')]);
    });

    test(
        'a position in a straddled run that survives the trim keeps resolving '
        '(both trim directions)', () {
      final r = deleteRange(
          _single([
            text('AB'),
            text('CD', {'strong': true})
          ]),
          _span('p', 1, 'p', 3));
      expect(_items(r.state), [
        _t('A', {}),
        _t('D', {'strong': true})
      ]);
    });

    test('SEAM-MERGE: the receiver and the chars after the seam survive', () {
      final r = deleteRange(
          _single([
            text('A'),
            text('del', {'strong': true}),
            text('B')
          ]),
          _span('p', 1, 'p', 4));
      expect(_items(r.state), [_t('AB', {})]);
    });

    test('UNDO of a surgical delete restores the content', () {
      final s = _single([text('ABCDEF')]);
      final history = createHistory(s);
      history.beginCapture(selectionBefore: _span('p', 2, 'p', 4));
      final op = deleteRange(s, _span('p', 2, 'p', 4));
      history.commit(selectionAfter: _span('p', 2, 'p', 2));
      expect(_items(op.state), [_t('ABEF')]);
      expect(history.undo(), isNotNull);
      expect(
          extractText(freshState(op.state), _span('p', 0, 'p', 6)), 'ABCDEF');
    });
  });
}
