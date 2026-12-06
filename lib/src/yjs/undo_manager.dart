library;

import 'doc.dart';
import 'events.dart';
import 'id.dart';
import 'ids.dart';
import 'meta.dart';
import 'structs.dart';
import 'types.dart';

/// Yjs `UndoManagerOptions.deleteFilter`: an undo/redo only deletes the
/// items for which the filter returns `true`.
typedef YUndoDeleteFilter = bool Function(YItem item);

/// Yjs `UndoManagerOptions.captureTransaction`: transactions for which this
/// returns `false` are not captured.
typedef YUndoCaptureTransaction = bool Function(YTransaction transaction);

/// Yjs `StackItemEvent` (`stack-item-added` / `stack-item-updated` /
/// `stack-item-popped`).
class YUndoStackItemEvent {
  final YUndoStackItem stackItem;

  /// Origin of the transaction that produced the event (the undo manager
  /// itself for undo/redo transactions).
  final Object? origin;

  /// `'undo'` when the item lives (or lived) on the undo stack, `'redo'`
  /// for the redo stack.
  final String type;

  /// Types changed by the transaction, with their ancestors.
  final Map<YType, List<YEvent>> changedParentTypes;

  const YUndoStackItemEvent({
    required this.stackItem,
    required this.origin,
    required this.type,
    required this.changedParentTypes,
  });
}

/// Yjs `stack-cleared` event payload.
class YUndoStackClearedEvent {
  final bool undoStackCleared;
  final bool redoStackCleared;

  const YUndoStackClearedEvent({
    required this.undoStackCleared,
    required this.redoStackCleared,
  });
}

typedef YUndoStackItemListener = void Function(
    YUndoStackItemEvent event, YUndoManager undoManager);
typedef YUndoStackClearedListener = void Function(YUndoStackClearedEvent event);

class _StoreSnapshot {
  final List<YStruct> structs;
  final YIdSet pendingDeletes;
  final YIdSet skips;
  final Map<String, dynamic> shared;

  _StoreSnapshot.capture(YDoc doc)
      : structs = [
          for (final values in doc.store.clients.values)
            ...values.map(
                (value) => value.copyWith(id: value.id, length: value.length))
        ],
        pendingDeletes = doc.store.pendingDeletes.copy(),
        skips = doc.store.skips.copy(),
        shared = _cloneJson(doc.snapshotShared());
}

class YUndoStackItem {
  final YIdSet insertions;
  final YIdSet deletions;

  /// Yjs `StackItem.meta`: application metadata (e.g. a selection range)
  /// stored on `stack-item-added` and restored on `stack-item-popped`.
  final Map<Object?, Object?> meta = {};
  final bool _isCrdt;
  final _StoreSnapshot? _before;
  final _StoreSnapshot? _after;

  YUndoStackItem({
    required this.insertions,
    required this.deletions,
  })  : _isCrdt = true,
        _before = null,
        _after = null;

  YUndoStackItem._snapshot({
    required _StoreSnapshot before,
    required _StoreSnapshot after,
  })  : insertions = YIdSet(),
        deletions = YIdSet(),
        _isCrdt = false,
        _before = before,
        _after = after;
}

class _CaptureState {
  final YStateVector stateVector;
  final YIdSet deleteSet;
  final _StoreSnapshot snapshot;

  _CaptureState.capture(YDoc doc)
      : stateVector = YStateVector(doc.store.stateVector.clocks),
        deleteSet = doc.store.deleteSet.copy(),
        snapshot = _StoreSnapshot.capture(doc);
}

class YUndoManager {
  final YDoc doc;
  final int maxStackDepth;
  final int captureTimeout;

  /// Origins whose transactions are captured. Like Yjs, an entry may also
  /// be a [Type]: an origin is tracked when its `runtimeType` is in the set
  /// (Yjs `trackedOrigins.has(origin.constructor)`).
  final Set<Object?> trackedOrigins;
  final List<YType>? scope;

  /// Yjs `deleteFilter`: undo/redo only deletes items accepted by it.
  YUndoDeleteFilter deleteFilter;

  /// Yjs `captureTransaction`: transactions rejected by it are not captured.
  YUndoCaptureTransaction? captureTransaction;

  /// Yjs `ignoreRemoteAttributeChanges` (formerly `ignoreRemoteMapChanges`):
  /// when `true`, undoing/redoing a map entry overwrites a concurrent remote
  /// change of the same key instead of being skipped.
  bool ignoreRemoteAttributeChanges;

