// Suggesting-mode paragraph marks (¶) — the remaining upstream behaviours.
//
// Port of:
// - `state/ops/suggestion-ops.ts` `planMarkSteps` (a suggested deletion over a
//   multi-block span keys the ¶s inside it) and the cross-block cases of
//   `suggestion-ops.test.ts` / `replace-with-fragment.test.ts`;
// - `editor/actions/split-node-suggesting.test.ts` (cross-block Enter);
// - `editor/actions/paste-suggesting.test.ts` (multi-line paste keys its
//   inserted ¶s — no legacy `block-split-suggestion` embeds);
// - `editor/actions/list-enter-backspace.test.ts` /
//   `delete-backward-suggesting.test.ts` (list exit on Backspace / Enter);
// - `editor/actions/section-break-removal.test.ts` (Backspace / Delete at a
//   section boundary in direct mode never throws).
//
// Upstream conventions: a split's NEW block is the head (the caret's block
// keeps its id on the tail), and deleting a section-end ¶ for real merges the
// boundary paragraphs (the right one survives) and joins the content into the
// FOLLOWING section, which keeps its id and attrs (`deleteSectionBreak`; see
// also `section_break_removal_parity_test.dart`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/mark.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

const _direct = EditorConfig();

var _clock = 0;

EditorConfig _suggesting([String author = 'alice']) =>
    EditorConfig(suggestingAuthor: author, now: () => ++_clock);

Selection _caret(BlockId b, int o) => Selection(
      anchor: Position(blockId: b, offset: o),
      focus: Position(blockId: b, offset: o),
    );

EditorState _at(EditorState e, BlockId b, int o) =>
    reduceEditor(e, SetSelectionAction(_caret(b, o)));

EditorState _range(EditorState e, BlockId a, int ao, BlockId f, int fo) =>
    reduceEditor(
      e,
      SetSelectionAction(Selection(
        anchor: Position(blockId: a, offset: ao),
        focus: Position(blockId: f, offset: fo),
      )),
    );

String _text(State s, BlockId b) =>
    (resolveBlock(s, b)?.block.inlineContent?.items ?? const <InlineItem>[])
        .whereType<TextItem>()
        .map((i) => i.text)
        .join();

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

List<String> _read(State s) => [for (final id in _leaves(s)) _text(s, id)];

BreakSuggestion? _keys(State s, BlockId b) =>
    resolveBlock(s, b)?.block.breakSuggestion;

List<String> _kinds(State s) =>
    getSuggestions(s).map((r) => r.kind).toList()..sort();

bool _hasEmbeds(State s) => _leaves(s).any(
    (id) => getBlock(s, id)!.inlineContent!.items.any((i) => i is EmbedItem));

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

/// doc > s1[A…] | s2[B…]: the first paragraph of s2 is selected at 0.
({EditorState editor, List<BlockId> ids}) _sections(
    List<String> first, List<String> second) {
  final doc = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: [
      ContainerBlockNode(
          type: 'section', children: [for (final t in first) _p(t)]),
      ContainerBlockNode(
          type: 'section', children: [for (final t in second) _p(t)]),
    ]),
    const {},
    createTestAllocator('sec'),
  );
  final ids = _leaves(doc);
  return (
    editor: EditorState(
      state: doc,
      selection: _caret(ids[first.length], 0),
      history: createHistory(doc),
      containerWidth: 800,
    ),
    ids: ids,
  );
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

SuggestionMintInput _mint(String id, [String author = 'alice']) =>
    SuggestionMintInput(id: SuggestionId(id), author: author, createdAt: 1);

Span _span(BlockId a, int ao, BlockId f, int fo) => Span(
      anchor: Position(blockId: a, offset: ao),
      focus: Position(blockId: f, offset: fo),
    );

