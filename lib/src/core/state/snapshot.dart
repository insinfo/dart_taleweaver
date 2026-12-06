/// Snapshot cache — layered overlay cache of frozen Block snapshots read from TwDoc.
///
/// Port of `snapshot.ts`.
library;

import 'attrs.dart';
import 'block.dart';
import 'block_id.dart';
import 'block_schema.dart';
import 'break_tags.dart';
import 'inline_content.dart';
import 'tw_doc.dart';

/// The three top-level block trees a snapshot can come from.
enum SnapshotTreeKind { block, embedContent, templateContent }

// ---------------------------------------------------------------------------
// SnapshotCache
// ---------------------------------------------------------------------------

/// Layered per-State snapshot cache.
///
/// Each `applyOperation` pushes an overlay layer with the previous cache as
/// [base] and the transaction's `dirtyIds` as [invalidated]. Reads fall through
/// to [base] and promote hits up into visited layers, while writes never mutate
/// [base], preserving pre-mutation views on superseded [State] handles.
class SnapshotCache {
  final Map<String, Block> _blockSnapshots;
  final Map<String, Block> _embedSnapshots;
  final Map<String, Block> _templateSnapshots;

  /// Immutable set of block IDs invalidated at this layer.
  final Set<String> invalidated;

  /// Underlying cache layer for fall-through reads, or null for a root layer.
  final SnapshotCache? base;

  SnapshotCache({
    Map<String, Block>? blockSnapshots,
    Map<String, Block>? embedSnapshots,
    Map<String, Block>? templateSnapshots,
    Set<String>? invalidated,
    this.base,
  })  : _blockSnapshots = blockSnapshots ?? <String, Block>{},
        _embedSnapshots = embedSnapshots ?? <String, Block>{},
        _templateSnapshots = templateSnapshots ?? <String, Block>{},
        invalidated = invalidated != null
            ? Set<String>.unmodifiable(invalidated)
            : const <String>{};

  Map<String, Block> _mapFor(SnapshotTreeKind kind) {
    switch (kind) {
      case SnapshotTreeKind.block:
        return _blockSnapshots;
      case SnapshotTreeKind.embedContent:
        return _embedSnapshots;
      case SnapshotTreeKind.templateContent:
        return _templateSnapshots;
    }
  }

  /// Clear all entries in this layer (legacy helper).
  void invalidateAll() {
    _blockSnapshots.clear();
    _embedSnapshots.clear();
    _templateSnapshots.clear();
  }

  /// Remove specific IDs from this layer (legacy helper).
  void invalidate(Set<String> dirtyIds) {
    for (final id in dirtyIds) {
      _blockSnapshots.remove(id);
      _embedSnapshots.remove(id);
      _templateSnapshots.remove(id);
    }
  }
}

/// Construct a root (base-less) snapshot cache.
SnapshotCache createSnapshotCache() => SnapshotCache();

/// Construct an overlay cache on top of [base] with [dirtyIds] invalidated.
SnapshotCache createOverlayCache(SnapshotCache base, Set<BlockId> dirtyIds) {
  return SnapshotCache(
    invalidated: dirtyIds.map((id) => id.value).toSet(),
    base: base,
  );
}

/// Count the depth of the layer chain rooted at [cache].
int chainDepth(SnapshotCache cache) {
  var n = 0;
  SnapshotCache? layer = cache;
  while (layer != null) {
    n++;
    layer = layer.base;
  }
  return n;
}

/// Flatten the chain rooted at [prev] into a single root-level [SnapshotCache],
/// invalidating [dirtyIds].
SnapshotCache compactCache(SnapshotCache prev, Set<BlockId> dirtyIds) {
  final blockOut = <String, Block>{};
  final embedOut = <String, Block>{};
  final templateOut = <String, Block>{};
  final invalidatedAbove = dirtyIds.map((id) => id.value).toSet();

  SnapshotCache? layer = prev;
  while (layer != null) {
    for (final entry in layer._blockSnapshots.entries) {
      if (!blockOut.containsKey(entry.key) &&
          !invalidatedAbove.contains(entry.key)) {
        blockOut[entry.key] = entry.value;
      }
    }
    for (final entry in layer._embedSnapshots.entries) {
      if (!embedOut.containsKey(entry.key) &&
          !invalidatedAbove.contains(entry.key)) {
        embedOut[entry.key] = entry.value;
      }
    }
    for (final entry in layer._templateSnapshots.entries) {
      if (!templateOut.containsKey(entry.key) &&
          !invalidatedAbove.contains(entry.key)) {
        templateOut[entry.key] = entry.value;
      }
    }
    invalidatedAbove.addAll(layer.invalidated);
    layer = layer.base;
  }

  return SnapshotCache(
    blockSnapshots: blockOut,
    embedSnapshots: embedOut,
    templateSnapshots: templateOut,
  );
}

// ---------------------------------------------------------------------------
// Chain walk & promotion
// ---------------------------------------------------------------------------

({Block? hit, List<SnapshotCache>? visited}) _walkChain(
  SnapshotCache cache,
  String id,
  SnapshotTreeKind kind,
) {
  List<SnapshotCache>? visited;
  SnapshotCache? layer = cache;
  while (layer != null) {
    final own = layer._mapFor(kind)[id];
    if (own != null) {
      return (hit: own, visited: visited);
    }
    if (layer.invalidated.contains(id)) {
      (visited ??= <SnapshotCache>[]).add(layer);
      return (hit: null, visited: visited);
    }
    (visited ??= <SnapshotCache>[]).add(layer);
    layer = layer.base;
  }
  return (hit: null, visited: visited);
}