  final List<YUndoStackItem> _undo = [];
  final List<YUndoStackItem> _redo = [];
  _CaptureState? _capture;
  int _captureDepth = 0;
  int? _captureStartedAt;
  int? _lastCaptureAt;
  bool _undoing = false;
  bool _redoing = false;
  YUndoStackItem? _currStackItem;
  YTransaction? _activeTransaction;
  YTransaction? _ownTransaction;
  final List<YUndoStackItemListener> _addedListeners = [];
  final List<YUndoStackItemListener> _updatedListeners = [];
  final List<YUndoStackItemListener> _poppedListeners = [];
  final List<YUndoStackClearedListener> _clearedListeners = [];

  YUndoManager(this.doc,
      {this.maxStackDepth = 100,
      this.captureTimeout = 500,
      Set<Object?>? trackedOrigins,
      this.scope,
      YUndoDeleteFilter? deleteFilter,
      this.captureTransaction,
      bool ignoreRemoteAttributeChanges = false,
      bool? ignoreRemoteMapChanges})
      : trackedOrigins = trackedOrigins ?? {null},
        deleteFilter = deleteFilter ?? _acceptAll,
        ignoreRemoteAttributeChanges =
            ignoreRemoteMapChanges ?? ignoreRemoteAttributeChanges {
    doc.onBeforeTransaction(_onBeforeTransaction);
    doc.onAfterTransaction(_onAfterTransaction);
  }

  static bool _acceptAll(YItem _) => true;

  /// Alias of [ignoreRemoteAttributeChanges] (Yjs v13 option name).
  bool get ignoreRemoteMapChanges => ignoreRemoteAttributeChanges;
  set ignoreRemoteMapChanges(bool value) =>
      ignoreRemoteAttributeChanges = value;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Whether [undo] is running (Yjs `UndoManager.undoing`).
  bool get undoing => _undoing;

  /// Whether [redo] is running (Yjs `UndoManager.redoing`).
  bool get redoing => _redoing;

  /// The stack item being undone/redone while [undoing] or [redoing]
  /// (Yjs `currStackItem`); `null` otherwise. Observers of the undo/redo
  /// transaction can read its [YUndoStackItem.meta].
  YUndoStackItem? get currStackItem => _currStackItem;

  void addTrackedOrigin(Object? origin) => trackedOrigins.add(origin);
  void removeTrackedOrigin(Object? origin) => trackedOrigins.remove(origin);

  /// Yjs `stack-item-added`: a stack item was pushed to the undo or redo
  /// stack. Store metadata in `event.stackItem.meta`.
  void onStackItemAdded(YUndoStackItemListener listener) =>
      _addedListeners.add(listener);
  void offStackItemAdded(YUndoStackItemListener listener) =>
      _addedListeners.remove(listener);

  /// Yjs `stack-item-updated`: a captured change was merged into the last
  /// stack item.
  void onStackItemUpdated(YUndoStackItemListener listener) =>
      _updatedListeners.add(listener);
  void offStackItemUpdated(YUndoStackItemListener listener) =>
      _updatedListeners.remove(listener);

  /// Yjs `stack-item-popped`: a stack item was undone or redone.
  void onStackItemPopped(YUndoStackItemListener listener) =>
      _poppedListeners.add(listener);
  void offStackItemPopped(YUndoStackItemListener listener) =>
      _poppedListeners.remove(listener);

  /// Yjs `stack-cleared`.
  void onStackCleared(YUndoStackClearedListener listener) =>
      _clearedListeners.add(listener);
  void offStackCleared(YUndoStackClearedListener listener) =>
      _clearedListeners.remove(listener);

  void _emit(List<YUndoStackItemListener> listeners, YUndoStackItem item,
      Object? origin, String type, YTransaction? transaction) {
    if (listeners.isEmpty) return;
    final event = YUndoStackItemEvent(
      stackItem: item,
      origin: origin,
      type: type,
      changedParentTypes:
          transaction?.changedParentTypes ?? <YType, List<YEvent>>{},
    );
    for (final listener in List<YUndoStackItemListener>.of(listeners)) {
      listener(event, this);
    }
  }

  void _emitCleared(bool undoStackCleared, bool redoStackCleared) {
    final event = YUndoStackClearedEvent(
        undoStackCleared: undoStackCleared, redoStackCleared: redoStackCleared);
    for (final listener
        in List<YUndoStackClearedListener>.of(_clearedListeners)) {
      listener(event);
    }
  }

  bool _isTracked(Object? origin) =>
      trackedOrigins.contains(origin) ||
      (origin != null && trackedOrigins.contains(origin.runtimeType));

