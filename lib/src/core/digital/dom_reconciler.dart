/// Keyed, DOM-free reconciliation plan used by browser adapters.
library;

import '../state/block_id.dart';

class DomReconcilePatch {
  final String key;
  final int? fromIndex;
  final int? toIndex;
  final bool inserted;
  final bool removed;

  const DomReconcilePatch({
    required this.key,
    this.fromIndex,
    this.toIndex,
    this.inserted = false,
    this.removed = false,
  });
}

/// Computes a stable keyed child patch without touching browser APIs.
///
/// The browser adapter can apply these patches to actual `Element.children`;
/// keeping the diff pure makes selection/reconciler behavior deterministic in
/// Dart tests and mirrors the key-based strategy of the TypeScript backend.
List<DomReconcilePatch> reconcileKeys(
    List<String> previous, List<String> next) {
  final oldPositions = <String, int>{};
  for (var i = 0; i < previous.length; i++) {
    oldPositions[previous[i]] = i;
  }
  final nextSet = next.toSet();
  final patches = <DomReconcilePatch>[];
  for (var i = 0; i < previous.length; i++) {
    final key = previous[i];
    if (!nextSet.contains(key)) {
      patches.add(DomReconcilePatch(key: key, fromIndex: i, removed: true));
    }
  }
  for (var i = 0; i < next.length; i++) {
    final key = next[i];
    final from = oldPositions[key];
    if (from == null) {
      patches.add(DomReconcilePatch(key: key, toIndex: i, inserted: true));
    } else if (from != i) {
      patches.add(DomReconcilePatch(key: key, fromIndex: from, toIndex: i));
    }
  }
  return patches;
}

/// Whether an incremental DOM patch can be performed instead of a full rebuild.
///
/// When [documentChanged] is `true` and [dirtyIds] is `null` (unknown change
/// extent, e.g. document replacement), a full rebuild is required.
bool canIncrementalPatch({
  required Set<BlockId>? dirtyIds,
  required bool documentChanged,
}) {
  return !documentChanged || dirtyIds != null;
}

/// Result of [planDirtyBlockReconcile]: identifies which block keys require
/// off-DOM re-rendering, which untouched keys can be skipped, and the structural
/// key patches between previous and next child lists.
class DirtyReconcilePlan {
  /// True when `dirtyIds` was `null` (unknown change extent) and every block
  /// must be rebuilt.
  final bool fullRebuild;

  /// Keys in `nextKeys` that must be (re)rendered: dirty blocks,
  /// decoration-dirty blocks, newly inserted blocks, or all blocks when
  /// [fullRebuild] is true.
  final Set<String> rerenderKeys;

  /// Keys present in both `prevKeys` and `nextKeys` that are untouched and
  /// skip off-DOM re-rendering.
  final Set<String> skipKeys;

  /// Structural insert/remove/move patches between `prevKeys` and `nextKeys`.
  final List<DomReconcilePatch> keyPatches;

  const DirtyReconcilePlan({
    required this.fullRebuild,
    required this.rerenderKeys,
    required this.skipKeys,
    required this.keyPatches,
  });

  /// True when the plan can patch incrementally rather than rebuilding in full.
  bool get isIncremental => !fullRebuild;

  /// True when no block needs re-rendering and no structural key changes exist.
  bool get isEmpty =>
      !fullRebuild && rerenderKeys.isEmpty && keyPatches.isEmpty;
}

/// Plans an incremental dirty-block reconciliation without touching browser
/// APIs.
///
/// When [dirtyIds] is bounded (non-null), untouched blocks present in both
/// [prevKeys] and [nextKeys] are placed in [DirtyReconcilePlan.skipKeys] so
/// browser reconcilers skip off-DOM re-rendering for them. When [dirtyIds] is
/// `null`, [DirtyReconcilePlan.fullRebuild] is set to `true` and every key in
/// [nextKeys] is scheduled in [DirtyReconcilePlan.rerenderKeys].
DirtyReconcilePlan planDirtyBlockReconcile({
  required Set<BlockId>? dirtyIds,
  required Set<BlockId> decorationDirtyIds,
  required List<String> prevKeys,
  required List<String> nextKeys,
}) {
  final keyPatches = List<DomReconcilePatch>.unmodifiable(
    reconcileKeys(prevKeys, nextKeys),
  );

  if (dirtyIds == null) {
    return DirtyReconcilePlan(
      fullRebuild: true,
      rerenderKeys: Set<String>.unmodifiable(nextKeys),
      skipKeys: const <String>{},
      keyPatches: keyPatches,
    );
  }

  final prevSet = prevKeys.toSet();
  final dirtyStrings = <String>{
    for (final id in dirtyIds) id.value,
    for (final id in decorationDirtyIds) id.value,
  };

  final rerender = <String>{};
  final skip = <String>{};
  for (final key in nextKeys) {
    if (!prevSet.contains(key) || dirtyStrings.contains(key)) {
      rerender.add(key);
    } else {
      skip.add(key);
    }
  }

  return DirtyReconcilePlan(
    fullRebuild: false,
    rerenderKeys: Set<String>.unmodifiable(rerender),
    skipKeys: Set<String>.unmodifiable(skip),
    keyPatches: keyPatches,
  );
}
