/// Port of the Yjs v14 renderer API (`referencias/yjs-main/src/utils/
/// Renderer.js` and `renderer-helpers.js`): [YAbstractRenderer],
/// [YAttributionsRenderer] and the full-state attributed rendering of
/// `YType.toDelta({ renderer })` (see [renderChildrenDelta] and
/// [renderMapDelta]).
///
/// Both full-state renders and change renders (Yjs `toDelta({ renderer,
/// itemsToRender, retainInserts, retainDeletes, insertedItems })`, used by
/// event deltas, the maintained `delta` cache and renderer `change` events)
/// are supported for flat types. The `DiffRenderer` / `SnapshotRenderer`
/// live in `diff_renderer.dart`.
library;

import 'id.dart';
import 'ids.dart';
import 'meta.dart';

/// The subset of Yjs `AbstractContent` the renderers need.
sealed class YRenderContent {
  int get length;

  /// Yjs `isCountable()`: counts towards the type's length.
  bool get isCountable;

  YRenderContent copy();

  /// Yjs `splice(offset)`: this content keeps `[0, offset)`; the returned
  /// content holds the rest.
  YRenderContent splice(int offset);

  /// Yjs `getContent()`.
  List<dynamic> getContent();
}

/// Yjs `ContentString`.
final class YRenderString extends YRenderContent {
  String str;
  YRenderString(this.str);
  @override
  int get length => str.length;
  @override
  bool get isCountable => true;
  @override
  YRenderString copy() => YRenderString(str);
  @override
  YRenderString splice(int offset) {
    final right = YRenderString(str.substring(offset));
    str = str.substring(0, offset);
    if (offset > 0) {
      final firstCharCode = str.codeUnitAt(offset - 1);
      if (firstCharCode >= 0xD800 && firstCharCode <= 0xDBFF) {
        // a surrogate pair was split: replace both halves (like Yjs)
        str = '${str.substring(0, offset - 1)}�';
        right.str = '�${right.str.substring(1)}';
      }
    }
    return right;
  }

  @override
  List<dynamic> getContent() => str.split('');
}

/// Yjs `ContentAny` / `ContentJSON` / `ContentType` (array elements).
final class YRenderAny extends YRenderContent {
  List<dynamic> values;
  YRenderAny(this.values);
  @override
  int get length => values.length;
  @override
  bool get isCountable => true;
  @override
  YRenderAny copy() => YRenderAny(List.of(values));
  @override
  YRenderAny splice(int offset) {
    final right = YRenderAny(values.sublist(offset));
    values = values.sublist(0, offset);
    return right;
  }

  @override
  List<dynamic> getContent() => values;
}

/// Yjs `ContentEmbed` (or an embedded type inside a text).
final class YRenderEmbed extends YRenderContent {
  final Object? embed;
  YRenderEmbed(this.embed);
  @override
  int get length => 1;
  @override
  bool get isCountable => true;
  @override
  YRenderEmbed copy() => this;
  @override
  YRenderContent splice(int offset) =>
      throw UnsupportedError('An embed cannot be split');
  @override
  List<dynamic> getContent() => [embed];
}

/// Yjs `ContentFormat` (a formatting marker of a text).
final class YRenderFormat extends YRenderContent {
  final String key;
  final Object? value;
  YRenderFormat(this.key, this.value);
  @override
  int get length => 1;
  @override
  bool get isCountable => false;
  @override
  YRenderFormat copy() => this;
  @override
  YRenderContent splice(int offset) =>
      throw UnsupportedError('A format marker cannot be split');
  @override
  List<dynamic> getContent() => const [];
}

/// Yjs `ContentDeleted` (garbage-collected content).
final class YRenderDeleted extends YRenderContent {
  int len;
  YRenderDeleted(this.len);
  @override
  int get length => len;
  @override
  bool get isCountable => false;
  @override
  YRenderDeleted copy() => YRenderDeleted(len);
  @override
  YRenderDeleted splice(int offset) {
    final right = YRenderDeleted(len - offset);
    len = offset;
    return right;
  }

  @override
  List<dynamic> getContent() => const [];
}

/// A read-only view of one Yjs `Item` of a type, as seen by a renderer.
class YRenderItem {
  final YId id;
  final int length;
  final bool deleted;
  final YRenderContent content;
  const YRenderItem(this.id, this.length, this.deleted, this.content);

  /// Yjs `item.lastId`.
  YId get lastId => YId(id.client, id.clock + length - 1);
}

/// Listener of [YAbstractRenderer] `change` events: attribution changes that
/// happen after the original change (e.g. a suggestion was accepted).
typedef YRendererChangeListener = void Function(
    YIdSet changes, Object? origin, bool local);

/// Yjs `AttributedContent`.
class YAttributedContent<T> {
  final YRenderContent content;
  final int clock;
  final bool deleted;
  final List<YContentAttribute<T>>? attrs;
  final bool render;
  bool fresh;

  /// [renderBehavior] is the `shouldRender` mode of
  /// [YAbstractRenderer.readContent].
  YAttributedContent(
      this.content, this.clock, this.deleted, this.attrs, int renderBehavior)
      : render = renderBehavior == 0
            ? false
            : (renderBehavior == 1 ? (!deleted || attrs != null) : true),
        fresh = renderBehavior == 3;
}

/// Yjs `AbstractRenderer`: renders content (with attributions).
///
/// Only items claimed via [hasItem] reach the renderer; everything else is
/// rendered by the generic fast path (as-is, deleted content invisible).
abstract class YAbstractRenderer {
  /// Ids of the content this renderer may render non-normally. May
  /// over-approximate; [readContent] stays authoritative.
  YIdSet attributed = YIdSet();

  final List<YRendererChangeListener> _changeListeners = [];

  /// Yjs `renderer.on('change', f)`.
  void onChange(YRendererChangeListener listener) =>
      _changeListeners.add(listener);

  /// Yjs `renderer.off('change', f)`.
  void offChange(YRendererChangeListener listener) =>
      _changeListeners.remove(listener);

