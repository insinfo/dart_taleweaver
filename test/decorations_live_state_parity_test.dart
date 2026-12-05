// Ports of the TS core cases behind three decoration / history parity fixes:
//
// * `decorations/decorations.test.ts` — "indexes by block, splits multi-block
//   ranges, drops ranges that don't resolve"; "suggestion highlights drop when
//   a suggestion is accepted without any text change"; "stacked formatting
//   suggestions each keep their own highlight; accepting one drops only its
//   highlight"; "live per-group suggestion styling follows proposals, accept,
//   reject and undo". Plus the empty end pieces of a paragraph-boundary range
//   (`indexDecoration` in `decorations.ts`).
// * `state/position-mapping.ts` — a formatting-only change maps as identity;
//   the decoration layers judge it by the transition's dirty set (TS
//   `advance`'s `touched`).
// * `editor/actions/suggestion-actions.test.ts` — "resolve actions are
//   UNDOABLE (one history entry each)" and "same-block resolve then undo".
// * Selection-only actions keep the same document version (TS: an `Edit`
//   without `change` leaves `editor.document` untouched).
import 'package:taleweaver/src/core/decorations/index.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/mark.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

const _direct = EditorConfig();

Position _pos(BlockId id, int offset) => Position(blockId: id, offset: offset);

Selection _span(BlockId a, int ao, BlockId b, int bo) =>
    Selection(anchor: _pos(a, ao), focus: _pos(b, bo));

String inlineContentToPlainText(InlineContent content) =>
    content.items.whereType<TextItem>().map((item) => item.text).join();

List<BlockId> _leaves(State state) => [
      for (final b in iterateLeafBlocksInDocumentOrder(state))
        if (b.inlineContent != null) b.id,
    ];

/// Two paragraphs "Anna met Rosa" / "in Berlin"; caret at end of the second.
({Editor editor, BlockId p1, BlockId p2}) _twoParas() {
  final editor = createEditor(_direct);
  editor.dispatch(const InsertTextAction('Anna met Rosa'));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('in Berlin'));
  final ids = _leaves(editor.document);
  return (editor: editor, p1: ids.first, p2: ids.last);
}

Editor _at(Editor editor, BlockId id, int offset) {
  editor.dispatch(SetSelectionAction(_span(id, offset, id, offset)));
  return editor;
}

InlineDecoration _mention(String id, BlockId block, int from, int to) =>
    InlineDecoration(
      id: id,
      from: _pos(block, from),
      to: _pos(block, to),
      style: const DecorationStyle(backgroundColor: '#fe0'),
    );

List<(String, int, int)> _inline(DecorationSet set, BlockId block) => [
      for (final s in set.forBlock(block).inline)
        (s.decoration.id, s.start, s.end),
    ];

/// Dispatch [action] on [editor] and advance [layers] through it.
void _advance(DecorationLayers layers, Editor editor, EditorAction action) {
  for (final _ in iterateLeafBlocksInDocumentOrder(editor.document)) {}
  final before = editor.document;
  editor.dispatch(action);
  layers.advance(before, editor.document, editor.lastDirtyIds);
}

List<Object?> _items(State state, BlockId id) => [
      for (final item in getBlock(state, id)!.inlineContent!.items)
        switch (item) {
          TextItem() => (item.text, item.attrs.toString()),
          EmbedItem() => (item.embedType, item.attrs.toString()),
        },
    ];

