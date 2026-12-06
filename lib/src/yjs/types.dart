library;

import 'dart:collection';
import 'dart:convert';

import 'diff_renderer.dart';
import 'doc.dart';
import 'events.dart';
import 'id.dart';
import 'ids.dart';
import 'renderer.dart';
import 'structs.dart';

part 'xml.dart';

class _YataNode<T> {
  YId id;
  int length;
  T payload;
  bool deleted;
  YId? origin;
  YId? rightOrigin;

  _YataNode({
    required this.id,
    required this.length,
    required this.payload,
    this.deleted = false,
    this.origin,
    this.rightOrigin,
  });

  YId get lastId => YId(id.client, id.clock + length - 1);
}

int _findNodeIndexContaining<T>(List<_YataNode<T>> nodes, YId target) {
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    if (node.id.client == target.client &&
        target.clock >= node.id.clock &&
        target.clock < node.id.clock + node.length) {
      return i;
    }
  }
  return -1;
}

void _splitNodeAt<T>(
  List<_YataNode<T>> nodes,
  int index,
  int offset,
  T Function(T payload, int start, int end) slicePayload,
) {
  final node = nodes[index];
  if (offset <= 0 || offset >= node.length) return;
  final left = _YataNode<T>(
    id: node.id,
    length: offset,
    payload: slicePayload(node.payload, 0, offset),
    deleted: node.deleted,
    origin: node.origin,
    rightOrigin: node.rightOrigin,
  );
  final right = _YataNode<T>(
    id: YId(node.id.client, node.id.clock + offset),
    length: node.length - offset,
    payload: slicePayload(node.payload, offset, node.length),
    deleted: node.deleted,
    origin: YId(node.id.client, node.id.clock + offset - 1),
    rightOrigin: node.rightOrigin,
  );
  nodes[index] = left;
  nodes.insert(index + 1, right);
}

bool _isRangeCovered<T>(List<_YataNode<T>> nodes, YId id, int length) {
  var clock = id.clock;
  final end = id.clock + length;
  while (clock < end) {
    final idx = _findNodeIndexContaining(nodes, YId(id.client, clock));
    if (idx < 0) return false;
    final node = nodes[idx];
    clock = node.id.clock + node.length;
  }
  return true;
}

/// Integrates [item] into [nodes] using Yjs's YATA conflict resolution
/// algorithm. Returns the insertion index in [nodes], or `-1` if [item] was
/// already integrated.
int _integrateYata<T>(
  List<_YataNode<T>> nodes,
  _YataNode<T> item,
  T Function(T payload, int start, int end) slicePayload,
) {
  if (_isRangeCovered(nodes, item.id, item.length)) return -1;

  var leftIndex = -1;
  var originFound = false;
  if (item.origin != null) {
    final idx = _findNodeIndexContaining(nodes, item.origin!);
    if (idx >= 0) {
      originFound = true;
      final node = nodes[idx];
      final offset = item.origin!.clock - node.id.clock;
      if (offset < node.length - 1) {
        _splitNodeAt(nodes, idx, offset + 1, slicePayload);
      }
      leftIndex = idx;
    }
  }

  var rightIndex = nodes.length;
  if (item.rightOrigin != null) {
    final idx = _findNodeIndexContaining(nodes, item.rightOrigin!);
    if (idx >= 0) {
      final node = nodes[idx];
      final offset = item.rightOrigin!.clock - node.id.clock;
      if (offset > 0) {
        _splitNodeAt(nodes, idx, offset, slicePayload);
        rightIndex = idx + 1;
      } else {
        rightIndex = idx;
      }
    }
  }

  if (item.origin != null && !originFound && item.rightOrigin == null) {
    leftIndex = nodes.length - 1;
    rightIndex = nodes.length;
  }

  if (rightIndex <= leftIndex) {
    rightIndex = leftIndex + 1;
  }

  var insertPos = leftIndex + 1;
  final conflictingItems = <YId>{};
  final itemsBeforeOrigin = <YId>{};

  for (var o = leftIndex + 1; o < rightIndex; o++) {
    final other = nodes[o];
    // Hand-crafted format markers with an explicit origin and no rightOrigin
    // anchor immediately after origin rather than crossing origin's contiguous
    // successor from the same client.
    if (item.payload is _FormatPayload &&
        item.origin != null &&
        item.rightOrigin == null &&
        other.id.client == item.origin!.client &&
        other.id.clock == item.origin!.clock + 1) {
      break;
    }
    itemsBeforeOrigin.add(other.lastId);
    conflictingItems.add(other.lastId);

    if (other.origin == item.origin) {
      if (_compareIds(other.id, item.id) < 0) {
        insertPos = o + 1;
        conflictingItems.clear();
      } else if (other.rightOrigin == item.rightOrigin) {
        break;
      }
    } else if (other.origin != null &&
        itemsBeforeOrigin.contains(other.origin)) {
      if (!conflictingItems.contains(other.origin)) {
        insertPos = o + 1;
        conflictingItems.clear();
      }
    } else {
      break;
    }
  }

  nodes.insert(insertPos, item);
  return insertPos;
}

bool _deleteYataRange<T>(
  List<_YataNode<T>> nodes,
  YId id,
  int offset,
  int count,
  T Function(T payload, int start, int end) slicePayload,
) {
  var changed = false;
  var clock = id.clock + offset;
  final end = clock + count;
  while (clock < end) {
    final idx = _findNodeIndexContaining(nodes, YId(id.client, clock));
    if (idx < 0) {
      clock++;
      continue;
    }
    var node = nodes[idx];
    final startOffset = clock - node.id.clock;
    if (startOffset > 0) {
      _splitNodeAt(nodes, idx, startOffset, slicePayload);
      continue;
    }
    final remaining = end - clock;
    if (remaining < node.length) {
      _splitNodeAt(nodes, idx, remaining, slicePayload);
      node = nodes[idx];
    }
    if (!node.deleted) {
      node.deleted = true;
      changed = true;
    }
    clock += node.length;
  }
  return changed;
}

abstract class YType {
  YDoc? _doc;
  YType? _parent;
  String? _parentKey;

  /// The unified type ([YXmlElement]) whose child list or attributes this
  /// internal container holds. Containers delegate their parent, item,
  /// deletion state and events to the host.
  YXmlElement? _host;
  final List<YObserver> _observers = [];
  final List<YDeepObserver> _deepObservers = [];
  int _localClock = 0;
  bool _deleted = false;

  YDoc? get doc => _doc;

  /// Whether the item holding this type was deleted (Yjs
  /// `type._item.deleted`). A deleted type is emptied (its children are
  /// deleted with it) and emits no further events.
  bool get isDeleted => _host?.isDeleted ?? _deleted;

  /// Marks this type as deleted together with its item. Internal to the
  /// Yjs port: called by [YDoc] when the item holding the type is deleted.
  void markDeleted() => _deleted = true;
  YType? get parent {
    final p = _parent;
    return p == null ? null : (p._host ?? p);
  }

  String? get parentKey => _host != null ? _host!.parentKey : _parentKey;

  /// The public type this type belongs to: the [YXmlElement] for its
  /// internal child-list / attribute containers, otherwise this type.
  YType get hostType => _host ?? this;

  /// The internal container holding the items of this type: for a
  /// [YXmlElement] its attribute map ([attribute], items with a
  /// `parentSub`) or its child list; otherwise this type itself.
  YType containerFor({required bool attribute}) => this;

  YId _nextLocalId(int length) {
    final id = YId(-1, _localClock);
    _localClock += length;
    return id;
  }

  /// Causal item that owns this nested shared type, when integrated.
  YId? get parentItemId => _parentItemId;

  /// Causal ranges of every child item of this type (including deleted and
  /// overwritten ones), used to delete the children together with the type
  /// item like Yjs `ContentType.delete`.
  List<(YId, int)> childRanges() {
    final self = this;
    if (self is YXmlElement) {
      return [...self._children.childRanges(), ...self._attrs.childRanges()];
    }
    final Iterable<_YataNode<dynamic>> nodes = switch (self) {
      YMap() => self._keyNodes.values.expand((nodes) => nodes),
      YArray() => self._nodes,
      YText() => self._nodes,
      _ => const [],
    };
    return [
      for (final node in nodes)
        if (node.id.client >= 0) (node.id, node.length)
    ];
  }

  /// Whether the item starting at [rightId] directly follows the item
  /// ending at [leftLastId] in this type's item list (the list of [key] for
  /// map entries), deleted items included (Yjs `left.right === right`).
  bool itemFollows(YId leftLastId, YId rightId, String? key) {
    final self = this;
    final List<_YataNode<dynamic>>? nodes = switch (self) {
      YMap() => key == null ? null : self._keyNodes[key],
      YArray() => self._nodes,
      YText() => self._nodes,
      _ => null,
    };
    if (nodes == null) return false;
    final idx = _findNodeIndexContaining(nodes, leftLastId);
    if (idx < 0) return false;
    final node = nodes[idx];
    if (leftLastId.clock < node.lastId.clock) {
      return rightId == YId(leftLastId.client, leftLastId.clock + 1);
    }
    return idx + 1 < nodes.length && nodes[idx + 1].id == rightId;
  }

  YId? get _parentItemId {
    final host = _host;
    if (host != null) return host._parentItemId;
    final owner = _parent;
    if (owner is YMap && _parentKey != null) {
      return owner._itemIdForKey(_parentKey!);
    }
    if (owner is YArray) return owner._itemIdForValue(this);
    if (owner is YText) return owner._itemIdForEmbed(this);
    return null;
  }

  void integrate(YDoc doc, YType? parent, String? parentKey) {
    if (_doc != null && !identical(_doc, doc)) {
      throw StateError('A YType cannot be integrated into two documents');
    }
    _doc = doc;
    _parent = parent;
    _parentKey = parentKey;
    if (this is YMap) {
      for (final entry in (this as YMap)._values.entries) {
        final value = entry.value;
        if (value is YType) {
          value.integrate(doc, this, entry.key);
        } else if (value is YDoc) {
          doc.registerSubdoc(value);
        }
      }
    } else if (this is YArray) {
      for (final value in (this as YArray)._values) {
        if (value is YType) {
          value.integrate(doc, this, null);
        } else if (value is YDoc) {
          doc.registerSubdoc(value);
        }
      }
    } else if (this is YText) {
      for (final node in (this as YText)._nodes) {
        if (node.deleted) continue;
        final payload = node.payload;
        if (payload is _EmbedPayload && payload.embed is YType) {
          (payload.embed as YType).integrate(doc, this, null);
        }
      }
    }
  }