  /// Yjs `renderer.emit('change', [changes, origin, local])`.
  void emitChange(YIdSet changes, Object? origin, bool local) {
    for (final listener in List<YRendererChangeListener>.of(_changeListeners)) {
      listener(changes, origin, local);
    }
  }

  /// Yjs `ObservableV2.destroy`: drops all `change` listeners.
  void destroy() => _changeListeners.clear();

  bool hasItem(YRenderItem item) =>
      attributed.intersects(item.id.client, item.id.clock, item.length);

  /// Writes the attributed pieces of [content] into [contents].
  ///
  /// [shouldRender]: 0 - render as retain if undeleted or attributed;
  /// 1 - render only if undeleted or attributed; 2 - render as insert (as a
  /// delete when unattributed and deleted); 3 - fresh content deleted in the
  /// same transaction.
  void readContent(List<YAttributedContent<dynamic>> contents, int client,
      int clock, bool deleted, YRenderContent content, int shouldRender);

  /// Rendered length of [item] (0 if it is not countable).
  int contentLength(YRenderItem item);
}

/// Yjs `rendererContentLength`.
int rendererContentLength(YAbstractRenderer? renderer, YRenderItem item) =>
    renderer != null && renderer.hasItem(item)
        ? renderer.contentLength(item)
        : ((item.deleted || !item.content.isCountable) ? 0 : item.length);

void _pushAttributedPiece(
    List<YAttributedContent<dynamic>> contents,
    YRenderContent c,
    int clock,
    bool deleted,
    bool inRC,
    List<YContentAttribute<dynamic>>? attrs,
    int shouldRender) {
  if (inRC || attrs != null) {
    // Visible: rendered normally (in `renderedContent`) and/or attributed. A
    // restored deletion renders as alive.
    contents.add(YAttributedContent<dynamic>(
        c, clock, deleted && !inRC, attrs, shouldRender));
  } else if (deleted && shouldRender != 0 && shouldRender != 3) {
    contents
        .add(YAttributedContent<dynamic>(c, clock, true, null, shouldRender));
  }
  // else: hidden alive content (or invisible deleted content) - nothing.
}

/// Yjs `AttributionsRenderer`: renders content with the attributions of a
/// [YContentMap] and an optional `renderedContent` set of what renders
/// normally (defaults to the doc's alive content; content in it renders
/// even when deleted - a "restore" - and alive content omitted from it is
/// hidden unless attributed).
class YAttributionsRenderer extends YAbstractRenderer {
  /// The insert and delete attributions merged into one map.
  final YIdMap<dynamic> renderAs;

  /// Custom "content that renders normally" set, or `null` for the default.
  final YIdSet? renderedContent;

  /// `renderedContent ∪ attributed` (only with a custom [renderedContent]).
  final YIdSet? rendered;

  YAttributionsRenderer._(this.renderAs, this.renderedContent, YIdSet attr)
      : rendered = renderedContent == null
            ? null
            : mergeIdSets([renderedContent, attr]) {
    attributed = attr;
  }

  factory YAttributionsRenderer(YContentMap<dynamic> attributions,
      {YIdSet? renderedContent}) {
    final renderAs =
        mergeIdMaps<dynamic>([attributions.inserts, attributions.deletes]);
    return YAttributionsRenderer._(
        renderAs, renderedContent, createIdSetFromIdMap(renderAs));
  }

  @override
  bool hasItem(YRenderItem item) {
    final client = item.id.client;
    final clock = item.id.clock;
    if (attributed.intersects(client, clock, item.length)) return true;
    final rc = renderedContent;
    if (rc == null) return false;
    return item.deleted
        ? rc.intersects(client, clock, item.length)
        : !rc.covers(client, clock, item.length);
  }

  @override
  void readContent(List<YAttributedContent<dynamic>> contents, int client,
      int clock, bool deleted, YRenderContent content, int shouldRender) {
    final total = content.length;
    List<YMaybeIdRange>? outer;
    var inRC = !deleted;
    final rc = renderedContent;
    if (rc != null) {
      outer = rc.slice(client, clock, total);
      if (outer.length == 1) {
        inRC = outer[0].exists;
        outer = null;
      }
    }
    if (outer == null) {
      final slice = renderAs.slice(client, clock, total);
      var rest = slice.length == 1 ? content : content.copy();
      for (var i = 0; i < slice.length; i++) {
        final s = slice[i];
        final c = rest;
        if (i < slice.length - 1) rest = c.splice(s.length);
        _pushAttributedPiece(
            contents, c, s.clock, deleted, inRC, s.attrs, shouldRender);
      }
      return;
    }
    var rest = content.copy();
    for (var oi = 0; oi < outer.length; oi++) {
      final rcSeg = outer[oi];
      final slice = renderAs.slice(client, rcSeg.clock, rcSeg.length);
      for (var ii = 0; ii < slice.length; ii++) {
        final s = slice[ii];
        final last = oi == outer.length - 1 && ii == slice.length - 1;
        final c = rest;
        if (!last) rest = c.splice(s.length);
        _pushAttributedPiece(
            contents, c, s.clock, deleted, rcSeg.exists, s.attrs, shouldRender);
      }
    }
  }

  @override
  int contentLength(YRenderItem item) {
    if (!item.content.isCountable) return 0;
    final client = item.id.client;
    final clock = item.id.clock;
    if (renderedContent == null) {
      return item.deleted
          ? renderAs.coveredLength(client, clock, item.length)
          : item.length;
    }
    return rendered!.coveredLength(client, clock, item.length);
  }
}

/// Yjs `createAttributionsRenderer`.
YAttributionsRenderer createAttributionsRenderer(
        YContentMap<dynamic> attributions,
        {YIdSet? renderedContent}) =>
    YAttributionsRenderer(attributions, renderedContent: renderedContent);

