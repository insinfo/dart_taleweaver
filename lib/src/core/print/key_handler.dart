/// Print-backend keymap: maps a platform-agnostic key event to a geometry-free
/// core [EditorAction] or a geometric [NavIntent].
///
/// Pure Dart (no `package:web`): hosts translate their native keyboard event
/// into a [PrintKeyEvent] value.
///
/// Port of `packages/print/src/key-handler.ts`.
library;

import '../editor/editor_action.dart';
import 'nav/nav_intent.dart';

/// Platform-agnostic snapshot of a `keydown` event.
///
/// Mirrors the subset of DOM `KeyboardEvent` that [mapKeyEvent] reads:
/// [key] (the layout-dependent, SHIFTED value), [code] (the physical key,
/// e.g. `"Digit3"`), the four modifier flags, and [altGraph] — the result of
/// `getModifierState("AltGraph")`.
class PrintKeyEvent {
  final String key;
  final String code;
  final bool ctrlKey;
  final bool metaKey;
  final bool altKey;
  final bool shiftKey;

  /// True when AltGr is active (`getModifierState("AltGraph")`). On
  /// Windows/EU layouts AltGr is ALSO reported as `ctrlKey + altKey`.
  final bool altGraph;

  const PrintKeyEvent({
    required this.key,
    this.code = '',
    this.ctrlKey = false,
    this.metaKey = false,
    this.altKey = false,
    this.shiftKey = false,
    this.altGraph = false,
  });

  @override
  String toString() => 'PrintKeyEvent(key: $key, code: $code, '
      'ctrl: $ctrlKey, meta: $metaKey, alt: $altKey, shift: $shiftKey, '
      'altGraph: $altGraph)';
}

/// The key map's result: a geometry-free core [EditorAction]
/// ([ActionKeyResult]) OR a geometric [NavIntent] the controller resolves
/// against the laid-out pages before dispatching a selection / delete action
/// to core (the nav handlers live in the backend, not core's reducer).
///
/// TS models this as the union `EditorAction | NavIntent`; Dart's
/// [EditorAction] is sealed, so the action case is wrapped.
sealed class KeyResult {
  const KeyResult();

  /// The TS discriminator (`"UNDO"`, `"MOVE_CURSOR"`, …). For an
  /// [ActionKeyResult] it is derived from the wrapped action's class.
  String get type;
}

/// A [KeyResult] that dispatches straight to core.
final class ActionKeyResult extends KeyResult {
  final EditorAction action;
  const ActionKeyResult(this.action);

  @override
  String get type => _actionType(action);

  @override
  bool operator ==(Object other) =>
      other is ActionKeyResult && _sameAction(action, other.action);

  @override
  int get hashCode => Object.hash(type, _actionPayload(action));

  @override
  String toString() => 'ActionKeyResult($type ${_actionPayload(action)})';
}

/// A geometric navigation intent (the seven TS `NavIntent` variants).
sealed class NavIntent extends KeyResult {
  const NavIntent();

  /// The equivalent [NavKeyEvent] for the existing [resolveNavIntent]
  /// resolver, or `null` when it has no resolver there ([DeleteLineIntent]).
  NavKeyEvent? toNavKeyEvent();
}

/// `MOVE_CURSOR` — `direction` is `'forward'` or `'backward'`.
final class MoveCursorIntent extends NavIntent {
  final String direction;
  const MoveCursorIntent(this.direction);
  @override
  String get type => 'MOVE_CURSOR';
  @override
  NavKeyEvent toNavKeyEvent() =>
      NavKeyEvent(key: direction == 'backward' ? 'ArrowLeft' : 'ArrowRight');
  @override
  bool operator ==(Object other) =>
      other is MoveCursorIntent && other.direction == direction;
  @override
  int get hashCode => Object.hash(type, direction);
  @override
  String toString() => 'MoveCursorIntent($direction)';
}

/// `EXPAND_SELECTION` — `direction` is `'forward'` or `'backward'`.
final class ExpandSelectionIntent extends NavIntent {
  final String direction;
  const ExpandSelectionIntent(this.direction);
  @override
  String get type => 'EXPAND_SELECTION';
  @override
  NavKeyEvent toNavKeyEvent() => NavKeyEvent(
      key: direction == 'backward' ? 'ArrowLeft' : 'ArrowRight',
      shiftKey: true);
  @override
  bool operator ==(Object other) =>
      other is ExpandSelectionIntent && other.direction == direction;
  @override
  int get hashCode => Object.hash(type, direction);
  @override
  String toString() => 'ExpandSelectionIntent($direction)';
}

