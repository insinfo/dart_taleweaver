/// Insert a fragment Document into a destination Document at a Selection.
///
/// Port of `ops/insert-fragment.ts`.
library;

import '../attrs.dart';
import '../block.dart';
import '../block_compare.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../block_traversal.dart';
import '../clone_pasted_subtree.dart';
import '../inline_content.dart';
import '../list_defs.dart';
import '../mark_attrs.dart';
import '../state.dart';
import '../suggestions.dart';
import '../tw_doc.dart';
import 'delete_range.dart';
import 'insert_footnote.dart' show footnoteAnchorEmbedType;
import 'split_block.dart';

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

/// A top-level fragment item: a leaf (its re-keyed items) or a container
/// (its whole cloned subtree).
sealed class _Item {
  const _Item();
}

class _Leaf extends _Item {
  final String type;
  final Map<String, dynamic> attrs;
  final List<InlineItem> items;
  final ReadonlyAttrs? markAttrs;

  const _Leaf({
    required this.type,
    required this.attrs,
    required this.items,
    this.markAttrs,
  });

  _Leaf copyWith({Map<String, dynamic>? attrs, List<InlineItem>? items}) =>
      _Leaf(
        type: type,
        attrs: attrs ?? this.attrs,
        items: items ?? this.items,
        markAttrs: markAttrs,
      );
}

class _Container extends _Item {
  final ClonedSubtree cloned;

  const _Container(this.cloned);
}

