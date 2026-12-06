library;

import 'events.dart';
import 'id.dart';
import 'ids.dart';
import 'structs.dart';
import 'types.dart';
import 'update_codec.dart';

typedef YDocObserver = void Function(YTransaction transaction);
typedef YBeforeTransactionObserver = void Function(Object? origin);

/// Called once per transaction that changed the document (new structs,
/// local or remote, and/or deletions), like Yjs `doc.on('update')`.
/// [structs] are the structs integrated by the transaction; it is empty for
/// a delete-only transaction.
typedef YUpdateObserver = void Function(List<YStruct> structs, Object? origin);

/// Yjs `doc.on('update' | 'updateV2', (update, origin, doc, tr))`: [update]
/// is the encoded transaction update (new structs plus the transaction's
/// delete set).
typedef YEncodedUpdateObserver = void Function(
    List<int> update, Object? origin, YTransaction transaction);
typedef YSubdocsObserver = void Function({
  required Set<YDoc> added,
  required Set<YDoc> removed,
  required Set<YDoc> loaded,
});
typedef YLifecycleObserver = void Function();

class YTransaction {
  final YDoc doc;
  final Object? origin;
  final List<YEvent> events;

  /// Store clocks before / after the transaction (Yjs `beforeState` /
  /// `afterState`).
  final YStateVector beforeState;
  final YStateVector afterState;

  /// Items deleted by this transaction (Yjs `transaction.deleteSet`).
  final YIdSet deleteSet;

  /// Yjs `transaction.local`: `false` for transactions created by
  /// `applyUpdate` (remote changes).
  final bool local;

  /// Yjs `transaction.meta`: free-form metadata attached while the
  /// transaction ran (see [YDoc.transactionMeta]).
  final Map<Object?, Object?> meta;

  YTransaction(this.doc, this.origin, this.events,
      {YStateVector? beforeState,
      YStateVector? afterState,
      YIdSet? deleteSet,
      this.local = true,
      Map<Object?, Object?>? meta})
      : beforeState = beforeState ?? YStateVector(),
        afterState = afterState ?? YStateVector(),
        deleteSet = deleteSet ?? YIdSet(),
        meta = meta ?? {};

  Map<YType, List<YEvent>>? _changedParentTypes;

  /// Yjs `transaction.changedParentTypes`: every changed type and all of
  /// its ancestors, mapped to the events that happened below them.
  Map<YType, List<YEvent>> get changedParentTypes =>
      _changedParentTypes ??= () {
        final result = <YType, List<YEvent>>{};
        for (final event in events) {
          YType? type = event.target;
          while (type != null) {
            result.putIfAbsent(type, () => []).add(event);
            type = type.parent;
          }
        }
        return result;
      }();

  YIdSet? _insertSet;

  /// Yjs `transaction.insertSet`: ids of the structs integrated by this
  /// transaction (local and remote), i.e. `[beforeState, afterState)` of
  /// every client without the clock gaps still covered by skips.
  YIdSet get insertSet => _insertSet ??= () {
        final result = YIdSet();
        for (final entry in afterState.clocks.entries) {
          final start = beforeState[entry.key];
          if (entry.value > start) {
            result.add(entry.key, start, entry.value - start);
          }
        }
        return doc.store.skips.isEmpty
            ? result
            : diffIdSet(result, doc.store.skips);
      }();

  /// Whether the transaction integrated structs or deleted items.
  bool get hasChanges =>
      !deleteSet.isEmpty ||
      afterState.clocks.entries
          .any((entry) => entry.value > beforeState[entry.key]);
}

class YDoc {
  static int _nextClientId = 1;
  static int _nextGuidCounter = 1;
  final Map<String, YType> _share = {};
  final List<YDocObserver> _afterTransaction = [];
  final List<YBeforeTransactionObserver> _beforeTransaction = [];
  final List<YDocObserver> _beforeObserverCalls = [];
  final List<YUpdateObserver> _updateObservers = [];
  final List<YEncodedUpdateObserver> _updateV1Observers = [];
  final List<YEncodedUpdateObserver> _updateV2Observers = [];
  final List<YSubdocsObserver> _subdocsObservers = [];
  final List<YLifecycleObserver> _loadObservers = [];
  final List<YLifecycleObserver> _destroyObservers = [];
  final List<YEvent> _pendingEvents = [];
  final Set<YDoc> _subdocs = {};
  final Set<YDoc> _pendingSubdocsAdded = {};
  final Set<YDoc> _pendingSubdocsRemoved = {};
  final Set<YDoc> _pendingSubdocsLoaded = {};
  int _transactionDepth = 0;
  Object? _origin;
  bool _local = true;
  Map<Object?, Object?>? _meta;
  YStateVector? _beforeState;
  YStateVector? _beforeClocks;
  bool _cleanupRunning = false;
  final List<_TransactionCleanup> _cleanupQueue = [];
  YDoc? _parentDoc;
  bool _isLoaded = false;
  bool _isDestroyed = false;

  final int clientId;
  final String guid;
  final bool autoLoad;
  final bool shouldLoad;
  final Map<String, dynamic>? meta;
  final YStructStore store = YStructStore();

  bool get inTransaction => _transactionDepth > 0;
  bool get isLoaded => _isLoaded;
  bool get isDestroyed => _isDestroyed;
  Set<YDoc> get subdocs => Set<YDoc>.unmodifiable(_subdocs);
  Set<String> getSubdocGuids() => _subdocs.map((d) => d.guid).toSet();

  /// Root shared types declared by this document, exposed for causal snapshot
  /// reconstruction without relying on JSON type erasure.
  Iterable<MapEntry<String, YType>> get sharedTypes =>
      _share.entries.map((entry) => MapEntry(entry.key, entry.value));

  /// Yjs `doc.gc`: whether deleted content is garbage collected at the end
  /// of every transaction (deleted items keep only their length, children of
  /// deleted shared types become GC structs). Disable it to keep the deleted
  /// content, e.g. for snapshots, diff renderers or attribution.
  bool gc;

  /// Yjs `doc.gcFilter`: called before an item is garbage collected; return
  /// `false` to keep the item.
  bool Function(YItem item) gcFilter;

