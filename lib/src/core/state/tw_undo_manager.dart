/// TwUndoManager — selective, delta-based undo/redo replacing Yjs
/// Y.UndoManager.
///
/// Each undo/redo [StackItem] records only what its captured step changed
/// (an [UndoDelta]: the touched entries before / after, plus the structural
/// context of the touched blocks). Like Y.UndoManager, undo reverts ONLY the
/// item's own changes: changes made outside this manager's captures — a
/// peer's edit on a shared document, an untracked host proposal, a
/// non-undoable suggestion resolve — are never undone, and are kept when an
/// undone item is rebased over them (see `undo/selective_revert.dart`).
/// Undoing an item pushes the revert itself onto the redo stack (and vice
/// versa), so a redo is rebased the same way.
library;

import 'block_id.dart';
import 'block_position.dart';
import 'tw_doc.dart';
import 'undo/selective_revert.dart';
import 'undo/undo_delta.dart';

// ---------------------------------------------------------------------------
// SelectionEntry
// ---------------------------------------------------------------------------

/// One entry on the undo / redo stacks: the pre-action and post-action
/// selections captured at commit time.
class SelectionEntry {
  final Selection? before;
  final Selection? after;

  const SelectionEntry({this.before, this.after});
}

// ---------------------------------------------------------------------------
// StackItem
// ---------------------------------------------------------------------------

/// A single undo/redo stack entry: the step's [delta], its transaction origin
/// and coalescing data, and (in [meta]) its [SelectionEntry].
class StackItem {
  /// What the step changed (before → after).
  UndoDelta delta;

  /// Metadata map (analogous to Yjs StackItem.meta).
  final Map<Symbol, dynamic> meta = {};

  /// The transaction origin string, if any.
  final String? origin;
  String? coalesceKey;
  int? timestampMs;

  /// The document revision right after the step (the transactions logged
  /// since are what an undo of it is rebased over).
  int revision;

  StackItem({
    required this.delta,
    this.origin,
    this.coalesceKey,
    this.timestampMs,
    this.revision = 0,
  });
}

// ---------------------------------------------------------------------------
// TwUndoManager
// ---------------------------------------------------------------------------

/// Module-private key for SelectionEntry on StackItem.meta.
const _selKey = Symbol('taleweaver.history.selectionEntry');

/// Selective undo/redo manager over a [TwDoc].
class TwUndoManager {
  static const int defaultCoalesceTimeoutMs = 500;
  final TwDoc _doc;

  /// The undo stack.
  final List<StackItem> _undoStack = [];

  /// The redo stack.
  final List<StackItem> _redoStack = [];

  /// Maximum depth for each stack (0 = unlimited).
  final int maxStackDepth;

  /// Snapshot taken at beginCapture (before the mutation).
  DocSnapshot? _captured;
  int _capturedRevision = 0;

  /// Snapshot at the start of the top undo item while later captures may
  /// still coalesce into it, and the revision at its last commit (a
  /// transaction this manager did not capture in between closes the group).
  DocSnapshot? _groupStart;
  int _groupStartRevision = 0;
  int _groupRevision = -1;

  /// Transaction origins to exclude from undo tracking.
  final Set<String> _excludedOrigins;

  /// Whether we're currently capturing.
  bool _capturing = false;
  String? _captureCoalesceKey;
  int? _captureTimestampMs;
  bool _captureBreak = false;

  /// Re-entrant batch transaction state.
  int _batchDepth = 0;
  bool _batchCommitted = false;
  Selection? _batchSelectionBefore;
  DocSnapshot? _batchStart;
  int _batchStartRevision = 0;

  /// A nested batch was aborted (its error may have been swallowed by the
  /// outer run): ending the outermost batch rolls everything back and throws.
  bool _batchPoisoned = false;

  TwUndoManager(
    this._doc, {
    this.maxStackDepth = 500,
    Set<String>? excludedOrigins,
  }) : _excludedOrigins = excludedOrigins ?? {};

  /// Whether there are undoable items.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether there are redoable items.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Whether a batch transaction is currently open.
  bool get batching => _batchDepth > 0;

