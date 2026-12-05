/// Query mark ranges within a block or across a document.
///
/// Port of `mark-ranges.ts`.
library;

import '../cascade/attr_registry.dart';
import 'attrs.dart';
import 'block_position.dart';
import 'document_order.dart';
import 'embed_markers.dart';
import 'inline_content.dart';
import 'mark_attrs.dart';
import 'state.dart';

/// One maximal range of a mark inside a block: offsets `[start, end)`.
class BlockMarkRange {
  /// The attr key the range is stored under (the type, or an instance key).
  final String attrKey;
  final int start;
  final int end;
  final dynamic value;

  const BlockMarkRange({
    required this.attrKey,
    required this.start,
    required this.end,
    required this.value,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BlockMarkRange &&
          attrKey == other.attrKey &&
          start == other.start &&
          end == other.end &&
          deepValueEqual(value, other.value);

  @override
  int get hashCode => Object.hash(attrKey, start, end);
}

/// One range of a mark in the document, as returned by [getMarkRanges].
class MarkRange {
  final Position from;
  final Position to;
  final dynamic value;

  const MarkRange({
    required this.from,
    required this.to,
    required this.value,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MarkRange &&
          from == other.from &&
          to == other.to &&
          deepValueEqual(value, other.value);

  @override
  int get hashCode => Object.hash(from, to);
}

/// Value equality lookup for one attr key (interpreter's `equals`, else deep).
typedef MarkEquality = AttrEqualsFn Function(String attrKey);

AttrEqualsFn _deepEquality(String _) => deepValueEqual;

/// The equality run merging uses for [registry]'s keys (custom `equals`, else deep).
MarkEquality markEqualityOf(AttrRegistry? registry) {
  if (registry == null) return _deepEquality;
  return (key) => registry.get(key)?.equals ?? deepValueEqual;
}

class _OpenRange {
  final int start;
  int end;
  final dynamic value;

  _OpenRange({required this.start, required this.end, required this.value});
}

/// The maximal ranges, within one block's inline content, of every attr key
/// accepted by [match]. Zero-width structural markers are transparent.
/// Sorted by start offset.
List<BlockMarkRange> blockMarkRanges(
  InlineContent content,
  bool Function(String attrKey) match, [
  MarkEquality equality = _deepEquality,
]) {
  final out = <BlockMarkRange>[];
  final open = <String, _OpenRange>{};
  var offset = 0;

  for (final item in content.items) {
    final len = item is TextItem ? item.text.length : 1;
    if (item is EmbedItem && isStructuralMarkerEmbedType(item.embedType)) {
      offset += len;
      continue;
    }

    final toClose = <String>[];
    for (final entry in open.entries) {
      final key = entry.key;
      final r = entry.value;
      if (!item.attrs.containsKey(key) ||
          !equality(key)(item.attrs[key], r.value)) {
        out.add(BlockMarkRange(
          attrKey: key,
          start: r.start,
          end: r.end,
          value: r.value,
        ));
        toClose.add(key);
      }
    }
    for (final key in toClose) {
      open.remove(key);
    }

    for (final key in item.attrs.keys) {
      if (!match(key)) continue;
      final r = open[key];
      if (r != null) {
        r.end = offset + len;
      } else {
        open[key] = _OpenRange(
          start: offset,
          end: offset + len,
          value: item.attrs[key],
        );
      }
    }
    offset += len;
  }

  for (final entry in open.entries) {
    final r = entry.value;
    out.add(BlockMarkRange(
      attrKey: entry.key,
      start: r.start,
      end: r.end,
      value: r.value,
    ));
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// Every range of mark type [type] in the document (main body, then footnote
/// and header/footer bodies), in document order.
List<MarkRange> getMarkRanges(Document document, String type) {
  final equality = markEqualityOf(attrRegistryOf(document.doc));
  final prefix = '$type#';
  bool match(String key) => key == type || key.startsWith(prefix);

  final out = <MarkRange>[];
  for (final block in iterateAllBlocksInDocumentOrder(document)) {
    final content = block.inlineContent;
    if (content == null) continue;
    for (final r in blockMarkRanges(content, match, equality)) {
      out.add(MarkRange(
        from: Position(blockId: block.id, offset: r.start),
        to: Position(blockId: block.id, offset: r.end),
        value: r.value,
      ));
    }
  }
  return out;
}
