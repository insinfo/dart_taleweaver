/// State operations behind the Word page/section commands: header/footer
/// variant bodies (create, copy for "unlink from previous"), page-number
/// paragraphs and note-anchor property edits.
library;

import '../attrs.dart';
import '../block_id.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../state.dart';

/// Result of [createTemplateBody].
class TemplateBodyResult {
  final State state;
  final Set<BlockId> dirtyIds;
  final BlockId bodyRootId;

  /// The first leaf (caret target) of the new body.
  final BlockId firstLeafId;

  const TemplateBodyResult({
    required this.state,
    required this.dirtyIds,
    required this.bodyRootId,
    required this.firstLeafId,
  });
}

Map<String, dynamic> _copyFields(Map<String, dynamic> map) => {
      for (final e in map.entries)
        e.key: e.value is Map
            ? Map<String, dynamic>.from(e.value as Map)
            : e.value is List
                ? List.of(e.value as List)
                : e.value,
    };

/// Creates a template body (an empty paragraph, or a deep copy of the
/// template body [copyFrom]) and stores its id under [attrKey] on the main
/// tree block [ownerId] (a `section` or the document root).
TemplateBodyResult createTemplateBody(
  State state,
  BlockId ownerId,
  String attrKey,
  IdAllocator allocator, {
  BlockId? copyFrom,
}) {
  final owner = getBlock(state, ownerId);
  if (owner == null) {
    throw StateError('createTemplateBody: block "${ownerId.value}" not found');
  }
  final source = copyFrom == null ? null : getTemplateContent(state, copyFrom);
  final bodyRootId = allocator.allocate();
  var firstLeaf = bodyRootId;
  final result = applyOperation(state, (doc) {
    if (source == null) {
      final paragraphId = allocator.allocate();
      firstLeaf = paragraphId;
      doc.setTemplateContentMap(bodyRootId.value, {
        BlockFields.type: 'template-body',
        BlockFields.attrs: <String, dynamic>{},
        BlockFields.parentId: null,
        BlockFields.prevSiblingId: null,
        BlockFields.nextSiblingId: null,
        BlockFields.firstChildId: paragraphId.value,
        BlockFields.lastChildId: paragraphId.value,
        BlockFields.inlineContent: null,
      });
      doc.setTemplateContentMap(paragraphId.value, {
        BlockFields.type: 'paragraph',
        BlockFields.attrs: <String, dynamic>{},
        BlockFields.parentId: bodyRootId.value,
        BlockFields.prevSiblingId: null,
        BlockFields.nextSiblingId: null,
        BlockFields.firstChildId: null,
        BlockFields.lastChildId: null,
        BlockFields.inlineContent: InlineContent.empty,
      });
    } else {
      // Deep copy with fresh ids, preserving sibling/child links.
      final ids = <String, String>{source.id.value: bodyRootId.value};
      final order = <String>[];
      void collect(String id) {
        order.add(id);
        final map = doc.getTemplateContentMap(id);
        var child = map?[BlockFields.firstChildId] as String?;
        var guard = 0;
        while (child != null && guard++ < 100000) {
          ids.putIfAbsent(child, () => allocator.allocate().value);
          collect(child);
          child = doc.getTemplateContentMap(child)?[BlockFields.nextSiblingId]
              as String?;
        }
      }

      collect(source.id.value);
      String? mapId(Object? raw) => raw is String ? ids[raw] : null;
      for (final oldId in order) {
        final map = doc.getTemplateContentMap(oldId);
        if (map == null) continue;
        final copy = _copyFields(map);
        copy[BlockFields.parentId] =
            oldId == source.id.value ? null : mapId(map[BlockFields.parentId]);
        copy[BlockFields.prevSiblingId] = oldId == source.id.value
            ? null
            : mapId(map[BlockFields.prevSiblingId]);
        copy[BlockFields.nextSiblingId] = oldId == source.id.value
            ? null
            : mapId(map[BlockFields.nextSiblingId]);
        copy[BlockFields.firstChildId] = mapId(map[BlockFields.firstChildId]);
        copy[BlockFields.lastChildId] = mapId(map[BlockFields.lastChildId]);
        if (copy.containsKey('id')) copy['id'] = ids[oldId];
        doc.setTemplateContentMap(ids[oldId]!, copy);
      }
      // First leaf: descend first children.
      var cursor = bodyRootId.value;
      var guard = 0;
      while (guard++ < 1024) {
        final next =
            doc.getTemplateContentMap(cursor)?[BlockFields.firstChildId]
                as String?;
        if (next == null) break;
        cursor = next;
      }
      firstLeaf = BlockId(cursor);
    }
    final ownerMap = doc.getBlockMap(ownerId.value);
    if (ownerMap != null) {
      ownerMap[BlockFields.attrs] =
          mergeAttrs(owner.attrs, {attrKey: bodyRootId.value});
      doc.markDirty(ownerId.value);
    }
  });
  return TemplateBodyResult(
    state: result.state,
    dirtyIds: result.dirtyIds,
    bodyRootId: bodyRootId,
    firstLeafId: firstLeaf,
  );
}

