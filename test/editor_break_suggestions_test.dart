// Suggesting-mode paragraph marks (¶) in the editor reducer.
//
// Port of the ¶ cases of `packages/core/src/editor/actions/
// split-node-suggesting.test.ts`, `delete-backward-suggesting.test.ts`,
// `delete-forward-suggesting.test.ts` and `state/break-suggestion-tags.test.ts`.
//
// In suggesting mode (`EditorConfig.suggestingAuthor`) Enter inserts a REAL
// split whose new ¶ carries an `insertion` key (`Block.breakSuggestion`),
// Backspace / Delete across a paragraph boundary keys the ¶ as a `deletion`
// instead of merging, and a section break keys its section-end ¶. Accepting /
// rejecting resolves the key: accept insertion / reject deletion drops it;
// reject insertion / accept deletion deletes the ¶ (the paragraphs merge).
//
// A split follows upstream: the NEW block is the head (ended by the new,
// keyed ¶) and the original block keeps its id, its own ¶ and the tail (the
// caret's block). A merge follows upstream too: ¶L goes and the paragraph
// after it (R) survives with its id, ¶ and keys. A section break follows
// upstream as well: it splits the caret's paragraph (the new head carries the
// keyed section-end ¶), and rejecting it deletes that ¶ — the paragraphs
// rejoin and the content goes back into the FOLLOWING section.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

const _direct = EditorConfig();

var _clock = 0;

/// A suggesting config for [author] with a strictly increasing clock (so
/// suggestion ids never collide).
EditorConfig _suggesting([String author = 'alice']) =>
    EditorConfig(suggestingAuthor: author, now: () => ++_clock);

Selection _caret(BlockId b, int o) => Selection(
      anchor: Position(blockId: b, offset: o),
      focus: Position(blockId: b, offset: o),
    );

EditorState _at(EditorState e, BlockId b, int o) =>
    reduceEditor(e, SetSelectionAction(_caret(b, o)));

EditorState _select(EditorState e, BlockId b, int from, int to) => reduceEditor(
      e,
      SetSelectionAction(Selection(
        anchor: Position(blockId: b, offset: from),
        focus: Position(blockId: b, offset: to),
      )),
    );

String _text(State s, BlockId b) =>
    (getBlock(s, b)?.inlineContent?.items ?? const <InlineItem>[])
        .whereType<TextItem>()
        .map((i) => i.text)
        .join();

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

/// The text leaves in document order as `text` (objects omitted).
List<String> _read(State s) => [for (final id in _leaves(s)) _text(s, id)];

BreakSuggestion? _keys(State s, BlockId b) => getBlock(s, b)?.breakSuggestion;

List<String> _kinds(State s) =>
    getSuggestions(s).map((r) => r.kind).toList()..sort();

/// Direct-mode paragraphs [texts] (one per Enter), caret at the end.
EditorState _paras(List<String> texts) {
  var e = createInitialEditorState();
  for (var i = 0; i < texts.length; i++) {
    if (i > 0) e = reduceEditor(e, const SplitNodeAction(), _direct);
    if (texts[i].isNotEmpty) {
      e = reduceEditor(e, InsertTextAction(texts[i]), _direct);
    }
  }
  return e;
}

LeafBlockNode _p(String text) => LeafBlockNode(
      type: 'paragraph',
      inlineContent: InlineContent([if (text.isNotEmpty) TextItem(text: text)]),
    );

EditorState _editorOf(State doc, BlockId b, int o) => EditorState(
      state: doc,
      selection: _caret(b, o),
      history: createHistory(doc),
      containerWidth: 800,
    );

/// doc > s1["A"] | s2["B"]: ¶A is the section-end item of s1.
({EditorState editor, BlockId a, BlockId b}) _twoSections() {
  final doc = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: [
      ContainerBlockNode(type: 'section', children: [_p('A')]),
      ContainerBlockNode(type: 'section', children: [_p('B')]),
    ]),
    const {},
    createTestAllocator('sec'),
  );
  final ids = _leaves(doc);
  return (editor: _editorOf(doc, ids[1], 0), a: ids[0], b: ids[1]);
}