  YDoc({
    int? clientId,
    String? guid,
    this.autoLoad = false,
    bool? shouldLoad,
    this.meta,
    this.gc = true,
    bool Function(YItem item)? gcFilter,
  })  : clientId = clientId ?? _nextClientId++,
        guid = guid ?? 'doc-${_nextGuidCounter++}',
        shouldLoad = shouldLoad ?? autoLoad,
        gcFilter = gcFilter ?? _gcAll {
    store.onTypeItemDeleted = _deleteTypeChildren;
    store.itemsAdjacent = _itemsAdjacent;
    store.typeChildRanges = _typeChildRanges;
  }

  static bool _gcAll(YItem _) => true;

  /// Yjs `left.right === right` for the struct store merge step: [right]
  /// must directly follow [left] in the item list of their parent type.
  bool _itemsAdjacent(YItem left, YItem right) {
    final owner = _parentTypeFor(left);
    if (owner == null) return false;
    return owner.itemFollows(left.lastId, right.id, _parentSubFor(left));
  }

  /// Ranges of every child item of the shared type held by [typeItem]
  /// (Yjs `ContentType.gc` walks `type._start` and `type._map`): the
  /// materialized children plus every stored item whose parent is
  /// [typeItem].
  List<(YId, int)> _typeChildRanges(YItem typeItem) {
    final result = <(YId, int)>[];
    final type = typeForItemId(typeItem.id);
    if (type != null) result.addAll(type.childRanges());
    final index = _childIndex ??= _buildChildIndex();
    result.addAll(index[typeItem.id] ?? const []);
    return result;
  }

  /// Parent item id -> child item ranges of the whole store, built lazily
  /// during one garbage-collection pass.
  Map<YId, List<(YId, int)>>? _childIndex;

  Map<YId, List<(YId, int)>> _buildChildIndex() {
    final memo = Map<YItem, YId?>.identity();
    YId? parentOf(YItem item) {
      final chain = <YItem>[];
      YId? result;
      YItem? current = item;
      while (current != null) {
        if (memo.containsKey(current)) {
          result = memo[current];
          break;
        }
        chain.add(current);
        final parent = current.parent;
        if (parent is YId) {
          result = parent;
          break;
        }
        if (parent is String && parent.isNotEmpty) break;
        final causal = current.origin ?? current.rightOrigin;
        if (causal == null) break;
        final entry = store.getIndex(causal);
        if (entry.index < 0) break;
        final next = entry.structs[entry.index];
        current = next is YItem && !identical(next, current) ? next : null;
      }
      for (final visited in chain) {
        memo[visited] = result;
      }
      return result;
    }

    final index = <YId, List<(YId, int)>>{};
    for (final structs in store.clients.values) {
      for (final struct in structs) {
        if (struct is! YItem) continue;
        final parent = parentOf(struct);
        if (parent != null) {
          index.putIfAbsent(parent, () => []).add((struct.id, struct.length));
        }
      }
    }
    return index;
  }

  /// Yjs `Item.getMissing`: an item whose left or right origin was garbage
  /// collected, or whose explicit parent item no longer holds a shared type,
  /// is integrated as a GC struct.
  bool _integrateAsGc(YItem item) {
    YStruct? at(YId id) {
      final entry = store.getIndex(id);
      return entry.index < 0 ? null : entry.structs[entry.index];
    }

    final origin = item.origin;
    final rightOrigin = item.rightOrigin;
    var gcd = (origin != null && at(origin) is YGC) ||
        (rightOrigin != null && at(rightOrigin) is YGC);
    final parent = item.parent;
    if (!gcd && origin == null && rightOrigin == null && parent is YId) {
      final parentStruct = at(parent);
      gcd = parentStruct is YGC ||
          (parentStruct is YItem && parentStruct.content is YDeletedContent);
    }
    if (!gcd) return false;
    final entry = store.getIndex(item.id);
    if (entry.index < 0 || !identical(entry.structs[entry.index], item)) {
      return false;
    }
    store.transactionDeletes?.add(item.id.client, item.id.clock, item.length);
    store.pendingDeletes.remove(item.id.client, item.id.clock, item.length);
    store.replaceStruct(item, YGC(item.id, item.length));
    return true;
  }

  /// Public hook used while applying remote updates (see [_integrateAsGc]).
  bool integrateAsGcIfOrphaned(YItem item) => _integrateAsGc(item);

  /// Yjs `cleanupTransactions` (finally block): garbage-collects the content
  /// deleted by the transaction (when [gc] is enabled) and merges the
  /// deleted, inserted and replaced structs with their neighbours.
  void _gcAndMergeAfterTransaction(_TransactionCleanup cleanup) {
    final ds = cleanup.deleteSet;

    try {
      if (gc && !ds.isEmpty) store.tryGcDeleteSet(ds, gcFilter);
    } finally {
      _childIndex = null;
    }
    store.tryMerge(ds);
    for (final entry in cleanup.afterState.clocks.entries) {
      final before = cleanup.beforeState[entry.key];
      if (entry.value > before) {
        store.mergeInsertedStructs(entry.key, before);
      }
    }
    store.mergeReplacedStructs();
  }

  /// Yjs `ContentType.delete`: deleting a shared-type item deletes all of the
  /// type's child items (recursively, through [YStructStore.deleteRange]).
  ///
  /// The deletion is also applied to the materialized type, so a deleted
  /// type reads as empty locally exactly like in Yjs (where the children
  /// items are deleted and the type's length drops to zero).
  void _deleteTypeChildren(YId id) {
    final type = typeForItemId(id);
    if (type == null) return;
    type.markDeleted();
    for (final (start, length) in type.childRanges()) {
      final end = start.clock + length;
      var clock = start.clock;
      while (clock < end) {
        final entry = store.getIndex(YId(start.client, clock));
        if (entry.index < 0) break;
        final struct = entry.structs[entry.index];
        final structEnd = struct.id.clock + struct.length;
        final take = (end < structEnd ? end : structEnd) - clock;
        if (struct is YItem && !struct.deleted) {
          store.deleteRange(YId(start.client, clock), take);
          applyRemoteDelete(struct,
              offset: clock - struct.id.clock, length: take);
        }
        clock += take;
      }
    }
  }

  /// Materialized shared type held by the item [id] (a [YTypeContent] item).
  YType? typeForItemId(YId id) {
    final entry = store.getIndex(id);
    if (entry.index < 0) return null;
    final struct = entry.structs[entry.index];
    if (struct is! YItem || struct.content is! YTypeContent) return null;
    return switch (_parentTypeFor(struct)) {
      final YMap owner => owner.typeForItemId(id),
      final YArray owner => owner.typeForItemId(id),
      final YText owner => owner.typeForItemId(id),
      _ => null,
    };
  }

