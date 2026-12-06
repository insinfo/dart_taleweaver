/// Clone a subtree from a source Document with fresh BlockIds and remapped
/// internal references + embedContents.
///
/// Port of `clone-pasted-subtree.ts`.
library;

import 'block.dart';
import 'block_id.dart';
import 'bookmarks.dart';
import 'comments.dart';
import 'id_collision_check.dart';
import 'inline_content.dart';
import 'state.dart';

/// Product of cloning a subtree from a source Document.
class ClonedSubtree {
  final Map<BlockId, Block> blocks;
  final Map<BlockId, Block> embedContents;
  final BlockId rootId;

  const ClonedSubtree({
    required this.blocks,
    required this.embedContents,
    required this.rootId,
  });
}

/// Clone the subtree rooted at [sourceRootId] from [sourceDocument], allocating
/// fresh [BlockId]s via [allocator] and rewriting all internal pointers and
/// `contentBlockId` references.
///
/// - Comment markers (`comment-start` / `comment-end`) are always stripped.
/// - When [pasteRule] is true (default, for paste): bookmark markers whose id
///   is already live in [destinationDocument] are dropped (Word's rule: copy
///   within doc drops duplicate bookmark; cut+paste or cross-doc paste keeps it).
/// - When [pasteRule] is false (extraction): all bookmark markers are kept.
ClonedSubtree clonePastedSubtree(
  Document sourceDocument,
  BlockId sourceRootId,
  IdAllocator allocator, {
  Document? destinationDocument,
  bool pasteRule = true,
}) {
  final dest = destinationDocument ?? sourceDocument;
  Map<String, BookmarkRange>? liveBookmarks;
  bool liveInDestination(String bookmarkId) {
    if (!pasteRule) return false;
    liveBookmarks ??= collectBookmarks(dest);
    return liveBookmarks!.containsKey(bookmarkId);
  }

  if (resolveBlock(sourceDocument, sourceRootId) == null) {
    throw StateError(
      'clonePastedSubtree: source root "$sourceRootId" not found in sourceDocument',
    );
  }

  final treeIds = <BlockId>{};
  final embedContentIds = <BlockId>{};
  _collectTreeSubtreeIds(
      sourceDocument, sourceRootId, treeIds, embedContentIds);

  // Each newly-allocated id is verified against the DESTINATION namespace:
  // the cloned ids must not overlap the tree they will be inserted into.
  final idMap = <BlockId, BlockId>{};
  for (final oldId in [...treeIds, ...embedContentIds]) {
    final newId = allocator.allocate();
    assertNoIdCollision(dest.doc, newId, 'clonePastedSubtree');
    idMap[oldId] = newId;
  }

  final clonedBlocks = <BlockId, Block>{};
  final clonedEmbedContents = <BlockId, Block>{};

  for (final oldId in treeIds) {
    final oldBlock = resolveBlock(sourceDocument, oldId)?.block;
    if (oldBlock == null) {
      throw StateError(
          'clonePastedSubtree: block "$oldId" disappeared during clone');
    }
    final newId = idMap[oldId]!;
    final isRoot = oldId == sourceRootId;
    clonedBlocks[newId] = Block(
      id: newId,
      type: oldBlock.type,
      attrs: oldBlock.attrs,
      parentId: isRoot ? null : _mapId(oldBlock.parentId, idMap),
      prevSiblingId: isRoot ? null : _mapId(oldBlock.prevSiblingId, idMap),
      nextSiblingId: isRoot ? null : _mapId(oldBlock.nextSiblingId, idMap),
      firstChildId: _mapId(oldBlock.firstChildId, idMap),
      lastChildId: _mapId(oldBlock.lastChildId, idMap),
      inlineContent: oldBlock.inlineContent != null
          ? _rewriteInlineContent(
              oldBlock.inlineContent!, idMap, liveInDestination)
          : null,
      markAttrs: oldBlock.markAttrs,
    );
  }

  for (final oldId in embedContentIds) {
    final oldBlock = getEmbedContent(sourceDocument, oldId);
    if (oldBlock == null) {
      throw StateError(
          'clonePastedSubtree: embedContent "$oldId" disappeared during clone');
    }
    final newId = idMap[oldId]!;
    clonedEmbedContents[newId] = Block(
      id: newId,
      type: oldBlock.type,
      attrs: oldBlock.attrs,
      parentId: _mapId(oldBlock.parentId, idMap),
      prevSiblingId: _mapId(oldBlock.prevSiblingId, idMap),
      nextSiblingId: _mapId(oldBlock.nextSiblingId, idMap),
      firstChildId: _mapId(oldBlock.firstChildId, idMap),
      lastChildId: _mapId(oldBlock.lastChildId, idMap),
      inlineContent: oldBlock.inlineContent != null
          ? _rewriteInlineContent(
              oldBlock.inlineContent!, idMap, liveInDestination)
          : null,
      markAttrs: oldBlock.markAttrs,
    );
  }

  return ClonedSubtree(
    blocks: Map.unmodifiable(clonedBlocks),
    embedContents: Map.unmodifiable(clonedEmbedContents),
    rootId: idMap[sourceRootId]!,
  );
}

