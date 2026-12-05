/// Extract a Span into a self-contained fragment Document for clipboard copy/cut.
///
/// Port of `ops/extract-fragment.ts`.
library;

import '../block.dart';
import '../block_compare.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_traversal.dart';
import '../bookmarks.dart';
import '../build_state_from_blocks.dart';
import '../clone_pasted_subtree.dart';
import '../comments.dart';
import '../inline_content.dart';
import '../list_defs.dart';
import '../mark_attrs.dart';
import '../span_iteration.dart';
import '../state.dart';
import '../suggestions.dart';

/// Extract the content covered by [span] from [document] into a self-contained
/// fragment [Document] rooted at a fresh `document` block.
///
/// Drops comment markers, `copy: 'drop'` marks (from the bound [AttrRegistry]),
/// break-suggestion tags, and partially-covered bookmark markers. Preserves
/// footnotes (`embedContents`), `listDefs`, and `SuggestionRecord`s referenced
/// by the extracted content.
Document extractFragment(
  Document document,
  Span span, {
  IdAllocator? allocator,
}) {
  final alloc = allocator ?? productionAllocator;
  final normalized = normalizeSpan(document, span);

  final startCtx = selectionContextOf(document, normalized.anchor.blockId);
  final endCtx = selectionContextOf(document, normalized.focus.blockId);
  if (startCtx == null || endCtx == null || startCtx != endCtx) {
    throw StateError(
      'extractFragment: cross-context span ("$startCtx" vs "$endCtx")',
    );
  }

  final registry = attrRegistryOf(document.doc);
  bool dropAttr(String key) => registry != null && registry.dropsOnCopy(key);

  // Determine covered bookmarks and widen leaf endpoints over adjacent markers
  // of covered bookmarks.
  var startPos = normalized.anchor;
  var endPos = normalized.focus;
  final startBlock = resolveBlock(document, startPos.blockId)?.block;
  final endBlock = resolveBlock(document, endPos.blockId)?.block;

  Set<String>? coveredBookmarks;
  if (startBlock?.inlineContent != null && endBlock?.inlineContent != null) {
    final parts = <DeletedPart>[];
    for (final seg in iterateSpan(document, normalized)) {
      if (seg.block.inlineContent != null) {
        parts.add(DeletedPart(
          items: seg.block.inlineContent!.items,
          from: seg.rangeStart,
          to: seg.rangeEnd,
          id: seg.block.id.value,
        ));
      }
    }
    coveredBookmarks = bookmarksRemovedBy(parts);
    if (coveredBookmarks.isNotEmpty) {
      startPos = Position(
        blockId: startPos.blockId,
        offset: widenOverBookmarkMarkers(
          startBlock!.inlineContent!.items,
          startPos.offset,
          'backward',
          coveredBookmarks,
        ),
      );
      endPos = Position(
        blockId: endPos.blockId,
        offset: widenOverBookmarkMarkers(
          endBlock!.inlineContent!.items,
          endPos.offset,
          'forward',
          coveredBookmarks,
        ),
      );
    }
  }

  final topEntries = <_TopEntry>[];
  final allEmbedContents = <Block>[];
  final allListDefs = getListDefsForState(document);
  final usedListDefs = <String, ListDef>{};
  final seenSuggestions = <String>{};
  final suggestionRecords = <SuggestionRecord>[];

  _collectFromAncestor(
    document,
    startCtx,
    startPos,
    endPos,
    alloc,
    topEntries,
    allEmbedContents,
    allListDefs,
    usedListDefs,
    seenSuggestions,
    suggestionRecords,
  );

  // If endpoints weren't both leaves, compute covered bookmarks from markers
  // present in the extracted blocks (both start and end present).
  if (coveredBookmarks == null) {
    final starts = <String>{};
    final ends = <String>{};
    for (final entry in topEntries) {
      for (final b in entry.blocks.values) {
        for (final it in b.inlineContent?.items ?? const <InlineItem>[]) {
          final id = bookmarkIdOf(it);
          if (id == null) continue;
          if (it is EmbedItem && it.embedType == bookmarkStartEmbedType) {
            starts.add(id);
          } else if (it is EmbedItem && it.embedType == bookmarkEndEmbedType) {
            ends.add(id);
          }
        }
      }
    }
    coveredBookmarks = starts.intersection(ends);
  }

  Block sanitize(Block b) {
    var out =
        b.breakSuggestion != null ? b.copyWith(breakSuggestion: () => null) : b;
    out = _withoutUncoveredBookmarks(out, coveredBookmarks!);
    if (registry != null && registry.hasCopyDropMarks()) {
      out = _stripInlineAttrs(out, dropAttr);
    }
    return out;
  }

  // Assemble flat Block list under a fresh document root.
  final rootId = alloc.allocate();
  final flatBlocks = <Block>[];
  final topIds = topEntries.map((e) => e.rootId).toList();

  flatBlocks.add(Block(
    id: rootId,
    type: 'document',
    firstChildId: topIds.isNotEmpty ? topIds.first : null,
    lastChildId: topIds.isNotEmpty ? topIds.last : null,
  ));

  for (var i = 0; i < topEntries.length; i++) {
    final entry = topEntries[i];
    final prevId = i > 0 ? topIds[i - 1] : null;
    final nextId = i < topEntries.length - 1 ? topIds[i + 1] : null;
    for (final b in entry.blocks.values) {
      var sanitized = sanitize(b);
      if (sanitized.id == entry.rootId) {
        sanitized = sanitized.copyWith(
          parentId: () => rootId,
          prevSiblingId: () => prevId,
          nextSiblingId: () => nextId,
        );
      }
      flatBlocks.add(sanitized);
    }
  }

  final sanitizedEmbeds = allEmbedContents.map(sanitize).toList();

  return buildStateFromBlocks(BuildStateFromBlocksArgs(
    rootId: rootId,
    blocks: flatBlocks,
    embedContents: sanitizedEmbeds.isNotEmpty ? sanitizedEmbeds : null,
    listDefs: usedListDefs.isNotEmpty ? usedListDefs : null,
    suggestions: suggestionRecords.isNotEmpty ? suggestionRecords : null,
  ));
}