/// Insert [fragment] into [document] at [selection] in DIRECT mode (port of
/// `insertFragment`).
///
/// - Cross-context selection → identity no-op.
/// - Non-collapsed selection → [deleteRange] first; the caret is the seam it
///   leaves ([deleteRangeSeam]).
/// - Empty fragment → identity no-op.
/// - One top-level leaf → inline merge at the caret.
/// - Otherwise the caret block is split (Word: the HEAD takes the new id, the
///   caret block keeps its id as the suffix); the first leaf merges into the
///   head, the last leaf prepends to the suffix, and the middle items
///   (containers + leaves) are spliced between them. At offset 0 with no
///   leading leaf (or at the end with no trailing leaf) the split is skipped.
/// - A table pasted inside a table cell is flattened to its cell leaves; list
///   levels are re-based onto the caret's level; footnote anchors are
///   stripped when pasting into an embed body; an empty caret block at
///   offset 0 adopts the first leaf's type + attrs.
/// - Fragment `listDefs` and suggestion records are copied under fresh ids.
InsertFragmentResult insertFragment(
  Document document,
  Span selection,
  Document fragment, {
  IdAllocator? allocator,
}) {
  final alloc = allocator ?? productionAllocator;

  // Step 1: cross-context guard → identity no-op.
  if (selectionContextOf(document, selection.anchor.blockId) !=
      selectionContextOf(document, selection.focus.blockId)) {
    return InsertFragmentResult(
        state: document, dirtyIds: {}, endPosition: selection.focus);
  }

  // Step 2: non-collapsed → deleteRange; caret = the seam.
  var currentDoc = document;
  final dirtyIds = <BlockId>{};
  var caret = selection.focus;

  if (!isCollapsed(selection)) {
    final seam = deleteRangeSeam(document, selection);
    if (seam == null) {
      return InsertFragmentResult(
          state: document, dirtyIds: {}, endPosition: selection.focus);
    }
    final delRes = deleteRange(currentDoc, selection);
    currentDoc = delRes.document;
    dirtyIds.addAll(delRes.dirtyIds);
    caret = seam;
  }

  // Step 3: clone every top-level block of the fragment.
  final topIds = topLevelBlockIds(fragment);
  final sugRemap = _buildSuggestionIdRemap(fragment, alloc);
  final clonedEmbedContents = <BlockId, Block>{};
  var items = <_Item>[];
  for (final topId in topIds) {
    final raw = clonePastedSubtree(
      fragment,
      topId,
      alloc,
      destinationDocument: currentDoc,
      pasteRule: true,
    );
    final cloned = _rewriteClonedSuggestionIds(raw, sugRemap.idMap);
    final root = cloned.blocks[cloned.rootId];
    if (root == null) {
      throw StateError('insertFragment: cloned root "${cloned.rootId}" '
          'missing from clone result');
    }
    clonedEmbedContents.addAll(cloned.embedContents);
    if (root.inlineContent != null && root.firstChildId == null) {
      items.add(_Leaf(
        type: root.type,
        attrs: Map<String, dynamic>.of(root.attrs),
        items: root.inlineContent!.items,
        markAttrs: root.markAttrs,
      ));
    } else {
      items.add(_Container(cloned));
    }
  }

  final fragListDefs = getListDefsForState(fragment);
  final listIdMap = <String, String>{
    for (final oldListId in fragListDefs.keys)
      oldListId: alloc.allocate().value,
  };

  if (items.isEmpty) {
    return InsertFragmentResult(
        state: document, dirtyIds: {}, endPosition: caret);
  }

  final caretBlockId = caret.blockId;
  final caretOffset = caret.offset;
  final caretResolved = resolveBlock(currentDoc, caretBlockId);
  if (caretResolved == null) {
    throw StateError('insertFragment: caret block "$caretBlockId" not found');
  }
  final caretBlock = caretResolved.block;
  final kind = caretResolved.kind;
  if (caretBlock.inlineContent == null) {
    throw StateError('insertFragment: caret block "$caretBlockId" has no '
        'inlineContent (container?)');
  }

  // Remap listIds in leaf attrs.
  items = [
    for (final item in items)
      if (item is _Leaf &&
          item.attrs['listId'] is String &&
          listIdMap.containsKey(item.attrs['listId']))
        item.copyWith(attrs: {
          ...item.attrs,
          'listId': listIdMap[item.attrs['listId']]!,
        })
      else
        item,
  ];

  // Table-into-cell flatten: no nested tables.
  if (ancestorChain(currentDoc, caretBlock)
      .any((b) => b.type == 'table-cell')) {
    items = [
      for (final item in items)
        if (item is _Container &&
            item.cloned.blocks[item.cloned.rootId]?.type == 'table')
          ..._flattenClonedTableToLeaves(item.cloned)
        else
          item,
    ];
  }

  // List-level rebasing onto the caret's level.
  {
    int levelOf(Map<String, dynamic> attrs) {
      final l = attrs['listLevel'];
      return l is num ? l.toInt() : 0;
    }

    final targetLevel =
        caretBlock.type == 'list-item' ? levelOf(caretBlock.attrs) : 0;
    int? minLevel;
    for (final item in items) {
      if (item is _Leaf && item.type == 'list-item') {
        final l = levelOf(item.attrs);
        if (minLevel == null || l < minLevel) minLevel = l;
      }
    }
    if (minLevel != null && targetLevel - minLevel != 0) {
      final shift = targetLevel - minLevel;
      items = [
        for (final item in items)
          if (item is _Leaf && item.type == 'list-item')
            item.copyWith(attrs: {
              ...item.attrs,
              'listLevel': levelOf(item.attrs) + shift,
            })
          else
            item,
      ];
    }
  }

  // Footnote-in-footnote stripping.
  if (kind == ResolvedBlockKind.embed) {
    items = [
      for (final item in items)
        if (item is _Leaf)
          item.copyWith(
              items: item.items
                  .where((it) => !(it is EmbedItem &&
                      it.embedType == footnoteAnchorEmbedType))
                  .toList())
        else
          item,
    ];
  }

  void writeSideTables(TwDoc doc) {
    _writeEmbedContents(doc, clonedEmbedContents);
    _transferSideTables(doc, fragListDefs, listIdMap, sugRemap, alloc);
  }

  final caretContent = caretBlock.inlineContent!;
  final first = items.first;
  final shouldAdoptType =
      caretContent.items.isEmpty && caretOffset == 0 && first is _Leaf;

  late Position endPosition;
  late OperationResult res;

  if (items.length == 1 && first is _Leaf) {
    // ── Single leaf: inline merge at the caret offset.
    final insertedLength = inlineContentLength(InlineContent(first.items));
    res = applyOperation(currentDoc, (doc) {
      writeSideTables(doc);
      if (shouldAdoptType) {
        _writeTypeAndAttrs(doc, caretBlockId, kind, first.type, first.attrs);
      }
      _insertItemsLive(doc, caretBlockId, kind, caretOffset, first.items);
    });
    endPosition =
        Position(blockId: caretBlockId, offset: caretOffset + insertedLength);
  } else {
    // ── Multi-item: split-merge.
    final parentId = caretBlock.parentId;
    if (parentId == null) {
      throw StateError('insertFragment: caret block has no parent (root)');
    }
    final last = items.last;
    final firstLeaf = first is _Leaf ? first : null;
    final lastLeaf = last is _Leaf ? last : null;
    final totalLen = inlineContentLength(caretContent);
    final skipAtStart = caretOffset == 0 && firstLeaf == null;
    final skipAtEnd = caretOffset == totalLen && lastLeaf == null;

    final middleItems = items.sublist(firstLeaf != null ? 1 : 0,
        lastLeaf != null ? items.length - 1 : items.length);
    final middle = <_Node>[
      for (final item in middleItems)
        switch (item) {
          _Container(:final cloned) =>
            _Node(rootId: cloned.rootId, blocks: cloned.blocks),
          _Leaf() => _leafNode(alloc.allocate(), item),
        }
    ];
    int lenOf(_Leaf? l) =>
        l == null ? 0 : inlineContentLength(InlineContent(l.items));
    final (prefixItems, _) =
        splitInlineContentAtOffset(caretContent, caretOffset);
    final prefixLength = inlineContentLength(InlineContent(prefixItems));

    if (!skipAtStart && !skipAtEnd) {
      // Split (Word): the HEAD takes the new id; the caret block is the suffix.
      final splitPlan = planSplitBlockAtPosition(currentDoc, caret, alloc);
      final prefixId = splitPlan.newBlockId;
      res = applyOperation(currentDoc, (doc) {
        writeSideTables(doc);
        splitBlockAtPositionInTx(doc, splitPlan);
        if (shouldAdoptType && firstLeaf != null) {
          _writeTypeAndAttrs(
              doc, prefixId, kind, firstLeaf.type, firstLeaf.attrs);
        }
        if (firstLeaf != null) {
          _insertItemsLive(doc, prefixId, kind, prefixLength, firstLeaf.items);
          // The head's ¶ is the pasted first paragraph's closed ¶.
          _writeTypedMarkAttrs(
              doc, prefixId, kind, firstLeaf.markAttrs ?? const {});
        }
        _insertChildrenInTx(doc, parentId, prefixId, middle, kind);
        if (lastLeaf != null) {
          _insertItemsLive(doc, caretBlockId, kind, 0, lastLeaf.items);
        }
      });
      endPosition = Position(blockId: caretBlockId, offset: lenOf(lastLeaf));
    } else {
      // Skip-split: the caret block stays; middle items go before it
      // (offset 0) or after it (end).
      final anchorId = skipAtStart ? caretBlock.prevSiblingId : caretBlockId;
      final mergeLeaf = skipAtStart ? lastLeaf : (skipAtEnd ? firstLeaf : null);
      res = applyOperation(currentDoc, (doc) {
        writeSideTables(doc);
        if (shouldAdoptType && skipAtEnd && firstLeaf != null) {
          _writeTypeAndAttrs(
              doc, caretBlockId, kind, firstLeaf.type, firstLeaf.attrs);
        }
        _insertChildrenInTx(doc, parentId, anchorId, middle, kind);
        if (mergeLeaf != null) {
          _insertItemsLive(doc, caretBlockId, kind,
              skipAtStart ? 0 : prefixLength, mergeLeaf.items);
        }
      });
      endPosition = Position(
        blockId: caretBlockId,
        offset: skipAtStart ? lenOf(lastLeaf) : prefixLength + lenOf(firstLeaf),
      );
    }
  }

  dirtyIds.addAll(res.dirtyIds);
  return InsertFragmentResult(
    state: res.document,
    dirtyIds: dirtyIds,
    endPosition: endPosition,
  );
}

