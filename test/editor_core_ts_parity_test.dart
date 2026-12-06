// Editor-core behaviours ported from the TS reference that the print cursor
// parity suites depend on:
//
// - `state/ops/split-block.test.ts`: a split's NEW block is the HEAD; the
//   split block keeps its id, entry and ¶ on the tail (the caret's block);
//   `newBlockInit` applies at k = len; one-shot attrs follow the content.
// - `editor/actions/split-node.ts`: the caret lands in the split block; a
//   suggested split keys the head's new ¶.
// - `editor/actions/delete-range.ts` / `insert-text.ts`: a backward (anchor
//   after focus) span is normalized — same deletion, caret at the
//   document-order start; DELETE_RANGE soft-deletes in suggesting mode.
// - `editor/actions/toggle-style.ts`: toggling OFF removes the attr.
// - `editor/actions/undo.ts`: an undo reports only the blocks it changed.
// - `state/comments.ts` `deriveRange`: an inverted / duplicated marker pair
//   is orphaned.
// - `render/render-footnotes.ts` `footnoteAnchorsUnchanged` (FN-8).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/create_table.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

/// A document of top-level paragraphs [texts]; returns it and their ids.
(State, List<BlockId>) _doc(List<String> texts, {String prefix = 'p'}) {
  final state = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: [
      for (final t in texts)
        LeafBlockNode(
          type: 'paragraph',
          inlineContent: InlineContent([if (t.isNotEmpty) TextItem(text: t)]),
        ),
    ]),
    const {},
    createTestAllocator(prefix),
  );
  return (state, [for (final b in _leaves(state)) b.id]);
}

List<dynamic> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b,
    ];

String _text(State s, BlockId id) =>
    (getBlock(s, id)?.inlineContent?.items ?? const <InlineItem>[])
        .whereType<TextItem>()
        .map((i) => i.text)
        .join();

List<String> _read(State s) =>
    [for (final b in _leaves(s)) _text(s, b.id as BlockId)];

Selection _sel(BlockId a, int ao, BlockId f, int fo) => Selection(
      anchor: Position(blockId: a, offset: ao),
      focus: Position(blockId: f, offset: fo),
    );

EditorState _editorOf(State doc, Selection selection) => EditorState(
      state: doc,
      selection: selection,
      history: createHistory(doc),
      containerWidth: 600,
    );

