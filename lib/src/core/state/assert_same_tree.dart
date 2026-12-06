/// Single-tree invariant guard for structural Layer-3 ops.
///
/// Port of `assert-same-tree.ts`.
library;

import 'block_id.dart';
import 'state.dart';

/// Walk [parentId] links up to the root block of [id]'s tree.
BlockId _rootOf(State state, BlockId id, ResolvedBlockKind kind) {
  var current = id;
  final maxSteps = blockCount(state) + 1;
  for (var steps = 0; steps < maxSteps; steps++) {
    final block = switch (kind) {
      ResolvedBlockKind.main => getBlock(state, current),
      ResolvedBlockKind.embed => getEmbedContent(state, current),
      ResolvedBlockKind.template => getTemplateContent(state, current),
    };
    if (block == null || block.parentId == null) return current;
    current = block.parentId!;
  }
  throw StateError(
    'assertSameTree: cycle detected while resolving root of "$id"',
  );
}

/// Verify that blocks [a] and [b] exist, live in the same tree kind
/// (`main` / `embed` / `template`), and share the same tree root.
///
/// Throws a descriptive [StateError] on any mismatch.
void assertSameTree(
  State state,
  BlockId a,
  BlockId b, {
  String opName = 'assertSameTree',
}) {
  final resolvedA = resolveBlock(state, a);
  if (resolvedA == null) {
    throw StateError('$opName: block "$a" resolves to no tree');
  }
  final resolvedB = resolveBlock(state, b);
  if (resolvedB == null) {
    throw StateError('$opName: block "$b" resolves to no tree');
  }
  if (resolvedA.kind != resolvedB.kind) {
    throw StateError(
      '$opName: block "$a" lives in the "${resolvedA.kind.name}" tree but '
      'block "$b" lives in the "${resolvedB.kind.name}" tree; cross-tree '
      'pointers would corrupt state.',
    );
  }
  final rootA = _rootOf(state, a, resolvedA.kind);
  final rootB = _rootOf(state, b, resolvedB.kind);
  if (rootA != rootB) {
    throw StateError(
      '$opName: block "$a" (root "$rootA") and block "$b" (root "$rootB") '
      'do not share the same tree root.',
    );
  }
}

/// Verify every non-null id in [neighborIds] resolves to [expectedKind].
///
/// Mirrors upstream `assertSameTree(document, expectedKind, neighborIds, opName)`.
void assertNeighborsInSameTree(
  State state,
  ResolvedBlockKind expectedKind,
  Iterable<BlockId?> neighborIds,
  String opName,
) {
  for (final id in neighborIds) {
    if (id == null) continue;
    final resolved = resolveBlock(state, id);
    if (resolved == null) {
      throw StateError(
        '$opName: neighbor block "$id" resolves to no tree — expected it in '
        'the "${expectedKind.name}" tree.',
      );
    }
    if (resolved.kind != expectedKind) {
      throw StateError(
        '$opName: neighbor block "$id" lives in the "${resolved.kind.name}" '
        'tree but the reference block is in the "${expectedKind.name}" tree.',
      );
    }
  }
}

/// Upstream-shaped guard (`assertSameTree(document, expectedKind,
/// neighborIds, opName)`): every non-null id in [neighborIds] must resolve to
/// [expectedKind]; the FIRST mismatch (a different tree, or unresolved)
/// throws a descriptive [StateError] naming [opName].
void assertNeighborsInTree(
  State state,
  ResolvedBlockKind expectedKind,
  List<BlockId?> neighborIds,
  String opName,
) {
  for (final id in neighborIds) {
    if (id == null) continue;
    final resolved = resolveBlock(state, id);
    if (resolved == null) {
      throw StateError(
        '$opName: neighbor block "$id" resolves to no tree — expected it in '
        'the "${expectedKind.name}" tree; the op is about to write across '
        'trees (state corruption).',
      );
    }
    if (resolved.kind != expectedKind) {
      throw StateError(
        '$opName: neighbor block "$id" lives in the "${resolved.kind.name}" '
        'tree but the reference block is in the "${expectedKind.name}" tree; '
        'the op is about to write across trees (state corruption).',
      );
    }
  }
}