  /// Id of the shared-type item that contains [item], following origins
  /// for items whose parent is implied (encoded without parent info).
  /// `null` for children of root types.
  YId? parentItemIdOf(YItem item) {
    var current = item;
    while (true) {
      final parent = current.parent;
      if (parent is YId) return parent;
      if (parent is String && parent.isNotEmpty) return null;
      final causal = current.origin ?? current.rightOrigin;
      if (causal == null) return null;
      final entry = store.getIndex(causal);
      if (entry.index < 0) return null;
      final previous = entry.structs[entry.index];
      if (previous is! YItem || identical(previous, current)) return null;
      current = previous;
    }
  }

  /// Root name or parent item id of [item], suitable as an explicit
  /// `parent` for a struct that carries no origins.
  Object? explicitParentOf(YItem item) {
    final parentItem = parentItemIdOf(item);
    if (parentItem != null) return parentItem;
    final owner = _parentTypeFor(item)?.hostType;
    for (final entry in _share.entries) {
      if (identical(entry.value, owner)) return entry.key;
    }
    return null;
  }

  void onSubdocs(YSubdocsObserver observer) => _subdocsObservers.add(observer);
  void offSubdocs(YSubdocsObserver observer) =>
      _subdocsObservers.remove(observer);
  void onLoad(YLifecycleObserver observer) => _loadObservers.add(observer);
  void offLoad(YLifecycleObserver observer) => _loadObservers.remove(observer);
  void onDestroy(YLifecycleObserver observer) =>
      _destroyObservers.add(observer);
  void offDestroy(YLifecycleObserver observer) =>
      _destroyObservers.remove(observer);

  void load() {
    if (_isLoaded) return;
    _isLoaded = true;
    for (final observer in List<YLifecycleObserver>.of(_loadObservers)) {
      observer();
    }
    final parent = _parentDoc;
    if (parent != null) {
      for (final observer
          in List<YSubdocsObserver>.of(parent._subdocsObservers)) {
        observer(added: const {}, removed: const {}, loaded: {this});
      }
    }
  }

  void destroy() {
    if (_isDestroyed) return;
    _isDestroyed = true;
    for (final sub in List<YDoc>.of(_subdocs)) {
      sub.destroy();
    }
    _subdocs.clear();
    final parent = _parentDoc;
    if (parent != null) {
      parent.unregisterSubdoc(this);
    }
    for (final observer in List<YLifecycleObserver>.of(_destroyObservers)) {
      observer();
    }
    for (final type in List<YType>.of(_share.values)) {
      type.destroy();
    }
    _afterTransaction.clear();
    _beforeTransaction.clear();
    _beforeObserverCalls.clear();
    _updateObservers.clear();
    _updateV1Observers.clear();
    _updateV2Observers.clear();
    _subdocsObservers.clear();
    _loadObservers.clear();
    _destroyObservers.clear();
  }

  void registerSubdoc(YDoc subdoc) {
    subdoc._parentDoc = this;
    final added = _subdocs.add(subdoc);
    if (!added) return;
    if (_transactionDepth > 0) {
      _pendingSubdocsAdded.add(subdoc);
      _pendingSubdocsRemoved.remove(subdoc);
      if (subdoc.shouldLoad) {
        subdoc._isLoaded = true;
        _pendingSubdocsLoaded.add(subdoc);
      }
    } else {
      final loaded = <YDoc>{};
      if (subdoc.shouldLoad) {
        subdoc._isLoaded = true;
        loaded.add(subdoc);
      }
      _notifySubdocs(added: {subdoc}, removed: const {}, loaded: loaded);
    }
  }

  void unregisterSubdoc(YDoc subdoc) {
    if (!_subdocs.remove(subdoc)) return;
    if (identical(subdoc._parentDoc, this)) subdoc._parentDoc = null;
    if (_transactionDepth > 0) {
      _pendingSubdocsRemoved.add(subdoc);
      _pendingSubdocsAdded.remove(subdoc);
      _pendingSubdocsLoaded.remove(subdoc);
    } else {
      _notifySubdocs(added: const {}, removed: {subdoc}, loaded: const {});
    }
  }

  void _notifySubdocs({
    required Set<YDoc> added,
    required Set<YDoc> removed,
    required Set<YDoc> loaded,
  }) {
    if (added.isEmpty && removed.isEmpty && loaded.isEmpty) return;
    final a = Set<YDoc>.unmodifiable(added);
    final r = Set<YDoc>.unmodifiable(removed);
    final l = Set<YDoc>.unmodifiable(loaded);
    for (final observer in List<YSubdocsObserver>.of(_subdocsObservers)) {
      observer(added: a, removed: r, loaded: l);
    }
  }

  YType get(String name) {
    final existing = _share[name];
    if (existing != null) return existing;
    final type = YMap();
    type.integrate(this, null, name);
    _share[name] = type;
    if (name.isEmpty) _replayEmptyRoot();
    return type;
  }

  YMap getMap(String name) => _getAs(name, YMap);

  /// Yjs v14 `ydoc.get(name)`: the root [YXmlElement] (the unified
  /// `Y.Type`) named [name]. Unlike Yjs, a root first used as another kind
  /// (e.g. [getText]) cannot be re-read as a unified type, so declare
  /// unified roots before applying updates that contain them.
  YXmlElement getType([String name = '']) => _getAs(name, YXmlElement);

  /// Yjs `ydoc.getXmlFragment(name)`.
  YXmlElement getXmlFragment([String name = '']) => getType(name);
  YArray getArray(String name) => _getAs(name, YArray);
  YText getText(String name) => _getAs(name, YText);

  T _getAs<T extends YType>(String name, Type expected) {
    final type = _share[name];
    if (type != null && type.runtimeType != expected) {
      throw StateError(
          'Shared type "$name" already has type ${type.runtimeType}');
    }
    if (type != null) return type as T;
    final created = switch (expected) {
      const (YMap) => YMap(),
      const (YArray) => YArray(),
      const (YText) => YText(),
      const (YXmlElement) => YXmlElement(),
      _ => throw ArgumentError('Unsupported shared type'),
    } as T;
    created.integrate(this, null, name);
    _share[name] = created;
    if (name.isEmpty) _replayEmptyRoot();
    return created;
  }

