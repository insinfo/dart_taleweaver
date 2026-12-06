/// Incremental O(changed blocks) tracking of covered paragraph ends for a
/// [Selection] (pure-Dart, VM-safe).
///
/// Port of `packages/digital/src/editor-digital/selected-paragraphs.ts`.
library;

import '../perf/perf_trace.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_traversal.dart';
import '../state/state.dart';

/// CSS class for the generated two-space selected-paragraph indicator.
const String selectedMarkClass = 'tw-selected-mark';

/// Delta emitted by [SelectedParagraphsTracker.sync].
class SelectedParagraphsDelta {
  final Set<BlockId> added;
  final Set<BlockId> removed;

  const SelectedParagraphsDelta({
    required this.added,
    required this.removed,
  });

  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

class _StepBudget {
  int steps;
  _StepBudget(this.steps);
}

class _LastSnapshot {
  final State document;
  final int revision;
  final BlockId anchor;
  final BlockId focus;

  const _LastSnapshot({
    required this.document,
    required this.revision,
    required this.anchor,
    required this.focus,
  });
}

/// Incrementally tracks which text-block paragraph ends (`¶`) are covered by
/// the active selection.
///
/// Covered set = `H(anchor block) XOR H(focus block)`, where `H(b)` is "every
/// text block from `b` onward". Selection moves toggle only the blocks between
/// the old and new endpoints (`O(changed blocks)`), and document edits with
/// known `dirtyIds` re-judge only the dirty blocks against the nearest
/// unchanged block (`O(changed blocks)`).
class SelectedParagraphsTracker {
  final Set<BlockId> _marked = <BlockId>{};
  final void Function(BlockId id, bool selected)? _onChange;
  _LastSnapshot? _last;

  SelectedParagraphsTracker({
    void Function(BlockId id, bool selected)? onChange,
  }) : _onChange = onChange;

  /// Current set of covered paragraph block IDs.
  Set<BlockId> get marked => Set<BlockId>.unmodifiable(_marked);

  /// Whether [id]'s paragraph end is currently marked selected.
  bool isMarked(BlockId id) => _marked.contains(id);

  /// Clears tracked state.
  void reset() {
    if (_marked.isNotEmpty) {
      final previous = List<BlockId>.of(_marked);
      _marked.clear();
      for (final id in previous) {
        _onChange?.call(id, false);
      }
    }
    _last = null;
  }

  /// Brings the covered paragraph set in line with [selection] over [document].
  ///
  /// When [document] changed from the previously synced revision, pass
  /// [dirtyIds] (and optionally [previousDocument] if the document handle
  /// changed) to enable incremental O(changed blocks) re-judging instead of a
  /// full-selection reset.
  SelectedParagraphsDelta sync(
    State document,
    Selection selection, {
    Set<BlockId>? dirtyIds,
    State? previousDocument,
  }) {
    final anchor = selection.anchor.blockId;
    final focus = selection.focus.blockId;
    final revision = document.doc.revision;
    final prev = _last;
    _last = _LastSnapshot(
      document: document,
      revision: revision,
      anchor: anchor,
      focus: focus,
    );

    if (prev != null &&
        identical(prev.document, document) &&
        prev.revision == revision &&
        prev.anchor == anchor &&
        prev.focus == focus) {
      return const SelectedParagraphsDelta(added: {}, removed: {});
    }

    final added = <BlockId>{};
    final removed = <BlockId>{};

    void setMarked(BlockId id, bool on) {
      if (on) {
        if (_marked.add(id)) {
          added.add(id);
          removed.remove(id);
          _onChange?.call(id, true);
        }
      } else {
        if (_marked.remove(id)) {
          removed.add(id);
          added.remove(id);
          _onChange?.call(id, false);
        }
      }
    }

    final sameDoc = prev != null &&
        identical(prev.document, document) &&
        prev.revision == revision;
    final hasKnownDirty = prev != null &&
        !sameDoc &&
        dirtyIds != null &&
        (previousDocument == null ||
            identical(previousDocument, prev.document));

    if (prev != null && (sameDoc || hasKnownDirty)) {
      final budget = _StepBudget(
        2 * _marked.length + 2 * (dirtyIds?.length ?? 0) + 64,
      );
      final rejudge = hasKnownDirty ? Set<BlockId>.of(dirtyIds) : null;

      List<BlockId>? walkSide(BlockId from, BlockId to) {
        if (rejudge == null ||
            !rejudge.contains(from) ||
            getBlock(document, from) != null) {
          return _betweenWithBudget(document, from, to, budget);
        }
        rejudge.add(to);
        return const [];
      }

      final a = walkSide(prev.anchor, anchor);
      final f = a == null ? null : walkSide(prev.focus, focus);
      if (a != null && f != null) {
        final toggles = <BlockId>{};
        for (final id in [...a, ...f]) {
          if (rejudge != null && rejudge.contains(id)) continue;
          if (!toggles.add(id)) toggles.remove(id);
        }
        for (final id in toggles) {
          setMarked(id, !_marked.contains(id));
        }
        if (rejudge == null ||
            _judgeDirty(document, rejudge, anchor, focus, budget, setMarked)) {
          return SelectedParagraphsDelta(
            added: Set<BlockId>.unmodifiable(added),
            removed: Set<BlockId>.unmodifiable(removed),
          );
        }
      }
    }

    // Fallback reset: derive covered set from scratch, touching only deltas.
    final covered = Set<BlockId>.of(
      _betweenWithBudget(document, anchor, focus, _StepBudget(1 << 30)) ??
          const <BlockId>[],
    );
    for (final id in List<BlockId>.of(_marked)) {
      if (!covered.contains(id)) setMarked(id, false);
    }
    for (final id in covered) {
      if (!_marked.contains(id)) setMarked(id, true);
    }
    return SelectedParagraphsDelta(
      added: Set<BlockId>.unmodifiable(added),
      removed: Set<BlockId>.unmodifiable(removed),
    );
  }

