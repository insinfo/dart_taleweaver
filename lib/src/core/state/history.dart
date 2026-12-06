/// History — undo/redo facade for the editor.
///
/// Port of `history.ts`.
library;

import 'block_position.dart';
import 'state.dart';
import 'tw_undo_manager.dart';

// Re-export the types consumers need.
export 'tw_undo_manager.dart' show SelectionEntry, UndoRedoResult;

/// Typing pause (ms) that closes an open coalesced undo group (upstream
/// `UNDO_COALESCE_PAUSE_MS`).
const int undoCoalescePauseMs = TwUndoManager.defaultCoalesceTimeoutMs;

// ---------------------------------------------------------------------------
// History
// ---------------------------------------------------------------------------

/// Undo/Redo history for the editor.
///
/// Wraps [TwUndoManager] with editor-friendly semantics: `beginCapture` →
/// mutation → `commit` → produces an undo-item with selection metadata.
class History {
  final TwUndoManager _manager;
  Document? _currentDocument;
  Selection? _selectionBefore;
  String? _pendingOrigin;

  History._(this._manager, [this._currentDocument]);

  /// The latest [Document] handle tracked by this [History], if known.
  Document? get currentDocument => _currentDocument;

  /// Whether there are undoable items.
  bool get canUndo => _manager.canUndo;

  /// Whether there are redoable items.
  bool get canRedo => _manager.canRedo;

  /// Whether a batch transaction is currently open.
  bool get batching => _manager.batching;

  /// Advance [currentDocument] after a non-undoable change without touching
  /// the undo/redo stacks.
  void advanceDocument(Document newDocument) {
    _currentDocument = newDocument;
  }

  /// Begin a batch transaction so all commits until [endBatch] collapse into
  /// a single undo entry.
  void beginBatch({Selection? selectionBefore}) {
    _manager.beginBatch(selectionBefore: selectionBefore);
  }

  /// Close a batch transaction opened with [beginBatch].
  void endBatch() {
    _manager.endBatch();
  }

  /// Abort the current batch transaction and roll back its mutations.
  void abortBatch() {
    _manager.abortBatch();
  }

  /// Begin capturing a mutation. Call before the doc transaction.
  ///
  /// [selectionBefore] is the selection state prior to the edit.
  /// [origin] is the optional transaction origin for filtering.
  void beginCapture({Selection? selectionBefore, String? origin}) {
    _selectionBefore = selectionBefore;
    _pendingOrigin = origin;
    _manager.beginCapture();
  }

  /// Begin a capture that may merge with the previous entry when the action
  /// class and timestamp are compatible (the editor's typing coalescing rule).
  void beginCoalescedCapture({
    Selection? selectionBefore,
    String? origin,
    required String coalesceKey,
    required int timestampMs,
  }) {
    _selectionBefore = selectionBefore;
    _pendingOrigin = origin;
    _manager.beginCapture(
      coalesceKey: coalesceKey,
      timestampMs: timestampMs,
    );
  }

  /// Force the next edit to start a new undo group.
  void breakCoalescing() {
    _manager.breakCoalescing();
  }

  /// Commit the captured mutation. Call after the doc transaction.
  ///
  /// [selectionAfter] is the selection state after the edit.
  void commit({Selection? selectionAfter}) {
    _manager.endCapture(
      selectionBefore: _selectionBefore,
      selectionAfter: selectionAfter,
      origin: _pendingOrigin,
    );
    _selectionBefore = null;
    _pendingOrigin = null;
  }

  /// Undo the last operation.
  ///
  /// Returns the [UndoRedoResult] with the selection to restore and
  /// the set of dirty block IDs, or null if nothing to undo.
  UndoRedoResult? undo() => _manager.undo();

  /// Redo the last undone operation.
  UndoRedoResult? redo() => _manager.redo();

  /// Clear all undo/redo stacks.
  void clear() => _manager.clear();
}

/// Create a [History] for the given [state].
///
/// [maxDepth] caps the undo stack (oldest groups are dropped; default 500).
/// [excludedOrigins] are transaction origins that should not be tracked
/// (e.g., 'suggestion-resolve' for non-undoable suggestion accept/reject).
History createHistory(
  State state, {
  Set<String>? excludedOrigins,
  int? maxDepth,
}) {
  if (maxDepth != null && maxDepth < 1) {
    throw ArgumentError.value(maxDepth, 'maxDepth', 'maxDepth must be >= 1');
  }
  final manager = TwUndoManager(
    state.doc,
    excludedOrigins: excludedOrigins,
    maxStackDepth: maxDepth ?? 500,
  );
  return History._(manager, state);
}
