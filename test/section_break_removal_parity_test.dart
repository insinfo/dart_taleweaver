// Section break insertion / removal parity (ports of
// `state/ops/merge-section.test.ts` (`deleteSectionBreak`),
// `editor/actions/section-break.test.ts`,
// `editor/actions/section-break-removal.test.ts` and the section cases of
// `state/break-suggestion-tags.test.ts`).
//
// Upstream (Word): a section break IS the ¶ of its section's last paragraph.
// Inserting one SPLITS the caret's paragraph P — the new empty-or-prefix head
// H (new id) ends the new section S′, which copies the containing section's
// attrs; the tail keeps P's id in the containing section. Deleting it
// (`deleteSectionBreak`) merges the section's last paragraph with the next
// one by the paragraph rule (the RIGHT paragraph survives) and the content
// joins the FOLLOWING section, which keeps its id and attrs. So a break
// inserted at a paragraph start and then removed leaves the boundary
// paragraphs separate (only the empty H goes).
//
// Dart model notes: a section-less Dart document has no implicit final
// section — the first break wraps the root's blocks in two new sections; a
// legacy section ending in an object (never produced by the Dart break) only
// merges the sections.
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
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/merge_section.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

BlockId _id(String s) => BlockId(s);

/// A block-tree node: a text leaf ([text] non-null), an object (no text, no
/// children) or a container.
class _N {
  final String id;
  final String type;
  final Map<String, dynamic> attrs;
  final String? text;
  final List<_N> children;
  const _N(this.id, this.type,
      {this.attrs = const {}, this.text, this.children = const []});
}

_N _p(String id, String text,
        {String type = 'paragraph', Map<String, dynamic> attrs = const {}}) =>
    _N(id, type, attrs: attrs, text: text);

_N _sec(String id, List<_N> children,
        {Map<String, dynamic> attrs = const {}}) =>
    _N(id, 'section', attrs: attrs, children: children);

_N _img(String id) =>
    _N(id, 'image', attrs: const {'src': 'x.png', 'width': 10, 'height': 10});

/// A 1×1 table [id] whose cell paragraph is [cellPara].
_N _table(String id, String cellPara) => _N(id, 'table', children: [
      _N('$id-r', 'table-row', children: [
        _N('$id-c', 'table-cell', children: [_p(cellPara, '')]),
      ]),
    ]);

State _build(List<_N> rootChildren) {
  final blocks = <Block>[];
  void add(_N n, String? parent, String? prev, String? next) {
    blocks.add(Block(
      id: _id(n.id),
      type: n.type,
      attrs: n.attrs,
      parentId: parent == null ? null : _id(parent),
      prevSiblingId: prev == null ? null : _id(prev),
      nextSiblingId: next == null ? null : _id(next),
      firstChildId: n.children.isEmpty ? null : _id(n.children.first.id),
      lastChildId: n.children.isEmpty ? null : _id(n.children.last.id),
      inlineContent: n.text == null
          ? null
          : InlineContent([if (n.text!.isNotEmpty) TextItem(text: n.text!)]),
    ));
    for (var i = 0; i < n.children.length; i++) {
      add(
        n.children[i],
        n.id,
        i == 0 ? null : n.children[i - 1].id,
        i == n.children.length - 1 ? null : n.children[i + 1].id,
      );
    }
  }

  add(_N('doc', 'document', children: rootChildren), null, null, null);
  return buildStateFromBlocks(
      BuildStateFromBlocksArgs(rootId: _id('doc'), blocks: blocks));
}

List<String> _children(State s, String parent) => [
      for (var c = getBlock(s, _id(parent))?.firstChildId;
          c != null;
          c = getBlock(s, c)?.nextSiblingId)
        c.value,
    ];

String _text(State s, String id) =>
    (getBlock(s, _id(id))?.inlineContent?.items ?? const <InlineItem>[])
        .map((i) => i is TextItem ? i.text : '￼')
        .join();

