part of 'types.dart';

// Yjs v14 unified `Y.Type` (`src/ytype.js`) as seen by y-xml: a named node
// with attributes (a map) and children (a formatted sequence of text,
// embeds, nested types and arbitrary values).
//
// The Dart port keeps its flat YText / YArray / YMap types. [YXmlElement] is
// the unified type: a facade over an internal [YText] (the child list, which
// already supports formatted text, embeds, nested types and value runs) and
// an internal [YMap] (the attributes). Both containers integrate into the
// same item of the element (children carry no `parentSub`, attributes do),
// so the wire format is the one of Yjs v14 (`ContentType` refs 3 / 4 / 5,
// see [YXmlElement.legacyTypeRef]). The containers delegate their parent,
// item, deletion state and events to the element.

/// Yjs `YXmlElementRefID`.
const int _yXmlElementRef = 3;

/// Yjs `YXmlFragmentRefID`.
const int _yXmlFragmentRef = 4;

/// Yjs `YXmlHookRefID`.
const int _yXmlHookRef = 5;

/// lib0 `delta.create(name)`: a (deep) delta of a unified Yjs v14 type.
///
/// [children] holds the child-list ops (Quill-like maps of the Dart port:
/// `{insert, attributes?, attribution?}`, `{retain}`, `{delete}` and
/// `{modify: YTypeDelta}`); list inserts may contain nested [YTypeDelta]s
/// (deep renders). [attrs] holds the attribute ops by key:
/// `{type: 'insert', value, attribution?}`, `{type: 'delete'}` and
/// `{type: 'modify', value: YTypeDelta}`.
class YTypeDelta {
  final String? name;
  final YDeltaBuilder children;
  final Map<String, Map<String, dynamic>> attrs;

  YTypeDelta([this.name])
      : children = YDeltaBuilder(),
        attrs = {};

  YTypeDelta._(this.name, this.children, this.attrs);

  /// Inserts text (a [String]) or a list of children (values, [YType]s or
  /// nested [YTypeDelta]s).
  YTypeDelta insert(Object content,
      [Map<String, dynamic>? format, Map<String, dynamic>? attribution]) {
    children.insert(content, format, attribution);
    return this;
  }

  YTypeDelta retain(int length, [Map<String, dynamic>? format]) {
    children.retain(length, format);
    return this;
  }

  YTypeDelta delete(int length) {
    children.delete(length);
    return this;
  }

  /// lib0 `modify(change)`: changes the nested type at the current position.
  YTypeDelta modify(YTypeDelta change, [Map<String, dynamic>? format]) {
    children.modify(change, format);
    return this;
  }

  YTypeDelta setAttr(String key, Object? value,
      [Map<String, dynamic>? attribution]) {
    attrs[key] = {
      'type': 'insert',
      'value': value,
      if (attribution != null) 'attribution': attribution,
    };
    return this;
  }

  YTypeDelta deleteAttr(String key) {
    attrs[key] = {'type': 'delete'};
    return this;
  }

  YTypeDelta modifyAttr(String key, YTypeDelta change) {
    attrs[key] = {'type': 'modify', 'value': change};
    return this;
  }

  /// The child-list ops.
  List<Map<String, dynamic>> get childOps => children.done();

  /// lib0 `delta.done()`.
  YTypeDelta done() => this;

  bool get isEmpty => childOps.isEmpty && attrs.isEmpty;

  /// lib0 `delta.toJSON()`: `{name?, children?, attrs?}` (nested deltas and
  /// types are converted too).
  Map<String, dynamic> toJson() {
    final ops = childOps;
    return {
      if (name != null) 'name': name,
      if (ops.isNotEmpty) 'children': _deltaJson(ops),
      if (attrs.isNotEmpty) 'attrs': _deltaJson(attrs),
    };
  }

  bool equals(YTypeDelta other) => this == other;

  @override
  bool operator ==(Object other) =>
      other is YTypeDelta && deltaEquals(toJson(), other.toJson());

  @override
  int get hashCode => Object.hash(name, childOps.length, attrs.length);

  @override
  String toString() => 'YTypeDelta(${toJson()})';
}

dynamic _deltaJson(dynamic value) {
  if (value is YTypeDelta) return value.toJson();
  if (value is YType) return value.toJson();
  if (value is Map) {
    return {
      for (final e in value.entries) '${e.key}': _deltaJson(e.value),
    };
  }
  if (value is List) return [for (final v in value) _deltaJson(v)];
  return value;
}