/// Yjs `createAttributionFromAttributionItems`: the JSON attribution of a
/// piece (`{ insert: [...] }` / `{ delete: [...] }` plus extra attributes
/// whose name does not start with `_`).
Map<String, dynamic>? createAttributionFromAttributionItems(
    List<YContentAttribute<dynamic>>? attrs, bool deleted) {
  if (attrs == null) return null;
  final attribution = <String, dynamic>{};
  if (deleted) {
    attribution['delete'] = <dynamic>[];
  } else {
    attribution['insert'] = <dynamic>[];
  }
  for (final attr in attrs) {
    switch (attr.name) {
      case 'insert':
      case 'delete':
        (attribution[attr.name] as List<dynamic>?)?.add(attr.val);
      default:
        if (!attr.name.startsWith('_')) attribution[attr.name] = attr.val;
    }
  }
  return attribution;
}

bool _deepEquals(Object? a, Object? b) {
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

Object? _deepCopy(Object? value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final e in value.entries) e.key as String: _deepCopy(e.value)
    };
  }
  if (value is List) return [for (final v in value) _deepCopy(v)];
  return value;
}

Map<String, dynamic>? _normalizeAttrs(Map<String, dynamic>? attrs) =>
    attrs == null || attrs.isEmpty ? null : attrs;

/// lib0 delta `mergeAttrs`: an empty map counts as "no attributes". `null`
/// values (removals in change deltas) are kept.
Map<String, dynamic>? _mergeAttrs(
    Map<String, dynamic>? a, Map<String, dynamic>? b) {
  final na = _normalizeAttrs(a);
  final nb = _normalizeAttrs(b);
  if (na == null) {
    return nb == null ? null : _deepCopy(nb) as Map<String, dynamic>;
  }
  if (nb == null) return _deepCopy(na) as Map<String, dynamic>;
  return _deepCopy({...na, ...nb}) as Map<String, dynamic>;
}

/// Removes `null` leaves (and maps left empty by that) from [value].
Map<String, dynamic>? _pruneNulls(Map<String, dynamic>? value) {
  if (value == null) return null;
  final result = <String, dynamic>{};
  for (final e in value.entries) {
    final v = e.value;
    if (v == null) continue;
    if (v is Map) {
      final pruned = _pruneNulls(Map<String, dynamic>.from(v));
      if (pruned != null) result[e.key] = pruned;
    } else {
      result[e.key] = _deepCopy(v);
    }
  }
  return result.isEmpty ? null : result;
}

/// Deep-merges [patch] into [target]: `null` leaves remove keys, nested maps
/// merge, everything else replaces. Maps left empty are dropped.
Map<String, dynamic>? _patchMap(
    Map<String, dynamic>? target, Map<String, dynamic> patch) {
  final result = <String, dynamic>{...?target};
  for (final e in patch.entries) {
    final v = e.value;
    if (v == null) {
      result.remove(e.key);
    } else if (v is Map && result[e.key] is Map) {
      final merged = _patchMap(Map<String, dynamic>.from(result[e.key] as Map),
          Map<String, dynamic>.from(v));
      if (merged == null) {
        result.remove(e.key);
      } else {
        result[e.key] = merged;
      }
    } else if (v is Map) {
      final pruned = _pruneNulls(Map<String, dynamic>.from(v));
      if (pruned == null) {
        result.remove(e.key);
      } else {
        result[e.key] = pruned;
      }
    } else {
      result[e.key] = _deepCopy(v);
    }
  }
  return result.isEmpty ? null : result;
}

/// The patch that turns [a] into [b] under [_patchMap] semantics.
Map<String, dynamic> _diffMaps(
    Map<String, dynamic>? a, Map<String, dynamic> b) {
  final patch = <String, dynamic>{};
  for (final key in {...?a?.keys, ...b.keys}) {
    final av = a?[key];
    final hasB = b.containsKey(key);
    if (!hasB) {
      patch[key] = null;
    } else if (!_deepEquals(av, b[key])) {
      final bv = b[key];
      patch[key] = (av is Map && bv is Map)
          ? _diffMaps(
              Map<String, dynamic>.from(av), Map<String, dynamic>.from(bv))
          : _deepCopy(bv);
    }
  }
  return patch;
}

class _Keep {
  const _Keep();
}

/// Sentinel of [YDeltaBuilder.retain]: keep the ambient attribution.
const Object _keep = _Keep();

int _opLength(Map<String, dynamic> op) {
  if (op['_embed'] == true) return 1;
  final ins = op['insert'];
  if (ins is String) return ins.length;
  if (ins is List) return ins.length;
  final retain = op['retain'];
  if (retain is int) return retain;
  final del = op['delete'];
  if (del is int) return del;
  return 1;
}

Map<String, dynamic> _sliceInsertOp(
    Map<String, dynamic> op, int start, int end) {
  final ins = op['insert'];
  final copy = Map<String, dynamic>.of(op);
  if (op['_embed'] != true) {
    if (ins is String) copy['insert'] = ins.substring(start, end);
    if (ins is List) copy['insert'] = ins.sublist(start, end);
  }
  return copy;
}

/// Minimal port of the lib0 delta builder used by `YType.toDelta`: ops with
/// equal formats and attribution are merged; `useFormats` /
/// `useAttribution` set the ambient formats / attribution of following ops.
///
/// Ops are Quill-like maps: `{insert, attributes?, attribution?}`,
/// `{retain, attributes?, attribution?}` and `{delete}`. In change deltas a
/// `null` format value removes the format, and a retain's `attribution` is
/// tri-state: absent (unchanged), `null` (cleared) or a map whose `null`
/// leaves remove the corresponding attribution keys.
class YDeltaBuilder {
  final List<Map<String, dynamic>> _ops = [];
  Map<String, dynamic>? usedFormats;
  Map<String, dynamic>? usedAttribution;

  YDeltaBuilder();

  /// A builder holding the ops of [ops] (a `done()` / `toJson()` result).
  factory YDeltaBuilder.fromJson(Iterable<Map<String, dynamic>> ops) {
    final d = YDeltaBuilder();
    for (final op in ops) {
      d._push(_deepCopy(op) as Map<String, dynamic>);
    }
    return d;
  }

