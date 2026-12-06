/// State — the opaque document-state container.
///
/// Port of `document.ts` / `state.ts`. Backed by [TwDoc] with a layered overlay
/// [SnapshotCache] so superseded [State] handles keep their pre-mutation view.
library;

import 'attrs.dart';
import 'block.dart';
import 'block_id.dart';
import 'block_schema.dart';
import 'break_tags.dart';
import 'embed_content_cascade.dart';
import 'inline_content.dart';
import 'snapshot.dart';
import 'tw_doc.dart';

/// Maximum overlay chain depth before [applyOperation] / [freshDocument] compacts.
const int _chainDepthCompactThreshold = 64;

/// Upstream alias: `Document` is `State`.
typedef Document = State;

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

/// Opaque document-state container.
///
/// Consumers read via [getBlock], [getEmbedContent], [getTemplateContent]
/// (or [resolveBlock] when the owning tree is unknown). [rootId] is a
/// stable BlockId — the entry point to the main document tree.
class State {
  /// The root block ID of the main document tree.
  final BlockId rootId;

  /// Internal: the underlying document data store.
  final TwDoc doc;

  /// Internal: per-State layered snapshot cache.
  final SnapshotCache _snapshotCache;

  State._({required this.rootId, required this.doc, SnapshotCache? cache})
      : _snapshotCache = cache ?? createSnapshotCache();

  /// Access the snapshot cache (for internal use by state-layer code).
  SnapshotCache get snapshotCache => _snapshotCache;
}

// ---------------------------------------------------------------------------
// Creation
// ---------------------------------------------------------------------------

/// Create a new [State] with the given [rootId] and optional [doc].
State createState({required BlockId rootId, TwDoc? doc}) {
  final d = doc ?? TwDoc.create(rootId: rootId);
  if (d.meta['rootId'] == null) {
    d.meta['rootId'] = rootId.value;
  }
  return State._(rootId: rootId, doc: d);
}

/// Upstream alias for [createState].
Document createDocument({required BlockId rootId, TwDoc? doc}) =>
    createState(rootId: rootId, doc: doc);

// ---------------------------------------------------------------------------
// Snapshot accessors
// ---------------------------------------------------------------------------

/// Read a frozen [Block] snapshot from the main tree by id.
Block? getBlock(State state, BlockId id) {
  return getBlockSnapshot(state.doc, id, state.snapshotCache);
}

/// Read a frozen [Block] snapshot from the embed-contents tree.
Block? getEmbedContent(State state, BlockId id) {
  return getEmbedContentSnapshot(state.doc, id, state.snapshotCache);
}

/// Read a frozen [Block] snapshot from the template-contents tree.
Block? getTemplateContent(State state, BlockId id) {
  return getTemplateContentSnapshot(state.doc, id, state.snapshotCache);
}

/// Cache-only block read across all three trees. Safe on a superseded [State]
/// whose [TwDoc] has since been mutated.
Block? peekBlock(State state, BlockId id) {
  return peekSnapshot(state.snapshotCache, id);
}

/// Resolve a block by searching all three trees (main, embed, template).
ResolvedBlock? resolveBlock(State state, BlockId id) {
  final main = getBlock(state, id);
  if (main != null) return ResolvedBlock(main, ResolvedBlockKind.main);
  final embed = getEmbedContent(state, id);
  if (embed != null) return ResolvedBlock(embed, ResolvedBlockKind.embed);
  final template = getTemplateContent(state, id);
  if (template != null) {
    return ResolvedBlock(template, ResolvedBlockKind.template);
  }
  return null;
}

/// Get the set of embed content ROOT IDs (`parentId == null`).
Set<BlockId> getEmbedContentIds(State state) {
  final out = <BlockId>{};
  for (final entry in state.doc.embedContents.entries) {
    if (entry.value[BlockFields.parentId] == null) {
      out.add(BlockId(entry.key));
    }
  }
  return out;
}

/// True iff the document currently holds at least one footnote (embed-content root).
bool docHasFootnotes(State state) {
  for (final map in state.doc.embedContents.values) {
    if (map[BlockFields.parentId] == null) return true;
  }
  return false;
}

/// Get the set of template content ROOT IDs (`parentId == null`).
Set<BlockId> getTemplateContentIds(State state) {
  final out = <BlockId>{};
  for (final entry in state.doc.templateContents.entries) {
    if (entry.value[BlockFields.parentId] == null) {
      out.add(BlockId(entry.key));
    }
  }
  return out;
}

/// Total count of blocks across all trees (for cycle detection bounds).
int blockCount(State state) {
  return state.doc.blocks.length +
      state.doc.embedContents.length +
      state.doc.templateContents.length;
}

// ---------------------------------------------------------------------------
// ResolvedBlock
// ---------------------------------------------------------------------------

/// Which tree a resolved block was found in.
enum ResolvedBlockKind { main, embed, template }

/// A block resolved from one of the three trees.
class ResolvedBlock {
  final Block block;
  final ResolvedBlockKind kind;

  const ResolvedBlock(this.block, this.kind);
}

// ---------------------------------------------------------------------------
// OperationResult
// ---------------------------------------------------------------------------

/// Result of [applyOperation]: the new state + the set of dirty block IDs.
class OperationResult {
  final State state;
  final Set<BlockId> dirtyIds;

  const OperationResult({required this.state, required this.dirtyIds});

  /// Upstream alias for [state].
  Document get document => state;
}