/// The unified Yjs v14 `Y.Type` (y-xml: `YXmlElement` / `YXmlFragment`): a
/// node with an optional [name], attributes and children.
class YXmlElement extends YType {
  /// The node name (Yjs `type.name`); `null` for fragments.
  final String? name;

  /// The `ContentType` ref written to updates (Yjs `_legacyTypeRef`):
  /// `YXmlElementRefID` (3) for named nodes, `YXmlFragmentRefID` (4)
  /// otherwise, or the ref read from an update (e.g. `YXmlHookRefID`, 5).
  final int legacyTypeRef;

  final YText _children = YText();
  final YMap _attrs = YMap();

  YXmlElement([this.name, int? legacyTypeRef])
      : legacyTypeRef = legacyTypeRef ??
            (name == null ? _yXmlFragmentRef : _yXmlElementRef) {
    _children._host = this;
    _attrs._host = this;
    _children._parent = this;
    _attrs._parent = this;
  }

  /// Yjs `Y.Type.from(delta)`: a new (not yet integrated) type holding the
  /// content of [d].
  static YXmlElement from(YTypeDelta d) => YXmlElement(d.name)..applyDelta(d);

  @override
  YType containerFor({required bool attribute}) =>
      attribute ? _attrs : _children;

  @override
  void integrate(YDoc doc, YType? parent, String? parentKey) {
    super.integrate(doc, parent, parentKey);
    _children.integrate(doc, this, null);
    _attrs.integrate(doc, this, null);
  }

  void _transact(void Function() f) {
    final d = doc;
    if (d != null && !d.inTransaction) {
      d.transact(f);
    } else {
      f();
    }
  }

  /// Number of children (text counts one per UTF-16 unit, like Yjs).
  int get length => _children.length;

  // ---------------------------------------------------------------------
  // Attributes

  /// Yjs `setAttr(key, value)`. Returns [value].
  T setAttr<T>(String key, T value) {
    _attrs.set(key, value is YTypeDelta ? YXmlElement.from(value) : value);
    return value;
  }

  dynamic getAttr(String key) => _attrs.get(key);
  bool hasAttr(String key) => _attrs.has(key);
  void deleteAttr(String key) => _attrs.remove(key);

  /// Yjs `getAttrs()`: every attribute as a new map.
  Map<String, dynamic> getAttrs() => {
        for (final e in _attrs.entries) e.key: e.value,
      };

  void clearAttrs() => _attrs.clear();

  void forEachAttr(
      void Function(dynamic value, String key, YXmlElement type) f) {
    for (final e in _attrs.entries.toList()) {
      f(e.value, e.key, this);
    }
  }

  Iterable<String> attrKeys() => _attrs.keys;
  Iterable<dynamic> attrValues() => _attrs.values;
  Iterable<MapEntry<String, dynamic>> attrEntries() => _attrs.entries;
  int get attrSize => _attrs.size;

  // ---------------------------------------------------------------------
  // Children

  /// Yjs `insert(index, content, format?)`: [content] is a [String] (text)
  /// or a list of children (values, [YType]s or [YTypeDelta]s, which become
  /// new types). [format] applies to the inserted content (without it, the
  /// content is unformatted).
  void insert(int index, Object content, [Map<String, Object?>? format]) {
    _transact(() => _insertAt(index, content, format ?? const {}));
  }

  void _insertAt(int index, Object content, Map<String, Object?> format) {
    if (content is String) {
      if (content.isNotEmpty) _children.insert(index, content, format);
      return;
    }
    if (content is! List) {
      throw ArgumentError.value(content, 'content', 'expected String or List');
    }
    final values = [
      for (final c in content) c is YTypeDelta ? YXmlElement.from(c) : c
    ];
    var pos = index;
    var i = 0;
    while (i < values.length) {
      final first = values[i];
      if (first is YType) {
        _children.insertEmbed(pos, first, format);
        pos++;
        i++;
        continue;
      }
      if (first is YDoc) {
        throw UnsupportedError(
            'Subdocuments as children of a YXmlElement are not supported');
      }
      var j = i + 1;
      while (j < values.length && values[j] is! YType && values[j] is! YDoc) {
        j++;
      }
      final run = values.sublist(i, j);
      if (pos < 0 || pos > length) throw RangeError.index(pos, this);
      _children._insertContent(pos, _embedChar * run.length, run, format);
      pos += run.length;
      i = j;
    }
  }

