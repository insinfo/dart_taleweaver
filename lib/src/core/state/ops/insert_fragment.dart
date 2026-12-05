/// Insert a fragment Document into a destination Document at a Selection.
///
/// Port of `ops/insert-fragment.ts`.
library;

import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../block_traversal.dart';
import '../clone_pasted_subtree.dart';
import '../inline_content.dart';
import '../list_defs.dart';
import '../state.dart';
import '../suggestions.dart';
import '../tw_doc.dart';
import 'delete_range.dart';

/// Result of [insertFragment]: standard [OperationResult] plus the caret landing
/// [endPosition].
class InsertFragmentResult extends OperationResult {
  final Position endPosition;

  const InsertFragmentResult({
    required super.state,
    required super.dirtyIds,
    required this.endPosition,
  });
}

/// Insert [fragment] into [document] at [selection].
///
/// - If [selection] is non-collapsed, deletes the selected range first.
/// - Re-keys all suggestion IDs and suggestion groups in [fragment].
/// - Remaps `listId`s and copies `listDefs` from [fragment].
/// - Clones all blocks and `embedContents` with fresh [BlockId]s (applying
///   Word's duplicate-bookmark paste rule).
/// - Handles single-leaf inline paste, multi-block paste, and container/table
///   paste across all three trees (main, embed, template).
InsertFragmentResult insertFragment(
  Document document,
  Span selection,
  Document fragment, {
  IdAllocator? allocator,
}) {
  final alloc = allocator ?? productionAllocator;

  // 1. Delete non-collapsed selection first.
  var currentDoc = document;
  final dirtyIds = <BlockId>{};
  var caret = selection.anchor;

  if (!isCollapsed(selection)) {
    final seam = deleteRangeSeam(currentDoc, selection);
    final delRes = deleteRange(currentDoc, selection);
    currentDoc = delRes.document;
    dirtyIds.addAll(delRes.dirtyIds);
    caret = seam ?? selection.anchor;
  }

  final topIds = topLevelBlockIds(fragment);
  if (topIds.isEmpty) {
    return InsertFragmentResult(
      state: currentDoc,
      dirtyIds: dirtyIds,
      endPosition: caret,
    );
  }

  final targetResolved = resolveBlock(currentDoc, caret.blockId);
  if (targetResolved == null) {
    throw StateError(
        'insertFragment: target block "${caret.blockId}" not found');
  }
  final targetBlock = targetResolved.block;
  final targetKind = targetResolved.kind;
  if (targetBlock.inlineContent == null) {
    throw StateError(
        'insertFragment: target block "${caret.blockId}" is not a leaf');
  }

  // 2. Build fresh suggestion-id remap and list-id remap.
  final sugRemap = _buildSuggestionIdRemap(fragment, alloc);
  final fragListDefs = getListDefsForState(fragment);
  final listIdMap = <String, String>{
    for (final oldListId in fragListDefs.keys)
      oldListId: alloc.allocate().value,
  };

  // 3. Clone every top-level subtree from fragment with fresh BlockIds.
  final clonedSubtrees = <ClonedSubtree>[];
  for (final topId in topIds) {
    clonedSubtrees.add(clonePastedSubtree(
      fragment,
      topId,
      alloc,
      destinationDocument: currentDoc,
      pasteRule: true,
    ));
  }

  Block rewriteBlock(Block b) {
    var out = b;
    if (out.inlineContent != null && sugRemap.idMap.isNotEmpty) {
      final rewritten =
          _rewriteItemSuggestionIds(out.inlineContent!.items, sugRemap.idMap);
      out = out.copyWith(inlineContent: () => InlineContent(rewritten));
    }
    final oldListId = out.attrs['listId'];
    if (oldListId is String && listIdMap.containsKey(oldListId)) {
      final nextAttrs = Map<String, dynamic>.of(out.attrs);
      nextAttrs['listId'] = listIdMap[oldListId]!;
      out = out.copyWith(attrs: Map<String, dynamic>.unmodifiable(nextAttrs));
    }
    return out;
  }

  final rewrittenSubtrees = clonedSubtrees
      .map((s) => ClonedSubtree(
            rootId: s.rootId,
            blocks: {
              for (final e in s.blocks.entries) e.key: rewriteBlock(e.value),
            },
            embedContents: {
              for (final e in s.embedContents.entries)
                e.key: rewriteBlock(e.value),
            },
          ))
      .toList();

  // 4. Arm 1: Single inline-bearing leaf fragment → splice inline into target.
  final firstRoot =
      rewrittenSubtrees.first.blocks[rewrittenSubtrees.first.rootId]!;
  if (rewrittenSubtrees.length == 1 && firstRoot.inlineContent != null) {
    final insertItems = firstRoot.inlineContent!.items;
    final insertLen = inlineContentLength(firstRoot.inlineContent!);
    final targetContent = targetBlock.inlineContent!;
    final targetLen = inlineContentLength(targetContent);
    final safeOffset = caret.offset.clamp(0, targetLen);
    final (left, right) = splitInlineContentAtOffset(targetContent, safeOffset);
    final merged = mergeAdjacentTextItems([...left, ...insertItems, ...right]);

    final res = applyOperation(currentDoc, (doc) {
      _transferSideTables(doc, fragListDefs, listIdMap, sugRemap, alloc);
      _writeEmbedContents(doc, rewrittenSubtrees.first.embedContents);
      final map = _mapFor(doc, targetBlock.id, targetKind);
      if (map != null) {
        map[BlockFields.inlineContent] = InlineContent(merged);
        if (targetLen == 0 && firstRoot.type != 'paragraph') {
          map[BlockFields.type] = firstRoot.type;
          if (firstRoot.attrs.isNotEmpty) {
            map[BlockFields.attrs] = Map<String, dynamic>.of(firstRoot.attrs);
          }
        }
        doc.markDirty(targetBlock.id.value);
      }
    });
    dirtyIds.addAll(res.dirtyIds);
    return InsertFragmentResult(
      state: res.document,
      dirtyIds: dirtyIds,
      endPosition:
          Position(blockId: targetBlock.id, offset: safeOffset + insertLen),
    );
  }

  // 5. Arm 2: Multi-block or container/object fragment.
  final targetContent = targetBlock.inlineContent!;
  final targetLen = inlineContentLength(targetContent);
  final safeOffset = caret.offset.clamp(0, targetLen);
  final (prefixItems, suffixItems) =
      splitInlineContentAtOffset(targetContent, safeOffset);

  final parentId = targetBlock.parentId;
  if (parentId == null) {
    throw StateError('insertFragment: target block has no parent');
  }

  late Position endPosition;

  final res = applyOperation(currentDoc, (doc) {
    _transferSideTables(doc, fragListDefs, listIdMap, sugRemap, alloc);
    for (final s in rewrittenSubtrees) {
      _writeEmbedContents(doc, s.embedContents);
    }

    // Build ordered list of sibling root IDs to sit between target's prev and next.
    final insertedRoots = <BlockId>[];
    final firstIsLeaf = firstRoot.inlineContent != null;

    var startIdx = 0;
    if (firstIsLeaf) {
      // Merge first fragment leaf into the target (prefix) block.
      final mergedFirst = mergeAdjacentTextItems([
        ...prefixItems,
        ...firstRoot.inlineContent!.items,
      ]);
      final targetMap = _mapFor(doc, targetBlock.id, targetKind)!;
      targetMap[BlockFields.inlineContent] = InlineContent(mergedFirst);
      if (prefixItems.isEmpty) {
        targetMap[BlockFields.type] = firstRoot.type;
        targetMap[BlockFields.attrs] = Map<String, dynamic>.of(firstRoot.attrs);
      }
      doc.markDirty(targetBlock.id.value);
      insertedRoots.add(targetBlock.id);
      startIdx = 1;
    } else {
      // First fragment block is a container/object: keep prefix block before it.
      final targetMap = _mapFor(doc, targetBlock.id, targetKind)!;
      targetMap[BlockFields.inlineContent] = InlineContent(prefixItems);
      doc.markDirty(targetBlock.id.value);
      insertedRoots.add(targetBlock.id);
    }

    // Write remaining subtrees.
    final lastIdx = rewrittenSubtrees.length - 1;
    for (var i = startIdx; i < rewrittenSubtrees.length; i++) {
      final sub = rewrittenSubtrees[i];
      final isLast = i == lastIdx;
      for (final b in sub.blocks.values) {
        var blockToWrite = b;
        if (isLast && b.id == sub.rootId && b.inlineContent != null) {
          final lastLen = inlineContentLength(b.inlineContent!);
          final mergedLast = mergeAdjacentTextItems([
            ...b.inlineContent!.items,
            ...suffixItems,
          ]);
          blockToWrite = b.copyWith(
            inlineContent: () => InlineContent(mergedLast),
          );
          endPosition = Position(blockId: b.id, offset: lastLen);
        }
        _writeBlockInTree(doc, blockToWrite, targetKind);
      }
      insertedRoots.add(sub.rootId);
    }

    // If the last fragment block was NOT a leaf (e.g. a table), append a tail
    // paragraph holding `suffixItems` (or place caret in it / last leaf).
    final lastSub = rewrittenSubtrees.last;
    final lastRoot = lastSub.blocks[lastSub.rootId]!;
    if (lastRoot.inlineContent == null) {
      final tailId = alloc.allocate();
      final tailBlock = Block(
        id: tailId,
        type: 'paragraph',
        attrs: const {},
        parentId: parentId,
        inlineContent: InlineContent(suffixItems),
      );
      _writeBlockInTree(doc, tailBlock, targetKind);
      insertedRoots.add(tailId);
      endPosition = Position(blockId: tailId, offset: 0);
    } else if (startIdx > lastIdx) {
      // Edge case shouldn't happen (handled by Arm 1), defensive fallback.
      endPosition = Position(blockId: targetBlock.id, offset: safeOffset);
    }

    // Link insertedRoots sibling chain between targetBlock.prevSiblingId and
    // targetBlock.nextSiblingId under parentId.
    final origPrev = targetBlock.prevSiblingId;
    final origNext = targetBlock.nextSiblingId;

    for (var i = 0; i < insertedRoots.length; i++) {
      final id = insertedRoots[i];
      final prev = i == 0 ? origPrev : insertedRoots[i - 1];
      final next =
          i == insertedRoots.length - 1 ? origNext : insertedRoots[i + 1];
      final map = _mapFor(doc, id, targetKind)!;
      map[BlockFields.parentId] = parentId.value;
      if (prev != null) {
        map[BlockFields.prevSiblingId] = prev.value;
      } else {
        map.remove(BlockFields.prevSiblingId);
      }
      if (next != null) {
        map[BlockFields.nextSiblingId] = next.value;
      } else {
        map.remove(BlockFields.nextSiblingId);
      }
      doc.markDirty(id.value);
    }

    if (origNext != null) {
      final nextMap = _mapFor(doc, origNext, targetKind);
      if (nextMap != null) {
        nextMap[BlockFields.prevSiblingId] = insertedRoots.last.value;
        doc.markDirty(origNext.value);
      }
    } else {
      final parentMap = _mapFor(doc, parentId, targetKind);
      if (parentMap != null) {
        parentMap[BlockFields.lastChildId] = insertedRoots.last.value;
        doc.markDirty(parentId.value);
      }
    }
  });

  dirtyIds.addAll(res.dirtyIds);
  return InsertFragmentResult(
    state: res.document,
    dirtyIds: dirtyIds,
    endPosition: endPosition,
  );
}

