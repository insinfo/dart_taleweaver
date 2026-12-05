library;

import 'doc.dart';
import 'id.dart';
import 'ids.dart';
import 'structs.dart';
import 'types.dart';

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
  final Set<Object?> trackedOrigins;
  final List<YType>? scope;
  final List<YUndoStackItem> _undo = [];
  final List<YUndoStackItem> _redo = [];
  _CaptureState? _capture;
  int _captureDepth = 0;
  int? _captureStartedAt;
  int? _lastCaptureAt;
  bool _undoing = false;
  bool _redoing = false;

  YUndoManager(this.doc,
      {this.maxStackDepth = 100,
      this.captureTimeout = 500,
      Set<Object?>? trackedOrigins,
      this.scope})
      : trackedOrigins = trackedOrigins ?? {null} {
    doc.onBeforeTransaction(_onBeforeTransaction);
    doc.onAfterTransaction(_onAfterTransaction);
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Detaches transaction observers and releases captured history.
  /// Subsequent document mutations are intentionally not tracked by this
  /// manager, matching Yjs' destroy lifecycle.
  void dispose() {
    doc.offBeforeTransaction(_onBeforeTransaction);
    doc.offAfterTransaction(_onAfterTransaction);
    clear();
  }

  List<YUndoStackItem> get undoStack => List.unmodifiable(_undo);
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

  void endCapture({Object? origin, int? timestampMs}) {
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
    if (before == null ||
        identical(origin, this) ||
        !trackedOrigins.contains(origin)) {
      return;
    }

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

      if (canMerge && _undo.last._isCrdt) {
        final previous = _undo.last;
        _mergeIdSet(previous.insertions, filteredInsertions);
        _mergeIdSet(previous.deletions, filteredDeletions);
      } else {
        _undo.add(YUndoStackItem(
          insertions: filteredInsertions,
          deletions: filteredDeletions,
        ));
      }
      _lastCaptureAt = endedAt;
      _redo.clear();
      while (maxStackDepth > 0 && _undo.length > maxStackDepth) {
        _undo.removeAt(0);
      }
      return;
    }

    // Fallback for low-level store-only mutations (no owning shared type).
    final afterSnapshot = _StoreSnapshot.capture(doc);
    if (before.snapshot.structs.length == afterSnapshot.structs.length &&
        _same(before.snapshot, afterSnapshot)) {
      return;
    }
    if (canMerge && !_undo.last._isCrdt) {
      final previous = _undo.removeLast();
      _undo.add(YUndoStackItem._snapshot(
        before: previous._before!,
        after: afterSnapshot,
      ));
    } else {
      _undo.add(YUndoStackItem._snapshot(
        before: before.snapshot,
        after: afterSnapshot,
      ));
    }
    _lastCaptureAt = endedAt;
    _redo.clear();
    while (maxStackDepth > 0 && _undo.length > maxStackDepth) {
      _undo.removeAt(0);
    }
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

  void undo() {
    if (_undo.isEmpty) return;
    _undoing = true;
    try {
      // Like Yjs, keep popping until a stack item actually changes the
      // document (items may have become obsolete through remote edits).
      while (_undo.isNotEmpty) {
        final entry = _undo.removeLast();
        if (entry._isCrdt) {
          final inverse = _popCrdtStackItem(entry);
          if (inverse == null) continue;
          _redo.add(inverse);
        } else {
          _restoreSnapshot(entry._before!);
          _redo.add(entry);
        }
        break;
      }
    } finally {
      _undoing = false;
      _lastCaptureAt = null;
    }
  }

  void redo() {
    if (_redo.isEmpty) return;
    _redoing = true;
    try {
      // Like Yjs, keep popping until a stack item actually changes the
      // document (items may have become obsolete through remote edits).
      while (_redo.isNotEmpty) {
        final entry = _redo.removeLast();
        if (entry._isCrdt) {
          final inverse = _popCrdtStackItem(entry);
          if (inverse == null) continue;
          _undo.add(inverse);
        } else {
          _restoreSnapshot(entry._after!);
          _undo.add(entry);
        }
        break;
      }
    } finally {
      _redoing = false;
      _lastCaptureAt = null;
    }
  }

  void clear() {
    _undo.clear();
    _redo.clear();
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
    if (identical(transaction.origin, this)) return;
    endCapture(origin: transaction.origin);
  }

  YUndoStackItem? _popCrdtStackItem(YUndoStackItem item) {
    final nextInsertions = YIdSet();
    final nextDeletions = YIdSet();
    final svBefore = YStateVector(doc.store.stateVector.clocks);
    final dsBefore = doc.store.deleteSet.copy();

    doc.transact(() {
      // 1. Delete items that were inserted by this stack item.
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
              doc.store.deleteRange(YId(client, clock), take);
              doc.applyRemoteDelete(struct, offset: offset, length: take);
              nextDeletions.add(client, clock, take);
            } else if (struct is YItem && struct.deleted) {
              // Follow redone pointers if this item was previously deleted and
              // later re-inserted by an undo step.
              for (var k = 0; k < take; k++) {
                var targetId = YId(client, clock + k);
                final seen = <YId>{};
                while (doc.store.redone.containsKey(targetId) &&
                    seen.add(targetId)) {
                  targetId = doc.store.redone[targetId]!;
                }
                if (targetId != YId(client, clock + k)) {
                  final rIdx = doc.store.getIndex(targetId);
                  if (rIdx.index >= 0) {
                    final rStruct = rIdx.structs[rIdx.index];
                    if (rStruct is YItem && !rStruct.deleted) {
                      final rOffset = targetId.clock - rStruct.id.clock;
                      doc.store.deleteRange(targetId, 1);
                      doc.applyRemoteDelete(rStruct,
                          offset: rOffset, length: 1);
                      nextDeletions.add(targetId.client, targetId.clock, 1);
                    }
                  }
                }
              }
            }
            clock += take;
          }
        }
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
    }, origin: this);

    // Like Yjs, the inverse stack item records everything the transaction
    // changed, including children deleted together with a shared type.
    _mergeIdSet(
        nextInsertions, _diffInsertions(svBefore, doc.store.stateVector));
    _mergeIdSet(nextDeletions, _diffDeletions(dsBefore, doc.store.deleteSet));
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
      if (identical(owner, oldOwner) &&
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
    if (addedStruct is YItem) doc.applyRemoteItem(addedStruct);
    return true;
  }

  static dynamic _sliceContentForRedo(dynamic content, int offset, int take) {
    if (content is String) return content.substring(offset, offset + take);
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