  /// Number of nested [_replayEmptyRoot] calls; events are not recorded
  /// while replaying.
  int _silent = 0;

  /// Yjs binds root types lazily, so `doc.get()` (the root named '') also
  /// exposes content that was integrated before it was requested. Items of
  /// an undeclared '' root are not materialized on arrival (the name is
  /// ambiguous with parent-less low-level structs), so they are replayed
  /// into the root when it is declared.
  void _replayEmptyRoot() {
    if (store.clients.isEmpty) return;
    final memo = Map<YItem, String?>.identity();
    YItem? itemAt(YId id) {
      final index = store.getIndex(id);
      if (index.index < 0) return null;
      final struct = index.structs[index.index];
      return struct is YItem ? struct : null;
    }

    String? rootOf(YItem item) {
      final visited = <YItem>[];
      String? result;
      YItem? current = item;
      while (current != null) {
        if (memo.containsKey(current)) {
          result = memo[current];
          break;
        }
        visited.add(current);
        final parent = current.parent;
        if (parent is YId) {
          current = itemAt(parent);
        } else if (parent is String &&
            (parent.isNotEmpty ||
                (current.origin == null && current.rightOrigin == null))) {
          result = parent;
          break;
        } else {
          final causal = current.origin ?? current.rightOrigin;
          final next = causal == null ? null : itemAt(causal);
          current = identical(next, current) ? null : next;
        }
      }
      for (final v in visited) {
        memo[v] = result;
      }
      return result;
    }

    final items = <YStruct>[
      for (final structs in store.clients.values)
        for (final struct in structs)
          if (struct is YItem && rootOf(struct) == '') struct
    ];
    if (items.isEmpty) return;
    _silent++;
    try {
      for (final struct in YStructUpdateCodec.orderByDependencies(items)) {
        if (struct is! YItem) continue;
        final wasDeleted = struct.deleted;
        if (wasDeleted) struct.isDeleted = false;
        try {
          applyRemoteItem(struct);
        } on StateError {
          // content of another type kind than the declared root (Yjs v14
          // types are unified, the Dart port's are not): left out, as
          // before the root was declared
        } finally {
          if (wasDeleted) struct.isDeleted = true;
        }
        if (wasDeleted) applyRemoteDelete(struct);
      }
    } finally {
      _silent--;
    }
  }

  /// Yjs `doc.on('beforeObserverCalls')`: called during the transaction
  /// cleanup before any type observer runs.
  void onBeforeObserverCalls(YDocObserver observer) =>
      _beforeObserverCalls.add(observer);
  void offBeforeObserverCalls(YDocObserver observer) =>
      _beforeObserverCalls.remove(observer);

  /// Yjs `transaction.meta` of the running transaction (`null` outside a
  /// transaction).
  Map<Object?, Object?>? get transactionMeta => _meta;

  void onAfterTransaction(YDocObserver observer) =>
      _afterTransaction.add(observer);
  void offAfterTransaction(YDocObserver observer) =>
      _afterTransaction.remove(observer);
  void onBeforeTransaction(YBeforeTransactionObserver observer) =>
      _beforeTransaction.add(observer);
  void offBeforeTransaction(YBeforeTransactionObserver observer) =>
      _beforeTransaction.remove(observer);
  void onUpdate(YUpdateObserver observer) => _updateObservers.add(observer);
  void offUpdate(YUpdateObserver observer) => _updateObservers.remove(observer);

  /// Yjs `doc.on('update')`: V1-encoded update of every changing transaction.
  void onUpdateV1(YEncodedUpdateObserver observer) =>
      _updateV1Observers.add(observer);
  void offUpdateV1(YEncodedUpdateObserver observer) =>
      _updateV1Observers.remove(observer);

  /// Yjs `doc.on('updateV2')`: V2-encoded update of every changing
  /// transaction.
  void onUpdateV2(YEncodedUpdateObserver observer) =>
      _updateV2Observers.add(observer);
  void offUpdateV2(YEncodedUpdateObserver observer) =>
      _updateV2Observers.remove(observer);

  YStateVector _storeClocks() {
    final vector = YStateVector();
    for (final entry in store.clients.entries) {
      vector[entry.key] = store.getClock(entry.key);
    }
    return vector;
  }

  /// Yjs `gcIdSet(doc, ids)`: garbage-collects the deleted content
  /// referenced by [ids] (see [YStructStore.gcIdSet]). The observable state
  /// does not change; encoded updates carry `ContentDeleted` afterwards.
  void gcIdSet(YIdSet ids, [bool Function(YItem item)? gcFilter]) {
    transact(() {
      try {
        store.gcIdSet(ids, gcFilter ?? this.gcFilter);
      } finally {
        _childIndex = null;
      }
    });
  }

  /// Runs [callback] in a transaction. [local] is `false` for remote
  /// changes (Yjs `transact(doc, f, origin, local)`).
  T transact<T>(T Function() callback, {Object? origin, bool local = true}) {
    _transactionDepth++;
    if (_transactionDepth == 1) {
      _origin = origin;
      _local = local;
      _meta = {};
      _beforeState = store.stateVector;
      _beforeClocks = _storeClocks();
      store.transactionDeletes = YIdSet();
      for (final observer
          in List<YBeforeTransactionObserver>.of(_beforeTransaction)) {
        observer(origin);
      }
    }
    try {
      return callback();
    } finally {
      _transactionDepth--;
      if (_transactionDepth == 0) {
        final cleanup = _TransactionCleanup(
          origin: _origin,
          local: _local,
          meta: _meta ?? {},
          events: List<YEvent>.of(_pendingEvents),
          beforeState: _beforeClocks ?? YStateVector(),
          afterState: _storeClocks(),
          deleteSet: store.transactionDeletes ?? YIdSet(),
          subdocsAdded: Set<YDoc>.of(_pendingSubdocsAdded),
          subdocsRemoved: Set<YDoc>.of(_pendingSubdocsRemoved),
          subdocsLoaded: Set<YDoc>.of(_pendingSubdocsLoaded),
        );
        _pendingEvents.clear();
        store.transactionDeletes = null;
        _beforeClocks = null;
        _pendingSubdocsAdded.clear();
        _pendingSubdocsRemoved.clear();
        _pendingSubdocsLoaded.clear();
        _origin = null;
        _local = true;
        _meta = null;
        _beforeState = null;
        if (_cleanupRunning) {
          // Like Yjs `cleanupTransactions`: a transaction started by an
          // observer is not cleaned up re-entrantly; its observers run after
          // the current transaction's observers have finished.
          _cleanupQueue.add(cleanup);
        } else {
          _cleanupRunning = true;
          final errors = <(Object, StackTrace)>[];
          try {
            _runCleanup(cleanup, errors);
            while (_cleanupQueue.isNotEmpty) {
              _runCleanup(_cleanupQueue.removeAt(0), errors);
            }
          } finally {
            _cleanupQueue.clear();
            _cleanupRunning = false;
          }
          if (errors.isNotEmpty) {
            // Every observer ran and the update was emitted; surface the
            // first observer failure like Yjs `callAll`.
            Error.throwWithStackTrace(errors.first.$1, errors.first.$2);
          }
        }
      }
    }
  }