void main() {
  group('splitBlockAtPosition — the head takes the new id, the tail keeps B',
      () {
    test('mid-text: H = [0, k), B = [k, len); links and dirty ids', () {
      final (doc, ids) = _doc(['hello world']);
      final p = ids.single;
      final r = splitBlockAtPosition(
          doc, Position(blockId: p, offset: 5), createTestAllocator('n'));
      const head = BlockId('n-0');
      expect(_read(r.state), ['hello', ' world']);
      expect(_text(r.state, head), 'hello');
      expect(_text(r.state, p), ' world');
      final parent = getBlock(r.state, p)!.parentId!;
      expect(getBlock(r.state, head)!.parentId, parent);
      expect(getBlock(r.state, head)!.prevSiblingId, isNull);
      expect(getBlock(r.state, head)!.nextSiblingId, p);
      expect(getBlock(r.state, p)!.prevSiblingId, head);
      expect(getBlock(r.state, parent)!.firstChildId, head);
      expect(getBlock(r.state, parent)!.lastChildId, p);
      expect(r.dirtyIds, {p, head, parent});
    });

    test(
        'offset 0: the new EMPTY paragraph is above; offset = len: the empty '
        'tail keeps B', () {
      // (An op mutates the document's store: each case gets a fresh one.)
      final (doc, ids) = _doc(['hello']);
      final p = ids.single;
      final zero = splitBlockAtPosition(
          doc, Position(blockId: p, offset: 0), createTestAllocator('n'));
      expect(_text(zero.state, const BlockId('n-0')), '');
      expect(_text(zero.state, p), 'hello');
      final (doc2, _) = _doc(['hello']);
      final end = splitBlockAtPosition(
          doc2, Position(blockId: p, offset: 5), createTestAllocator('n'));
      expect(_text(end.state, const BlockId('n-0')), 'hello');
      expect(_text(end.state, p), '');
    });

    test('a middle split rewires only the previous sibling', () {
      final (doc, ids) = _doc(['one', 'two', 'three']);
      final r = splitBlockAtPosition(
          doc, Position(blockId: ids[1], offset: 1), createTestAllocator('m'));
      const head = BlockId('m-0');
      expect(_read(r.state), ['one', 't', 'wo', 'three']);
      expect(getBlock(r.state, ids[0])!.nextSiblingId, head);
      expect(getBlock(r.state, head)!.prevSiblingId, ids[0]);
      expect(getBlock(r.state, ids[1])!.prevSiblingId, head);
      expect(getBlock(r.state, ids[2])!.prevSiblingId, ids[1]);
      expect(r.dirtyIds, {ids[0], ids[1], head});
    });

    test(
        'newBlockInit at k = len is written onto B; mid-block it does not '
        'apply', () {
      State heading() => buildDocumentFromTree(
            const ContainerBlockNode(type: 'document', children: [
              LeafBlockNode(
                type: 'heading',
                attrs: {'level': 1},
                inlineContent: InlineContent([TextItem(text: 'Title')]),
              ),
            ]),
            const {},
            createTestAllocator('h'),
          );
      final state = heading();
      final h = (_leaves(state).single).id as BlockId;
      final end = splitBlockAtPosition(
          state, Position(blockId: h, offset: 5), createTestAllocator('n'),
          newType: 'paragraph', newAttrs: const {});
      const head = BlockId('n-0');
      expect(getBlock(end.state, head)!.type, 'heading');
      expect(getBlock(end.state, head)!.attrs, {'level': 1});
      expect(getBlock(end.state, h)!.type, 'paragraph');
      expect(getBlock(end.state, h)!.attrs, isEmpty);

      final mid = splitBlockAtPosition(
          heading(), Position(blockId: h, offset: 2), createTestAllocator('n'),
          newType: 'paragraph', newAttrs: const {});
      expect(getBlock(mid.state, h)!.type, 'heading');
      expect(getBlock(mid.state, head)!.type, 'heading');
    });

    test(
        'one-shot attrs follow the content (k > 0 → head; k = 0 on a '
        'non-empty B → B; an empty B → head)', () {
      State listDoc(String t) => buildDocumentFromTree(
            ContainerBlockNode(type: 'document', children: [
              LeafBlockNode(
                type: 'paragraph',
                attrs: const {'listId': 'L', 'listCounterOverride': 5},
                inlineContent:
                    InlineContent([if (t.isNotEmpty) TextItem(text: t)]),
              ),
            ]),
            const {},
            createTestAllocator('b'),
          );
      const head = BlockId('n-0');
      for (final k in [1, 3]) {
        final s = listDoc('abc');
        final b = (_leaves(s).single).id as BlockId;
        final r = splitBlockAtPosition(
            s, Position(blockId: b, offset: k), createTestAllocator('n'));
        expect(getBlock(r.state, head)!.attrs,
            {'listId': 'L', 'listCounterOverride': 5});
        expect(getBlock(r.state, b)!.attrs, {'listId': 'L'});
      }
      final s0 = listDoc('abc');
      final b0 = (_leaves(s0).single).id as BlockId;
      final zero = splitBlockAtPosition(
          s0, Position(blockId: b0, offset: 0), createTestAllocator('n'));
      expect(getBlock(zero.state, head)!.attrs, {'listId': 'L'});
      expect(getBlock(zero.state, b0)!.attrs,
          {'listId': 'L', 'listCounterOverride': 5});
      final se = listDoc('');
      final be = (_leaves(se).single).id as BlockId;
      final empty = splitBlockAtPosition(
          se, Position(blockId: be, offset: 0), createTestAllocator('n'));
      expect(getBlock(empty.state, head)!.attrs,
          {'listId': 'L', 'listCounterOverride': 5});
      expect(getBlock(empty.state, be)!.attrs, {'listId': 'L'});
    });

    test("B keeps its own ¶ props (markAttrs); an empty B's pass to the head",
        () {
      final (doc, ids) = _doc(['']);
      final p = ids.single;
      final marked = applyOperation(doc, (d) {
        d.getBlockMap(p.value)!['markAttrs'] = <String, dynamic>{'bold': true};
      });
      final r = splitBlockAtPosition(marked.state,
          Position(blockId: p, offset: 0), createTestAllocator('n'));
      expect(
          getBlock(r.state, const BlockId('n-0'))!.markAttrs, {'bold': true});
      expect(getBlock(r.state, p)!.markAttrs, {'bold': true});
    });

    test('createTable mid-block: the table goes between the new head and B',
        () {
      final (doc, ids) = _doc(['abcd']);
      final p = ids.single;
      final created = createTable(
          doc, Position(blockId: p, offset: 2), 1, 1, createTestAllocator('t'));
      final r = created.result;
      final table = getBlock(r.state, p)!.prevSiblingId!;
      expect(table, created.newTableId);
      final head = getBlock(r.state, table)!.prevSiblingId!;
      expect(getBlock(r.state, head)!.nextSiblingId, table);
      expect(getBlock(r.state, table)!.type, 'table');
      expect(getBlock(r.state, table)!.nextSiblingId, p);
      expect(_text(r.state, head), 'ab');
      expect(_text(r.state, p), 'cd');
    });
  });

  group('SPLIT_NODE (split-node.ts)', () {
    test('the caret lands at the start of the split block (its id kept)', () {
      final (doc, ids) = _doc(['abcdef']);
      final p = ids.single;
      final e = reduceEditor(
          _editorOf(doc, _sel(p, 3, p, 3)), const SplitNodeAction());
      expect(_read(e.state), ['abc', 'def']);
      expect(_text(e.state, p), 'def');
      expect(e.selection.focus, Position(blockId: p, offset: 0));
      expect(e.selection.anchor, e.selection.focus);
    });

    test('a suggested split keys the NEW head\'s ¶ (not B\'s)', () {
      final (doc, ids) = _doc(['abcdef']);
      final p = ids.single;
      final e = reduceEditor(_editorOf(doc, _sel(p, 3, p, 3)),
          const SplitNodeAction(), EditorConfig(suggestingAuthor: 'alice'));
      final head = getBlock(e.state, p)!.prevSiblingId!;
      final record = getSuggestions(e.state).single;
      expect(record.kind, 'insertion');
      expect(getBlock(e.state, head)!.breakSuggestion?.insertionId, record.id);
      expect(getBlock(e.state, p)!.breakSuggestion, isNull);
    });

    test(
        'multi-line paste: the first line ends the head, the last line '
        'starts B (which keeps its id)', () {
      final (doc, ids) = _doc(['abcd']);
      final p = ids.single;
      final e = reduceEditor(
          _editorOf(doc, _sel(p, 2, p, 2)), const PasteAction(text: 'X\nY\nZ'));
      expect(_read(e.state), ['abX', 'Y', 'Zcd']);
      expect(_text(e.state, p), 'Zcd');
      expect(e.selection.focus, Position(blockId: p, offset: 1));
    });
  });

  group('unordered (backward) spans are normalized', () {
    test(
        'DELETE_RANGE with anchor after focus deletes the same text; the '
        'caret collapses to the document-order start', () {
      final (doc, ids) = _doc(['abc', 'def']);
      final forward = reduceEditor(_editorOf(doc, _sel(ids[0], 0, ids[0], 0)),
          DeleteRangeAction(_sel(ids[0], 1, ids[1], 2)));
      final (doc2, _) = _doc(['abc', 'def']);
      final backward = reduceEditor(_editorOf(doc2, _sel(ids[0], 0, ids[0], 0)),
          DeleteRangeAction(_sel(ids[1], 2, ids[0], 1)));
      expect(_read(forward.state), ['af']);
      expect(_read(backward.state), ['af']);
      expect(backward.selection.focus, forward.selection.focus);
      expect(backward.selection.anchor, backward.selection.focus);
      expect(backward.selection.focus.offset, 1);
    });

    test(
        'DELETE_RANGE in suggesting mode SOFT-deletes (struck, one record), '
        'caret at the span start', () {
      final (doc, ids) = _doc(['abcdef']);
      final p = ids.single;
      final e = reduceEditor(
          _editorOf(doc, _sel(p, 0, p, 0)),
          DeleteRangeAction(_sel(p, 4, p, 1)),
          EditorConfig(suggestingAuthor: 'alice'));
      expect(_read(e.state), ['abcdef']);
      final records = getSuggestions(e.state);
      expect(records.single.kind, 'deletion');
      expect(e.selection.focus, Position(blockId: p, offset: 1));
      final undone = reduceEditor(e, const UndoAction());
      expect(getSuggestions(undone.state), isEmpty);
    });

    test('INSERT_TEXT over a backward cross-block span inserts at the seam',
        () {
      final (doc, ids) = _doc(['abc', 'def']);
      final e = reduceEditor(_editorOf(doc, _sel(ids[1], 2, ids[0], 1)),
          const InsertTextAction('X'));
      expect(_read(e.state), ['aXf']);
      final survivor = e.selection.focus.blockId;
      expect(_text(e.state, survivor), 'aXf');
      expect(e.selection.focus.offset, 2);
    });

    test('INSERT_TEXT over a backward single-block span', () {
      final (doc, ids) = _doc(['hello world']);
      final p = ids.single;
      final e = reduceEditor(
          _editorOf(doc, _sel(p, 11, p, 6)), const InsertTextAction('earth'));
      expect(_read(e.state), ['hello earth']);
      expect(e.selection.focus, Position(blockId: p, offset: 11));
    });
  });

  group('TOGGLE_STYLE (toggle-style.ts)', () {
    test('toggling OFF over a range removes the attr (no `false`)', () {
      final (doc, ids) = _doc(['hello']);
      final p = ids.single;
      var e = reduceEditor(
          _editorOf(doc, _sel(p, 0, p, 5)), const ToggleStyleAction('bold'));
      var item = getBlock(e.state, p)!.inlineContent!.items.single;
      expect(item.attrs['bold'], true);
      e = reduceEditor(e, const ToggleStyleAction('bold'));
      item = getBlock(e.state, p)!.inlineContent!.items.single;
      expect(item.attrs.containsKey('bold'), isFalse);
    });

    test('a collapsed toggle OFF removes the key from the typing attrs', () {
      final (doc, ids) = _doc(['hello']);
      final p = ids.single;
      var e = reduceEditor(
          _editorOf(doc, _sel(p, 5, p, 5)), const ToggleStyleAction('italic'));
      expect(e.storedAttrs?['italic'], true);
      e = reduceEditor(e, const ToggleStyleAction('italic'));
      expect(e.storedAttrs?.containsKey('italic'), isFalse);
      e = reduceEditor(e, const InsertTextAction('!'));
      final items = getBlock(e.state, p)!.inlineContent!.items;
      expect(items.every((i) => !i.attrs.containsKey('italic')), isTrue);
    });
  });

  group('UNDO / REDO lastDirtyIds (undo.ts)', () {
    test('report only the blocks the undone change touched', () {
      final (doc, ids) = _doc(['one', 'two', 'three']);
      var e = reduceEditor(_editorOf(doc, _sel(ids[1], 3, ids[1], 3)),
          const InsertTextAction('X'));
      expect(e.lastDirtyIds, {ids[1]});
      e = reduceEditor(e, const UndoAction());
      expect(_read(e.state), ['one', 'two', 'three']);
      expect(e.lastDirtyIds, {ids[1]});
      e = reduceEditor(e, const RedoAction());
      expect(e.lastDirtyIds, {ids[1]});
    });

    test('a structural undo reports the removed / relinked blocks', () {
      final (doc, ids) = _doc(['one', 'two']);
      var e = reduceEditor(
          _editorOf(doc, _sel(ids[1], 1, ids[1], 1)), const SplitNodeAction());
      final head = getBlock(e.state, ids[1])!.prevSiblingId!;
      e = reduceEditor(e, const UndoAction());
      expect(getBlock(e.state, head), isNull);
      expect(e.lastDirtyIds, containsAll([ids[0], ids[1], head]));
    });
  });

  group('buildCommentRangeIndex (comments.ts deriveRange)', () {
    State withMarkers(List<InlineItem> items) => buildDocumentFromTree(
          ContainerBlockNode(type: 'document', children: [
            LeafBlockNode(
                type: 'paragraph', inlineContent: InlineContent(items)),
          ]),
          const {},
          createTestAllocator('c'),
        );
    const start = EmbedItem(
        embedType: commentStartEmbedType, properties: {'commentId': 'c1'});
    const end = EmbedItem(
        embedType: commentEndEmbedType, properties: {'commentId': 'c1'});

    test('a well-formed pair is live (an empty range included)', () {
      final live = withMarkers(const [
        TextItem(text: 'he'),
        start,
        TextItem(text: 'llo'),
        end,
      ]);
      expect(buildCommentRangeIndex(live)[const CommentId('c1')]!.orphaned,
          isFalse);
      final empty = withMarkers(const [TextItem(text: 'a'), start, end]);
      expect(buildCommentRangeIndex(empty)[const CommentId('c1')]!.orphaned,
          isFalse);
    });

    test('an INVERTED pair (end before start) is orphaned', () {
      final s = withMarkers(const [
        TextItem(text: 'he'),
        end,
        TextItem(text: 'llo'),
        start,
      ]);
      final range = buildCommentRangeIndex(s)[const CommentId('c1')]!;
      expect(range.orphaned, isTrue);
      expect(range.start.offset, isNot(range.end.offset));
    });

    test('a duplicated marker is orphaned', () {
      final s = withMarkers(const [start, TextItem(text: 'ab'), end, end]);
      expect(
          buildCommentRangeIndex(s)[const CommentId('c1')]!.orphaned, isTrue);
    });
  });

  group('footnote anchor reuse guard (FN-8)', () {
    final registry = createDefaultComponentRegistry();
    final attrs = createDefaultAttrRegistry();

    Editor seeded() {
      final editor = createEditor(
          EditorConfig(componentRegistry: registry, containerWidth: 200));
      editor.dispatch(const InsertTextAction('abc'));
      editor.dispatch(const InsertFootnoteAction());
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('xyz'));
      return editor;
    }

    test('a dirty ROOT (footnote policy lives there) forces a re-walk', () {
      final editor = seeded();
      final prev = renderState(editor.document, registry, attrs: attrs);
      final doc = editor.document;
      final rendered = renderStateIncremental(doc, registry,
          prev: prev, dirtyIds: {doc.rootId}, attrs: attrs);
      expect(
          identical(rendered.footnoteAnchors, prev.footnoteAnchors), isFalse);
    });

    test('a dirty block that is no longer in the document forces a re-walk',
        () {
      final editor = seeded();
      final prev = renderState(editor.document, registry, attrs: attrs);
      final rendered = renderStateIncremental(editor.document, registry,
          prev: prev, dirtyIds: {const BlockId('gone')}, attrs: attrs);
      expect(
          identical(rendered.footnoteAnchors, prev.footnoteAnchors), isFalse);
    });

    test('without `prev` the anchors are always re-collected', () {
      final editor = seeded();
      final prev = renderState(editor.document, registry, attrs: attrs);
      editor.dispatch(const InsertTextAction('d'));
      final rendered = renderStateIncremental(editor.document, registry,
          prevRoot: prev.root,
          dirtyIds: editor.lastDirtyIds ?? <BlockId>{},
          attrs: attrs);
      expect(
          identical(rendered.footnoteAnchors, prev.footnoteAnchors), isFalse);
      expect(rendered.footnoteAnchors, hasLength(1));
    });

    test('a block-attr edit on a NON-anchor block reuses the anchors', () {
      final editor = seeded();
      final prev = renderState(editor.document, registry, attrs: attrs);
      final target = editor.selection.focus.blockId;
      final edit = setBlockAttrs(editor.document, target, const {'x': 1});
      final rendered = renderStateIncremental(edit.state, registry,
          prev: prev, dirtyIds: edit.dirtyIds, attrs: attrs);
      expect(identical(rendered.footnoteAnchors, prev.footnoteAnchors), isTrue);
      expect(identical(rendered.footnoteNumbers, prev.footnoteNumbers), isTrue);
    });
  });
}