/// Apply a mutation function within a transaction on [state].
///
/// Returns a new [OperationResult] with an overlay [SnapshotCache] so [state]'s
/// cache is never mutated in-place (preserving view stability for superseded
/// handles). Compacts the overlay chain at depth [_chainDepthCompactThreshold].
///
/// [mutationFn] may return a `Set<BlockId>` of EXTRA dirty ids (e.g. a
/// listDefs-only write → the affected blocks); they are unioned with the
/// transaction-captured ids BEFORE the no-op short-circuit, as upstream.
OperationResult applyOperation(
  State state,
  void Function(TwDoc doc) mutationFn, {
  String? origin,
}) {
  final dirtyIds = <BlockId>{};
  late final AfterTransactionCallback listener;
  listener = (ids, _) {
    dirtyIds.addAll(ids.map(BlockId.new));
  };
  Object? extra;
  state.doc.onAfterTransaction(listener);
  try {
    state.doc.transact(() {
      // A `void` closure that returns a `Set<BlockId>` hands back extra ids.
      extra = (mutationFn as Object? Function(TwDoc))(state.doc);
    }, origin: origin);
  } finally {
    state.doc.offAfterTransaction(listener);
  }
  final extraIds = extra;
  if (extraIds is Set<BlockId>) dirtyIds.addAll(extraIds);

  if (dirtyIds.isEmpty) {
    return OperationResult(state: state, dirtyIds: dirtyIds);
  }

  final next = freshDocument(state, dirtyIds);
  // Dev-mode post-op invariants (upstream `isDevMode()`; here: asserts
  // enabled): every `contentBlockId` resolves to an embedContent root, and
  // every root has at most ONE owning anchor. Scoped by [dirtyIds].
  assert(() {
    assertNoOrphanedEmbedContent(next, 'applyOperation', dirtyIds: dirtyIds);
    assertNoSharedEmbedContent(next, 'applyOperation', dirtyIds: dirtyIds);
    return true;
  }());
  return OperationResult(state: next, dirtyIds: dirtyIds);
}

/// Mint a [Document] referencing the same [TwDoc] with an overlay cache
/// invalidating [dirtyIds] (or compacted when chain depth reaches threshold).
Document freshDocument(State state, Set<BlockId> dirtyIds) {
  final newCache =
      chainDepth(state.snapshotCache) >= _chainDepthCompactThreshold
          ? compactCache(state.snapshotCache, dirtyIds)
          : createOverlayCache(state.snapshotCache, dirtyIds);
  return State._(rootId: state.rootId, doc: state.doc, cache: newCache);
}

/// Mint a fresh [Document] referencing the same [TwDoc] with a completely empty
/// snapshot cache (escape hatch when no dirty set was captured).
Document freshDocumentFromDoc(State state) {
  return State._(rootId: state.rootId, doc: state.doc);
}

/// Create a fresh [State] from the same doc with an empty snapshot cache.
State freshState(State state) => freshDocumentFromDoc(state);

// ---------------------------------------------------------------------------
// Block writing helpers (used by Layer 3 ops)
// ---------------------------------------------------------------------------

/// Write a complete block to the main tree.
void writeBlock(
  TwDoc doc,
  BlockId id, {
  required String type,
  Map<String, dynamic> attrs = const {},
  BlockId? parentId,
  BlockId? prevSiblingId,
  BlockId? nextSiblingId,
  BlockId? firstChildId,
  BlockId? lastChildId,
  InlineContent? inlineContent,
  BreakSuggestion? breakSuggestion,
  ReadonlyAttrs? markAttrs,
}) {
  doc.setBlockMap(id.value, {
    BlockFields.type: type,
    BlockFields.attrs: Map<String, dynamic>.of(attrs),
    if (parentId != null) BlockFields.parentId: parentId.value,
    if (prevSiblingId != null) BlockFields.prevSiblingId: prevSiblingId.value,
    if (nextSiblingId != null) BlockFields.nextSiblingId: nextSiblingId.value,
    if (firstChildId != null) BlockFields.firstChildId: firstChildId.value,
    if (lastChildId != null) BlockFields.lastChildId: lastChildId.value,
    if (inlineContent != null) BlockFields.inlineContent: inlineContent,
    if (breakSuggestion != null && !breakSuggestion.isEmpty)
      BlockFields.breakSuggestion: breakSuggestion,
    if (markAttrs != null && markAttrs.isNotEmpty)
      BlockFields.markAttrs: Map<String, dynamic>.of(markAttrs),
  });
}

/// Update a single field of a block in the main tree.
void updateBlockField(TwDoc doc, BlockId id, String field, dynamic value) {
  final map = doc.getBlockMap(id.value);
  if (map == null) {
    throw StateError('updateBlockField: block $id not found');
  }
  if (value == null) {
    map.remove(field);
  } else {
    map[field] = value;
  }
  doc.markDirty(id.value);
}

/// Create an empty document with a root block and one empty paragraph.
State createEmptyDocument({IdAllocator? allocator}) {
  final alloc = allocator ?? productionAllocator;
  final rootId = alloc.allocate();
  final paraId = alloc.allocate();

  final doc = TwDoc.create(rootId: rootId);

  doc.setBlockMap(rootId.value, {
    BlockFields.type: 'document',
    BlockFields.attrs: <String, dynamic>{},
    BlockFields.firstChildId: paraId.value,
    BlockFields.lastChildId: paraId.value,
  });

  doc.setBlockMap(paraId.value, {
    BlockFields.type: 'paragraph',
    BlockFields.attrs: <String, dynamic>{},
    BlockFields.parentId: rootId.value,
    BlockFields.inlineContent: const InlineContent([]),
  });

  return State._(rootId: rootId, doc: doc);
}
