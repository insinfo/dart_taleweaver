/// Named bookmarks (Word **Inserir › Indicador**) and bookmark-targeted
/// cross-references.
///
/// A bookmark is the paired `bookmark-start` / `bookmark-end` marker model of
/// `bookmarks.dart`; the user-visible name IS the `bookmarkId`, which the
/// DOCX exporter writes as `w:bookmarkStart w:name` (Word-legal names round
/// trip verbatim). Names starting with `_` and machine ids minted by
/// cross-references are hidden, like Word's hidden bookmarks.
library;

import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../block_traversal.dart';
import '../bookmarks.dart';
import '../document_order.dart';
import '../extract_text.dart';
import '../inline_content.dart';
import '../state.dart';
import 'insert_cross_reference.dart' show crossReferenceEmbedType;

final RegExp _bookmarkName =
    RegExp(r'^\p{L}[\p{L}\p{N}_]{0,39}$', unicode: true);
final RegExp _machineId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false);

/// Word's bookmark-name rule: a letter first, then letters, digits or
/// underscores, at most 40 characters, no spaces.
bool isValidBookmarkName(String name) => _bookmarkName.hasMatch(name);

/// Whether [id] is a user-visible bookmark (not hidden / machine-minted).
bool isVisibleBookmarkId(String id) =>
    !id.startsWith('_') && !_machineId.hasMatch(id);

/// A visible bookmark with a short text preview.
class NamedBookmark {
  final String name;
  final BookmarkRange range;
  final String preview;

  const NamedBookmark(
      {required this.name, required this.range, required this.preview});
}

/// Visible bookmarks of the main tree, in document order (or by name).
List<NamedBookmark> listBookmarks(State state, {bool byName = false}) {
  final out = <NamedBookmark>[];
  final all = collectBookmarks(state);
  for (final entry in all.entries) {
    if (!isVisibleBookmarkId(entry.key)) continue;
    var preview = '';
    try {
      preview =
          extractText(state, createSpan(entry.value.start, entry.value.end))
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
    } catch (_) {
      preview = '';
    }
    if (preview.length > 60) preview = '${preview.substring(0, 57)}…';
    out.add(
        NamedBookmark(name: entry.key, range: entry.value, preview: preview));
  }
  if (byName) {
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  } else {
    final order = <BlockId, int>{};
    var index = 0;
    for (final block in iterateBlocksInDocumentOrder(state)) {
      order[block.id] = index++;
    }
    out.sort((a, b) {
      final x = order[a.range.start.blockId] ?? 0;
      final y = order[b.range.start.blockId] ?? 0;
      return x != y
          ? x.compareTo(y)
          : a.range.start.offset.compareTo(b.range.start.offset);
    });
  }
  return out;
}

EmbedItem _marker(String type, String id) => EmbedItem(
      embedType: type,
      properties: Map<String, dynamic>.unmodifiable({'bookmarkId': id}),
    );

/// Removes every marker of bookmark [id]. Returns [state] when absent.
OperationResult deleteBookmark(State state, String id) {
  final touched = <BlockId, InlineContent>{};
  for (final block in iterateBlocksInDocumentOrder(state)) {
    final content = block.inlineContent;
    if (content == null) continue;
    final kept = [
      for (final item in content.items)
        if (bookmarkIdOf(item) != id) item,
    ];
    if (kept.length != content.items.length) {
      touched[block.id] = InlineContent(mergeAdjacentTextItems(kept));
    }
  }
  if (touched.isEmpty) return OperationResult(state: state, dirtyIds: const {});
  return applyOperation(state, (doc) {
    for (final entry in touched.entries) {
      final map = doc.getBlockMap(entry.key.value);
      if (map == null) continue;
      map[BlockFields.inlineContent] = entry.value;
      doc.markDirty(entry.key.value);
    }
  });
}