  /// Yjs `format(index, length, formats)`.
  void format(int index, int length, Map<String, Object?> formats) =>
      _children.format(index, length, formats);

  void push(Object content) => insert(length, content);
  void unshift(Object content) => insert(0, content);

  /// Yjs `delete(index, length = 1)`.
  void delete(int index, [int length = 1]) => _children.delete(index, length);

  /// Yjs `get(index)`: the child at [index] (one character of text, a value
  /// or a nested type); `null` when out of range.
  dynamic get(int index) => _textChildAt(_children, index);

  /// Yjs `slice(start, end)` (negative indexes count from the end).
  List<dynamic> slice([int start = 0, int? end]) {
    final len = length;
    var s = start < 0 ? len + start : start;
    var e = end == null ? len : (end < 0 ? len + end : end);
    if (s < 0) s = 0;
    if (e > len) e = len;
    return [for (var i = s; i < e; i++) get(i)];
  }

  /// Yjs `toArray()`: text runs (one string per equally formatted run) and
  /// the other children.
  List<dynamic> toArray() => [
        for (final op in _children.toDelta()) op['insert'],
      ];

  List<T> map<T>(T Function(dynamic child, int index) f) {
    final children = toArray();
    return [for (var i = 0; i < children.length; i++) f(children[i], i)];
  }

  void forEach(void Function(dynamic child, int index) f) {
    final children = toArray();
    for (var i = 0; i < children.length; i++) {
      f(children[i], i);
    }
  }

  /// Yjs `toJSON()`: `{name?, children?, attrs?}`.
  @override
  Map<String, dynamic> toJson() {
    final attrs = {
      for (final e in _attrs.entries) e.key: _jsonValue(e.value),
    };
    return {
      if (name != null) 'name': name,
      if (length > 0) 'children': [for (final c in toArray()) _jsonValue(c)],
      if (attrs.isNotEmpty) 'attrs': attrs,
    };
  }