void _promoteInto(
  List<SnapshotCache>? visited,
  String id,
  Block snap,
  SnapshotTreeKind kind,
) {
  if (visited == null) return;
  for (final v in visited) {
    v._mapFor(kind)[id] = snap;
  }
}

Block? _readSnapshot(
  TwDoc doc,
  BlockId id,
  SnapshotCache cache,
  SnapshotTreeKind kind,
) {
  final walked = _walkChain(cache, id.value, kind);
  if (walked.hit != null) {
    _promoteInto(walked.visited, id.value, walked.hit!, kind);
    return walked.hit;
  }
  final Map<String, dynamic>? map;
  switch (kind) {
    case SnapshotTreeKind.block:
      map = doc.getBlockMap(id.value);
    case SnapshotTreeKind.embedContent:
      map = doc.getEmbedContentMap(id.value);
    case SnapshotTreeKind.templateContent:
      map = doc.getTemplateContentMap(id.value);
  }
  if (map == null) return null;
  final block = _mapToBlock(id, map);
  _promoteInto(walked.visited, id.value, block, kind);
  return block;
}

// ---------------------------------------------------------------------------
// Snapshot readers
// ---------------------------------------------------------------------------

/// Cache-only read across all three trees: returns the snapshot [cache] already
/// holds for [id], or null on a miss / invalidation stop. Never reads [TwDoc]
/// and never promotes — safe on a superseded [State].
Block? peekSnapshot(SnapshotCache cache, BlockId id) {
  for (final kind in SnapshotTreeKind.values) {
    final walked = _walkChain(cache, id.value, kind);
    if (walked.hit != null) return walked.hit;
  }
  return null;
}

/// Read a frozen [Block] snapshot from the main tree by id.
Block? getBlockSnapshot(TwDoc doc, BlockId id, SnapshotCache cache) {
  return _readSnapshot(doc, id, cache, SnapshotTreeKind.block);
}

/// Read a frozen [Block] snapshot from the embed-contents tree.
Block? getEmbedContentSnapshot(TwDoc doc, BlockId id, SnapshotCache cache) {
  return _readSnapshot(doc, id, cache, SnapshotTreeKind.embedContent);
}

/// Read a frozen [Block] snapshot from the template-contents tree.
Block? getTemplateContentSnapshot(TwDoc doc, BlockId id, SnapshotCache cache) {
  return _readSnapshot(doc, id, cache, SnapshotTreeKind.templateContent);
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

/// Convert a raw field map to a [Block] instance.
Block _mapToBlock(BlockId id, Map<String, dynamic> map) {
  final rawMarkAttrs = map[BlockFields.markAttrs];
  ReadonlyAttrs? markAttrs;
  if (rawMarkAttrs is Map && rawMarkAttrs.isNotEmpty) {
    markAttrs = Map<String, dynamic>.unmodifiable(
      Map<String, dynamic>.from(rawMarkAttrs),
    );
  }
  return Block(
    id: id,
    type: map[BlockFields.type] as String? ?? 'paragraph',
    attrs: _readAttrs(map[BlockFields.attrs]),
    parentId: _readBlockId(map[BlockFields.parentId]),
    prevSiblingId: _readBlockId(map[BlockFields.prevSiblingId]),
    nextSiblingId: _readBlockId(map[BlockFields.nextSiblingId]),
    firstChildId: _readBlockId(map[BlockFields.firstChildId]),
    lastChildId: _readBlockId(map[BlockFields.lastChildId]),
    inlineContent: _readInlineContent(map[BlockFields.inlineContent]),
    breakSuggestion: breakSuggestionFromMap(map),
    markAttrs: markAttrs,
  );
}

ReadonlyAttrs _readAttrs(dynamic raw) {
  if (raw is Map<String, dynamic>) {
    return Map<String, dynamic>.unmodifiable(Map<String, dynamic>.of(raw));
  }
  if (raw is Map) {
    return Map<String, dynamic>.unmodifiable(Map<String, dynamic>.from(raw));
  }
  return const {};
}

BlockId? _readBlockId(dynamic raw) {
  if (raw is String) return BlockId(raw);
  return null;
}

InlineContent? _readInlineContent(dynamic raw) {
  if (raw == null) return null;
  if (raw is InlineContent) return raw;
  if (raw is List) {
    final items = <InlineItem>[];
    for (final itemRaw in raw) {
      if (itemRaw is InlineItem) {
        items.add(itemRaw);
      } else if (itemRaw is Map) {
        final kind = itemRaw['kind'] as String?;
        if (kind == 'text') {
          items.add(TextItem(
            text: itemRaw['text'] as String? ?? '',
            attrs: _readAttrs(itemRaw['attrs']),
          ));
        } else if (kind == 'embed') {
          final embedType = itemRaw['embedType'];
          if (embedType is! String) {
            // TS `y-inline.ts` A11 storage guard.
            throw StateError('inline content: malformed embed (expected '
                '{ embedType, properties })');
          }
          items.add(EmbedItem(
            embedType: embedType,
            attrs: _readAttrs(itemRaw['attrs']),
            properties: itemRaw['properties'] is Map
                ? Map<String, dynamic>.from(itemRaw['properties'] as Map)
                : const {},
          ));
        }
      }
    }
    return InlineContent(items);
  }
  return null;
}