  bool _judgeDirty(
    State document,
    Set<BlockId> dirty,
    BlockId anchor,
    BlockId focus,
    _StepBudget budget,
    void Function(BlockId id, bool on) setMarked,
  ) {
    if (selectionContextOf(document, anchor) !=
        selectionContextOf(document, focus)) {
      return false;
    }
    final verdict = <BlockId, bool>{};
    for (final id in dirty) {
      if (!_isTextBlock(document, id)) {
        _marked.remove(id);
        continue;
      }
      if (verdict.containsKey(id)) continue;
      final path = <BlockId>[];
      var on = false;
      for (BlockId? q = id; q != null; q = _prevBlockId(document, q)) {
        // Deterministic perf counter (no-op unless tracing).
        recordSample('digital.selectedParagraphWalk', 0);
        if (--budget.steps < 0) return false;
        final known = verdict[q];
        if (known != null) {
          on = known;
          break;
        }
        if (!dirty.contains(q) && _isTextBlock(document, q)) {
          on = _marked.contains(q);
          break;
        }
        path.add(q);
      }
      for (final q in path.reversed) {
        if (q == anchor) on = !on;
        if (q == focus) on = !on;
        if (_isTextBlock(document, q)) verdict[q] = on;
      }
    }
    for (final entry in verdict.entries) {
      if (_marked.contains(entry.key) != entry.value) {
        setMarked(entry.key, entry.value);
      }
    }
    return true;
  }
}

/// Returns the text blocks in `[min(x, y), max(x, y))` in document order by
/// walking from [x] in both directions until [y] is reached (`O(distance)`).
///
/// Returns `null` if [y] is not reached within [maxSteps], or if [x] or [y]
/// are unknown or in different selection contexts.
List<BlockId>? blocksBetween(
  State document,
  BlockId x,
  BlockId y, {
  int maxSteps = 1 << 30,
}) {
  return _betweenWithBudget(document, x, y, _StepBudget(maxSteps));
}

List<BlockId>? _betweenWithBudget(
  State document,
  BlockId x,
  BlockId y,
  _StepBudget budget,
) {
  if (x == y) return const [];
  if (getBlock(document, x) == null || getBlock(document, y) == null) {
    return null;
  }
  if (selectionContextOf(document, x) != selectionContextOf(document, y)) {
    return null;
  }
  final forward = <BlockId>[];
  final backward = <BlockId>[];
  BlockId? f = x;
  BlockId? b = x;
  while ((f != null || b != null) && budget.steps > 0) {
    // Deterministic perf counter (no-op unless tracing).
    recordSample('digital.selectedParagraphWalk', 0);
    if (f != null) {
      budget.steps--;
      if (_isTextBlock(document, f)) forward.add(f);
      f = _nextBlockId(document, f);
      if (f == y) return forward;
    }
    if (b != null) {
      budget.steps--;
      b = _prevBlockId(document, b);
      if (b != null && _isTextBlock(document, b)) backward.add(b);
      if (b == y) return backward;
    }
  }
  return null;
}

bool _isTextBlock(State document, BlockId id) =>
    getBlock(document, id)?.inlineContent != null;

BlockId? _nextBlockId(State document, BlockId id) {
  final block = getBlock(document, id);
  if (block == null) return null;
  return nextBlockInDocOrder(document, block)?.id;
}

BlockId? _prevBlockId(State document, BlockId id) {
  final block = getBlock(document, id);
  if (block == null) return null;
  return prevBlockInDocOrder(document, block)?.id;
}