  /// Emits the materialized content that existed before this type was
  /// integrated into a parent item. The parent item id must already be known,
  /// otherwise nested structs would lose their causal parent on the wire.
  void emitInitialStructs(YId parentId) {
    final currentDoc = _doc;
    if (currentDoc == null) return;
    final self = this;
    if (self is YXmlElement) {
      self._children.emitInitialStructs(parentId);
      self._attrs.emitInitialStructs(parentId);
      return;
    }
    if (this is YText) {
      final ytext = this as YText;
      final liveNodes = ytext._nodes.where((n) => !n.deleted).toList();
      ytext._nodes.clear();
      YId? prevId;
      for (final node in liveNodes) {
        final payload = node.payload;
        if (payload is _TextRunPayload) {
          final id = currentDoc.recordStruct(
            length: payload.text.length,
            content: payload.text,
            parent: parentId,
            origin: prevId,
          );
          final nextNode = _YataNode<_YTextNodePayload>(
            id: id,
            length: payload.text.length,
            payload: payload,
            origin: prevId,
          );
          ytext._nodes.add(nextNode);
          prevId = nextNode.lastId;
        } else if (payload is _EmbedPayload) {
          final embed = payload.embed;
          final content =
              embed is YType ? YMap._typeContent(embed) : YEmbedContent(embed);
          final id = currentDoc.recordStruct(
            length: 1,
            content: content,
            parent: parentId,
            origin: prevId,
          );
          final nextNode = _YataNode<_YTextNodePayload>(
            id: id,
            length: 1,
            payload: payload,
            origin: prevId,
          );
          ytext._nodes.add(nextNode);
          if (embed is YType) {
            embed.integrate(currentDoc, ytext, null);
            embed.emitInitialStructs(id);
          }
          prevId = nextNode.lastId;
        } else if (payload is _ValuesPayload) {
          final values = List<dynamic>.of(payload.values);
          final id = currentDoc.recordStruct(
            length: values.length,
            content: values,
            parent: parentId,
            origin: prevId,
          );
          final nextNode = _YataNode<_YTextNodePayload>(
            id: id,
            length: values.length,
            payload: _ValuesPayload(values),
            origin: prevId,
          );
          ytext._nodes.add(nextNode);
          prevId = nextNode.lastId;
        } else if (payload is _FormatPayload) {
          final id = currentDoc.recordStruct(
            length: 1,
            content: YFormatContent(payload.key, payload.value),
            parent: parentId,
            origin: prevId,
          );
          final nextNode = _YataNode<_YTextNodePayload>(
            id: id,
            length: 1,
            payload: payload,
            origin: prevId,
          );
          ytext._nodes.add(nextNode);
          prevId = nextNode.lastId;
        }
      }
      ytext._rebuildMaterialized();
      return;
    }
    if (this is YMap) {
      final map = this as YMap;
      final entries = map._values.entries.toList();
      map._keyNodes.clear();
      for (final entry in entries) {
        final value = entry.value;
        final content = value is YType
            ? YMap._typeContent(value, key: entry.key)
            : value is YDoc
                ? YMap._docContent(value)
                : <dynamic>[value];
        final id = currentDoc.recordStruct(
          length: 1,
          content: content,
          parent: parentId,
          parentSub: entry.key,
        );
        map._keyNodes[entry.key] = [
          _YataNode<dynamic>(id: id, length: 1, payload: value),
        ];
        if (value is YType) {
          value.integrate(currentDoc, map, entry.key);
          value.emitInitialStructs(id);
        } else if (value is YDoc) {
          currentDoc.registerSubdoc(value);
        }
      }
      return;
    }
    if (this is YArray) {
      final array = this as YArray;
      final snapshot = List<dynamic>.of(array._values);
      array._nodes.clear();
      var index = 0;
      YId? prevId;
      while (index < snapshot.length) {
        final value = snapshot[index];
        if (value is YType || value is YDoc) {
          final content = value is YType
              ? YMap._typeContent(value)
              : YMap._docContent(value as YDoc);
          final id = currentDoc.recordStruct(
            length: 1,
            content: content,
            parent: parentId,
            origin: prevId,
          );
          final node = _YataNode<List<dynamic>>(
            id: id,
            length: 1,
            payload: [value],
            origin: prevId,
          );
          array._nodes.add(node);
          if (value is YType) {
            value.integrate(currentDoc, array, null);
            value.emitInitialStructs(id);
          } else if (value is YDoc) {
            currentDoc.registerSubdoc(value);
          }
          prevId = node.lastId;
          index++;
          continue;
        }
        final start = index;
        while (index < snapshot.length &&
            snapshot[index] is! YType &&
            snapshot[index] is! YDoc) {
          index++;
        }
        final values = snapshot.sublist(start, index);
        final id = currentDoc.recordStruct(
          length: values.length,
          content: values,
          parent: parentId,
          origin: prevId,
        );
        final node = _YataNode<List<dynamic>>(
          id: id,
          length: values.length,
          payload: values,
          origin: prevId,
        );
        array._nodes.add(node);
        prevId = node.lastId;
      }
      array._rebuildValues();
    }
  }

  void observe(YObserver observer) => _observers.add(observer);
  void unobserve(YObserver observer) => _observers.remove(observer);
  void observeDeep(YDeepObserver observer) => _deepObservers.add(observer);
  void unobserveDeep(YDeepObserver observer) => _deepObservers.remove(observer);

  void _emitEvent(YEvent event) {
    final host = _host;
    if (host != null) {
      host._emitEvent(YEvent(
        target: host,
        keysChanged: event.keysChanged,
        delta: event.delta,
        keys: event.keys,
        added: event.added,
        deleted: event.deleted,
      ));
      return;
    }
    final currentDoc = _doc;
    if (currentDoc == null) return;
    currentDoc.recordChange(event);
  }

  YType clone();

  dynamic toJson();

  static bool _isAncestorOrSelf(YType ancestor, YType node) {
    YType? current = node;
    while (current != null) {
      if (identical(current, ancestor)) return true;
      current = current.parent;
    }
    return false;
  }

  /// Calls the observers of this type and the deep observers of its
  /// ancestors. When [errors] is given, observer exceptions are collected
  /// there and every remaining observer still runs (Yjs `callAll`).
  void notifyTransaction(List<YEvent> events, Set<YType> deepNotified,
      {YTransaction? transaction, List<(Object, StackTrace)>? errors}) {
    void guarded(void Function() call) {
      if (errors == null) return call();
      try {
        call();
      } catch (error, stack) {
        errors.add((error, stack));
      }
    }

    // Shallow observers get one event per transaction (Yjs semantics);
    // deep observers keep the per-operation events of the transaction.
    final own = _observers.isEmpty
        ? const <YEvent>[]
        : YEvent.mergeTransactionEvents(
                events.where((event) => identical(event.target, this)).toList())
            .map((event) => event.forTarget(this, transaction: transaction))
            .toList();
    for (final event in own) {
      for (final observer in List<YObserver>.of(_observers)) {
        guarded(() => observer(event));
      }
    }
    if (events.isNotEmpty && deepNotified.add(this)) {
      final relevant = events
          .where((event) => _isAncestorOrSelf(this, event.target))
          .map((event) => event.forTarget(this, transaction: transaction))
          .toList(growable: false);
      if (relevant.isNotEmpty) {
        for (final observer in List<YDeepObserver>.of(_deepObservers)) {
          guarded(() => observer(relevant));
        }
      }
    }
    _parent?.notifyTransaction(events, deepNotified,
        transaction: transaction, errors: errors);
  }

  // ---------------------------------------------------------------------
  // Yjs v14 renderer / RDT surface (`useRenderer`, the maintained `delta`
  // cache, the `'delta'` and `'destroy'` channels).

  YAbstractRenderer? _renderer;
  Object? _deltaState;
  YRendererChangeListener? _rendererChangeHandler;
  final List<YDeltaListener> _deltaListeners = [];
  final List<void Function(YType type)> _destroyListeners = [];

  /// The active default renderer (Yjs `type._renderer`): used by `toDelta`,
  /// `applyDelta` and event deltas whenever no explicit renderer is passed.
  YAbstractRenderer? get renderer => _renderer;

  /// Whether the deep-delta cache is materialized (Yjs `type._delta !==
  /// null`).
  bool get hasDeltaCache => _deltaState != null;

  /// Yjs `type.on('delta', f)`: called with the change (a delta of ops for
  /// sequence types, an attribute change map for [YMap]) and the origin of
  /// the transaction (`null` for renderer switches).
  void onDelta(YDeltaListener listener) => _deltaListeners.add(listener);
  void offDelta(YDeltaListener listener) => _deltaListeners.remove(listener);

  /// Yjs `type.on('destroy', f)`.
  void onDestroy(void Function(YType type) listener) =>
      _destroyListeners.add(listener);
  void offDestroy(void Function(YType type) listener) =>
      _destroyListeners.remove(listener);

  /// Full render of the current state with [renderer] as a cache state.
  Object _renderState(YAbstractRenderer? renderer);

  /// Change render of [itemsToRender]; `null` when it changes nothing.
  Object? _renderChange(YAbstractRenderer? renderer, YIdSet itemsToRender,
      {bool retainInserts = false,
      bool retainDeletes = false,
      YIdSet? insertedItems,
      Set<String>? keys});

  void _applyChangeToState(Object state, Object change);

  /// The change turning the cache state [a] into [b]; `null` if empty.
  Object? _diffStates(Object a, Object b);

  /// The maintained deep-delta cache (Yjs `type.delta`), materialized on
  /// first access and kept current on every change.
  Object get _delta => _deltaState ??= _renderState(_renderer);

  /// Yjs `clearCache()`: drops the maintained delta cache.
  void clearCache() => _deltaState = null;

  /// Yjs `useRenderer(renderer)`: changes the default renderer. A
  /// maintained cache is re-rendered and `'delta'` listeners receive the
  /// difference (with a `null` origin).
  YType useRenderer(YAbstractRenderer? renderer) {
    final prev = _renderer;
    if (identical(renderer, prev)) return this;
    final handler = _rendererChangeHandler;
    if (handler != null) {
      prev?.offChange(handler);
      _rendererChangeHandler = null;
    }
    if (renderer != null && _rendererChangeHandler == null) {
      final h = _rendererChangeHandler =
          (changes, origin, local) => _applyRendererChange(changes, origin);
      renderer.onChange(h);
    }
    final hasDeltaListeners = _deltaListeners.isNotEmpty;
    if (_deltaState != null || hasDeltaListeners) {
      final oldState = _deltaState ?? _renderState(_renderer);
      _renderer = renderer;
      final newState = _renderState(renderer);
      if (_deltaState != null) _deltaState = newState;
      if (hasDeltaListeners) {
        final d = _diffStates(oldState, newState);
        if (d != null) _emitDelta(d, null);
      }
    } else {
      _renderer = renderer;
    }
    return this;
  }

  /// Yjs `destroy()` (RDT teardown): emits `'destroy'`, detaches the active
  /// renderer, drops the cache and unregisters the RDT listeners. The CRDT
  /// content and the observers are left untouched.
  void destroy() {
    final handler = _rendererChangeHandler;
    if (handler != null) {
      _renderer?.offChange(handler);
      _rendererChangeHandler = null;
    }
    _renderer = null;
    _deltaState = null;
    for (final listener in List<void Function(YType)>.of(_destroyListeners)) {
      listener(this);
    }
    _destroyListeners.clear();
    _deltaListeners.clear();
  }

  void _emitDelta(Object change, Object? origin) {
    for (final listener in List<YDeltaListener>.of(_deltaListeners)) {
      listener(change, origin);
    }
  }

  /// Keys of this type changed by [transaction] (maps only).
  Set<String> _keysChangedBy(YTransaction transaction) => {
        for (final event in transaction.events)
          if (identical(event.target, this)) ...event.keysChanged
      };

  /// Yjs `YEvent.getDelta({ renderer })`: the change of [transaction] on
  /// this type rendered with [renderer].
  Object? renderTransactionChange(
      YTransaction transaction, YAbstractRenderer? renderer) {
    final insertSet = transaction.insertSet;
    final deleteSet = transaction.deleteSet;
    // content both inserted AND deleted by this transaction is invisible,
    // unless the renderer still renders it
    final both = intersectSets(insertSet, deleteSet);
    final itemsToRender = mergeIdSets((both.isEmpty || renderer == null)
        ? [diffIdSet(insertSet, deleteSet), diffIdSet(deleteSet, insertSet)]
        : [
            diffIdSet(insertSet, deleteSet),
            diffIdSet(deleteSet, insertSet),
            intersectSets(both, renderer.attributed)
          ]);
    return _renderChange(renderer, itemsToRender,
        retainDeletes: true,
        insertedItems: insertSet,
        keys: _keysChangedBy(transaction));
  }

  /// Yjs `typeApplyRendererChange`: attribution corrections of the active
  /// renderer (e.g. an accepted suggestion) update the cache and are
  /// emitted on the `'delta'` channel.
  void _applyRendererChange(YIdSet changes, Object? origin) {
    if ((_deltaState == null && _deltaListeners.isEmpty) || doc == null) {
      return;
    }
    final change = _renderChange(_renderer, changes,
        retainInserts: true, retainDeletes: true);
    if (change == null) return;
    final state = _deltaState;
    if (state != null) _applyChangeToState(state, change);
    _emitDelta(change, origin);
  }
}

/// Listener of the RDT `'delta'` channel ([YType.onDelta]).
typedef YDeltaListener = void Function(Object change, Object? origin);

/// Yjs `cleanupTransactions` `'delta'` channel: keeps the maintained delta
/// caches current and emits the change of [transaction] to `'delta'`
/// listeners of every changed type and its ancestors.
void yTypesApplyTransactionDeltas(
    YTransaction transaction, void Function(void Function()) guarded) {
  for (final type in transaction.changedParentTypes.keys) {
    if (type.isDeleted && type._renderer == null) continue;
    if (type._deltaState == null && type._deltaListeners.isEmpty) continue;
    guarded(() {
      final change = type.renderTransactionChange(transaction, type._renderer);
      if (change == null) return;
      final state = type._deltaState;
      if (state != null) type._applyChangeToState(state, change);
      type._emitDelta(change, transaction.origin);
    });
  }
}