  /// Detaches transaction observers and releases captured history.
  /// Subsequent document mutations are intentionally not tracked by this
  /// manager, matching Yjs' destroy lifecycle.
  void dispose() {
    doc.offBeforeTransaction(_onBeforeTransaction);
    doc.offAfterTransaction(_onAfterTransaction);
    _undo.clear();
    _redo.clear();
    _resetCapture();
    _addedListeners.clear();
    _updatedListeners.clear();
    _poppedListeners.clear();
    _clearedListeners.clear();
  }

  List<YUndoStackItem> get undoStack => List.unmodifiable(_undo);

  /// Yjs `um.undoStack.push(stackItem)`: pushes a CRDT stack item (e.g. the
  /// insert/delete sets of a change to revert) so the next [undo] reverts it.
  void pushUndoStackItem(YUndoStackItem item) => _undo.add(item);
  List<YUndoStackItem> get redoStack => List.unmodifiable(_redo);

  /// Starts a capture. Consecutive captures can be merged by passing timestamps
  /// within [captureTimeout], matching Yjs' temporal capture window.
  void beginCapture({int? timestampMs}) {
    if (_undoing || _redoing) return;
    if (_capture != null) {
      _captureDepth++;
      return;
    }
    _capture = _CaptureState.capture(doc);
    _captureDepth = 1;
    _captureStartedAt = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
  }

  void endCapture({Object? origin, int? timestampMs}) =>
      _endCapture(origin: origin, timestampMs: timestampMs);

  void _endCapture({Object? origin, int? timestampMs, bool discard = false}) {
    if (_undoing || _redoing) return;
    if (_captureDepth > 1) {
      _captureDepth--;
      return;
    }
    final before = _capture;
    final startedAt = _captureStartedAt;
    _capture = null;
    _captureDepth = 0;
    _captureStartedAt = null;
    if (discard ||
        before == null ||
        identical(origin, this) ||
        !_isTracked(origin)) {
      return;
    }
    final transaction = _activeTransaction;

    final insertions =
        _diffInsertions(before.stateVector, doc.store.stateVector);
    final deletions = _diffDeletions(before.deleteSet, doc.store.deleteSet);

    final hasSharedTypeOps =
        _hasSharedTypeItems(insertions) || _hasSharedTypeItems(deletions);

    final endedAt = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final canMerge = _undo.isNotEmpty &&
        _lastCaptureAt != null &&
        startedAt != null &&
        (startedAt - _lastCaptureAt!).abs() < captureTimeout;

    if (hasSharedTypeOps) {
      final filteredInsertions = _filterByScope(insertions);
      final filteredDeletions = _filterByScope(deletions);
      if (filteredInsertions.isEmpty && filteredDeletions.isEmpty) return;

      // Like Yjs, a new tracked change clears the redo stack first.
      _clearRedoStack();
      final YUndoStackItem item;
      final bool merged;
      if (canMerge && _undo.last._isCrdt) {
        item = _undo.last;
        _mergeIdSet(item.insertions, filteredInsertions);
        _mergeIdSet(item.deletions, filteredDeletions);
        merged = true;
      } else {
        item = YUndoStackItem(
          insertions: filteredInsertions,
          deletions: filteredDeletions,
        );
        _undo.add(item);
        merged = false;
      }
      _lastCaptureAt = endedAt;
      while (maxStackDepth > 0 && _undo.length > maxStackDepth) {
        _undo.removeAt(0);
      }
      _emit(merged ? _updatedListeners : _addedListeners, item, origin, 'undo',
          transaction);
      return;
    }

    // Fallback for low-level store-only mutations (no owning shared type).
    final afterSnapshot = _StoreSnapshot.capture(doc);
    if (before.snapshot.structs.length == afterSnapshot.structs.length &&
        _same(before.snapshot, afterSnapshot)) {
      return;
    }
    _clearRedoStack();
    final merged = canMerge && !_undo.last._isCrdt;
    final item = YUndoStackItem._snapshot(
      before: merged ? _undo.removeLast()._before! : before.snapshot,
      after: afterSnapshot,
    );
    _undo.add(item);
    _lastCaptureAt = endedAt;
    while (maxStackDepth > 0 && _undo.length > maxStackDepth) {
      _undo.removeAt(0);
    }
    _emit(merged ? _updatedListeners : _addedListeners, item, origin, 'undo',
        transaction);
  }

  void _clearRedoStack() {
    if (_redo.isEmpty) return;
    _redo.clear();
    _emitCleared(false, true);
  }

  /// Executes [operation] inside one undo capture, including nested calls.
  /// The capture is closed even when the operation throws.
  void transact(void Function() operation, {Object? origin, int? timestampMs}) {
    beginCapture(timestampMs: timestampMs);
    try {
      operation();
    } finally {
      endCapture(origin: origin, timestampMs: timestampMs);
    }
  }