void main() {
  group('DecorationSet indexing (TS indexDecoration)', () {
    test(
        'indexes by block, splits multi-block ranges, drops ranges that '
        "don't resolve", () {
      final t = _twoParas();
      final p1 = t.p1;
      final p2 = t.p2;
      final set = createDecorationSet(t.editor.document, [
        _mention('anna', p1, 0, 4),
        InlineDecoration(id: 'span', from: _pos(p1, 9), to: _pos(p2, 2)),
        WidgetDecoration(id: 'w', at: _pos(p2, 9), text: ' ghost'),
        BlockDecoration(id: 'b', blockId: p2, cssClass: 'flagged'),
        _mention('stale', p1, 10, 99), // past the end
        _mention('empty', p1, 3, 3),
        WidgetDecoration(id: 'w-past', at: _pos(p2, 10)), // past the end
      ]);
      expect(
          [for (final d in set.decorations) d.id], ['anna', 'span', 'w', 'b']);
      expect(_inline(set, p1), [('anna', 0, 4), ('span', 9, 13)]);
      expect(_inline(set, p2), [('span', 0, 2)]);
      expect([for (final w in set.forBlock(p2).widgets) w.id], ['w']);
      expect([for (final b in set.forBlock(p2).block) b.id], ['b']);
    });

    test('a set of only unresolvable decorations is the empty set', () {
      final t = _twoParas();
      final set = createDecorationSet(t.editor.document, [
        _mention('stale', t.p1, 10, 99),
        _mention('inverted', t.p1, 4, 2),
      ]);
      expect(set, same(emptyDecorationSet));
      expect(set.isEmpty, isTrue);
    });

    test(
        'a paragraph-boundary range [(L, len), (R, 0)] keeps its EMPTY pieces '
        'at BOTH ends (the ¶ is styled through them)', () {
      final t = _twoParas();
      final set = createDecorationSet(t.editor.document, [
        InlineDecoration(id: 'pm', from: _pos(t.p1, 13), to: _pos(t.p2, 0)),
      ]);
      expect([for (final d in set.decorations) d.id], ['pm']);
      expect(_inline(set, t.p1), [('pm', 13, 13)]);
      expect(_inline(set, t.p2), [('pm', 0, 0)]);
      expect(set.blockIds().toSet(), {t.p1, t.p2});
    });

    test('empty pieces in BETWEEN the ends are dropped', () {
      final editor = createEditor(_direct);
      editor.dispatch(const InsertTextAction('ab'));
      editor.dispatch(const SplitNodeAction()); // an empty middle paragraph
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('cd'));
      final ids = _leaves(editor.document);
      expect(ids, hasLength(3));
      final set = createDecorationSet(editor.document, [
        InlineDecoration(id: 'x', from: _pos(ids[0], 2), to: _pos(ids[2], 0)),
      ]);
      expect(_inline(set, ids[0]), [('x', 2, 2)]);
      expect(_inline(set, ids[1]), isEmpty);
      expect(_inline(set, ids[2]), [('x', 0, 0)]);
    });

    test(
        'a boundary range survives mapping; changedDecorationBlocks sees its '
        'end blocks', () {
      final t = _twoParas();
      final doc0 = t.editor.document;
      final set = createDecorationSet(doc0, [
        InlineDecoration(id: 'pm', from: _pos(t.p1, 13), to: _pos(t.p2, 0)),
      ]);
      expect(changedDecorationBlocks(emptyDecorationSet, set), {t.p1, t.p2});
      _at(t.editor, t.p1, 0);
      for (final _ in iterateLeafBlocksInDocumentOrder(doc0)) {}
      final before = t.editor.document;
      t.editor.dispatch(const InsertTextAction('So '));
      final m = createPositionMapping(
          before, t.editor.document, t.editor.lastDirtyIds);
      final mapped = mapDecorationSet(set, t.editor.document, m);
      expect(_inline(mapped, t.p1), [('pm', 16, 16)]);
      expect(_inline(mapped, t.p2), [('pm', 0, 0)]);
    });
  });

  group('decoration layers: text-identical changes (TS advance `touched`)', () {
    test(
        'a formatting-only change maps as identity (no position moves) but '
        'keeps its dirty set for the live-state layers', () {
      final t = _twoParas();
      final e = t.editor;
      e.dispatch(SetSelectionAction(_span(t.p1, 0, t.p1, 4)));
      for (final _ in iterateLeafBlocksInDocumentOrder(e.document)) {}
      final before = e.document;
      e.dispatch(const ToggleStyleAction('bold'));
      expect(e.lastDirtyIds, contains(t.p1));
      final m = createPositionMapping(before, e.document, e.lastDirtyIds);
      expect(m.identity, isTrue);
      expect(m.map(_pos(t.p1, 3)).position, _pos(t.p1, 3));
    });

    test(
        'suggestion highlights drop when a suggestion is accepted without any '
        'text change', () {
      final t = _twoParas();
      final typed = _at(t.editor, t.p1, 4);
      typed.setConfig(const EditorConfig(suggestingAuthor: 'alice'));
      typed.dispatch(const InsertTextAction('a'));
      final id = getSuggestions(typed.document).first.id;
      final layers = createDecorationLayers();
      layers.setSuggestions(
          typed.document, [SuggestionHighlight(suggestionId: id)]);
      expect(layers.merged.forBlock(t.p1).inline, hasLength(1));
      typed.setConfig(_direct);
      _advance(layers, typed, AcceptSuggestionAction(id.value));
      expect(layers.merged.forBlock(t.p1).inline, isEmpty);
    });

    test(
        'stacked formatting suggestions each keep their own highlight; '
        'accepting one drops only its highlight', () {
      final t = _twoParas();
      final e = t.editor;
      void select(int a, int b, EditorConfig cfg) {
        e.setConfig(cfg);
        e.dispatch(SetSelectionAction(_span(t.p1, a, t.p1, b)));
      }

      select(0, 8, EditorConfig(suggestingAuthor: 'alice', now: () => 1));
      e.dispatch(const ToggleStyleAction('bold'));
      select(5, 13, EditorConfig(suggestingAuthor: 'bob', now: () => 2));
      e.dispatch(const ToggleStyleAction('italic'));
      final ids = [for (final s in getSuggestions(e.document)) s.id];
      expect(ids, hasLength(2));
      final a = ids[0];
      final b = ids[1];
      final layers = createDecorationLayers();
      layers.setSuggestions(e.document, [
        SuggestionHighlight(suggestionId: a),
        SuggestionHighlight(suggestionId: b),
      ]);
      expect(_inline(layers.merged, t.p1), [
        ('tw-suggestion:${a.value}', 0, 8),
        ('tw-suggestion:${b.value}', 5, 13),
      ]);
      e.setConfig(_direct);
      _advance(layers, e, AcceptSuggestionAction(b.value));
      expect(
          _inline(layers.merged, t.p1), [('tw-suggestion:${a.value}', 0, 8)]);

      // The undo (its own entry) restores `b`; the layer is re-derived.
      _advance(layers, e, const UndoAction());
      expect(_inline(layers.merged, t.p1), [
        ('tw-suggestion:${a.value}', 0, 8),
        ('tw-suggestion:${b.value}', 5, 13),
      ]);
    });

    test(
        'live per-group suggestion styling follows proposals, accept, reject '
        'and undo', () {
      final t = _twoParas();
      final e = t.editor;
      final layers = createDecorationLayers();
      layers.setSuggestionStyles(
          e.document,
          (g) => g.metadata?['source'] == 'bot'
              ? const DecorationAttrs(cssClass: 'by-bot')
              : null);
      int styled() => [t.p1, t.p2].fold(
          0,
          (n, b) =>
              n +
              layers.merged
                  .forBlock(b)
                  .inline
                  .where((s) => s.decoration.cssClass == 'by-bot')
                  .length);
      expect(styled(), 0);
      const groupId = 'g-bot';
      final proposal = Proposal(
        groupId: groupId,
        author: 'bot',
        metadata: const {'source': 'bot'},
        edits: [
          ProposedReplaceEdit(
              from: _pos(t.p1, 5), to: _pos(t.p1, 8), text: 'saw'),
          ProposedFormatEdit(
              from: _pos(t.p2, 3),
              to: _pos(t.p2, 9),
              attrs: const {'bold': true}),
        ],
      );
      _advance(layers, e, ProposeAction(proposal));
      expect(styled(), 3); // deletion + insertion + formatting
      _advance(layers, e, const AcceptSuggestionGroupAction(groupId));
      expect(styled(), 0);
      _advance(layers, e, const UndoAction());
      expect(styled(), 3);
      _advance(layers, e, const RejectSuggestionGroupAction(groupId));
      expect(styled(), 0);
      layers.setSuggestionStyles(e.document, null);
      expect(styled(), 0);
    });

    test(
        'an identity mapping with an UNKNOWN dirty set leaves the layers as '
        'they are', () {
      final t = _twoParas();
      final layers = createDecorationLayers();
      layers.setHost(t.editor.document, [_mention('anna', t.p1, 0, 4)]);
      final host = layers.host;
      final merged = layers.merged;
      final before = t.editor.document;
      t.editor.dispatch(SetSelectionAction(_span(t.p1, 0, t.p1, 4)));
      t.editor.dispatch(const ToggleStyleAction('bold'));
      layers.advance(before, t.editor.document, null, mapping: identityMapping);
      expect(layers.host, same(host));
      expect(layers.merged, same(merged));
    });
  });

  group('resolve actions are UNDOABLE (one history entry each)', () {
    const sid = SuggestionId('fmtB');

    State seedFormatting(State s, BlockId p, int from, int to,
            Map<String, Object?> attrs, SuggestionId id) =>
        markFormatting(
          s,
          _span(p, from, p, to),
          attrs,
          SuggestionMintInput(id: id, author: 'alice', createdAt: 1),
        ).state;

    test(
        'ACCEPT_SUGGESTION (formatting) is its own undo step: UNDO restores '
        'the suggestion exactly, a second UNDO reverts the typing', () {
      final initial = createEditor(_direct);
      initial.dispatch(const InsertTextAction('first'));
      initial.dispatch(const SplitNodeAction());
      final ids = _leaves(initial.document);
      final paraA = ids.first;
      final paraB = ids.last;
      final seeded =
          seedFormatting(initial.document, paraA, 0, 3, {'bold': true}, sid);
      final editor = createEditor(_direct,
          document: seeded, selection: _span(paraB, 0, paraB, 0));
      editor.dispatch(const InsertTextAction('typed'));
      final beforeAccept = _items(editor.document, paraA);

      editor.dispatch(AcceptSuggestionAction(sid.value));
      expect(getSuggestions(editor.document), isEmpty);
      final accepted =
          getBlock(editor.document, paraA)!.inlineContent!.items.first;
      expect(accepted.attrs['bold'], isTrue);
      expect(formattingSuggestionIds(accepted.attrs), isEmpty);

      // UNDO restores the suggestion: record + the tagged run, exactly.
      editor.dispatch(const UndoAction());
      expect([for (final s in getSuggestions(editor.document)) s.id], [sid]);
      expect(_items(editor.document, paraA), beforeAccept);
      final restored =
          getBlock(editor.document, paraA)!.inlineContent!.items.first;
      expect(formattingSuggestionIds(restored.attrs), [sid]);
      // The typing is still there; a second UNDO reverts it.
      String textB() => inlineContentToPlainText(
          getBlock(editor.document, paraB)!.inlineContent!);
      expect(textB(), contains('typed'));
      editor.dispatch(const UndoAction());
      expect(textB(), isNot(contains('typed')));
      // REDO twice re-applies the typing and the accept.
      editor.dispatch(const RedoAction());
      editor.dispatch(const RedoAction());
      expect(getSuggestions(editor.document), isEmpty);
      expect(textB(), contains('typed'));
    });

    test('REJECT_SUGGESTION (formatting) is undoable too', () {
      final initial = createEditor(_direct);
      initial.dispatch(const InsertTextAction('abcdef'));
      final p = _leaves(initial.document).single;
      final seeded =
          seedFormatting(initial.document, p, 1, 4, {'bold': true}, sid);
      final editor =
          createEditor(_direct, document: seeded, selection: _span(p, 0, p, 0));
      final before = _items(editor.document, p);
      editor.dispatch(RejectSuggestionAction(sid.value));
      expect(getSuggestions(editor.document), isEmpty);
      expect(
          attrsAtOffset(
              getBlock(editor.document, p)!.inlineContent!, 2)['bold'],
          isNull);
      expect(editor.history.canUndo, isTrue);
      editor.dispatch(const UndoAction());
      expect([for (final s in getSuggestions(editor.document)) s.id], [sid]);
      expect(_items(editor.document, p), before);
    });

    test(
        'type-as-suggestion → accept → undo restores the suggestion → undo '
        'reverts the typing (same block)', () {
      final editor = createEditor(_direct);
      final paraId = _leaves(editor.document).single;
      editor.setConfig(const EditorConfig(suggestingAuthor: 'alice'));
      editor.dispatch(const InsertTextAction('hi'));
      final sugg = getSuggestions(editor.document);
      expect(sugg, hasLength(1));
      String text() => inlineContentToPlainText(
          getBlock(editor.document, paraId)!.inlineContent!);

      editor.dispatch(AcceptSuggestionAction(sugg.single.id.value));
      expect(getSuggestions(editor.document), isEmpty);
      expect(text(), 'hi');

      editor.dispatch(const UndoAction());
      expect(getSuggestions(editor.document), hasLength(1));
      expect(text(), 'hi');
      editor.dispatch(const UndoAction());
      expect(text(), '');
      expect(() => editor.dispatch(const UndoAction()), returnsNormally);
    });

    test('ACCEPT_ALL / REJECT_ALL are one undo step each', () {
      final initial = createEditor(_direct);
      initial.dispatch(const InsertTextAction('abcdefgh'));
      final p = _leaves(initial.document).single;
      var s = seedFormatting(
          initial.document, p, 0, 2, {'bold': true}, const SuggestionId('sA'));
      s = seedFormatting(
          s, p, 5, 7, {'italic': true}, const SuggestionId('sB'));
      for (final action in const <EditorAction>[
        AcceptAllSuggestionsAction(),
        RejectAllSuggestionsAction(),
      ]) {
        final editor =
            createEditor(_direct, document: s, selection: _span(p, 0, p, 0));
        expect(editor.history.canUndo, isFalse);
        editor.dispatch(action);
        expect(getSuggestions(editor.document), isEmpty);
        expect(editor.history.canUndo, isTrue);
        editor.dispatch(const UndoAction());
        expect(getSuggestions(editor.document), hasLength(2));
        expect(editor.history.canUndo, isFalse);
      }
    });

    test('an absent id is a safe no-op: same document, no undo entry', () {
      final initial = createEditor(_direct);
      initial.dispatch(const InsertTextAction('abcdef'));
      final p = _leaves(initial.document).single;
      final seeded =
          seedFormatting(initial.document, p, 1, 4, {'bold': true}, sid);
      final editor =
          createEditor(_direct, document: seeded, selection: _span(p, 0, p, 0));
      final before = editor.document;
      editor.dispatch(const AcceptSuggestionAction('nope'));
      expect(getSuggestions(editor.document), hasLength(1));
      expect(editor.document, same(before));
      expect(editor.history.canUndo, isFalse);
    });

    test('the immutable reducer records the same undo entry', () {
      final config = EditorConfig(suggestingAuthor: 'Ada', now: () => 1);
      var e = createInitialEditorState(config: config);
      e = reduceEditor(e, const InsertTextAction('draft'), config);
      final id = e.state.doc.suggestions.keys.single;
      e = reduceEditor(e, AcceptSuggestionAction(id), config);
      expect(e.state.doc.suggestions, isEmpty);
      e = reduceEditor(e, const UndoAction(), config);
      expect(e.state.doc.suggestions.keys, [id]);
      expect(
          inlineContentToPlainText(
              getBlock(e.state, e.selection.focus.blockId)!.inlineContent!),
          'draft');
    });
  });

  group('selection-only actions keep the document version', () {
    test('every selection-only reducer arm returns the SAME State', () {
      var e = createInitialEditorState();
      e = reduceEditor(e, const InsertTextAction('Anna met Rosa'));
      e = reduceEditor(e, const SplitNodeAction());
      e = reduceEditor(e, const InsertTextAction('in Berlin'));
      final doc = e.state;
      final p1 = _leaves(doc).first;
      for (final action in <EditorAction>[
        SetSelectionAction(_span(p1, 0, p1, 4)),
        const MoveWordAction('forward'),
        const ExpandWordAction('forward'),
        const SelectAllAction(),
        const MoveDocumentBoundaryAction('start'),
        const ExpandDocumentBoundaryAction('end'),
        const SetContainerWidthAction(640),
      ]) {
        final next = reduceEditor(e, action);
        expect(next.state, same(doc), reason: '$action');
        e = next;
      }
    });

    test(
        'the mutable Editor records no document change for a selection-only '
        'action', () {
      final t = _twoParas();
      final e = t.editor;
      final doc = e.document;
      final change = e.lastChange;
      e.dispatch(const SelectAllAction());
      e.dispatch(const MoveWordAction('backward'));
      e.dispatch(_caretAction(t.p1, 2));
      expect(e.document, same(doc));
      expect(e.lastChange, same(change));
    });
  });
}

EditorAction _caretAction(BlockId id, int offset) =>
    SetSelectionAction(_span(id, offset, id, offset));