class YMap extends YType {
  final Map<String, dynamic> _values = {};
  final Map<String, List<_YataNode<dynamic>>> _keyNodes = {};
  final Map<String, Set<YId>> _preTombstones = {};
  final Set<YId> _unknownKeyTombstones = {};

  dynamic get(String key) => _values[key];
  bool containsKey(String key) => _values.containsKey(key);
  bool has(String key) => _values.containsKey(key);
  int get length => _values.length;
  int get size => _values.length;
  Iterable<String> get keys => _values.keys;
  Iterable<dynamic> get values => _values.values;
  Iterable<MapEntry<String, dynamic>> get entries => _values.entries;

  void forEach(void Function(String key, dynamic value) f) {
    for (final entry in _values.entries.toList()) {
      f(entry.key, entry.value);
    }
  }

  /// Materialized values used by the document's typed history snapshots.
  Iterable<MapEntry<String, dynamic>> get rawEntries => _values.entries;

  /// The item currently holding every key (the last written one, possibly
  /// deleted), as seen by a [YAbstractRenderer] (Yjs `type._map`).
  Iterable<MapEntry<String, YRenderItem>> renderEntries() sync* {
    for (final entry in _keyNodes.entries) {
      if (entry.value.isEmpty) continue;
      final node = entry.value.last;
      if (identical(node.payload, _gcMapValue)) continue;
      yield MapEntry(
          entry.key,
          YRenderItem(
              node.id, node.length, node.deleted, YRenderAny([node.payload])));
    }
  }

  /// Yjs v14 `toDelta({ renderer }).attrs` (full-state render): every
  /// rendered key as `{type: 'insert', value, attribution?}`. Without a
  /// [renderer] the visible entries render as-is; with an attributing
  /// renderer, attributed (also deleted) entries carry their attribution.
  Map<String, Map<String, dynamic>> toDelta({YAbstractRenderer? renderer}) =>
      renderMapDelta(renderEntries(), renderer ?? _renderer);

  /// The maintained delta cache (Yjs `type.delta`): the live attribute
  /// state, kept current on every change.
  Map<String, Map<String, dynamic>> get delta =>
      _delta as Map<String, Map<String, dynamic>>;

  @override
  Object _renderState(YAbstractRenderer? renderer) =>
      renderMapDelta(renderEntries(), renderer);

  @override
  Object? _renderChange(YAbstractRenderer? renderer, YIdSet itemsToRender,
      {bool retainInserts = false,
      bool retainDeletes = false,
      YIdSet? insertedItems,
      Set<String>? keys}) {
    final change = renderMapDelta(renderEntries(), renderer,
        itemsToRender: itemsToRender,
        keys: keys ?? _keysTouchedBy(itemsToRender));
    return change.isEmpty ? null : change;
  }

  /// Keys with an item in [ids] (Yjs `computeModifiedFromItems`).
  Set<String> _keysTouchedBy(YIdSet ids) => {
        for (final entry in _keyNodes.entries)
          if (entry.value.any((node) =>
              ids.intersects(node.id.client, node.id.clock, node.length)))
            entry.key
      };

  @override
  void _applyChangeToState(Object state, Object change) => applyMapDelta(
      state as Map<String, Map<String, dynamic>>,
      change as Map<String, Map<String, dynamic>>);

  @override
  Object? _diffStates(Object a, Object b) {
    final d = diffMapDeltas(a as Map<String, Map<String, dynamic>>,
        b as Map<String, Map<String, dynamic>>);
    return d.isEmpty ? null : d;
  }

  YId? _itemIdForKey(String key) {
    final nodes = _keyNodes[key];
    if (nodes == null || nodes.isEmpty) return null;
    final last = nodes.last;
    return last.deleted ? null : last.id;
  }

  /// Ids of every item written under [key], in list order (including
  /// overwritten and deleted ones).
  List<YId> keyNodeIds(String key) =>
      [for (final node in _keyNodes[key] ?? const []) node.id];

  YId? lastNodeIdForKey(String key) {
    final nodes = _keyNodes[key];
    if (nodes == null || nodes.isEmpty) return null;
    return nodes.last.lastId;
  }

  YType? typeForItemId(YId id) {
    for (final nodes in _keyNodes.values) {
      for (final node in nodes) {
        if (node.id == id && node.payload is YType) {
          return node.payload as YType;
        }
      }
    }
    return null;
  }

  dynamic set(String key, dynamic value) {
    if (doc != null && !doc!.inTransaction) {
      return doc!.transact(() => set(key, value));
    }
    _assertValue(value);
    final hadPrevious = _values.containsKey(key);
    final previous = _values[key];
    // Yjs always creates a new item, even when the value is unchanged: the
    // write must win/lose concurrent conflicts like any other write.
    if (hadPrevious && identical(previous, value) && value is YType) {
      return previous;
    }

    final nodes = _keyNodes.putIfAbsent(key, () => []);
    YId? origin;
    if (nodes.isNotEmpty) {
      final prevNode = nodes.last;
      origin = prevNode.lastId;
      if (!prevNode.deleted) {
        prevNode.deleted = true;
        if (doc != null && prevNode.id.client >= 0) {
          doc!.store.deleteRange(prevNode.id, prevNode.length);
        }
      }
    }

    _detach(previous);
    if (previous is YDoc) doc?.unregisterSubdoc(previous);
    _values[key] = value;
    if (value is YType && doc != null) value.integrate(doc!, this, key);
    if (value is YDoc) doc?.registerSubdoc(value);

    final content = value is YType
        ? _typeContent(value, key: key)
        : value is YDoc
            ? _docContent(value)
            : <dynamic>[value];
    final id = doc?.recordStruct(
          length: 1,
          content: content,
          parent: _parentItemId ?? parentKey ?? '',
          parentSub: key,
          origin: origin,
        ) ??
        _nextLocalId(1);
    nodes.add(_YataNode<dynamic>(
      id: id,
      length: 1,
      payload: value,
      origin: origin,
    ));
    if (doc != null && value is YType) value.emitInitialStructs(id);

    _emitEvent(YEvent(
      target: this,
      keysChanged: {key},
      keys: {
        key: YKeyChange(
          action: hadPrevious ? 'update' : 'add',
          oldValue: hadPrevious ? previous : null,
        ),
      },
      added: {value},
      deleted: {if (hadPrevious) previous},
    ));
    return value;
  }

  static YTypeContent _typeContent(YType value, {String? key}) {
    if (value is YXmlElement) {
      final ref = value.legacyTypeRef;
      return YTypeContent(ref,
          key: ref == _yXmlElementRef || ref == _yXmlHookRef
              ? (value.name ?? '')
              : null);
    }
    if (value is YArray) return const YTypeContent(0);
    if (value is YMap) return const YTypeContent(1);
    // Yjs YTextRefID (2). Ref 3 is YXmlElement and carries a node name.
    if (value is YText) return const YTypeContent(2);
    throw StateError('Unsupported nested YType ${value.runtimeType}');
  }

  static YDocContent _docContent(YDoc value) => YDocContent(value.guid, {
        'autoLoad': value.autoLoad,
        if (value.meta != null) 'meta': value.meta,
      });

  dynamic delete(String key) => remove(key);

  dynamic remove(String key) {
    if (doc != null && !doc!.inTransaction) {
      return doc!.transact(() => remove(key));
    }
    if (!_values.containsKey(key)) return null;
    final old = _values.remove(key);
    _detach(old);
    if (old is YDoc) doc?.unregisterSubdoc(old);
    final nodes = _keyNodes[key];
    if (nodes != null && nodes.isNotEmpty) {
      final last = nodes.last;
      if (!last.deleted) {
        last.deleted = true;
        if (doc != null && last.id.client >= 0) {
          doc!.store.deleteRange(last.id, last.length);
        }
      }
    }
    _emitEvent(YEvent(
      target: this,
      keysChanged: {key},
      keys: {key: YKeyChange(action: 'delete', oldValue: old)},
      deleted: {old},
    ));
    return old;
  }

  /// Applies a remote map item without creating a local struct.
  /// Integrates a remote garbage-collected entry item (Yjs
  /// `ContentDeleted`) as a deleted node of [key].
  void applyRemoteGc(String key, int length,
          {required YId id, YId? origin, YId? rightOrigin}) =>
      applyRemote(key, _gcMapValue,
          id: id,
          origin: origin,
          rightOrigin: rightOrigin,
          length: length,
          deleted: true);

  void applyRemote(String key, dynamic value,
      {YId? id,
      YId? origin,
      YId? rightOrigin,
      int length = 1,
      bool deleted = false}) {
    final nodes = _keyNodes.putIfAbsent(key, () => []);
    final nodeId = id ?? _nextLocalId(length);
    final lastId = YId(nodeId.client, nodeId.clock + length - 1);
    final preDeleted = (_preTombstones[key]?.remove(lastId) ?? false) ||
        _unknownKeyTombstones.remove(lastId);
    final node = _YataNode<dynamic>(
      id: nodeId,
      length: length,
      payload: value,
      deleted: preDeleted || deleted,
      origin: origin,
      rightOrigin: rightOrigin,
    );
    final insertedAt = _integrateYata<dynamic>(
      nodes,
      node,
      (payload, start, end) => payload,
    );
    if (insertedAt < 0) return;

    if (value is YType && doc != null) value.integrate(doc!, this, key);
    if (value is YDoc && !node.deleted) doc?.registerSubdoc(value);

    _reconcileKey(key);
  }

  void applyRemoteDelete(YId id, {String? key, int count = 1}) {
    final lastId = YId(id.client, id.clock + count - 1);
    if (key == null) {
      for (final entry in _keyNodes.entries) {
        if (_findNodeIndexContaining(entry.value, id) >= 0) {
          key = entry.key;
          break;
        }
      }
    }
    if (key == null) {
      _unknownKeyTombstones.add(lastId);
      return;
    }
    final nodes = _keyNodes[key];
    if (nodes == null || _findNodeIndexContaining(nodes, id) < 0) {
      _preTombstones.putIfAbsent(key, () => <YId>{}).add(lastId);
      return;
    }
    final changed = _deleteYataRange<dynamic>(
      nodes,
      id,
      0,
      count,
      (payload, start, end) => payload,
    );
    if (changed) _reconcileKey(key);
  }

  void _reconcileKey(String key) {
    final nodes = _keyNodes[key];
    final hadOld = _values.containsKey(key);
    final old = _values[key];

    if (nodes == null || nodes.isEmpty || nodes.last.deleted) {
      if (!hadOld) return;
      _values.remove(key);
      _detach(old);
      if (old is YDoc) doc?.unregisterSubdoc(old);
      _emitEvent(YEvent(
        target: this,
        keysChanged: {key},
        keys: {key: YKeyChange(action: 'delete', oldValue: old)},
        deleted: {old},
      ));
      return;
    }

    final next = nodes.last.payload;
    if (hadOld && identical(old, next)) return;
    if (hadOld && old == next && old is! YType) return;
    if (hadOld) {
      _detach(old);
      if (old is YDoc) doc?.unregisterSubdoc(old);
    }
    _values[key] = next;
    if (next is YType && doc != null) next.integrate(doc!, this, key);
    if (next is YDoc) doc?.registerSubdoc(next);
    _emitEvent(YEvent(
      target: this,
      keysChanged: {key},
      keys: {
        key: YKeyChange(
          action: hadOld ? 'update' : 'add',
          oldValue: hadOld ? old : null,
        ),
      },
      added: {next},
      deleted: {if (hadOld) old},
    ));
  }