  /// Undoes the last stack item that still changes the document. Returns
  /// the popped stack item, or `null` when nothing was undone.
  YUndoStackItem? undo() {
    if (_undo.isEmpty) return null;
    _undoing = true;
    try {
      return _popStackItem(_undo, _redo, 'undo');
    } finally {
      _undoing = false;
      _lastCaptureAt = null;
    }
  }

  /// Redoes the last undone stack item. Returns the popped stack item, or
  /// `null` when nothing was redone.
  YUndoStackItem? redo() {
    if (_redo.isEmpty) return null;
    _redoing = true;
    try {
      return _popStackItem(_redo, _undo, 'redo');
    } finally {
      _redoing = false;
      _lastCaptureAt = null;
    }
  }

  /// Yjs `popStackItem`: keeps popping until a stack item actually changes
  /// the document (items may have become obsolete through remote edits).
  /// The inverse item is pushed to [target] (`stack-item-added`), then
  /// `stack-item-popped` is emitted for the popped item.
  YUndoStackItem? _popStackItem(List<YUndoStackItem> stack,
      List<YUndoStackItem> target, String eventType) {
    try {
      while (stack.isNotEmpty) {
        final entry = stack.removeLast();
        _ownTransaction = null;
        final YUndoStackItem? inverse;
        if (entry._isCrdt) {
          inverse = _popCrdtStackItem(entry);
          if (inverse == null) continue;
        } else {
          _currStackItem = entry;
          _restoreSnapshot(
              eventType == 'undo' ? entry._before! : entry._after!);
          inverse = YUndoStackItem._snapshot(
              before: entry._before!, after: entry._after!);
        }
        final transaction = _ownTransaction;
        target.add(inverse);
        _emit(_addedListeners, inverse, this,
            eventType == 'undo' ? 'redo' : 'undo', transaction);
        _emit(_poppedListeners, entry, this, eventType, transaction);
        return entry;
      }
      return null;
    } finally {
      _currStackItem = null;
      _ownTransaction = null;
    }
  }

  /// Clears the undo and/or redo stack (Yjs `clear`), emitting
  /// `stack-cleared` when something was cleared.
  void clear({bool clearUndoStack = true, bool clearRedoStack = true}) {
    final emit = (clearUndoStack && canUndo) || (clearRedoStack && canRedo);
    if (clearUndoStack) _undo.clear();
    if (clearRedoStack) _redo.clear();
    if (clearUndoStack && clearRedoStack) _resetCapture();
    if (emit) _emitCleared(clearUndoStack, clearRedoStack);
  }

  /// Yjs: "make sure that deleted structs are not gc'd" — every deleted
  /// item of a tracked transaction that is in scope is flagged with
  /// [YItem.keep] (with its parent items, Yjs `keepItem`).
  void _keepDeletedItems(YTransaction transaction) {
    if (!doc.gc || transaction.deleteSet.isEmpty) return;
    final activeScope = scope;
    for (final entry in transaction.deleteSet.clients.entries) {
      final structs = doc.store.clients[entry.key];
      if (structs == null) continue;
      for (final range in entry.value) {
        var idx = doc.store.getIndex(YId(entry.key, range.clock)).index;
        if (idx < 0) continue;
        for (; idx < structs.length; idx++) {
          final struct = structs[idx];
          if (struct.id.clock >= range.end) break;
          if (struct is! YItem || struct.keep) continue;
          if (activeScope != null &&
              activeScope.isNotEmpty &&
              !_structInScope(struct, activeScope)) {
            continue;
          }
          _keepItem(struct);
        }
      }
    }
  }

  /// Yjs `keepItem(item, true)`: flags [item] and its parent items.
  void _keepItem(YItem item) {
    YItem? current = item;
    while (current != null && !current.keep) {
      current.keep = true;
      final parentId = doc.parentItemIdOf(current);
      if (parentId == null) return;
      final entry = doc.store.getIndex(parentId);
      if (entry.index < 0) return;
      final parent = entry.structs[entry.index];
      current = parent is YItem ? parent : null;
    }
  }

  void _resetCapture() {
    _capture = null;
    _captureDepth = 0;
    _captureStartedAt = null;
    _lastCaptureAt = null;
  }

  /// Breaks the temporal capture chain without changing document state.
  void stopCapturing() => _lastCaptureAt = null;

  void _onBeforeTransaction(Object? origin) {
    if (identical(origin, this)) return;
    beginCapture();
  }