  YDeltaBuilder useFormats(Map<String, dynamic>? formats) {
    usedFormats = formats;
    return this;
  }

  YDeltaBuilder useAttribution(Map<String, dynamic>? attribution) {
    usedAttribution = attribution;
    return this;
  }

  static bool _sameMeta(Map<String, dynamic> a, Map<String, dynamic> b) =>
      a['_embed'] != true &&
      b['_embed'] != true &&
      _deepEquals(a['attributes'], b['attributes']) &&
      a.containsKey('attribution') == b.containsKey('attribution') &&
      _deepEquals(a['attribution'], b['attribution']);

  /// Appends [op], merging it into the previous op when compatible.
  void _push(Map<String, dynamic> op) {
    final last = _ops.isEmpty ? null : _ops.last;
    if (last != null) {
      if (op.containsKey('delete') && last.containsKey('delete')) {
        last['delete'] = (last['delete'] as int) + (op['delete'] as int);
        return;
      }
      if (op.containsKey('retain') &&
          last.containsKey('retain') &&
          _sameMeta(last, op)) {
        last['retain'] = (last['retain'] as int) + (op['retain'] as int);
        return;
      }
      if (op.containsKey('insert') &&
          last.containsKey('insert') &&
          _sameMeta(last, op)) {
        final prev = last['insert'];
        final ins = op['insert'];
        if (prev is String && ins is String) {
          last['insert'] = prev + ins;
          return;
        }
        if (prev is List && ins is List) {
          last['insert'] = [...prev, ...ins];
          return;
        }
      }
    }
    _ops.add(op);
  }

  Map<String, dynamic> _op(String kind, Object? value,
          Map<String, dynamic>? formats, Map<String, dynamic>? attribution,
          {bool attributionPresent = false}) =>
      {
        kind: value,
        if (formats != null) 'attributes': formats,
        if (attribution != null || attributionPresent)
          'attribution': attribution,
      };

  /// Inserts a string or a list of elements. Adjacent compatible inserts
  /// merge.
  YDeltaBuilder insert(Object content,
      [Map<String, dynamic>? formats, Map<String, dynamic>? attribution]) {
    final f = _mergeAttrs(usedFormats, formats);
    final a = _mergeAttrs(usedAttribution, attribution);
    if (content is String && content.isEmpty) return this;
    if (content is List && content.isEmpty) return this;
    _push(_op('insert', content is List ? List.of(content) : content, f, a));
    return this;
  }

  /// Inserts a single embed as its own (never merged) op, matching the
  /// Quill-style text deltas of the Dart port (`{insert: embed}`).
  YDeltaBuilder insertEmbed(Object? embed,
      [Map<String, dynamic>? formats, Map<String, dynamic>? attribution]) {
    _ops.add(_op('insert', embed, _mergeAttrs(usedFormats, formats),
        _mergeAttrs(usedAttribution, attribution))
      ..['_embed'] = true);
    return this;
  }

  /// Retains [length] units. [formats] (merged over the ambient formats) may
  /// hold `null` values (removals). [attribution]: omitted - the ambient
  /// attribution; `null` - clear the attribution; a map - merged over the
  /// ambient attribution (`null` leaves remove keys).
  YDeltaBuilder retain(int length,
      [Map<String, dynamic>? formats, Object? attribution = _keep]) {
    if (length <= 0) return this;
    final f = _mergeAttrs(usedFormats, formats);
    final Map<String, dynamic>? a;
    var present = false;
    if (identical(attribution, _keep)) {
      a = _mergeAttrs(usedAttribution, null);
    } else if (attribution == null) {
      a = null;
      present = true;
    } else {
      a = _mergeAttrs(usedAttribution, attribution as Map<String, dynamic>);
    }
    _push(_op('retain', length, f, a, attributionPresent: present));
    return this;
  }

  YDeltaBuilder delete(int length) {
    if (length <= 0) return this;
    _push({'delete': length});
    return this;
  }

  /// lib0 `modify(change, format?)`: a change of the nested type at the
  /// current position (length 1), e.g. a deep type delta change.
  YDeltaBuilder modify(Object change, [Map<String, dynamic>? formats]) {
    _ops.add({
      'modify': change,
      if (formats != null && formats.isNotEmpty) 'attributes': formats,
    });
    return this;
  }

  /// The ops as JSON (Yjs `delta.toJSON()`); trailing plain retains are
  /// dropped (they change nothing).
  List<Map<String, dynamic>> toJson() {
    var end = _ops.length;
    while (end > 0) {
      final op = _ops[end - 1];
      if (op.containsKey('retain') &&
          !op.containsKey('attributes') &&
          !op.containsKey('attribution')) {
        end--;
      } else {
        break;
      }
    }
    return [
      for (final op in _ops.take(end))
        {
          for (final e in op.entries)
            if (e.key != '_embed') e.key: _deepCopy(e.value)
        }
    ];
  }

  /// lib0 `delta.done()`: the finished ops.
  List<Map<String, dynamic>> done() => toJson();

  /// Whether the delta changes nothing.
  bool get isEmpty => toJson().isEmpty;

  bool equals(YDeltaBuilder other) => _deepEquals(toJson(), other.toJson());

  /// A deep copy of this delta.
  YDeltaBuilder clone() {
    final d = YDeltaBuilder();
    for (final op in _ops) {
      d._ops.add(_deepCopy(op) as Map<String, dynamic>);
    }
    return d;
  }

