// Port of `packages/print/src/key-handler.test.ts`.
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/print/key_handler.dart';
import 'package:test/test.dart';

PrintKeyEvent key(
  String key, {
  String code = '',
  bool ctrlKey = false,
  bool metaKey = false,
  bool altKey = false,
  bool shiftKey = false,
  bool altGraph = false,
}) =>
    PrintKeyEvent(
      key: key,
      code: code,
      ctrlKey: ctrlKey,
      metaKey: metaKey,
      altKey: altKey,
      shiftKey: shiftKey,
      altGraph: altGraph,
    );

/// Shorthand for an expected core-action result.
KeyResult act(EditorAction action) => ActionKeyResult(action);

void main() {
  group('mapKeyEvent', () {
    test('returns null for printable characters (handled by textarea input)',
        () {
      expect(mapKeyEvent(key('a')), isNull);
      expect(mapKeyEvent(key(' ')), isNull);
      expect(mapKeyEvent(key('Z')), isNull);
    });

    test('maps Backspace to DELETE_BACKWARD', () {
      expect(mapKeyEvent(key('Backspace')), act(const DeleteBackwardAction()));
      expect(mapKeyEvent(key('Backspace'))!.type, 'DELETE_BACKWARD');
    });

    test('maps Enter to SPLIT_NODE', () {
      expect(mapKeyEvent(key('Enter')), act(const SplitNodeAction()));
    });

    test('maps Shift+Enter to INSERT_LINE_BREAK', () {
      expect(mapKeyEvent(key('Enter', shiftKey: true)),
          act(const InsertLineBreakAction()));
    });

    test('maps ArrowLeft to MOVE_CURSOR backward', () {
      final r = mapKeyEvent(key('ArrowLeft'));
      expect(r, const MoveCursorIntent('backward'));
      expect(r!.type, 'MOVE_CURSOR');
      expect(isNavIntent(r), isTrue);
    });

    test('maps ArrowRight to MOVE_CURSOR forward', () {
      expect(mapKeyEvent(key('ArrowRight')), const MoveCursorIntent('forward'));
    });

    test('maps Alt+ArrowLeft to MOVE_WORD backward', () {
      final r = mapKeyEvent(key('ArrowLeft', altKey: true));
      expect(r, act(const MoveWordAction('backward')));
      expect(isNavIntent(r!), isFalse);
    });

    test('maps Ctrl+ArrowRight to MOVE_WORD forward', () {
      expect(mapKeyEvent(key('ArrowRight', ctrlKey: true)),
          act(const MoveWordAction('forward')));
    });

    test('maps Cmd+Z to UNDO (macOS)', () {
      expect(mapKeyEvent(key('z', metaKey: true)), act(const UndoAction()));
    });

    test('maps Ctrl+Z to UNDO', () {
      expect(mapKeyEvent(key('z', ctrlKey: true)), act(const UndoAction()));
    });

    test('maps Cmd+Shift+Z to REDO (macOS)', () {
      expect(mapKeyEvent(key('z', metaKey: true, shiftKey: true)),
          act(const RedoAction()));
    });

    test('maps Ctrl+Shift+Z to REDO', () {
      expect(mapKeyEvent(key('z', ctrlKey: true, shiftKey: true)),
          act(const RedoAction()));
      // Real browsers report the SHIFTED key "Z" (uppercase) when Shift is
      // held — the chord must still map (case-normalization guard).
      expect(mapKeyEvent(key('Z', ctrlKey: true, shiftKey: true)),
          act(const RedoAction()));
    });

    test('maps the real-browser uppercase Ctrl+Shift+X to strikethrough', () {
      expect(mapKeyEvent(key('X', ctrlKey: true, shiftKey: true)),
          act(const ToggleStyleAction('strikethrough')));
      expect(mapKeyEvent(key('X', metaKey: true, shiftKey: true)),
          act(const ToggleStyleAction('strikethrough')));
    });

    test('maps the real-browser uppercase Ctrl+Shift+L/E/R/J to alignment', () {
      expect(mapKeyEvent(key('L', ctrlKey: true, shiftKey: true)),
          act(const SetTextAlignAction('start')));
      expect(mapKeyEvent(key('E', ctrlKey: true, shiftKey: true)),
          act(const SetTextAlignAction('center')));
      expect(mapKeyEvent(key('R', metaKey: true, shiftKey: true)),
          act(const SetTextAlignAction('end')));
      expect(mapKeyEvent(key('J', ctrlKey: true, shiftKey: true)),
          act(const SetTextAlignAction('justify')));
    });

    test('does not map the alignment letters without the modifier+shift', () {
      expect(mapKeyEvent(key('l')), isNull);
      expect(mapKeyEvent(key('L', shiftKey: true)), isNull);
      expect(mapKeyEvent(key('j', ctrlKey: true)), isNull);
    });

    test('maps Ctrl/Cmd+Alt+0..6 (by code) to block-type shortcuts', () {
      // Uses code (not key) — a digit under AltGr is layout-dependent.
      expect(mapKeyEvent(key('0', code: 'Digit0', ctrlKey: true, altKey: true)),
          act(const SetBlockTypeAction('paragraph')));
      // TS: SET_BLOCK_TYPE heading { level: n } → Dart SetHeadingLevelAction.
      expect(mapKeyEvent(key('1', code: 'Digit1', ctrlKey: true, altKey: true)),
          act(const SetHeadingLevelAction(1)));
      expect(mapKeyEvent(key('§', code: 'Digit6', metaKey: true, altKey: true)),
          act(const SetHeadingLevelAction(6)));
    });

    test(
        'does NOT fire the block-type chord when AltGraph is active '
        '(AltGr+digit passes through)', () {
      expect(
          mapKeyEvent(key('#',
              code: 'Digit3', ctrlKey: true, altKey: true, altGraph: true)),
          isNull);
    });

    test('maps Ctrl/Cmd+Shift+7|8 (by code) to list shortcuts', () {
      expect(
          mapKeyEvent(key('&', code: 'Digit7', ctrlKey: true, shiftKey: true)),
          act(const ToggleListAction('ordered')));
      expect(
          mapKeyEvent(key('*', code: 'Digit8', metaKey: true, shiftKey: true)),
          act(const ToggleListAction('unordered')));
    });

    test(
        'does not fire block-type/list digit shortcuts without the right '
        'modifiers', () {
      expect(mapKeyEvent(key('1', code: 'Digit1')), isNull);
      expect(mapKeyEvent(key('1', code: 'Digit1', ctrlKey: true)), isNull);
      expect(mapKeyEvent(key('7', code: 'Digit7', ctrlKey: true)), isNull);
      expect(mapKeyEvent(key('9', code: 'Digit9', ctrlKey: true, altKey: true)),
          isNull);
    });

    test('maps Ctrl+Y to REDO', () {
      expect(mapKeyEvent(key('y', ctrlKey: true)), act(const RedoAction()));
    });

    test('returns null for Ctrl+printable (non-shortcut)', () {
      expect(mapKeyEvent(key('x', ctrlKey: true)), isNull);
    });

    test('returns null for Meta+printable (non-shortcut)', () {
      expect(mapKeyEvent(key('x', metaKey: true)), isNull);
    });

    test('returns null for unrecognized keys', () {
      expect(mapKeyEvent(key('F1')), isNull);
    });

    test('maps Escape to ESCAPE, with any modifiers, as digital does', () {
      expect(mapKeyEvent(key('Escape')), act(const EscapeAction()));
      expect(mapKeyEvent(key('Escape', shiftKey: true)),
          act(const EscapeAction()));
    });

    // --- Delete forward ---

    test('maps Delete to DELETE_FORWARD', () {
      expect(mapKeyEvent(key('Delete')), act(const DeleteForwardAction()));
    });

    // --- Selection expansion (Shift+Arrow) ---

    test('maps Shift+ArrowRight to EXPAND_SELECTION forward', () {
      expect(mapKeyEvent(key('ArrowRight', shiftKey: true)),
          const ExpandSelectionIntent('forward'));
    });

    test('maps Shift+ArrowLeft to EXPAND_SELECTION backward', () {
      expect(mapKeyEvent(key('ArrowLeft', shiftKey: true)),
          const ExpandSelectionIntent('backward'));
    });

    test('maps Shift+Ctrl+ArrowRight to EXPAND_WORD forward', () {
      expect(mapKeyEvent(key('ArrowRight', shiftKey: true, ctrlKey: true)),
          act(const ExpandWordAction('forward')));
    });

    test('maps Shift+Alt+ArrowLeft to EXPAND_WORD backward', () {
      expect(mapKeyEvent(key('ArrowLeft', shiftKey: true, altKey: true)),
          act(const ExpandWordAction('backward')));
    });

    // --- Vertical arrows ---

    test('maps ArrowUp to MOVE_LINE up', () {
      expect(mapKeyEvent(key('ArrowUp')), const MoveLineIntent('up'));
    });

    test('maps ArrowDown to MOVE_LINE down', () {
      expect(mapKeyEvent(key('ArrowDown')), const MoveLineIntent('down'));
    });

    test('maps Shift+ArrowUp to EXPAND_LINE up', () {
      expect(mapKeyEvent(key('ArrowUp', shiftKey: true)),
          const ExpandLineIntent('up'));
    });

    test('maps Shift+ArrowDown to EXPAND_LINE down', () {
      expect(mapKeyEvent(key('ArrowDown', shiftKey: true)),
          const ExpandLineIntent('down'));
    });

    // --- Text styling shortcuts ---

    test('maps Cmd+B to TOGGLE_STYLE bold', () {
      expect(mapKeyEvent(key('b', metaKey: true)),
          act(const ToggleStyleAction('bold')));
    });

    test('maps Ctrl+B to TOGGLE_STYLE bold', () {
      expect(mapKeyEvent(key('b', ctrlKey: true)),
          act(const ToggleStyleAction('bold')));
    });

    test('maps Cmd+I to TOGGLE_STYLE italic', () {
      expect(mapKeyEvent(key('i', metaKey: true)),
          act(const ToggleStyleAction('italic')));
    });

    test('maps Cmd+Shift+X to TOGGLE_STYLE strikethrough', () {
      expect(mapKeyEvent(key('x', metaKey: true, shiftKey: true)),
          act(const ToggleStyleAction('strikethrough')));
    });

    test('maps Ctrl+Shift+X to TOGGLE_STYLE strikethrough', () {
      expect(mapKeyEvent(key('x', ctrlKey: true, shiftKey: true)),
          act(const ToggleStyleAction('strikethrough')));
    });

    test('maps Cmd+U to TOGGLE_STYLE underline', () {
      expect(mapKeyEvent(key('u', metaKey: true)),
          act(const ToggleStyleAction('underline')));
    });

    test(r'maps Ctrl+\ to CLEAR_FORMATTING', () {
      expect(mapKeyEvent(key(r'\', ctrlKey: true)),
          act(const ClearFormattingAction()));
    });

    test(r'maps Cmd+\ to CLEAR_FORMATTING (macOS)', () {
      expect(mapKeyEvent(key(r'\', metaKey: true)),
          act(const ClearFormattingAction()));
    });

    test('returns null for a bare backslash (no modifier)', () {
      expect(mapKeyEvent(key(r'\')), isNull);
    });

    // --- Printable chars with shift should still insert ---

    test('returns null for Shift+letter (handled by textarea input)', () {
      expect(mapKeyEvent(key('A', shiftKey: true)), isNull);
    });

    // --- Select all ---

    test('maps Cmd+A to SELECT_ALL', () {
      expect(
          mapKeyEvent(key('a', metaKey: true)), act(const SelectAllAction()));
    });

    test('maps Ctrl+A to SELECT_ALL', () {
      expect(
          mapKeyEvent(key('a', ctrlKey: true)), act(const SelectAllAction()));
    });

    // --- Home / End ---

    test('maps Home to MOVE_LINE_BOUNDARY start', () {
      expect(mapKeyEvent(key('Home')), const MoveLineBoundaryIntent('start'));
    });

    test('maps End to MOVE_LINE_BOUNDARY end', () {
      expect(mapKeyEvent(key('End')), const MoveLineBoundaryIntent('end'));
    });

    test('maps Shift+Home to EXPAND_LINE_BOUNDARY start', () {
      expect(mapKeyEvent(key('Home', shiftKey: true)),
          const ExpandLineBoundaryIntent('start'));
    });

    test('maps Shift+End to EXPAND_LINE_BOUNDARY end', () {
      expect(mapKeyEvent(key('End', shiftKey: true)),
          const ExpandLineBoundaryIntent('end'));
    });

    test('maps Ctrl+Home to MOVE_DOCUMENT_BOUNDARY start', () {
      expect(mapKeyEvent(key('Home', ctrlKey: true)),
          act(const MoveDocumentBoundaryAction('start')));
    });

    test('maps Ctrl+End to MOVE_DOCUMENT_BOUNDARY end', () {
      expect(mapKeyEvent(key('End', ctrlKey: true)),
          act(const MoveDocumentBoundaryAction('end')));
    });

    test('maps Shift+Ctrl+Home to EXPAND_DOCUMENT_BOUNDARY start', () {
      expect(mapKeyEvent(key('Home', shiftKey: true, ctrlKey: true)),
          act(const ExpandDocumentBoundaryAction('start')));
    });

    test('maps Shift+Ctrl+End to EXPAND_DOCUMENT_BOUNDARY end', () {
      expect(mapKeyEvent(key('End', shiftKey: true, ctrlKey: true)),
          act(const ExpandDocumentBoundaryAction('end')));
    });

    // --- Cmd+Home / Cmd+End (Mac convention — should match Ctrl) ---

    test('maps Cmd+Home to MOVE_DOCUMENT_BOUNDARY start (Mac, #174)', () {
      expect(mapKeyEvent(key('Home', metaKey: true)),
          act(const MoveDocumentBoundaryAction('start')));
    });

    test('maps Cmd+End to MOVE_DOCUMENT_BOUNDARY end (Mac, #174)', () {
      expect(mapKeyEvent(key('End', metaKey: true)),
          act(const MoveDocumentBoundaryAction('end')));
    });

    test('maps Shift+Cmd+Home to EXPAND_DOCUMENT_BOUNDARY start (Mac, #174)',
        () {
      expect(mapKeyEvent(key('Home', shiftKey: true, metaKey: true)),
          act(const ExpandDocumentBoundaryAction('start')));
    });

    test('maps Shift+Cmd+End to EXPAND_DOCUMENT_BOUNDARY end (Mac, #174)', () {
      expect(mapKeyEvent(key('End', shiftKey: true, metaKey: true)),
          act(const ExpandDocumentBoundaryAction('end')));
    });

    // --- Cmd+Arrow (Mac line/document boundary) ---

    test('maps Cmd+ArrowLeft to MOVE_LINE_BOUNDARY start (Mac)', () {
      expect(mapKeyEvent(key('ArrowLeft', metaKey: true)),
          const MoveLineBoundaryIntent('start'));
    });

    test('maps Cmd+ArrowRight to MOVE_LINE_BOUNDARY end (Mac)', () {
      expect(mapKeyEvent(key('ArrowRight', metaKey: true)),
          const MoveLineBoundaryIntent('end'));
    });

    test('maps Shift+Cmd+ArrowLeft to EXPAND_LINE_BOUNDARY start (Mac)', () {
      expect(mapKeyEvent(key('ArrowLeft', shiftKey: true, metaKey: true)),
          const ExpandLineBoundaryIntent('start'));
    });

    test('maps Shift+Cmd+ArrowRight to EXPAND_LINE_BOUNDARY end (Mac)', () {
      expect(mapKeyEvent(key('ArrowRight', shiftKey: true, metaKey: true)),
          const ExpandLineBoundaryIntent('end'));
    });

    test('maps Cmd+ArrowUp to MOVE_DOCUMENT_BOUNDARY start (Mac)', () {
      expect(mapKeyEvent(key('ArrowUp', metaKey: true)),
          act(const MoveDocumentBoundaryAction('start')));
    });

    test('maps Cmd+ArrowDown to MOVE_DOCUMENT_BOUNDARY end (Mac)', () {
      expect(mapKeyEvent(key('ArrowDown', metaKey: true)),
          act(const MoveDocumentBoundaryAction('end')));
    });

    test('maps Shift+Cmd+ArrowUp to EXPAND_DOCUMENT_BOUNDARY start (Mac)', () {
      expect(mapKeyEvent(key('ArrowUp', shiftKey: true, metaKey: true)),
          act(const ExpandDocumentBoundaryAction('start')));
    });

    test('maps Shift+Cmd+ArrowDown to EXPAND_DOCUMENT_BOUNDARY end (Mac)', () {
      expect(mapKeyEvent(key('ArrowDown', shiftKey: true, metaKey: true)),
          act(const ExpandDocumentBoundaryAction('end')));
    });

    // --- Delete word ---

    test('maps Alt+Backspace to DELETE_WORD backward', () {
      expect(mapKeyEvent(key('Backspace', altKey: true)),
          act(const DeleteWordAction('backward')));
    });

    test('maps Ctrl+Backspace to DELETE_WORD backward', () {
      expect(mapKeyEvent(key('Backspace', ctrlKey: true)),
          act(const DeleteWordAction('backward')));
    });

    test('maps Alt+Delete to DELETE_WORD forward', () {
      expect(mapKeyEvent(key('Delete', altKey: true)),
          act(const DeleteWordAction('forward')));
    });

    test('maps Ctrl+Delete to DELETE_WORD forward', () {
      expect(mapKeyEvent(key('Delete', ctrlKey: true)),
          act(const DeleteWordAction('forward')));
    });

    // --- Delete to line start ---

    test('maps Cmd+Backspace to DELETE_LINE', () {
      final r = mapKeyEvent(key('Backspace', metaKey: true));
      expect(r, const DeleteLineIntent());
      expect(r!.type, 'DELETE_LINE');
      expect(isNavIntent(r), isTrue);
    });

    // --- Tab / Shift+Tab list nesting (context-sensitive, #L16) ---

    test('maps Tab in a list-item to LIST_INDENT', () {
      expect(mapKeyEvent(key('Tab'), const KeyContext(inListItem: true)),
          act(const ListIndentAction()));
    });

    test('maps Shift+Tab in a list-item to LIST_OUTDENT', () {
      expect(
          mapKeyEvent(
              key('Tab', shiftKey: true), const KeyContext(inListItem: true)),
          act(const ListOutdentAction()));
    });

    test('maps Tab outside a list-item to INSERT_TAB', () {
      expect(mapKeyEvent(key('Tab'), const KeyContext(inListItem: false)),
          act(const InsertTabAction()));
      expect(mapKeyEvent(key('Tab')), act(const InsertTabAction()));
    });

    test('leaves Shift+Tab unmapped outside a list-item', () {
      expect(
          mapKeyEvent(
              key('Tab', shiftKey: true), const KeyContext(inListItem: false)),
          isNull);
      expect(mapKeyEvent(key('Tab', shiftKey: true)), isNull);
    });
  });

  group('NavIntent bridge (Dart-only)', () {
    test('every nav intent but DELETE_LINE maps onto a NavKeyEvent', () {
      final move = const MoveCursorIntent('backward').toNavKeyEvent();
      expect(move.key, 'ArrowLeft');
      expect(move.shiftKey, isFalse);
      final expand = const ExpandSelectionIntent('forward').toNavKeyEvent();
      expect(expand.key, 'ArrowRight');
      expect(expand.shiftKey, isTrue);
      expect(const MoveLineIntent('up').toNavKeyEvent().key, 'ArrowUp');
      final el = const ExpandLineIntent('down').toNavKeyEvent();
      expect([el.key, el.shiftKey], ['ArrowDown', true]);
      expect(const MoveLineBoundaryIntent('end').toNavKeyEvent().key, 'End');
      final eb = const ExpandLineBoundaryIntent('start').toNavKeyEvent();
      expect([eb.key, eb.shiftKey], ['Home', true]);
      expect(const DeleteLineIntent().toNavKeyEvent(), isNull);
    });

    test('action results expose the TS discriminator', () {
      expect(mapKeyEvent(key('z', ctrlKey: true))!.type, 'UNDO');
      expect(mapKeyEvent(key('Home', ctrlKey: true))!.type,
          'MOVE_DOCUMENT_BOUNDARY');
      final r = mapKeyEvent(key('b', ctrlKey: true))! as ActionKeyResult;
      expect(r.action, isA<ToggleStyleAction>());
      expect((r.action as ToggleStyleAction).style, 'bold');
    });
  });
}