  void _runCleanup(
      _TransactionCleanup cleanup, List<(Object, StackTrace)> errors) {
    void guarded(void Function() call) {
      try {
        call();
      } catch (error, stack) {
        errors.add((error, stack));
      }
    }

    final events = cleanup.events;
    final transaction = YTransaction(this, cleanup.origin, events,
        beforeState: cleanup.beforeState,
        afterState: cleanup.afterState,
        deleteSet: cleanup.deleteSet,
        local: cleanup.local,
        meta: cleanup.meta);
    for (final observer in List<YDocObserver>.of(_beforeObserverCalls)) {
      guarded(() => observer(transaction));
    }
    if (events.isNotEmpty) {
      final deepNotified = <YType>{};
      final targets = <YType>{for (final event in events) event.target};
      for (final type in targets) {
        type.notifyTransaction(events, deepNotified,
            transaction: transaction, errors: errors);
      }
      // the RDT `delta` channel / maintained delta caches (Yjs
      // `cleanupTransactions`, after the deep observers)
      yTypesApplyTransactionDeltas(transaction, guarded);
    }
    if (cleanup.subdocsAdded.isNotEmpty ||
        cleanup.subdocsRemoved.isNotEmpty ||
        cleanup.subdocsLoaded.isNotEmpty) {
      guarded(() => _notifySubdocs(
          added: cleanup.subdocsAdded,
          removed: cleanup.subdocsRemoved,
          loaded: cleanup.subdocsLoaded));
    }
    for (final observer in List<YDocObserver>.of(_afterTransaction)) {
      guarded(() => observer(transaction));
    }
    // Replace deleted items with ContentDeleted / GC and merge structs
    // before the update is encoded (Yjs `cleanupTransactions`).
    guarded(() => _gcAndMergeAfterTransaction(cleanup));
    // Like Yjs, update observers fire for every transaction that changed
    // the document, including delete-only transactions.
    if ((_updateObservers.isNotEmpty ||
            _updateV1Observers.isNotEmpty ||
            _updateV2Observers.isNotEmpty) &&
        transaction.hasChanges) {
      final structs = List<YStruct>.unmodifiable(
          _transactionStructs(transaction.beforeState, transaction.afterState));
      for (final observer in List<YUpdateObserver>.of(_updateObservers)) {
        guarded(() => observer(structs, transaction.origin));
      }
      if (_updateV1Observers.isNotEmpty) {
        final update = YStructUpdateCodec.encode(
            YStructUpdate(structs: structs, deleteSet: transaction.deleteSet));
        for (final observer
            in List<YEncodedUpdateObserver>.of(_updateV1Observers)) {
          guarded(() => observer(update, transaction.origin, transaction));
        }
      }
      if (_updateV2Observers.isNotEmpty) {
        final update = YStructUpdateCodec.encodeV2(
            YStructUpdate(structs: structs, deleteSet: transaction.deleteSet));
        for (final observer
            in List<YEncodedUpdateObserver>.of(_updateV2Observers)) {
          guarded(() => observer(update, transaction.origin, transaction));
        }
      }
    }
  }

  /// Structs in the clock range `[before, after)` of every client (Yjs
  /// `writeStructsFromTransaction`), sliced at the range boundaries.
  List<YStruct> _transactionStructs(YStateVector before, YStateVector after) {
    final result = <YStruct>[];
    for (final entry in after.clocks.entries) {
      final client = entry.key;
      final start = before[client];
      final end = entry.value;
      if (end <= start) continue;
      final structs = store.clients[client];
      if (structs == null) continue;
      var index = store.getIndex(YId(client, start)).index;
      if (index < 0) continue;
      for (; index < structs.length; index++) {
        final struct = structs[index];
        if (struct.id.clock >= end) break;
        if (struct is YSkip) continue;
        final from = struct.id.clock < start ? start : struct.id.clock;
        final structEnd = struct.id.clock + struct.length;
        final to = structEnd > end ? end : structEnd;
        result.add(from == struct.id.clock && to == structEnd
            ? struct
            : YStructStore.sliceForCodec(
                struct, from - struct.id.clock, to - from));
      }
    }
    return result;
  }

  Map<String, dynamic> toJson() => {
        for (final entry in _share.entries) entry.key: entry.value.toJson(),
      };

  /// Typed materialization used by undo snapshots. Unlike [toJson], this
  /// retains the distinction between nested shared types and plain values.
  Map<String, dynamic> snapshotShared() => {
        for (final entry in _share.entries) entry.key: _encodeType(entry.value),
      };

  void restoreSharedSnapshot(Map<String, dynamic> values) {
    for (final entry in values.entries) {
      final root = _share[entry.key];
      if (root != null) _restoreType(root, entry.value);
    }
    for (final type in _share.values) {
      if (type is YText) type.rebuildIndexes(store);
      if (type is YXmlElement) {
        (type.containerFor(attribute: false) as YText).rebuildIndexes(store);
      }
    }
  }

  dynamic _encodeType(YType type) {
    if (type is YXmlElement) {
      return {
        'kind': 'xml',
        'name': type.name,
        'ref': type.legacyTypeRef,
        'children': _encodeType(type.containerFor(attribute: false)),
        'attrs': _encodeType(type.containerFor(attribute: true)),
      };
    }
    if (type is YText) {
      return {'kind': 'text', 'value': type.text, 'delta': type.toDelta()};
    }
    if (type is YArray) {
      return {
        'kind': 'array',
        'values': type.rawValues.map(_encodeValue).toList(growable: false),
      };
    }
    if (type is YMap) {
      return {
        'kind': 'map',
        'values': {
          for (final entry in type.rawEntries)
            entry.key: _encodeValue(entry.value),
        },
      };
    }
    throw StateError('Unsupported shared type ${type.runtimeType}');
  }

