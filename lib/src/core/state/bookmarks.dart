/// Bookmarks (Word's model): named ranges delimited by paired zero-width
/// inline markers `bookmark-start` / `bookmark-end` carrying `bookmarkId`.
///
/// Port of `bookmarks.ts`.
library;

import 'block_id.dart';
import 'block_position.dart';
import 'block_traversal.dart';
import 'comments.dart';
import 'embed_markers.dart';
import 'inline_content.dart';
import 'state.dart';

const String bookmarkStartEmbedType = 'bookmark-start';
const String bookmarkEndEmbedType = 'bookmark-end';

/// A paired bookmark: [start] = position just AFTER its start marker,
/// [end] = position of its end marker.
class BookmarkRange {
  final Position start;
  final Position end;

  const BookmarkRange({required this.start, required this.end});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BookmarkRange && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'BookmarkRange(start: $start, end: $end)';
}

/// One bookmark marker of one id at unit [offset] of [blockId].
class BookmarkMarker {
  final BlockId blockId;
  final int offset;
  final bool start;

  const BookmarkMarker({
    required this.blockId,
    required this.offset,
    required this.start,
  });
}

/// The `bookmarkId` of a bookmark marker item, or null for any other item.
String? bookmarkIdOf(InlineItem item) {
  if (item is! EmbedItem) return null;
  if (item.embedType != bookmarkStartEmbedType &&
      item.embedType != bookmarkEndEmbedType) {
    return null;
  }
  final id = item.properties['bookmarkId'];
  return id is String ? id : null;
}

bool _isEndMarker(InlineItem? item) =>
    item is EmbedItem &&
    (item.embedType == bookmarkEndEmbedType ||
        item.embedType == commentEndEmbedType);

bool _isMarker(InlineItem? item) =>
    item is EmbedItem && isStructuralMarkerEmbedType(item.embedType);

/// Where a split at unit [k] of [items] places the new ¶: after the last end
/// marker in the adjacent marker run (end markers stay with preceding text;
/// start markers stay with following text).
int splitOffsetBetweenMarkers(List<InlineItem> items, int k) {
  final units = <InlineItem>[];
  for (final it in items) {
    if (it is TextItem) {
      for (var i = 0; i < it.text.length; i++) {
        units.add(it);
      }
    } else {
      units.add(it);
    }
  }
  var lo = k.clamp(0, units.length);
  while (lo > 0 && _isMarker(units[lo - 1])) {
    lo--;
  }
  var hi = k.clamp(0, units.length);
  while (hi < units.length && _isMarker(units[hi])) {
    hi++;
  }
  var at = lo;
  for (var i = lo; i < hi; i++) {
    if (_isEndMarker(units[i])) at = i + 1;
  }
  return at;
}

/// Pairing rule over one id's markers in document order: first start pairs with
/// first end after it; every other marker is inert.
BookmarkRange? pairBookmarkMarkers(Iterable<BookmarkMarker> markers) {
  Position? start;
  for (final m in markers) {
    if (m.start) {
      start ??= Position(blockId: m.blockId, offset: m.offset + 1);
    } else if (start != null) {
      return BookmarkRange(
        start: start,
        end: Position(blockId: m.blockId, offset: m.offset),
      );
    }
  }
  return null;
}

/// Every paired bookmark of the main tree in one pass.
Map<String, BookmarkRange> collectBookmarks(Document document) {
  final byId = <String, List<BookmarkMarker>>{};
  for (final block in iterateBlocksInDocumentOrder(document)) {
    final content = block.inlineContent;
    if (content == null) continue;
    var offset = 0;
    for (final item in content.items) {
      final id = bookmarkIdOf(item);
      if (id != null) {
        final marker = BookmarkMarker(
          blockId: block.id,
          offset: offset,
          start: item is EmbedItem && item.embedType == bookmarkStartEmbedType,
        );
        (byId[id] ??= <BookmarkMarker>[]).add(marker);
      }
      offset += item is TextItem ? item.text.length : 1;
    }
  }
  final out = <String, BookmarkRange>{};
  for (final entry in byId.entries) {
    final range = pairBookmarkMarkers(entry.value);
    if (range != null) out[entry.key] = range;
  }
  return out;
}

class _BookmarkMarkerAt {
  final int offset;
  final String id;
  final bool start;

  const _BookmarkMarkerAt({
    required this.offset,
    required this.id,
    required this.start,
  });
}

({
  List<_BookmarkMarkerAt> inside,
  List<_BookmarkMarkerAt> left,
  List<_BookmarkMarkerAt> right,
}) _bookmarkMarkersOfSpan(List<InlineItem> items, int from, int to) {
  final all = <_BookmarkMarkerAt?>[];
  final markerAt = <bool>[];
  for (final it in items) {
    if (it is TextItem) {
      for (var i = 0; i < it.text.length; i++) {
        all.add(null);
        markerAt.add(false);
      }
      continue;
    }
    final id = bookmarkIdOf(it);
    all.add(id == null
        ? null
        : _BookmarkMarkerAt(
            offset: all.length,
            id: id,
            start: it is EmbedItem && it.embedType == bookmarkStartEmbedType,
          ));
    markerAt.add(_isMarker(it));
  }
  final inside = <_BookmarkMarkerAt>[];
  final left = <_BookmarkMarkerAt>[];
  final right = <_BookmarkMarkerAt>[];

  final safeFrom = from.clamp(0, all.length);
  final safeTo = to.clamp(0, all.length);
  for (var u = safeFrom; u < safeTo; u++) {
    final m = all[u];
    if (m != null) inside.add(m);
  }
  for (var u = safeFrom - 1; u >= 0 && markerAt[u]; u--) {
    final m = all[u];
    if (m != null) left.add(m);
  }
  for (var u = safeTo; u < all.length && markerAt[u]; u++) {
    final m = all[u];
    if (m != null) right.add(m);
  }
  return (inside: inside, left: left, right: right);
}