  void _onAfterTransaction(YTransaction transaction) {
    if (identical(transaction.origin, this)) {
      _ownTransaction = transaction;
      _keepDeletedItems(transaction);
      return;
    }
    final capture = captureTransaction;
    if (_isTracked(transaction.origin) &&
        (capture == null || capture(transaction))) {
      _keepDeletedItems(transaction);
    }
    _activeTransaction = transaction;
    try {
      _endCapture(
          origin: transaction.origin,
          discard: capture != null && !capture(transaction));
    } finally {
      _activeTransaction = null;
    }
  }

  YUndoStackItem? _popCrdtStackItem(YUndoStackItem item) {
    final svBefore = YStateVector(doc.store.stateVector.clocks);
    final dsBefore = doc.store.deleteSet.copy();

    var performedDelete = false;

    /// Deletes the live parts of `[clock, clock + length)` of [client].
    void deleteLive(int client, int clock, int length) {
      final end = clock + length;
      while (clock < end) {
        final idx = doc.store.getIndex(YId(client, clock));
        if (idx.index < 0) return;
        final struct = idx.structs[idx.index];
        final offset = clock - struct.id.clock;
        final available = struct.length - offset;
        final take = available < end - clock ? available : end - clock;
        if (struct is YItem && !struct.deleted) {
          doc.store.deleteRange(YId(client, clock), take);
          doc.applyRemoteDelete(struct, offset: offset, length: take);
          performedDelete = true;
        }
        clock += take;
      }
    }

    doc.transact(() {
      // 1. Collect the live items inserted by this stack item, following
      //    `redone` links for items that were deleted and re-inserted by an
      //    undo step (Yjs `followRedone`).
      final itemsToDelete = <({YId id, int length})>[];
      for (final entry in item.insertions.clients.entries) {
        final client = entry.key;
        for (final range in entry.value) {
          var clock = range.clock;
          while (clock < range.end) {
            final idx = doc.store.getIndex(YId(client, clock));
            if (idx.index < 0) {
              clock++;
              continue;
            }
            final struct = idx.structs[idx.index];
            final offset = clock - struct.id.clock;
            final available = struct.length - offset;
            final take =
                available < range.end - clock ? available : range.end - clock;
            if (struct is YItem && !struct.deleted) {
              itemsToDelete.add((id: YId(client, clock), length: take));
            } else if (struct is YItem && struct.deleted) {
              for (var k = 0; k < take; k++) {
                var targetId = YId(client, clock + k);
                final seen = <YId>{};
                while (doc.store.redone.containsKey(targetId) &&
                    seen.add(targetId)) {
                  targetId = doc.store.redone[targetId]!;
                }
                if (targetId == YId(client, clock + k)) continue;
                final rIdx = doc.store.getIndex(targetId);
                if (rIdx.index < 0) continue;
                final rStruct = rIdx.structs[rIdx.index];
                if (rStruct is YItem && !rStruct.deleted) {
                  itemsToDelete.add((id: targetId, length: 1));
                }
              }
            }
            clock += take;
          }
        }
      }

      // Like Yjs, delete in reverse order so that children are deleted
      // before their parents (more information is available to
      // [deleteFilter]), and only the items accepted by the filter.
      for (final target in itemsToDelete.reversed) {
        final idx = doc.store.getIndex(target.id);
        if (idx.index < 0) continue;
        final struct = idx.structs[idx.index];
        if (struct is! YItem || struct.deleted) continue;
        final offset = target.id.clock - struct.id.clock;
        final available = struct.length - offset;
        final length = available < target.length ? available : target.length;
        final candidate = offset == 0 && length == struct.length
            ? struct
            : YStructStore.sliceForCodec(struct, offset, length) as YItem;
        if (!deleteFilter(candidate)) continue;
        deleteLive(target.id.client, target.id.clock, target.length);
      }

      // 2. Re-insert items that were deleted by this stack item (excluding
      //    items that were both inserted and deleted in the same stack item).
      final toRedo = <({YItem orig, int offset, int take})>[];
      for (final entry in item.deletions.clients.entries) {
        final client = entry.key;
        for (final range in entry.value) {
          var clock = range.clock;
          while (clock < range.end) {
            if (item.insertions.covers(client, clock, 1)) {
              clock++;
              continue;
            }
            final idx = doc.store.getIndex(YId(client, clock));
            if (idx.index < 0) {
              clock++;
              continue;
            }
            final struct = idx.structs[idx.index];
            final offset = clock - struct.id.clock;
            var take = 1;
            while (clock + take < range.end &&
                offset + take < struct.length &&
                !item.insertions.covers(client, clock + take, 1)) {
              take++;
            }
            if (struct is YItem && struct.deleted) {
              toRedo.add((orig: struct, offset: offset, take: take));
            }
            clock += take;
          }
        }
      }

      // 3. Redo slices whose parent type is alive or has been redone; a
      //    child of a deleted type waits for its parent (Yjs redoItem
      //    "make sure that parent is redone") and is dropped otherwise.
      var pending = toRedo;
      var progress = true;
      while (pending.isNotEmpty && progress) {
        progress = false;
        final deferred = <({YItem orig, int offset, int take})>[];
        for (final slice in pending) {
          if (_redoSlice(slice, item.insertions)) {
            progress = true;
          } else {
            deferred.add(slice);
          }
        }
        pending = deferred;
      }

      // Yjs sets `currStackItem` inside the transaction, so observers of
      // the undo/redo transaction can read it.
      if (performedDelete || doc.store.stateVector != svBefore) {
        _currStackItem = item;
      }
    }, origin: this);

    // Like Yjs, the inverse stack item records everything the transaction
    // changed, including children deleted together with a shared type.
    final nextInsertions = _diffInsertions(svBefore, doc.store.stateVector);
    final nextDeletions = _diffDeletions(dsBefore, doc.store.deleteSet);
    if (nextInsertions.isEmpty && nextDeletions.isEmpty) return null;
    return YUndoStackItem(
      insertions: nextInsertions,
      deletions: nextDeletions,
    );
  }

