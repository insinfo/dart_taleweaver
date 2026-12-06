// Port of `state/ops/split-block.test.ts`.
//
// Divergences: no implicit final section — a section-less doc's blocks sit
// directly under the root (`fin` = the root); the two-peer concurrent
// attr-edit case is Yjs-internal (skipped); the split + insertText
// composition plans the insert on the post-split tail (Dart's insert plan is
// a full-replace of B's items, not a live offset write).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

/// `doc > [blocks…]` (section-less: the blocks sit under the root).
State _doc(List<Block> blocks) {
  final ids = [for (final b in blocks) b.id.value];
  return buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc',
        type: 'document',
        firstChildId: ids.isEmpty ? null : ids.first,
        lastChildId: ids.isEmpty ? null : ids.last),
    for (var i = 0; i < blocks.length; i++)
      buildBlock(
        id: ids[i],
        type: blocks[i].type,
        attrs: Map.of(blocks[i].attrs),
        parentId: 'doc',
        prevSiblingId: i > 0 ? ids[i - 1] : null,
        nextSiblingId: i + 1 < ids.length ? ids[i + 1] : null,
        inlineContent: blocks[i].inlineContent,
        markAttrs: blocks[i].markAttrs,
      ),
  ]);
}

Block _para(String pid, [List<InlineItem> items = const []]) =>
    buildBlock(id: pid, type: 'paragraph', inlineContent: inlineContent(items));

BlockId _fin(State s) => getBlock(s, id('doc'))!.lastChildId == null
    ? throw StateError('no final section')
    : id('doc');

Position _pos(String b, int o) => Position(blockId: id(b), offset: o);

List<Object?>? _items(State s, String b) =>
    itemsOf(s, b)?.map(itemShape).toList();

Object _t(String s, [Map<String, dynamic> attrs = const {}]) =>
    {'text': s, 'attrs': attrs};

