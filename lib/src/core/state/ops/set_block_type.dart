/// Change a block's type.
///
/// Port of `ops/set-block-type.ts`.
library;

import '../block_id.dart';
import '../block_kinds.dart';
import '../state.dart';

/// Change a block's type.
OperationResult setBlockType(
  State state,
  BlockId blockId,
  String type,
  BlockKindResolver resolver,
) {
  final resolved = resolveBlock(state, blockId);
  if (resolved == null) {
    throw StateError('setBlockType: block "$blockId" not found');
  }

  final block = resolved.block;
  final oldKind = resolver.getBlockKind(block.type);
  if (oldKind == null) {
    throw StateError(
      'setBlockType: existing block\'s type "${block.type}" is not registered',
    );
  }

  final newKind = resolver.getBlockKind(type);
  if (newKind == null) {
    throw StateError('setBlockType: new type "$type" is not registered');
  }

  if (oldKind != newKind) {
    throw StateError(
      'setBlockType: cross-kind change refused — '
      'block "$blockId" is ${_kindName(oldKind)} ("${block.type}"), '
      'new type "$type" is ${_kindName(newKind)}. '
      'Compose remove + insert instead of changing kind.',
    );
  }

  // Same kind, different STORAGE shape (e.g. a `table` → a `table-row`): the
  // stored entry cannot change shape in place.
  final oldShape = _storageShape(block.type, oldKind);
  final newShape = _storageShape(type, newKind);
  if (oldShape != newShape) {
    throw StateError(
      'setBlockType: cross-storage-shape change refused — '
      'block "$blockId" is stored as $oldShape ("${block.type}"), '
      'new type "$type" as $newShape. Compose remove + insert instead.',
    );
  }

  if (type == block.type) {
    return OperationResult(state: state, dirtyIds: const {});
  }

  return applyOperation(state, (doc) {
    switch (resolved.kind) {
      case ResolvedBlockKind.main:
        doc.getBlockMap(blockId.value)?['type'] = type;
        break;
      case ResolvedBlockKind.embed:
        doc.getEmbedContentMap(blockId.value)?['type'] = type;
        break;
      case ResolvedBlockKind.template:
        doc.getTemplateContentMap(blockId.value)?['type'] = type;
        break;
    }
    doc.markDirty(blockId.value);
  });
}

/// Upstream's kebab-case `BlockKind` spelling.
String _kindName(Kind kind) => switch (kind) {
      Kind.inlineBearingLeaf => 'inline-bearing-leaf',
      Kind.atomicLeaf => 'atomic-leaf',
      Kind.container => 'container',
    };

/// Upstream `getStorageShape`: the built-in table / row / cell / section
/// components declare their own storage; otherwise by kind.
String _storageShape(String type, Kind kind) => switch (type) {
      'table' => 'table',
      'table-row' => 'row',
      'table-cell' => 'cell',
      'section' => 'section',
      _ => switch (kind) {
          Kind.inlineBearingLeaf => 'text',
          Kind.atomicLeaf => 'atomic',
          Kind.container => 'container',
        },
    };