/// `MOVE_LINE` — `direction` is `'up'` or `'down'`.
final class MoveLineIntent extends NavIntent {
  final String direction;
  const MoveLineIntent(this.direction);
  @override
  String get type => 'MOVE_LINE';
  @override
  NavKeyEvent toNavKeyEvent() =>
      NavKeyEvent(key: direction == 'up' ? 'ArrowUp' : 'ArrowDown');
  @override
  bool operator ==(Object other) =>
      other is MoveLineIntent && other.direction == direction;
  @override
  int get hashCode => Object.hash(type, direction);
  @override
  String toString() => 'MoveLineIntent($direction)';
}

/// `EXPAND_LINE` — `direction` is `'up'` or `'down'`.
final class ExpandLineIntent extends NavIntent {
  final String direction;
  const ExpandLineIntent(this.direction);
  @override
  String get type => 'EXPAND_LINE';
  @override
  NavKeyEvent toNavKeyEvent() => NavKeyEvent(
      key: direction == 'up' ? 'ArrowUp' : 'ArrowDown', shiftKey: true);
  @override
  bool operator ==(Object other) =>
      other is ExpandLineIntent && other.direction == direction;
  @override
  int get hashCode => Object.hash(type, direction);
  @override
  String toString() => 'ExpandLineIntent($direction)';
}

/// `MOVE_LINE_BOUNDARY` — `boundary` is `'start'` or `'end'`.
final class MoveLineBoundaryIntent extends NavIntent {
  final String boundary;
  const MoveLineBoundaryIntent(this.boundary);
  @override
  String get type => 'MOVE_LINE_BOUNDARY';
  @override
  NavKeyEvent toNavKeyEvent() =>
      NavKeyEvent(key: boundary == 'start' ? 'Home' : 'End');
  @override
  bool operator ==(Object other) =>
      other is MoveLineBoundaryIntent && other.boundary == boundary;
  @override
  int get hashCode => Object.hash(type, boundary);
  @override
  String toString() => 'MoveLineBoundaryIntent($boundary)';
}

/// `EXPAND_LINE_BOUNDARY` — `boundary` is `'start'` or `'end'`.
final class ExpandLineBoundaryIntent extends NavIntent {
  final String boundary;
  const ExpandLineBoundaryIntent(this.boundary);
  @override
  String get type => 'EXPAND_LINE_BOUNDARY';
  @override
  NavKeyEvent toNavKeyEvent() =>
      NavKeyEvent(key: boundary == 'start' ? 'Home' : 'End', shiftKey: true);
  @override
  bool operator ==(Object other) =>
      other is ExpandLineBoundaryIntent && other.boundary == boundary;
  @override
  int get hashCode => Object.hash(type, boundary);
  @override
  String toString() => 'ExpandLineBoundaryIntent($boundary)';
}

/// `DELETE_LINE` — delete from the caret back to its visual line start.
final class DeleteLineIntent extends NavIntent {
  const DeleteLineIntent();
  @override
  String get type => 'DELETE_LINE';
  @override
  NavKeyEvent? toNavKeyEvent() => null;
  @override
  bool operator ==(Object other) => other is DeleteLineIntent;
  @override
  int get hashCode => type.hashCode;
  @override
  String toString() => 'DeleteLineIntent()';
}

/// True when a [mapKeyEvent] result is a geometric [NavIntent] (vs a core
/// action).
bool isNavIntent(KeyResult result) => result is NavIntent;

/// Document context the keymap needs for context-sensitive chords. Callers
/// that don't supply it get the non-list behavior (Tab → `INSERT_TAB`).
class KeyContext {
  /// True when the caret's focus block is a `list-item`. Enables Tab /
  /// Shift+Tab to nest / un-nest the list (`LIST_INDENT` / `LIST_OUTDENT`);
  /// outside a list-item Tab inserts a tab (`INSERT_TAB`) and Shift+Tab is a
  /// no-op.
  final bool inListItem;

  const KeyContext({this.inListItem = false});
}

