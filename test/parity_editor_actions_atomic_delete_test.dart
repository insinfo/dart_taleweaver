// Parity port of (packages/core/src/editor/actions/):
//   atomic-delete.test.ts, delete-adjacency.test.ts.
library;

import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart'
    show buildFlowDoc, P, Img, Tbl, FlowSpec;
import 'support/editor_actions_f1_helpers.dart';

typedef _Atomic = ({
  Editor editor,
  BlockId paraId,
  BlockId atomicId,
  BlockId trailingId
});

/// `[para "above"] [atomic] [empty trailing para]`, caret at trailing start.
_Atomic _docWithAtomicAfter(EditorAction insert) {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('above'));
  final paraId = firstChildId(editor.document)!;
  editor.dispatch(insert);
  final atomicId = getBlock(editor.document, paraId)!.nextSiblingId!;
  final trailingId = getBlock(editor.document, atomicId)!.nextSiblingId!;
  return (
    editor: editor,
    paraId: paraId,
    atomicId: atomicId,
    trailingId: trailingId
  );
}

Editor _at(State document, String blockId, int offset) => createEditor(config,
    document: document, selection: caret(BlockId(blockId), offset));

BlockId _b(String s) => BlockId(s);

List<String> _top(State d) => [for (final id in topLevelBlockIds(d)) id.value];

State _flow(List<FlowSpec> specs) => buildFlowDoc(specs);