void main() {
  group('splitBlockAtPosition — the head takes the new id, the tail keeps B',
      () {
    test('mid-text: H = [0, k), B = [k, len); links and dirty ids', () {
      final d = _doc([
        _para('p', [text('hello world')])
      ]);
      final f = _fin(d);
      final r =
          splitBlockAtPosition(d, _pos('p', 5), createTestAllocator('p2'));
      expect(flowShape(r.document, 'doc'), 'p2-0:"hello" p:" world"');
      final head = getBlock(r.document, id('p2-0'))!;
      expect(head.type, 'paragraph');
      expect(head.parentId, f);
      expect(head.prevSiblingId, isNull);
      expect(head.nextSiblingId, id('p'));
      expect(getBlock(r.document, id('p'))!.prevSiblingId, id('p2-0'));
      expect(getBlock(r.document, f)!.firstChildId, id('p2-0'));
      expect(getBlock(r.document, f)!.lastChildId, id('p'));
      expect(r.dirtyIds, {id('p'), id('p2-0'), f});
    });

    test(
        'splits between two text items without splitting either; attrs survive on both halves',
        () {
      final s1 = splitBlockAtPosition(
              _doc([
                _para('p', [
                  text('hello'),
                  text(' world', {'italic': true})
                ])
              ]),
              _pos('p', 5),
              createTestAllocator('p2'))
          .document;
      expect(_items(s1, 'p2-0'), [_t('hello')]);
      expect(_items(s1, 'p'), [
        _t(' world', {'italic': true})
      ]);
      final s2 = splitBlockAtPosition(
              _doc([
                _para('p', [
                  text('ab'),
                  text('cd', {'bold': true}),
                  text('ef')
                ])
              ]),
              _pos('p', 3),
              createTestAllocator('p2'))
          .document;
      expect(_items(s2, 'p2-0'), [
        _t('ab'),
        _t('c', {'bold': true})
      ]);
      expect(_items(s2, 'p'), [
        _t('d', {'bold': true}),
        _t('ef')
      ]);
    });

    test('splits at either edge of an embed', () {
      State fixture() => _doc([
            _para('p', [text('a'), embed('img'), text('b')])
          ]);
      final lead = splitBlockAtPosition(
              fixture(), _pos('p', 1), createTestAllocator('p2'))
          .document;
      expect(_items(lead, 'p2-0'), [_t('a')]);
      expect(_items(lead, 'p'), [
        {'embed': 'img'},
        _t('b')
      ]);
      final trail = splitBlockAtPosition(
              fixture(), _pos('p', 2), createTestAllocator('p2'))
          .document;
      expect(_items(trail, 'p2-0'), [
        _t('a'),
        {'embed': 'img'}
      ]);
      expect(_items(trail, 'p'), [_t('b')]);
      final zero = splitBlockAtPosition(
              _doc([
                _para('p', [embed('img'), text('a')])
              ]),
              _pos('p', 0),
              createTestAllocator('p2'))
          .document;
      expect(_items(zero, 'p2-0'), isEmpty);
      expect(_items(zero, 'p'), [
        {'embed': 'img'},
        _t('a')
      ]);
    });

    test(
        "offset 0 of a non-empty block: the new EMPTY paragraph is above, the content keeps B's id",
        () {
      final d = _doc([
        _para('p', [text('hello')])
      ]);
      final f = _fin(d);
      final r =
          splitBlockAtPosition(d, _pos('p', 0), createTestAllocator('p2'));
      expect(flowShape(r.document, 'doc'), 'p2-0:"" p:"hello"');
      expect(getBlock(r.document, f)!.firstChildId, id('p2-0'));
      expect(r.dirtyIds, {id('p'), id('p2-0'), f});
    });

    test(
        'offset = length: the head keeps the text under the new id, the empty tail keeps B',
        () {
      final r = splitBlockAtPosition(
          _doc([
            _para('p', [text('hello')])
          ]),
          _pos('p', 5),
          createTestAllocator('p2'));
      expect(flowShape(r.document, 'doc'), 'p2-0:"hello" p:""');
    });

    test('an empty block splits into two empty paragraphs', () {
      final r = splitBlockAtPosition(
          _doc([_para('p')]), _pos('p', 0), createTestAllocator('p2'));
      expect(flowShape(r.document, 'doc'), 'p2-0:"" p:""');
      expect(getBlock(r.document, id('p2-0'))!.type, 'paragraph');
    });

    test(
        'linked list: a middle split rewires only the previous sibling; the next one and the parent are untouched',
        () {
      final d = _doc([
        _para('p1', [text('one')]),
        _para('p2', [text('two')]),
        _para('p3', [text('three')]),
      ]);
      final f = _fin(d);
      final r =
          splitBlockAtPosition(d, _pos('p2', 1), createTestAllocator('p2b'));
      expect(flowShape(r.document, 'doc'),
          'p1:"one" p2b-0:"t" p2:"wo" p3:"three"');
      expect(getBlock(r.document, id('p1'))!.nextSiblingId, id('p2b-0'));
      expect(getBlock(r.document, id('p2b-0'))!.prevSiblingId, id('p1'));
      expect(getBlock(r.document, id('p2'))!.prevSiblingId, id('p2b-0'));
      expect(getBlock(r.document, id('p3'))!.prevSiblingId, id('p2'));
      expect(getBlock(r.document, f)!.firstChildId, id('p1'));
      expect(getBlock(r.document, f)!.lastChildId, id('p3'));
      expect(r.dirtyIds, {id('p1'), id('p2'), id('p2b-0')});
    });

    test("first-child / last-child splits rewire the parent's first child only",
        () {
      final first = _doc([
        _para('p1', [text('one')]),
        _para('p2', [text('two')])
      ]);
      final f = _fin(first);
      final r1 =
          splitBlockAtPosition(first, _pos('p1', 1), createTestAllocator('n'));
      expect(getBlock(r1.document, f)!.firstChildId, id('n-0'));
      expect(getBlock(r1.document, f)!.lastChildId, id('p2'));
      final last = _doc([
        _para('p1', [text('one')]),
        _para('p2', [text('two')])
      ]);
      final f2 = _fin(last);
      final r2 =
          splitBlockAtPosition(last, _pos('p2', 1), createTestAllocator('m'));
      expect(getBlock(r2.document, f2)!.firstChildId, id('p1'));
      expect(getBlock(r2.document, f2)!.lastChildId, id('p2'));
      expect(getBlock(r2.document, id('m-0'))!.prevSiblingId, id('p1'));
    });

    test('a paragraph inside an explicit section splits under that section',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'section',
            lastChildId: 'section'),
        buildBlock(
            id: 'section',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'p_only',
            lastChildId: 'p_only'),
        buildBlock(
            id: 'p_only',
            type: 'paragraph',
            parentId: 'section',
            inlineContent: inlineContent([text('hello')])),
      ]);
      final r = splitBlockAtPosition(
          d, _pos('p_only', 3), createTestAllocator('pNew'));
      expect(getBlock(r.document, id('pNew-0'))!.parentId, id('section'));
      expect(getBlock(r.document, id('section'))!.firstChildId, id('pNew-0'));
      expect(getBlock(r.document, id('section'))!.lastChildId, id('p_only'));
      expect(getBlock(r.document, id('doc'))!.firstChildId, id('section'));
      expect(r.dirtyIds, {id('p_only'), id('pNew-0'), id('section')});
    });

    test("the head takes B's type + attrs; its id comes from the allocator",
        () {
      final d = _doc([
        buildBlock(
            id: 'li',
            type: 'list-item',
            attrs: {'level': 2, 'ordered': true},
            inlineContent: inlineContent([text('hello')])),
      ]);
      final r =
          splitBlockAtPosition(d, _pos('li', 3), createTestAllocator('custom'));
      final head = getBlock(r.document, id('custom-0'))!;
      expect(head.type, 'list-item');
      expect(head.attrs, {'level': 2, 'ordered': true});
      expect(
          getBlock(r.document, id('li'))!.attrs, {'level': 2, 'ordered': true});
    });

    test('snapshots: the pre-op state still reads the pre-op snapshots', () {
      final d = _doc([
        _para('p1', [text('one')]),
        _para('p', [text('hello')]),
        _para('p3', [text('three')]),
      ]);
      final beforeP = getBlock(d, id('p'));
      final r =
          splitBlockAtPosition(d, _pos('p', 2), createTestAllocator('p2'));
      expect(identical(r.document, d), isFalse);
      expect(identical(getBlock(d, id('p')), beforeP), isTrue);
      expect(beforeP!.inlineContent!.items.map(itemShape), [_t('hello')]);
      expect(identical(getBlock(r.document, id('p')), beforeP), isFalse);
    });

    test(
        'snaps ONCE inside a surrogate pair: the cut uses one grapheme boundary',
        () {
      final r = splitBlockAtPosition(
          _doc([
            _para('p', [text('a😀b')])
          ]),
          _pos('p', 2),
          createTestAllocator('p2'));
      expect(_items(r.document, 'p2-0'), [_t('a')]);
      expect(_items(r.document, 'p'), [_t('😀b')]);
    });
  });

  group(
      'splitBlockAtPosition — newBlockInit, one-shot attrs, ¶ character props',
      () {
    State heading() => _doc([
          buildBlock(
              id: 'h',
              type: 'heading',
              attrs: {'level': 1},
              inlineContent: inlineContent([text('Title')])),
        ]);

    test(
        'newBlockInit at k = len is written onto B (the empty tail); H keeps the heading',
        () {
      final r = splitBlockAtPosition(
          heading(), _pos('h', 5), createTestAllocator('n'),
          newType: 'paragraph', newAttrs: const {});
      expect(flowShape(r.document, 'doc'), 'n-0:"Title" h:""');
      expect(getBlock(r.document, id('n-0'))!.type, 'heading');
      expect(getBlock(r.document, id('n-0'))!.attrs, {'level': 1});
      expect(getBlock(r.document, id('h'))!.type, 'paragraph');
      expect(getBlock(r.document, id('h'))!.attrs, isEmpty);
    });

    test(
        'without newBlockInit both halves keep the heading; before the end newBlockInit does not apply',
        () {
      final plain = splitBlockAtPosition(
              heading(), _pos('h', 5), createTestAllocator('n'))
          .document;
      expect(getBlock(plain, id('n-0'))!.type, 'heading');
      expect(getBlock(plain, id('h'))!.type, 'heading');
      final mid = splitBlockAtPosition(
          heading(), _pos('h', 2), createTestAllocator('n'),
          newType: 'paragraph', newAttrs: const {}).document;
      expect(getBlock(mid, id('h'))!.type, 'heading');
      expect(getBlock(mid, id('n-0'))!.type, 'heading');
    });

    State listItem(String t) => _doc([
          buildBlock(
              id: 'b',
              type: 'paragraph',
              attrs: {'listId': 'L', 'listCounterOverride': 5},
              inlineContent: inlineContent(t.isEmpty ? [] : [text(t)])),
        ]);

    test(
        'one-shot attrs follow the content: k > 0 and k = len move them to H, deleted from B',
        () {
      for (final k in [1, 3]) {
        final s = splitBlockAtPosition(
                listItem('abc'), _pos('b', k), createTestAllocator('n'))
            .document;
        expect(getBlock(s, id('n-0'))!.attrs,
            {'listId': 'L', 'listCounterOverride': 5});
        expect(getBlock(s, id('b'))!.attrs, {'listId': 'L'});
      }
    });

    test(
        'one-shot attrs: k = 0 on a non-empty B keeps them on B; an empty B moves them to H (the upper paragraph)',
        () {
      final zero = splitBlockAtPosition(
              listItem('abc'), _pos('b', 0), createTestAllocator('n'))
          .document;
      expect(getBlock(zero, id('n-0'))!.attrs, {'listId': 'L'});
      expect(getBlock(zero, id('b'))!.attrs,
          {'listId': 'L', 'listCounterOverride': 5});
      final empty = splitBlockAtPosition(
              listItem(''), _pos('b', 0), createTestAllocator('n'))
          .document;
      expect(getBlock(empty, id('n-0'))!.attrs,
          {'listId': 'L', 'listCounterOverride': 5});
      expect(getBlock(empty, id('b'))!.attrs, {'listId': 'L'});
    });

    test(
        "H's ¶ takes the INCLUSIVE formatting at the caret (no link, no provenance); an empty B passes its own",
        () {
      State state() => _doc([
            _para('p', [
              text('ab', {'bold': true}),
              text('cd',
                  {'bold': true, 'link': 'x', 'insertionSuggestionId': 's1'}),
            ])
          ]);
      final unbound =
          splitBlockAtPosition(state(), _pos('p', 4), createTestAllocator('n'))
              .document;
      expect(getBlock(unbound, id('n-0'))!.markAttrs, anyOf(isNull, isEmpty));
      final end = splitBlockAtPosition(
              withTestAttrs(state()), _pos('p', 4), createTestAllocator('n'))
          .document;
      expect(getBlock(end, id('n-0'))!.markAttrs, {'bold': true});
      final start = splitBlockAtPosition(
              withTestAttrs(_doc([
                _para('p', [
                  text('ab', {'italic': true})
                ])
              ])),
              _pos('p', 0),
              createTestAllocator('n'))
          .document;
      expect(getBlock(start, id('n-0'))!.markAttrs, {'italic': true});
      final emptyDoc = _doc([
        buildBlock(
            id: 'p',
            type: 'paragraph',
            inlineContent: inlineContent(const []),
            markAttrs: const {'bold': true}),
      ]);
      final e =
          splitBlockAtPosition(emptyDoc, _pos('p', 0), createTestAllocator('n'))
              .document;
      expect(getBlock(e, id('n-0'))!.markAttrs, {'bold': true});
      expect(getBlock(e, id('p'))!.markAttrs, {'bold': true});
    });

    test(
        "split × a concurrent attr edit on B: the tail has the peer's write, H keeps the split-time copy (y-quill)",
        () {},
        skip: 'Yjs-internal: two-peer update merge (tw_doc has no CRDT peers)');
  });

  group('splitBlockAtPosition — error cases', () {
    State hi() => paragraphsDoc([
          ('p', [text('hi')])
        ]);

    test('throws when the block does not exist', () {
      expect(
          () => splitBlockAtPosition(
              hi(), _pos('missing', 0), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('not found'))));
    });

    test('throws when the block is a container (firstChildId is set)', () {
      final d = buildDocument(rootId: 'doc', blocks: [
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
      expect(() => splitBlockAtPosition(d, _pos('s', 0), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('container'))));
    });

    test(
        'throws when the block has null inlineContent (independent of firstChildId)',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 's', lastChildId: 's'),
        buildBlock(id: 's', type: 'horizontal-line', parentId: 'doc'),
      ]);
      expect(() => splitBlockAtPosition(d, _pos('s', 0), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('container'))));
    });

    test('throws when the block is the root (parentId is null)', () {
      final d = buildDocument(rootId: 'p', blocks: [
        buildBlock(
            id: 'p',
            type: 'paragraph',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(() => splitBlockAtPosition(d, _pos('p', 1), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('container'))));
    });

    test('throws when offset is negative', () {
      expect(
          () =>
              splitBlockAtPosition(hi(), _pos('p', -1), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('out of range'))));
    });

    test('throws when offset exceeds inlineContentLength', () {
      expect(
          () =>
              splitBlockAtPosition(hi(), _pos('p', 999), createTestAllocator()),
          throwsA(predicate((e) => '$e'.contains('out of range'))));
    });

    test(
        'throws when the allocator returns a colliding id (already exists in blocks)',
        () {
      final d = paragraphsDoc([
        ('p', [text('hello world')]),
        ('collide-0', const []),
      ]);
      expect(
          () => splitBlockAtPosition(
              d, _pos('p', 5), createTestAllocator('collide')),
          throwsA(predicate((e) =>
              '$e'.contains('allocator returned a colliding id "collide-0"'))));
    });
  });

  group('splitBlockAtPositionInTx — composability with insertTextInTx', () {
    test(
        'split + insertText composed in one applyOperation produce one undo entry',
        () {
      final d = _doc([
        _para('p', [text('abcdef')])
      ]);
      final f = _fin(d);
      final history = createHistory(d);
      final splitPlan =
          planSplitBlockAtPosition(d, _pos('p', 3), createTestAllocator('new'));
      // Divergence: Dart's `insertTextInTx` writes the plan's full-replace
      // items (not a live offset insert), so the insert is planned on B's
      // post-split tail "def" instead of the pre-op "abcdef".
      final insertPlan = planInsertTextFullReplace(
          id('p'), ResolvedBlockKind.main, [text('def')], 0, 'X', const {});
      history.beginCapture();
      final op = applyOperation(d, (doc) {
        splitBlockAtPositionInTx(doc, splitPlan);
        insertTextInTx(doc, insertPlan);
      });
      history.commit();
      expect(flowShape(op.document, 'doc'), 'new-0:"abc" p:"Xdef"');
      final undone = history.undo();
      expect(undone, isNotNull);
      final u = freshState(d);
      expect(flowShape(u, 'doc'), 'p:"abcdef"');
      expect(getBlock(u, id('new-0')), isNull);
      expect(getBlock(u, f)!.firstChildId, id('p'));
      expect(history.canUndo, isFalse);
    });
  });
}