void main() {
  group('markDeletion keys the ¶s inside a multi-block span (planMarkSteps)',
      () {
    test(
        'p1→p2: both blocks\' runs and ¶p1 carry ONE deletion id + ONE record; '
        'accept merges, reject restores', () {
      State make() {
        final e = _paras(['hello', 'world']);
        final ids = _leaves(e.state);
        return markDeletion(e.state, _span(ids[0], 3, ids[1], 2), _mint('d1'))
            .state;
      }

      final s = make();
      final ids = _leaves(s);
      expect(_read(s), ['hello', 'world']);
      expect(_keys(s, ids[0])?.deletionId, SuggestionId('d1'));
      expect(_keys(s, ids[1]), isNull);
      expect(endMarkOf(s, ids[0])?.kind, BoundaryMarkKind.join);
      final struck = [
        for (final id in ids)
          for (final i in getBlock(s, id)!.inlineContent!.items)
            if (i is TextItem && i.attrs[deletionSuggestionAttr] == 'd1') i.text
      ];
      expect(struck, ['lo', 'wo']);
      expect(_kinds(s), ['deletion']);

      final accepted = acceptSuggestion(make(), SuggestionId('d1')).state;
      expect(_read(accepted), ['helrld']);
      expect(getSuggestions(accepted), isEmpty);

      final rejected = rejectSuggestion(make(), SuggestionId('d1')).state;
      expect(_read(rejected), ['hello', 'world']);
      for (final id in _leaves(rejected)) {
        expect(_keys(rejected, id), isNull);
      }
      expect(getSuggestions(rejected), isEmpty);
    });

    test('every interior ¶ is keyed; the span\'s last block keeps its ¶', () {
      final e = _paras(['ab', 'cd', 'ef', 'gh']);
      final ids = _leaves(e.state);
      final s =
          markDeletion(e.state, _span(ids[0], 1, ids[2], 1), _mint('d')).state;
      expect([for (final id in ids) _keys(s, id)?.deletionId?.value],
          ['d', 'd', null, null]);
      final accepted = acceptSuggestion(s, SuggestionId('d')).state;
      expect(_read(accepted), ['af', 'gh']);
    });

    test('a span ending at (Q, 0) covers ¶ of Q\'s predecessor only', () {
      final e = _paras(['ab', 'cd']);
      final ids = _leaves(e.state);
      final s =
          markDeletion(e.state, _span(ids[0], 2, ids[1], 0), _mint('d')).state;
      expect(_keys(s, ids[0])?.deletionId, SuggestionId('d'));
      expect(_kinds(s), ['deletion']);
      expect(_read(acceptSuggestion(s, SuggestionId('d')).state), ['abcd']);
    });

    test('the flow\'s final ¶ is never keyed (I2)', () {
      final e = _paras(['ab', 'cd']);
      final ids = _leaves(e.state);
      final s =
          markDeletion(e.state, _span(ids[0], 1, ids[1], 2), _mint('d')).state;
      expect(_keys(s, ids[0])?.deletionId, SuggestionId('d'));
      expect(_keys(s, ids[1]), isNull);
    });

    test('a ¶ already deletion-keyed by another author is left as is', () {
      var e = _paras(['ab', 'cd', 'ef']);
      final ids = _leaves(e.state);
      e = _at(e, ids[1], 0);
      e = reduceEditor(e, const DeleteBackwardAction(), _suggesting('bob'));
      final bobs = _keys(e.state, ids[0])!.deletionId!;
      final s =
          markDeletion(e.state, _span(ids[0], 1, ids[2], 1), _mint('d')).state;
      expect(_keys(s, ids[0])?.deletionId, bobs);
      expect(_keys(s, ids[1])?.deletionId, SuggestionId('d'));
    });

    test(
        'the author\'s OWN pending ¶ inside the span is removed for real (no '
        'key, the spent insertion record goes)', () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _at(e, p, 3);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      // The split's new block is the head (ended by the pending ¶).
      final head = getBlock(e.state, p)!.prevSiblingId!;
      expect(_kinds(e.state), ['insertion']);
      final s = markDeletion(e.state, _span(head, 1, p, 1), _mint('d')).state;
      expect(_read(s), ['abcdef']);
      for (final id in _leaves(s)) {
        expect(_keys(s, id), isNull);
      }
      expect(_kinds(s), ['deletion']);
      expect(_read(acceptSuggestion(s, SuggestionId('d')).state), ['aef']);
    });
  });

  group('Backspace / typing over a cross-block selection in suggesting mode',
      () {
    EditorState make(EditorAction action) {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _range(e, ids[0], 1, ids[1], 2);
      return reduceEditor(e, action, _suggesting());
    }

    test('Backspace strikes both blocks and keys the crossed ¶', () {
      final e = make(const DeleteBackwardAction());
      final ids = _leaves(e.state);
      expect(_read(e.state), ['abc', 'def']);
      expect(endMarkOf(e.state, ids[0])?.kind, BoundaryMarkKind.join);
      expect(_kinds(e.state), ['deletion']);
      expect(e.selection.focus, Position(blockId: ids[0], offset: 1));
      expect(_read(reduceEditor(e, const AcceptAllSuggestionsAction()).state),
          ['af']);
      final r = make(const DeleteBackwardAction());
      expect(_read(reduceEditor(r, const RejectAllSuggestionsAction()).state),
          ['abc', 'def']);
    });

    test('typing over it replaces the merged flow on accept', () {
      final e = make(const InsertTextAction('X'));
      expect(_kinds(e.state), ['deletion', 'insertion']);
      expect(_read(reduceEditor(e, const AcceptAllSuggestionsAction()).state),
          ['aXf']);
      final r = make(const InsertTextAction('X'));
      expect(_read(reduceEditor(r, const RejectAllSuggestionsAction()).state),
          ['abc', 'def']);
    });
  });

  group('CROSS-block non-collapsed Enter in suggesting mode', () {
    ({EditorState editor, BlockId p1, BlockId p2}) mk() {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = _range(e, ids[0], 1, ids[1], 2);
      e = reduceEditor(e, const SplitNodeAction(), _suggesting());
      return (editor: e, p1: ids[0], p2: ids[1]);
    }

    test(
        'tracks a deletion + insertion; the inserted ¶ follows the struck '
        'selection', () {
      final (:editor, :p1, :p2) = mk();
      expect(_kinds(editor.state), ['deletion', 'insertion']);
      final seq = _leaves(editor.state);
      expect(seq, hasLength(3));
      expect(seq[0], p1);
      // E (p2) keeps its id on the tail; the split's new block is the head.
      expect(seq[2], p2);
      // p1 ("a" + struck "bc", ¶ suggested for deletion) | the new head (struck
      // "de", ¶ inserted — the break lands AFTER the struck selection) | p2 "f".
      expect(_read(editor.state), ['abc', 'de', 'f']);
      expect(_keys(editor.state, p1)?.deletionId, isNotNull);
      expect(_keys(editor.state, p1)?.insertionId, isNull);
      expect(_keys(editor.state, seq[1])?.insertionId, isNotNull);
      expect(_keys(editor.state, seq[1])?.deletionId, isNull);
      expect(_keys(editor.state, p2), isNull);
      expect(endMarkOf(editor.state, seq[1])?.kind, BoundaryMarkKind.split);
      expect(editor.selection.focus, Position(blockId: p2, offset: 0));
      expect(_hasEmbeds(editor.state), isFalse);
    });

    test('ACCEPT_ALL leaves ONE paragraph break ("a" | "f")', () {
      final accepted =
          reduceEditor(mk().editor, const AcceptAllSuggestionsAction());
      expect(_read(accepted.state), ['a', 'f']);
      expect(getSuggestions(accepted.state), isEmpty);
    });

    test('REJECT_ALL restores the original two blocks', () {
      final rejected =
          reduceEditor(mk().editor, const RejectAllSuggestionsAction());
      expect(_read(rejected.state), ['abc', 'def']);
      expect(getSuggestions(rejected.state), isEmpty);
    });

    test('one undo reverts the whole Enter', () {
      final undone = reduceEditor(mk().editor, const UndoAction());
      expect(_read(undone.state), ['abc', 'def']);
      expect(getSuggestions(undone.state), isEmpty);
    });

    test(
        'a selection ending at the END of its block: the tail takes the '
        'follow-on type (as the direct delete-then-split)', () {
      ({EditorState editor, BlockId e}) mkHeadings() {
        var ed = createInitialEditorState();
        final s = ed.selection.focus.blockId;
        ed = reduceEditor(ed, const SetHeadingLevelAction(1));
        ed = reduceEditor(ed, const InsertTextAction('Title'));
        ed = reduceEditor(ed, const SplitNodeAction(), _direct);
        ed = reduceEditor(ed, const SetHeadingLevelAction(2));
        ed = reduceEditor(ed, const InsertTextAction('Sub'));
        // The tail keeps the id: `s` is now "Sub", the head "Title" is new.
        final first = getBlock(ed.state, s)!.prevSiblingId!;
        ed = _range(ed, first, 2, s, 3);
        ed = reduceEditor(ed, const SplitNodeAction(), _suggesting());
        return (editor: ed, e: s);
      }

      List<List<Object>> view(State s) => [
            for (final id in _leaves(s))
              [getBlock(s, id)!.type, getBlock(s, id)!.attrs, _text(s, id)],
          ];

      final (:editor, :e) = mkHeadings();
      // E keeps its id on the (empty) tail, which takes the follow-on type.
      expect(getBlock(editor.state, e)!.type, 'paragraph');
      expect(editor.selection.focus, Position(blockId: e, offset: 0));

      final accepted = reduceEditor(editor, const AcceptAllSuggestionsAction());
      expect(view(accepted.state), [
        [
          'heading',
          {'level': 1},
          'Ti'
        ],
        ['paragraph', <String, dynamic>{}, ''],
      ]);
      final rejected =
          reduceEditor(mkHeadings().editor, const RejectAllSuggestionsAction());
      expect(view(rejected.state), [
        [
          'heading',
          {'level': 1},
          'Title'
        ],
        [
          'heading',
          {'level': 2},
          'Sub'
        ],
      ]);
    });

    test('direct mode: non-collapsed Enter deletes the selection THEN splits',
        () {
      var e = _paras(['abcdef']);
      final p = e.selection.focus.blockId;
      e = _range(e, p, 1, p, 4);
      e = reduceEditor(e, const SplitNodeAction(), _direct);
      expect(_read(e.state), ['a', 'ef']);
      expect(getSuggestions(e.state), isEmpty);

      var x = _paras(['abc', 'def']);
      final ids = _leaves(x.state);
      x = _range(x, ids[0], 1, ids[1], 2);
      x = reduceEditor(x, const SplitNodeAction(), _direct);
      expect(_read(x.state), ['a', 'f']);
      // The cross-block delete keeps the END block (ids[1], the seam's
      // home); the split then leaves its id on the tail.
      expect(getBlock(x.state, ids[0]), isNull);
      expect(_text(x.state, ids[1]), 'f');
      expect(x.selection.focus, Position(blockId: ids[1], offset: 0));
    });
  });

  group('PASTE in suggesting mode keys its inserted ¶s', () {
    ({EditorState editor, BlockId p1}) paste(String text, {(int, int)? cross}) {
      var e = _paras(['abc', 'def']);
      final ids = _leaves(e.state);
      e = cross == null
          ? _at(e, ids[0], 3)
          : _range(e, ids[0], cross.$1, ids[1], cross.$2);
      e = reduceEditor(e, PasteAction(text: text), _suggesting());
      return (editor: e, p1: ids[0]);
    }

    test(
        'collapsed two-line paste: ONE insertion + a keyed ¶ + two blocks; '
        'accept keeps the split, reject removes the paste', () {
      final (:editor, :p1) = paste('X\nY');
      final seq = _leaves(editor.state);
      expect(_read(editor.state), ['abcX', 'Y', 'def']);
      // TS split shape: the new HEAD ends with the keyed ¶; p1 keeps its id,
      // its ¶ and the last line.
      expect(seq[1], p1);
      expect(endMarkOf(editor.state, seq[0])?.kind, BoundaryMarkKind.split);
      expect(_keys(editor.state, seq[0])?.insertionId,
          getSuggestions(editor.state).single.id);
      expect(_keys(editor.state, p1), isNull);
      expect(_kinds(editor.state), ['insertion']);
      expect(_hasEmbeds(editor.state), isFalse);
      expect(editor.selection.focus, Position(blockId: p1, offset: 1));

      final accepted = reduceEditor(
          paste('X\nY').editor, const AcceptAllSuggestionsAction());
      expect(_read(accepted.state), ['abcX', 'Y', 'def']);
      expect(getSuggestions(accepted.state), isEmpty);

      final rejected = reduceEditor(
          paste('X\nY').editor, const RejectAllSuggestionsAction());
      expect(_read(rejected.state), ['abc', 'def']);
      expect(getSuggestions(rejected.state), isEmpty);
    });

    test('three-line paste: each inserted ¶ is keyed; accept keeps 4 blocks',
        () {
      final (:editor, :p1) = paste('X\nY\nZ');
      final seq = _leaves(editor.state);
      expect(_read(editor.state), ['abcX', 'Y', 'Z', 'def']);
      final id = getSuggestions(editor.state).single.id;
      expect(_keys(editor.state, seq[0])?.insertionId, id);
      expect(_keys(editor.state, seq[1])?.insertionId, id);
      expect(_keys(editor.state, seq[2]), isNull);
      expect(_hasEmbeds(editor.state), isFalse);
      expect(
          _read(reduceEditor(editor, const AcceptAllSuggestionsAction()).state),
          ['abcX', 'Y', 'Z', 'def']);
      expect(
          _read(reduceEditor(
                  paste('X\nY\nZ').editor, const RejectAllSuggestionsAction())
              .state),
          ['abc', 'def']);
    });

    test(
        'paste over a CROSS-block selection: strikes both blocks + keys the '
        'crossed ¶; accept merges to ONE flow, reject restores', () {
      final (:editor, :p1) = paste('X', cross: (1, 2));
      expect(endMarkOf(editor.state, p1)?.kind, BoundaryMarkKind.join);
      expect(_kinds(editor.state), ['deletion', 'insertion']);
      expect(_hasEmbeds(editor.state), isFalse);
      expect(
          _read(reduceEditor(editor, const AcceptAllSuggestionsAction()).state),
          ['aXf']);
      expect(
          _read(reduceEditor(paste('X', cross: (1, 2)).editor,
                  const RejectAllSuggestionsAction())
              .state),
          ['abc', 'def']);
    });

    test(
        'CROSS-block selection + 2-line paste: accept yields "aX" | "Yf"; '
        'reject restores', () {
      final (:editor, :p1) = paste('X\nY', cross: (1, 2));
      // The new head ("aX") ends with the keyed insertion ¶; p1 keeps the
      // last line, the struck tail and its own (deletion-keyed) ¶.
      final head = getBlock(editor.state, p1)!.prevSiblingId!;
      expect(endMarkOf(editor.state, head)?.kind, BoundaryMarkKind.split);
      expect(endMarkOf(editor.state, p1)?.kind, BoundaryMarkKind.join);
      expect(_hasEmbeds(editor.state), isFalse);
      expect(
          _read(reduceEditor(editor, const AcceptAllSuggestionsAction()).state),
          ['aX', 'Yf']);
      final rejected = reduceEditor(paste('X\nY', cross: (1, 2)).editor,
          const RejectAllSuggestionsAction());
      expect(_read(rejected.state), ['abc', 'def']);
      expect(getSuggestions(rejected.state), isEmpty);
    });

    test('multi-line paste inherits the caret block\'s type + attrs (heading)',
        () {
      var e = createInitialEditorState();
      final h = e.selection.focus.blockId;
      e = reduceEditor(e, const SetHeadingLevelAction(1));
      e = reduceEditor(e, const InsertTextAction('abc'));
      e = _at(e, h, 3);
      e = reduceEditor(e, const PasteAction(text: 'X\nY'), _suggesting());
      e = reduceEditor(e, const AcceptAllSuggestionsAction());
      final seq = _leaves(e.state);
      expect(seq, hasLength(2));
      for (final id in seq) {
        expect(getBlock(e.state, id)!.type, 'heading');
        expect(getBlock(e.state, id)!.attrs['level'], 1);
      }
    });

    test('direct-mode multi-line paste (regression)', () {
      var e = _paras(['abc', 'def']);
      e = _at(e, _leaves(e.state)[0], 3);
      e = reduceEditor(e, const PasteAction(text: 'X\nY\nZ'), _direct);
      expect(_read(e.state), ['abcX', 'Y', 'Z', 'def']);
      expect(getSuggestions(e.state), isEmpty);
    });
  });

  group('list exit on Backspace / Enter (both modes)', () {
    ({EditorState editor, BlockId li}) listDoc(String content,
        {int level = 0}) {
      var e = _paras(['before', content]);
      final li = _leaves(e.state)[1];
      e = reduceEditor(e, const ToggleListAction('unordered'));
      for (var i = 0; i < level; i++) {
        e = reduceEditor(e, const ListIndentAction());
      }
      expect(getBlock(e.state, li)!.type, 'list-item');
      return (editor: _at(e, li, 0), li: li);
    }

    for (final (name, config) in [
      ('suggesting', _suggesting()),
      ('direct', _direct),
    ]) {
      test(
          '($name) Backspace at the start of a level-0 item un-lists it to a '
          'paragraph (no merge, no suggestion)', () {
        final (:editor, :li) = listDoc('abc');
        final e = reduceEditor(editor, const DeleteBackwardAction(), config);
        final b = getBlock(e.state, li)!;
        expect(b.type, 'paragraph');
        expect(b.attrs.containsKey('listId'), isFalse);
        expect(b.attrs.containsKey('listLevel'), isFalse);
        expect(_read(e.state), ['before', 'abc']);
        expect(_keys(e.state, _leaves(e.state)[0]), isNull);
        expect(getSuggestions(e.state), isEmpty);
        expect(e.selection.focus, Position(blockId: li, offset: 0));
      });

      test('($name) Backspace at the start of a nested item outdents it', () {
        final (:editor, :li) = listDoc('abc', level: 2);
        final e = reduceEditor(editor, const DeleteBackwardAction(), config);
        final b = getBlock(e.state, li)!;
        expect(b.type, 'list-item');
        expect(b.attrs['listLevel'], 1);
        expect(_read(e.state), ['before', 'abc']);
        expect(getSuggestions(e.state), isEmpty);
      });
    }

    test('Backspace mid-item is a normal delete, not an outdent', () {
      final (:editor, :li) = listDoc('abc');
      final e = reduceEditor(
          _at(editor, li, 2), const DeleteBackwardAction(), _direct);
      expect(getBlock(e.state, li)!.type, 'list-item');
      expect(_text(e.state, li), 'ac');
    });

    test('Enter on an EMPTY level-0 item becomes a paragraph', () {
      final (:editor, :li) = listDoc('');
      final e = reduceEditor(editor, const SplitNodeAction(), _direct);
      expect(getBlock(e.state, li)!.type, 'paragraph');
      expect(getBlock(e.state, li)!.attrs.containsKey('listId'), isFalse);
      expect(_leaves(e.state), hasLength(2));
    });

    test('Enter on an EMPTY nested item outdents one level', () {
      final (:editor, :li) = listDoc('', level: 1);
      final e = reduceEditor(editor, const SplitNodeAction(), _suggesting());
      expect(getBlock(e.state, li)!.type, 'list-item');
      expect(getBlock(e.state, li)!.attrs.containsKey('listLevel'), isFalse);
      expect(_leaves(e.state), hasLength(2));
      expect(getSuggestions(e.state), isEmpty);
    });

    test('Enter on a NON-empty item splits; the new item keeps list + level',
        () {
      final (:editor, :li) = listDoc('abc', level: 1);
      final e =
          reduceEditor(_at(editor, li, 3), const SplitNodeAction(), _direct);
      // The new block is the head ("abc"); the item keeps its id on the tail.
      final head = getBlock(e.state, li)!.prevSiblingId!;
      final b = getBlock(e.state, head)!;
      expect(b.type, 'list-item');
      expect(_text(e.state, head), 'abc');
      expect(b.attrs['listId'], getBlock(e.state, li)!.attrs['listId']);
      expect(b.attrs['listLevel'], 1);
      expect(getBlock(e.state, li)!.attrs['listLevel'], 1);
      expect(e.selection.focus, Position(blockId: li, offset: 0));
    });
  });

  group('direct Backspace / Delete at a section boundary', () {
    test(
        'Backspace at the start of a section deletes the section-end ¶ in one '
        'step (sections + paragraphs merge); undo restores', () {
      final (:editor, :ids) = _sections(['one', 'A'], ['B', 'two']);
      final following = getBlock(editor.state, ids[2])!.parentId!;
      var e = reduceEditor(editor, const DeleteBackwardAction(), _direct);
      expect(_sectionCount(e.state), 1);
      expect(_read(e.state), ['one', 'AB', 'two']);
      // The paragraphs join into the next section's first one (survivor R)
      // and the content joins the FOLLOWING section (it keeps its id).
      expect(getBlock(e.state, ids[1]), isNull);
      expect(getBlock(e.state, ids[0])!.parentId, following);
      expect(getBlock(e.state, e.state.rootId)!.firstChildId, following);
      expect(e.selection.focus, Position(blockId: ids[2], offset: 1));
      expect(getSuggestions(e.state), isEmpty);

      e = reduceEditor(e, const UndoAction());
      expect(_sectionCount(e.state), 2);
      expect(_read(e.state), ['one', 'A', 'B', 'two']);
    });

    test('Delete at the end of a section does the same', () {
      final (:editor, :ids) = _sections(['A'], ['B']);
      final following = getBlock(editor.state, ids[1])!.parentId!;
      final e = reduceEditor(
          _at(editor, ids[0], 1), const DeleteForwardAction(), _direct);
      expect(_sectionCount(e.state), 1);
      expect(_read(e.state), ['AB']);
      expect(getBlock(e.state, ids[1])!.parentId, following);
      expect(e.selection.focus, Position(blockId: ids[1], offset: 1));
    });

    test('an empty section-end paragraph goes with the break', () {
      final (:editor, :ids) = _sections(['one', ''], ['B']);
      final e = reduceEditor(editor, const DeleteBackwardAction(), _direct);
      expect(_sectionCount(e.state), 1);
      expect(_read(e.state), ['one', 'B']);
      expect(e.selection.focus.offset, 0);
    });

    test('Backspace at the document start / Delete at its end is a no-op', () {
      final (:editor, :ids) = _sections(['A'], ['B']);
      final start = _at(editor, ids[0], 0);
      final a = reduceEditor(start, const DeleteBackwardAction(), _direct);
      expect(identical(a.state, start.state), isTrue);
      final end = _at(editor, ids[1], 1);
      final b = reduceEditor(end, const DeleteForwardAction(), _direct);
      expect(identical(b.state, end.state), isTrue);
      expect(_read(b.state), ['A', 'B']);
    });

    test('a word delete / a cross-section range delete never throws', () {
      final (:editor, :ids) = _sections(['A'], ['B']);
      final w =
          reduceEditor(editor, const DeleteWordAction('backward'), _direct);
      expect(_read(w.state), ['A', 'B']);
      final r = reduceEditor(_range(editor, ids[0], 0, ids[1], 1),
          const DeleteBackwardAction(), _direct);
      expect(_read(r.state), ['A', 'B']);
      final s = reduceEditor(_range(editor, ids[0], 0, ids[1], 1),
          const SplitNodeAction(), _direct);
      expect(_read(s.state), ['A', 'B']);
    });

    test('suggesting mode (regression): Backspace still keys the break', () {
      final (:editor, :ids) = _sections(['A'], ['B']);
      final e =
          reduceEditor(editor, const DeleteBackwardAction(), _suggesting());
      expect(_sectionCount(e.state), 2);
      expect(endMarkOf(e.state, ids[0])?.kind, BoundaryMarkKind.sectionJoin);
    });
  });
}