  /// Begin a batch transaction. All commits before the matching [endBatch]
  /// collapse into a single undo entry. Re-entrant.
  void beginBatch({Selection? selectionBefore}) {
    if (_batchDepth == 0) {
      _batchCommitted = false;
      _batchSelectionBefore = selectionBefore;
      _batchStart = DocSnapshot.take(_doc);
      _batchStartRevision = _doc.revision;
      _batchPoisoned = false;
    }
    _batchDepth++;
  }

  /// Close a batch transaction. On the outermost close, forces the next edit
  /// to start a new undo group.
  ///
  /// Throws (after rolling the whole transaction back) when a nested batch
  /// was aborted inside it (TS `History.endBatch`).
  void endBatch() {
    if (_batchDepth <= 0) return;
    if (_batchDepth == 1 && _batchPoisoned) {
      abortBatch();
      throw StateError(
        'TRANSACTION: a nested transaction failed; the whole transaction was '
        'rolled back',
      );
    }
    _batchDepth--;
    if (_batchDepth == 0) {
      _clearBatch();
      _captureBreak = true;
      _groupStart = null;
    }
  }

  /// Abort the current batch transaction, rolling back any mutations made
  /// inside it if this closes the outermost batch.
  void abortBatch() {
    if (_batchDepth <= 0) return;
    _batchDepth--;
    if (_batchDepth > 0) {
      // An inner batch closes and POISONS the outermost one.
      _batchPoisoned = true;
      return;
    }
    _batchPoisoned = false;
    if (_batchCommitted && _undoStack.isNotEmpty) {
      _undoStack.removeLast();
    }
    final start = _batchStart;
    if (start != null) {
      _doc.transact(() => start.restoreInto(_doc));
    }
    _clearBatch();
    _captureBreak = true;
    _groupStart = null;
  }

  void _clearBatch() {
    _batchCommitted = false;
    _batchSelectionBefore = null;
    _batchStart = null;
  }

  /// Begin capturing a mutation. Call before the doc transaction.
  void beginCapture({String? coalesceKey, int? timestampMs}) {
    _capturing = true;
    _captureCoalesceKey = coalesceKey;
    _captureTimestampMs = timestampMs;
    _captured = DocSnapshot.take(_doc);
    _capturedRevision = _doc.revision;
  }

  /// End capturing and push the undo item.
  ///
  /// Call after the doc transaction completes. [selectionBefore] and
  /// [selectionAfter] are welded onto the StackItem for undo/redo selection
  /// restoration. [origin] is the transaction origin.
  void endCapture({
    Selection? selectionBefore,
    Selection? selectionAfter,
    String? origin,
  }) {
    if (!_capturing) return;
    _capturing = false;
    final captured = _captured!;

    // Check if origin is excluded.
    if (origin != null && _excludedOrigins.contains(origin)) {
      _clearCapture();
      return;
    }

    final delta = captureDocDelta(captured, _doc);
    if (delta.isEmpty) {
      _clearCapture();
      return;
    }

    final previous = _undoStack.isNotEmpty ? _undoStack.last : null;
    final inOpenBatch = _batchDepth > 0;
    final key = _captureCoalesceKey;
    final ts = _captureTimestampMs;
    final mergeBatch = inOpenBatch && _batchCommitted && previous != null;
    final mergeTyping = !inOpenBatch &&
        previous != null &&
        _groupStart != null &&
        // A change this manager did not capture landed since the group's
        // last edit: never fold it into the group.
        _capturedRevision == _groupRevision &&
        !_captureBreak &&
        key != null &&
        key != 'command' &&
        previous.coalesceKey == key &&
        ts != null &&
        previous.timestampMs != null &&
        ts - previous.timestampMs! < defaultCoalesceTimeoutMs;
    if (mergeBatch || mergeTyping) {
      final start = mergeBatch ? _batchStart! : _groupStart!;
      previous
        ..delta = captureDocDelta(start, _doc).withRecords(
            _doc.transactionsSince(
                mergeBatch ? _batchStartRevision : _groupStartRevision))
        // The pause window runs from the LAST edit of the group (TS
        // `lastEditTime`), not its first.
        ..timestampMs = ts ?? previous.timestampMs;
      previous.revision = _doc.revision;
      final before = (previous.meta[_selKey] as SelectionEntry?)?.before;
      previous.meta[_selKey] =
          SelectionEntry(before: before, after: selectionAfter);
    } else {
      final batched = inOpenBatch && _batchStart != null;
      final item = StackItem(
        delta: (batched ? captureDocDelta(_batchStart!, _doc) : delta)
            .withRecords(_doc.transactionsSince(
                batched ? _batchStartRevision : _capturedRevision)),
        origin: origin,
        coalesceKey: key,
        timestampMs: ts,
        revision: _doc.revision,
      );
      item.meta[_selKey] = SelectionEntry(
        before: inOpenBatch
            ? (_batchSelectionBefore ?? selectionBefore)
            : selectionBefore,
        after: selectionAfter,
      );
      _undoStack.add(item);
      if (inOpenBatch) {
        _batchCommitted = true;
        _groupStart = null;
      } else {
        _groupStart = captured;
        _groupStartRevision = _capturedRevision;
      }
    }
    _groupRevision = _doc.revision;
    _redoStack.clear(); // New edit clears redo.

    // Trim if over limit.
    if (maxStackDepth > 0 && _undoStack.length > maxStackDepth) {
      _undoStack.removeAt(0);
    }

    _clearCapture();
  }