void main() {
  group('atomic-leaf delete behavior (#P11.3)', () {
    test('Backspace at the start of the paragraph after an IMAGE deletes it',
        () {
      final d = _docWithAtomicAfter(const InsertImageAction('img.png'));
      final editor = d.editor;
      expect(getBlock(editor.document, d.atomicId)?.type, 'image');
      expect(editor.selection.focus, createPosition(d.trailingId, 0));
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, d.atomicId), isNull);
      expect(getBlock(editor.document, d.paraId)?.nextSiblingId, d.trailingId);
      expect(getBlock(editor.document, d.trailingId)?.prevSiblingId, d.paraId);
      expect(editor.selection.focus, createPosition(d.trailingId, 0));
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test('Backspace after a HORIZONTAL-LINE deletes the rule', () {
      final d = _docWithAtomicAfter(const InsertHorizontalLineAction());
      final editor = d.editor;
      expect(getBlock(editor.document, d.atomicId)?.type, 'horizontal-line');
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, d.atomicId), isNull);
      expect(getBlock(editor.document, d.paraId)?.nextSiblingId, d.trailingId);
      expect(editor.selection.focus, createPosition(d.trailingId, 0));
    });

    test('Delete-forward at the end of the paragraph before an IMAGE', () {
      final d = _docWithAtomicAfter(const InsertImageAction('img.png'));
      final editor = d.editor;
      editor.dispatch(SetSelectionAction(caret(d.paraId, 5)));
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, d.atomicId), isNull);
      expect(editor.selection.focus, createPosition(d.paraId, 5));
    });

    test('undo restores the deleted atomic block in one step', () {
      final d = _docWithAtomicAfter(const InsertImageAction('img.png'));
      final editor = d.editor;
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, d.atomicId), isNull);
      editor.dispatch(const UndoAction());
      final restored = getBlock(editor.document, d.paraId)!.nextSiblingId!;
      expect(getBlock(editor.document, restored)?.type, 'image');
    });

    test('undo restores the atomic block after Delete-forward in one step', () {
      final d = _docWithAtomicAfter(const InsertImageAction('img.png'));
      final editor = d.editor;
      editor.dispatch(SetSelectionAction(caret(d.paraId, 5)));
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, d.atomicId), isNull);
      editor.dispatch(const UndoAction());
      final restored = getBlock(editor.document, d.paraId)!.nextSiblingId!;
      expect(getBlock(editor.document, restored)?.type, 'image');
    });

    test('Backspace removes ONLY the immediate-predecessor atomic', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('above'));
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const InsertImageAction('B.png'));
      final imageB = getBlock(editor.document, paraId)!.nextSiblingId!;
      editor.dispatch(SetSelectionAction(caret(paraId, 5)));
      editor.dispatch(const InsertImageAction('A.png'));
      final imageA = getBlock(editor.document, paraId)!.nextSiblingId!;
      final trailingA = getBlock(editor.document, imageA)!.nextSiblingId!;
      expect(getBlock(editor.document, imageA)?.attrs['src'], 'A.png');
      expect(getBlock(editor.document, imageB)?.attrs['src'], 'B.png');
      expect(editor.selection.focus.blockId, trailingA);
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, imageA), isNull);
      expect(getBlock(editor.document, imageB)?.attrs['src'], 'B.png');
      expect(getBlock(editor.document, paraId)?.nextSiblingId, trailingA);
    });

    test('regression: Backspace at a normal paragraph start still MERGES', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('a'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('b'));
      final p1 = firstChildId(editor.document)!;
      final p2 = getBlock(editor.document, p1)!.nextSiblingId!;
      editor.dispatch(SetSelectionAction(caret(p2, 0)));
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, p1), isNull);
      expect(getBlock(editor.document, p2)?.prevSiblingId, isNull);
      expect(editor.selection.focus, createPosition(p2, 1));
    });
  });

  group('Delete / Backspace next to a table', () {
    test('Delete at the end of a NON-empty paragraph above a table: no-op', () {
      final editor = _at(
          _flow([
            const P('a', 'xy'),
            const Tbl('T', ['c1', 'c2']),
            const P('z')
          ]),
          'a',
          2);
      final before = editor.snapshot();
      editor.dispatch(const DeleteForwardAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });

    test('Delete in an EMPTY paragraph above a table removes it; caret to c1',
        () {
      final editor = _at(
          _flow([
            const P('a', 'xy'),
            const P('e'),
            const Tbl('T', ['c1', 'c2']),
            const P('z')
          ]),
          'e',
          0);
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, _b('e')), isNull);
      expect(_top(editor.document), ['a', 'T', 'z']);
      expect(editor.selection.focus, createPosition(_b('c1'), 0));
      expect(editor.selection.anchor, editor.selection.focus);
    });

    test('Backspace at the start of a NON-empty paragraph below a table: no-op',
        () {
      final editor = _at(
          _flow([
            const P('a'),
            const Tbl('T', ['c1', 'c2']),
            const P('z', 'zz')
          ]),
          'z',
          0);
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });

    test(
        'Backspace in an EMPTY paragraph below a table removes it; caret to '
        'the end of the last cell', () {
      final editor = _at(
          _flow([
            const P('a'),
            const Tbl('T', ['c1', 'c2']),
            const P('e'),
            const P('z', 'zz')
          ]),
          'e',
          0);
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, _b('e')), isNull);
      expect(_top(editor.document), ['a', 'T', 'z']);
      expect(editor.selection.focus, createPosition(_b('c2'), 0));
    });

    test(
        'Backspace in the EMPTY paragraph invariant I needs after a table '
        "(the flow's last) is a no-op", () {
      final editor = _at(
          _flow([
            const P('a'),
            const Tbl('T', ['c1']),
            const P('e')
          ]),
          'e',
          0);
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });
  });

  group("Delete / Backspace at a flow's ends and between paragraphs", () {
    test("Delete at the final ¶ of the flow is a no-op", () {
      final editor =
          _at(_flow([const P('a', 'xy'), const P('b', 'q')]), 'b', 1);
      final before = editor.snapshot();
      editor.dispatch(const DeleteForwardAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });

    test('Delete at (P, len) removes ¶P: the right paragraph survives', () {
      final editor =
          _at(_flow([const P('a', 'xy'), const P('b', 'q')]), 'a', 2);
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, _b('a')), isNull);
      final items = getBlock(editor.document, _b('b'))!.inlineContent!.items;
      expect(items.length, 1);
      expect((items.single as TextItem).text, 'xyq');
      expect(items.single.attrs, isEmpty);
      expect(editor.selection.focus, createPosition(_b('b'), 2));
    });
  });

  group('selecting exactly the ¶', () {
    test('(P, len)–(N, 0) copies as "\\n" and Delete merges', () {
      final document = _flow([const P('a', 'xy'), const P('b', 'q')]);
      final sel = span(_b('a'), 2, _b('b'), 0);
      expect(extractText(document, sel), '\n');
      final editor = createEditor(config, document: document, selection: sel);
      editor.dispatch(const DeleteBackwardAction());
      expect(_top(editor.document), ['b']);
      expect(getTextOf(editor.document, _b('b')), 'xyq');
      expect(editor.selection.focus, createPosition(_b('b'), 2));
    });
  });

  group('Delete next to an image (select-first)', () {
    test('Delete in an EMPTY paragraph above an image selects the image', () {
      final editor = _at(
          _flow(
              [const P('a', 'xy'), const P('e'), const Img('I'), const P('z')]),
          'e',
          0);
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, _b('e')), isNull);
      expect(getBlock(editor.document, _b('I'))?.type, 'image');
      expect(editor.selection.focus, createPosition(_b('I'), 0));
      expect(editor.selection.anchor, createPosition(_b('I'), 0));
    });
  });

  group('suggesting mode next to objects: a tracked ¶ deletion', () {
    final suggesting = suggestingConfig(config);

    test(
        'Delete in an EMPTY paragraph above a table keys its ¶; accept '
        'removes it, reject keeps it', () {
      Editor mk() => _at(
          _flow([
            const P('a', 'xy'),
            const P('e'),
            const Tbl('T', ['c1', 'c2']),
            const P('z')
          ]),
          'e',
          0);
      final next = mk()..setConfig(suggesting);
      next.dispatch(const DeleteForwardAction());
      expect(getBlock(next.document, _b('e'))?.breakSuggestion?.deletionId,
          isA<SuggestionId>());
      expect(_top(next.document), ['a', 'e', 'T', 'z']);
      expect(next.selection.focus, createPosition(_b('e'), 0));
      next.dispatch(const AcceptAllSuggestionsAction());
      expect(_top(next.document), ['a', 'T', 'z']);

      final again = mk()..setConfig(suggesting);
      again.dispatch(const DeleteForwardAction());
      again.dispatch(const RejectAllSuggestionsAction());
      expect(_top(again.document), ['a', 'e', 'T', 'z']);
      expect(getBlock(again.document, _b('e'))?.breakSuggestion, isNull);
    });

    test(
        'Backspace in an EMPTY paragraph below a table keys its own ¶; the '
        "required one (the flow's last) is a no-op", () {
      final editor = _at(
          _flow([
            const P('a'),
            const Tbl('T', ['c1', 'c2']),
            const P('e'),
            const P('z', 'zz')
          ]),
          'e',
          0)
        ..setConfig(suggesting);
      editor.dispatch(const DeleteBackwardAction());
      expect(getBlock(editor.document, _b('e'))?.breakSuggestion?.deletionId,
          isA<SuggestionId>());
      final required = _at(
          _flow([
            const P('a'),
            const Tbl('T', ['c1']),
            const P('e')
          ]),
          'e',
          0);
      final requiredDoc = required.document;
      required.setConfig(suggesting);
      required.dispatch(const DeleteBackwardAction());
      expect(identical(required.document, requiredDoc), isTrue);
    });

    test('Delete in an EMPTY paragraph above an image keys its ¶', () {
      final editor = _at(
          _flow([
            const P('a', 'x'),
            const P('e'),
            const Img('img'),
            const P('z')
          ]),
          'e',
          0)
        ..setConfig(suggesting);
      editor.dispatch(const DeleteForwardAction());
      expect(getBlock(editor.document, _b('e'))?.breakSuggestion?.deletionId,
          isA<SuggestionId>());
    });
  });

  group('DELETE_RANGE across a ¶', () {
    test('collapses the caret into the survivor R at the seam', () {
      final editor =
          _at(_flow([const P('a', 'Anna'), const P('b', 'Rosa')]), 'b', 1);
      editor.dispatch(DeleteRangeAction(span(_b('a'), 2, _b('b'), 1)));
      expect(getBlock(editor.document, _b('a')), isNull);
      expect(
          extractText(editor.document, span(_b('b'), 0, _b('b'), 5)), 'Anosa');
      expect(editor.selection.focus, createPosition(_b('b'), 2));
      expect(editor.selection.anchor, editor.selection.focus);
    });
  });
}