// ---------------------------------------------------------------------------
// Suggestion & side-table helpers
// ---------------------------------------------------------------------------

({Map<SuggestionId, SuggestionId> idMap, List<SuggestionRecord> records})
    _buildSuggestionIdRemap(Document fragment, IdAllocator alloc) {
  final idMap = <SuggestionId, SuggestionId>{};
  final records = <SuggestionRecord>[];
  for (final key in fragment.doc.suggestions.keys) {
    final oldId = SuggestionId(key);
    final rec = readSuggestionRecord(fragment.doc, oldId);
    if (rec == null) continue;
    idMap[oldId] = newSuggestionId(alloc);
    records.add(rec);
  }
  return (idMap: idMap, records: records);
}

List<InlineItem> _rewriteItemSuggestionIds(
  List<InlineItem> items,
  Map<SuggestionId, SuggestionId> idMap,
) {
  if (idMap.isEmpty) return items;
  return items.map((item) {
    final nextAttrs = _remapSuggestionAttrs(item.attrs, idMap);
    if (nextAttrs == null) return item;
    if (item is TextItem) {
      return TextItem(text: item.text, attrs: nextAttrs);
    }
    if (item is EmbedItem) {
      return EmbedItem(
        embedType: item.embedType,
        attrs: nextAttrs,
        properties: item.properties,
      );
    }
    return item;
  }).toList();
}

