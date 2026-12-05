/// Collect cross references.
///
/// Port of `render/collect-cross-references.ts`.
library;

import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_traversal.dart';
import '../state/bookmarks.dart';
import '../state/inline_content.dart';
import '../state/ops/insert_cross_reference.dart';
import '../state/state.dart';

/// Bookmark-based cross-reference index: `hosts` maps `bookmarkId` → host
/// blocks referencing it; `bookmarks` maps `bookmarkId` → paired range.
class BookmarkCrossReferenceIndex {
  final Map<String, Set<BlockId>> hosts;
  final Map<String, BookmarkRange> bookmarks;

  const BookmarkCrossReferenceIndex({
    required this.hosts,
    required this.bookmarks,
  });
}

const emptyBookmarkCrossReferenceIndex = BookmarkCrossReferenceIndex(
  hosts: <String, Set<BlockId>>{},
  bookmarks: <String, BookmarkRange>{},
);

/// Build the bookmark-based cross-reference index in one document walk.
BookmarkCrossReferenceIndex buildBookmarkCrossReferenceIndex(State state) {
  final bookmarks = collectBookmarks(state);
  final hosts = <String, Set<BlockId>>{};

  for (final block in iterateBlocksInDocumentOrder(state)) {
    final content = block.inlineContent;
    if (content == null) continue;
    for (final item in content.items) {
      if (item is! EmbedItem || item.embedType != crossReferenceEmbedType) {
        continue;
      }
      final bookmarkId = item.properties['bookmarkId'];
      if (bookmarkId is String) {
        (hosts[bookmarkId] ??= <BlockId>{}).add(block.id);
      }
    }
  }

  return BookmarkCrossReferenceIndex(hosts: hosts, bookmarks: bookmarks);
}

/// Legacy target-block → host-blocks reverse index, upgraded to also index
/// `bookmarkId` references (mapping every block covered by the bookmark's range
/// to the host block referencing it) while preserving `targetId` fallback.
Map<BlockId, List<BlockId>> buildCrossReferenceIndex(State state) {
  final index = <BlockId, List<BlockId>>{};
  Map<String, BookmarkRange>? bookmarks;

  void addHost(BlockId target, BlockId host) {
    final hosts = index[target];
    if (hosts == null) {
      index[target] = [host];
    } else if (!hosts.contains(host)) {
      hosts.add(host);
    }
  }

  for (final block in iterateBlocksInDocumentOrder(state)) {
    if (block.inlineContent == null) continue;

    for (final item in block.inlineContent!.items) {
      if (item is! EmbedItem) continue;
      if (item.embedType != crossReferenceEmbedType) continue;

      final bookmarkIdRaw = item.properties['bookmarkId'];
      if (bookmarkIdRaw is String) {
        bookmarks ??= collectBookmarks(state);
        final range = bookmarks[bookmarkIdRaw];
        if (range != null) {
          Block? cur = getBlock(state, range.start.blockId);
          while (cur != null) {
            addHost(cur.id, block.id);
            if (cur.id == range.end.blockId) break;
            cur = nextBlockInDocOrder(state, cur);
          }
          continue;
        }
      }

      final targetIdRaw = item.properties['targetId'];
      if (targetIdRaw is! String) continue;

      addHost(BlockId(targetIdRaw), block.id);
    }
  }

  return index.isNotEmpty ? index : emptyCrossReferenceIndex;
}

const emptyCrossReferenceIndex = <BlockId, List<BlockId>>{};

bool blockHasCrossReference(Block? block) {
  if (block == null || block.inlineContent == null) return false;

  for (final item in block.inlineContent!.items) {
    if (item is EmbedItem && item.embedType == crossReferenceEmbedType) {
      return true;
    }
  }

  return false;
}
