/// Applies a peer document change to the local editor view.
///
/// Port of `editor/reconcile-foreign-change.ts` while maintaining full backwards
/// compatibility with the immutable [EditorState] API.
library;

import '../state/block_id.dart';
import '../state/state.dart';
import 'document_change.dart';
import 'edit.dart';
import 'editor.dart';
import 'editor_state.dart';

/// Rebuilds only the state snapshot cache entries affected by a remote edit
/// on an immutable [EditorState].
///
/// A foreign change is not part of the local undo history, so selection passes
/// through unchanged while [History.advanceDocument] follows the peer-mutated
/// document and [DocumentChange] records the transition for position mapping.
EditorState reconcileForeignChange(EditorState editor, Set<BlockId> dirtyIds) {
  final nextDoc = freshDocument(editor.state, dirtyIds);
  editor.history.advanceDocument(nextDoc);
  return EditorState(
    state: nextDoc,
    selection: editor.selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: Set<BlockId>.of(dirtyIds),
    lastChange: recordChange(editor.lastChange, editor.state, dirtyIds),
    storedAttrs: editor.storedAttrs,
    activeTrigger: editor.activeTrigger,
    lastProposal: editor.lastProposal,
    caretPageHint: editor.caretPageHint,
    caretAffinity: null,
    anchorAffinity: null,
    targetX: null,
  );
}

/// Applies a peer's edit in place to a mutable [Editor] shell (selection
/// unchanged; transient view state cleared; history follows without recording).
void reconcileEditorForeignChange(Editor editor, Set<BlockId> dirtyIds) {
  applyEdit(
    editor,
    Edit(
      change: [
        OperationResult(
          state: freshDocument(editor.document, dirtyIds),
          dirtyIds: dirtyIds,
        ),
      ],
      undoable: false,
    ),
  );
  clearTransientViewState(editor);
}