/// Inserts a paragraph with [attrs] and [content] as the first (or last)
/// child of the template body [bodyRootId]. Returns the new state, dirty
/// ids and the paragraph id.
({State state, Set<BlockId> dirtyIds, BlockId paragraphId})
    insertTemplateParagraph(
  State state,
  BlockId bodyRootId,
  IdAllocator allocator, {
  Map<String, dynamic> attrs = const {},
  InlineContent content = InlineContent.empty,
  bool atStart = false,
}) {
  final body = getTemplateContent(state, bodyRootId);
  if (body == null) {
    throw StateError(
        'insertTemplateParagraph: body "${bodyRootId.value}" not found');
  }
  final paragraphId = allocator.allocate();
  final result = applyOperation(state, (doc) {
    final bodyMap = doc.getTemplateContentMap(bodyRootId.value)!;
    final first = bodyMap[BlockFields.firstChildId] as String?;
    final last = bodyMap[BlockFields.lastChildId] as String?;
    final prev = atStart ? null : last;
    final next = atStart ? first : null;
    doc.setTemplateContentMap(paragraphId.value, {
      BlockFields.type: 'paragraph',
      BlockFields.attrs: Map<String, dynamic>.of(attrs),
      BlockFields.parentId: bodyRootId.value,
      BlockFields.prevSiblingId: prev,
      BlockFields.nextSiblingId: next,
      BlockFields.firstChildId: null,
      BlockFields.lastChildId: null,
      BlockFields.inlineContent: content,
    });
    if (prev != null) {
      doc.getTemplateContentMap(prev)?[BlockFields.nextSiblingId] =
          paragraphId.value;
      doc.markDirty(prev);
    }
    if (next != null) {
      doc.getTemplateContentMap(next)?[BlockFields.prevSiblingId] =
          paragraphId.value;
      doc.markDirty(next);
    }
    if (atStart || first == null) {
      bodyMap[BlockFields.firstChildId] = paragraphId.value;
    }
    if (!atStart || last == null) {
      bodyMap[BlockFields.lastChildId] = paragraphId.value;
    }
    doc.markDirty(bodyRootId.value);
  });
  return (
    state: result.state,
    dirtyIds: result.dirtyIds,
    paragraphId: paragraphId,
  );
}

/// Rewrites the properties of every embed of [hostId] that [match]es with
/// [update] (`null` values remove a property). Works in any tree.
OperationResult updateEmbedProperties(
  State state,
  BlockId hostId,
  bool Function(EmbedItem item) match,
  Map<String, dynamic> update,
) {
  final resolved = resolveBlock(state, hostId);
  final content = resolved?.block.inlineContent;
  if (resolved == null || content == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  var changed = false;
  final items = <InlineItem>[
    for (final item in content.items)
      if (item is EmbedItem && match(item))
        () {
          final props = Map<String, dynamic>.of(item.properties);
          for (final e in update.entries) {
            if (e.value == null) {
              if (props.remove(e.key) != null) changed = true;
            } else if (props[e.key] != e.value) {
              props[e.key] = e.value;
              changed = true;
            }
          }
          return EmbedItem(
              embedType: item.embedType, attrs: item.attrs, properties: props);
        }()
      else
        item,
  ];
  if (!changed) return OperationResult(state: state, dirtyIds: const {});
  return applyOperation(state, (doc) {
    final map = switch (resolved.kind) {
      ResolvedBlockKind.main => doc.getBlockMap(hostId.value),
      ResolvedBlockKind.embed => doc.getEmbedContentMap(hostId.value),
      ResolvedBlockKind.template => doc.getTemplateContentMap(hostId.value),
    };
    if (map == null) return;
    map[BlockFields.inlineContent] = InlineContent(items);
    doc.markDirty(hostId.value);
  });
}
