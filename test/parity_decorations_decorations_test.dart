// Port of packages/core/src/decorations/decorations.test.ts.
//
// Already ported in test/decorations_live_state_parity_test.dart: "indexes by
// block, splits multi-block ranges…" (partly — `decorationsAt` and the widget /
// block buckets are re-checked here), "suggestion highlights drop when a
// suggestion is accepted…", "stacked formatting suggestions…", "live
// per-group suggestion styling…".
//
// Dart idioms: TS `layers.advance(beforeSnapshot, editor)` is
// `layers.advance(before.document, editor.document, editor.lastDirtyIds,
// mapping: transitionMapping(before, editor))`; TS `mapDecorationSet(set,
// mapping, doc)` is `mapDecorationSet(set, doc, mapping)`. The Dart port has
// no implicit final section — the paragraphs are the root's children.
library;

import 'package:taleweaver/src/core/decorations/index.dart';
import 'package:taleweaver/src/core/editor/document_change.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/editor/reconcile_foreign_change.dart';
import 'package:taleweaver/src/core/perf/perf_trace.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

const _config = EditorConfig();

Position _pos(BlockId id, int offset) => Position(blockId: id, offset: offset);

Selection _span(Position a, Position b) => Selection(anchor: a, focus: b);

List<BlockId> _leaves(State state) => [
      for (final b in iterateLeafBlocksInDocumentOrder(state))
        if (b.inlineContent != null) b.id,
    ];

void _warm(Editor e) {
  for (final _ in iterateLeafBlocksInDocumentOrder(e.document)) {}
}

({Editor next, DecorationSet set}) _step(
    Editor editor, EditorAction action, DecorationSet set) {
  _warm(editor); // a render warms the cache
  final before = editor.snapshot();
  editor.dispatch(action);
  final mapping = editor.lastDirtyIds == null
      ? identityMapping
      : createPositionMapping(
          before.document, editor.document, editor.lastDirtyIds);
  return (next: editor, set: mapDecorationSet(set, editor.document, mapping));
}

Editor _at(Editor editor, BlockId blockId, int offset) {
  final p = _pos(blockId, offset);
  editor.dispatch(SetSelectionAction(_span(p, p)));
  return editor;
}

/// Two paragraphs "Anna met Rosa" / "in Berlin"; caret at end of the second.
({Editor editor, BlockId p1, BlockId p2}) _twoParas() {
  final editor = createEditor(_config);
  editor.dispatch(const InsertTextAction('Anna met Rosa'));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('in Berlin'));
  final ids = _leaves(editor.document);
  return (editor: editor, p1: ids.first, p2: ids.last);
}

InlineDecoration _mention(String id, BlockId block, int from, int to,
        {bool inclusiveEnd = false, Map<String, String>? attributes}) =>
    InlineDecoration(
      id: id,
      from: _pos(block, from),
      to: _pos(block, to),
      inclusiveEnd: inclusiveEnd,
      attributes: attributes,
      style: const DecorationStyle(backgroundColor: '#fe0'),
    );

List<(String, int, int)> _inlineText(DecorationSet set, BlockId block) => [
      for (final s in set.forBlock(block).inline)
        (s.decoration.id, s.start, s.end),
    ];

List<String> _ids(DecorationSet set) => [for (final d in set.decorations) d.id];

/// TS `layers.advance(before, editor)`.
void _advance(DecorationLayers layers, EditorSnapshot before, Editor editor) {
  layers.advance(before.document, editor.document, editor.lastDirtyIds,
      mapping: transitionMapping(before, editor));
}

String _plain(State s, BlockId id) =>
    getBlock(s, id)!.inlineContent!.items.whereType<TextItem>().map((i) {
      return i.text;
    }).join();

