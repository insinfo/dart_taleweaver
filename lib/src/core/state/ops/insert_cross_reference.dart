/// Insert cross reference field.
///
/// Port of `ops/insert-cross-reference.ts`.
library;

import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../bookmarks.dart';
import '../embed_markers.dart';
import '../inline_content.dart';
import '../state.dart';
import '../tw_doc.dart';

const String crossReferenceEmbedType = 'cross-reference';
const String brokenCrossReferenceText = 'Error! Reference source not found.';

class _CrossReferenceInsertPlan {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final int offset;
  final EmbedItem embed;
  final ({
    BlockId targetId,
    ResolvedBlockKind kind,
    String bookmarkId
  })? bookmark;

  const _CrossReferenceInsertPlan({
    required this.blockId,
    required this.kind,
    required this.offset,
    required this.embed,
    this.bookmark,
  });
}

/// Insert a cross-reference field to [targetId] at [position].
///
/// When [targetId] is a text leaf, reuses an exact bookmark spanning its
/// content or mints paired `bookmark-start`/`bookmark-end` markers around its
/// content in the same transaction, storing `bookmarkId` (plus `targetId` for
/// backwards compatibility) on the field embed.
OperationResult insertCrossReference(
  State state,
  Position position,
  BlockId targetId,
  String refMode, [
  String numberStyle = 'decimal',
  IdAllocator? allocator,
]) {
  final plan = _planCrossReferenceInsert(
    state,
    position,
    targetId,
    refMode,
    numberStyle,
    allocator ?? productionAllocator,
  );
  return applyOperation(state, (doc) {
    _insertCrossReferenceInTx(doc, plan);
  });
}

String? _exactBookmarkOver(List<InlineItem> items) {
  final first = items.indexWhere(
    (it) => it is! EmbedItem || !isStructuralMarkerEmbedType(it.embedType),
  );
  final content = first < 0 ? items.length : first;
  var last = items.length - 1;
  while (last >= 0) {
    final it = items[last];
    if (it is! EmbedItem || !isStructuralMarkerEmbedType(it.embedType)) break;
    last--;
  }
  final starts = <String>{};
  for (var i = 0; i < content; i++) {
    final it = items[i];
    final id = bookmarkIdOf(it);
    if (id != null &&
        it is EmbedItem &&
        it.embedType == bookmarkStartEmbedType) {
      starts.add(id);
    }
  }
  for (var i = last + 1; i < items.length; i++) {
    final it = items[i];
    final id = bookmarkIdOf(it);
    if (id != null &&
        it is EmbedItem &&
        it.embedType == bookmarkEndEmbedType &&
        starts.contains(id)) {
      return id;
    }
  }
  return null;
}

_CrossReferenceInsertPlan _planCrossReferenceInsert(
  State state,
  Position position,
  BlockId targetId,
  String refMode,
  String numberStyle,
  IdAllocator allocator,
) {
  final resolved = resolveBlock(state, position.blockId);
  if (resolved == null) {
    throw StateError(
        'insertCrossReference: block "${position.blockId}" not found');
  }
  final block = resolved.block;
  final kind = resolved.kind;
  if (block.inlineContent == null) {
    throw StateError(
        'insertCrossReference: block "${position.blockId}" is not a leaf');
  }

  final totalLen = inlineContentLength(block.inlineContent!);
  if (position.offset < 0 || position.offset > totalLen) {
    throw RangeError('insertCrossReference: offset out of range');
  }

  final targetResolved = resolveBlock(state, targetId);
  String? bookmarkId;
  ({BlockId targetId, ResolvedBlockKind kind, String bookmarkId})? newBookmark;

  if (targetId != position.blockId &&
      targetResolved != null &&
      targetResolved.block.inlineContent != null) {
    final items = targetResolved.block.inlineContent!.items;
    final existing = _exactBookmarkOver(items);
    final pair = existing == null ? null : collectBookmarks(state)[existing];
    final reuse = pair != null &&
            pair.start.blockId == targetId &&
            !hasContent(items, pair.end.offset, 0x3fffffff)
        ? existing
        : null;
    bookmarkId = reuse ?? allocator.allocate().value;
    if (reuse == null) {
      newBookmark = (
        targetId: targetId,
        kind: targetResolved.kind,
        bookmarkId: bookmarkId,
      );
    }
  }

  final properties = <String, dynamic>{
    'targetId': targetId.value,
    if (bookmarkId != null) 'bookmarkId': bookmarkId,
    'refMode': refMode,
    if (refMode == 'page') 'numberStyle': numberStyle,
  };

  final reference = EmbedItem(
    embedType: crossReferenceEmbedType,
    attrs: const {},
    properties: Map<String, dynamic>.unmodifiable(properties),
  );

  return _CrossReferenceInsertPlan(
    blockId: position.blockId,
    kind: kind,
    offset: position.offset,
    embed: reference,
    bookmark: newBookmark,
  );
}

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

void _insertCrossReferenceInTx(TwDoc doc, _CrossReferenceInsertPlan plan) {
  final hostMap = _mapFor(doc, plan.blockId, plan.kind);
  if (hostMap != null) {
    final content = hostMap[BlockFields.inlineContent] as InlineContent? ??
        InlineContent.empty;
    final (left, right) = splitInlineContentAtOffset(content, plan.offset);
    final items = mergeAdjacentTextItems([...left, plan.embed, ...right]);
    hostMap[BlockFields.inlineContent] = InlineContent(items);
    doc.markDirty(plan.blockId.value);
  }

  final bm = plan.bookmark;
  if (bm != null) {
    final targetMap = _mapFor(doc, bm.targetId, bm.kind);
    if (targetMap != null) {
      final content = targetMap[BlockFields.inlineContent] as InlineContent? ??
          InlineContent.empty;
      final props =
          Map<String, dynamic>.unmodifiable({'bookmarkId': bm.bookmarkId});
      final startMarker = EmbedItem(
        embedType: bookmarkStartEmbedType,
        attrs: const {},
        properties: props,
      );
      final endMarker = EmbedItem(
        embedType: bookmarkEndEmbedType,
        attrs: const {},
        properties: props,
      );
      targetMap[BlockFields.inlineContent] = InlineContent([
        startMarker,
        ...content.items,
        endMarker,
      ]);
      doc.markDirty(bm.targetId.value);
    }
  }
}