/// Map a key event to a core [EditorAction] / geometric [NavIntent], or null.
KeyResult? mapKeyEvent(
  PrintKeyEvent event, [
  KeyContext context = const KeyContext(),
]) {
  final rawKey = event.key;
  final ctrlKey = event.ctrlKey;
  final metaKey = event.metaKey;
  final altKey = event.altKey;
  final shiftKey = event.shiftKey;
  // Normalize single printable chars to lowercase: `KeyboardEvent.key`
  // returns the SHIFTED value, so Ctrl+Shift+X reports `key == "X"`. The
  // length-1 guard leaves named keys ("ArrowLeft", "Enter", …) untouched.
  final key = rawKey.length == 1 ? rawKey.toLowerCase() : rawKey;
  final mod = ctrlKey || metaKey;

  // Undo / Redo
  if (mod && key == 'z' && shiftKey) return const ActionKeyResult(RedoAction());
  if (mod && key == 'z') return const ActionKeyResult(UndoAction());
  if (ctrlKey && key == 'y') return const ActionKeyResult(RedoAction());

  // Select all
  if (mod && key == 'a') return const ActionKeyResult(SelectAllAction());

  // Escape (any modifiers, as in digital): deselect an object / end a trigger.
  if (key == 'Escape') return const ActionKeyResult(EscapeAction());

  // Arrow keys (horizontal)
  if (key == 'ArrowLeft' || key == 'ArrowRight') {
    final boundary = key == 'ArrowLeft' ? 'start' : 'end';
    final direction = key == 'ArrowLeft' ? 'backward' : 'forward';

    // Cmd+Arrow (Mac): line boundary — check metaKey before ctrlKey/altKey.
    if (shiftKey && metaKey) return ExpandLineBoundaryIntent(boundary);
    if (metaKey) return MoveLineBoundaryIntent(boundary);

    if (shiftKey && (ctrlKey || altKey)) {
      return ActionKeyResult(ExpandWordAction(direction));
    }
    if (shiftKey) return ExpandSelectionIntent(direction);
    if (ctrlKey || altKey) return ActionKeyResult(MoveWordAction(direction));
    return MoveCursorIntent(direction);
  }

  // Arrow keys (vertical)
  if (key == 'ArrowUp' || key == 'ArrowDown') {
    final boundary = key == 'ArrowUp' ? 'start' : 'end';
    final direction = key == 'ArrowUp' ? 'up' : 'down';

    // Cmd+Arrow (Mac): document boundary — check metaKey before plain.
    if (shiftKey && metaKey) {
      return ActionKeyResult(ExpandDocumentBoundaryAction(boundary));
    }
    if (metaKey) return ActionKeyResult(MoveDocumentBoundaryAction(boundary));

    if (shiftKey) return ExpandLineIntent(direction);
    return MoveLineIntent(direction);
  }

  // Home / End — `mod` (Ctrl OR Cmd) maps to document-boundary so both
  // Windows (Ctrl+Home) and Mac (Cmd+Home) reach the same action.
  if (key == 'Home' || key == 'End') {
    final boundary = key == 'Home' ? 'start' : 'end';
    if (shiftKey && mod) {
      return ActionKeyResult(ExpandDocumentBoundaryAction(boundary));
    }
    if (mod) return ActionKeyResult(MoveDocumentBoundaryAction(boundary));
    if (shiftKey) return ExpandLineBoundaryIntent(boundary);
    return MoveLineBoundaryIntent(boundary);
  }

  // Backspace — Cmd before Alt before plain
  if (key == 'Backspace') {
    if (metaKey) return const DeleteLineIntent();
    if (altKey || ctrlKey) {
      return const ActionKeyResult(DeleteWordAction('backward'));
    }
    return const ActionKeyResult(DeleteBackwardAction());
  }

  // Delete — modifier variants before plain
  if (key == 'Delete') {
    if (altKey || ctrlKey) {
      return const ActionKeyResult(DeleteWordAction('forward'));
    }
    return const ActionKeyResult(DeleteForwardAction());
  }

  // Enter splits the paragraph; Shift+Enter is a soft line break inside it.
  if (key == 'Enter') {
    return shiftKey
        ? const ActionKeyResult(InsertLineBreakAction())
        : const ActionKeyResult(SplitNodeAction());
  }

  // Tab / Shift+Tab — context-sensitive (Google Docs): in a list-item
  // nest / un-nest; outside, Tab inserts a tab and Shift+Tab is a no-op.
  if (key == 'Tab') {
    if (!context.inListItem) {
      return shiftKey ? null : const ActionKeyResult(InsertTabAction());
    }
    return shiftKey
        ? const ActionKeyResult(ListOutdentAction())
        : const ActionKeyResult(ListIndentAction());
  }

  // Text styling shortcuts
  if (mod && key == 'b')
    return const ActionKeyResult(ToggleStyleAction('bold'));
  if (mod && key == 'i') {
    return const ActionKeyResult(ToggleStyleAction('italic'));
  }
  if (mod && key == 'u') {
    return const ActionKeyResult(ToggleStyleAction('underline'));
  }
  if (mod && shiftKey && key == 'x') {
    return const ActionKeyResult(ToggleStyleAction('strikethrough'));
  }
  // Clear formatting (Google Docs' Ctrl+\).
  if (mod && key == r'\') {
    return const ActionKeyResult(ClearFormattingAction());
  }

  // Paragraph alignment (Google Docs: Ctrl+Shift+L/E/R/J). `align` is
  // LOGICAL: L → start, R → end.
  if (mod && shiftKey && key == 'l') {
    return const ActionKeyResult(SetTextAlignAction('start'));
  }
  if (mod && shiftKey && key == 'e') {
    return const ActionKeyResult(SetTextAlignAction('center'));
  }
  if (mod && shiftKey && key == 'r') {
    return const ActionKeyResult(SetTextAlignAction('end'));
  }
  if (mod && shiftKey && key == 'j') {
    return const ActionKeyResult(SetTextAlignAction('justify'));
  }

  // Block-type shortcuts (Google Docs: Ctrl/Cmd+Alt+0 = normal text,
  // Ctrl/Cmd+Alt+1..6 = Heading 1..6). These match the physical `code`
  // ("Digit3"), NOT `key`: a digit under Shift/AltGr is layout-dependent.
  // Skip when AltGraph is active: AltGr is reported as ctrlKey+altKey and
  // AltGr+digit produces a CHARACTER on many layouts.
  if (mod && altKey && !event.altGraph && event.code.startsWith('Digit')) {
    final n = int.tryParse(event.code.substring(5));
    if (n == 0) return const ActionKeyResult(SetBlockTypeAction('paragraph'));
    if (n != null && n >= 1 && n <= 6) {
      // TS: SET_BLOCK_TYPE { blockType: "heading", properties: { level } }.
      return ActionKeyResult(SetHeadingLevelAction(n));
    }
  }
  // List shortcuts (Google Docs: Ctrl/Cmd+Shift+7 = numbered, +8 = bulleted).
  if (mod && shiftKey && event.code == 'Digit7') {
    return const ActionKeyResult(ToggleListAction('ordered'));
  }
  if (mod && shiftKey && event.code == 'Digit8') {
    return const ActionKeyResult(ToggleListAction('unordered'));
  }

  return null;
}