  /// Yjs redoItem map branch: walks the entries that overwrote [id] under
  /// [key], skipping those that are redone, about to be deleted by this
  /// stack item or deleted by another stack item. Any remaining entry is a
  /// concurrent overwrite that wins over the undo.
  bool _mapEntryOverwritten(
      YMap owner, String key, YId id, YIdSet itemsToDelete) {
    final ids = owner.keyNodeIds(key);
    var current = ids.indexOf(id);
    if (current < 0) return false;
    bool deletedByStack(List<YUndoStackItem> stack, YId id) =>
        stack.any((entry) =>
            entry._isCrdt && entry.deletions.covers(id.client, id.clock, 1));
    while (current + 1 < ids.length) {
      final right = ids[current + 1];
      if (!(doc.store.redone.containsKey(right) ||
          itemsToDelete.covers(right.client, right.clock, 1) ||
          deletedByStack(_undo, right) ||
          deletedByStack(_redo, right))) {
        break;
      }
      current++;
      var target = right;
      final seen = <YId>{};
      while (doc.store.redone.containsKey(target) && seen.add(target)) {
        target = doc.store.redone[target]!;
      }
      if (target != right) {
        current = ids.indexOf(target);
        if (current < 0) return false;
      }
    }
    return current + 1 < ids.length;
  }

  /// Follows `redone` links from [id] until an item whose parent type item is
  /// [parent] (Yjs `leftTrace`/`rightTrace`).
  YId? _traceToParent(YId id, YId? parent) {
    var current = id;
    final seen = <YId>{};
    while (true) {
      final entry = doc.store.getIndex(current);
      if (entry.index < 0) return null;
      final struct = entry.structs[entry.index];
      if (struct is! YItem) return null;
      if (doc.parentItemIdOf(struct) == parent) return current;
      final next = doc.store.redone[current];
      if (next == null || !seen.add(current)) return null;
      current = next;
    }
  }