// ---------------------------------------------------------------------------
// Splice helpers
// ---------------------------------------------------------------------------

/// A subtree to splice in: its root id and every block of it (fresh ids).
class _Node {
  final BlockId rootId;
  final Map<BlockId, Block> blocks;

  const _Node({required this.rootId, required this.blocks});
}

_Node _leafNode(BlockId id, _Leaf leaf) => _Node(rootId: id, blocks: {
      id: Block(
        id: id,
        type: leaf.type,
        attrs: Map<String, dynamic>.unmodifiable(leaf.attrs),
        inlineContent: InlineContent(leaf.items),
        markAttrs: leaf.markAttrs,
      ),
    });

/// Port of `insertChildren` (flow-ops): splice [nodes] under [parentId]
/// after [afterId] (null → as the first children), in order.
void _insertChildrenInTx(
  TwDoc doc,
  BlockId parentId,
  BlockId? afterId,
  List<_Node> nodes,
  ResolvedBlockKind kind,
) {
  if (nodes.isEmpty) return;
  final parentMap = _mapFor(doc, parentId, kind)!;
  final String? nextRaw = afterId == null
      ? parentMap[BlockFields.firstChildId] as String?
      : _mapFor(doc, afterId, kind)![BlockFields.nextSiblingId] as String?;
  final nextId = nextRaw == null ? null : BlockId(nextRaw);

  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    final prev = i == 0 ? afterId : nodes[i - 1].rootId;
    final next = i == nodes.length - 1 ? nextId : nodes[i + 1].rootId;
    for (final b in node.blocks.values) {
      var toWrite = b;
      if (b.id == node.rootId) {
        toWrite = b.copyWith(
          parentId: () => parentId,
          prevSiblingId: () => prev,
          nextSiblingId: () => next,
        );
      }
      _writeBlockInTree(doc, toWrite, kind);
      doc.markDirty(b.id.value);
    }
  }

  final firstId = nodes.first.rootId.value;
  final lastId = nodes.last.rootId.value;
  if (afterId == null) {
    parentMap[BlockFields.firstChildId] = firstId;
    doc.markDirty(parentId.value);
  } else {
    _mapFor(doc, afterId, kind)![BlockFields.nextSiblingId] = firstId;
    doc.markDirty(afterId.value);
  }
  if (nextId == null) {
    parentMap[BlockFields.lastChildId] = lastId;
    doc.markDirty(parentId.value);
  } else {
    _mapFor(doc, nextId, kind)![BlockFields.prevSiblingId] = lastId;
    doc.markDirty(nextId.value);
  }
}

