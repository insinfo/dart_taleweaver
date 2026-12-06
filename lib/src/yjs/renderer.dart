/// Port of the Yjs v14 renderer API (`referencias/yjs-main/src/utils/
/// Renderer.js` and `renderer-helpers.js`): [YAbstractRenderer],
/// [YAttributionsRenderer] and the full-state attributed rendering of
/// `YType.toDelta({ renderer })` (see [renderChildrenDelta] and
/// [renderMapDelta]).
///
/// Only full-state renders are supported (Yjs `toDelta({ renderer })`
/// without `itemsToRender` / `retainInserts` / `retainDeletes`, i.e. no
/// event/change renders and no `useRenderer` delta cache). The
/// `DiffRenderer` / `SnapshotRenderer` suggestion workflows are not ported.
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
}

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

/// lib0 delta `mergeAttrs`: an empty map counts as "no attributes".
Map<String, dynamic>? _mergeAttrs(
    Map<String, dynamic>? a, Map<String, dynamic>? b) {
  final na = _normalizeAttrs(a);
  final nb = _normalizeAttrs(b);
  if (na == null)
    return nb == null ? null : _deepCopy(nb) as Map<String, dynamic>;
  if (nb == null) return _deepCopy(na) as Map<String, dynamic>;
  return _deepCopy({...na, ...nb}) as Map<String, dynamic>;
}

/// Minimal port of the lib0 delta builder used by `YType.toDelta`: ops with
/// equal formats and attribution are merged; `useFormats` /
/// `useAttribution` set the ambient formats / attribution of following ops.
///
/// Ops are Quill-like maps: `{insert, attributes?, attribution?}`,
/// `{retain, attributes?, attribution?}` and `{delete}`.
class YDeltaBuilder {
  final List<Map<String, dynamic>> _ops = [];
  Map<String, dynamic>? usedFormats;
  Map<String, dynamic>? usedAttribution;

  YDeltaBuilder useFormats(Map<String, dynamic>? formats) {
    usedFormats = formats;
    return this;
  }

  YDeltaBuilder useAttribution(Map<String, dynamic>? attribution) {
    usedAttribution = attribution;
    return this;
  }

  bool _sameMeta(Map<String, dynamic> op, Map<String, dynamic>? formats,
          Map<String, dynamic>? attribution) =>
      _deepEquals(op['attributes'], formats) &&
      _deepEquals(op['attribution'], attribution);

  Map<String, dynamic> _op(String kind, Object? value,
          Map<String, dynamic>? formats, Map<String, dynamic>? attribution) =>
      {
        kind: value,
        if (formats != null) 'attributes': formats,
        if (attribution != null) 'attribution': attribution,
      };

