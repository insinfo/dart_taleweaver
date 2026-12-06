// Merge convention parity (ports of `merge-blocks.test.ts`, the cross-block
// cases of `delete-range.test.ts`, the direct-mode merge cases of the
// delete-backward / delete-forward / delete-word / delete-adjacency action
// tests, and the n > 1 shape of `replace-with-suggested-fragment.test.ts`).
//
// Upstream merge: deleting ¶L keeps the RIGHT paragraph R (the one whose ¶
// ends the joined content) — its id, its ¶ and the ¶'s tracked-change keys —
// holding `[...L, ...R]`. L's type + attrs + `markAttrs` are written onto R
// (Google Docs / Quill: the first paragraph's formatting wins) unless L is an
// EMPTY DEFAULT paragraph. A cross-block delete runs the same rule once: the
// FOCUS block survives. The caret goes to the seam in the survivor.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_blocks_after.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/replace_range.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

BlockId _id(String s) => BlockId(s);

TextItem _t(String s, [Map<String, dynamic> attrs = const {}]) =>
    TextItem(text: s, attrs: attrs);

EmbedItem _embed(String type, [Map<String, dynamic> props = const {}]) =>
    EmbedItem(embedType: type, properties: props);

Block _para(
  String id,
  List<InlineItem> items, {
  String type = 'paragraph',
  Map<String, dynamic> attrs = const {},
  Map<String, dynamic>? markAttrs,
  BreakSuggestion? breakSuggestion,
}) =>
    Block(
      id: _id(id),
      type: type,
      attrs: attrs,
      inlineContent: InlineContent(items),
      markAttrs: markAttrs,
      breakSuggestion: breakSuggestion,
    );

Block _relink(Block b, {String? parent, String? prev, String? next}) => Block(
      id: b.id,
      type: b.type,
      attrs: b.attrs,
      parentId: parent == null ? null : _id(parent),
      prevSiblingId: prev == null ? null : _id(prev),
      nextSiblingId: next == null ? null : _id(next),
      firstChildId: b.firstChildId,
      lastChildId: b.lastChildId,
      inlineContent: b.inlineContent,
      breakSuggestion: b.breakSuggestion,
      markAttrs: b.markAttrs,
    );

/// doc > [blocks...] (siblings linked in order), with [embedContents].
State _doc(List<Block> blocks, {List<Block>? embedContents}) {
  final ids = [for (final b in blocks) b.id.value];
  return buildStateFromBlocks(BuildStateFromBlocksArgs(
    rootId: _id('doc'),
    blocks: [
      Block(
        id: _id('doc'),
        type: 'document',
        firstChildId: ids.isEmpty ? null : _id(ids.first),
        lastChildId: ids.isEmpty ? null : _id(ids.last),
      ),
      for (var i = 0; i < blocks.length; i++)
        _relink(
          blocks[i],
          parent: 'doc',
          prev: i == 0 ? null : ids[i - 1],
          next: i == blocks.length - 1 ? null : ids[i + 1],
        ),
    ],
    embedContents: embedContents,
  ));
}

/// doc > section > [p1 "a", p2 "b"].
State _nested() => buildStateFromBlocks(BuildStateFromBlocksArgs(
      rootId: _id('doc'),
      blocks: [
        Block(
            id: _id('doc'),
            type: 'document',
            firstChildId: _id('sec'),
            lastChildId: _id('sec')),
        Block(
            id: _id('sec'),
            type: 'section',
            parentId: _id('doc'),
            firstChildId: _id('p1'),
            lastChildId: _id('p2')),
        Block(
            id: _id('p1'),
            type: 'paragraph',
            parentId: _id('sec'),
            nextSiblingId: _id('p2'),
            inlineContent: InlineContent([_t('a')])),
        Block(
            id: _id('p2'),
            type: 'paragraph',
            parentId: _id('sec'),
            prevSiblingId: _id('p1'),
            inlineContent: InlineContent([_t('b')])),
      ],
    ));

List<InlineItem>? _items(State s, String id) =>
    getBlock(s, _id(id))?.inlineContent?.items;

String _text(State s, String id) => (_items(s, id) ?? const <InlineItem>[])
    .map((i) => i is TextItem ? i.text : '￼')
    .join();

/// The leaves under doc as `id:"text"` (TS `flowShape`).
String _shape(State s, [String parent = 'doc']) {
  final out = <String>[];
  var cur = getBlock(s, _id(parent))?.firstChildId;
  while (cur != null) {
    out.add('${cur.value}:"${_text(s, cur.value)}"');
    cur = getBlock(s, cur)?.nextSiblingId;
  }
  return out.join(' ');
}

Span _span(String a, int ao, String f, int fo) => Span(
      anchor: Position(blockId: _id(a), offset: ao),
      focus: Position(blockId: _id(f), offset: fo),
    );

const _direct = EditorConfig();

EditorState _editorOf(State doc, String b, int o) => EditorState(
      state: doc,
      selection: Selection(
        anchor: Position(blockId: _id(b), offset: o),
        focus: Position(blockId: _id(b), offset: o),
      ),
      history: createHistory(doc),
      containerWidth: 800,
    );