class _TopEntry {
  final BlockId rootId;
  final Map<BlockId, Block> blocks;

  const _TopEntry({required this.rootId, required this.blocks});
}

void _collectFromAncestor(
  Document document,
  BlockId ancestorId,
  Position startPos,
  Position endPos,
  IdAllocator alloc,
  List<_TopEntry> topEntries,
  List<Block> allEmbedContents,
  Map<String, ListDef> allListDefs,
  Map<String, ListDef> usedListDefs,
  Set<String> seenSuggestions,
  List<SuggestionRecord> suggestionRecords,
) {
  final ancestor = resolveBlock(document, ancestorId)?.block;
  if (ancestor == null) return;

  final startBlock = resolveBlock(document, startPos.blockId)?.block;
  final endBlock = resolveBlock(document, endPos.blockId)?.block;
  if (startBlock == null || endBlock == null) return;

  final startAncestors =
      ancestorChain(document, startBlock).map((b) => b.id).toSet();
  final endAncestors =
      ancestorChain(document, endBlock).map((b) => b.id).toSet();

  var childId = ancestor.firstChildId;
  var started = false;

  while (childId != null) {
    final child = resolveBlock(document, childId)?.block;
    if (child == null) break;
    final nextId = child.nextSiblingId;

    final containsStart = startAncestors.contains(child.id);
    final containsEnd = endAncestors.contains(child.id);

    if (!started && !containsStart) {
      childId = nextId;
      continue;
    }

    if (containsStart && containsEnd) {
      if (child.id == startPos.blockId && child.id == endPos.blockId) {
        if (child.inlineContent != null) {
          _extractPartialLeaf(
            document,
            child,
            startPos.offset,
            endPos.offset,
            alloc,
            topEntries,
            allEmbedContents,
            allListDefs,
            usedListDefs,
            seenSuggestions,
            suggestionRecords,
          );
        } else {
          _cloneWholeSubtree(
            document,
            child.id,
            alloc,
            topEntries,
            allEmbedContents,
            allListDefs,
            usedListDefs,
            seenSuggestions,
            suggestionRecords,
          );
        }
      } else if (_isSubtreeFullyCovered(document, child, startPos, endPos)) {
        _cloneWholeSubtree(
          document,
          child.id,
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      } else {
        _collectFromAncestor(
          document,
          child.id,
          startPos,
          endPos,
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      }
      return;
    }

    if (containsStart) {
      started = true;
      if (child.id == startPos.blockId) {
        if (child.inlineContent != null) {
          final len = inlineContentLength(child.inlineContent!);
          if (startPos.offset == 0) {
            _cloneWholeSubtree(
              document,
              child.id,
              alloc,
              topEntries,
              allEmbedContents,
              allListDefs,
              usedListDefs,
              seenSuggestions,
              suggestionRecords,
            );
          } else {
            _extractPartialLeaf(
              document,
              child,
              startPos.offset,
              len,
              alloc,
              topEntries,
              allEmbedContents,
              allListDefs,
              usedListDefs,
              seenSuggestions,
              suggestionRecords,
            );
          }
        } else {
          _cloneWholeSubtree(
            document,
            child.id,
            alloc,
            topEntries,
            allEmbedContents,
            allListDefs,
            usedListDefs,
            seenSuggestions,
            suggestionRecords,
          );
        }
      } else if (_isSubtreeStartFullyCovered(document, child, startPos)) {
        _cloneWholeSubtree(
          document,
          child.id,
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      } else {
        _collectFromAncestor(
          document,
          child.id,
          startPos,
          Position(
            blockId: lastLeafBlock(document, child).id,
            offset: _leafLength(lastLeafBlock(document, child)),
          ),
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      }
      childId = nextId;
      continue;
    }

    if (containsEnd) {
      if (child.id == endPos.blockId) {
        if (child.inlineContent != null) {
          final len = inlineContentLength(child.inlineContent!);
          if (endPos.offset == len) {
            _cloneWholeSubtree(
              document,
              child.id,
              alloc,
              topEntries,
              allEmbedContents,
              allListDefs,
              usedListDefs,
              seenSuggestions,
              suggestionRecords,
            );
          } else {
            _extractPartialLeaf(
              document,
              child,
              0,
              endPos.offset,
              alloc,
              topEntries,
              allEmbedContents,
              allListDefs,
              usedListDefs,
              seenSuggestions,
              suggestionRecords,
            );
          }
        } else {
          _cloneWholeSubtree(
            document,
            child.id,
            alloc,
            topEntries,
            allEmbedContents,
            allListDefs,
            usedListDefs,
            seenSuggestions,
            suggestionRecords,
          );
        }
      } else if (_isSubtreeEndFullyCovered(document, child, endPos)) {
        _cloneWholeSubtree(
          document,
          child.id,
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      } else {
        _collectFromAncestor(
          document,
          child.id,
          Position(blockId: firstLeafBlock(document, child).id, offset: 0),
          endPos,
          alloc,
          topEntries,
          allEmbedContents,
          allListDefs,
          usedListDefs,
          seenSuggestions,
          suggestionRecords,
        );
      }
      return;
    }

    // Strictly between start and end: clone whole subtree!
    _cloneWholeSubtree(
      document,
      child.id,
      alloc,
      topEntries,
      allEmbedContents,
      allListDefs,
      usedListDefs,
      seenSuggestions,
      suggestionRecords,
    );
    childId = nextId;
  }
}

int _leafLength(Block b) =>
    b.inlineContent == null ? 0 : inlineContentLength(b.inlineContent!);

bool _isSubtreeStartFullyCovered(Document doc, Block sub, Position startPos) {
  if (sub.type == 'section') return false;
  final first = firstLeafBlock(doc, sub);
  return first.id == startPos.blockId && startPos.offset == 0;
}

bool _isSubtreeEndFullyCovered(Document doc, Block sub, Position endPos) {
  if (sub.type == 'section') return false;
  final last = lastLeafBlock(doc, sub);
  return last.id == endPos.blockId && endPos.offset == _leafLength(last);
}

bool _isSubtreeFullyCovered(
  Document doc,
  Block sub,
  Position startPos,
  Position endPos,
) =>
    _isSubtreeStartFullyCovered(doc, sub, startPos) &&
    _isSubtreeEndFullyCovered(doc, sub, endPos);

void _cloneWholeSubtree(
  Document document,
  BlockId rootId,
  IdAllocator alloc,
  List<_TopEntry> topEntries,
  List<Block> allEmbedContents,
  Map<String, ListDef> allListDefs,
  Map<String, ListDef> usedListDefs,
  Set<String> seenSuggestions,
  List<SuggestionRecord> suggestionRecords,
) {
  final cloned = clonePastedSubtree(
    document,
    rootId,
    alloc,
    destinationDocument: document,
    pasteRule: false,
  );
  topEntries.add(_TopEntry(rootId: cloned.rootId, blocks: cloned.blocks));
  allEmbedContents.addAll(cloned.embedContents.values);
  for (final b in [...cloned.blocks.values, ...cloned.embedContents.values]) {
    _collectSideTables(
      document,
      b,
      allListDefs,
      usedListDefs,
      seenSuggestions,
      suggestionRecords,
    );
  }
}

void _extractPartialLeaf(
  Document document,
  Block leaf,
  int startOffset,
  int endOffset,
  IdAllocator alloc,
  List<_TopEntry> topEntries,
  List<Block> allEmbedContents,
  Map<String, ListDef> allListDefs,
  Map<String, ListDef> usedListDefs,
  Set<String> seenSuggestions,
  List<SuggestionRecord> suggestionRecords,
) {
  final content = leaf.inlineContent ?? InlineContent.empty;
  final (_, afterStart) = splitInlineContentAtOffset(content, startOffset);
  final sliceLen = (endOffset - startOffset)
      .clamp(0, inlineContentLength(InlineContent(afterStart)));
  final (rawSlice, _) =
      splitInlineContentAtOffset(InlineContent(afterStart), sliceLen);

  final items = <InlineItem>[];
  for (final item in rawSlice) {
    if (item is EmbedItem) {
      if (item.embedType == commentStartEmbedType ||
          item.embedType == commentEndEmbedType) {
        continue;
      }
      final ref = item.properties['contentBlockId'];
      if (ref is String) {
        final clonedEmbed = _cloneEmbedContentSubtree(
          document,
          BlockId(ref),
          alloc,
        );
        if (clonedEmbed != null) {
          allEmbedContents.addAll(clonedEmbed.blocks.values);
          final nextProps = Map<String, dynamic>.of(item.properties);
          nextProps['contentBlockId'] = clonedEmbed.rootId.value;
          items.add(EmbedItem(
            embedType: item.embedType,
            attrs: item.attrs,
            properties: Map<String, dynamic>.unmodifiable(nextProps),
          ));
          continue;
        }
      }
    }
    items.add(item);
  }

  final newId = alloc.allocate();
  final newBlock = Block(
    id: newId,
    type: leaf.type,
    attrs: leaf.attrs,
    inlineContent: InlineContent(mergeAdjacentTextItems(items)),
    markAttrs: leaf.markAttrs,
  );
  topEntries.add(_TopEntry(rootId: newId, blocks: {newId: newBlock}));
  _collectSideTables(
    document,
    newBlock,
    allListDefs,
    usedListDefs,
    seenSuggestions,
    suggestionRecords,
  );
}

({BlockId rootId, Map<BlockId, Block> blocks})? _cloneEmbedContentSubtree(
  Document document,
  BlockId embedRootId,
  IdAllocator alloc,
) {
  final root = getEmbedContent(document, embedRootId);
  if (root == null) return null;
  final ids = <BlockId>{};
  void walk(BlockId id) {
    if (!ids.add(id)) return;
    final b = getEmbedContent(document, id);
    if (b == null) return;
    var c = b.firstChildId;
    while (c != null) {
      walk(c);
      c = getEmbedContent(document, c)?.nextSiblingId;
    }
  }

  walk(embedRootId);
  final idMap = {for (final id in ids) id: alloc.allocate()};
  final out = <BlockId, Block>{};
  for (final oldId in ids) {
    final b = getEmbedContent(document, oldId)!;
    final newId = idMap[oldId]!;
    out[newId] = Block(
      id: newId,
      type: b.type,
      attrs: b.attrs,
      parentId: b.parentId == null ? null : idMap[b.parentId!],
      prevSiblingId: b.prevSiblingId == null ? null : idMap[b.prevSiblingId!],
      nextSiblingId: b.nextSiblingId == null ? null : idMap[b.nextSiblingId!],
      firstChildId: b.firstChildId == null ? null : idMap[b.firstChildId!],
      lastChildId: b.lastChildId == null ? null : idMap[b.lastChildId!],
      inlineContent: b.inlineContent,
      markAttrs: b.markAttrs,
    );
  }
  return (rootId: idMap[embedRootId]!, blocks: out);
}

void _collectSideTables(
  Document document,
  Block b,
  Map<String, ListDef> allListDefs,
  Map<String, ListDef> usedListDefs,
  Set<String> seenSuggestions,
  List<SuggestionRecord> suggestionRecords,
) {
  final listId = b.attrs['listId'];
  if (listId is String && allListDefs.containsKey(listId)) {
    usedListDefs[listId] = allListDefs[listId]!;
  }
  for (final item in b.inlineContent?.items ?? const <InlineItem>[]) {
    for (final sid in suggestionIdsOnInlineItem(item)) {
      if (seenSuggestions.add(sid.value)) {
        final rec = readSuggestionRecord(document.doc, sid);
        if (rec != null) suggestionRecords.add(rec);
      }
    }
  }
}

Block _withoutUncoveredBookmarks(Block block, Set<String> covered) {
  final items = block.inlineContent?.items;
  if (items == null) return block;
  final keep = <InlineItem>[];
  var dropped = false;
  for (final it in items) {
    final id = bookmarkIdOf(it);
    if (id != null && !covered.contains(id)) {
      dropped = true;
      continue;
    }
    keep.add(it);
  }
  if (!dropped) return block;
  return block.copyWith(
    inlineContent: () => InlineContent(mergeAdjacentTextItems(keep)),
  );
}

Block _stripInlineAttrs(Block block, bool Function(String) drop) {
  final content = block.inlineContent;
  if (content == null) return block;
  var changed = false;
  final nextItems = <InlineItem>[];
  for (final item in content.items) {
    if (!item.attrs.keys.any(drop)) {
      nextItems.add(item);
      continue;
    }
    changed = true;
    final nextAttrs = <String, dynamic>{
      for (final e in item.attrs.entries)
        if (!drop(e.key)) e.key: e.value,
    };
    if (item is TextItem) {
      nextItems.add(TextItem(text: item.text, attrs: nextAttrs));
    } else if (item is EmbedItem) {
      nextItems.add(EmbedItem(
        embedType: item.embedType,
        attrs: nextAttrs,
        properties: item.properties,
      ));
    }
  }
  if (!changed) return block;
  return block.copyWith(
    inlineContent: () => InlineContent(mergeAdjacentTextItems(nextItems)),
  );
}