  /// Inserts a string or a list of elements. Adjacent compatible inserts
  /// merge.
  YDeltaBuilder insert(Object content,
      [Map<String, dynamic>? formats, Map<String, dynamic>? attribution]) {
    final f = _mergeAttrs(usedFormats, formats);
    final a = _mergeAttrs(usedAttribution, attribution);
    if (content is String && content.isEmpty) return this;
    if (content is List && content.isEmpty) return this;
    final last = _ops.isEmpty ? null : _ops.last;
    if (last != null &&
        last['_embed'] != true &&
        last.containsKey('insert') &&
        _sameMeta(last, f, a)) {
      final prev = last['insert'];
      if (prev is String && content is String) {
        last['insert'] = prev + content;
        return this;
      }
      if (prev is List && content is List) {
        last['insert'] = [...prev, ...content];
        return this;
      }
    }
    _ops.add(_op('insert', content is List ? List.of(content) : content, f, a));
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

  YDeltaBuilder retain(int length,
      [Map<String, dynamic>? formats, Map<String, dynamic>? attribution]) {
    if (length <= 0) return this;
    final f = _mergeAttrs(usedFormats, formats);
    final a = _mergeAttrs(usedAttribution, attribution);
    final last = _ops.isEmpty ? null : _ops.last;
    if (last != null && last.containsKey('retain') && _sameMeta(last, f, a)) {
      last['retain'] = (last['retain'] as int) + length;
      return this;
    }
    _ops.add(_op('retain', length, f, a));
    return this;
  }

  YDeltaBuilder delete(int length) {
    if (length <= 0) return this;
    final last = _ops.isEmpty ? null : _ops.last;
    if (last != null && last.containsKey('delete')) {
      last['delete'] = (last['delete'] as int) + length;
      return this;
    }
    _ops.add({'delete': length});
    return this;
  }

  /// The ops as JSON (Yjs `delta.toJSON()`).
  List<Map<String, dynamic>> toJson() => [
        for (final op in _ops)
          {
            for (final e in op.entries)
              if (e.key != '_embed') e.key: e.value
          }
      ];

  /// lib0 `delta.done()`: the finished ops.
  List<Map<String, dynamic>> done() => toJson();

  bool equals(YDeltaBuilder other) => _deepEquals(toJson(), other.toJson());
}

/// Port of the children rendering of Yjs `YType.toDelta({ renderer })` for
/// full-state renders: walks [items] (the type's item list in document
/// order), feeding claimed items through [renderer] and running the format
/// / format-attribution state machine.
///
/// With [textEmbeds], [YRenderEmbed] content is emitted with
/// [YDeltaBuilder.insertEmbed] (text deltas); otherwise element content is
/// inserted as lists (array deltas).
YDeltaBuilder renderChildrenDelta(
    Iterable<YRenderItem> items, YAbstractRenderer? renderer,
    {bool textEmbeds = false, YDeltaBuilder? into}) {
  final d = into ?? YDeltaBuilder();
  var currentFormats = <String, dynamic>{};
  var usingCurrentFormats = false;
  final previousUnattributedFormats = <String, dynamic>{};
  final currentFormatsAttributed = <String, bool>{};
  final cs = <YAttributedContent<dynamic>>[];

  void insertContent(YRenderContent content,
      [Map<String, dynamic>? attribution]) {
    d.useFormats(currentFormats);
    usingCurrentFormats = true;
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
    final renderDelete = c.render && c.deleted;
    final content = c.content;
    final attribution = (renderContent || content is YRenderFormat)
        ? createAttributionFromAttributionItems(c.attrs, c.deleted)
        : null;
    switch (content) {
      case YRenderDeleted():
        if (renderDelete && !c.fresh) d.delete(content.length);
      case YRenderFormat(:final key, :final value):
        final currFormatVal = currentFormats[key];
        if (attribution != null &&
            (c.deleted || !previousUnattributedFormats.containsKey(key))) {
          previousUnattributedFormats[key] = c.deleted ? value : currFormatVal;
        }
        if (renderContent || renderDelete) {
          if (usingCurrentFormats) {
            currentFormats = Map.of(currentFormats);
            usingCurrentFormats = false;
          }
          if (!c.deleted) {
            if (value == null) {
              currentFormats.remove(key);
            } else {
              currentFormats[key] = value;
            }
            currentFormatsAttributed[key] = false;
          }
        }
        if (attribution != null ||
            previousUnattributedFormats.containsKey(key)) {
          final formattingAttribution = <String, dynamic>{
            ...?d.usedAttribution
          };
          final changedAttributedFormats = <String, dynamic>{
            ...?(formattingAttribution['format'] as Map<String, dynamic>?)
          };
          formattingAttribution['format'] = changedAttributedFormats;
          final sameAsPreviousAttributions = _deepEquals(
              previousUnattributedFormats[key], currentFormats[key]);
          if (attribution == null && !sameAsPreviousAttributions) {
            // skip
          } else if (attribution == null || sameAsPreviousAttributions) {
            // an unattributed format was found or an attributed format was
            // found that resets to the previous status
            changedAttributedFormats.remove(key);
            previousUnattributedFormats.remove(key);
          } else {
            if (!c.deleted) currentFormatsAttributed[key] = true;
            final by = [
              ...?(changedAttributedFormats[key] as List<dynamic>?),
              ...?((c.deleted ? attribution['delete'] : attribution['insert'])
                  as List<dynamic>?),
            ];
            changedAttributedFormats[key] = by;
            final attributedAt =
                c.deleted ? attribution['deleteAt'] : attribution['insertAt'];
            if (attributedAt != null) {
              formattingAttribution['formatAt'] = attributedAt;
            }
          }
          if (changedAttributedFormats.isEmpty) {
            d.useAttribution(null);
          } else if (attribution != null) {
            final attributedAt =
                c.deleted ? attribution['deleteAt'] : attribution['insertAt'];
            if (attributedAt != null) {
              formattingAttribution['formatAt'] = attributedAt;
            }
            d.useAttribution(formattingAttribution);
          }
        }
      default:
        if (renderContent) {
          insertContent(content, attribution);
        } else if (renderDelete) {
          d.delete(content is YRenderString ? content.length : 1);
        }
    }
  }

  for (final item in items) {
    final content = item.content;
    if (renderer == null || !renderer.hasItem(item)) {
      // generic fast path: content the renderer doesn't claim renders as-is
      if (content is YRenderFormat) {
        processContent(YAttributedContent<dynamic>(
            content, item.id.clock, item.deleted, null, 1));
      } else if (!item.deleted && content is! YRenderDeleted) {
        insertContent(content);
      }
    } else {
      cs.clear();
      renderer.readContent(
          cs, item.id.client, item.id.clock, item.deleted, content, 1);
      for (final c in cs) {
        processContent(c);
      }
    }
  }
  return d;
}

/// Port of Yjs `typeMapGetDelta` for full-state renders: the attributes of a
/// map type as `{key: {type: 'insert', value, attribution?}}`.
///
/// [entries] maps every key to the item currently holding it (the last
/// written item, possibly deleted).
Map<String, Map<String, dynamic>> renderMapDelta(
    Iterable<MapEntry<String, YRenderItem>> entries,
    YAbstractRenderer? renderer) {
  final result = <String, Map<String, dynamic>>{};
  void setAttr(String key, Object? value, Map<String, dynamic>? attribution) {
    result[key] = {
      'type': 'insert',
      'value': value,
      if (attribution != null) 'attribution': attribution,
    };
  }

  for (final entry in entries) {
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
      // a deleted attribute surfaced under attribution is still observable
      // in the rendered state; otherwise it is simply omitted
      if (attribution != null) setAttr(entry.key, c, attribution);
    } else {
      setAttr(entry.key, c, attribution);
    }
  }
  return result;
}