// ── Action discriminators (value equality for the mapped action subset) ─────

String _actionType(EditorAction action) => switch (action) {
      UndoAction() => 'UNDO',
      RedoAction() => 'REDO',
      SelectAllAction() => 'SELECT_ALL',
      EscapeAction() => 'ESCAPE',
      MoveWordAction() => 'MOVE_WORD',
      ExpandWordAction() => 'EXPAND_WORD',
      DeleteWordAction() => 'DELETE_WORD',
      MoveDocumentBoundaryAction() => 'MOVE_DOCUMENT_BOUNDARY',
      ExpandDocumentBoundaryAction() => 'EXPAND_DOCUMENT_BOUNDARY',
      DeleteBackwardAction() => 'DELETE_BACKWARD',
      DeleteForwardAction() => 'DELETE_FORWARD',
      InsertLineBreakAction() => 'INSERT_LINE_BREAK',
      SplitNodeAction() => 'SPLIT_NODE',
      InsertTabAction() => 'INSERT_TAB',
      ListIndentAction() => 'LIST_INDENT',
      ListOutdentAction() => 'LIST_OUTDENT',
      ToggleStyleAction() => 'TOGGLE_STYLE',
      ClearFormattingAction() => 'CLEAR_FORMATTING',
      SetTextAlignAction() => 'SET_TEXT_ALIGN',
      SetBlockTypeAction() => 'SET_BLOCK_TYPE',
      SetHeadingLevelAction() => 'SET_HEADING_LEVEL',
      ToggleListAction() => 'TOGGLE_LIST',
      _ => action.runtimeType.toString(),
    };

Object? _actionPayload(EditorAction action) => switch (action) {
      MoveWordAction(:final direction) => direction,
      ExpandWordAction(:final direction) => direction,
      DeleteWordAction(:final direction) => direction,
      MoveDocumentBoundaryAction(:final boundary) => boundary,
      ExpandDocumentBoundaryAction(:final boundary) => boundary,
      ToggleStyleAction(:final style) => style,
      SetTextAlignAction(:final align) => align,
      SetBlockTypeAction(:final blockType) => blockType,
      SetHeadingLevelAction(:final level) => level,
      ToggleListAction(:final listType) => listType,
      _ => null,
    };

bool _sameAction(EditorAction a, EditorAction b) {
  if (identical(a, b)) return true;
  if (a.runtimeType != b.runtimeType) return false;
  final pa = _actionPayload(a);
  // Actions outside the mapped subset have no known payload: identity only.
  if (pa == null && _actionType(a) == a.runtimeType.toString()) return false;
  return pa == _actionPayload(b);
}