/// One deleted part of a paragraph: units `[from, to)` of [items].
class DeletedPart {
  final List<InlineItem> items;
  final int from;
  final int to;
  final String? id;
  final bool afterGap;

  const DeletedPart({
    required this.items,
    required this.from,
    required this.to,
    this.id,
    this.afterGap = false,
  });
}

/// True iff units `[from, to)` of [items] hold non-marker content.
bool hasContent(List<InlineItem> items, int from, int to) {
  var pos = 0;
  for (final it in items) {
    if (pos >= to) break;
    final len = it is TextItem ? it.text.length : 1;
    if (pos + len > from && !_isMarker(it)) return true;
    pos += len;
  }
  return false;
}

/// The bookmarks a deletion removes: those whose start marker and end marker
/// are both covered by the same contiguous run of deleted [parts].
Set<String> bookmarksRemovedBy(List<DeletedPart> parts) {
  final removed = <String>{};
  var starts = <String>{};
  var ends = <String>{};

  void flush() {
    for (final id in starts) {
      if (ends.contains(id)) removed.add(id);
    }
    starts = <String>{};
    ends = <String>{};
  }

  DeletedPart? prev;
  for (final p in parts) {
    if (prev != null) {
      final gap = p.afterGap ||
          (p.id != null && p.id == prev.id
              ? hasContent(p.items, prev.to, p.from)
              : hasContent(prev.items, prev.to, 0x3fffffff) ||
                  hasContent(p.items, 0, p.from));
      if (gap) flush();
    }
    final t = _bookmarkMarkersOfSpan(p.items, p.from, p.to);
    for (final m in [...t.inside, ...t.left]) {
      if (m.start) starts.add(m.id);
    }
    for (final m in [...t.inside, ...t.right]) {
      if (!m.start) ends.add(m.id);
    }
    prev = p;
  }
  flush();
  return removed;
}

/// [offset] of [items] widened over the adjacent marker run up to the outermost
/// marker of a bookmark in [ids].
int widenOverBookmarkMarkers(
  List<InlineItem> items,
  int offset,
  String direction,
  Set<String> ids,
) {
  var pos = 0;
  var i = 0;
  while (i < items.length && pos < offset) {
    final it = items[i];
    pos += it is TextItem ? it.text.length : 1;
    i++;
  }
  if (pos != offset) return offset;
  final step = direction == 'backward' ? -1 : 1;
  var out = offset;
  var j = direction == 'backward' ? i - 1 : i;
  var at = offset;
  while (j >= 0 && j < items.length && _isMarker(items[j])) {
    at += step;
    final id = bookmarkIdOf(items[j]);
    if (id != null && ids.contains(id)) out = at;
    j += step;
  }
  return out;
}

/// The unit offsets deleted for `[from, to)` of [items], keeping bookmark
/// markers whose bookmark is NOT in [removed] and also deleting edge markers
/// of bookmarks that ARE in [removed].
List<int> unitsDeletedBy(
  List<InlineItem> items,
  int from,
  int to,
  Set<String> removed,
) {
  final t = _bookmarkMarkersOfSpan(items, from, to);
  final keep = <int>{
    for (final m in t.inside)
      if (!removed.contains(m.id)) m.offset,
  };
  final units = <int>[
    for (final m in [...t.left, ...t.right])
      if (removed.contains(m.id)) m.offset,
  ];
  for (var u = from; u < to; u++) {
    if (!keep.contains(u)) units.add(u);
  }
  return units;
}

/// Delete units `[from, to)` from [items], preserving bookmark markers whose
/// bookmark is not in [removed] and removing edge markers of [removed]
/// bookmarks. Returns the resulting item list (unmerged) and the removed items.
({List<InlineItem> remaining, List<InlineItem> deleted})
    deleteKeepingBookmarksItems(
  List<InlineItem> items,
  int from,
  int to,
  Set<String> removed,
) {
  final delSet = unitsDeletedBy(items, from, to, removed).toSet();
  if (delSet.isEmpty) return (remaining: List.of(items), deleted: const []);

  final remaining = <InlineItem>[];
  final deleted = <InlineItem>[];
  var pos = 0;
  for (final item in items) {
    if (item is TextItem) {
      final len = item.text.length;
      final keepBuf = StringBuffer();
      final delBuf = StringBuffer();
      for (var i = 0; i < len; i++) {
        if (delSet.contains(pos + i)) {
          delBuf.write(item.text[i]);
        } else {
          keepBuf.write(item.text[i]);
        }
      }
      if (keepBuf.isNotEmpty) {
        remaining.add(TextItem(text: keepBuf.toString(), attrs: item.attrs));
      }
      if (delBuf.isNotEmpty) {
        deleted.add(TextItem(text: delBuf.toString(), attrs: item.attrs));
      }
      pos += len;
    } else {
      if (delSet.contains(pos)) {
        deleted.add(item);
      } else {
        remaining.add(item);
      }
      pos += 1;
    }
  }
  return (remaining: remaining, deleted: deleted);
}