  dynamic _encodeValue(dynamic value) {
    if (value is YType) return _encodeType(value);
    if (value is Map) {
      return {
        'kind': 'value-map',
        'values': {
          for (final entry in value.entries)
            '${entry.key}': _encodeValue(entry.value),
        },
      };
    }
    if (value is List) {
      return {
        'kind': 'value-list',
        'values': value.map(_encodeValue).toList(growable: false),
      };
    }
    return {'kind': 'value', 'value': value};
  }

  void _restoreType(YType target, dynamic encoded) {
    if (encoded is! Map) return;
    final kind = encoded['kind'];
    if (target is YXmlElement && kind == 'xml') {
      _restoreType(target.containerFor(attribute: false), encoded['children']);
      _restoreType(target.containerFor(attribute: true), encoded['attrs']);
      return;
    }
    if (target is YText && kind == 'text') {
      final delta = encoded['delta'];
      if (delta is List) {
        target.restoreFromJson('');
        var offset = 0;
        for (final entry in delta) {
          if (entry is! Map || !entry.containsKey('insert')) continue;
          if (entry['insert'] is! String) {
            target.insertEmbed(
                offset,
                entry['insert'],
                entry['attributes'] is Map
                    ? Map<String, dynamic>.from(entry['attributes'] as Map)
                    : null);
            offset += 1;
            continue;
          }
          final text = entry['insert'] as String;
          target.insert(offset, text);
          final attrs = entry['attributes'];
          if (attrs is Map && attrs.isNotEmpty) {
            target.format(
                offset, text.length, Map<String, dynamic>.from(attrs));
          }
          offset += text.length;
        }
      } else {
        target.restoreFromJson(
            encoded['value'] is String ? encoded['value'] : '');
      }
      return;
    }
    if (target is YArray && kind == 'array' && encoded['values'] is List) {
      final old = target.rawValues.toList();
      final next = <dynamic>[];
      final encodedValues = encoded['values'] as List;
      for (var i = 0; i < encodedValues.length; i++) {
        final prior = i < old.length ? old[i] : null;
        next.add(_decodeValue(encodedValues[i], prior));
      }
      target.restoreMaterialized(next);
      return;
    }
    if (target is YMap && kind == 'map' && encoded['values'] is Map) {
      final old = {
        for (final entry in target.rawEntries) entry.key: entry.value
      };
      final next = <String, dynamic>{};
      for (final entry in (encoded['values'] as Map).entries) {
        next['${entry.key}'] = _decodeValue(entry.value, old['${entry.key}']);
      }
      target.restoreMaterialized(next);
    }
  }

  dynamic _decodeValue(dynamic encoded, dynamic prior) {
    if (encoded is! Map) return encoded;
    final kind = encoded['kind'];
    if (kind == 'xml') {
      final target = prior is YXmlElement
          ? prior
          : YXmlElement(encoded['name'] as String?, encoded['ref'] as int?);
      _restoreType(target, encoded);
      return target;
    }
    if (kind == 'text') {
      final target = prior is YText ? prior : YText();
      _restoreType(target, encoded);
      return target;
    }
    if (kind == 'array') {
      final target = prior is YArray ? prior : YArray();
      _restoreType(target, encoded);
      return target;
    }
    if (kind == 'map') {
      final target = prior is YMap ? prior : YMap();
      _restoreType(target, encoded);
      return target;
    }
    if (kind == 'value-map' && encoded['values'] is Map) {
      return {
        for (final entry in (encoded['values'] as Map).entries)
          '${entry.key}': _decodeValue(entry.value, null),
      };
    }
    if (kind == 'value-list' && encoded['values'] is List) {
      return (encoded['values'] as List)
          .map((value) => _decodeValue(value, null))
          .toList(growable: false);
    }
    return encoded['value'];
  }

  /// Restores materialized shared values for local history operations. This
  /// deliberately bypasses struct allocation; the CRDT store is restored by
  /// [YUndoManager] alongside these values.
  void restoreFromJson(Map<String, dynamic> values) {
    for (final entry in values.entries) {
      final type = _share[entry.key];
      final value = entry.value;
      if (type is YText && value is String) {
        type.restoreFromJson(value);
      } else if (type is YArray && value is List) {
        type.restoreFromJson(value);
      } else if (type is YMap && value is Map) {
        type.restoreFromJson(Map<String, dynamic>.from(value));
      }
    }
    for (final type in _share.values) {
      if (type is YText) type.rebuildIndexes(store);
    }
  }