  /// Re-inserts one deleted slice (Yjs `redoItem`). Returns `false` when the
  /// slice must wait for its deleted parent type to be redone first.
  bool _redoSlice(
      ({YItem orig, int offset, int take}) slice, YIdSet itemsToDelete) {
    final orig = slice.orig;
    final origStartId = YId(orig.id.client, orig.id.clock + slice.offset);
    if (doc.store.redone.containsKey(origStartId)) return true;
    final oldOwner = doc.resolveParentType(orig);
    if (oldOwner == null) return true;
    final content =
        _sliceContentForRedo(orig.content, slice.offset, slice.take);
    if (content == null) return true;

    // Make sure that the parent is redone.
    final oldParent = doc.parentItemIdOf(orig);
    var parentId = oldParent;
    if (oldParent != null) {
      final entry = doc.store.getIndex(oldParent);
      if (entry.index >= 0 && entry.structs[entry.index].deleted) {
        var target = oldParent;
        final seen = <YId>{};
        while (doc.store.redone.containsKey(target) && seen.add(target)) {
          target = doc.store.redone[target]!;
        }
        if (target == oldParent) return false;
        parentId = target;
      }
    }
    final owner =
        parentId == oldParent ? oldOwner : doc.typeForItemId(parentId!);
    if (owner == null) return true;

    final parentSub = doc.resolveParentSub(orig);
    YId? newOrigin;
    YId? newRightOrigin;
    if (owner is YMap && parentSub != null) {
      if (!ignoreRemoteAttributeChanges &&
          identical(owner, oldOwner) &&
          _mapEntryOverwritten(owner, parentSub, origStartId, itemsToDelete)) {
        // It is not possible to redo this item because it conflicts with a
        // change from another client.
        return true;
      }
      newOrigin = owner.lastNodeIdForKey(parentSub);
    } else if (oldOwner is YText || oldOwner is YArray) {
      // Insert at the old position: between the original's left neighbour
      // and the original itself, traced into the (redone) parent.
      YId? prevOf(YId id) => oldOwner is YText
          ? oldOwner.prevIdBefore(id)
          : (oldOwner as YArray).prevIdBefore(id);
      YId? nextOf(YId id) => oldOwner is YText
          ? oldOwner.nextIdAfter(id)
          : (oldOwner as YArray).nextIdAfter(id);
      var left = prevOf(origStartId);
      while (left != null) {
        final traced = _traceToParent(left, parentId);
        if (traced != null) {
          newOrigin = traced;
          break;
        }
        left = prevOf(left);
      }
      YId? right = origStartId;
      while (right != null) {
        final traced = _traceToParent(right, parentId);
        if (traced != null) {
          newRightOrigin = traced;
          break;
        }
        right = nextOf(right);
      }
    } else {
      newOrigin = orig.origin;
      newRightOrigin = orig.rightOrigin;
    }

    final newId = doc.recordStruct(
      length: slice.take,
      content: content,
      parent: parentId ?? doc.explicitParentOf(orig) ?? orig.parent,
      parentSub: parentSub,
      origin: newOrigin,
      rightOrigin: newRightOrigin,
    );
    for (var i = 0; i < slice.take; i++) {
      doc.store.redone[YId(origStartId.client, origStartId.clock + i)] =
          YId(newId.client, newId.clock + i);
    }
    final addedStruct = doc.store.get(newId);
    if (addedStruct is YItem) {
      // Yjs `redoItem`: `keepItem(redoneItem, true)`
      if (doc.gc) _keepItem(addedStruct);
      doc.applyRemoteItem(addedStruct);
    }
    return true;
  }

  static dynamic _sliceContentForRedo(dynamic content, int offset, int take) {
    if (content is String) return content.substring(offset, offset + take);
    if (content is YJsonContent) return content.sublist(offset, offset + take);
    if (content is List)
      return List<dynamic>.of(content.sublist(offset, offset + take));
    if (content is YEmbedContent)
      return YEmbedContent(_cloneJson(content.value));
    if (content is YFormatContent)
      return YFormatContent(content.key, content.value);
    if (content is YTypeContent) return content;
    if (content is YDocContent) return content;
    return null;
  }

  YIdSet _diffInsertions(YStateVector before, YStateVector after) {
    final result = YIdSet();
    for (final entry in after.clocks.entries) {
      final prev = before[entry.key];
      if (entry.value > prev) {
        result.add(entry.key, prev, entry.value - prev);
      }
    }
    return result;
  }

  YIdSet _diffDeletions(YIdSet before, YIdSet after) {
    final result = YIdSet();
    for (final entry in after.clients.entries) {
      final client = entry.key;
      for (final range in entry.value) {
        var clock = range.clock;
        while (clock < range.end) {
          if (!before.covers(client, clock, 1)) {
            final start = clock;
            while (clock < range.end && !before.covers(client, clock, 1)) {
              clock++;
            }
            result.add(client, start, clock - start);
          } else {
            clock++;
          }
        }
      }
    }
    return result;
  }

  bool _hasSharedTypeItems(YIdSet idSet) {
    for (final entry in idSet.clients.entries) {
      for (final range in entry.value) {
        final idx = doc.store.getIndex(YId(entry.key, range.clock));
        if (idx.index < 0) continue;
        final struct = idx.structs[idx.index];
        if (struct is YItem && doc.resolveParentType(struct) != null) {
          return true;
        }
      }
    }
    return false;
  }