  /// lib0 `delta.apply(change)`: applies the change [change] (ops or a
  /// builder) to this state delta (a delta of inserts) in place.
  void apply(Object change) {
    final ops = change is YDeltaBuilder
        ? change._ops
        : (change as List).cast<Map<String, dynamic>>();
    final source = List<Map<String, dynamic>>.of(_ops);
    _ops.clear();
    var si = 0; // index in source
    var offset = 0; // offset inside source[si]

    // Takes up to [n] units from the state, calling [f] for every piece.
    void take(int n, void Function(Map<String, dynamic> piece)? f) {
      while (n > 0 && si < source.length) {
        final op = source[si];
        final len = _opLength(op);
        final avail = len - offset;
        final step = avail < n ? avail : n;
        final piece = (offset == 0 && step == len)
            ? op
            : _sliceInsertOp(op, offset, offset + step);
        f?.call(piece);
        n -= step;
        offset += step;
        if (offset >= len) {
          si++;
          offset = 0;
        }
      }
    }

    for (final op in ops) {
      if (op.containsKey('insert')) {
        final copy = Map<String, dynamic>.of(op);
        // format values are atomic: only drop `null` (removal) entries
        final rawFormats = (op['attributes'] as Map?)?.cast<String, dynamic>();
        final formatEntries = <String, dynamic>{
          for (final e
              in rawFormats?.entries ?? const <MapEntry<String, dynamic>>[])
            if (e.value != null) e.key: _deepCopy(e.value)
        };
        final attrs = formatEntries.isEmpty ? null : formatEntries;
        final attribution =
            _pruneNulls((op['attribution'] as Map?)?.cast<String, dynamic>());
        copy.remove('attributes');
        copy.remove('attribution');
        if (attrs != null) copy['attributes'] = attrs;
        if (attribution != null) copy['attribution'] = attribution;
        copy['insert'] = _deepCopy(op['insert']);
        _push(copy);
      } else if (op.containsKey('retain')) {
        final formats = (op['attributes'] as Map?)?.cast<String, dynamic>();
        final hasAttribution = op.containsKey('attribution');
        final attribution =
            (op['attribution'] as Map?)?.cast<String, dynamic>();
        take(op['retain'] as int, (piece) {
          final p = Map<String, dynamic>.of(piece);
          if (formats != null) {
            final f = <String, dynamic>{
              ...?(p['attributes'] as Map?)?.cast<String, dynamic>()
            };
            for (final e in formats.entries) {
              if (e.value == null) {
                f.remove(e.key);
              } else {
                f[e.key] = _deepCopy(e.value);
              }
            }
            if (f.isEmpty) {
              p.remove('attributes');
            } else {
              p['attributes'] = f;
            }
          }
          if (hasAttribution) {
            final patched = attribution == null
                ? null
                : _patchMap((p['attribution'] as Map?)?.cast<String, dynamic>(),
                    attribution);
            if (patched == null) {
              p.remove('attribution');
            } else {
              p['attribution'] = patched;
            }
          }
          _push(p);
        });
      } else if (op.containsKey('delete')) {
        take(op['delete'] as int, null);
      }
    }
    take(1 << 62, _push);
  }

  /// lib0 `delta.diff(a, b)`: a change delta transforming the state [a]
  /// into the state [b] (both deltas of inserts).
  static YDeltaBuilder diff(Object a, Object b) {
    List<Map<String, dynamic>> units(Object d) {
      final ops = d is YDeltaBuilder
          ? d._ops
          : (d as List).cast<Map<String, dynamic>>();
      final result = <Map<String, dynamic>>[];
      for (final op in ops) {
        final len = _opLength(op);
        for (var i = 0; i < len; i++) {
          result.add(_sliceInsertOp(op, i, i + 1));
        }
      }
      return result;
    }

    bool sameContent(Map<String, dynamic> x, Map<String, dynamic> y) =>
        (x['_embed'] == true) == (y['_embed'] == true) &&
        _deepEquals(x['insert'], y['insert']);

    final ua = units(a);
    final ub = units(b);
    var prefix = 0;
    while (prefix < ua.length &&
        prefix < ub.length &&
        sameContent(ua[prefix], ub[prefix])) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < ua.length - prefix &&
        suffix < ub.length - prefix &&
        sameContent(ua[ua.length - 1 - suffix], ub[ub.length - 1 - suffix])) {
      suffix++;
    }
    final d = YDeltaBuilder();
    void retainUnit(Map<String, dynamic> x, Map<String, dynamic> y) {
      final fx = (x['attributes'] as Map?)?.cast<String, dynamic>();
      final fy = (y['attributes'] as Map?)?.cast<String, dynamic>();
      // format values are atomic: a changed value is replaced as a whole
      final formatPatch = <String, dynamic>{
        for (final key in {...?fx?.keys, ...?fy?.keys})
          if (!_deepEquals(fx?[key], fy?[key])) key: _deepCopy(fy?[key])
      };
      final ax = (x['attribution'] as Map?)?.cast<String, dynamic>();
      final ay = (y['attribution'] as Map?)?.cast<String, dynamic>();
      final Object? attributionPatch =
          _deepEquals(ax, ay) ? _keep : (ay == null ? null : _diffMaps(ax, ay));
      d.retain(1, formatPatch.isEmpty ? null : formatPatch, attributionPatch);
    }

    void insertUnit(Map<String, dynamic> y) {
      final f = (y['attributes'] as Map?)?.cast<String, dynamic>();
      final at = (y['attribution'] as Map?)?.cast<String, dynamic>();
      if (y['_embed'] == true) {
        d.insertEmbed(y['insert'], f, at);
      } else {
        d.insert(y['insert'] as Object, f, at);
      }
    }

    for (var i = 0; i < prefix; i++) {
      retainUnit(ua[i], ub[i]);
    }
    d.delete(ua.length - prefix - suffix);
    for (var i = prefix; i < ub.length - suffix; i++) {
      insertUnit(ub[i]);
    }
    for (var i = 0; i < suffix; i++) {
      retainUnit(ua[ua.length - suffix + i], ub[ub.length - suffix + i]);
    }
    return d;
  }
}

/// Marker of an absent key (JS `undefined`) for [_equalFormats].
const Object _undefined = _Keep();

/// Yjs `equalFormats`.
bool _equalFormats(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (identical(a, _undefined) || identical(b, _undefined)) return false;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
    }
    return true;
  }
  if (a is List || b is List) return false;
  return a == b;
}