  /// Materializes a decoded remote item in the corresponding shared type.
  /// Struct-store integration remains separate so this method never creates
  /// a second local update.
  void applyRemoteItem(YItem item) {
    if (item.deleted) return;
    if (item.content is YDeletedContent) {
      _applyRemoteGcItem(item);
      return;
    }
    // Yjs Item.integrate: an item whose parent type was deleted is
    // integrated as deleted.
    final parentItem = parentItemIdOf(item);
    if (parentItem != null) {
      final entry = store.getIndex(parentItem);
      if (entry.index >= 0 &&
          entry.structs[entry.index].deleted &&
          store.getIndex(item.id).index >= 0) {
        store.deleteRange(item.id, item.length);
        return;
      }
    }
    final resolvedSub = _parentSubFor(item);
    if (item.content case YTypeContent(:final typeRef, :final key)) {
      final nested = switch (typeRef) {
        0 => YArray(),
        1 => YMap(),
        // 2 = YTextRefID; 6 = YXmlTextRefID (a Y.Text subtype).
        2 || 6 => YText(),
        // YXmlElementRefID / YXmlHookRefID (named) and YXmlFragmentRefID:
        // the unified Yjs v14 type.
        3 || 5 => YXmlElement(key ?? '', typeRef),
        4 => YXmlElement(null, typeRef),
        _ => null,
      };
      if (nested == null) return;
      final owner = _parentTypeFor(item);
      if (owner is YMap && resolvedSub != null) {
        owner.applyRemote(resolvedSub, nested,
            id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      } else if (owner is YArray) {
        owner.applyRemote([nested],
            id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      } else if (owner is YText) {
        owner.applyRemote(_embedPlaceholder,
            id: item.id,
            origin: item.origin,
            rightOrigin: item.rightOrigin,
            isEmbed: true,
            embed: nested);
      }
      return;
    }
    if (item.content case YDocContent(:final guid, :final options)) {
      final existing = _subdocs.where((d) => d.guid == guid).firstOrNull;
      final opts = options is Map ? Map<String, dynamic>.from(options) : null;
      final subdoc = existing ??
          YDoc(
            guid: guid,
            autoLoad: opts?['autoLoad'] == true,
            meta: opts?['meta'] is Map
                ? Map<String, dynamic>.from(opts!['meta'] as Map)
                : null,
          );
      final owner = _parentTypeFor(item);
      if (owner is YMap && resolvedSub != null) {
        owner.applyRemote(resolvedSub, subdoc,
            id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      } else if (owner is YArray) {
        owner.applyRemote([subdoc],
            id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      }
      return;
    }
    final owner = item.parent is String ||
            item.parent is YId ||
            resolvedSub != null ||
            item.origin != null ||
            item.rightOrigin != null
        ? _parentTypeFor(item)
        : null;
    if (owner is YMap && resolvedSub != null) {
      // A map entry item may hold several (merged) values: the last one is
      // the entry's value (Yjs `content.getContent()[length - 1]`).
      if (item.content is List && item.content.isNotEmpty) {
        owner.applyRemote(resolvedSub, item.content.last,
            id: item.id,
            origin: item.origin,
            rightOrigin: item.rightOrigin,
            length: item.length);
        return;
      }
    }
    if (owner is YText && item.content is YFormatContent) {
      final marker = item.content as YFormatContent;
      owner.applyRemoteFormat(marker.key, marker.value,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      return;
    }
    if (owner is YText && item.content is YEmbedContent) {
      owner.applyRemote(_embedPlaceholder,
          id: item.id,
          origin: item.origin,
          rightOrigin: item.rightOrigin,
          isEmbed: true,
          embed: (item.content as YEmbedContent).value);
      return;
    }
    if (owner is YText && item.content is String) {
      owner.applyRemote(item.content as String,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      return;
    }
    if (owner is YText && item.content is List) {
      // value runs (Yjs ContentAny) among the children of a unified type
      owner.applyRemote('',
          id: item.id,
          origin: item.origin,
          rightOrigin: item.rightOrigin,
          values: List<dynamic>.of(item.content as List));
      return;
    }
    if (owner is YArray && item.content is List) {
      owner.applyRemote(item.content as List,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      return;
    }
    final parent = _rootNameFor(item);
    if (parent == null || (parent.isEmpty && !_share.containsKey(''))) {
      return;
    }
    final content = item.content;
    if (content is YFormatContent) {
      getText(parent).applyRemoteFormat(content.key, content.value,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
    } else if (content is YEmbedContent) {
      getText(parent).applyRemote(_embedPlaceholder,
          id: item.id,
          origin: item.origin,
          rightOrigin: item.rightOrigin,
          isEmbed: true,
          embed: content.value);
    } else if (content is String) {
      final target = getText(parent);
      target.applyRemote(content,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
    } else if (content is List) {
      if (resolvedSub != null && content.isNotEmpty) {
        getMap(parent).applyRemote(resolvedSub, content.last,
            id: item.id,
            origin: item.origin,
            rightOrigin: item.rightOrigin,
            length: item.length);
      } else {
        getArray(parent).applyRemote(content,
            id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
      }
    }
  }

  /// Integrates a garbage-collected item (Yjs `ContentDeleted`) into the
  /// item list of its parent type as a deleted node, so that YATA finds the
  /// origins of later items. A root that was not declared yet is not
  /// created for it (its kind is unknown).
  void _applyRemoteGcItem(YItem item) {
    YItem? current = item;
    while (current != null) {
      final parent = current.parent;
      if (parent is YId) break;
      if (parent is String && parent.isNotEmpty) {
        if (!_share.containsKey(parent)) return;
        break;
      }
      final causal = current.origin ?? current.rightOrigin;
      if (causal == null) break;
      final entry = store.getIndex(causal);
      if (entry.index < 0) return;
      final previous = entry.structs[entry.index];
      if (previous is! YItem || identical(previous, current)) return;
      if (previous.content is YDeletedContent) {
        current = previous;
        continue;
      }
      break;
    }
    final owner = _parentTypeFor(item);
    final sub = _parentSubFor(item);
    if (owner is YMap && sub != null) {
      owner.applyRemoteGc(sub, item.length,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
    } else if (owner is YArray) {
      owner.applyRemoteGc(item.length,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
    } else if (owner is YText) {
      owner.applyRemoteGc(item.length,
          id: item.id, origin: item.origin, rightOrigin: item.rightOrigin);
    }
  }

  YType? resolveParentType(YItem item) => _parentTypeFor(item);

  String? resolveParentSub(YItem item) => _parentSubFor(item);

  String? _parentSubFor(YItem item) {
    if (item.parentSub != null) return item.parentSub;
    final causal = item.origin ?? item.rightOrigin;
    if (causal == null) return null;
    final index = store.getIndex(causal);
    if (index.index >= 0 && index.structs[index.index] is YItem) {
      final prev = index.structs[index.index] as YItem;
      if (identical(prev, item)) return null;
      return _parentSubFor(prev);
    }
    return null;
  }

  /// [hint] is the content of the item the resolution started from: an
  /// undeclared root is created with the kind its content implies (content
  /// of garbage-collected items implies none).
  YType? _parentTypeFor(YItem item, [Object? hint]) {
    final type = _parentTypeForRaw(item, hint);
    if (type is YXmlElement) {
      return type.containerFor(attribute: _parentSubFor(item) != null);
    }
    return type;
  }

  YType? _parentTypeForRaw(YItem item, Object? hint) {
    final content =
        hint == null || hint is YDeletedContent ? item.content : hint;
    final parent = item.parent;
    if (parent is String && parent.isEmpty) {
      final causal = item.origin ?? item.rightOrigin;
      if (causal != null) {
        final index = store.getIndex(causal);
        if (index.index >= 0 && index.structs[index.index] is YItem) {
          final prev = index.structs[index.index] as YItem;
          if (!identical(prev, item)) return _parentTypeFor(prev, content);
        }
        return null;
      }
      // No origins: the item carries its parent explicitly, so an empty
      // name is the root type named '' (Yjs `doc.get()`). It is only
      // resolved when that root was declared, because low-level structs
      // recorded without a parent also use ''.
      return _share[''];
    }
    if (parent is String) {
      final existing = _share[parent];
      if (existing != null) return existing;
      if (item.parentSub != null) return getMap(parent);
      if (content is YDeletedContent) return null;
      if (content is String ||
          content is YEmbedContent ||
          content is YFormatContent) {
        return getText(parent);
      }
      if (content is List || content is YDocContent) {
        return getArray(parent);
      }
      return getMap(parent);
    }
    if (parent is! YId) return null;
    final index = store.getIndex(parent);
    if (index.index < 0) return null;
    final parentStruct = index.structs[index.index];
    if (parentStruct is! YItem) return null;
    final owner = _parentTypeFor(parentStruct);
    if (owner is YMap) {
      final byId = owner.typeForItemId(parentStruct.id);
      if (byId != null) return byId;
      final sub = _parentSubFor(parentStruct);
      if (sub != null) {
        final nested = owner.get(sub);
        return nested is YType ? nested : null;
      }
      return null;
    }
    if (owner is YArray) return owner.typeForItemId(parentStruct.id) ?? owner;
    if (owner is YText) return owner.typeForItemId(parentStruct.id) ?? owner;
    return owner;
  }

  void applyRemoteDelete(YStruct struct, {int offset = 0, int? length}) {
    if (struct is! YItem) return;
    final take = length ?? struct.length;
    final owner = _parentTypeFor(struct);
    final sub = _parentSubFor(struct);
    if (owner is YText &&
        (struct.content is String ||
            struct.content is YEmbedContent ||
            struct.content is YFormatContent ||
            struct.content is YTypeContent ||
            struct.content is List)) {
      owner.applyRemoteDeleteRange(struct.id, offset, take);
      return;
    }
    if (owner is YArray &&
        (struct.content is List ||
            struct.content is YTypeContent ||
            struct.content is YDocContent)) {
      owner.applyRemoteDeleteRange(struct.id, offset, take);
      return;
    }
    if (owner is YMap && sub != null) {
      owner.applyRemoteDelete(YId(struct.id.client, struct.id.clock + offset),
          key: sub, count: take);
      return;
    }
    final parent = _rootNameFor(struct);
    if (parent == null || (parent.isEmpty && !_share.containsKey(''))) {
      return;
    }
    if (struct.content is String ||
        struct.content is YEmbedContent ||
        struct.content is YFormatContent) {
      getText(parent).applyRemoteDeleteRange(struct.id, offset, take);
    } else if (sub != null) {
      getMap(parent).applyRemoteDelete(
          YId(struct.id.client, struct.id.clock + offset),
          key: sub,
          count: take);
    } else if (struct.content is List) {
      getArray(parent).applyRemoteDeleteRange(struct.id, offset, take);
    }
  }

  String? _rootNameFor(YItem item) {
    if (item.parent is String &&
        ((item.parent as String).isNotEmpty ||
            (item.origin == null && item.rightOrigin == null))) {
      return item.parent as String;
    }
    final origin = item.origin ?? item.rightOrigin;
    if (origin == null) return null;
    final parentStruct = store.getIndex(origin);
    if (parentStruct.index < 0) return null;
    final parentItem = parentStruct.structs[parentStruct.index];
    return parentItem is YItem ? _rootNameFor(parentItem) : null;
  }

  void recordChange(YEvent event) {
    if (_silent > 0) return;
    // Yjs `addChangedTypeToTransaction` ignores types whose item is deleted:
    // emptying a deleted type (or one nested in it) emits no events.
    for (YType? type = event.target; type != null; type = type.parent) {
      if (type.isDeleted) return;
    }
    // Yjs only reports changes on types that existed before the transaction
    // (`addChangedTypeToTransaction`): a type created in this transaction is
    // announced by its parent's insertion event instead.
    final itemId = event.target.parentItemId;
    final before = _beforeState;
    if (_transactionDepth > 0 &&
        before != null &&
        itemId != null &&
        itemId.clock >= before[itemId.client]) {
      return;
    }
    if (_transactionDepth == 0) {
      transact(() {
        _pendingEvents.add(event);
      });
    } else {
      _pendingEvents.add(event);
    }
  }

  /// Record a locally-created CRDT struct and advance this document's clock.
  /// Shared-type materialization and remote replay are separate steps; this
  /// method only records the causal struct in the document store.
  YId recordStruct({
    required int length,
    required dynamic content,
    Object parent = '',
    String? parentSub,
    YId? origin,
    YId? rightOrigin,
  }) {
    if (length <= 0) throw ArgumentError.value(length, 'length');
    if (_transactionDepth == 0) {
      late YId result;
      transact(() {
        result = _recordStruct(
            length: length,
            content: content,
            parent: parent,
            parentSub: parentSub,
            origin: origin,
            rightOrigin: rightOrigin);
      });
      return result;
    }
    return _recordStruct(
        length: length,
        content: content,
        parent: parent,
        parentSub: parentSub,
        origin: origin,
        rightOrigin: rightOrigin);
  }

  YId _recordStruct({
    required int length,
    required dynamic content,
    required Object parent,
    String? parentSub,
    YId? origin,
    YId? rightOrigin,
  }) {
    final id = YId(clientId, store.getClock(clientId));
    final struct = YItem(id, length, content,
        parent: parent,
        parentSub: parentSub,
        origin: origin,
        rightOrigin: rightOrigin);
    store.splitAtOrigins(struct);
    store.add(struct);
    return id;
  }
}

const _embedPlaceholder = '\uFFFC';

class _TransactionCleanup {
  final Object? origin;
  final bool local;
  final Map<Object?, Object?> meta;
  final List<YEvent> events;
  final YStateVector beforeState;
  final YStateVector afterState;
  final YIdSet deleteSet;
  final Set<YDoc> subdocsAdded;
  final Set<YDoc> subdocsRemoved;
  final Set<YDoc> subdocsLoaded;

  _TransactionCleanup({
    required this.origin,
    required this.local,
    required this.meta,
    required this.events,
    required this.beforeState,
    required this.afterState,
    required this.deleteSet,
    required this.subdocsAdded,
    required this.subdocsRemoved,
    required this.subdocsLoaded,
  });
}

/// Yjs `gcIdSet(doc, ids, gcFilter)`.
void gcIdSet(YDoc doc, YIdSet ids, [bool Function(YItem item)? gcFilter]) =>
    doc.gcIdSet(ids, gcFilter);
