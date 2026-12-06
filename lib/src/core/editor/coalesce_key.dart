/// Undo-group coalescing classification of an [EditorAction].
///
/// Port of `coalesceKeyOf` / the `coalesce` column of the action table in
/// `editor/reduce-editor.ts`.
library;

import 'editor_action.dart';

/// `ActionClass`: `insert` / `delete` runs coalesce by time; a `command` is
/// always its own undo entry; a `selection-break` closes the open group; an
/// `inert` action does neither.
typedef ActionClass = String;

/// Classify [action] for undo-group coalescing.
ActionClass coalesceKeyOf(EditorAction action) => switch (action) {
      InsertTextAction() => 'insert',
      DeleteBackwardAction() ||
      DeleteForwardAction() ||
      DeleteWordAction() ||
      DeleteRangeAction() =>
        'delete',
      MoveWordAction() ||
      MoveDocumentBoundaryAction() ||
      ExpandWordAction() ||
      ExpandDocumentBoundaryAction() ||
      SelectAllAction() ||
      SetSelectionAction() ||
      EscapeAction() ||
      UndoAction() ||
      RedoAction() =>
        'selection-break',
      SetContainerWidthAction() ||
      ApplyForeignChangeAction() ||
      ProposeAction() =>
        'inert',
      _ => 'command',
    };