ReadonlyAttrs? _remapSuggestionAttrs(
  ReadonlyAttrs attrs,
  Map<SuggestionId, SuggestionId> idMap,
) {
  Map<String, dynamic>? out;
  for (final key in [insertionSuggestionAttr, deletionSuggestionAttr]) {
    final v = attrs[key];
    if (v is String) {
      final mapped = idMap[SuggestionId(v)];
      if (mapped != null) {
        (out ??= Map<String, dynamic>.of(attrs))[key] = mapped.value;
      }
    }
  }
  final legacyFmt = attrs[formattingSuggestionAttr];
  if (legacyFmt is String) {
    final mapped = idMap[SuggestionId(legacyFmt)];
    if (mapped != null) {
      (out ??= Map<String, dynamic>.of(attrs))[formattingSuggestionAttr] =
          mapped.value;
    }
  }
  for (final sid in formattingSuggestionIds(attrs)) {
    final mapped = idMap[sid];
    if (mapped == null) continue;
    final oldKey = formattingSuggestionKey(sid);
    if (attrs.containsKey(oldKey)) {
      final next = out ??= Map<String, dynamic>.of(attrs);
      final val = next.remove(oldKey);
      next[formattingSuggestionKey(mapped)] = val;
    }
  }
  return out == null ? null : Map<String, dynamic>.unmodifiable(out);
}

