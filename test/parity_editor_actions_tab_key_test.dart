// Parity port of (packages/core/src/editor/actions/):
//   tab-key.test.ts, insert-line-break.test.ts.
library;

import 'package:taleweaver/src/core/editor/coalesce_key.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart'
    show buildDocument, buildBlock, inlineContent, text;
import 'support/editor_actions_f1_helpers.dart';

const _p = BlockId('p');

State _paragraphDoc([Map<String, dynamic> attrs = const {}]) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        attrs: attrs,
        inlineContent: inlineContent([text('ab')]),
      ),
    ]);

/// A level-2 heading holding [t], caret at [offset].
(Editor, BlockId) _typed(String t, int offset) {
  final editor = createEditor(config);
  editor.dispatch(const SetHeadingLevelAction(2));
  editor.dispatch(InsertTextAction(t));
  final p = firstChildId(editor.document)!;
  editor.dispatch(SetSelectionAction(caret(p, offset)));
  return (editor, p);
}

void main() {
  group('INSERT_TAB action', () {
    test("INSERT_TAB inserts a 'tab' embed at the caret", () {
      final ed = createEditor(config,
          document: _paragraphDoc(), selection: caret(_p, 1));
      ed.dispatch(const InsertTabAction());
      final items = getBlock(ed.document, _p)!.inlineContent!.items;
      expect(
          items.any((it) => it is EmbedItem && it.embedType == 'tab'), isTrue);
      expect(items.whereType<TextItem>().map((t) => t.text).join(), 'ab');
    });

    test('places the caret just after the inserted tab', () {
      final ed = createEditor(config,
          document: _paragraphDoc(), selection: caret(_p, 1));
      ed.dispatch(const InsertTabAction());
      expect(ed.selection.anchor, createPosition(_p, 2));
      expect(ed.selection.focus, createPosition(_p, 2));
    });

    test("INSERT_TAB coalesces as 'command' (discrete undo)", () {
      expect(coalesceKeyOf(const InsertTabAction()), 'command');
    });
  });

  group('SET_TAB_STOPS action', () {
    test("sets the block's tabStops attr, preserving other attrs", () {
      final ed = createEditor(config,
          document: _paragraphDoc({'textAlign': 'center'}),
          selection: caret(_p, 0));
      const stop = TabStop(
          position: 72, alignment: TabAlignment.left, leader: LeaderStyle.none);
      ed.dispatch(const SetTabStopsAction('p', [stop]));
      final block = getBlock(ed.document, _p)!;
      final stops = block.attrs['tabStops'] as List;
      expect(stops, hasLength(1));
      final s = stops.single;
      if (s is TabStop) {
        expect((s.position, s.alignment, s.leader),
            (72, TabAlignment.left, LeaderStyle.none));
      } else {
        expect(s, {'position': 72, 'alignment': 'left', 'leader': 'none'});
      }
      expect(block.attrs['textAlign'], 'center');
    });

    test("SET_TAB_STOPS coalesces as 'command'", () {
      expect(coalesceKeyOf(const SetTabStopsAction('p', [])), 'command');
    });
  });

  group('INSERT_LINE_BREAK', () {
    test(
        'inserts a hard-break embed at the caret: no new paragraph, attrs '
        'unchanged, caret after it', () {
      final (editor, p) = _typed('abcd', 2);
      editor.dispatch(const InsertLineBreakAction());
      expect(bodyBlockIds(editor.document), [p]);
      final block = getBlock(editor.document, p)!;
      expect(block.type, 'heading');
      expect(block.attrs, {'level': 2});
      expect(itemKinds(editor.document, p), ['ab', hardBreakEmbedType, 'cd']);
      expect(editor.selection.focus, createPosition(p, 3));
      expect(
          extractText(
              editor.document, span(p, 0, p, 5), builtinEmbedSerializer),
          'ab\ncd');
    });

    test('replaces a selection (one undo step)', () {
      final (editor, p) = _typed('abcd', 1);
      editor.dispatch(SetSelectionAction(span(p, 1, p, 3)));
      editor.dispatch(const InsertLineBreakAction());
      expect(itemKinds(editor.document, p), ['a', hardBreakEmbedType, 'd']);
      expect(editor.selection.focus, createPosition(p, 2));
      editor.dispatch(const UndoAction());
      expect(getTextOf(editor.document, p), 'abcd');
    });

    test(
        'in suggesting mode the break is an inline insertion revision (view, '
        'accept / reject, own Backspace)', () {
      final suggesting = suggestingConfig(config);
      final (editor, p) = _typed('abcd', 2);
      editor.setConfig(suggesting);
      editor.dispatch(const InsertLineBreakAction());
      expect(bodyBlockIds(editor.document), [p]);
      final brk = getBlock(editor.document, p)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .first;
      final id = brk.attrs[insertionSuggestionAttr];
      expect(id, isA<String>());
      expect(
          getResolvedSuggestions(editor.document).any((s) =>
              s.id.value == id && s.kind == 'insertion' && s.author == 'alice'),
          isTrue);
      expect(editor.selection.focus, createPosition(p, 3));
      expect(
          extractText(editor.document, span(p, 0, p, 5), builtinEmbedSerializer,
              SuggestionView.originalView),
          'abcd');
      List<String> kinds(Editor e) =>
          itemKinds(e.document, firstChildId(e.document)!);
      editor.dispatch(const RejectAllSuggestionsAction());
      expect(kinds(editor), ['abcd']);

      final (again, _) = _typed('abcd', 2);
      again.setConfig(suggesting);
      again.dispatch(const InsertLineBreakAction());
      again.dispatch(const AcceptAllSuggestionsAction());
      expect(kinds(again), ['ab', hardBreakEmbedType, 'cd']);
      expect(getResolvedSuggestions(again.document), isEmpty);

      final (own, _) = _typed('abcd', 2);
      own.setConfig(suggesting);
      own.dispatch(const InsertLineBreakAction());
      own.dispatch(const DeleteBackwardAction());
      expect(kinds(own), ['abcd']);
    });

    test(
        'in suggesting mode over a selection: the break is inserted and the '
        'selection struck, one undo step', () {
      final (editor, p) = _typed('abcd', 1);
      editor.dispatch(SetSelectionAction(span(p, 1, p, 3)));
      editor.setConfig(suggestingConfig(config));
      editor.dispatch(const InsertLineBreakAction());
      expect(
          getResolvedSuggestions(editor.document).map((s) => s.kind).toList()
            ..sort(),
          ['deletion', 'insertion']);
      expect(
          extractText(editor.document, span(p, 0, p, 5), builtinEmbedSerializer,
              SuggestionView.finalView),
          'a\nd');
      expect(editor.selection.focus, createPosition(p, 2));
      editor.dispatch(const UndoAction());
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });
  });
}