/// Splice [items] into the LIVE inline content of [id] at [offset].
void _insertItemsLive(
  TwDoc doc,
  BlockId id,
  ResolvedBlockKind kind,
  int offset,
  List<InlineItem> items,
) {
  final map = _mapFor(doc, id, kind);
  if (map == null) return;
  final live = map[BlockFields.inlineContent] as InlineContent? ??
      const InlineContent([]);
  final (left, right) = splitInlineContentAtOffset(live, offset);
  map[BlockFields.inlineContent] =
      InlineContent(mergeAdjacentTextItems([...left, ...items, ...right]));
  doc.markDirty(id.value);
}

void _writeTypeAndAttrs(
  TwDoc doc,
  BlockId id,
  ResolvedBlockKind kind,
  String type,
  Map<String, dynamic> attrs,
) {
  final map = _mapFor(doc, id, kind);
  if (map == null) {
    throw StateError('type: block "$id" not found');
  }
  map[BlockFields.type] = type;
  map[BlockFields.attrs] = Map<String, dynamic>.of(attrs);
  doc.markDirty(id.value);
}

/// Port of `writeTypedMarkAttrs`: the ¶'s `markAttrs` become exactly the
/// inclusive subset of [runAttrs]; nothing is written without a bound attr
/// registry or when unchanged.
void _writeTypedMarkAttrs(
  TwDoc doc,
  BlockId id,
  ResolvedBlockKind kind,
  ReadonlyAttrs runAttrs,
) {
  final isInclusive = inclusiveKeysOf(doc);
  if (isInclusive == null) return;
  final map = _mapFor(doc, id, kind);
  if (map == null) return;
  final next = markAttrsOfRun(runAttrs, isInclusive);
  final raw = map[BlockFields.markAttrs];
  final current =
      raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
  if (attrsEqual(current, next)) return;
  if (next.isEmpty) {
    map.remove(BlockFields.markAttrs);
  } else {
    map[BlockFields.markAttrs] = Map<String, dynamic>.of(next);
  }
  doc.markDirty(id.value);
}

/// The leaf blocks of every cell of a cloned table, in document order.
List<_Leaf> _flattenClonedTableToLeaves(ClonedSubtree cloned) {
  final out = <_Leaf>[];
  void visit(BlockId parentId) {
    var childId = cloned.blocks[parentId]?.firstChildId;
    while (childId != null) {
      final b = cloned.blocks[childId];
      if (b == null) break;
      if (b.inlineContent != null && b.firstChildId == null) {
        out.add(_Leaf(
          type: b.type,
          attrs: Map<String, dynamic>.of(b.attrs),
          items: b.inlineContent!.items,
        ));
      } else if (b.firstChildId != null) {
        visit(childId);
      }
      childId = b.nextSiblingId;
    }
  }

  visit(cloned.rootId);
  return out;
}

ClonedSubtree _rewriteClonedSuggestionIds(
  ClonedSubtree cloned,
  Map<SuggestionId, SuggestionId> idMap,
) {
  if (idMap.isEmpty) return cloned;
  Block rewrite(Block b) => b.inlineContent == null
      ? b
      : b.copyWith(
          inlineContent: () => InlineContent(
              _rewriteItemSuggestionIds(b.inlineContent!.items, idMap)));
  return ClonedSubtree(
    rootId: cloned.rootId,
    blocks: {for (final e in cloned.blocks.entries) e.key: rewrite(e.value)},
    embedContents: {
      for (final e in cloned.embedContents.entries) e.key: rewrite(e.value)
    },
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
        order: rec.order,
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