/// Leaves in document order as `id:"text"` (objects as their id), each
/// suffixed with `/S` when it ends a non-final doc-root section S.
String _shape(State s) {
  final out = <String>[];
  void walk(String parent) {
    for (final id in _children(s, parent)) {
      final b = getBlock(s, _id(id))!;
      if (b.firstChildId != null && b.type != 'table') {
        walk(id);
        continue;
      }
      var entry = b.inlineContent == null ? id : '$id:"${_text(s, id)}"';
      final sec = b.nextSiblingId == null && b.parentId != null
          ? getBlock(s, b.parentId!)
          : null;
      if (sec != null && sec.type == 'section' && sec.nextSiblingId != null) {
        entry = '$entry/${sec.id.value}';
      }
      out.add(entry);
    }
  }

  walk('doc');
  return out.join(' ');
}

int _sectionCount(State s) => _children(s, 'doc')
    .where((id) => getBlock(s, _id(id))?.type == 'section')
    .length;

Selection _caret(String b, int o) => Selection(
      anchor: Position(blockId: _id(b), offset: o),
      focus: Position(blockId: _id(b), offset: o),
    );

EditorState _editor(State s, String b, [int o = 0]) => EditorState(
      state: s,
      selection: _caret(b, o),
      history: createHistory(s),
      containerWidth: 800,
    );

EditorState _at(EditorState e, String b, int o) =>
    reduceEditor(e, SetSelectionAction(_caret(b, o)));

const _direct = EditorConfig();

var _clock = 0;
EditorConfig _suggesting() =>
    EditorConfig(suggestingAuthor: 'alice', now: () => ++_clock);

/// `doc → [p1 "one", p2 "two", p3 "three", p4 "four"]`, caret at (b, o).
EditorState _four(String b, [int o = 0]) => _editor(
      _build([
        _p('p1', 'one'),
        _p('p2', 'two'),
        _p('p3', 'three'),
        _p('p4', 'four'),
      ]),
      b,
      o,
    );

/// SECTION_BREAK at (p3, 0): `doc → [secA{p1, p2, H}, secB{p3, p4}]`.
({EditorState editor, String secA, String secB, String head}) _broken() {
  final e = reduceEditor(_four('p3'), const SectionBreakAction(), _direct);
  final sections = _children(e.state, 'doc');
  if (sections.length != 2) {
    throw StateError('fixture: expected 2 sections, got ${sections.length}');
  }
  final head = _children(e.state, sections[0])[2];
  return (editor: e, secA: sections[0], secB: sections[1], head: head);
}