EditorState _select(EditorState e, Span span) =>
    reduceEditor(e, SetSelectionAction(span));

void main() {
  // ── merge-blocks.test.ts ──────────────────────────────────────────────────
  group('mergeAdjacentBlocks — the survivor is R', () {
    test('deletes ¶L: R holds L\'s content then its own; links + dirty ids',
        () {
      final document = _doc([
        _para('p1', [_t('hello')]),
        _para('p2', [_t(' world')]),
      ]);
      final result = mergeAdjacentBlocks(document, _id('p1'), _id('p2'));
      expect(result.survivorId, _id('p2'));
      expect(_shape(result.state), 'p2:"hello world"');
      expect(getBlock(result.state, _id('p1')), isNull);
      expect(getBlock(result.state, _id('doc'))?.firstChildId, _id('p2'));
      expect(getBlock(result.state, _id('doc'))?.lastChildId, _id('p2'));
      expect(getBlock(result.state, _id('p2'))?.prevSiblingId, isNull);
      expect(result.dirtyIds, containsAll([_id('p1'), _id('p2'), _id('doc')]));
    });

    test(
        'run-merging across the seam: equal attrs join, different attrs / an '
        'embed keep both', () {
      final same = mergeAdjacentBlocks(
        _doc([
          _para('a', [
            _t('ab', {'bold': true})
          ]),
          _para('b', [
            _t('cd', {'bold': true})
          ]),
        ]),
        _id('a'),
        _id('b'),
      ).state;
      final sameItems = _items(same, 'b')!;
      expect(sameItems, hasLength(1));
      expect((sameItems.single as TextItem).text, 'abcd');
      expect(sameItems.single.attrs, {'bold': true});

      final diff = mergeAdjacentBlocks(
        _doc([
          _para('a', [
            _t('ab', {'bold': true})
          ]),
          _para('b', [_t('cd')]),
        ]),
        _id('a'),
        _id('b'),
      ).state;
      final diffItems = _items(diff, 'b')!;
      expect(diffItems.map((i) => (i as TextItem).text), ['ab', 'cd']);
      expect(diffItems[0].attrs, {'bold': true});
      expect(diffItems[1].attrs, isEmpty);

      final emb = mergeAdjacentBlocks(
        _doc([
          _para('a', [_t('x'), _embed('img')]),
          _para('b', [_t('y')]),
        ]),
        _id('a'),
        _id('b'),
      ).state;
      final embItems = _items(emb, 'b')!;
      expect(embItems, hasLength(3));
      expect((embItems[0] as TextItem).text, 'x');
      expect((embItems[1] as EmbedItem).embedType, 'img');
      expect((embItems[2] as TextItem).text, 'y');

      final multi = mergeAdjacentBlocks(
        _doc([
          _para('a', [
            _t('a1'),
            _t('a2', {'italic': true})
          ]),
          _para('b', [
            _t('b1', {'italic': true}),
            _t('b2')
          ]),
        ]),
        _id('a'),
        _id('b'),
      ).state;
      final multiItems = _items(multi, 'b')!;
      expect(multiItems.map((i) => (i as TextItem).text), ['a1', 'a2b1', 'b2']);
      expect(multiItems[1].attrs, {'italic': true});
    });

    test(
        'linked list: middle / first / last pairs and a pair inside an '
        'explicit section', () {
      State four() => _doc([
            _para('p1', [_t('1')]),
            _para('p2', [_t('2')]),
            _para('p3', [_t('3')]),
            _para('p4', [_t('4')]),
          ]);
      final mid = mergeAdjacentBlocks(four(), _id('p2'), _id('p3')).state;
      expect(_shape(mid), 'p1:"1" p3:"23" p4:"4"');
      expect(getBlock(mid, _id('p1'))?.nextSiblingId, _id('p3'));
      expect(getBlock(mid, _id('p3'))?.prevSiblingId, _id('p1'));

      final f = mergeAdjacentBlocks(four(), _id('p1'), _id('p2')).state;
      expect(getBlock(f, _id('doc'))?.firstChildId, _id('p2'));
      expect(getBlock(f, _id('p2'))?.prevSiblingId, isNull);

      final l = mergeAdjacentBlocks(four(), _id('p3'), _id('p4')).state;
      expect(getBlock(l, _id('doc'))?.lastChildId, _id('p4'));
      expect(getBlock(l, _id('p2'))?.nextSiblingId, _id('p4'));

      final n = mergeAdjacentBlocks(_nested(), _id('p1'), _id('p2')).state;
      expect(getBlock(n, _id('sec'))?.firstChildId, _id('p2'));
      expect(getBlock(n, _id('sec'))?.lastChildId, _id('p2'));
      expect(getBlock(n, _id('p2'))?.parentId, _id('sec'));
      expect(_text(n, 'p2'), 'ab');
    });

    test('an embed-referenced body survives (no cascade delete)', () {
      final document = _doc(
        [
          _para('p1', [_t('see')]),
          _para('p2', [
            _embed('footnote-anchor', {'contentBlockId': 'fn-body'})
          ]),
        ],
        embedContents: [
          const Block(
            id: BlockId('fn-body'),
            type: 'footnote-body',
            inlineContent: InlineContent([TextItem(text: 'footnote text')]),
          ),
        ],
      );
      final result = mergeAdjacentBlocks(document, _id('p1'), _id('p2'));
      expect(getEmbedContent(result.state, _id('fn-body')), isNotNull);
      final items = _items(result.state, 'p2')!;
      expect((items[0] as TextItem).text, 'see');
      expect((items[1] as EmbedItem).properties['contentBlockId'], 'fn-body');
    });

    test('does not mutate the pre-op snapshots', () {
      final document = _doc([
        _para('p1', [_t('a')]),
        _para('p2', [_t('b')]),
      ]);
      final before = getBlock(document, _id('p1'));
      final result = mergeAdjacentBlocks(document, _id('p1'), _id('p2'));
      expect(identical(result.state, document), isFalse);
      expect(identical(getBlock(document, _id('p1')), before), isTrue);
      expect((before!.inlineContent!.items.single as TextItem).text, 'a');
    });

    test(
        'R keeps its own ¶ keys; ¶L\'s keys go with it (Dart '
        '`Block.breakSuggestion`)', () {
      final document = _doc([
        _para('L', [_t('ab')],
            breakSuggestion:
                const BreakSuggestion(deletionId: SuggestionId('dl'))),
        _para('R', [_t('cd')],
            breakSuggestion:
                const BreakSuggestion(insertionId: SuggestionId('ir'))),
      ]);
      final s = mergeAdjacentBlocks(document, _id('L'), _id('R')).state;
      expect(getBlock(s, _id('R'))?.breakSuggestion,
          const BreakSuggestion(insertionId: SuggestionId('ir')));
    });
  });

  group(
      'mergeAdjacentBlocks — formatting (Google Docs / Quill: the FIRST '
      'paragraph wins unless it is an empty DEFAULT paragraph)', () {
    test(
        'non-empty L: L\'s type + attrs + ¶ props are written onto R '
        'key-wise (R\'s keys L lacks are cleared)', () {
      final document = _doc([
        _para('L', [_t('ab')],
            type: 'heading', attrs: {'level': 1}, markAttrs: {'bold': true}),
        _para('R', [_t('cd')],
            attrs: {'align': 'center'}, markAttrs: {'italic': true}),
      ]);
      final s = mergeAdjacentBlocks(document, _id('L'), _id('R')).state;
      expect(_shape(s), 'R:"abcd"');
      final r = getBlock(s, _id('R'))!;
      expect(r.type, 'heading');
      expect(r.attrs, {'level': 1});
      expect(r.markAttrs, {'bold': true});
    });

    test('non-empty L + EMPTY R of another type: R takes L\'s formatting', () {
      final s = mergeAdjacentBlocks(
        _doc([
          _para('L', [_t('ab')]),
          _para('R', [], type: 'heading', attrs: {'level': 2}),
        ]),
        _id('L'),
        _id('R'),
      ).state;
      expect(_shape(s), 'R:"ab"');
      expect(getBlock(s, _id('R'))?.type, 'paragraph');
      expect(getBlock(s, _id('R'))?.attrs, isEmpty);
    });

    test('an EMPTY HEADING L still wins: empty heading + normal "x" → heading',
        () {
      final s = mergeAdjacentBlocks(
        _doc([
          _para('L', [], type: 'heading', attrs: {'level': 1}),
          _para('R', [_t('x')]),
        ]),
        _id('L'),
        _id('R'),
      ).state;
      expect(_shape(s), 'R:"x"');
      expect(getBlock(s, _id('R'))?.type, 'heading');
      expect(getBlock(s, _id('R'))?.attrs, {'level': 1});
    });

    test('an EMPTY DEFAULT L loses: empty normal + heading "x" → heading', () {
      final s = mergeAdjacentBlocks(
        _doc([
          _para('L', []),
          _para('R', [_t('x')], type: 'heading', attrs: {'level': 2}),
        ]),
        _id('L'),
        _id('R'),
      ).state;
      expect(_shape(s), 'R:"x"');
      expect(getBlock(s, _id('R'))?.type, 'heading');
      expect(getBlock(s, _id('R'))?.attrs, {'level': 2});
    });

    test('both empty: one empty paragraph with R\'s id', () {
      final s = mergeAdjacentBlocks(
        _doc([_para('L', []), _para('R', [])]),
        _id('L'),
        _id('R'),
      ).state;
      expect(_shape(s), 'R:""');
    });

    test('a list item L carries its list attrs onto R', () {
      final s = mergeAdjacentBlocks(
        _doc([
          _para('L', [_t('a')],
              type: 'list-item', attrs: {'listId': 'l1', 'listLevel': 1}),
          _para('R', [_t('b')]),
        ]),
        _id('L'),
        _id('R'),
      ).state;
      expect(getBlock(s, _id('R'))?.type, 'list-item');
      expect(getBlock(s, _id('R'))?.attrs, {'listId': 'l1', 'listLevel': 1});
    });
  });

  group('mergeAdjacentBlocks — error cases', () {
    State adjacent() => _doc([
          _para('p1', [_t('a')]),
          _para('p2', [_t('b')]),
        ]);
    Matcher throwsMsg(String pattern) => throwsA(isA<StateError>()
        .having((e) => e.message, 'message', matches(RegExp(pattern))));

    test('throws when leftId == rightId', () {
      expect(() => mergeAdjacentBlocks(adjacent(), _id('p1'), _id('p1')),
          throwsMsg('same block'));
    });
    test('throws when the left block does not exist', () {
      expect(() => mergeAdjacentBlocks(adjacent(), _id('missing'), _id('p2')),
          throwsMsg(r'left block ".+" not found'));
    });
    test('throws when the right block does not exist', () {
      expect(() => mergeAdjacentBlocks(adjacent(), _id('p1'), _id('missing')),
          throwsMsg(r'right block ".+" not found'));
    });
    test('throws when the left block is a container', () {
      final document = buildStateFromBlocks(BuildStateFromBlocksArgs(
        rootId: _id('doc'),
        blocks: [
          Block(
              id: _id('doc'),
              type: 'document',
              firstChildId: _id('s'),
              lastChildId: _id('p')),
          Block(
              id: _id('s'),
              type: 'section',
              parentId: _id('doc'),
              nextSiblingId: _id('p'),
              firstChildId: _id('inner'),
              lastChildId: _id('inner')),
          Block(
              id: _id('inner'),
              type: 'paragraph',
              parentId: _id('s'),
              inlineContent: InlineContent([_t('inside')])),
          Block(
              id: _id('p'),
              type: 'paragraph',
              parentId: _id('doc'),
              prevSiblingId: _id('s'),
              inlineContent: InlineContent([_t('hi')])),
        ],
      ));
      expect(() => mergeAdjacentBlocks(document, _id('s'), _id('p')),
          throwsMsg(r'left block ".+" is a container'));
    });
    test('throws when the right block is an object (null inlineContent)', () {
      final document = _doc([
        _para('p', [_t('hi')]),
        const Block(id: BlockId('s'), type: 'horizontal-line'),
      ]);
      expect(() => mergeAdjacentBlocks(document, _id('p'), _id('s')),
          throwsMsg(r'right block ".+" is a container'));
    });
    test('throws when blocks have different parents', () {
      final document = buildStateFromBlocks(BuildStateFromBlocksArgs(
        rootId: _id('doc'),
        blocks: [
          Block(
              id: _id('doc'),
              type: 'document',
              firstChildId: _id('s1'),
              lastChildId: _id('s2')),
          Block(
              id: _id('s1'),
              type: 'section',
              parentId: _id('doc'),
              nextSiblingId: _id('s2'),
              firstChildId: _id('a'),
              lastChildId: _id('a')),
          Block(
              id: _id('a'),
              type: 'paragraph',
              parentId: _id('s1'),
              inlineContent: InlineContent([_t('a')])),
          Block(
              id: _id('s2'),
              type: 'section',
              parentId: _id('doc'),
              prevSiblingId: _id('s1'),
              firstChildId: _id('b'),
              lastChildId: _id('b')),
          Block(
              id: _id('b'),
              type: 'paragraph',
              parentId: _id('s2'),
              inlineContent: InlineContent([_t('b')])),
        ],
      ));
      expect(() => mergeAdjacentBlocks(document, _id('a'), _id('b')),
          throwsMsg('different parents'));
    });
    test('throws when the blocks are not adjacent siblings', () {
      final document = _doc([
        _para('p1', [_t('a')]),
        _para('p2', [_t('b')]),
        _para('p3', [_t('c')]),
      ]);
      expect(() => mergeAdjacentBlocks(document, _id('p1'), _id('p3')),
          throwsMsg('not adjacent siblings'));
    });
  });

  // ── delete-range.test.ts (cross-block) ────────────────────────────────────
  group(
      'deleteRange — cross-block (same-parent): the FOCUS survives (Word: ¶A '
      'and the crossed ¶s are deleted)', () {
    State flow(List<(String, String)> ps) => _doc([
          for (final (p, t) in ps) _para(p, t.isEmpty ? [] : [_t(t)])
        ]);

    test(
        'adjacent pair: the anchor prefix + the focus suffix read as the '
        'focus; links + dirty ids', () {
      final document = flow([('p1', 'hello'), ('p2', ' world')]);
      final result = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(_shape(result.state), 'p2:"herld"');
      expect(getBlock(result.state, _id('p1')), isNull);
      expect(getBlock(result.state, _id('doc'))?.firstChildId, _id('p2'));
      expect(result.dirtyIds, containsAll([_id('p1'), _id('p2'), _id('doc')]));
    });

    test('intervening leaves go with their ¶s', () {
      final document =
          flow([('p1', 'hello'), ('p2', 'middle'), ('p3', 'world')]);
      final result = deleteRange(document, _span('p1', 2, 'p3', 2));
      expect(_shape(result.state), 'p3:"herld"');
      expect(result.dirtyIds, containsAll([_id('p1'), _id('p2'), _id('p3')]));
    });

    test(
        'removes an intervening TABLE whole — its subtree and the footnote '
        'bodies its cells reference', () {
      final document = buildStateFromBlocks(BuildStateFromBlocksArgs(
        rootId: _id('doc'),
        blocks: [
          Block(
              id: _id('doc'),
              type: 'document',
              firstChildId: _id('p1'),
              lastChildId: _id('p2')),
          Block(
              id: _id('p1'),
              type: 'paragraph',
              parentId: _id('doc'),
              nextSiblingId: _id('tbl'),
              inlineContent: InlineContent([_t('hello')])),
          Block(
              id: _id('tbl'),
              type: 'table',
              parentId: _id('doc'),
              prevSiblingId: _id('p1'),
              nextSiblingId: _id('p2'),
              firstChildId: _id('r'),
              lastChildId: _id('r')),
          Block(
              id: _id('r'),
              type: 'table-row',
              parentId: _id('tbl'),
              firstChildId: _id('c'),
              lastChildId: _id('c')),
          Block(
              id: _id('c'),
              type: 'table-cell',
              parentId: _id('r'),
              firstChildId: _id('cp'),
              lastChildId: _id('cp')),
          Block(
              id: _id('cp'),
              type: 'paragraph',
              parentId: _id('c'),
              inlineContent: InlineContent([
                _t('item'),
                _embed('fn-anchor', {'contentBlockId': 'fn'})
              ])),
          Block(
              id: _id('p2'),
              type: 'paragraph',
              parentId: _id('doc'),
              prevSiblingId: _id('tbl'),
              inlineContent: InlineContent([_t('world')])),
        ],
        embedContents: [
          Block(
              id: _id('fn'),
              type: 'fn-body',
              inlineContent: InlineContent([_t('F')])),
        ],
      ));
      final result = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(_shape(result.state), 'p2:"held"');
      expect(getBlock(result.state, _id('tbl')), isNull);
      expect(getBlock(result.state, _id('cp')), isNull);
      expect(getEmbedContent(result.state, _id('fn')), isNull);
    });

    test('normalizes a reverse-order cross-block span before deleting', () {
      final result = deleteRange(
          flow([('p1', 'hello'), ('p2', ' world')]), _span('p2', 3, 'p1', 2));
      expect(_shape(result.state), 'p2:"herld"');
    });

    test(
        'a middle pair rewires the previous sibling onto the survivor; the '
        'parent\'s ends are unchanged', () {
      final document = flow(
          [('p0', 'zero'), ('p1', 'hello'), ('p2', 'world'), ('p3', 'end')]);
      final result = deleteRange(document, _span('p1', 2, 'p2', 2));
      expect(_shape(result.state), 'p0:"zero" p2:"herld" p3:"end"');
      expect(getBlock(result.state, _id('p0'))?.nextSiblingId, _id('p2'));
      expect(getBlock(result.state, _id('p3'))?.prevSiblingId, _id('p2'));
      expect(getBlock(result.state, _id('doc'))?.firstChildId, _id('p0'));
      expect(getBlock(result.state, _id('doc'))?.lastChildId, _id('p3'));
    });

    test(
        'deleting both blocks\' whole content leaves one empty paragraph '
        '(the focus)', () {
      final result = deleteRange(
          flow([('p1', 'a'), ('p2', 'b')]), _span('p1', 0, 'p2', 1));
      expect(_shape(result.state), 'p2:""');
    });

    test(
        'inside an explicit section: the section\'s first child becomes the '
        'survivor', () {
      final result = deleteRange(_nested(), _span('p1', 0, 'p2', 0));
      expect(getBlock(result.state, _id('sec'))?.firstChildId, _id('p2'));
      expect(getBlock(result.state, _id('sec'))?.lastChildId, _id('p2'));
      expect(getBlock(result.state, _id('doc'))?.firstChildId, _id('sec'));
    });

    test('the focus keeps its own ¶ keys; ¶A\'s go with it', () {
      final document = _doc([
        _para('p1', [_t('ab')],
            breakSuggestion:
                const BreakSuggestion(deletionId: SuggestionId('d1'))),
        _para('p2', [_t('cd')],
            breakSuggestion:
                const BreakSuggestion(insertionId: SuggestionId('i2'))),
      ]);
      final result = deleteRange(document, _span('p1', 1, 'p2', 1));
      expect(getBlock(result.state, _id('p2'))?.breakSuggestion,
          const BreakSuggestion(insertionId: SuggestionId('i2')));
    });
  });

  group(
      'deleteRange — formatting of the survivor (the span\'s first '
      'paragraph → the survivor; Google Docs / Quill)', () {
    test(
        'the anchor keeps content: its type + attrs are written onto the '
        'surviving focus', () {
      final document = _doc([
        _para('p', [_t('hello')]),
        _para('h', [_t(' world')], type: 'heading', attrs: {'level': 2}),
      ]);
      final result = deleteRange(document, _span('p', 2, 'h', 2));
      expect(getBlock(result.state, _id('h'))?.type, 'paragraph');
      expect(getBlock(result.state, _id('h'))?.attrs, isEmpty);
    });

    test('an anchor left EMPTY still wins unless it is a default paragraph',
        () {
      final document = _doc([
        _para('li1', [_t('a')], type: 'list-item', attrs: {'level': 2}),
        _para('li2', [_t('b')], type: 'list-item', attrs: {'level': 3}),
      ]);
      final result = deleteRange(document, _span('li1', 0, 'li2', 1));
      expect(getBlock(result.state, _id('li2'))?.attrs, {'level': 2});

      final plain = _doc([
        _para('a', [_t('x')]),
        _para('h', [_t('yz')], type: 'heading', attrs: {'level': 1}),
      ]);
      final r2 = deleteRange(plain, _span('a', 0, 'h', 1));
      expect(getBlock(r2.state, _id('h'))?.type, 'heading');
      expect(getBlock(r2.state, _id('h'))?.attrs, {'level': 1});
    });

    test(
        'preserves embed-referenced content blocks carried by the surviving '
        'focus suffix', () {
      final document = _doc(
        [
          _para('p1', [_t('see')]),
          _para('p2', [
            _embed('footnote-anchor', {'contentBlockId': 'fn-body'})
          ]),
        ],
        embedContents: [
          Block(
              id: _id('fn-body'),
              type: 'footnote-body',
              inlineContent: InlineContent([_t('footnote text')])),
        ],
      );
      final result = deleteRange(document, _span('p1', 0, 'p2', 0));
      expect(getEmbedContent(result.state, _id('fn-body')), isNotNull);
      final items = _items(result.state, 'p2')!;
      expect(items.single, isA<EmbedItem>());
      expect(
          (items.single as EmbedItem).properties['contentBlockId'], 'fn-body');
    });

    test('does not mutate the original state', () {
      final document = _doc([
        _para('p1', [_t('hello')]),
        _para('p2', [_t(' world')]),
      ]);
      final before = getBlock(document, _id('p1'));
      final result = deleteRange(document, _span('p1', 2, 'p2', 3));
      expect(identical(result.state, document), isFalse);
      expect(identical(getBlock(document, _id('p1')), before), isTrue);
      expect(before?.nextSiblingId, _id('p2'));
    });
  });

  group('deleteRange — cascade-delete embed-content references (cross-block)',
      () {
    test(
        'cascade-deletes embeds in the anchor suffix, intervening leaves and '
        'the focus prefix', () {
      final document = _doc(
        [
          _para('p1', [
            _t('x'),
            _embed('fn-anchor', {'contentBlockId': 'fn-a'})
          ]),
          _para('p2', [
            _embed('fn-anchor', {'contentBlockId': 'fn-b'})
          ]),
          _para('p3', [
            _embed('fn-anchor', {'contentBlockId': 'fn-c'}),
            _t('y')
          ]),
        ],
        embedContents: [
          for (final (id, t) in [('fn-a', 'A'), ('fn-b', 'B'), ('fn-c', 'C')])
            Block(
                id: _id(id),
                type: 'fn-body',
                inlineContent: InlineContent([_t(t)])),
        ],
      );
      final result = deleteRange(document, _span('p1', 1, 'p3', 1));
      for (final id in ['fn-a', 'fn-b', 'fn-c']) {
        expect(getEmbedContent(result.state, _id(id)), isNull);
        expect(result.dirtyIds, contains(_id(id)));
      }
      expect(_shape(result.state), 'p3:"xy"');
    });

    test(
        'preserves the embed in the kept focus suffix; cascade-deletes the '
        'one in the deleted focus prefix', () {
      final document = _doc(
        [
          _para('p1', [_t('x')]),
          _para('p2', [
            _embed('fn-anchor', {'contentBlockId': 'drop'}),
            _embed('fn-anchor', {'contentBlockId': 'keep'}),
          ]),
        ],
        embedContents: [
          for (final id in ['drop', 'keep'])
            Block(
                id: _id(id),
                type: 'fn-body',
                inlineContent: InlineContent([_t(id)])),
        ],
      );
      final result = deleteRange(document, _span('p1', 1, 'p2', 1));
      expect(getEmbedContent(result.state, _id('drop')), isNull);
      expect(getEmbedContent(result.state, _id('keep')), isNotNull);
      expect(result.dirtyIds, contains(_id('drop')));
    });
  });

  group('deleteRangeSeam / replaceRange — the seam is in the focus', () {
    test(
        'deleteRangeSeam: (end block, start offset) for a text-to-text '
        'cross-block span', () {
      final document = _doc([
        _para('a', [_t('Anna')]),
        _para('b', [_t('Rosa')]),
      ]);
      expect(deleteRangeSeam(document, _span('a', 2, 'b', 1)),
          Position(blockId: _id('b'), offset: 2));
      expect(deleteRangeSeam(document, _span('b', 1, 'a', 2)),
          Position(blockId: _id('b'), offset: 2));
    });

    test('replaceRange inserts at the seam of the surviving focus', () {
      final document = _doc([
        _para('a', [_t('Anna')]),
        _para('b', [_t('Rosa')]),
      ]);
      final result =
          replaceRange(document, _span('a', 2, 'b', 1), 'XY', const {});
      expect(_shape(result.state), 'b:"AnXYosa"');
    });
  });

  // ── position mapping across a merge ───────────────────────────────────────
  group('createPositionMapping — merge recognition', () {
    test(
        'a position in the merged-away L maps into R at the same offset; R\'s '
        'own positions shift by L\'s length', () {
      final prev = _doc([
        _para('L', [_t('abc')]),
        _para('R', [_t('def')]),
      ]);
      // Read every block into prev's cache (the mapping peeks it).
      getBlock(prev, _id('L'));
      getBlock(prev, _id('R'));
      final merged = mergeAdjacentBlocks(prev, _id('L'), _id('R'));
      final mapping =
          createPositionMapping(prev, merged.state, merged.dirtyIds);
      final inL = mapping.map(Position(blockId: _id('L'), offset: 2));
      expect(inL.position, Position(blockId: _id('R'), offset: 2));
      expect(inL.deleted, isFalse);
      final inR = mapping.map(Position(blockId: _id('R'), offset: 1));
      expect(inR.position, Position(blockId: _id('R'), offset: 4));
      expect(mapping.restructured(_id('L')), isTrue);
      // R's content no longer maps onto itself at the same offsets (TS
      // `txRestructured`): a block decoration on it is dropped.
      expect(mapping.restructured(_id('R')), isTrue);
    });

    test(
        'a cross-block delete: L\'s kept prefix maps into the focus; its cut '
        'tail and the intervening blocks collapse onto the seam (deleted)', () {
      final prev = _doc([
        _para('p1', [_t('hello')]),
        _para('p2', [_t('middle')]),
        _para('p3', [_t('world')]),
      ]);
      for (final id in ['p1', 'p2', 'p3']) {
        getBlock(prev, _id(id));
      }
      final result = deleteRange(prev, _span('p1', 2, 'p3', 2));
      final mapping =
          createPositionMapping(prev, result.state, result.dirtyIds);
      expect(mapping.map(Position(blockId: _id('p1'), offset: 1)).position,
          Position(blockId: _id('p3'), offset: 1));
      final cut = mapping.map(Position(blockId: _id('p1'), offset: 4));
      expect(cut.position, Position(blockId: _id('p3'), offset: 2));
      expect(cut.deleted, isTrue);
      final mid = mapping.map(Position(blockId: _id('p2'), offset: 3));
      expect(mid.position, Position(blockId: _id('p3'), offset: 2));
      expect(mid.deleted, isTrue);
      expect(mapping.map(Position(blockId: _id('p3'), offset: 4)).position,
          Position(blockId: _id('p3'), offset: 4));
    });
  });

  // ── editor actions (delete-backward / delete-forward / delete-word) ───────
  group('editor: direct-mode Backspace / Delete merge into the RIGHT block',
      () {
    State two() => _doc([
          _para('a', [_t('abc')]),
          _para('b', [_t('def')]),
        ]);

    test(
        'Backspace at (N, 0): N survives holding [...prev, ...N]; caret at '
        'the seam (N, len(prev)); undo restores both ids', () {
      var e = reduceEditor(
          _editorOf(two(), 'b', 0), const DeleteBackwardAction(), _direct);
      expect(_shape(e.state), 'b:"abcdef"');
      expect(getBlock(e.state, _id('a')), isNull);
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 3));
      expect(e.lastDirtyIds, containsAll([_id('a'), _id('b')]));

      e = reduceEditor(e, const UndoAction());
      expect(_shape(e.state), 'a:"abc" b:"def"');
      expect(e.lastDirtyIds, containsAll([_id('a'), _id('b')]));
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 0));
    });

    test('Delete at (P, len): the next paragraph survives; caret at the seam',
        () {
      final e = reduceEditor(
          _editorOf(two(), 'a', 3), const DeleteForwardAction(), _direct);
      expect(_shape(e.state), 'b:"abcdef"');
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 3));
    });

    test(
        'Backspace from a paragraph into a heading: the heading (the first '
        'paragraph) wins', () {
      final doc = _doc([
        _para('h', [_t('Title')], type: 'heading', attrs: {'level': 1}),
        _para('p', [_t('body')]),
      ]);
      final e = reduceEditor(
          _editorOf(doc, 'p', 0), const DeleteBackwardAction(), _direct);
      expect(_shape(e.state), 'p:"Titlebody"');
      expect(getBlock(e.state, _id('p'))?.type, 'heading');
      expect(getBlock(e.state, _id('p'))?.attrs, {'level': 1});
    });

    test(
        'Backspace at the start of a heading after an EMPTY paragraph: the '
        'empty default paragraph goes, the heading keeps its formatting', () {
      final doc = _doc([
        _para('e', []),
        _para('h', [_t('Title')], type: 'heading', attrs: {'level': 2}),
      ]);
      final e = reduceEditor(
          _editorOf(doc, 'h', 0), const DeleteBackwardAction(), _direct);
      expect(_shape(e.state), 'h:"Title"');
      expect(getBlock(e.state, _id('h'))?.type, 'heading');
      expect(e.selection.focus, Position(blockId: _id('h'), offset: 0));
    });

    test(
        'an expanded cross-block Backspace / Delete / word delete collapses '
        'to the seam in the surviving end block', () {
      for (final action in const <EditorAction>[
        DeleteBackwardAction(),
        DeleteForwardAction(),
        DeleteWordAction('backward'),
        DeleteWordAction('forward'),
      ]) {
        var e = _editorOf(two(), 'a', 0);
        e = _select(e, _span('a', 1, 'b', 2));
        e = reduceEditor(e, action, _direct);
        expect(_shape(e.state), 'b:"af"', reason: '$action');
        expect(e.selection.focus, Position(blockId: _id('b'), offset: 1),
            reason: '$action');
      }
    });

    test(
        'DELETE_RANGE across a ¶ collapses the caret into the survivor R at '
        'the seam, never onto the removed left paragraph', () {
      final doc = _doc([
        _para('a', [_t('Anna')]),
        _para('b', [_t('Rosa')]),
      ]);
      final e = reduceEditor(_editorOf(doc, 'b', 1),
          DeleteRangeAction(_span('a', 2, 'b', 1)), _direct);
      expect(getBlock(e.state, _id('a')), isNull);
      expect(_text(e.state, 'b'), 'Anosa');
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 2));
      expect(e.selection.anchor, e.selection.focus);
    });

    test('typing over a cross-block selection lands in the surviving focus',
        () {
      var e = _select(_editorOf(two(), 'a', 0), _span('a', 1, 'b', 2));
      e = reduceEditor(e, const InsertTextAction('X'), _direct);
      expect(_shape(e.state), 'b:"aXf"');
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 2));
    });
  });

  // ── replace-with-suggested-fragment.test.ts (n > 1 shape) ─────────────────
  group(
      'replaceWithSuggestedFragment — n > 1: new HEADS above B; B keeps its '
      'id, ¶ and tail and holds the last line', () {
    const input = ReplaceSuggestionInput(
      deletionId: SuggestionId('d'),
      insertionId: SuggestionId('i'),
      author: 'alice',
      createdAt: 1,
    );
    const xy = [
      SiblingBlockInit(
          type: 'paragraph',
          inlineContent: InlineContent([TextItem(text: 'X')])),
      SiblingBlockInit(
          type: 'paragraph',
          inlineContent: InlineContent([TextItem(text: 'Y')])),
    ];

    test('collapsed span mid-B: H = [a] + X (keyed ¶); B = Y + "bcd"', () {
      final document = _doc([
        _para('B', [_t('abcd')]),
        _para('T', [_t('t')]),
      ]);
      final r = replaceWithSuggestedFragment(
          document, _span('B', 1, 'B', 1), xy, input, createTestAllocator('f'));
      final s = r.result.state;
      final h = getBlock(s, _id('B'))!.prevSiblingId!;
      expect(_shape(s), '${h.value}:"aX" B:"Ybcd" T:"t"');
      expect(getBlock(s, h)?.breakSuggestion?.insertionId,
          const SuggestionId('i'));
      expect(getBlock(s, _id('B'))?.breakSuggestion, isNull);
      expect(endMarkOf(s, h)?.kind, BoundaryMarkKind.split);
      expect(r.endPosition, Position(blockId: _id('B'), offset: 1));
      final y = _items(s, 'B')!.first as TextItem;
      expect(y.text, 'Y');
      expect(y.attrs[insertionSuggestionAttr], 'i');
    });

    test(
        'a MIDDLE line keeps its own type; the first line takes B\'s type; '
        'B holds the last line', () {
      final document = _doc([
        _para('P1', [_t('before')]),
        _para('P2', [_t('after')]),
      ]);
      final r = replaceWithSuggestedFragment(
        document,
        _span('P1', 0, 'P1', 0),
        const [
          SiblingBlockInit(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'intro')])),
          SiblingBlockInit(
              type: 'heading',
              attrs: {'level': 1},
              inlineContent: InlineContent([TextItem(text: 'H')])),
          SiblingBlockInit(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'end')])),
        ],
        input,
        createTestAllocator('g'),
      );
      final s = r.result.state;
      final seq = <BlockId>[];
      for (var c = getBlock(s, _id('doc'))?.firstChildId;
          c != null;
          c = getBlock(s, c)?.nextSiblingId) {
        seq.add(c);
      }
      expect(seq, hasLength(4));
      expect(seq[2], _id('P1'));
      expect(_text(s, 'P1'), 'endbefore');
      expect(getBlock(s, _id('P1'))?.type, 'paragraph');
      final heading = getBlock(s, seq[1])!;
      expect(heading.type, 'heading');
      expect(heading.attrs['level'], 1);
      expect(_text(s, seq[0].value), 'intro');
      expect(r.endPosition, Position(blockId: _id('P1'), offset: 3));
    });

    test(
        'cross-block n > 1: B holds the last line + its struck tail and its '
        'own (deletion-keyed) ¶; accept / reject round-trip', () {
      State make() => _doc([
            _para('B', [_t('abc')]),
            _para('E', [_t('def')]),
          ]);
      final r = replaceWithSuggestedFragment(
          make(), _span('B', 1, 'E', 2), xy, input, createTestAllocator('h'));
      final s = r.result.state;
      final h = getBlock(s, _id('B'))!.prevSiblingId!;
      expect(_shape(s), '${h.value}:"aX" B:"Ybc" E:"def"');
      expect(getBlock(s, h)?.breakSuggestion?.insertionId,
          const SuggestionId('i'));
      expect(getBlock(s, _id('B'))?.breakSuggestion?.deletionId,
          const SuggestionId('d'));
      expect(endMarkOf(s, _id('B'))?.kind, BoundaryMarkKind.join);
      expect(r.endPosition, Position(blockId: _id('B'), offset: 1));
    });
  });
}