/// Inserts (or moves, when [name] exists) bookmark [name] around [selection]
/// (main document only). A collapsed selection makes an empty bookmark at the
/// caret, like Word.
///
/// [hidden] accepts Word's hidden-bookmark names (`_` + letters, digits or
/// underscores), used for links to headings ("Colocar neste documento").
OperationResult insertBookmark(State state, Span selection, String name,
    {bool hidden = false}) {
  final valid = hidden
      ? RegExp(r'^_[A-Za-z0-9_]{1,39}$').hasMatch(name)
      : isValidBookmarkName(name);
  if (!valid) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  var base = state;
  final dirty = <BlockId>{};
  if (collectBookmarks(state).containsKey(name) ||
      iterateBlocksInDocumentOrder(state).any((b) =>
          b.inlineContent?.items.any((i) => bookmarkIdOf(i) == name) ??
          false)) {
    final removed = deleteBookmark(state, name);
    base = removed.state;
    dirty.addAll(removed.dirtyIds);
  }
  final start = spanStart(base, selection);
  final end = spanEnd(base, selection);
  final startBlock = getBlock(base, start.blockId);
  final endBlock = getBlock(base, end.blockId);
  if (startBlock?.inlineContent == null || endBlock?.inlineContent == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  InlineContent insertAt(InlineContent content, int offset, EmbedItem item) {
    final length = inlineContentLength(content);
    final at = offset.clamp(0, length);
    final (left, right) = splitInlineContentAtOffset(content, at);
    return InlineContent(mergeAdjacentTextItems([...left, item, ...right]));
  }

  final result = applyOperation(base, (doc) {
    if (start.blockId == end.blockId) {
      var content = startBlock!.inlineContent!;
      content =
          insertAt(content, end.offset, _marker(bookmarkEndEmbedType, name));
      content = insertAt(
          content, start.offset, _marker(bookmarkStartEmbedType, name));
      doc.getBlockMap(start.blockId.value)?[BlockFields.inlineContent] =
          content;
      doc.markDirty(start.blockId.value);
      return;
    }
    doc.getBlockMap(start.blockId.value)?[BlockFields.inlineContent] = insertAt(
        startBlock!.inlineContent!,
        start.offset,
        _marker(bookmarkStartEmbedType, name));
    doc.markDirty(start.blockId.value);
    doc.getBlockMap(end.blockId.value)?[BlockFields.inlineContent] = insertAt(
        endBlock!.inlineContent!,
        end.offset,
        _marker(bookmarkEndEmbedType, name));
    doc.markDirty(end.blockId.value);
  });
  return OperationResult(
      state: result.state, dirtyIds: {...dirty, ...result.dirtyIds});
}

/// Inserts a cross-reference field to bookmark [name] at [caret]
/// (`refMode`: `text` | `page` | `number`). The embed carries the
/// `bookmarkId` (Word `REF`/`PAGEREF` target) plus the start block as the
/// legacy `targetId`.
OperationResult insertBookmarkCrossReference(
  State state,
  Position caret,
  String name,
  String refMode,
) {
  final range = collectBookmarks(state)[name];
  final host = getBlock(state, caret.blockId);
  final content = host?.inlineContent;
  if (range == null || content == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final embed = EmbedItem(
    embedType: crossReferenceEmbedType,
    properties: Map<String, dynamic>.unmodifiable({
      'targetId': range.start.blockId.value,
      'bookmarkId': name,
      'refMode': refMode,
      if (refMode == 'page') 'numberStyle': 'decimal',
    }),
  );
  final at = caret.offset.clamp(0, inlineContentLength(content));
  final (left, right) = splitInlineContentAtOffset(content, at);
  return applyOperation(state, (doc) {
    doc.getBlockMap(caret.blockId.value)?[BlockFields.inlineContent] =
        InlineContent(mergeAdjacentTextItems([...left, embed, ...right]));
    doc.markDirty(caret.blockId.value);
  });
}

/// Whether bookmark [name] exists (paired) in the main tree.
bool documentHasBookmark(State state, String name) =>
    collectBookmarks(state).containsKey(name);