  /// Undo the last operation. Returns null if nothing to undo (or every
  /// remaining entry was emptied by later changes it did not make).
  UndoRedoResult? undo() => _pop(_undoStack, _redoStack, undo: true);

  /// Redo the last undone operation. Returns null if nothing to redo.
  UndoRedoResult? redo() => _pop(_redoStack, _undoStack, undo: false);

  UndoRedoResult? _pop(
    List<StackItem> from,
    List<StackItem> to, {
    required bool undo,
  }) {
    _groupStart = null;
    while (from.isNotEmpty) {
      final item = from.removeLast();
      final entry = item.meta[_selKey] as SelectionEntry?;
      final result = revertDelta(
        _doc,
        undo ? item.delta : item.delta.swapped(),
        selFrom: undo ? entry?.before : entry?.after,
        selTo: undo ? entry?.after : entry?.before,
        records: _doc.transactionsSince(item.revision),
      );
      // An entry every change of which was overwritten since is dead
      // (Y.UndoManager pops it and moves on).
      if (!result.changed) {
        continue;
      }

      // The revert itself is the opposite stack's entry. Stored in the
      // item's own orientation: `delta` goes before → after of the ACTION.
      final inverse = undo ? result.inverse.swapped() : result.inverse;
      final opposite = StackItem(
        delta: inverse,
        origin: item.origin,
        coalesceKey: item.coalesceKey,
        timestampMs: item.timestampMs,
        revision: _doc.revision,
      );
      opposite.meta[_selKey] = undo
          ? SelectionEntry(
              before: result.restoredSelection,
              after: result.inverseFromSelection,
            )
          : SelectionEntry(
              before: result.inverseFromSelection,
              after: result.restoredSelection,
            );
      to.add(opposite);

      final dirtyIds = <BlockId>{
        for (final id in result.dirtyIds) BlockId(id),
      };
      if (result.sideChanged) {
        final root = _doc.meta['rootId'];
        dirtyIds.add(
            BlockId(root is String && root.isNotEmpty ? root : '__document__'));
      }
      return UndoRedoResult(
        selection: result.restoredSelection,
        dirtyIds: dirtyIds,
      );
    }
    return null;
  }

  /// Clear all undo/redo stacks.
  void clear() {
    _undoStack.clear();
    _redoStack.clear();
    _groupStart = null;
  }

  void breakCoalescing() {
    _captureBreak = true;
  }

  void _clearCapture() {
    _captured = null;
    _captureCoalesceKey = null;
    _captureTimestampMs = null;
    _captureBreak = false;
  }
}

// ---------------------------------------------------------------------------
// UndoRedoResult
// ---------------------------------------------------------------------------

/// Result of an undo or redo operation.
class UndoRedoResult {
  /// The selection to restore after undo/redo; `null` when it could not be
  /// anchored in the document after the revert (its anchor character is
  /// gone) — the caller falls back to rebasing its current selection.
  final Selection? selection;

  /// BlockIds whose subtrees were mutated by the reversal.
  final Set<BlockId> dirtyIds;

  const UndoRedoResult({this.selection, required this.dirtyIds});
}