void main() {
  // ── merge-section.test.ts ─────────────────────────────────────────────────
  group('deleteSectionBreak', () {
    test(
        'merges the section\'s last paragraph with the next one; the content '
        'takes the FOLLOWING section', () {
      final document = _build([
        _sec('S1', [
          _p('a', 'a'),
          _p('b', 'b', type: 'heading', attrs: {'level': 1}),
        ], attrs: {
          'pageWidth': 50
        }),
        _sec('F', [_p('c', 'c'), _p('d', 'd')], attrs: {'pageWidth': 100}),
      ]);
      final r = deleteSectionBreak(document, _id('S1'));
      expect(_shape(r.state), 'a:"a" c:"bc" d:"d"');
      expect(_children(r.state, 'doc'), ['F']);
      expect(_children(r.state, 'F'), ['a', 'c', 'd']);
      expect(getBlock(r.state, _id('F'))!.attrs, {'pageWidth': 100});
      expect(getBlock(r.state, _id('S1')), isNull);
      // Paragraph rule: the non-empty left paragraph's formatting is applied
      // to the survivor.
      expect(getBlock(r.state, _id('c'))!.type, 'heading');
      expect(getBlock(r.state, _id('c'))!.attrs, {'level': 1});
      expect(getBlock(r.state, _id('a'))!.parentId, _id('F'));
      expect(r.dirtyIds.map((i) => i.value),
          containsAll(['a', 'b', 'c', 'S1', 'F', 'doc']));
    });

    test(
        'three sections: deleting the middle break leaves the first section '
        'untouched', () {
      final document = _build([
        _sec('S1', [_p('a', 'a')]),
        _sec('S2', [_p('b', 'b')], attrs: {'pageWidth': 2}),
        _sec('F', [_p('c', 'c')], attrs: {'pageWidth': 3}),
      ]);
      final r = deleteSectionBreak(document, _id('S2'));
      expect(_shape(r.state), 'a:"a"/S1 c:"bc"');
      expect(_children(r.state, 'doc'), ['S1', 'F']);
      expect(getBlock(r.state, _id('S1'))!.nextSiblingId, _id('F'));
      expect(getBlock(r.state, _id('F'))!.prevSiblingId, _id('S1'));
      expect(getBlock(r.state, _id('F'))!.attrs, {'pageWidth': 3});
    });

    test(
        'an empty paragraph carrying the break is removed; the next paragraph '
        'keeps its formatting', () {
      final document = _build([
        _sec('S1', [_p('a', 'a'), _p('e', '')]),
        _sec('F', [
          _p('h', 'h', type: 'heading', attrs: {'level': 1})
        ]),
      ]);
      final r = deleteSectionBreak(document, _id('S1'));
      expect(_shape(r.state), 'a:"a" h:"h"');
      expect(getBlock(r.state, _id('h'))!.type, 'heading');
      expect(getBlock(r.state, _id('e')), isNull);
    });

    test(
        'deleting the first section\'s break joins everything into the next '
        'section (Dart: no `#s0`)', () {
      final document = _build([
        _sec('S1', [_p('lead', 'x'), _p('b', 'b')]),
        _sec('F', [_p('c', 'c')]),
      ]);
      final r = deleteSectionBreak(document, _id('S1'));
      expect(_shape(r.state), 'lead:"x" c:"bc"');
      expect(getBlock(r.state, _id('lead'))!.parentId, _id('F'));
      expect(getBlock(r.state, _id('doc'))!.firstChildId, _id('F'));
      expect(getBlock(r.state, _id('F'))!.prevSiblingId, isNull);
    });

    test(
        'the final section has no break: identity no-op; a break before a '
        'table that invariant I needs is kept', () {
      final document = _build([
        _sec('S1', [_p('a', 'a')]),
        _sec('F', [_p('b', 'b')]),
      ]);
      final same = deleteSectionBreak(document, _id('F'));
      expect(identical(same.state, document), isTrue);
      expect(same.dirtyIds, isEmpty);

      final table = _build([
        _sec('S1', [_p('a', 'a')]),
        _sec('F', [_table('T', 'tc'), _p('z', 'z')]),
      ]);
      final kept = deleteSectionBreak(table, _id('S1'));
      expect(identical(kept.state, table), isTrue);
      expect(_shape(kept.state), 'a:"a"/S1 T z:"z"');
    });

    test(
        'before an object: an EMPTY section-end paragraph goes (the sections '
        'merge); after an object it stays', () {
      final removable = _build([
        _sec('S1', [_p('a', 'a'), _p('e', '')]),
        _sec('F', [_table('T', 'tc'), _p('z', 'z')]),
      ]);
      final r = deleteSectionBreak(removable, _id('S1'));
      expect(_shape(r.state), 'a:"a" T z:"z"');
      expect(_children(r.state, 'F'), ['a', 'T', 'z']);

      final kept = _build([
        _sec('S1', [_img('i'), _p('e', '')]),
        _sec('F', [_table('T', 'tc'), _p('z', 'z')]),
      ]);
      final same = deleteSectionBreak(kept, _id('S1'));
      expect(identical(same.state, kept), isTrue);
    });

    test('Dart-only: a section ending in an object only merges the sections',
        () {
      final document = _build([
        _sec('S1', [_p('a', 'a'), _img('i')]),
        _sec('F', [_p('b', 'b')]),
      ]);
      final r = deleteSectionBreak(document, _id('S1'));
      expect(_shape(r.state), 'a:"a" i b:"b"');
      expect(_children(r.state, 'doc'), ['F']);
    });

    test('validation: a missing id or a non-section throws', () {
      final document = _build([
        _sec('S1', [_p('a', 'a')]),
        _sec('F', [_p('b', 'b')]),
      ]);
      expect(
        () => deleteSectionBreak(document, _id('nope')),
        throwsA(predicate((e) => '$e'.contains('not found'))),
      );
      expect(
        () => deleteSectionBreak(document, _id('a')),
        throwsA(predicate((e) => '$e'.contains('not a section'))),
      );
    });
  });

  // ── section-break.test.ts ─────────────────────────────────────────────────
  group('SECTION_BREAK', () {
    test(
        'breaks the doc into two flat sections at the cursor\'s boundary '
        '(cursor in p3): a split whose empty head carries the break', () {
      final initial = _four('p3');
      final e = reduceEditor(initial, const SectionBreakAction(), _direct);
      expect(identical(e.state, initial.state), isFalse);
      final sections = _children(e.state, 'doc');
      expect(sections, hasLength(2));
      for (final id in sections) {
        expect(getBlock(e.state, _id(id))!.type, 'section');
      }
      final leading = _children(e.state, sections[0]);
      expect(leading.sublist(0, 2), ['p1', 'p2']);
      expect(leading, hasLength(3));
      expect(getBlock(e.state, _id(leading[2]))!.inlineContent!.items, isEmpty);
      expect(_children(e.state, sections[1]), ['p3', 'p4']);
      expect(e.selection.focus, Position(blockId: _id('p3'), offset: 0));
      expect(e.selection.anchor, Position(blockId: _id('p3'), offset: 0));
    });

    test(
        'a break at the start of the first paragraph leaves an empty paragraph '
        'carrying it (Word)', () {
      final e = reduceEditor(_four('p1'), const SectionBreakAction(), _direct);
      final sections = _children(e.state, 'doc');
      final leading = _children(e.state, sections[0]);
      expect(leading, hasLength(1));
      expect(getBlock(e.state, _id(leading[0]))!.inlineContent!.items, isEmpty);
      expect(_children(e.state, sections[1]), ['p1', 'p2', 'p3', 'p4']);
      expect(e.selection.focus, Position(blockId: _id('p1'), offset: 0));
    });

    test(
        'mid-paragraph: the head H takes the text before the caret and the '
        'paragraph\'s type + attrs; the tail keeps its id', () {
      final s = _build([
        _p('p1', 'one'),
        _p('p2', 'two', type: 'heading', attrs: {'level': 2}),
      ]);
      final e = reduceEditor(
          _editor(s, 'p2', 1), const SectionBreakAction(), _direct);
      final sections = _children(e.state, 'doc');
      final head = _children(e.state, sections[0]).last;
      expect(_shape(e.state), 'p1:"one" $head:"t"/${sections[0]} p2:"wo"');
      expect(getBlock(e.state, _id(head))!.type, 'heading');
      expect(getBlock(e.state, _id(head))!.attrs, {'level': 2});
      expect(e.selection.focus, Position(blockId: _id('p2'), offset: 0));
    });

    test(
        'an explicit section: the NEW section S′ goes before and copies its '
        'attrs; the containing section keeps its id and the tail', () {
      final s = _build([
        _sec('S', [_p('a', 'a'), _p('b', 'b'), _p('c', 'c')],
            attrs: {'pageWidth': 80}),
      ]);
      final r = applySectionBreak(
          s, Position(blockId: _id('b'), offset: 0), createTestAllocator('n'));
      final sections = _children(r.result.state, 'doc');
      expect(sections, hasLength(2));
      expect(sections[1], 'S');
      final sPrime = getBlock(r.result.state, _id(sections[0]))!;
      expect(sPrime.attrs, {'pageWidth': 80});
      expect(_children(r.result.state, sections[0]),
          ['a', r.result.state.doc.blocks.keys.firstWhere((k) => k == 'n-0')]);
      expect(_children(r.result.state, 'S'), ['b', 'c']);
      expect(getBlock(r.result.state, _id('S'))!.attrs, {'pageWidth': 80});
      expect(r.newCursorBlockId, _id('b'));
    });

    test(
        'a caret inside a top-level table breaks BEFORE the table (a fresh '
        'empty paragraph ends the new section)', () {
      final s = _build([
        _sec('S', [_p('a', 'a'), _table('T', 'tc'), _p('z', 'z')]),
      ]);
      final e = reduceEditor(
          _editor(s, 'tc', 0), const SectionBreakAction(), _direct);
      final sections = _children(e.state, 'doc');
      expect(sections, hasLength(2));
      final leading = _children(e.state, sections[0]);
      expect(leading.first, 'a');
      expect(leading, hasLength(2));
      expect(getBlock(e.state, _id(leading[1]))!.inlineContent!.items, isEmpty);
      expect(_children(e.state, 'S'), ['T', 'z']);
      expect(e.selection.focus, Position(blockId: _id('tc'), offset: 0));
    });

    test('a caret outside the main tree is a no-op', () {
      // The caret is placed directly: SET_SELECTION refuses a span on an
      // unknown block (TS `handleSetSelection` cross-context backstop).
      final e = _four('missing');
      final out = reduceEditor(e, const SectionBreakAction(), _direct);
      expect(identical(out.state, e.state), isTrue);
    });
  });

  // ── section-break-removal.test.ts ─────────────────────────────────────────
  group('section-break removal — Backspace at the section boundary', () {
    test('removes the break and keeps the boundary paragraphs SEPARATE', () {
      final (:editor, :secA, :secB, :head) = _broken();
      expect(_sectionCount(editor.state), 2);
      expect(editor.selection.focus, Position(blockId: _id('p3'), offset: 0));

      final e = reduceEditor(editor, const DeleteBackwardAction(), _direct);
      expect(identical(e.state, editor.state), isFalse);
      // One step: ¶H goes, H's empty content merges into p3 (survivor R) and
      // the content joins the FOLLOWING section, which keeps its id.
      expect(_sectionCount(e.state), 1);
      expect(getBlock(e.state, _id(secA)), isNull);
      expect(getBlock(e.state, _id(head)), isNull);
      expect(_children(e.state, 'doc'), [secB]);
      expect(_children(e.state, secB), ['p1', 'p2', 'p3', 'p4']);
      // Boundary paragraphs STILL SEPARATE.
      expect(_text(e.state, 'p2'), 'two');
      expect(_text(e.state, 'p3'), 'three');
      expect(getBlock(e.state, _id('p2'))!.nextSiblingId, _id('p3'));
      // Caret unchanged — p3 kept its id.
      expect(e.selection.focus, Position(blockId: _id('p3'), offset: 0));
      expect(e.selection.anchor, Position(blockId: _id('p3'), offset: 0));
    });

    test('a SECOND Backspace then merges the boundary paragraphs', () {
      final (:editor, secA: _, secB: _, head: _) = _broken();
      var e = reduceEditor(editor, const DeleteBackwardAction(), _direct);
      expect(_text(e.state, 'p2'), 'two');
      expect(_text(e.state, 'p3'), 'three');
      e = reduceEditor(e, const DeleteBackwardAction(), _direct);
      expect(getBlock(e.state, _id('p2')), isNull);
      expect(_text(e.state, 'p3'), 'twothree');
      expect(e.selection.focus, Position(blockId: _id('p3'), offset: 3));
    });

    test(
        'between two non-empty paragraphs the paragraphs merge (survivor = '
        'the next section\'s first paragraph); caret at the seam', () {
      final s = _build([
        _sec('S1', [_p('a', 'one'), _p('b', 'A')]),
        _sec('S2', [_p('c', 'B'), _p('d', 'two')], attrs: {'pageWidth': 9}),
      ]);
      final e = reduceEditor(
          _editor(s, 'c', 0), const DeleteBackwardAction(), _direct);
      expect(_shape(e.state), 'a:"one" c:"AB" d:"two"');
      expect(_children(e.state, 'doc'), ['S2']);
      expect(getBlock(e.state, _id('S2'))!.attrs, {'pageWidth': 9});
      expect(e.selection.focus, Position(blockId: _id('c'), offset: 1));
      expect(e.lastDirtyIds!.map((i) => i.value),
          containsAll(['a', 'b', 'c', 'S1', 'S2', 'doc']));
    });
  });

  group('section-break removal — Delete (forward) at the section boundary', () {
    test('removes the break from the end of the previous section\'s last block',
        () {
      final (:editor, :secA, :secB, :head) = _broken();
      final placed = _at(editor, head, 0);
      final e = reduceEditor(placed, const DeleteForwardAction(), _direct);
      expect(identical(e.state, placed.state), isFalse);
      expect(_sectionCount(e.state), 1);
      expect(getBlock(e.state, _id(secA)), isNull);
      expect(_children(e.state, secB), ['p1', 'p2', 'p3', 'p4']);
      expect(_text(e.state, 'p2'), 'two');
      expect(_text(e.state, 'p3'), 'three');
      // The caret's paragraph merged into p3 (survivor R): caret at p3's start.
      expect(e.selection.focus, Position(blockId: _id('p3'), offset: 0));
    });

    test(
        'Delete at the end of a non-empty paragraph before the break-carrying '
        '¶ merges that paragraph into it (not a section removal)', () {
      final (:editor, :secA, secB: _, :head) = _broken();
      final e = reduceEditor(
          _at(editor, 'p2', 3), const DeleteForwardAction(), _direct);
      expect(_sectionCount(e.state), 2);
      expect(getBlock(e.state, _id('p2')), isNull);
      expect(_text(e.state, head), 'two');
      expect(_children(e.state, secA), ['p1', head]);
    });

    test('a non-empty paragraph: the caret goes to the seam in the survivor',
        () {
      final s = _build([
        _sec('S1', [_p('a', 'A')]),
        _sec('S2', [_p('b', 'B')]),
      ]);
      final e = reduceEditor(
          _editor(s, 'a', 1), const DeleteForwardAction(), _direct);
      expect(_shape(e.state), 'b:"AB"');
      expect(_children(e.state, 'doc'), ['S2']);
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 1));
    });

    test('a break invariant I keeps (text before a table) is a no-op', () {
      final s = _build([
        _sec('S1', [_p('a', 'A')]),
        _sec('S2', [_table('T', 'tc'), _p('z', 'z')]),
      ]);
      final start = _editor(s, 'a', 1);
      final e = reduceEditor(start, const DeleteForwardAction(), _direct);
      expect(identical(e.state, start.state), isTrue);
    });
  });

  group('section-break removal — non-section-boundary cases unchanged', () {
    test(
        'Backspace at the start of the FIRST section\'s first block is a no-op',
        () {
      final (:editor, :secA, secB: _, head: _) = _broken();
      final first = getBlock(editor.state, _id(secA))!.firstChildId!;
      final placed = _at(editor, first.value, 0);
      final e = reduceEditor(placed, const DeleteBackwardAction(), _direct);
      expect(identical(e.state, placed.state), isTrue);
      expect(e.selection, placed.selection);
    });

    test(
        'Backspace at the start of a NON-first block within a section does '
        'the normal same-parent merge', () {
      final (:editor, :secA, secB: _, :head) = _broken();
      final e = reduceEditor(
          _at(editor, 'p2', 0), const DeleteBackwardAction(), _direct);
      expect(getBlock(e.state, _id('p1')), isNull);
      expect(_text(e.state, 'p2'), 'onetwo');
      expect(_sectionCount(e.state), 2);
      expect(_children(e.state, secA), ['p2', head]);
      expect(e.selection.focus, Position(blockId: _id('p2'), offset: 3));
    });

    test('a cross-section range delete is refused (no-op)', () {
      final (:editor, secA: _, secB: _, head: _) = _broken();
      final ranged = reduceEditor(
        editor,
        SetSelectionAction(Selection(
          anchor: Position(blockId: _id('p2'), offset: 1),
          focus: Position(blockId: _id('p3'), offset: 2),
        )),
      );
      final e = reduceEditor(ranged, const DeleteBackwardAction(), _direct);
      expect(identical(e.state, ranged.state), isTrue);
      expect(_sectionCount(e.state), 2);
    });
  });

  group('section-break removal — undo', () {
    test('Undo restores the section break after a Backspace removal', () {
      final (:editor, secA: _, secB: _, head: _) = _broken();
      var e = reduceEditor(editor, const DeleteBackwardAction(), _direct);
      expect(_sectionCount(e.state), 1);
      e = reduceEditor(e, const UndoAction());
      expect(_sectionCount(e.state), 2);
      final sections = _children(e.state, 'doc');
      expect(getBlock(e.state, _id('p1'))!.parentId!.value, sections[0]);
      expect(getBlock(e.state, _id('p2'))!.parentId!.value, sections[0]);
      expect(getBlock(e.state, _id('p3'))!.parentId!.value, sections[1]);
      expect(getBlock(e.state, _id('p4'))!.parentId!.value, sections[1]);
      e = reduceEditor(e, const RedoAction());
      expect(_sectionCount(e.state), 1);
    });

    test('Undo restores the break and the merged paragraphs (Delete)', () {
      final s = _build([
        _sec('S1', [_p('a', 'A')], attrs: {'pageWidth': 7}),
        _sec('S2', [_p('b', 'B')]),
      ]);
      var e = reduceEditor(
          _editor(s, 'a', 1), const DeleteForwardAction(), _direct);
      expect(_shape(e.state), 'b:"AB"');
      e = reduceEditor(e, const UndoAction());
      expect(_shape(e.state), 'a:"A"/S1 b:"B"');
      expect(getBlock(e.state, _id('S1'))!.attrs, {'pageWidth': 7});
    });
  });

  group('section-break removal — section-less doc unaffected', () {
    test('Backspace at the start of a non-first plain block still merges', () {
      final e =
          reduceEditor(_four('p2'), const DeleteBackwardAction(), _direct);
      expect(getBlock(e.state, _id('p1')), isNull);
      expect(_text(e.state, 'p2'), 'onetwo');
      expect(e.selection.focus, Position(blockId: _id('p2'), offset: 3));
    });

    test('Backspace at the start of the doc\'s first block is a no-op', () {
      final start = _four('p1');
      final e = reduceEditor(start, const DeleteBackwardAction(), _direct);
      expect(identical(e.state, start.state), isTrue);
      expect(e.selection, start.selection);
    });

    test('Delete (forward) mid-doc still merges the next block', () {
      final e =
          reduceEditor(_four('p1', 3), const DeleteForwardAction(), _direct);
      expect(getBlock(e.state, _id('p1')), isNull);
      expect(_text(e.state, 'p2'), 'onetwo');
      expect(e.selection.focus, Position(blockId: _id('p2'), offset: 3));
    });
  });

  group('MergeSectionAction (Dart-only)', () {
    test('deletes the break before the section: the content joins it', () {
      final s = _build([
        _sec('S1', [_p('a', 'A')], attrs: {'pageWidth': 1}),
        _sec('S2', [_p('b', 'B')], attrs: {'pageWidth': 2}),
      ]);
      final e = reduceEditor(
          _editor(s, 'a', 1), const MergeSectionAction('S2'), _direct);
      expect(_shape(e.state), 'b:"AB"');
      expect(_children(e.state, 'doc'), ['S2']);
      expect(getBlock(e.state, _id('S2'))!.attrs, {'pageWidth': 2});
      // The caret in the merged-away paragraph is rebased into the survivor.
      expect(e.selection.focus, Position(blockId: _id('b'), offset: 1));
      final first = reduceEditor(
          _editor(s, 'a', 1), const MergeSectionAction('S1'), _direct);
      expect(identical(first.state, s), isTrue);
    });
  });

  // ── break-suggestion-tags.test.ts (section cases) ─────────────────────────
  group('tracked section breaks', () {
    test(
        'a suggested section break keys the section-end ¶; reject merges the '
        'paragraphs AND the sections, accept keeps them', () {
      State s0() => _build([_p('p', 'abcd')]);
      const input = SuggestionMintInput(
          id: SuggestionId('sb'), author: 'alice', createdAt: 1);
      final r = applySectionBreakAsSuggestion(
          s0(),
          Position(blockId: _id('p'), offset: 2),
          createTestAllocator('n'),
          input);
      final s = r.result.state;
      // p is the first block of the following section; the head ends the new
      // section.
      expect(getBlock(s, _id('p'))!.prevSiblingId, isNull);
      final sections = _children(s, 'doc');
      final head = _children(s, sections[0]).single;
      expect(_shape(s), '$head:"ab"/${sections[0]} p:"cd"');
      expect(getBlock(s, _id(head))!.breakSuggestion,
          const BreakSuggestion(insertionId: SuggestionId('sb')));
      expect(endMarkOf(s, _id(head))?.kind, BoundaryMarkKind.sectionInsert);

      final rejected = rejectSuggestion(s, const SuggestionId('sb'));
      expect(_shape(rejected.state), 'p:"abcd"');
      expect(_sectionCount(rejected.state), 1);

      final fresh = applySectionBreakAsSuggestion(
          s0(),
          Position(blockId: _id('p'), offset: 2),
          createTestAllocator('n'),
          input);
      final before = _shape(fresh.result.state);
      final kept =
          acceptSuggestion(fresh.result.state, const SuggestionId('sb'));
      expect(_shape(kept.state), before);
      expect(getBlock(kept.state, _id(head))!.breakSuggestion, isNull);
    });

    test(
        'a suggested deletion of a section-end ¶ (Backspace across the break) '
        'is one key; accept deletes the break in one step', () {
      State two() => _build([
            _sec('s1', [_p('a', 'A')], attrs: {'columnCount': 2}),
            _sec('s2', [_p('b', 'B')]),
          ]);
      const input = SuggestionMintInput(
          id: SuggestionId('sj'), author: 'alice', createdAt: 1);
      final keyed = markParagraphMarkDeletion(two(), _id('a'), input).state;
      expect(getBlock(keyed, _id('a'))!.breakSuggestion,
          const BreakSuggestion(deletionId: SuggestionId('sj')));
      expect(endMarkOf(keyed, _id('a'))?.kind, BoundaryMarkKind.sectionJoin);
      final accepted = acceptSuggestion(keyed, const SuggestionId('sj'));
      expect(_shape(accepted.state), 'b:"AB"');
      // The content takes the FOLLOWING (last) section.
      expect(getBlock(accepted.state, _id('b'))!.parentId,
          getBlock(accepted.state, _id('doc'))!.lastChildId);
      expect(getBlock(accepted.state, _id('s1')), isNull);

      final again = markParagraphMarkDeletion(two(), _id('a'), input).state;
      final rejected = rejectSuggestion(again, const SuggestionId('sj'));
      expect(_shape(rejected.state), 'a:"A"/s1 b:"B"');
    });

    test(
        'Backspace over one\'s OWN pending break inserted mid-paragraph '
        'rejoins the paragraph (no records)', () {
      final s = _build([_p('p', 'abcd')]);
      var e = reduceEditor(
          _editor(s, 'p', 2), const SectionBreakAction(), _suggesting());
      expect(_sectionCount(e.state), 2);
      expect(e.selection.focus, Position(blockId: _id('p'), offset: 0));
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      expect(_shape(e.state), 'p:"abcd"');
      expect(getSuggestions(e.state), isEmpty);
      expect(e.selection.focus, Position(blockId: _id('p'), offset: 2));
    });
  });

  // ── position mapping ──────────────────────────────────────────────────────
  group('createPositionMapping across a section break', () {
    test(
        'deleteSectionBreak: a position in the merged-away paragraph maps '
        'into the next section\'s first paragraph', () {
      final prev = _build([
        _sec('S1', [_p('a', 'one'), _p('b', 'AB')]),
        _sec('F', [_p('c', 'CD'), _p('d', 'two')]),
      ]);
      for (final id in ['S1', 'F', 'a', 'b', 'c', 'd']) {
        getBlock(prev, _id(id));
      }
      final r = deleteSectionBreak(prev, _id('S1'));
      final mapping = createPositionMapping(prev, r.state, r.dirtyIds);
      final inB = mapping.map(Position(blockId: _id('b'), offset: 1));
      expect(inB.position, Position(blockId: _id('c'), offset: 1));
      expect(inB.deleted, isFalse);
      expect(mapping.map(Position(blockId: _id('c'), offset: 1)).position,
          Position(blockId: _id('c'), offset: 3));
      expect(mapping.map(Position(blockId: _id('a'), offset: 2)).position,
          Position(blockId: _id('a'), offset: 2));
      expect(mapping.restructured(_id('b')), isTrue);
    });

    test(
        'applySectionBreak: the text before the caret maps into the head in '
        'the new section, the rest stays in the tail', () {
      final prev = _build([_p('p1', 'one'), _p('p2', 'two')]);
      for (final id in ['doc', 'p1', 'p2']) {
        getBlock(prev, _id(id));
      }
      final r = applySectionBreak(prev, Position(blockId: _id('p2'), offset: 1),
          createTestAllocator('n'));
      final head = getBlock(r.result.state,
              getBlock(r.result.state, _id('doc'))!.firstChildId!)!
          .lastChildId!;
      final mapping =
          createPositionMapping(prev, r.result.state, r.result.dirtyIds);
      expect(mapping.map(Position(blockId: _id('p2'), offset: 0)).position,
          Position(blockId: head, offset: 0));
      expect(mapping.map(Position(blockId: _id('p2'), offset: 2)).position,
          Position(blockId: _id('p2'), offset: 1));
      expect(mapping.map(Position(blockId: _id('p1'), offset: 2)).position,
          Position(blockId: _id('p1'), offset: 2));
    });
  });
}
