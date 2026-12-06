library;

import 'doc.dart';
import 'encoding.dart';
import 'id.dart';
import 'renderer.dart';
import 'structs.dart';
import 'types.dart';

class YRelativePosition {
  final YText type;
  final int offset;
  final int assoc;
  final YId? item;

  const YRelativePosition(
      {required this.type, required this.offset, this.assoc = 0, this.item});

  Map<String, dynamic> toJson() => {
        if (type.parentKey != null) 'type': type.parentKey,
        'offset': offset,
        'assoc': assoc,
        if (item != null)
          'item': {'client': item!.client, 'clock': item!.clock},
        if (type.parentItemId != null)
          'typeItem': {
            'client': type.parentItemId!.client,
            'clock': type.parentItemId!.clock,
          },
      };
}

/// Yjs `createRelativePositionFromTypeIndex(type, offset, assoc,
/// renderer)`: with a [renderer], [offset] counts in the rendered space.
YRelativePosition createRelativePosition(YText type, int offset,
    {int assoc = 0, YAbstractRenderer? renderer}) {
  if (offset < 0 || offset > type.renderedLength(renderer))
    throw RangeError('Relative position outside text');
  return YRelativePosition(
      type: type,
      offset: offset,
      assoc: assoc,
      item: type.relativeAnchor(offset, assoc, renderer: renderer));
}

YRelativePosition? relativePositionFromJson(
    YDoc doc, Map<String, dynamic> json) {
  final offset = json['offset'];
  final assoc = json['assoc'];
  if (offset is! int || assoc is! int) return null;
  YText? type;
  final rawTypeItem = json['typeItem'];
  if (rawTypeItem is Map) {
    final client = rawTypeItem['client'];
    final clock = rawTypeItem['clock'];
    if (client is int && clock is int) {
      type = _findNestedText(doc, YId(client, clock));
    }
  }
  final key = json['type'];
  if (type == null && key is String) {
    final candidate = doc.get(key);
    if (candidate is YText) type = candidate;
  }
  if (type == null) return null;
  if (offset < 0 || offset > type.length) return null;
  YId? item;
  final rawItem = json['item'];
  if (rawItem is Map && rawItem['client'] is int && rawItem['clock'] is int) {
    item = YId(rawItem['client'] as int, rawItem['clock'] as int);
  }
  return YRelativePosition(
      type: type, offset: offset, assoc: assoc, item: item);
}

YText? _findNestedText(YDoc doc, YId parentItem) {
  YText? visit(dynamic value) {
    if (value is YText) {
      if (value.parentItemId == parentItem) return value;
      return null;
    }
    if (value is YMap) {
      for (final entry in value.rawEntries) {
        final found = visit(entry.value);
        if (found != null) return found;
      }
    } else if (value is YArray) {
      for (final child in value.rawValues) {
        final found = visit(child);
        if (found != null) return found;
      }
    }
    return null;
  }

  for (final entry in doc.sharedTypes) {
    final found = visit(entry.value);
    if (found != null) return found;
  }
  return null;
}

class YAbsolutePosition {
  final YText type;
  final int offset;

  /// Association preserved from the relative position. Negative values keep
  /// the caret on the left of concurrent insertions; non-negative values keep
  /// it on the right, matching Yjs' `AbsolutePosition.assoc` contract.
  final int assoc;
  const YAbsolutePosition(
      {required this.type, required this.offset, this.assoc = 0});
}

/// Resolves [relative] in [doc]. With [followUndoneDeletions] (the Yjs
/// default) an anchor whose item was deleted and later restored by an undo
/// manager follows the restored item; otherwise it resolves against the
/// original (deleted) item.
///
/// With a [renderer] the result counts in the rendered space (Yjs
/// `createAbsolutePositionFromRelativePosition(rpos, doc, follow,
/// renderer)`).
YAbsolutePosition? createAbsolutePosition(YRelativePosition relative, YDoc doc,
    {bool followUndoneDeletions = true, YAbstractRenderer? renderer}) {
  if (!identical(relative.type.doc, doc)) return null;
  if (relative.offset < 0 ||
      (relative.item == null &&
          relative.offset > relative.type.renderedLength(renderer)))
    return null;
  return YAbsolutePosition(
      type: relative.type,
      offset: relative.type.resolveAnchor(
          relative.item, relative.assoc, relative.offset,
          followRedone: followUndoneDeletions, renderer: renderer),
      assoc: relative.assoc);
}

/// Encodes [relative] with the Yjs `encodeRelativePosition` binary layout:
/// `0 + ID` (item anchor), `1 + varString` (root type name) or `2 + ID`
/// (nested type item), followed by the `varInt` association.
List<int> encodeRelativePosition(YRelativePosition relative) {
  final encoder = YEncoder();
  final item = relative.item;
  final typeItem = relative.type.parentItemId;
  if (item != null) {
    encoder
      ..writeVarUint(0)
      ..writeVarUint(item.client)
      ..writeVarUint(item.clock);
  } else if (typeItem != null) {
    encoder
      ..writeVarUint(2)
      ..writeVarUint(typeItem.client)
      ..writeVarUint(typeItem.clock);
  } else {
    final name = _rootNameOf(relative.type);
    if (name == null) {
      throw StateError('Relative position type is not integrated');
    }
    encoder
      ..writeVarUint(1)
      ..writeString(name);
  }
  encoder.writeVarInt(relative.assoc);
  return encoder.toBytes();
}

/// Decodes a Yjs-encoded relative position against [doc]. Returns `null`
/// when the referenced type or item is not (yet) known by [doc].
YRelativePosition? decodeRelativePosition(YDoc doc, List<int> bytes) {
  final decoder = YDecoder(bytes);
  final kind = decoder.readVarUint();
  YText? type;
  YId? item;
  switch (kind) {
    case 0:
      item = YId(decoder.readVarUint(), decoder.readVarUint());
      final entry = doc.store.getIndex(item);
      if (entry.index < 0) return null;
      final struct = entry.structs[entry.index];
      if (struct is! YItem) return null;
      final parent = struct.parent;
      if (parent is String) {
        type = _rootText(doc, parent);
      } else if (parent is YId) {
        type = _findNestedText(doc, parent);
      }
    case 1:
      type = _rootText(doc, decoder.readString());
    case 2:
      type = _findNestedText(
          doc, YId(decoder.readVarUint(), decoder.readVarUint()));
    default:
      throw FormatException('Unknown relative position kind $kind');
  }
  final assoc = decoder.remaining > 0 ? decoder.readVarInt() : 0;
  if (type == null) return null;
  final offset = item != null
      ? type.resolveAnchor(item, assoc, 0)
      : (assoc >= 0 ? type.length : 0);
  return YRelativePosition(
      type: type, offset: offset, assoc: assoc, item: item);
}

YText? _rootText(YDoc doc, String name) {
  for (final entry in doc.sharedTypes) {
    if (entry.key == name) {
      final value = entry.value;
      return value is YText ? value : null;
    }
  }
  return null;
}

String? _rootNameOf(YText type) {
  final doc = type.doc;
  if (doc == null) return null;
  for (final entry in doc.sharedTypes) {
    if (identical(entry.value, type)) return entry.key;
  }
  return null;
}