void main() {
  group('DecorationSet', () {
    test(
        "indexes by block, splits multi-block ranges, drops ranges that don't "
        'resolve', () {
      final t = _twoParas();
      final p1 = t.p1, p2 = t.p2;
      final decos = <Decoration>[
        _mention('anna', p1, 0, 4),
        InlineDecoration(id: 'span', from: _pos(p1, 9), to: _pos(p2, 2)),
        WidgetDecoration(id: 'w', at: _pos(p2, 9), text: ' ghost'),
        BlockDecoration(id: 'b', blockId: p2, cssClass: 'flagged'),
        _mention('stale', p1, 10, 99),
        _mention('empty', p1, 3, 3),
      ];
      final set = createDecorationSet(t.editor.document, decos);
      expect(_ids(set), ['anna', 'span', 'w', 'b']);
      expect(_inlineText(set, p1), [('anna', 0, 4), ('span', 9, 13)]);
      expect(_inlineText(set, p2), [('span', 0, 2)]);
      expect(set.forBlock(p2).widgets.map((w) => w.id), ['w']);
      expect(set.forBlock(p2).block.map((b) => b.id), ['b']);
      expect(decorationsAt(set, _pos(p1, 2)).map((d) => d.id), ['anna']);
      expect(decorationsAt(set, _pos(p1, 4)).map((d) => d.id), isEmpty);
    });

    test('stays attached through edits elsewhere and in the same block', () {
      final t = _twoParas();
      final set = createDecorationSet(t.editor.document,
          [_mention('rosa', t.p1, 9, 13), _mention('berlin', t.p2, 3, 9)]);
      final r =
          _step(_at(t.editor, t.p1, 0), const InsertTextAction('Then '), set);
      expect(_inlineText(r.set, t.p1), [('rosa', 14, 18)]);
      // The untouched block keeps its per-block view by reference.
      expect(r.set.forBlock(t.p2), same(set.forBlock(t.p2)));
      expect(changedDecorationBlocks(set, r.set).toList(), [t.p1]);
    });

    test('edge typing extends only inclusive edges', () {
      final t = _twoParas();
      final set = createDecorationSet(t.editor.document, [
        _mention('excl', t.p1, 0, 4),
        _mention('incl', t.p1, 5, 8, inclusiveEnd: true),
      ]);
      final a = _step(_at(t.editor, t.p1, 4), const InsertTextAction('a'), set);
      expect(_inlineText(a.set, t.p1), [('excl', 0, 4), ('incl', 6, 9)]);
      final b = _step(_at(a.next, t.p1, 9), const InsertTextAction('!'), a.set);
      expect(_inlineText(b.set, t.p1), [('excl', 0, 4), ('incl', 6, 10)]);
    });

    test(
        'a decoration whose range is deleted disappears; Enter inside one '
        'splits it across blocks', () {
      final t = _twoParas();
      final p1 = t.p1;
      final set = createDecorationSet(t.editor.document,
          [_mention('anna', p1, 0, 4), _mention('rosa', p1, 9, 13)]);
      final del = _step(
          t.editor,
          DeleteRangeAction(Span(anchor: _pos(p1, 0), focus: _pos(p1, 5))),
          set);
      expect(_ids(del.set), ['rosa']);

      // Enter: the head [0, 6) takes the new id, the tail keeps p1.
      final split =
          _step(_at(del.next, p1, 6), const SplitNodeAction(), del.set);
      final head = getBlock(split.next.document, p1)?.prevSiblingId;
      expect(head, isNotNull);
      expect(split.next.selection.focus.blockId, p1);
      expect(_inlineText(split.set, head!), [('rosa', 4, 6)]);
      expect(_inlineText(split.set, p1), [('rosa', 0, 2)]);
    });

    test(
        'a block decoration disappears with its block; untouched blocks are '
        'not re-diffed', () {
      final t = _twoParas();
      final set = createDecorationSet(t.editor.document, [
        BlockDecoration(id: 'flag', blockId: t.p2),
        _mention('anna', t.p1, 0, 4),
      ]);
      // ¶p1 + all of p2's text go: p2 survives as the merge target, so its
      // block decoration is dropped (merged into); "anna" maps into p2.
      final del = _step(
          t.editor,
          DeleteRangeAction(Span(anchor: _pos(t.p1, 13), focus: _pos(t.p2, 9))),
          set);
      expect(_ids(del.set), ['anna']);
      expect(del.set.forBlock(t.p2).block, isEmpty);
      expect(_inlineText(del.set, t.p2), [('anna', 0, 4)]);
    });

    test(
        'a block decoration is DROPPED when its block is split, merged into or '
        'renamed in the transaction (ProseMirror node decorations)', () {
      final t = _twoParas();
      final doc = t.editor.document;
      DecorationSet flags() => createDecorationSet(doc, [
            BlockDecoration(id: 'f1', blockId: t.p1),
            BlockDecoration(id: 'f2', blockId: t.p2),
          ]);
      List<String> via(State next, Set<BlockId> dirtyIds) =>
          _ids(mapDecorationSet(
              flags(), next, createPositionMapping(doc, next, dirtyIds)));
      _warm(t.editor);
      // Typing keeps both.
      final typed = insertText(doc, _pos(t.p1, 2), 'x', const {});
      expect(via(typed.state, typed.dirtyIds), ['f1', 'f2']);
      // Each op mutates the shared store: rebuild the fixture per case.
      final t2 = _twoParas();
      final doc2 = t2.editor.document;
      DecorationSet flags2() => createDecorationSet(doc2, [
            BlockDecoration(id: 'f1', blockId: t2.p1),
            BlockDecoration(id: 'f2', blockId: t2.p2),
          ]);
      _warm(t2.editor);
      final split =
          splitBlockAtPosition(doc2, _pos(t2.p1, 4), createTestAllocator('n'));
      expect(
          _ids(mapDecorationSet(flags2(), split.state,
              createPositionMapping(doc2, split.state, split.dirtyIds))),
          ['f2']);
      final t3 = _twoParas();
      final doc3 = t3.editor.document;
      final flags3 = createDecorationSet(doc3, [
        BlockDecoration(id: 'f1', blockId: t3.p1),
        BlockDecoration(id: 'f2', blockId: t3.p2),
      ]);
      _warm(t3.editor);
      final merged = mergeAdjacentBlocks(doc3, t3.p1, t3.p2);
      expect(
          _ids(mapDecorationSet(flags3, merged.state,
              createPositionMapping(doc3, merged.state, merged.dirtyIds))),
          isEmpty);
    });

    test(
        'comment highlights follow typing inside the comment and re-resolve '
        'when markers change', () {
      final t = _twoParas();
      final ed = t.editor;
      final p1 = t.p1;
      ed.dispatch(SetSelectionAction(_span(_pos(p1, 0), _pos(p1, 4))));
      ed.dispatch(const AddCommentAction('c1', 'a', 'b', 1));
      final layers = createDecorationLayers();
      layers.setComments(
          ed.document, [const CommentHighlight(commentId: CommentId('c1'))]);
      List<(int, int)> range() =>
          [for (final s in layers.merged.forBlock(p1).inline) (s.start, s.end)];
      expect(range(), [(0, 5)]); // [start marker, end marker) around "Anna"
      _warm(ed);
      final beforeTyping = _at(ed, p1, 3).snapshot();
      ed.dispatch(const InsertTextAction('a'));
      _advance(layers, beforeTyping, ed);
      expect(range(), [(0, 6)]);
      final beforeEnd = _at(ed, p1, 6).snapshot();
      ed.dispatch(const InsertTextAction('b'));
      _advance(layers, beforeEnd, ed);
      expect(range(), [(0, 6)]);
    });

    test(
        'transitionMapping composes batched edits (and caret moves) and is '
        'conservative past the change chain', () {
      final t = _twoParas();
      final editor = t.editor;
      final p1 = t.p1;
      final start = _at(editor, p1, 0).snapshot();
      _warm(editor);
      editor.dispatch(const InsertTextAction('So '));
      final moved = _at(editor, p1, 9);
      expect(transitionMapping(start, moved).map(_pos(p1, 0)).position,
          _pos(p1, 3));
      editor.dispatch(const InsertTextAction('!')); // at 9 in the new text
      expect(transitionMapping(start, editor).map(_pos(p1, 9)).position,
          _pos(p1, 13));
      for (var i = 0; i < maxChangeChain + 10; i++) {
        editor.dispatch(const InsertTextAction('x'));
      }
      expect(
          transitionMapping(start, editor).map(_pos(p1, 0)).position, isNull);
    });

    test(
        'each setter re-derives ONLY its own layer (flipping the active '
        'comment scans no suggestion layer)', () {
      final t = _twoParas();
      final typed = _at(t.editor, t.p1, 4);
      typed.setConfig(const EditorConfig(suggestingAuthor: 'alice'));
      typed.dispatch(const InsertTextAction('a'));
      final id = getSuggestions(typed.document).first.id;
      final layers = createDecorationLayers();
      layers.setSuggestions(
          typed.document, [SuggestionHighlight(suggestionId: id)]);
      layers.setSuggestionStyles(
          typed.document, (_) => const DecorationAttrs(cssClass: 'styled'));
      Map<String, int> derived(void Function() act) {
        resetPerfTrace();
        setPerfTraceEnabled(true);
        try {
          act();
        } finally {
          setPerfTraceEnabled(false);
        }
        int count(String label) =>
            report()
                .entries
                .where((e) => e.label == label)
                .firstOrNull
                ?.count ??
            0;
        return {
          'comments': count('decorations.deriveComments'),
          'suggestions': count('decorations.deriveSuggestions'),
          'groupStyles': count('decorations.deriveGroupStyles'),
        };
      }

      const comment = CommentId('c1');
      expect(
          derived(() => layers.setComments(
              typed.document, [const CommentHighlight(commentId: comment)])),
          {'comments': 1, 'suggestions': 0, 'groupStyles': 0});
      expect(
          derived(() => layers.setComments(typed.document,
              [const CommentHighlight(commentId: comment, active: true)])),
          {'comments': 1, 'suggestions': 0, 'groupStyles': 0});
      expect(
          derived(() => layers.setSuggestions(typed.document,
              [SuggestionHighlight(suggestionId: id, active: true)])),
          {'comments': 0, 'suggestions': 1, 'groupStyles': 0});
      expect(derived(() => layers.setSuggestionStyles(typed.document, null)),
          {'comments': 0, 'suggestions': 0, 'groupStyles': 0});
      expect(
          derived(
              () => layers.setSuggestionStyles(typed.document, (_) => null)),
          {'comments': 0, 'suggestions': 0, 'groupStyles': 1});
    });

    test(
        'replace-all across many paragraphs keeps every decoration on '
        'untouched text', () {
      final editor = createEditor(_config);
      for (var i = 0; i < 60; i++) {
        if (i > 0) editor.dispatch(const SplitNodeAction());
        editor.dispatch(const InsertTextAction('cat Anna'));
      }
      final ids = _leaves(editor.document);
      final set = createDecorationSet(editor.document,
          [for (var i = 0; i < ids.length; i++) _mention('m$i', ids[i], 4, 8)]);
      final matches = findMatches(editor.document, 'cat');
      final r = _step(editor, ReplaceAllAction(matches, 'dog'), set);
      expect(r.set.decorations.length, 60);
      for (final id in ids) {
        expect(
            [for (final s in _inlineText(r.set, id)) (s.$2, s.$3)], [(4, 8)]);
        expect(_plain(r.next.document, id), 'dog Anna');
      }
    });

    test(
        'replace-all inside ONE long paragraph keeps the decorations between '
        'the edits', () {
      final editor = createEditor(_config);
      editor.dispatch(
          InsertTextAction(List.generate(50, (_) => 'cat Anna').join(' ')));
      final id = editor.selection.focus.blockId;
      final set = createDecorationSet(editor.document, [
        for (var i = 0; i < 50; i++) _mention('m$i', id, i * 9 + 4, i * 9 + 8)
      ]);
      final r = _step(editor,
          ReplaceAllAction(findMatches(editor.document, 'cat'), 'dog'), set);
      expect(r.set.decorations.length, 50);
      final segs = _inlineText(r.set, id);
      for (var i = 0; i < segs.length; i++) {
        expect((segs[i].$2, segs[i].$3), (i * 9 + 4, i * 9 + 8));
      }
    });

    test(
        'a batch mixing a local edit and a foreign change to the same block '
        'maps from its endpoints', () {
      final t = _twoParas();
      final editor = t.editor;
      final p1 = t.p1;
      final start = _at(editor, p1, 0).snapshot();
      _warm(editor);
      editor.dispatch(const InsertTextAction('So ')); // "So Anna met Rosa"
      // A peer then edits the same block (applied to the doc, reconciled as
      // foreign).
      final op = insertText(editor.document, _pos(p1, 16), '!', const {});
      reconcileEditorForeignChange(editor, op.dirtyIds);
      final m = transitionMapping(start, editor);
      expect(m.map(_pos(p1, 9), Assoc.after).position, _pos(p1, 12));
      expect(m.map(_pos(p1, 13), Assoc.before).position, _pos(p1, 16));
    });

    test(
        'text moved into a run of newly created blocks keeps its decorations '
        '(paste, batched splits)', () {
      ({Editor e, BlockId p}) seed() {
        final e = createEditor(_config);
        e.dispatch(const InsertTextAction('Anna went to Berlin'));
        final p = e.selection.focus.blockId;
        return (e: _at(e, p, 5), p: p);
      }

      List<String> texts(Editor e) =>
          [for (final id in _leaves(e.document)) _plain(e.document, id)];

      // One step: a multi-paragraph paste splits the paragraph across three
      // blocks.
      final a = seed();
      final setA =
          createDecorationSet(a.e.document, [_mention('berlin', a.p, 13, 19)]);
      final pasted =
          _step(a.e, const PasteAction(text: 'one\ntwo\nthree'), setA);
      expect(texts(pasted.next), ['Anna one', 'two', 'threewent to Berlin']);
      final lastA = _leaves(pasted.next.document).last;
      expect(_inlineText(pasted.set, lastA), [('berlin', 13, 19)]);

      // Batched: Enter, type, Enter dispatched before the layers advance once.
      final b = seed();
      final layers = createDecorationLayers();
      layers.setHost(b.e.document, [_mention('berlin', b.p, 13, 19)]);
      _warm(b.e);
      final before = b.e.snapshot();
      final e = b.e;
      e.dispatch(const SplitNodeAction());
      e.dispatch(const InsertTextAction('x'));
      e.dispatch(const SplitNodeAction());
      _advance(layers, before, e);
      expect(texts(e), ['Anna ', 'x', 'went to Berlin']);
      final lastB = _leaves(e.document).last;
      expect(_inlineText(layers.host, lastB), [('berlin', 8, 14)]);
    });

    test('a value-equal rebuilt set re-draws nothing', () {
      final t = _twoParas();
      final doc = t.editor.document;
      final a = createDecorationSet(doc, [
        _mention('anna', t.p1, 0, 4, attributes: {'data-x': '1'})
      ]);
      final b = createDecorationSet(doc, [
        _mention('anna', t.p1, 0, 4, attributes: {'data-x': '1'})
      ]);
      expect(changedDecorationBlocks(a, b), isEmpty);
      final c = createDecorationSet(doc, [
        _mention('anna', t.p1, 0, 4, attributes: {'data-x': '2'})
      ]);
      expect(changedDecorationBlocks(a, c).toList(), [t.p1]);
    });
  });
}