/// JS truthiness of an attribution timestamp (`if (attributedAt)`).
bool _truthy(Object? v) =>
    v != null && v != false && v != 0 && v != '' && !(v is double && v.isNaN);

/// Port of the children rendering of Yjs `YType.toDelta`: walks [items]
/// (the type's item list in document order), feeding claimed items through
/// [renderer] and running the format / format-attribution state machine.
///
/// Full-state render when [itemsToRender] is `null`; otherwise a change
/// render of the ids in [itemsToRender] (Yjs event / renderer-change
/// renders): `retainInserts` retains rendered inserts (attribution heal
/// renders), `retainDeletes` retains rendered+attributed deletes, and
/// [insertedItems] marks content inserted by the rendered change (content
/// both inserted and deleted renders as a *fresh* insert).
///
/// With [textEmbeds], [YRenderEmbed] content is emitted with
/// [YDeltaBuilder.insertEmbed] (text deltas); otherwise element content is
/// inserted as lists (array deltas).
///
/// Deviation from Yjs: non-string content retains / deletes its full length
/// (Yjs uses `1` per piece, its list items being single elements), and
/// nested types are never rendered deeply (no `modify` ops).
YDeltaBuilder renderChildrenDelta(
    Iterable<YRenderItem> items, YAbstractRenderer? renderer,
    {bool textEmbeds = false,
    YDeltaBuilder? into,
    YIdSet? itemsToRender,
    bool retainInserts = false,
    bool retainDeletes = false,
    YIdSet? insertedItems}) {
  final d = into ?? YDeltaBuilder();
  var currentFormats = <String, dynamic>{}; // all current formats (inserts)
  var usingCurrentFormats = false;
  var changedFormats = <String, dynamic>{}; // changed formats (retains)
  var usingChangedFormats = false;
  // previously known unattributed formatting
  final previousUnattributedFormats = <String, dynamic>{};
  // the value before the change (the consuming cache state)
  final previousFormats = <String, dynamic>{};
  // per-key provenance of `currentFormats` (pending attributed range?)
  final currentFormatsAttributed = <String, bool>{};
  Map<String, dynamic>? clearedOwnAttribution() => d.usedAttribution == null
      ? null
      : {'insert': null, 'insertAt': null, 'delete': null, 'deleteAt': null};
  Set<String>? renderedFormatKeys;
  final cs = <YAttributedContent<dynamic>>[];

  void insertContent(YRenderContent content,
      [Map<String, dynamic>? attribution]) {
    switch (content) {
      case YRenderString(:final str):
        d.insert(str, null, attribution);
      case YRenderEmbed(:final embed) when textEmbeds:
        d.insertEmbed(embed, null, attribution);
      default:
        d.insert(content.getContent(), null, attribution);
    }
  }

  void processContent(YAttributedContent<dynamic> c) {
    // render (attributed) content even if it was deleted
    final renderContent = c.render && (!c.deleted || c.attrs != null);
    // content that was just deleted
    final renderDelete = c.render && c.deleted;
    // existing content that should be retained, only adding changed formats
    final retainContent = !c.render && (!c.deleted || c.attrs != null);
    final content = c.content;
    final attribution = (renderContent || content is YRenderFormat)
        ? createAttributionFromAttributionItems(c.attrs, c.deleted)
        : null;
    switch (content) {
      case YRenderDeleted():
        // fresh (mode 3) content renders as nothing here
        if (renderDelete && !c.fresh) d.delete(content.length);
      case YRenderString():
        if (renderContent) {
          if (c.deleted ? (retainDeletes && !c.fresh) : retainInserts) {
            // a retain expresses the format *diff* against existing content
            d.useFormats(changedFormats);
            usingChangedFormats = true;
            d.retain(
                content.length, null, attribution ?? clearedOwnAttribution());
          } else {
            d.useFormats(currentFormats);
            usingCurrentFormats = true;
            d.insert(content.str, null, attribution);
          }
        } else if (renderDelete) {
          d.delete(content.length);
        } else if (retainContent) {
          d.useFormats(changedFormats);
          usingChangedFormats = true;
          d.retain(content.length);
        }
      case YRenderFormat(:final key, :final value):
        final currFormatVal = currentFormats[key];
        if (attribution != null &&
            (c.deleted || !previousUnattributedFormats.containsKey(key))) {
          previousUnattributedFormats[key] = c.deleted ? value : currFormatVal;
        }
        // # Update Formats
        if (renderContent || renderDelete) {
          // create fresh references
          if (usingCurrentFormats) {
            currentFormats = Map.of(currentFormats);
            usingCurrentFormats = false;
          }
          if (usingChangedFormats) {
            usingChangedFormats = false;
            changedFormats = Map.of(changedFormats);
          }
        }
        if (renderContent || renderDelete) {
          if (itemsToRender != null && renderer != null) {
            (renderedFormatKeys ??= <String>{}).add(key);
          }
          if (c.deleted) {
            if (itemsToRender != null && !retainInserts) {
              previousFormats[key] = value;
            }
          } else {
            if (retainInserts) previousFormats[key] = value;
            if (value == null) {
              currentFormats.remove(key);
            } else {
              currentFormats[key] = value;
            }
            currentFormatsAttributed[key] = false;
          }
          // the retain diff for following spans: cache -> new state
          if (_equalFormats(currentFormats[key], previousFormats[key])) {
            changedFormats.remove(key);
          } else {
            changedFormats[key] = currentFormats[key];
          }
        } else if (retainContent && !c.deleted) {
          if (usingCurrentFormats) {
            currentFormats = Map.of(currentFormats);
            usingCurrentFormats = false;
          }
          if (usingChangedFormats && changedFormats.containsKey(key)) {
            usingChangedFormats = false;
            changedFormats = Map.of(changedFormats);
          }
          if (value == null) {
            currentFormats.remove(key);
          } else {
            currentFormats[key] = value;
          }
          currentFormatsAttributed[key] = false;
          changedFormats.remove(key);
          previousFormats[key] = value;
        }
        // # Update Attributions
        final isDeletedFormatClear = attribution == null &&
            renderer != null &&
            renderDelete &&
            c.deleted &&
            itemsToRender != null &&
            (currFormatVal == null || currentFormatsAttributed[key] != true) &&
            !_equalFormats(value, currFormatVal) &&
            !previousUnattributedFormats.containsKey(key);
        final isAcceptedFormatClear = attribution == null &&
            renderer != null &&
            renderContent &&
            !c.deleted &&
            itemsToRender != null &&
            retainInserts &&
            !previousUnattributedFormats.containsKey(key);
        if (attribution != null ||
            isDeletedFormatClear ||
            isAcceptedFormatClear ||
            previousUnattributedFormats.containsKey(key)) {
          final formattingAttribution = <String, dynamic>{
            ...?d.usedAttribution
          };
          final changedAttributedFormats = <String, dynamic>{
            ...?(formattingAttribution['format'] as Map?)
                ?.cast<String, dynamic>()
          };
          formattingAttribution['format'] = changedAttributedFormats;
          final sameAsPreviousAttributions = _equalFormats(
              previousUnattributedFormats.containsKey(key)
                  ? previousUnattributedFormats[key]
                  : _undefined,
              currentFormats[key]);
          final isRangeEndClear = attribution == null &&
              sameAsPreviousAttributions &&
              renderContent &&
              !c.deleted &&
              itemsToRender != null &&
              renderer != null &&
              previousUnattributedFormats.containsKey(key) &&
              changedAttributedFormats.keys.every((k) => k == key);
          if (isDeletedFormatClear ||
              (isAcceptedFormatClear &&
                  changedAttributedFormats[key] == null)) {
            changedAttributedFormats[key] = null;
            previousUnattributedFormats.remove(key);
          } else if (isAcceptedFormatClear) {
            // accepted marker inside a still-attributed range: keep the
            // ambient attribution
          } else if (attribution == null && !sameAsPreviousAttributions) {
            // skip
          } else if (attribution == null || sameAsPreviousAttributions) {
            // an unattributed format was found or an attributed format was
            // found that resets to the previous status
            if (isRangeEndClear ||
                (attribution != null &&
                    itemsToRender != null &&
                    (renderContent ||
                        renderDelete ||
                        c.fresh ||
                        renderedFormatKeys?.contains(key) == true))) {
              changedAttributedFormats[key] = null;
            } else {
              changedAttributedFormats.remove(key);
              if (itemsToRender != null &&
                  changedAttributedFormats.isNotEmpty &&
                  changedAttributedFormats.values.every((v) => v == null)) {
                changedAttributedFormats[key] = null;
              }
            }
            previousUnattributedFormats.remove(key);
          } else {
            // an attributed marker opens pending governance for the key
            if (!c.deleted) currentFormatsAttributed[key] = true;
            final by = <dynamic>[...?(changedAttributedFormats[key] as List?)];
            changedAttributedFormats[key] = by;
            by.addAll(((c.deleted
                    ? attribution['delete']
                    : attribution['insert']) as List?) ??
                const []);
            final attributedAt =
                c.deleted ? attribution['deleteAt'] : attribution['insertAt'];
            if (_truthy(attributedAt)) {
              formattingAttribution['formatAt'] = attributedAt;
            }
          }
          if (changedAttributedFormats.isEmpty) {
            d.useAttribution(null);
          } else if (attribution != null ||
              isDeletedFormatClear ||
              isAcceptedFormatClear ||
              isRangeEndClear ||
              (itemsToRender != null &&
                  changedAttributedFormats.values.every((v) => v == null))) {
            final attributedAt = c.deleted
                ? (attribution?['deleteAt'])
                : (attribution?['insertAt']);
            if (attributedAt != null) {
              formattingAttribution['formatAt'] = attributedAt;
            }
            d.useAttribution(formattingAttribution);
          }
        }
      default:
        // embeds, list elements, nested types
        if (renderContent) {
          if (c.deleted ? (retainDeletes && !c.fresh) : retainInserts) {
            d.useFormats(changedFormats);
            usingChangedFormats = true;
            d.retain(
                content.length, null, attribution ?? clearedOwnAttribution());
          } else {
            d.useFormats(currentFormats);
            usingCurrentFormats = true;
            insertContent(content, attribution);
          }
        } else if (renderDelete) {
          d.delete(content.length);
        } else if (retainContent) {
          d.useFormats(changedFormats);
          usingChangedFormats = true;
          d.retain(content.length);
        }
    }
  }

  for (final item in items) {
    final content = item.content;
    final client = item.id.client;
    final clock = item.id.clock;
    if (renderer == null || !renderer.hasItem(item)) {
      // generic fast path: content the renderer doesn't claim renders as-is
      if (content is YRenderFormat) {
        // format markers always flow through the shared state machine
        processContent(YAttributedContent<dynamic>(
            content,
            clock,
            item.deleted,
            null,
            itemsToRender == null
                ? 1
                : (itemsToRender.has(client, clock) ? 2 : 0)));
      } else if (item.deleted) {
        // plain deleted content is invisible; in a change render, the
        // ranges deleted by this change emit `delete` ops
        if (itemsToRender != null &&
            itemsToRender.intersects(client, clock, item.length)) {
          for (final idrange
              in itemsToRender.slice(client, clock, item.length)) {
            if (idrange.exists) d.delete(idrange.length);
          }
        }
      } else if (itemsToRender == null) {
        if (retainInserts) {
          // attribution-overlay render: existing content is retained,
          // clearing any formerly cached own-attribution
          d.useFormats(changedFormats);
          usingChangedFormats = true;
          d.retain(content.length, null, clearedOwnAttribution());
        } else {
          // full render: a plain insert of the whole item
          d.useFormats(currentFormats);
          usingCurrentFormats = true;
          insertContent(content);
        }
      } else {
        // change render on alive plain content: inserted ranges become
        // inserts, everything else retains
        final rslice = itemsToRender.slice(client, clock, item.length);
        var itemContent = rslice.length > 1 ? content.copy() : content;
        for (var ir = 0; ir < rslice.length; ir++) {
          final idrange = rslice[ir];
          final c = itemContent;
          if (ir != rslice.length - 1) {
            itemContent = itemContent.splice(idrange.length);
          }
          if (!idrange.exists) {
            d.useFormats(changedFormats);
            usingChangedFormats = true;
            d.retain(idrange.length);
          } else if (retainInserts) {
            d.useFormats(changedFormats);
            usingChangedFormats = true;
            d.retain(idrange.length, null, clearedOwnAttribution());
          } else {
            d.useFormats(currentFormats);
            usingCurrentFormats = true;
            insertContent(c);
          }
        }
      }
    } else {
      cs.clear();
      if (itemsToRender != null) {
        final rslice = itemsToRender.slice(client, clock, item.length);
        // fresh content deleted by the very change being rendered gets
        // mode 3 (decided per id range)
        final checkFresh =
            item.deleted && insertedItems != null && content is! YRenderFormat;
        final freshFormat = item.deleted &&
            insertedItems != null &&
            content is YRenderFormat &&
            insertedItems.hasId(item.id);
        var itemContent = rslice.length > 1 ? content.copy() : content;
        for (var ir = 0; ir < rslice.length; ir++) {
          final idrange = rslice[ir];
          var c = itemContent;
          if (ir != rslice.length - 1) {
            itemContent = itemContent.splice(idrange.length);
          }
          if (!idrange.exists || !checkFresh) {
            renderer.readContent(cs, client, idrange.clock, item.deleted, c,
                idrange.exists ? (freshFormat ? 0 : 2) : 0);
          } else {
            final fslice =
                insertedItems.slice(client, idrange.clock, idrange.length);
            var subContent = fslice.length > 1 ? c.copy() : c;
            for (var fi = 0; fi < fslice.length; fi++) {
              final frange = fslice[fi];
              c = subContent;
              if (fi != fslice.length - 1) {
                subContent = subContent.splice(frange.length);
              }
              renderer.readContent(cs, client, frange.clock, item.deleted, c,
                  frange.exists ? 3 : 2);
            }
          }
        }
        if (freshFormat) {
          for (final c in cs) {
            c.fresh = true;
          }
        }
      } else {
        renderer.readContent(cs, client, clock, item.deleted, content, 1);
      }
      for (final c in cs) {
        processContent(c);
      }
    }
  }
  return d;
}