void _collectTreeSubtreeIds(
  Document doc,
  BlockId id,
  Set<BlockId> treeIds,
  Set<BlockId> embedContentIds,
) {
  if (!treeIds.add(id)) return;
  final block = resolveBlock(doc, id)?.block;
  if (block == null) {
    throw StateError(
        'clonePastedSubtree: referenced block "$id" not found in sourceState');
  }
  if (block.inlineContent != null) {
    _collectEmbedRefs(doc, block.inlineContent!, embedContentIds);
  }
  var childId = block.firstChildId;
  while (childId != null) {
    _collectTreeSubtreeIds(doc, childId, treeIds, embedContentIds);
    childId = resolveBlock(doc, childId)?.block.nextSiblingId;
  }
}

void _collectEmbedContentSubtreeIds(
  Document doc,
  BlockId id,
  Set<BlockId> embedContentIds,
) {
  if (!embedContentIds.add(id)) return;
  final block = getEmbedContent(doc, id);
  if (block == null) {
    throw StateError('clonePastedSubtree: referenced embed-content block "$id" '
        'not found in sourceState');
  }
  if (block.inlineContent != null) {
    _collectEmbedRefs(doc, block.inlineContent!, embedContentIds);
  }
  var childId = block.firstChildId;
  while (childId != null) {
    _collectEmbedContentSubtreeIds(doc, childId, embedContentIds);
    childId = getEmbedContent(doc, childId)?.nextSiblingId;
  }
}

void _collectEmbedRefs(
  Document doc,
  InlineContent content,
  Set<BlockId> embedContentIds,
) {
  for (final item in content.items) {
    if (item is EmbedItem) {
      final ref = item.properties['contentBlockId'];
      if (ref is String) {
        _collectEmbedContentSubtreeIds(doc, BlockId(ref), embedContentIds);
      }
    }
  }
}

BlockId? _mapId(BlockId? id, Map<BlockId, BlockId> idMap) =>
    id == null ? null : idMap[id];

InlineContent _rewriteInlineContent(
  InlineContent content,
  Map<BlockId, BlockId> idMap,
  bool Function(String bookmarkId) liveInDestination,
) {
  final out = <InlineItem>[];
  for (final item in content.items) {
    if (item is EmbedItem) {
      if (item.embedType == commentStartEmbedType ||
          item.embedType == commentEndEmbedType) {
        continue;
      }
      final bmId = bookmarkIdOf(item);
      if (bmId != null && liveInDestination(bmId)) {
        continue;
      }
      final ref = item.properties['contentBlockId'];
      if (ref is String) {
        final mapped = idMap[BlockId(ref)];
        if (mapped != null) {
          final nextProps = Map<String, dynamic>.of(item.properties);
          nextProps['contentBlockId'] = mapped.value;
          out.add(EmbedItem(
            embedType: item.embedType,
            attrs: item.attrs,
            properties: Map<String, dynamic>.unmodifiable(nextProps),
          ));
          continue;
        }
      }
    }
    out.add(item);
  }
  return InlineContent(mergeAdjacentTextItems(out));
}