void _transferSideTables(
  TwDoc destDoc,
  Map<String, ListDef> fragListDefs,
  Map<String, String> listIdMap,
  ({
    Map<SuggestionId, SuggestionId> idMap,
    List<SuggestionRecord> records
  }) sugRemap,
  IdAllocator alloc,
) {
  for (final entry in fragListDefs.entries) {
    final newListId = listIdMap[entry.key];
    if (newListId != null) {
      writeListDefInTx(destDoc, newListId, entry.value);
    }
  }
  final groupMap = <String, String>{};
  for (final rec in sugRemap.records) {
    final newId = sugRemap.idMap[rec.id];
    if (newId == null) continue;
    String? newGroupId;
    if (rec.groupId != null) {
      newGroupId = groupMap.putIfAbsent(
        rec.groupId!,
        () => alloc.allocate().value,
      );
    }
    writeSuggestionRecordInTx(
      destDoc,
      SuggestionRecord(
        id: newId,
        kind: rec.kind,
        author: rec.author,
        createdAt: rec.createdAt,
        order: rec.order ?? nextSuggestionOrder(),
        proposedAttrs: rec.proposedAttrs,
        groupId: newGroupId,
        metadata: rec.metadata,
      ),
    );
  }
}

void _writeEmbedContents(TwDoc doc, Map<BlockId, Block> embedContents) {
  for (final b in embedContents.values) {
    doc.setEmbedContentMap(b.id.value, _encodeBlockMap(b));
  }
}

void _writeBlockInTree(TwDoc doc, Block b, ResolvedBlockKind kind) {
  final encoded = _encodeBlockMap(b);
  switch (kind) {
    case ResolvedBlockKind.main:
      doc.setBlockMap(b.id.value, encoded);
    case ResolvedBlockKind.embed:
      doc.setEmbedContentMap(b.id.value, encoded);
    case ResolvedBlockKind.template:
      doc.setTemplateContentMap(b.id.value, encoded);
  }
}

Map<String, dynamic> _encodeBlockMap(Block b) => {
      BlockFields.type: b.type,
      BlockFields.attrs: Map<String, dynamic>.of(b.attrs),
      if (b.parentId != null) BlockFields.parentId: b.parentId!.value,
      if (b.prevSiblingId != null)
        BlockFields.prevSiblingId: b.prevSiblingId!.value,
      if (b.nextSiblingId != null)
        BlockFields.nextSiblingId: b.nextSiblingId!.value,
      if (b.firstChildId != null)
        BlockFields.firstChildId: b.firstChildId!.value,
      if (b.lastChildId != null) BlockFields.lastChildId: b.lastChildId!.value,
      if (b.inlineContent != null) BlockFields.inlineContent: b.inlineContent!,
      if (b.markAttrs != null && b.markAttrs!.isNotEmpty)
        BlockFields.markAttrs: Map<String, dynamic>.of(b.markAttrs!),
    };

Map<String, dynamic>? _mapFor(TwDoc doc, BlockId id, ResolvedBlockKind kind) {
  switch (kind) {
    case ResolvedBlockKind.main:
      return doc.getBlockMap(id.value);
    case ResolvedBlockKind.embed:
      return doc.getEmbedContentMap(id.value);
    case ResolvedBlockKind.template:
      return doc.getTemplateContentMap(id.value);
  }
}