/// Port of Yjs `typeMapGetDelta`: the attributes of a map type as
/// `{key: {type: 'insert', value, attribution?}}` (and, in change renders,
/// `{type: 'delete'}` for hard-deleted keys).
///
/// [entries] maps every key to the item currently holding it (the last
/// written item, possibly deleted). With [keys] only those keys render;
/// [itemsToRender] makes this a change render.
Map<String, Map<String, dynamic>> renderMapDelta(
    Iterable<MapEntry<String, YRenderItem>> entries,
    YAbstractRenderer? renderer,
    {YIdSet? itemsToRender,
    Set<String>? keys}) {
  final result = <String, Map<String, dynamic>>{};
  void setAttr(String key, Object? value, Map<String, dynamic>? attribution) {
    result[key] = {
      'type': 'insert',
      'value': value,
      if (attribution != null) 'attribution': attribution,
    };
  }

  for (final entry in entries) {
    if (keys != null && !keys.contains(entry.key)) continue;
    final item = entry.value;
    bool deleted;
    List<YContentAttribute<dynamic>>? attrs;
    YRenderContent content;
    if (renderer == null || !renderer.hasItem(item)) {
      deleted = item.deleted;
      attrs = null;
      content = item.content;
    } else {
      final cs = <YAttributedContent<dynamic>>[];
      renderer.readContent(
          cs, item.id.client, item.id.clock, item.deleted, item.content, 1);
      // the renderer surfaces nothing for this attribute
      if (cs.isEmpty) continue;
      final piece = cs.last;
      deleted = piece.deleted;
      attrs = piece.attrs;
      content = piece.content;
    }
    final attribution = createAttributionFromAttributionItems(attrs, deleted);
    final values = content.getContent();
    final c = values.isEmpty ? null : values.last;
    if (deleted) {
      if (attribution != null) {
        // a deleted attribute surfaced under attribution is still
        // observable in the rendered state
        if (itemsToRender == null || itemsToRender.hasId(item.lastId)) {
          setAttr(entry.key, c, attribution);
        }
      } else if (itemsToRender != null && itemsToRender.hasId(item.lastId)) {
        // hard-deleted attribute within a change render
        result[entry.key] = {'type': 'delete'};
      }
    } else {
      setAttr(entry.key, c, attribution);
    }
  }
  return result;
}

/// Applies a map change (see [renderMapDelta]) to a map state in place.
void applyMapDelta(Map<String, Map<String, dynamic>> state,
    Map<String, Map<String, dynamic>> change) {
  for (final e in change.entries) {
    if (e.value['type'] == 'delete') {
      state.remove(e.key);
    } else {
      state[e.key] = _deepCopy(e.value) as Map<String, dynamic>;
    }
  }
}

/// The map change turning the map state [a] into [b].
Map<String, Map<String, dynamic>> diffMapDeltas(
    Map<String, Map<String, dynamic>> a, Map<String, Map<String, dynamic>> b) {
  final change = <String, Map<String, dynamic>>{};
  for (final key in a.keys) {
    if (!b.containsKey(key)) change[key] = {'type': 'delete'};
  }
  for (final e in b.entries) {
    if (!_deepEquals(a[e.key], e.value)) {
      change[e.key] = _deepCopy(e.value) as Map<String, dynamic>;
    }
  }
  return change;
}

/// Deep equality of rendered deltas (Yjs `t.compare` / `delta.equals`).
bool deltaEquals(Object? a, Object? b) => _deepEquals(
    a is YDeltaBuilder ? a.done() : a, b is YDeltaBuilder ? b.done() : b);