  void clear() {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(clear);
      return;
    }
    final changed = _values.keys.toSet();
    final oldValues = Map<String, dynamic>.of(_values);
    for (final entry in _keyNodes.entries) {
      if (entry.value.isEmpty) continue;
      final last = entry.value.last;
      if (!last.deleted) {
        last.deleted = true;
        if (doc != null && last.id.client >= 0) {
          doc!.store.deleteRange(last.id, last.length);
        }
      }
    }
    for (final value in _values.values) {
      _detach(value);
      if (value is YDoc) doc?.unregisterSubdoc(value);
    }
    _values.clear();
    if (changed.isNotEmpty) {
      _emitEvent(YEvent(
        target: this,
        keysChanged: changed,
        keys: {
          for (final k in changed)
            k: YKeyChange(action: 'delete', oldValue: oldValues[k]),
        },
        deleted: oldValues.values.toSet(),
      ));
    }
  }

  @override
  YMap clone() {
    final copy = YMap();
    for (final entry in _values.entries) {
      copy.set(entry.key, _cloneValue(entry.value));
    }
    return copy;
  }

  @override
  Map<String, dynamic> toJson() => {
        for (final entry in _values.entries) entry.key: _jsonValue(entry.value),
      };

  /// Internal history restore that does not allocate CRDT structs.
  void restoreFromJson(Map<String, dynamic> values) {
    _values
      ..clear()
      ..addAll(values);
    _keyNodes.clear();
    _preTombstones.clear();
    _unknownKeyTombstones.clear();
  }

  void restoreMaterialized(Map<String, dynamic> values) {
    _values
      ..clear()
      ..addAll(values);
    _keyNodes.clear();
    _preTombstones.clear();
    _unknownKeyTombstones.clear();
    for (final entry in _values.entries) {
      if (entry.value is YType && doc != null) {
        (entry.value as YType).integrate(doc!, this, entry.key);
      }
    }
  }

  void _detach(dynamic value) {
    if (value is YType && identical(value.parent, this)) {
      value._parent = null;
      value._parentKey = null;
    }
  }
}

class YArray extends YType {
  final List<dynamic> _values = [];
  final List<_YataNode<List<dynamic>>> _nodes = [];
  final Set<YId> _preTombstones = {};

  int get length => _values.length;
  dynamic get(int index) => _values[index];
  List<dynamic> toArray() => List<dynamic>.unmodifiable(_values);

  /// Materialized values used by the document's typed history snapshots.
  List<dynamic> get rawValues => _values;
  List<dynamic> slice([int start = 0, int? end]) => toArray()
      .sublist(_normalize(start), end == null ? length : _normalize(end));

  List<T> map<T>(T Function(dynamic value) f) =>
      _values.map(f).toList(growable: false);

  void forEach(void Function(dynamic value) f) {
    for (final value in List<dynamic>.of(_values)) {
      f(value);
    }
  }

  static List<dynamic> _sliceList(List<dynamic> payload, int start, int end) =>
      payload.sublist(start, end);

  YId? _itemIdForValue(YType value) {
    for (final node in _nodes) {
      if (node.deleted) continue;
      for (var i = 0; i < node.payload.length; i++) {
        if (identical(node.payload[i], value)) {
          return YId(node.id.client, node.id.clock + i);
        }
      }
    }
    return null;
  }

  YType? typeForItemId(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    final node = _nodes[idx];
    final offset = id.clock - node.id.clock;
    if (offset >= 0 && offset < node.payload.length) {
      final value = node.payload[offset];
      if (value is YType) return value;
    }
    return null;
  }

  YId? nextNodeIdAfter(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0 || idx + 1 >= _nodes.length) return null;
    return _nodes[idx + 1].id;
  }

  /// Id of the element directly left of [id] in list order (Yjs
  /// `item.left.lastId`), including deleted elements.
  YId? prevIdBefore(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    if (id.clock > _nodes[idx].id.clock) return YId(id.client, id.clock - 1);
    return idx == 0 ? null : _nodes[idx - 1].lastId;
  }

  /// Id of the element directly right of [id] in list order, including
  /// deleted elements.
  YId? nextIdAfter(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    if (id.clock < _nodes[idx].lastId.clock)
      return YId(id.client, id.clock + 1);
    return idx + 1 >= _nodes.length ? null : _nodes[idx + 1].id;
  }

  ({int nodeInsertIdx, YId? origin, YId? rightOrigin}) _boundaryAt(int index) {
    var visible = 0;
    for (var i = 0; i < _nodes.length; i++) {
      final node = _nodes[i];
      if (node.deleted) continue;
      if (visible == index) {
        final origin = _prevNodeLastId(i);
        return (nodeInsertIdx: i, origin: origin, rightOrigin: node.id);
      }
      if (visible + node.length > index) {
        final splitOffset = index - visible;
        _splitNodeAt(_nodes, i, splitOffset, _sliceList);
        return (
          nodeInsertIdx: i + 1,
          origin: _nodes[i].lastId,
          rightOrigin: _nodes[i + 1].id,
        );
      }
      visible += node.length;
    }
    final origin = _nodes.isEmpty ? null : _nodes.last.lastId;
    return (nodeInsertIdx: _nodes.length, origin: origin, rightOrigin: null);
  }

  YId? _prevNodeLastId(int beforeIndex) =>
      beforeIndex > 0 ? _nodes[beforeIndex - 1].lastId : null;

  void insert(int index, Iterable<dynamic> values) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => insert(index, values));
      return;
    }
    if (index < 0 || index > length) throw RangeError.index(index, this);
    final additions = values.toList(growable: false);
    if (additions.isEmpty) return;
    for (final value in additions) _assertValue(value);

    final boundary = _boundaryAt(index);
    var insertNodeIdx = boundary.nodeInsertIdx;
    var runOrigin = boundary.origin;
    var runRightOrigin = boundary.rightOrigin;

    var runOffset = 0;
    while (runOffset < additions.length) {
      final value = additions[runOffset];
      final isType = value is YType;
      final isDoc = value is YDoc;
      var runLength = 1;
      if (!isType && !isDoc) {
        while (runOffset + runLength < additions.length &&
            additions[runOffset + runLength] is! YType &&
            additions[runOffset + runLength] is! YDoc) {
          runLength++;
        }
      }
      final slice = additions.sublist(runOffset, runOffset + runLength);
      final content = isType
          ? YMap._typeContent(value)
          : isDoc
              ? YMap._docContent(value)
              : slice;
      if (isType && doc != null) value.integrate(doc!, this, null);
      if (isDoc) doc?.registerSubdoc(value);

      final id = doc?.recordStruct(
            length: runLength,
            content: content,
            parent: _parentItemId ?? parentKey ?? '',
            origin: runOrigin,
            rightOrigin: runRightOrigin,
          ) ??
          _nextLocalId(runLength);
      final node = _YataNode<List<dynamic>>(
        id: id,
        length: runLength,
        payload: slice,
        origin: runOrigin,
        rightOrigin: runRightOrigin,
      );
      _nodes.insert(insertNodeIdx, node);
      insertNodeIdx++;
      if (doc != null && isType) value.emitInitialStructs(id);
      runOrigin = node.lastId;
      runRightOrigin = null;
      runOffset += runLength;
    }

    _rebuildValues();
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: [
        if (index > 0) {'retain': index},
        {'insert': List<dynamic>.of(additions)},
      ],
      added: additions.toSet(),
    ));
  }

  void push(Iterable<dynamic> values) => insert(length, values);

  void unshift(Iterable<dynamic> values) => insert(0, values);

  void clear() {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(clear);
      return;
    }
    if (_values.isEmpty) return;
    delete(0, _values.length);
  }

  void applyRemoteDelete(YId id, int count) {
    applyRemoteDeleteRange(id, 0, count);
  }

  void applyRemoteDeleteRange(YId id, int offset, int count) {
    if (count <= 0) return;
    var anyMissing = false;
    for (var i = 0; i < count; i++) {
      final target = YId(id.client, id.clock + offset + i);
      if (_findNodeIndexContaining(_nodes, target) < 0) {
        _preTombstones.add(target);
        anyMissing = true;
      }
    }
    if (anyMissing &&
        _findNodeIndexContaining(_nodes, YId(id.client, id.clock + offset)) <
            0) {
      return;
    }
    final oldValues = List<dynamic>.of(_values);
    final visStart = _visibleOffsetOf(YId(id.client, id.clock + offset));
    final changed = _deleteYataRange(_nodes, id, offset, count, _sliceList);
    if (!changed) return;
    _rebuildValues();
    final removedCount = oldValues.length - _values.length;
    if (removedCount > 0) {
      final removed = oldValues.sublist(
        visStart.clamp(0, oldValues.length),
        (visStart + removedCount).clamp(0, oldValues.length),
      );
      for (final value in removed) {
        if (value is YType && identical(value.parent, this)) {
          value._parent = null;
        } else if (value is YDoc) {
          doc?.unregisterSubdoc(value);
        }
      }
      _emitEvent(YEvent(
        target: this,
        keysChanged: const {},
        delta: [
          if (visStart > 0) {'retain': visStart},
          {'delete': removedCount},
        ],
        deleted: removed.toSet(),
      ));
    }
  }

  /// Applies an already-integrated remote ContentAny/ContentType/ContentDoc
  /// item without allocating a second local struct.
  void applyRemote(Iterable<dynamic> values,
      {YId? id, YId? origin, YId? rightOrigin}) {
    final additions = values.toList(growable: false);
    if (additions.isEmpty) return;
    final nodeId = id ?? _nextLocalId(additions.length);
    if (_isRangeCovered(_nodes, nodeId, additions.length)) return;

    final node = _YataNode<List<dynamic>>(
      id: nodeId,
      length: additions.length,
      payload: additions,
      origin: origin,
      rightOrigin: rightOrigin,
    );
    final insertedAt = _integrateYata(_nodes, node, _sliceList);
    if (insertedAt < 0) return;

    // Apply any tombstones that arrived before this item.
    for (var i = 0; i < additions.length; i++) {
      final charId = YId(nodeId.client, nodeId.clock + i);
      if (_preTombstones.remove(charId)) {
        _deleteYataRange(_nodes, charId, 0, 1, _sliceList);
      }
    }

    for (final value in additions) {
      if (value is YType && doc != null) value.integrate(doc!, this, null);
      if (value is YDoc) doc?.registerSubdoc(value);
    }

    final oldLen = _values.length;
    _rebuildValues();
    final addedCount = _values.length - oldLen;
    if (addedCount > 0) {
      final visStart = _visibleOffsetOf(nodeId);
      final inserted = _values.sublist(
        visStart.clamp(0, _values.length),
        (visStart + addedCount).clamp(0, _values.length),
      );
      _emitEvent(YEvent(
        target: this,
        keysChanged: const {},
        delta: [
          if (visStart > 0) {'retain': visStart},
          {'insert': inserted},
        ],
        added: inserted.toSet(),
      ));
    }
  }

  /// Integrates a remote garbage-collected item (Yjs `ContentDeleted`) as a
  /// deleted node at its causal position, so later items can find their
  /// origins. It changes no visible content.
  void applyRemoteGc(int length,
      {required YId id, YId? origin, YId? rightOrigin}) {
    if (_isRangeCovered(_nodes, id, length)) return;
    _integrateYata(
        _nodes,
        _YataNode<List<dynamic>>(
          id: id,
          length: length,
          payload: _DeletedValues(length),
          deleted: true,
          origin: origin,
          rightOrigin: rightOrigin,
        ),
        _sliceList);
    for (var i = 0; i < length; i++) {
      _preTombstones.remove(YId(id.client, id.clock + i));
    }
  }

  void delete(int index, [int count = 1]) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => delete(index, count));
      return;
    }
    if (index < 0 || index > length) throw RangeError.index(index, this);
    if (count < 0 || index + count > length) {
      throw RangeError('Invalid delete range');
    }
    if (count == 0) return;

    final removed = _values.sublist(index, index + count);
    var visible = 0;
    final end = index + count;
    var i = 0;
    while (i < _nodes.length && visible < end) {
      final node = _nodes[i];
      if (node.deleted) {
        i++;
        continue;
      }
      final nodeStart = visible;
      final nodeEnd = visible + node.length;
      if (nodeEnd <= index) {
        visible = nodeEnd;
        i++;
        continue;
      }
      final overlapStart = index > nodeStart ? index : nodeStart;
      final overlapEnd = end < nodeEnd ? end : nodeEnd;
      if (overlapStart > nodeStart) {
        _splitNodeAt(_nodes, i, overlapStart - nodeStart, _sliceList);
        visible = overlapStart;
        i++;
        continue;
      }
      final take = overlapEnd - overlapStart;
      if (take < node.length) {
        _splitNodeAt(_nodes, i, take, _sliceList);
      }
      final target = _nodes[i];
      target.deleted = true;
      if (doc != null && target.id.client >= 0) {
        doc!.store.deleteRange(target.id, target.length);
      }
      visible = overlapEnd;
      i++;
    }

    for (final value in removed) {
      if (value is YType && identical(value.parent, this)) {
        value._parent = null;
      } else if (value is YDoc) {
        doc?.unregisterSubdoc(value);
      }
    }

    _rebuildValues();
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: [
        if (index > 0) {'retain': index},
        {'delete': count},
      ],
      deleted: removed.toSet(),
    ));
  }

  int _visibleOffsetOf(YId id) {
    var visible = 0;
    for (final node in _nodes) {
      if (node.id.client == id.client &&
          id.clock >= node.id.clock &&
          id.clock < node.id.clock + node.length) {
        if (!node.deleted) {
          visible += id.clock - node.id.clock;
        }
        return visible;
      }
      if (!node.deleted) visible += node.length;
    }
    return visible;
  }

  void _rebuildValues() {
    _values.clear();
    for (final node in _nodes) {
      if (!node.deleted) _values.addAll(node.payload);
    }
  }

  @override
  YArray clone() {
    final copy = YArray();
    copy.insert(0, _values.map(_cloneValue));
    return copy;
  }

  @override
  List<dynamic> toJson() => List<dynamic>.unmodifiable(_values.map(_jsonValue));

  /// The type's item list in document order (including deleted items), as
  /// seen by a [YAbstractRenderer].
  Iterable<YRenderItem> renderItems() sync* {
    for (final node in _nodes) {
      final payload = node.payload;
      yield YRenderItem(
          node.id,
          node.length,
          node.deleted,
          payload is _DeletedValues
              ? YRenderDeleted(node.length)
              : YRenderAny(List<dynamic>.of(payload)));
    }
  }

  /// Yjs v14 `toDelta({ renderer })` (full-state render) as a list delta:
  /// `[{insert: [...], attribution?}]`.
  List<Map<String, dynamic>> toDelta({YAbstractRenderer? renderer}) =>
      renderChildrenDelta(renderItems(), renderer ?? _renderer).done();

  /// The maintained delta cache (Yjs `type.delta`): the live rendered state,
  /// kept current on every change.
  YDeltaBuilder get delta => _delta as YDeltaBuilder;

  @override
  Object _renderState(YAbstractRenderer? renderer) =>
      renderChildrenDelta(renderItems(), renderer);

  @override
  Object? _renderChange(YAbstractRenderer? renderer, YIdSet itemsToRender,
      {bool retainInserts = false,
      bool retainDeletes = false,
      YIdSet? insertedItems,
      Set<String>? keys}) {
    final change = renderChildrenDelta(renderItems(), renderer,
            itemsToRender: itemsToRender,
            retainInserts: retainInserts,
            retainDeletes: retainDeletes,
            insertedItems: insertedItems)
        .done();
    return change.isEmpty ? null : change;
  }

  @override
  void _applyChangeToState(Object state, Object change) =>
      (state as YDeltaBuilder).apply(change);

  @override
  Object? _diffStates(Object a, Object b) {
    final d = YDeltaBuilder.diff(a, b).done();
    return d.isEmpty ? null : d;
  }

  /// Internal history restore that does not allocate CRDT structs.
  void restoreFromJson(List<dynamic> values) {
    _values
      ..clear()
      ..addAll(values);
    _nodes.clear();
    _preTombstones.clear();
  }

  void restoreMaterialized(List<dynamic> values) {
    _values
      ..clear()
      ..addAll(values);
    _nodes.clear();
    _preTombstones.clear();
    for (final value in _values) {
      if (value is YType && doc != null) value.integrate(doc!, this, null);
    }
  }

  int _normalize(int index) {
    if (index < 0) return (length + index).clamp(0, length);
    return index.clamp(0, length);
  }
}

