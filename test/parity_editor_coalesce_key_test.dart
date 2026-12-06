// Parity port of `editor/coalesce-key.test.ts`, `editor/last-dirty-ids.test.ts`
// and `editor/undo-coalescing.test.ts`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/coalesce_key.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/tw_undo_manager.dart';

import 'support/editor_core_helpers.dart';

const _b = BlockId('b');

class _Clock {
  int t = 0;
  int now() => t;
  void advance(int ms) => t += ms;
}

String _textOf(Editor editor) {
  final id = firstChildId(editor.document);
  return id == null ? '' : getTextOf(editor.document, id);
}

int _undoAll(Editor editor) {
  var n = 0;
  while (editor.history.canUndo) {
    editor.dispatch(const UndoAction());
    n++;
    if (n > 5) break;
  }
  return n;
}

void main() {
  group('coalesceKeyOf', () {
    test('classifies text editing', () {
      expect(coalesceKeyOf(const InsertTextAction('a')), 'insert');
      expect(coalesceKeyOf(const DeleteBackwardAction()), 'delete');
      expect(coalesceKeyOf(const DeleteForwardAction()), 'delete');
      expect(coalesceKeyOf(const DeleteWordAction('backward')), 'delete');
      expect(coalesceKeyOf(DeleteRangeAction(caret(_b, 0))), 'delete');
    });

    test('PASTE stays a discrete (non-coalescing) unit after widening', () {
      expect(coalesceKeyOf(const PasteAction(html: '<p>x</p>')), 'command');
      expect(
          coalesceKeyOf(
              const PasteAction(clip: 'abc', html: '<p>x</p>', text: 'x')),
          'command');
      expect(coalesceKeyOf(const PasteAction()), 'command');
    });

    test('classifies discrete commands', () {
      const commands = <EditorAction>[
        SplitNodeAction(),
        PasteAction(text: 'x'),
        ToggleStyleAction('bold'),
        SetLinkAction('https://example.com'),
        SetTextColorAction('#111111'),
        SetHighlightAction('#ff0'),
        SetFontSizeAction(14),
        SetFontFamilyAction('Serif'),
        ClearFormattingAction(),
        IndentAction(),
        OutdentAction(),
        SetBlockTypeAction('heading'),
        ToggleListAction('ordered'),
        InsertNodeAction(BlockInit(type: 'paragraph')),
        SectionBreakAction(),
        ToggleSectionLandscapeAction(),
        InsertHeaderAction(),
        InsertFooterAction(),
        InsertFootnoteAction(),
        SetFootnotePolicyAction(reset: 'restart-per-page'),
        SetLineSpacingAction(1.5),
        SetParagraphSpacingAction('before', 8),
        SetTextAlignAction('center'),
      ];
      for (final a in commands) {
        expect(coalesceKeyOf(a), 'command', reason: '$a');
      }
    });

    test('classifies selection-break actions', () {
      expect(
          coalesceKeyOf(const MoveWordAction('backward')), 'selection-break');
      expect(coalesceKeyOf(const MoveDocumentBoundaryAction('end')),
          'selection-break');
      expect(
          coalesceKeyOf(SetSelectionAction(caret(_b, 0))), 'selection-break');
      expect(
          coalesceKeyOf(const ExpandWordAction('backward')), 'selection-break');
      expect(coalesceKeyOf(const ExpandDocumentBoundaryAction('start')),
          'selection-break');
      expect(coalesceKeyOf(const SelectAllAction()), 'selection-break');
      expect(coalesceKeyOf(const UndoAction()), 'selection-break');
      expect(coalesceKeyOf(const RedoAction()), 'selection-break');
    });

    test('classifies inert actions', () {
      expect(coalesceKeyOf(const SetContainerWidthAction(800)), 'inert');
    });
  });

  group('Editor.lastDirtyIds', () {
    test(
        'a mutating action (INSERT_TEXT) records a non-empty set containing '
        'the edited block', () {
      final editor = createEditor(config);
      final blockId = firstChildId(editor.document)!;
      editor.dispatch(const InsertTextAction('x'));
      final dirty = editor.lastDirtyIds;
      expect(dirty, isNotNull);
      expect(dirty!, isNotEmpty);
      expect(dirty.contains(blockId), isTrue);
    });

    test('a standalone SET_SELECTION yields null (no incremental hint)', () {
      final editor = createEditor(config);
      final blockId = firstChildId(editor.document)!;
      editor.dispatch(SetSelectionAction(caret(blockId, 0)));
      expect(editor.lastDirtyIds, isNull);
    });

    test(
        'entry-clears stale dirty ids: a SET_SELECTION after an INSERT_TEXT '
        'yields null, not the inherited set', () {
      final editor = createEditor(config);
      final blockId = firstChildId(editor.document)!;
      editor.dispatch(const InsertTextAction('x'));
      expect(editor.lastDirtyIds, isNotNull);
      editor.dispatch(SetSelectionAction(caret(blockId, 1)));
      expect(editor.lastDirtyIds, isNull);
    });
  });

  group('undo coalescing through the reducer (#420)', () {
    EditorConfig cfg(_Clock c) => configWith(now: c.now);

    test(
        'coalesce by time: 3 INSERT_TEXT within the window → ONE undo '
        'restores pre-run state', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(10);
      editor.dispatch(const InsertTextAction('b'));
      clock.advance(10);
      editor.dispatch(const InsertTextAction('c'));
      expect(_textOf(editor), 'abc');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
      expect(editor.history.canUndo, isFalse);
    });

    test(
        'pause splits: 2 INSERT_TEXT with clock advanced ≥ window between → '
        'two undo entries', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(TwUndoManager.defaultCoalesceTimeoutMs);
      editor.dispatch(const InsertTextAction('b'));
      expect(_textOf(editor), 'ab');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), 'a');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
    });

    test(
        'kind switch: INSERT run then DELETE_BACKWARD run (<window) → undo#1 '
        'reverses deletes, undo#2 reverses inserts', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      clock.advance(5);
      editor.dispatch(const DeleteBackwardAction());
      clock.advance(5);
      editor.dispatch(const DeleteBackwardAction());
      expect(_textOf(editor), '');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), 'ab');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
      expect(editor.history.canUndo, isFalse);
    });

    test(
        'command breaks: type / SPLIT_NODE / type (<window) → three undo '
        'entries; a 2nd consecutive SPLIT_NODE is its own entry', () {
      final clock = _Clock();
      var editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(5);
      editor.dispatch(const SplitNodeAction());
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      expect(_undoAll(editor), 3);

      editor = createEditor(cfg(clock));
      editor.dispatch(const SplitNodeAction());
      clock.advance(5);
      editor.dispatch(const SplitNodeAction());
      expect(_undoAll(editor), 2);
    });

    test('formatting breaks: type / TOGGLE_STYLE bold / type → three entries',
        () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      final id = firstChildId(editor.document)!;
      clock.advance(5);
      editor.dispatch(SetSelectionAction(span(id, 0, id, 1)));
      clock.advance(5);
      editor.dispatch(const ToggleStyleAction('bold'));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      expect(_undoAll(editor), 3);
    });

    test('selection jump breaks: type / SET_SELECTION / type → two entries',
        () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(5);
      editor.dispatch(
          SetSelectionAction(caret(editor.selection.focus.blockId, 0)));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      expect(_textOf(editor), 'ba');
      expect(_undoAll(editor), 2);
    });

    test(
        'selection jump breaks via SET_SELECTION too: type / SET_SELECTION / '
        'type → two entries', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      final id = firstChildId(editor.document)!;
      clock.advance(5);
      editor.dispatch(SetSelectionAction(caret(id, 0)));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      expect(_undoAll(editor), 2);
    });

    test(
        'coalesced selection meta: undo restores caret BEFORE the first '
        'keystroke, redo restores AFTER the last', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      editor.dispatch(const UndoAction());
      expect(editor.selection.focus.offset, 0);
      editor.dispatch(const RedoAction());
      expect(editor.selection.focus.offset, 2);
    });

    test(
        'undo then type: UNDO then INSERT_TEXT → the new typing is a fresh '
        'entry', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const InsertTextAction('a'));
      clock.advance(5);
      editor.dispatch(const InsertTextAction('b'));
      expect(_textOf(editor), 'ab');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
      clock.advance(5);
      editor.dispatch(const InsertTextAction('c'));
      expect(_textOf(editor), 'c');
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
      expect(editor.history.canUndo, isFalse);
    });

    test(
        'no-op backstop: a no-op committing action produces no undo entry '
        '(only the boundary advances)', () {
      final clock = _Clock();
      final editor = createEditor(cfg(clock));
      editor.dispatch(const OutdentAction());
      expect(editor.history.canUndo, isFalse);
    });

    test(
        'defaults to Date.now when config.now is absent (still coalesces a '
        'fast burst)', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('x'));
      editor.dispatch(const InsertTextAction('y'));
      editor.dispatch(const UndoAction());
      expect(_textOf(editor), '');
    });
  });
}