  YIdSet _filterByScope(YIdSet idSet) {
    final activeScope = scope;
    if (activeScope == null || activeScope.isEmpty) return idSet;
    final filtered = YIdSet();
    for (final entry in idSet.clients.entries) {
      final client = entry.key;
      for (final range in entry.value) {
        var clock = range.clock;
        while (clock < range.end) {
          final idx = doc.store.getIndex(YId(client, clock));
          if (idx.index < 0) {
            clock++;
            continue;
          }
          final struct = idx.structs[idx.index];
          final available = struct.id.clock + struct.length - clock;
          final take =
              available < range.end - clock ? available : range.end - clock;
          if (struct is YItem && _structInScope(struct, activeScope)) {
            filtered.add(client, clock, take);
          }
          clock += take;
        }
      }
    }
    return filtered;
  }

  /// Yjs `isParentOf`: walks the causal parent items in the store, so
  /// children of deleted (detached) types are still attributed to the
  /// scope.
  bool _structInScope(YItem struct, List<YType> scope) {
    YItem? current = struct;
    final seen = <YId>{};
    while (current != null && seen.add(current.id)) {
      final owner = doc.resolveParentType(current);
      if (owner != null && _isInScope(owner, scope)) return true;
      final parentItem = doc.parentItemIdOf(current);
      if (parentItem == null) return false;
      final entry = doc.store.getIndex(parentItem);
      if (entry.index < 0) return false;
      final parent = entry.structs[entry.index];
      current = parent is YItem ? parent : null;
    }
    return false;
  }

  static bool _isInScope(YType type, List<YType> scope) {
    YType? current = type;
    while (current != null) {
      for (final root in scope) {
        if (identical(current, root)) return true;
      }
      current = current.parent;
    }
    return false;
  }

  static void _mergeIdSet(YIdSet target, YIdSet addition) {
    for (final entry in addition.clients.entries) {
      for (final range in entry.value) {
        target.add(entry.key, range.clock, range.length);
      }
    }
  }

  void _restoreSnapshot(_StoreSnapshot snapshot) {
    doc.store.clients.clear();
    doc.store.skips.clients.clear();
    doc.store.pendingDeletes.clients.clear();
    for (final struct in snapshot.structs) {
      doc.store.add(struct.copyWith(id: struct.id, length: struct.length));
    }
    for (final entry in snapshot.pendingDeletes.clients.entries) {
      for (final range in entry.value) {
        doc.store.pendingDeletes.add(entry.key, range.clock, range.length);
      }
    }
    for (final entry in snapshot.skips.clients.entries) {
      for (final range in entry.value) {
        doc.store.skips.add(entry.key, range.clock, range.length);
      }
    }
    doc.restoreSharedSnapshot(snapshot.shared);
  }

  bool _same(_StoreSnapshot a, _StoreSnapshot b) {
    if (a.pendingDeletes != b.pendingDeletes || a.skips != b.skips) {
      return false;
    }
    if (a.structs.length != b.structs.length) return false;
    for (var i = 0; i < a.structs.length; i++) {
      final left = a.structs[i];
      final right = b.structs[i];
      if (left.id != right.id ||
          left.length != right.length ||
          left.runtimeType != right.runtimeType ||
          left.deleted != right.deleted) return false;
    }
    return _jsonEqual(a.shared, b.shared);
  }
}

dynamic _cloneJson(dynamic value) {
  if (value is Map) {
    return {
      for (final entry in value.entries) '${entry.key}': _cloneJson(entry.value)
    };
  }
  if (value is List) return value.map(_cloneJson).toList(growable: false);
  return value;
}

bool _jsonEqual(dynamic left, dynamic right) {
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    return left.entries.every((entry) =>
        right.containsKey(entry.key) &&
        _jsonEqual(entry.value, right[entry.key]));
  }
  if (left is List && right is List) {
    return left.length == right.length &&
        List.generate(left.length, (i) => _jsonEqual(left[i], right[i]))
            .every((value) => value);
  }
  return left == right;
}

/// Yjs `undoContentIds(ydoc, contentIds)`: reverts the content described by
/// [contentIds] (deletes its inserts and restores its deletes; ids that were
/// both inserted and deleted are left alone).
void undoContentIds(YDoc ydoc, YContentRanges contentIds,
    {Set<Object?>? trackedOrigins}) {
  final um = YUndoManager(ydoc, trackedOrigins: trackedOrigins);
  final inserts = contentIds.inserts is YIdSet
      ? contentIds.inserts as YIdSet
      : createIdSetFromIdMap(contentIds.inserts as YIdMap<dynamic>);
  final deletes = contentIds.deletes is YIdSet
      ? contentIds.deletes as YIdSet
      : createIdSetFromIdMap(contentIds.deletes as YIdMap<dynamic>);
  um.pushUndoStackItem(YUndoStackItem(
      insertions: diffIdSet(inserts, deletes),
      deletions: diffIdSet(deletes, inserts)));
  um.undo();
  um.dispose();
}