int _sectionCount(State s) {
  var n = 0;
  var cur = getBlock(s, s.rootId)?.firstChildId;
  while (cur != null) {
    final b = getBlock(s, cur)!;
    if (b.type == 'section') n++;
    cur = b.nextSiblingId;
  }
  return n;
}

void main() {
  group('Enter (SPLIT_NODE) in suggesting mode', () {
    test(
        'collapsed mid-paragraph: a REAL split whose new ¶ (the head\'s) is '
        'keyed, one insertion record, caret at the tail start, undoable', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 3);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());

      final head = getBlock(e.state, p)!.prevSiblingId!;
      expect(_text(e.state, head), 'abc');
      expect(_text(e.state, p), 'def');
      final records = getSuggestions(e.state);
      expect(records, hasLength(1));
      expect(records.single.kind, 'insertion');
      expect(records.single.author, 'alice');
      expect(_keys(e.state, head)?.insertionId, records.single.id);
      expect(_keys(e.state, head)?.deletionId, isNull);
      expect(_keys(e.state, p), isNull);
      expect(endMarkOf(e.state, head)?.kind, BoundaryMarkKind.split);
      expect(endMarkOf(e.state, p), isNull);
      // No inline break embed is written (schema 3).
      expect(
          getBlock(e.state, head)!.inlineContent!.items.whereType<EmbedItem>(),
          isEmpty);
      expect(e.selection.focus, Position(blockId: p, offset: 0));

      expect(e.history.canUndo, isTrue);
      e = reduceEditor(e, const UndoAction());
      expect(_text(e.state, p), 'abcdef');
      expect(getBlock(e.state, p)!.prevSiblingId, isNull);
      expect(getBlock(e.state, head), isNull);
      expect(_keys(e.state, p), isNull);
      expect(getSuggestions(e.state), isEmpty);
    });

    test('collapsed at START: the empty head above carries the keyed ¶', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 0);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      final head = getBlock(e.state, p)!.prevSiblingId!;
      expect(_text(e.state, head), '');
      expect(_text(e.state, p), 'abcdef');
      expect(endMarkOf(e.state, head)?.kind, BoundaryMarkKind.split);
      expect(_keys(e.state, p), isNull);
      expect(e.selection.focus, Position(blockId: p, offset: 0));
    });

    test(
        'collapsed at the END of a heading: the head stays a heading with the '
        'keyed ¶; the empty tail takes the follow-on type', () {
      var e = createInitialEditorState();
      final h = e.selection.focus.blockId;
      e = reduceEditor(e, const SetBlockTypeAction('heading'));
      e = reduceEditor(e, const InsertTextAction('Title'));
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      // The head (new id) keeps the heading; B (the empty tail) takes the
      // follow-on type.
      final head = getBlock(e.state, h)!.prevSiblingId!;
      expect(getBlock(e.state, head)!.type, 'heading');
      expect(_text(e.state, head), 'Title');
      expect(endMarkOf(e.state, head)?.kind, BoundaryMarkKind.split);
      expect(getBlock(e.state, h)!.type, 'paragraph');
      expect(getBlock(e.state, h)!.attrs, isEmpty);
      expect(_keys(e.state, h), isNull);
      expect(e.selection.focus, Position(blockId: h, offset: 0));
      expect(_kinds(e.state), ['insertion']);
    });

    test('direct mode (regression): a plain untracked split', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 3);
      e = reduceEditor(e, const SplitNodeAction(), _direct);
      expect(_read(e.state), ['abc', 'def']);
      for (final id in _leaves(e.state)) {
        expect(_keys(e.state, id), isNull);
        expect(endMarkOf(e.state, id), isNull);
      }
      expect(getSuggestions(e.state), isEmpty);
    });

    test(
        'single-block non-collapsed Enter: the selection is struck (stays) and '
        'the suggested split lands after it; one undo reverts all', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _select(e, p, 1, 4);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());

      final head = getBlock(e.state, p)!.prevSiblingId!;
      expect(_text(e.state, head), 'abcd');
      expect(_text(e.state, p), 'ef');
      expect(endMarkOf(e.state, head)?.kind, BoundaryMarkKind.split);
      final bcd = getBlock(e.state, head)!
          .inlineContent!
          .items
          .whereType<TextItem>()
          .firstWhere((i) => i.text == 'bcd');
      expect(bcd.attrs[deletionSuggestionAttr], isA<String>());
      expect(_kinds(e.state), ['deletion', 'insertion']);
      expect(e.selection.focus, Position(blockId: p, offset: 0));

      e = reduceEditor(e, const UndoAction());
      expect(_read(e.state), ['abcdef']);
      expect(_keys(e.state, p), isNull);
      expect(getSuggestions(e.state), isEmpty);
    });

    test('ACCEPT keeps the break and drops the key; REJECT merges it back', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 3);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      final id = getSuggestions(e.state).single.id.value;

      final accepted = reduceEditor(e, AcceptSuggestionAction(id));
      expect(_read(accepted.state), ['abc', 'def']);
      for (final leaf in _leaves(accepted.state)) {
        expect(_keys(accepted.state, leaf), isNull);
      }
      expect(getSuggestions(accepted.state), isEmpty);

      var r = _paras(['abcdef']);
      final q = r.selection.focus.blockId;
      r = _at(r, q, 3);
      r = reduceEditor(r, const SplitNodeAction(), _suggesting());
      final head = getBlock(r.state, q)!.prevSiblingId!;
      r = reduceEditor(r, InsertTextAction('X'), _direct); // caret (q, 1)
      expect(r.selection.focus, Position(blockId: q, offset: 1));
      final rid = getSuggestions(r.state).single.id.value;
      r = reduceEditor(r, RejectSuggestionAction(rid));
      expect(_read(r.state), ['abcXdef']);
      // TS merge convention: ¶head goes; the paragraph after it (q, the
      // tail) survives holding the head's content first.
      expect(getBlock(r.state, head), isNull);
      expect(_keys(r.state, q), isNull);
      expect(getSuggestions(r.state), isEmpty);
      // The caret (after "X" in q) is rebased past the merged-in head.
      expect(r.selection.focus, Position(blockId: q, offset: 4));
    });

    test('ACCEPT_ALL / REJECT_ALL and group resolution of a struck split', () {
      EditorState make() {
        var e = _paras(['abcdef']);
        final p = e.selection.focus.blockId;
        e = _select(e, p, 1, 4);
        return reduceEditor(e, const SplitNodeAction(), _suggesting());
      }

      final accepted = reduceEditor(make(), const AcceptAllSuggestionsAction());
      expect(_read(accepted.state), ['a', 'ef']);
      expect(getSuggestions(accepted.state), isEmpty);

      final rejected = reduceEditor(make(), const RejectAllSuggestionsAction());
      expect(_read(rejected.state), ['abcdef']);
      expect(getSuggestions(rejected.state), isEmpty);
      for (final id in _leaves(rejected.state)) {
        expect(_keys(rejected.state, id), isNull);
      }

      final grouped = make();
      final ins = getSuggestions(grouped.state)
          .firstWhere((r) => r.kind == 'insertion');
      final g = reduceEditor(
          grouped, RejectSuggestionGroupAction(suggestionGroupOf(ins)));
      expect(_read(g.state), ['abcdef']);
      expect(_kinds(g.state), ['deletion']);
    });

    test(
        'a direct split of a block whose ¶ is keyed leaves the key on the tail '
        '(its own ¶)', () {
      // "ab" | "cd" with alice's pending join on ¶"ab".
      var e = _paras(['ab', 'cd']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      expect(_keys(e.state, ids[0])?.deletionId, isNotNull);
      // A direct Enter inside "ab": the NEW ¶ ends "a"; the keyed ¶ ends "b".
      e = _at(e, ids[0], 1);
      e = reduceEditor(e, const SplitNodeAction(), _direct);
      final head = getBlock(e.state, ids[0])!.prevSiblingId!;
      expect(_read(e.state), ['a', 'b', 'cd']);
      expect(_keys(e.state, head), isNull);
      expect(_keys(e.state, ids[0])?.deletionId, isNotNull);
      expect(endMarkOf(e.state, ids[0])?.kind, BoundaryMarkKind.join);
    });

    test(
        'a combined insertion + deletion on one ¶: either resolve order ends '
        'with the ¶ gone and no records', () {
      EditorState both() {
        var e = _paras(['abcd']);
        final p = e.selection.focus.blockId;
        e = _at(e, p, 2);
        e = reduceEditor(e, const SplitNodeAction(), _suggesting('alice'));
        // bob deletes alice's pending ¶ (Delete at the head's end).
        e = _at(e, getBlock(e.state, p)!.prevSiblingId!, 2);
        return reduceEditor(e, const DeleteForwardAction(), _suggesting('bob'));
      }

      final x = both();
      final head = _leaves(x.state).first;
      expect(endMarkOf(x.state, head)?.kind, BoundaryMarkKind.splitAndJoin);
      final ins =
          getSuggestions(x.state).firstWhere((r) => r.kind == 'insertion');
      final rejected = reduceEditor(x, RejectSuggestionAction(ins.id.value));
      expect(_read(rejected.state), ['abcd']);
      expect(getSuggestions(rejected.state), isEmpty);

      final y = both();
      final ins2 =
          getSuggestions(y.state).firstWhere((r) => r.kind == 'insertion');
      final del2 =
          getSuggestions(y.state).firstWhere((r) => r.kind == 'deletion');
      final yHead = _leaves(y.state).first;
      var a = reduceEditor(y, AcceptSuggestionAction(ins2.id.value));
      expect(endMarkOf(a.state, yHead)?.kind, BoundaryMarkKind.join);
      a = reduceEditor(a, AcceptSuggestionAction(del2.id.value));
      expect(_read(a.state), ['abcd']);
      expect(getSuggestions(a.state), isEmpty);
    });
  });

  group('Backspace / Delete at a paragraph boundary in suggesting mode', () {
    test(
        'block-start Backspace keys ¶prev as a suggested JOIN: blocks stay '
        'separate, deletion record, caret unchanged, undoable', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());

      expect(_read(e.state), ['abc', 'def']);
      expect(_keys(e.state, ids[0])?.deletionId, isNotNull);
      expect(_keys(e.state, ids[1]), isNull);
      expect(endMarkOf(e.state, ids[0])?.kind, BoundaryMarkKind.join);
      final records = getSuggestions(e.state);
      expect(records.single.kind, 'deletion');
      expect(records.single.author, 'alice');
      expect(e.selection.focus, Position(blockId: ids[1], offset: 0));

      expect(e.history.canUndo, isTrue);
      e = reduceEditor(e, const UndoAction());
      expect(_keys(e.state, ids[0]), isNull);
      expect(getSuggestions(e.state), isEmpty);
      expect(_read(e.state), ['abc', 'def']);
    });

    test('direct mode (regression): the same Backspace really merges', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _direct);
      expect(_read(e.state), ['abcdef']);
      // Survivor R: the second paragraph holds the joined text; the caret
      // sits at the seam there.
      expect(getBlock(e.state, ids[0]), isNull);
      expect(e.selection.focus, Position(blockId: ids[1], offset: 3));
      expect(getSuggestions(e.state), isEmpty);
    });

    test(
        'block-end Delete keys the current ¶ as a suggested JOIN; caret '
        'unchanged', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[0], 3);
      e = reduceEditor(e, const DeleteForwardAction(), _suggesting());
      expect(_read(e.state), ['abc', 'def']);
      expect(_keys(e.state, ids[0])?.deletionId, isNotNull);
      expect(_kinds(e.state), ['deletion']);
      expect(e.selection.focus, Position(blockId: ids[0], offset: 3));
    });

    test('direct mode (regression): the same Delete really merges', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[0], 3);
      e = reduceEditor(e, const DeleteForwardAction(), _direct);
      expect(_read(e.state), ['abcdef']);
      // Survivor R (the second paragraph); the caret stays at the seam.
      expect(getBlock(e.state, ids[0]), isNull);
      expect(e.selection.focus, Position(blockId: ids[1], offset: 3));
      expect(getSuggestions(e.state), isEmpty);
    });

    test('ACCEPT of a join merges the paragraphs; REJECT drops the key', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 1);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      // Mid-block Backspace strikes "d"; move to the boundary and join.
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      final join = getSuggestions(e.state)
          .firstWhere((r) => _keys(e.state, ids[0])?.deletionId == r.id);
      e = _at(e, ids[1], 2);

      final accepted = reduceEditor(e, AcceptSuggestionAction(join.id.value));
      expect(_read(accepted.state), ['abcdef']);
      // ¶ids[0] goes: the second paragraph survives with the joined text.
      expect(getBlock(accepted.state, ids[0]), isNull);
      expect(_kinds(accepted.state), ['deletion']); // the struck "d" stays
      expect(accepted.selection.focus, Position(blockId: ids[1], offset: 5));

      var r = _paras(['abc', 'def']);
      final rids = _leaves(r.state);
      r = _at(r, rids[1], 0);
      r = reduceEditor(r, const DeleteBackwardAction(), _suggesting());
      final rj = getSuggestions(r.state).single.id.value;
      r = reduceEditor(r, RejectSuggestionAction(rj));
      expect(_read(r.state), ['abc', 'def']);
      expect(_keys(r.state, rids[0]), isNull);
      expect(getSuggestions(r.state), isEmpty);
      expect(r.selection.focus, Position(blockId: rids[1], offset: 0));
    });

    test(
        'Backspace over one\'s OWN pending split ¶ removes it for real (caret '
        'at the seam, no records)', () {
      var e = _paras(['abcd']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 2);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      // The caret is in p (the tail keeps the id); the head is new.
      expect(e.selection.focus.blockId, p);
      final head = getBlock(e.state, p)!.prevSiblingId!;
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      expect(_read(e.state), ['abcd']);
      // ¶head goes: p (the paragraph after it) survives, its id restored.
      expect(getBlock(e.state, head), isNull);
      expect(_keys(e.state, p), isNull);
      expect(getSuggestions(e.state), isEmpty);
      expect(e.selection.focus, Position(blockId: p, offset: 2));
    });

    test(
        'Backspace / Delete on a ¶ that carries a live deletion writes '
        'nothing, moves across the ¶ and adds no undo entry', () {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting('alice'));
      expect(_keys(e.state, ids[0])?.deletionId, isNotNull);

      e = _at(e, ids[1], 0);
      final before = e.state;
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting('bob'));
      expect(identical(e.state, before), isTrue);
      expect(e.selection.focus, Position(blockId: ids[0], offset: 3));

      e = _at(e, ids[0], 3);
      final before2 = e.state;
      e = reduceEditor(e, const DeleteForwardAction(), _suggesting('bob'));
      expect(identical(e.state, before2), isTrue);
      expect(e.selection.focus, Position(blockId: ids[1], offset: 0));

      // The following undo reverts the join, not a no-op entry.
      e = reduceEditor(e, const UndoAction());
      expect(_keys(e.state, ids[0]), isNull);
      expect(getSuggestions(e.state), isEmpty);
    });

    test('Backspace at the document start / Delete at its end is a no-op', () {
      var e = _paras(['abc']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 0);
      final s0 = e.state;
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      expect(identical(e.state, s0), isTrue);
      e = _at(e, p, 3);
      final s1 = e.state;
      e = reduceEditor(e, const DeleteForwardAction(), _suggesting());
      expect(identical(e.state, s1), isTrue);
      expect(getSuggestions(e.state), isEmpty);
    });

    test('a direct merge across a keyed ¶ drops the key with the ¶', () {
      var e = _paras(['abcd']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 2);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      e = reduceEditor(e, const DeleteBackwardAction(), _direct);
      expect(_read(e.state), ['abcd']);
      expect(_keys(e.state, p), isNull);
      expect(endMarkOf(e.state, p), isNull);
      expect(getResolvedSuggestions(e.state), isEmpty);
    });
  });

  group('section breaks in suggesting mode', () {
    test(
        'SECTION_BREAK keys the section-end ¶ (the split\'s empty head); '
        'accept keeps the break, reject merges the sections back (the empty '
        'head goes: paragraphs stay separate)', () {
      EditorState make() {
        var e = _paras(['a', 'b']);
        final ids = _leaves(e.state);
        e = _at(e, ids[1], 0);
        return reduceEditor(e, const SectionBreakAction(), _suggesting());
      }

      final e = make();
      // [a, H, b]: the break at (b, 0) splits b; its empty head H carries
      // the section end.
      final ids = _leaves(e.state);
      expect(_read(e.state), ['a', '', 'b']);
      expect(_sectionCount(e.state), 2);
      expect(_keys(e.state, ids[0]), isNull);
      expect(_keys(e.state, ids[1])?.insertionId, isNotNull);
      expect(endMarkOf(e.state, ids[1])?.kind, BoundaryMarkKind.sectionInsert);
      final rec = getSuggestions(e.state).single;
      expect(rec.kind, 'insertion');
      expect(rec.author, 'alice');
      expect(e.selection.focus, Position(blockId: ids[2], offset: 0));

      final accepted = reduceEditor(e, AcceptSuggestionAction(rec.id.value));
      expect(_sectionCount(accepted.state), 2);
      expect(_keys(accepted.state, ids[1]), isNull);
      expect(getSuggestions(accepted.state), isEmpty);

      final r = make();
      final rid = getSuggestions(r.state).single.id.value;
      final rejected = reduceEditor(r, RejectSuggestionAction(rid));
      expect(_sectionCount(rejected.state), lessThan(2));
      expect(_read(rejected.state), ['a', 'b']);
      expect(getSuggestions(rejected.state), isEmpty);
    });

    test('direct SECTION_BREAK (regression) writes no key', () {
      var e = _paras(['a', 'b']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const SectionBreakAction(), _direct);
      expect(_sectionCount(e.state), 2);
      expect(_keys(e.state, ids[0]), isNull);
      expect(getSuggestions(e.state), isEmpty);
    });

    test(
        'Backspace across the break keys the section-end ¶ (section-join); '
        'accept deletes the break in one step, reject keeps it', () {
      final s = _twoSections();
      final e =
          reduceEditor(s.editor, const DeleteBackwardAction(), _suggesting());
      expect(_keys(e.state, s.a)?.deletionId, isNotNull);
      expect(endMarkOf(e.state, s.a)?.kind, BoundaryMarkKind.sectionJoin);
      expect(_kinds(e.state), ['deletion']);
      expect(e.selection.focus, Position(blockId: s.b, offset: 0));

      final id = getSuggestions(e.state).single.id.value;
      final accepted = reduceEditor(e, AcceptSuggestionAction(id));
      expect(_read(accepted.state), ['AB']);
      expect(_sectionCount(accepted.state), 1);
      expect(getSuggestions(accepted.state), isEmpty);
      // The paragraphs join into the next section's first one (s.b); the
      // caret there is rebased past the merged-in "A".
      expect(getBlock(accepted.state, s.a), isNull);
      expect(accepted.selection.focus, Position(blockId: s.b, offset: 1));

      final t = _twoSections();
      final again =
          reduceEditor(t.editor, const DeleteBackwardAction(), _suggesting());
      final rid = getSuggestions(again.state).single.id.value;
      final rejected = reduceEditor(again, RejectSuggestionAction(rid));
      expect(_read(rejected.state), ['A', 'B']);
      expect(_sectionCount(rejected.state), 2);
      expect(_keys(rejected.state, t.a), isNull);
    });

    test('Delete at the end of the section keys the same section-end ¶', () {
      final s = _twoSections();
      var e = _at(s.editor, s.a, 1);
      e = reduceEditor(e, const DeleteForwardAction(), _suggesting());
      expect(endMarkOf(e.state, s.a)?.kind, BoundaryMarkKind.sectionJoin);
      expect(e.selection.focus, Position(blockId: s.a, offset: 1));
    });

    test(
        'Backspace over one\'s OWN pending section break removes it for real '
        '(sections merge, paragraphs stay separate, no records)', () {
      var e = _paras(['a', 'b']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const SectionBreakAction(), _suggesting());
      expect(_sectionCount(e.state), 2);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting());
      expect(_sectionCount(e.state), lessThan(2));
      expect(_read(e.state), ['a', 'b']);
      expect(_keys(e.state, ids[0]), isNull);
      expect(getSuggestions(e.state), isEmpty);
      expect(e.selection.focus, Position(blockId: ids[1], offset: 0));
    });
  });

  group('state ops', () {
    test('splitWithSuggestion at 0 / mid / end keys the head\'s new ¶', () {
      for (final k in [0, 2, 4]) {
        final e = _paras(['abcd']);
        final p = e.selection.focus.blockId;
        final r = splitWithSuggestion(
          e.state,
          Position(blockId: p, offset: k),
          createTestAllocator('n$k'),
          SuggestionMintInput(
              id: const SuggestionId('s'), author: 'alice', createdAt: 1),
        );
        final head = getBlock(r.state, p)!.prevSiblingId!;
        expect(head, BlockId('n$k-0'));
        expect(_keys(r.state, head)?.insertionId, const SuggestionId('s'));
        expect(_keys(r.state, p), isNull);
        expect(_read(r.state), ['abcd'.substring(0, k), 'abcd'.substring(k)]);
        expect(endMarkOf(r.state, head)?.kind, BoundaryMarkKind.split);
      }
    });

    test('a merge keeps the right paragraph\'s ¶ keys on the survivor', () {
      final e = _paras(['ab', 'cd', 'ef']);
      final ids = _leaves(e.state);
      final keyed = markParagraphMarkDeletion(
        e.state,
        ids[1],
        SuggestionMintInput(
            id: const SuggestionId('j'), author: 'alice', createdAt: 1),
      ).state;
      final merged = mergeAdjacentBlocks(keyed, ids[0], ids[1]);
      // The survivor is R (ids[1]): its own ¶ — and its keys — end the
      // joined content; ¶ids[0] goes.
      expect(merged.survivorId, ids[1]);
      expect(_read(merged.state), ['abcd', 'ef']);
      expect(getBlock(merged.state, ids[0]), isNull);
      expect(_keys(merged.state, ids[1])?.deletionId, const SuggestionId('j'));
      expect(endMarkOf(merged.state, ids[1])?.kind, BoundaryMarkKind.join);
    });

    test('a ¶ invariant I keeps: resolve drops the key and keeps the ¶', () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          _p('x'),
          const ContainerBlockNode(
              type: 'image', attrs: {'src': 'x.png'}, children: []),
          _p('z'),
        ]),
        const {},
        createTestAllocator('inv'),
      );
      final p = _leaves(doc).first;
      final keyed = applyOperation(doc, (d) {
        writeSuggestionRecordInTx(
          d,
          const SuggestionRecord(
              id: SuggestionId('d'),
              kind: 'deletion',
              author: 'alice',
              createdAt: 1),
        );
        setBreakSuggestionTagInTx(d, p, deletionId: const SuggestionId('d'));
      }).state;
      expect(endMarkOf(keyed, p)?.kind, BoundaryMarkKind.join);
      final accepted = acceptSuggestion(keyed, const SuggestionId('d')).state;
      expect(_read(accepted), ['x', 'z']);
      expect(_keys(accepted, p), isNull);
      expect(getSuggestions(accepted), isEmpty);
      final Block? img =
          getBlock(accepted, getBlock(accepted, p)!.nextSiblingId!);
      expect(img?.type, 'image');
    });
  });
}