/// A rendered-space segment of a [YText] (see `YText._renderedSegments`).
class _RenderedSegment {
  final bool alive;
  final int visibleStart;
  final int length;
  final YId? id;
  _RenderedSegment.alive(this.visibleStart, this.length)
      : alive = true,
        id = null;
  _RenderedSegment.deleted(this.id, this.length)
      : alive = false,
        visibleStart = 0;
}

const _embedKey = '\u0000embed';
const _embedChar = '\uFFFC';

sealed class _YTextNodePayload {
  const _YTextNodePayload();
}

final class _TextRunPayload extends _YTextNodePayload {
  final String text;
  const _TextRunPayload(this.text);
}

final class _EmbedPayload extends _YTextNodePayload {
  final Object? embed;
  const _EmbedPayload(this.embed);
}

final class _FormatPayload extends _YTextNodePayload {
  final String key;
  final dynamic value;
  const _FormatPayload(this.key, this.value);
}

/// Plain values (Yjs `ContentAny`) in the child list of a unified type
/// ([YXmlElement]): one child per value.
final class _ValuesPayload extends _YTextNodePayload {
  final List<dynamic> values;
  const _ValuesPayload(this.values);
}

/// Payload of a garbage-collected item (Yjs `ContentDeleted`): only its
/// length (the node's length) is known.
final class _DeletedPayload extends _YTextNodePayload {
  const _DeletedPayload();
}

/// Values of a garbage-collected array item (Yjs `ContentDeleted`): a list
/// of `null`s that renders as deleted content.
class _DeletedValues extends ListBase<dynamic> {
  @override
  int length;
  _DeletedValues(this.length);

  @override
  dynamic operator [](int index) => null;

  @override
  void operator []=(int index, dynamic value) =>
      throw UnsupportedError('ContentDeleted is immutable');

  @override
  List<dynamic> sublist(int start, [int? end]) =>
      _DeletedValues(RangeError.checkValidRange(start, end, length) - start);
}

/// Value of a garbage-collected map entry (Yjs `ContentDeleted`).
const Object _gcMapValue = _GcMapValue();

final class _GcMapValue {
  const _GcMapValue();
}

class YText extends YType {
  String _text = '';
  final List<Map<String, dynamic>> _attributes = [];
  final List<_YataNode<_YTextNodePayload>> _nodes = [];
  final Set<YId> _preTombstones = {};

  int get length => _text.length;
  String get text => _text;

  /// Splits a run like Yjs `ContentString.splice`: the struct store splits
  /// the item too and its halves are UTF-8 encoded on the wire, so a cut
  /// surrogate pair becomes U+FFFD on every peer.
  static _YTextNodePayload _sliceTextPayload(
      _YTextNodePayload payload, int start, int end) {
    if (payload is _TextRunPayload) {
      return _TextRunPayload(
          sliceStringSplittingSurrogates(payload.text, start, end));
    }
    if (payload is _ValuesPayload) {
      return _ValuesPayload(payload.values.sublist(start, end));
    }
    return payload;
  }

  /// Slicer used when a deletion splits a run. The struct store splits the
  /// item too and its halves are UTF-8 encoded on the wire, so a cut
  /// surrogate pair becomes U+FFFD on every peer (Yjs `ContentString.splice`).
  static _YTextNodePayload _sliceTextPayloadForDelete(
      _YTextNodePayload payload, int start, int end) {
    if (payload is _TextRunPayload) {
      return _TextRunPayload(
          sliceStringSplittingSurrogates(payload.text, start, end));
    }
    if (payload is _ValuesPayload) {
      return _ValuesPayload(payload.values.sublist(start, end));
    }
    return payload;
  }

  static int _visibleLength(_YataNode<_YTextNodePayload> node) {
    if (node.deleted) return 0;
    final payload = node.payload;
    if (payload is _FormatPayload) return 0;
    if (payload is _EmbedPayload) return 1;
    if (payload is _TextRunPayload) return payload.text.length;
    if (payload is _ValuesPayload) return payload.values.length;
    return 0;
  }

  int indexOfEmbed(YType embed) {
    for (var i = 0; i < _attributes.length; i++) {
      if (identical(_attributes[i][_embedKey], embed)) return i;
    }
    return -1;
  }

  YId? _itemIdForEmbed(YType embed) {
    for (final node in _nodes) {
      if (node.deleted) continue;
      final payload = node.payload;
      if (payload is _EmbedPayload && identical(payload.embed, embed)) {
        return node.id;
      }
    }
    return null;
  }

  YType? typeForItemId(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    final payload = _nodes[idx].payload;
    if (payload is _EmbedPayload && payload.embed is YType) {
      return payload.embed as YType;
    }
    return null;
  }