  /// Yjs `toString({ forceTag })`: an XML rendering.
  @override
  String toString({bool forceTag = false}) {
    String render(dynamic value) => value is YXmlElement
        ? value.toString(forceTag: true)
        : value is YType
            ? jsonEncode(value.toJson())
            : jsonEncode(value);
    final attrs = [
      for (final e in _attrs.entries) (e.key, render(e.value)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final attrsString = (attrs.isNotEmpty ? ' ' : '') +
        attrs.map((a) => '${a.$1}=${a.$2}').join(' ');
    final children = toArray().map((c) => c is String ? c : render(c)).join();
    if (name == null && !forceTag && attrs.isEmpty) return children;
    final tag = name ?? '';
    if (length == 0) return '<$tag$attrsString />';
    return '<$tag$attrsString>$children</$tag>';
  }

  // ---------------------------------------------------------------------
  // Deltas

  /// Yjs v14 `toDelta({ renderer, deep })`: the content as a [YTypeDelta].
  /// Without [deep], nested types are inserted as [YType] objects.
  YTypeDelta toDelta({YAbstractRenderer? renderer, bool deep = false}) {
    final r = renderer ?? _renderer;
    final d = YTypeDelta._(
        name,
        renderChildrenDelta(_children.renderItems(), r),
        renderMapDelta(_attrs.renderEntries(), r));
    return deep ? _deepen(d, r) : d;
  }

  /// Yjs v14 `toDeltaDeep({ renderer })`: nested types are rendered as
  /// nested [YTypeDelta]s.
  YTypeDelta toDeltaDeep({YAbstractRenderer? renderer}) =>
      toDelta(renderer: renderer, deep: true);

  /// Yjs v14 `applyDelta(d)` (without renderer support): inserts, retains
  /// (formatting), deletes and `modify` ops of the children, and the
  /// `setAttr` / `deleteAttr` / `modifyAttr` ops of the attributes.
  void applyDelta(YTypeDelta d) {
    if (d.isEmpty) return;
    _transact(() {
      _applyChildOps(_children, d.childOps,
          insert: (index, content, format) =>
              _insertAt(index, content, format ?? const {}));
      _applyAttrOps(_attrs, d.attrs);
    });
  }

  @override
  YXmlElement clone() {
    final copy = YXmlElement(name, legacyTypeRef);
    var pos = 0;
    for (final op
        in renderChildrenDelta(_children.renderItems(), null, textEmbeds: true)
            .done()) {
      final ins = op['insert'];
      final attrs = op['attributes'] is Map
          ? Map<String, Object?>.from(op['attributes'] as Map)
          : const <String, Object?>{};
      if (ins is String) {
        copy._children.insert(pos, ins, attrs);
        pos += ins.length;
      } else if (ins is List) {
        final values = [for (final v in ins) _cloneValue(v)];
        copy._children
            ._insertContent(pos, _embedChar * values.length, values, attrs);
        pos += values.length;
      } else {
        copy._children.insertEmbed(pos, _cloneValue(ins), attrs);
        pos++;
      }
    }
    for (final e in _attrs.entries) {
      copy._attrs.set(e.key, _cloneValue(e.value));
    }
    return copy;
  }

  /// The maintained delta cache (Yjs `type.delta`).
  YTypeDelta get delta => _delta as YTypeDelta;

  @override
  Object _renderState(YAbstractRenderer? renderer) =>
      toDelta(renderer: renderer);

  @override
  Object? _renderChange(YAbstractRenderer? renderer, YIdSet itemsToRender,
      {bool retainInserts = false,
      bool retainDeletes = false,
      YIdSet? insertedItems,
      Set<String>? keys}) {
    final change = YTypeDelta._(
        name,
        renderChildrenDelta(_children.renderItems(), renderer,
            itemsToRender: itemsToRender,
            retainInserts: retainInserts,
            retainDeletes: retainDeletes,
            insertedItems: insertedItems),
        renderMapDelta(_attrs.renderEntries(), renderer,
            itemsToRender: itemsToRender,
            keys: keys ?? _attrs._keysTouchedBy(itemsToRender)));
    return change.isEmpty ? null : change;
  }

  @override
  void _applyChangeToState(Object state, Object change) {
    final s = state as YTypeDelta;
    final c = change as YTypeDelta;
    s.children.apply(c.children);
    applyMapDelta(s.attrs, c.attrs);
  }

  @override
  Object? _diffStates(Object a, Object b) {
    final x = a as YTypeDelta;
    final y = b as YTypeDelta;
    final d = YTypeDelta._(name, YDeltaBuilder.diff(x.children, y.children),
        diffMapDeltas(x.attrs, y.attrs));
    return d.isEmpty ? null : d;
  }
}

/// The child of [text] at [index]: one character, or the embed / value /
/// nested type there; `null` when out of range.
dynamic _textChildAt(YText text, int index) {
  if (index < 0 || index >= text._text.length) return null;
  final attrs = index < text._attributes.length
      ? text._attributes[index]
      : const <String, dynamic>{};
  if (attrs.containsKey(_embedKey)) return attrs[_embedKey];
  return text._text[index];
}

/// Applies the child-list ops [ops] to the sequence container [target] (a
/// [YText] or a [YArray]); [insert] performs inserts.
void _applyChildOps(YType target, List<Map<String, dynamic>> ops,
    {required void Function(
            int index, Object content, Map<String, Object?>? format)
        insert}) {
  var index = 0;
  for (final op in ops) {
    final rawFormat = op['attributes'];
    final format =
        rawFormat is Map ? Map<String, Object?>.from(rawFormat) : null;
    if (op.containsKey('insert')) {
      final content = op['insert'] as Object;
      insert(index, content, format);
      index += content is String
          ? content.length
          : content is List
              ? content.length
              : 1;
    } else if (op['retain'] is int) {
      final n = op['retain'] as int;
      if (target is YText && format != null && format.isNotEmpty) {
        target.format(index, n, format);
      }
      index += n;
    } else if (op['delete'] is int) {
      final n = op['delete'] as int;
      if (target is YText) target.delete(index, n);
      if (target is YArray) target.delete(index, n);
    } else if (op.containsKey('modify')) {
      final child = switch (target) {
        YText() => _textChildAt(target, index),
        YArray() => target.get(index),
        _ => null,
      };
      if (child is! YType) {
        throw StateError('modify op does not address a nested type');
      }
      applyTypeDelta(child, op['modify'] as YTypeDelta);
      index += 1;
    }
  }
}

void _applyAttrOps(YMap target, Map<String, Map<String, dynamic>> attrs) {
  for (final e in attrs.entries) {
    final op = e.value;
    switch (op['type']) {
      case 'insert':
        final value = op['value'];
        target.set(
            e.key, value is YTypeDelta ? YXmlElement.from(value) : value);
      case 'delete':
        target.remove(e.key);
      case 'modify':
        final child = target.get(e.key);
        if (child is! YType) {
          throw StateError('modifyAttr op does not address a nested type');
        }
        applyTypeDelta(child, op['value'] as YTypeDelta);
    }
  }
}

/// Yjs v14 `type.applyDelta(d)` for any shared type: [YXmlElement]s apply
/// children and attributes, [YText] / [YArray] the children ops and [YMap]
/// the attribute ops.
void applyTypeDelta(YType type, YTypeDelta d) {
  switch (type) {
    case YXmlElement():
      type.applyDelta(d);
    case YText():
      void run() {
        _applyChildOps(type, d.childOps, insert: (index, content, format) {
          if (content is String) {
            type.insert(index, content, format ?? const {});
          } else if (content is List) {
            var i = index;
            for (final c in content) {
              type.insertEmbed(
                  i++, c is YTypeDelta ? YXmlElement.from(c) : c, format);
            }
          } else {
            type.insertEmbed(index, content, format);
          }
        });
      }
      final doc = type.doc;
      if (doc != null && !doc.inTransaction) {
        doc.transact(run);
      } else {
        run();
      }
    case YArray():
      void run() {
        _applyChildOps(type, d.childOps, insert: (index, content, _) {
          final values = content is List ? content : [content];
          type.insert(index, [
            for (final c in values) c is YTypeDelta ? YXmlElement.from(c) : c
          ]);
        });
      }
      final doc = type.doc;
      if (doc != null && !doc.inTransaction) {
        doc.transact(run);
      } else {
        run();
      }
    case YMap():
      final doc = type.doc;
      if (doc != null && !doc.inTransaction) {
        doc.transact(() => _applyAttrOps(type, d.attrs));
      } else {
        _applyAttrOps(type, d.attrs);
      }
    default:
      throw ArgumentError('Unsupported shared type ${type.runtimeType}');
  }
}

/// Yjs v14 `toDeltaDeep({ renderer })` for any shared type: an
/// [YXmlElement] renders its children and attributes, a [YText] / [YArray]
/// its children and a [YMap] its attributes. Nested types are rendered as
/// nested [YTypeDelta]s.
YTypeDelta typeToDeltaDeep(YType type, {YAbstractRenderer? renderer}) {
  final r = renderer ?? type._renderer;
  final YTypeDelta d = switch (type) {
    YXmlElement() => type.toDelta(renderer: r),
    YText() => YTypeDelta._(null, renderChildrenDelta(type.renderItems(), r),
        <String, Map<String, dynamic>>{}),
    YArray() => YTypeDelta._(null, renderChildrenDelta(type.renderItems(), r),
        <String, Map<String, dynamic>>{}),
    YMap() => YTypeDelta._(
        null, YDeltaBuilder(), renderMapDelta(type.renderEntries(), r)),
    _ => throw ArgumentError('Unsupported shared type ${type.runtimeType}'),
  };
  return _deepen(d, r);
}

/// Replaces the nested types of [d] (in list inserts and attribute values)
/// with their deep renders.
YTypeDelta _deepen(YTypeDelta d, YAbstractRenderer? renderer) {
  final children = YDeltaBuilder.fromJson([
    for (final op in d.children.done())
      op['insert'] is List
          ? {
              ...op,
              'insert': [
                for (final v in op['insert'] as List)
                  v is YType ? typeToDeltaDeep(v, renderer: renderer) : v
              ],
            }
          : op
  ]);
  final attrs = {
    for (final e in d.attrs.entries)
      e.key: e.value['value'] is YType
          ? {
              ...e.value,
              'value': typeToDeltaDeep(e.value['value'] as YType,
                  renderer: renderer),
            }
          : e.value
  };
  return YTypeDelta._(d.name, children, attrs);
}

/// The nested type held by a rendered child item, if any.
YType? _renderedType(YRenderItem item) => switch (item.content) {
      YRenderEmbed(:final embed) when embed is YType => embed,
      YRenderAny(:final values) when values.length == 1 && values[0] is YType =>
        values[0] as YType,
      _ => null,
    };

/// Yjs v14 change render `type.toDelta({ renderer, itemsToRender,
/// retainDeletes: true, modified, deep: true })`: inserted content is
/// rendered deeply, retained nested types that changed ([modified]) become
/// `modify` ops (`modifyAttr` for attributes).
YTypeDelta? _deepChangeDelta(YType type, YAbstractRenderer? renderer,
    YIdSet itemsToRender, Set<YType> modified) {
  final Iterable<YRenderItem>? items = switch (type) {
    YXmlElement() => type._children.renderItems(),
    YText() => type.renderItems(),
    YArray() => type.renderItems(),
    _ => null,
  };
  final YMap? map = switch (type) {
    YXmlElement() => type._attrs,
    YMap() => type,
    _ => null,
  };
  final children = YDeltaBuilder();
  if (items != null) {
    var segment = <YRenderItem>[];
    void flush() {
      if (segment.isEmpty) return;
      renderChildrenDelta(segment, renderer,
          into: children, itemsToRender: itemsToRender, retainDeletes: true);
      segment = [];
    }

    for (final item in items) {
      final child = _renderedType(item);
      if (child != null &&
          !item.deleted &&
          modified.contains(child) &&
          !itemsToRender.intersects(item.id.client, item.id.clock, 1)) {
        flush();
        final change =
            _deepChangeDelta(child, renderer, itemsToRender, modified);
        if (change == null) {
          children.retain(1);
        } else {
          children.modify(change);
        }
        continue;
      }
      segment.add(item);
    }
    flush();
  }
  final attrs = <String, Map<String, dynamic>>{};
  if (map != null) {
    final entries = map.renderEntries().toList();
    final keys = {
      for (final e in entries)
        for (final node in map._keyNodes[e.key] ?? const <_YataNode<dynamic>>[])
          if (itemsToRender.intersects(
              node.id.client, node.id.clock, node.length))
            e.key
    };
    attrs.addAll(renderMapDelta(entries, renderer,
        itemsToRender: itemsToRender, keys: keys));
    for (final e in entries) {
      if (keys.contains(e.key) || e.value.deleted) continue;
      final value = map.get(e.key);
      if (value is YType && modified.contains(value)) {
        final change =
            _deepChangeDelta(value, renderer, itemsToRender, modified);
        if (change != null) attrs[e.key] = {'type': 'modify', 'value': change};
      }
    }
  }
  final name = type is YXmlElement ? type.name : null;
  final d = _deepen(YTypeDelta._(name, children, attrs), renderer);
  return d.isEmpty ? null : d;
}

/// Yjs `computeModifiedFromItems`: every type (and its ancestors) holding
/// an item of [items].
Set<YType> _computeModified(YDoc doc, YIdSet items) {
  final modified = Set<YType>.identity();
  for (final entry in items.clients.entries) {
    final structs = doc.store.clients[entry.key];
    if (structs == null) continue;
    for (final range in entry.value) {
      var clock = range.clock;
      while (clock < range.end) {
        final index = doc.store.getIndex(YId(entry.key, clock));
        if (index.index < 0) break;
        final struct = index.structs[index.index];
        if (struct is YItem) {
          YType? type = doc.resolveParentType(struct)?.hostType;
          while (type != null && modified.add(type)) {
            type = type.parent;
          }
        }
        clock = struct.id.clock + struct.length;
      }
    }
  }
  return modified;
}

/// Yjs `diffDocsToDelta(v1, v2, { renderer })`: the changes from [v1] to
/// [v2] as a delta of `modifyAttr` ops, one per changed root type of [v2]
/// (rendered with the diff renderer of both documents by default).
YTypeDelta diffDocsToDelta(YDoc v1, YDoc v2, {YAbstractRenderer? renderer}) {
  final r = renderer ?? createDiffRenderer(v1, v2);
  final insertDiff = diffIdSet(createInsertSetFromStructStore(v2.store, false),
      createInsertSetFromStructStore(v1.store, false));
  final deleteDiff = diffIdSet(createDeleteSetFromStructStore(v2.store),
      createDeleteSetFromStructStore(v1.store));
  // don't render items that have been inserted and then deleted
  final insertsOnly = diffIdSet(insertDiff, deleteDiff);
  final itemsToRender = mergeIdSets([insertsOnly, deleteDiff]);
  final modified = _computeModified(v2, itemsToRender);
  final d = YTypeDelta();
  for (final entry in v2.sharedTypes) {
    if (!modified.contains(entry.value)) continue;
    final change = _deepChangeDelta(entry.value, r, itemsToRender, modified);
    d.modifyAttr(entry.key, change ?? YTypeDelta());
  }
  return d;
}