  YId? nextNodeIdAfter(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0 || idx + 1 >= _nodes.length) return null;
    return _nodes[idx + 1].id;
  }

  /// Id of the element directly left of [id] in list order (Yjs
  /// `item.left.lastId`), including deleted elements.
  YId? prevIdBefore(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    if (id.clock > _nodes[idx].id.clock) return YId(id.client, id.clock - 1);
    return idx == 0 ? null : _nodes[idx - 1].lastId;
  }

  /// Id of the element directly right of [id] in list order, including
  /// deleted elements.
  YId? nextIdAfter(YId id) {
    final idx = _findNodeIndexContaining(_nodes, id);
    if (idx < 0) return null;
    if (id.clock < _nodes[idx].lastId.clock)
      return YId(id.client, id.clock + 1);
    return idx + 1 >= _nodes.length ? null : _nodes[idx + 1].id;
  }

  /// The type's item list in document order (including deleted items and
  /// format markers), as seen by a [YAbstractRenderer].
  Iterable<YRenderItem> renderItems() sync* {
    for (final node in _nodes) {
      final payload = node.payload;
      final content = switch (payload) {
        _TextRunPayload(:final text) => YRenderString(text),
        _EmbedPayload(:final embed) => YRenderEmbed(embed),
        _FormatPayload(:final key, :final value) => YRenderFormat(key, value),
        _ValuesPayload(:final values) => YRenderAny(values),
        _DeletedPayload() => YRenderDeleted(node.length),
      };
      yield YRenderItem(node.id, node.length, node.deleted, content);
    }
  }

  /// Materialized Y.Text delta with adjacent equal-attribute runs coalesced.
  ///
  /// With a [renderer] this is Yjs v14 `toDelta({ renderer })` (full-state
  /// render): attributed content (also deleted content) is rendered with an
  /// `attribution` entry, e.g. `{insert: 'a', attribution: {insert: []}}`,
  /// and attributed formatting with `{format: {key: [...]}}`.
  List<Map<String, dynamic>> toDelta({YAbstractRenderer? renderer}) {
    renderer ??= _renderer;
    if (renderer != null) {
      return renderChildrenDelta(renderItems(), renderer, textEmbeds: true)
          .done();
    }
    final result = <Map<String, dynamic>>[];
    var start = 0;
    Map<String, dynamic> attrsAt(int i) =>
        i < _attributes.length ? _attributes[i] : const <String, dynamic>{};
    Map<String, dynamic> visible(Map<String, dynamic> a) => {
          for (final e in a.entries)
            if (e.key != _embedKey) e.key: e.value
        };
    while (start < _text.length) {
      final raw = attrsAt(start);
      final attrs = visible(raw);
      if (raw.containsKey(_embedKey)) {
        final entry = <String, dynamic>{'insert': raw[_embedKey]};
        if (attrs.isNotEmpty) entry['attributes'] = attrs;
        result.add(entry);
        start++;
        continue;
      }
      var end = start + 1;
      while (end < _text.length &&
          !attrsAt(end).containsKey(_embedKey) &&
          _sameAttributes(attrs, visible(attrsAt(end)))) {
        end++;
      }
      final entry = <String, dynamic>{'insert': _text.substring(start, end)};
      if (attrs.isNotEmpty) entry['attributes'] = attrs;
      result.add(entry);
      start = end;
    }
    return result;
  }

  /// The maintained delta cache (Yjs `type.delta`): the live rendered state,
  /// kept current on every change.
  YDeltaBuilder get delta => _delta as YDeltaBuilder;

  @override
  Object _renderState(YAbstractRenderer? renderer) =>
      renderChildrenDelta(renderItems(), renderer, textEmbeds: true);

  @override
  Object? _renderChange(YAbstractRenderer? renderer, YIdSet itemsToRender,
      {bool retainInserts = false,
      bool retainDeletes = false,
      YIdSet? insertedItems,
      Set<String>? keys}) {
    final change = renderChildrenDelta(renderItems(), renderer,
            textEmbeds: true,
            itemsToRender: itemsToRender,
            retainInserts: retainInserts,
            retainDeletes: retainDeletes,
            insertedItems: insertedItems)
        .done();
    return change.isEmpty ? null : change;
  }

  /// Yjs change render `toDelta({ renderer, itemsToRender, retainInserts,
  /// retainDeletes, insertedItems })`.
  List<Map<String, dynamic>> toChangeDelta(
          {YAbstractRenderer? renderer,
          required YIdSet itemsToRender,
          bool retainInserts = false,
          bool retainDeletes = false,
          YIdSet? insertedItems}) =>
      renderChildrenDelta(renderItems(), renderer ?? _renderer,
              textEmbeds: true,
              itemsToRender: itemsToRender,
              retainInserts: retainInserts,
              retainDeletes: retainDeletes,
              insertedItems: insertedItems)
          .done();

  @override
  void _applyChangeToState(Object state, Object change) =>
      (state as YDeltaBuilder).apply(change);

  @override
  Object? _diffStates(Object a, Object b) {
    final d = YDeltaBuilder.diff(a, b).done();
    return d.isEmpty ? null : d;
  }

  YRenderItem _renderItemOf(_YataNode<_YTextNodePayload> node) => YRenderItem(
      node.id,
      node.length,
      node.deleted,
      switch (node.payload) {
        _TextRunPayload(:final text) => YRenderString(text),
        _EmbedPayload(:final embed) => YRenderEmbed(embed),
        _FormatPayload(:final key, :final value) => YRenderFormat(key, value),
        _ValuesPayload(:final values) => YRenderAny(values),
        _DeletedPayload() => YRenderDeleted(node.length),
      });

  /// Rendered length of [node] under [renderer] (Yjs
  /// `rendererContentLength`).
  int _renderedLength(
          _YataNode<_YTextNodePayload> node, YAbstractRenderer? renderer) =>
      rendererContentLength(renderer, _renderItemOf(node));

  /// Length of the text as rendered by [renderer].
  int renderedLength(YAbstractRenderer? renderer) {
    if (renderer == null) return length;
    var total = 0;
    for (final node in _nodes) {
      total += _renderedLength(node, renderer);
    }
    return total;
  }

  /// Rendered-space segments of the text: alive content (with its visible
  /// offset) and deleted content still rendered by [renderer].
  List<_RenderedSegment> _renderedSegments(YAbstractRenderer renderer) {
    final segments = <_RenderedSegment>[];
    var visible = 0;
    for (final node in _nodes) {
      final vLen = _visibleLength(node);
      final item = _renderItemOf(node);
      if (!node.deleted) {
        final rl = rendererContentLength(renderer, item);
        if (rl > 0) segments.add(_RenderedSegment.alive(visible, rl));
        visible += vLen;
      } else if (renderer.hasItem(item)) {
        final cs = <YAttributedContent<dynamic>>[];
        renderer.readContent(
            cs, node.id.client, node.id.clock, true, item.content, 0);
        for (final c in cs) {
          if (c.content.isCountable && c.attrs != null) {
            segments.add(_RenderedSegment.deleted(
                YId(node.id.client, c.clock), c.content.length));
          }
        }
      }
    }
    return segments;
  }

  /// Yjs `findPosition` with a renderer: the node index and the visible
  /// offset where content inserted at rendered position [rpos] goes.
  (int, int) _locateRenderedInsert(int rpos, YAbstractRenderer renderer) {
    var count = rpos;
    var visible = 0;
    var i = 0;
    while (i < _nodes.length && count > 0) {
      final node = _nodes[i];
      final rl = _renderedLength(node, renderer);
      if (count < rl) {
        _splitNodeAt(_nodes, i, count, _sliceTextPayload);
        if (!node.deleted) visible += count;
        i++;
        count = 0;
        break;
      }
      count -= rl;
      visible += _visibleLength(node);
      i++;
    }
    // Yjs `minimizeFormatChanges`: skip deleted content that does not render
    // (and, like the Dart insert path, closing format markers)
    while (i < _nodes.length) {
      final node = _nodes[i];
      if (node.deleted) {
        if (_renderedLength(node, renderer) == 0) {
          i++;
          continue;
        }
        break;
      }
      final payload = node.payload;
      if (visible > 0 && payload is _FormatPayload && payload.value == null) {
        i++;
        continue;
      }
      break;
    }
    return (i, visible);
  }

  void _applyDeltaRendered(
      List<Map<String, Object?>> delta, YAbstractRenderer renderer) {
    var rpos = 0;
    for (final op in delta) {
      final rawAttrs = op['attributes'];
      final attrs =
          rawAttrs is Map ? Map<String, Object?>.from(rawAttrs) : null;
      if (op.containsKey('insert')) {
        final ins = op['insert'];
        if (ins is String && ins.isEmpty) continue;
        final (nodeIdx, visIdx) = _locateRenderedInsert(rpos, renderer);
        if (ins is String) {
          _insertContent(visIdx, ins, ins, attrs ?? const {},
              nodeIndex: nodeIdx);
          rpos += ins.length;
        } else {
          if (ins is YType) _assertValue(ins);
          final content =
              ins is YType ? YMap._typeContent(ins) : YEmbedContent(ins);
          _insertContent(visIdx, _embedChar, content, attrs ?? const {},
              embed: ins, nodeIndex: nodeIdx);
          rpos += 1;
        }
      } else if (op['retain'] is int) {
        final n = op['retain'] as int;
        if (attrs != null && attrs.isNotEmpty) {
          final ranges = <(int, int)>[];
          var pos = 0;
          for (final seg in _renderedSegments(renderer)) {
            final start = pos > rpos ? pos : rpos;
            final end =
                pos + seg.length < rpos + n ? pos + seg.length : rpos + n;
            if (seg.alive && start < end) {
              ranges.add((seg.visibleStart + start - pos, end - start));
            }
            pos += seg.length;
            if (pos >= rpos + n) break;
          }
          for (final (index, count) in ranges) {
            format(index, count, attrs);
          }
        }
        rpos += n;
      } else if (op['delete'] is int) {
        final n = op['delete'] as int;
        final ranges = <(int, int)>[];
        var pos = 0;
        var stillRendered = 0;
        for (final seg in _renderedSegments(renderer)) {
          final start = pos > rpos ? pos : rpos;
          final end = pos + seg.length < rpos + n ? pos + seg.length : rpos + n;
          if (start < end) {
            if (seg.alive) {
              ranges.add((seg.visibleStart + start - pos, end - start));
            } else {
              // deleting already deleted content: store that information
              // in a meta property, but do nothing
              final meta = doc?.transactionMeta;
              if (meta != null) {
                (meta['attributedDeletes'] ??= YIdSet()) as YIdSet
                  ..add(
                      seg.id!.client, seg.id!.clock + start - pos, end - start);
              }
              stillRendered += end - start;
            }
          }
          pos += seg.length;
          if (pos >= rpos + n) break;
        }
        for (final (index, count) in ranges.reversed) {
          delete(index, count);
        }
        rpos += stillRendered;
      }
    }
  }

  /// Inserts an embed (length 1) at [index]. Supports plain JSON-serializable
  /// objects as well as nested [YType] embeds.
  void insertEmbed(int index, Object? embed, [Map<String, Object?>? attrs]) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => insertEmbed(index, embed, attrs));
      return;
    }
    if (embed is YType) _assertValue(embed);
    final content =
        embed is YType ? YMap._typeContent(embed) : YEmbedContent(embed);
    _insertContent(index, _embedChar, content, attrs ?? const {}, embed: embed);
  }

  /// Applies a Quill-style delta (insert string/embed, retain, delete).
  ///
  /// Like Yjs `applyDelta(d, origin, { renderer })`: [origin] becomes the
  /// transaction origin, and positions are counted in the space rendered by
  /// [renderer] (default: the active renderer, see [useRenderer]) - deleted
  /// content that the renderer still renders counts, and deleting it again
  /// records it in the transaction meta `attributedDeletes`.
  void applyDelta(List<Map<String, Object?>> delta,
      {Object? origin, YAbstractRenderer? renderer}) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => applyDelta(delta, renderer: renderer),
          origin: origin);
      return;
    }
    final activeRenderer = renderer ?? _renderer;
    if (activeRenderer != null) {
      _applyDeltaRendered(delta, activeRenderer);
      return;
    }
    var index = 0;
    for (final op in delta) {
      final rawAttrs = op['attributes'];
      final attrs =
          rawAttrs is Map ? Map<String, Object?>.from(rawAttrs) : null;
      if (op.containsKey('insert')) {
        final ins = op['insert'];
        if (ins is String) {
          if (ins.isEmpty) continue;
          // Yjs `applyDelta`: an insert without attributes is unformatted.
          insert(index, ins, attrs ?? const {});
          index += ins.length;
        } else {
          insertEmbed(index, ins, attrs);
          index += 1;
        }
      } else if (op['retain'] is int) {
        final n = op['retain'] as int;
        if (attrs != null && attrs.isNotEmpty) {
          format(index, n.clamp(0, length - index), attrs);
        }
        index += n;
      } else if (op['delete'] is int) {
        delete(index, (op['delete'] as int).clamp(0, length - index));
      }
    }
  }

  Map<String, dynamic> _activeAttributesBeforeNodeIndex(int nodeIdx) {
    final active = <String, dynamic>{};
    for (var i = 0; i < nodeIdx && i < _nodes.length; i++) {
      final node = _nodes[i];
      if (node.deleted) continue;
      final payload = node.payload;
      if (payload is _FormatPayload) {
        if (payload.value == null) {
          active.remove(payload.key);
        } else {
          active[payload.key] = payload.value;
        }
      }
    }
    return active;
  }

  int _nodeIndexAtVisibleOffset(int offset,
      {required bool afterClosingMarkers,
      _YTextNodePayload Function(_YTextNodePayload, int, int) slicer =
          _sliceTextPayload}) {
    if (offset == 0) {
      if (!afterClosingMarkers) return 0;
      var i = 0;
      while (i < _nodes.length &&
          !_nodes[i].deleted &&
          _nodes[i].payload is _FormatPayload) {
        i++;
      }
      return i;
    }
    var visible = 0;
    for (var i = 0; i < _nodes.length; i++) {
      final node = _nodes[i];
      final vLen = _visibleLength(node);
      if (vLen == 0) continue;
      if (visible + vLen == offset) {
        var nextIdx = i + 1;
        if (afterClosingMarkers) {
          while (nextIdx < _nodes.length) {
            final next = _nodes[nextIdx];
            if (next.deleted) {
              nextIdx++;
              continue;
            }
            final p = next.payload;
            if (p is _FormatPayload && p.value == null) {
              nextIdx++;
              continue;
            }
            break;
          }
        }
        return nextIdx;
      }
      if (visible + vLen > offset) {
        _splitNodeAt(_nodes, i, offset - visible, slicer);
        return i + 1;
      }
      visible += vLen;
    }
    return _nodes.length;
  }

  /// Applies inline attributes to a UTF-16 range. Null values remove keys.
  void format(int index, int count, Map<String, Object?> attributes,
      {bool recordCausal = true}) {
    if (doc != null && !doc!.inTransaction && recordCausal) {
      doc!.transact(() => format(index, count, attributes, recordCausal: true));
      return;
    }
    if (index < 0 || count < 0 || index + count > length) {
      throw RangeError('Invalid text format range');
    }
    if (count == 0 || attributes.isEmpty) return;

    final startNodeIdx =
        _nodeIndexAtVisibleOffset(index, afterClosingMarkers: false);
    final endNodeIdx =
        _nodeIndexAtVisibleOffset(index + count, afterClosingMarkers: false);

    final activeAtStart = _activeAttributesBeforeNodeIndex(startNodeIdx);
    final activeAtEnd = _activeAttributesBeforeNodeIndex(endNodeIdx);

    // Check if anything actually changes.
    var anyChange = false;
    for (var offset = index; offset < index + count; offset++) {
      final current = offset < _attributes.length
          ? _attributes[offset]
          : const <String, dynamic>{};
      for (final entry in attributes.entries) {
        if (!_deepEquals(current[entry.key], entry.value)) {
          anyChange = true;
          break;
        }
      }
      if (anyChange) break;
    }
    if (!anyChange) return;

    final parent = _parentItemId ?? parentKey ?? '';

    // Delete conflicting interior format markers for formatted keys so they
    // don't override the newly applied format mid-range.
    for (var i = startNodeIdx; i < endNodeIdx; i++) {
      final node = _nodes[i];
      if (node.deleted) continue;
      final payload = node.payload;
      if (payload is _FormatPayload && attributes.containsKey(payload.key)) {
        node.deleted = true;
        if (recordCausal && doc != null && node.id.client >= 0) {
          doc!.store.deleteRange(node.id, 1);
        }
      }
    }

    // Insert closing markers at endNodeIdx first (so startNodeIdx stays valid).
    var endInsertIdx = endNodeIdx;
    for (final entry in attributes.entries) {
      final endValue = activeAtEnd[entry.key];
      if (_deepEquals(endValue, entry.value)) continue;
      final origin = endInsertIdx > 0 ? _nodes[endInsertIdx - 1].lastId : null;
      final rightOrigin =
          endInsertIdx < _nodes.length ? _nodes[endInsertIdx].id : null;
      final id = (recordCausal
              ? doc?.recordStruct(
                  length: 1,
                  content: YFormatContent(entry.key, endValue),
                  parent: parent,
                  origin: origin,
                  rightOrigin: rightOrigin,
                )
              : null) ??
          _nextLocalId(1);
      _nodes.insert(
        endInsertIdx,
        _YataNode<_YTextNodePayload>(
          id: id,
          length: 1,
          payload: _FormatPayload(entry.key, endValue),
          origin: origin,
          rightOrigin: rightOrigin,
        ),
      );
      endInsertIdx++;
    }

    // Insert opening markers at startNodeIdx.
    var startInsertIdx = startNodeIdx;
    for (final entry in attributes.entries) {
      if (_deepEquals(activeAtStart[entry.key], entry.value) &&
          !attributes.containsKey(entry.key)) {
        continue;
      }
      final origin =
          startInsertIdx > 0 ? _nodes[startInsertIdx - 1].lastId : null;
      final rightOrigin =
          startInsertIdx < _nodes.length ? _nodes[startInsertIdx].id : null;
      final id = (recordCausal
              ? doc?.recordStruct(
                  length: 1,
                  content: YFormatContent(entry.key, entry.value),
                  parent: parent,
                  origin: origin,
                  rightOrigin: rightOrigin,
                )
              : null) ??
          _nextLocalId(1);
      _nodes.insert(
        startInsertIdx,
        _YataNode<_YTextNodePayload>(
          id: id,
          length: 1,
          payload: _FormatPayload(entry.key, entry.value),
          origin: origin,
          rightOrigin: rightOrigin,
        ),
      );
      startInsertIdx++;
    }

    final before = List<Map<String, dynamic>>.of(_attributes);
    _rebuildMaterialized();
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: _attributeChangeDelta(before, index, index + count),
    ));
  }

  /// Visible (non-embed-marker) attributes of the character at [index].
  Map<String, dynamic> _visibleAttributesAt(int index) {
    if (index < 0 || index >= _attributes.length) return {};
    return {
      for (final e in _attributes[index].entries)
        if (e.key != _embedKey) e.key: e.value
    };
  }

  /// Yjs-style format delta: retains over [from, to) carrying only the
  /// attributes whose value changed between [before] and the current state
  /// (`null` for removed keys). The text itself must be unchanged.
  List<Map<String, dynamic>> _attributeChangeDelta(
      List<Map<String, dynamic>> before, int from, int to) {
    final ops = <Map<String, dynamic>>[];
    void push(int n, Map<String, dynamic>? attrs) {
      if (ops.isNotEmpty) {
        final last = ops.last;
        final lastAttrs = last['attributes'] as Map<String, dynamic>?;
        if ((attrs == null && lastAttrs == null) ||
            (attrs != null &&
                lastAttrs != null &&
                _deepEquals(attrs, lastAttrs))) {
          last['retain'] = (last['retain'] as int) + n;
          return;
        }
      }
      ops.add({'retain': n, if (attrs != null) 'attributes': attrs});
    }

    if (from > 0) push(from, null);
    for (var i = from; i < to && i < _attributes.length; i++) {
      final old = i < before.length ? before[i] : const <String, dynamic>{};
      final now = _attributes[i];
      final changed = <String, dynamic>{};
      for (final key in {...old.keys, ...now.keys}) {
        if (key == _embedKey) continue;
        if (!_deepEquals(old[key], now[key])) changed[key] = now[key];
      }
      push(1, changed.isEmpty ? null : changed);
    }
    while (ops.isNotEmpty && ops.last['attributes'] == null) {
      ops.removeLast();
    }
    return ops;
  }

  /// Applies a causal format marker received from a remote update.
  void applyRemoteFormat(String key, dynamic value,
      {YId? id, YId? origin, YId? rightOrigin}) {
    final nodeId = id ?? _nextLocalId(1);
    final preDeleted = _preTombstones.remove(nodeId);
    final node = _YataNode<_YTextNodePayload>(
      id: nodeId,
      length: 1,
      payload: _FormatPayload(key, value),
      deleted: preDeleted,
      origin: origin,
      rightOrigin: rightOrigin,
    );
    final insertedAt = _integrateYata(_nodes, node, _sliceTextPayload);
    if (insertedAt < 0) return;
    final before = List<Map<String, dynamic>>.of(_attributes);
    _rebuildMaterialized();
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: _attributeChangeDelta(before, 0, _attributes.length),
    ));
  }

  /// The item anchoring a relative position at [offset]; with a [renderer]
  /// [offset] counts in the rendered space (Yjs
  /// `createRelativePositionFromTypeIndex(type, index, assoc, renderer)`).
  YId? relativeAnchor(int offset, int assoc, {YAbstractRenderer? renderer}) {
    var visible = 0;
    for (final node in _nodes) {
      final vLen = renderer == null
          ? _visibleLength(node)
          : _renderedLength(node, renderer);
      if (vLen == 0) continue;
      final end = visible + vLen;
      if (assoc < 0 && offset > visible && offset <= end) {
        return YId(node.id.client, node.id.clock + (offset - visible - 1));
      }
      if (assoc >= 0 && offset >= visible && offset < end) {
        return YId(node.id.client, node.id.clock + (offset - visible));
      }
      visible = end;
    }
    return null;
  }

  int resolveAnchor(YId? id, int assoc, int fallback,
      {bool followRedone = true, YAbstractRenderer? renderer}) {
    final length = renderer == null ? this.length : renderedLength(renderer);
    if (id == null) return fallback.clamp(0, length);
    var targetId = id;
    final redone = followRedone ? doc?.store.redone : null;
    if (redone != null) {
      final visited = <YId>{};
      while (redone.containsKey(targetId) && visited.add(targetId)) {
        targetId = redone[targetId]!;
      }
    }
    var visible = 0;
    for (final node in _nodes) {
      final vLen = renderer == null
          ? _visibleLength(node)
          : _renderedLength(node, renderer);
      if (node.id.client == targetId.client &&
          targetId.clock >= node.id.clock &&
          targetId.clock < node.id.clock + node.length) {
        if ((renderer == null && node.deleted) || vLen == 0) {
          return visible.clamp(0, length);
        }
        final delta = targetId.clock - node.id.clock;
        final pos = assoc < 0 ? visible + delta + 1 : visible + delta;
        return pos.clamp(0, length);
      }
      visible += vLen;
    }
    return fallback.clamp(0, length);
  }

  void applyRemoteDelete(YId id, int count) {
    applyRemoteDeleteRange(id, 0, count);
  }

  void applyRemoteDeleteRange(YId id, int offset, int count) {
    if (count <= 0) return;
    var anyMissing = false;
    for (var i = 0; i < count; i++) {
      final target = YId(id.client, id.clock + offset + i);
      if (_findNodeIndexContaining(_nodes, target) < 0) {
        _preTombstones.add(target);
        anyMissing = true;
      }
    }
    if (anyMissing &&
        _findNodeIndexContaining(_nodes, YId(id.client, id.clock + offset)) <
            0) {
      return;
    }
    final oldLen = _text.length;
    final visStart = _visibleOffsetOf(YId(id.client, id.clock + offset));
    final changed =
        _deleteYataRange(_nodes, id, offset, count, _sliceTextPayloadForDelete);
    if (!changed) return;
    final before = List<Map<String, dynamic>>.of(_attributes);
    _rebuildMaterialized();
    final removedCount = oldLen - _text.length;
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      // Deleting only format markers changes attributes, not the text.
      delta: removedCount == 0
          ? _attributeChangeDelta(before, 0, _attributes.length)
          : [
              if (visStart > 0) {'retain': visStart},
              {'delete': removedCount},
            ],
    ));
  }

  void insert(int index, String value, [Map<String, Object?>? attrs]) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => insert(index, value, attrs));
      return;
    }
    if (index < 0 || index > length) throw RangeError.index(index, this);
    if (value.isEmpty) return;
    _insertContent(index, value, value, attrs);
  }

  void _insertContent(
      int index, String value, Object content, Map<String, Object?>? attrs,
      {Object? embed, int? nodeIndex}) {
    if (index < 0 || index > length) throw RangeError.index(index, this);

    final insertNodeIdx = nodeIndex ??
        _nodeIndexAtVisibleOffset(index, afterClosingMarkers: index > 0);
    final activeAtInsert = _activeAttributesBeforeNodeIndex(insertNodeIdx);
    final parent = _parentItemId ?? parentKey ?? '';

    var cursor = insertNodeIdx;
    final closingMarkers = <MapEntry<String, dynamic>>[];

    // Emit opening format markers for any requested attributes that differ
    // from the active attributes at the insertion point. Explicit attributes
    // are exact (Yjs `insertText`): inherited keys not listed are negated.
    if (attrs != null) {
      final effective = <String, Object?>{
        for (final key in activeAtInsert.keys)
          if (!attrs.containsKey(key)) key: null,
        ...attrs,
      };
      for (final entry in effective.entries) {
        final prevVal = activeAtInsert[entry.key];
        if (_deepEquals(prevVal, entry.value)) continue;
        final mOrigin = cursor > 0 ? _nodes[cursor - 1].lastId : null;
        final mRight = cursor < _nodes.length ? _nodes[cursor].id : null;
        final mId = doc?.recordStruct(
              length: 1,
              content: YFormatContent(entry.key, entry.value),
              parent: parent,
              origin: mOrigin,
              rightOrigin: mRight,
            ) ??
            _nextLocalId(1);
        _nodes.insert(
          cursor,
          _YataNode<_YTextNodePayload>(
            id: mId,
            length: 1,
            payload: _FormatPayload(entry.key, entry.value),
            origin: mOrigin,
            rightOrigin: mRight,
          ),
        );
        cursor++;
        closingMarkers.add(MapEntry(entry.key, prevVal));
      }
    }

    final origin = cursor > 0 ? _nodes[cursor - 1].lastId : null;
    final rightOrigin = cursor < _nodes.length ? _nodes[cursor].id : null;

    if (embed is YType && doc != null) {
      embed.integrate(doc!, this, null);
    }

    final id = doc?.recordStruct(
          length: value.length,
          content: content,
          parent: parent,
          origin: origin,
          rightOrigin: rightOrigin,
        ) ??
        _nextLocalId(value.length);

    final payload = (content is YEmbedContent || content is YTypeContent)
        ? _EmbedPayload(embed)
        : content is List
            ? _ValuesPayload(content)
            : _TextRunPayload(value);

    _nodes.insert(
      cursor,
      _YataNode<_YTextNodePayload>(
        id: id,
        length: value.length,
        payload: payload,
        origin: origin,
        rightOrigin: rightOrigin,
      ),
    );
    cursor++;

    if (doc != null && embed is YType) {
      embed.emitInitialStructs(id);
    }

    // Emit closing format markers after the inserted item to restore prior
    // attributes for subsequent text.
    for (final entry in closingMarkers) {
      final mOrigin = cursor > 0 ? _nodes[cursor - 1].lastId : null;
      final mRight = cursor < _nodes.length ? _nodes[cursor].id : null;
      final mId = doc?.recordStruct(
            length: 1,
            content: YFormatContent(entry.key, entry.value),
            parent: parent,
            origin: mOrigin,
            rightOrigin: mRight,
          ) ??
          _nextLocalId(1);
      _nodes.insert(
        cursor,
        _YataNode<_YTextNodePayload>(
          id: mId,
          length: 1,
          payload: _FormatPayload(entry.key, entry.value),
          origin: mOrigin,
          rightOrigin: mRight,
        ),
      );
      cursor++;
    }

    _rebuildMaterialized();

    final insertAttrs = _visibleAttributesAt(index);
    final insertOp = <String, dynamic>{
      'insert': switch (payload) {
        _EmbedPayload(:final embed) => embed,
        _ValuesPayload(:final values) => List<dynamic>.of(values),
        _ => value,
      },
      if (insertAttrs.isNotEmpty) 'attributes': insertAttrs,
    };
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: [
        if (index > 0) {'retain': index},
        insertOp,
      ],
    ));
  }

  /// Applies a remote ContentString, ContentEmbed, or nested ContentType item
  /// at its causal YATA position.
  void applyRemote(String value,
      {YId? id,
      YId? origin,
      YId? rightOrigin,
      bool isEmbed = false,
      Object? embed,
      List<dynamic>? values}) {
    if (values != null) value = _embedChar * values.length;
    if (value.isEmpty) return;
    final nodeId = id ?? _nextLocalId(value.length);
    if (_nodes.any((n) => n.id == nodeId) ||
        _preTombstones.contains(nodeId) ||
        _isRangeCovered(_nodes, nodeId, value.length)) {
      return;
    }

    final payload = values != null
        ? _ValuesPayload(values)
        : isEmbed
            ? _EmbedPayload(embed)
            : _TextRunPayload(value);
    final node = _YataNode<_YTextNodePayload>(
      id: nodeId,
      length: value.length,
      payload: payload,
      origin: origin,
      rightOrigin: rightOrigin,
    );
    final insertedAt = _integrateYata(_nodes, node, _sliceTextPayload);
    if (insertedAt < 0) return;

    for (var i = 0; i < value.length; i++) {
      final charId = YId(nodeId.client, nodeId.clock + i);
      if (_preTombstones.remove(charId)) {
        _deleteYataRange(_nodes, charId, 0, 1, _sliceTextPayloadForDelete);
      }
    }

    if (isEmbed && embed is YType && doc != null) {
      embed.integrate(doc!, this, null);
    }

    final oldLen = _text.length;
    _rebuildMaterialized();
    final addedLen = _text.length - oldLen;
    if (addedLen > 0) {
      final visStart = _visibleOffsetOf(nodeId);
      final insertAttrs = _visibleAttributesAt(visStart);
      final insertOp = <String, dynamic>{
        'insert': values != null
            ? List<dynamic>.of(values)
            : isEmbed
                ? embed
                : _text.substring(
                    visStart.clamp(0, _text.length),
                    (visStart + addedLen).clamp(0, _text.length),
                  ),
        if (insertAttrs.isNotEmpty) 'attributes': insertAttrs,
      };
      _emitEvent(YEvent(
        target: this,
        keysChanged: const {},
        delta: [
          if (visStart > 0) {'retain': visStart},
          insertOp,
        ],
      ));
    }
  }

  /// Integrates a remote garbage-collected item (Yjs `ContentDeleted`) as a
  /// deleted node at its causal position, so later items can find their
  /// origins. It changes no visible content.
  void applyRemoteGc(int length,
      {required YId id, YId? origin, YId? rightOrigin}) {
    if (_isRangeCovered(_nodes, id, length)) return;
    _integrateYata(
        _nodes,
        _YataNode<_YTextNodePayload>(
          id: id,
          length: length,
          payload: const _DeletedPayload(),
          deleted: true,
          origin: origin,
          rightOrigin: rightOrigin,
        ),
        _sliceTextPayload);
    for (var i = 0; i < length; i++) {
      _preTombstones.remove(YId(id.client, id.clock + i));
    }
  }

  void delete(int index, int count) {
    if (doc != null && !doc!.inTransaction) {
      doc!.transact(() => delete(index, count));
      return;
    }
    if (index < 0 || count < 0 || index + count > length) {
      throw RangeError('Invalid text delete range');
    }
    if (count == 0) return;

    // Remember where the deleted range starts so the formatting gap can be
    // cleaned up afterwards (Yjs `deleteText` -> `cleanupFormattingGap`).
    final gapStartIdx = _nodeIndexAtVisibleOffset(index,
        afterClosingMarkers: false, slicer: _sliceTextPayloadForDelete);
    final gapStartAttributes = _activeAttributesBeforeNodeIndex(gapStartIdx);

    final end = index + count;
    var visible = 0;
    var i = 0;
    while (i < _nodes.length && visible < end) {
      final node = _nodes[i];
      final vLen = _visibleLength(node);
      if (vLen == 0) {
        i++;
        continue;
      }
      final nodeStart = visible;
      final nodeEnd = visible + vLen;
      if (nodeEnd <= index) {
        visible = nodeEnd;
        i++;
        continue;
      }
      final overlapStart = index > nodeStart ? index : nodeStart;
      final overlapEnd = end < nodeEnd ? end : nodeEnd;
      if (overlapStart > nodeStart) {
        _splitNodeAt(
            _nodes, i, overlapStart - nodeStart, _sliceTextPayloadForDelete);
        visible = overlapStart;
        i++;
        continue;
      }
      final take = overlapEnd - overlapStart;
      if (take < node.length) {
        _splitNodeAt(_nodes, i, take, _sliceTextPayloadForDelete);
      }
      final target = _nodes[i];
      target.deleted = true;
      if (target.payload case _EmbedPayload(:final embed)) {
        if (embed is YType && identical(embed.parent, this)) {
          embed._parent = null;
        }
      }
      if (doc != null && target.id.client >= 0) {
        doc!.store.deleteRange(target.id, target.length);
      }
      visible = overlapEnd;
      i++;
    }
    _cleanupFormattingGap(gapStartIdx, gapStartAttributes);

    _rebuildMaterialized();
    _emitEvent(YEvent(
      target: this,
      keysChanged: const {},
      delta: [
        if (index > 0) {'retain': index},
        {'delete': count},
      ],
    ));
  }

  /// Port of Yjs `cleanupFormattingGap`: in the run of format markers and
  /// deleted content starting at [startIdx], deletes every marker that is
  /// overwritten later in the run or that re-applies the value already
  /// active at the start of the run.
  void _cleanupFormattingGap(
      int startIdx, Map<String, dynamic> startAttributes) {
    var endIdx = startIdx;
    final endFormats = <String, _YataNode<_YTextNodePayload>>{};
    while (endIdx < _nodes.length) {
      final node = _nodes[endIdx];
      if (!node.deleted && _visibleLength(node) > 0) break;
      if (!node.deleted && node.payload is _FormatPayload) {
        endFormats[(node.payload as _FormatPayload).key] = node;
      }
      endIdx++;
    }
    for (var i = startIdx; i < endIdx; i++) {
      final node = _nodes[i];
      final payload = node.payload;
      if (node.deleted || payload is! _FormatPayload) continue;
      if (!identical(endFormats[payload.key], node) ||
          _deepEquals(startAttributes[payload.key], payload.value)) {
        node.deleted = true;
        if (doc != null && node.id.client >= 0) {
          doc!.store.deleteRange(node.id, 1);
        }
      }
    }
  }

  int _visibleOffsetOf(YId id) {
    var visible = 0;
    for (final node in _nodes) {
      final vLen = _visibleLength(node);
      if (node.id.client == id.client &&
          id.clock >= node.id.clock &&
          id.clock < node.id.clock + node.length) {
        if (vLen > 0) visible += id.clock - node.id.clock;
        return visible;
      }
      visible += vLen;
    }
    return visible;
  }

  void _rebuildMaterialized() {
    final buffer = StringBuffer();
    _attributes.clear();
    final active = <String, dynamic>{};
    for (final node in _nodes) {
      if (node.deleted) continue;
      final payload = node.payload;
      if (payload is _FormatPayload) {
        if (payload.value == null) {
          active.remove(payload.key);
        } else {
          active[payload.key] = payload.value;
        }
      } else if (payload is _TextRunPayload) {
        buffer.write(payload.text);
        for (var i = 0; i < payload.text.length; i++) {
          _attributes.add(Map<String, dynamic>.of(active));
        }
      } else if (payload is _EmbedPayload) {
        buffer.write(_embedChar);
        _attributes.add({
          ...active,
          _embedKey: payload.embed,
        });
      } else if (payload is _ValuesPayload) {
        for (final value in payload.values) {
          buffer.write(_embedChar);
          _attributes.add({...active, _embedKey: value});
        }
      }
    }
    _text = buffer.toString();
  }

  @override
  YText clone() {
    final copy = YText();
    final delta = toDelta().map((op) {
      final ins = op['insert'];
      return <String, Object?>{
        'insert': ins is YType ? ins.clone() : _cloneValue(ins),
        if (op.containsKey('attributes'))
          'attributes': Map<String, Object?>.from(op['attributes'] as Map),
      };
    }).toList(growable: false);
    copy.applyDelta(delta);
    return copy;
  }

  @override
  String toString() => _text;

  /// Internal history restore that does not allocate CRDT structs.
  void restoreFromJson(String value) {
    _text = value;
    _attributes
      ..clear()
      ..addAll(List<Map<String, dynamic>>.generate(
          value.length, (_) => <String, dynamic>{}));
    _nodes.clear();
    _preTombstones.clear();
  }

  /// Rebuilds the causal YATA node index from the document's struct store.
  void rebuildIndexes(YStructStore store) {
    final expectedParent = _parentItemId ?? parentKey ?? '';
    _nodes.clear();
    _preTombstones.clear();
    final items = <YItem>[];
    for (final structs in store.clients.values) {
      for (final struct in structs) {
        if (struct is! YItem) continue;
        if (struct.parent != expectedParent) continue;
        if (struct.content is String ||
            struct.content is YEmbedContent ||
            struct.content is YFormatContent ||
            struct.content is YTypeContent ||
            struct.content is List) {
          items.add(struct);
        }
      }
    }
    items.sort((a, b) => _compareIds(a.id, b.id));
    for (final item in items) {
      final content = item.content;
      final _YTextNodePayload payload;
      if (content is String) {
        payload = _TextRunPayload(content);
      } else if (content is YEmbedContent) {
        payload = _EmbedPayload(content.value);
      } else if (content is YFormatContent) {
        payload = _FormatPayload(content.key, content.value);
      } else if (content is List) {
        payload = _ValuesPayload(content);
      } else {
        continue;
      }
      _integrateYata(
        _nodes,
        _YataNode<_YTextNodePayload>(
          id: item.id,
          length: item.length,
          payload: payload,
          deleted: item.deleted,
          origin: item.origin,
          rightOrigin: item.rightOrigin,
        ),
        _sliceTextPayload,
      );
    }
    _rebuildMaterialized();
  }

  @override
  String toJson() => _text;
}

int _compareIds(YId left, YId right) {
  final client = left.client.compareTo(right.client);
  return client != 0 ? client : left.clock.compareTo(right.clock);
}

void _assertValue(dynamic value) {
  if (value is Function || value is YType && value.doc != null) {
    if (value is YType && value.doc != null) {
      throw StateError('A YType cannot be integrated into two documents');
    }
  }
}

dynamic _cloneValue(dynamic value) {
  if (value is YType) return value.clone();
  if (value is Map) {
    return {
      for (final entry in value.entries) entry.key: _cloneValue(entry.value),
    };
  }
  if (value is List) return value.map(_cloneValue).toList(growable: false);
  return value;
}

dynamic _jsonValue(dynamic value) {
  if (value is YType) return value.toJson();
  if (value is YDoc) return value.guid;
  return value;
}

/// Structural equality for attribute values (JSON-like maps / lists), like
/// Yjs `equalAttrs` / lib0 `equalityDeep`.
bool _deepEquals(dynamic a, dynamic b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_deepEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

bool _sameAttributes(Map<String, dynamic> left, Map<String, dynamic> right) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (!right.containsKey(entry.key) ||
        !_deepEquals(right[entry.key], entry.value)) {
      return false;
    }
  }
  return true;
}
