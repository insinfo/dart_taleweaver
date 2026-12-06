/// Block-tree views and per-transaction FLOW steps: how the characters of the
/// inline-bearing blocks a transaction changed moved from its before-state to
/// its after-state (a split moves a block's tail into another block, a merge
/// joins two, typing shifts the rest of the block).
///
/// The selective undo composes these steps to follow the characters an undo
/// entry wrote through every later change — its own or a peer's — the way Yjs
/// items keep their identity; diffing only the two end states would be
/// ambiguous over repeated characters.
library;

import 'dart:typed_data';

import '../block_schema.dart';
import '../inline_content.dart';
import 'sequence_diff.dart';

// ---------------------------------------------------------------------------
// Table views
// ---------------------------------------------------------------------------

/// A read-only view of one entry table (a snapshot, the live map, or the live
/// map with pending writes laid over it).
abstract class TableView {
  Map<String, dynamic>? operator [](String id);
  Iterable<String> get keys;
}

class MapTableView implements TableView {
  final Map<String, Map<String, dynamic>> map;
  MapTableView(this.map);

  @override
  Map<String, dynamic>? operator [](String id) => map[id];

  @override
  Iterable<String> get keys => map.keys;
}

/// [base] with [writes] laid over it (a `null` write deletes the entry).
class OverlayTableView implements TableView {
  final Map<String, Map<String, dynamic>?> writes;
  final Map<String, Map<String, dynamic>> base;
  OverlayTableView(this.writes, this.base);

  @override
  Map<String, dynamic>? operator [](String id) =>
      writes.containsKey(id) ? writes[id] : base[id];

  @override
  Iterable<String> get keys sync* {
    for (final k in base.keys) {
      if (!writes.containsKey(k) || writes[k] != null) yield k;
    }
    for (final e in writes.entries) {
      if (e.value != null && !base.containsKey(e.key)) yield e.key;
    }
  }
}

String? _str(Object? v) => v is String ? v : null;

String? parentOf(Map<String, dynamic>? entry) =>
    _str(entry?[BlockFields.parentId]);

bool isInlineBearing(Map<String, dynamic>? entry) =>
    entry != null && entry[BlockFields.inlineContent] != null;

/// The children of [parentId] in [view], walking its sibling chain (cycle
/// guarded); `null` when the parent does not exist.
List<String>? childrenIn(TableView view, String parentId) {
  final parent = view[parentId];
  if (parent == null) return null;
  final out = <String>[];
  final seen = <String>{};
  for (var id = _str(parent[BlockFields.firstChildId]);
      id != null && seen.add(id);
      id = _str(view[id]?[BlockFields.nextSiblingId])) {
    if (view[id] == null) break;
    out.add(id);
  }
  return out;
}

/// Every block of [view] in document order (each root's subtree depth-first;
/// [rootId] first, the other roots by id).
List<String> documentOrder(TableView view, String? rootId) {
  final roots = <String>[];
  for (final k in view.keys) {
    if (parentOf(view[k]) == null) roots.add(k);
  }
  roots.sort((a, b) {
    if (a == rootId) return -1;
    if (b == rootId) return 1;
    return a.compareTo(b);
  });
  final out = <String>[];
  final seen = <String>{};
  for (final root in roots) {
    final stack = <String>[root];
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      if (!seen.add(id)) continue;
      out.add(id);
      final kids = childrenIn(view, id);
      if (kids == null) continue;
      for (var i = kids.length - 1; i >= 0; i--) {
        stack.add(kids[i]);
      }
    }
  }
  return out;
}

/// [ids] sorted in [view]'s document order (unreachable ones last, by id).
List<String> sortInDocumentOrder(
    TableView view, Set<String> ids, String? rootId) {
  if (ids.length < 2) return ids.toList();
  final wanted = Set<String>.of(ids);
  final out = <String>[
    for (final k in documentOrder(view, rootId))
      if (wanted.remove(k)) k,
  ];
  out.addAll(wanted.toList()..sort());
  return out;
}

// ---------------------------------------------------------------------------
// Flow steps
// ---------------------------------------------------------------------------

/// How one transaction moved the characters of the inline-bearing blocks it
/// changed (one block tree).
class FlowStep {
  /// The changed blocks before / after, in document order, and the index in
  /// the concatenated characters where each one's characters start.
  final List<String> beforeIds;
  final Int32List beforeStarts;
  final List<String> afterIds;
  final Int32List afterStarts;

  /// The total number of characters before / after.
  final int beforeLength;
  final int afterLength;

  /// Matched runs of the before / after characters: `(beforeStart,
  /// afterStart, length)` triples, increasing.
  final Int32List runs;

  /// Characters an earlier step deleted that this one brings back (an undo
  /// restoring deleted text, a redo restoring undone text): [tombKey] of
  /// their deletion → their position after this step.
  final Map<String, (String, int)> revived;

  late final Map<String, int> _beforeIndex = {
    for (var i = 0; i < beforeIds.length; i++) beforeIds[i]: i,
  };

  FlowStep(
    this.beforeIds,
    this.beforeStarts,
    this.beforeLength,
    this.afterIds,
    this.afterStarts,
    this.afterLength,
    this.runs, [
    this.revived = const {},
  ]);

  /// The identity of a character [step] (the [index]-th step of the
  /// transaction at [revision]) deleted from [offset] of [blockId].
  static String tombKey(int revision, int index, String blockId, int offset) =>
      '$revision:$index:$offset:$blockId';

  /// The (block, offset) before the step of each character it deleted.
  Iterable<(String, int)> deletedPositions() sync* {
    var cursor = 0;
    var block = 0;
    for (var r = 0; r <= runs.length ~/ 3; r++) {
      final end = r < runs.length ~/ 3 ? runs[r * 3] : beforeLength;
      for (var a = cursor; a < end; a++) {
        while (
            block + 1 < beforeStarts.length && beforeStarts[block + 1] <= a) {
          block++;
        }
        yield (beforeIds[block], a - beforeStarts[block]);
      }
      if (r < runs.length ~/ 3) cursor = runs[r * 3] + runs[r * 3 + 2];
    }
  }

  /// The step undoing this one, which is the [index]-th step of the
  /// transaction at [revision]: it brings back what this one deleted.
  FlowStep inverted(int revision, int index) {
    final swapped = Int32List(runs.length);
    for (var i = 0; i < runs.length; i += 3) {
      swapped[i] = runs[i + 1];
      swapped[i + 1] = runs[i];
      swapped[i + 2] = runs[i + 2];
    }
    return FlowStep(
      afterIds,
      afterStarts,
      afterLength,
      beforeIds,
      beforeStarts,
      beforeLength,
      swapped,
      {
        for (final (block, offset) in deletedPositions())
          tombKey(revision, index, block, offset): (block, offset),
      },
    );
  }

  /// Whether the step moved characters of [blockId].
  bool covers(String blockId) => _beforeIndex.containsKey(blockId);

  /// The position after the step of the character at [offset] of [blockId]
  /// (which [covers]); `null` when the step deleted it.
  (String, int)? map(String blockId, int offset) {
    final ordinal = _beforeIndex[blockId];
    if (ordinal == null) return (blockId, offset);
    final a = beforeStarts[ordinal] + offset;
    // Binary search the run containing `a`.
    var lo = 0;
    var hi = runs.length ~/ 3 - 1;
    var found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final start = runs[mid * 3];
      if (start <= a) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (found < 0) return null;
    final start = runs[found * 3];
    final length = runs[found * 3 + 2];
    if (a >= start + length) return null;
    final b = runs[found * 3 + 1] + (a - start);
    // The block owning flow index `b`.
    lo = 0;
    hi = afterStarts.length - 1;
    var block = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (afterStarts[mid] <= b) {
        block = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (block < 0) return null;
    return (afterIds[block], b - afterStarts[block]);
  }
}

class _KeyFlow {
  final List<int> keys = [];
  final Int32List starts;
  _KeyFlow(int n) : starts = Int32List(n);
}

/// The characters of [ids] concatenated (marks are left out: a split or a
/// merge then aligns trivially, and a mark can never out-vote a character).
_KeyFlow _keyFlow(List<String> ids, TableView view, Map<String, int> intern) {
  final flow = _KeyFlow(ids.length);
  for (var i = 0; i < ids.length; i++) {
    flow.starts[i] = flow.keys.length;
    final content = view[ids[i]]?[BlockFields.inlineContent];
    if (content is! InlineContent) continue;
    for (final item in content.items) {
      switch (item) {
        case TextItem(:final text):
          for (var j = 0; j < text.length; j++) {
            flow.keys.add(text.codeUnitAt(j));
          }
        case EmbedItem(:final embedType):
          flow.keys.add(intern.putIfAbsent(
              'e\u0000$embedType', () => 0x10000 + intern.length));
      }
    }
  }
  return flow;
}

/// The [FlowStep] of a transaction that changed [changed] entries of one
/// block tree from [before] to [after]; `null` when no inline-bearing block's
/// characters can have moved.
FlowStep? computeFlowStep(
  TableView before,
  TableView after,
  Iterable<String> changed,
  String? rootId,
  bool Function(Object? a, Object? b) contentEqual,
) {
  final ids = <String>{};
  for (final k in changed) {
    final b = before[k];
    final a = after[k];
    if (!isInlineBearing(b) && !isInlineBearing(a)) continue;
    if (b != null &&
        a != null &&
        contentEqual(
            b[BlockFields.inlineContent], a[BlockFields.inlineContent])) {
      continue; // its characters stayed where they were
    }
    ids.add(k);
  }
  if (ids.isEmpty) return null;
  final beforeIds = sortInDocumentOrder(
      before,
      {
        for (final k in ids)
          if (isInlineBearing(before[k])) k
      },
      rootId);
  final afterIds = sortInDocumentOrder(
      after,
      {
        for (final k in ids)
          if (isInlineBearing(after[k])) k
      },
      rootId);
  final intern = <String, int>{};
  final x = _keyFlow(beforeIds, before, intern);
  final y = _keyFlow(afterIds, after, intern);
  final alignment = alignSequences(x.keys, y.keys);
  final runs = <int>[];
  var i = 0;
  while (i < x.keys.length) {
    final j = alignment.matchA[i];
    if (j < 0) {
      i++;
      continue;
    }
    var len = 1;
    while (i + len < x.keys.length && alignment.matchA[i + len] == j + len) {
      len++;
    }
    runs
      ..add(i)
      ..add(j)
      ..add(len);
    i += len;
  }
  return FlowStep(
    beforeIds,
    x.starts,
    x.keys.length,
    afterIds,
    y.starts,
    y.keys.length,
    Int32List.fromList(runs),
  );
}

/// One followed character: where it is now, or the [tomb] of its deletion.
class TrackedUnit {
  String? block;
  int offset;
  String? tomb;
  TrackedUnit(this.block, this.offset);
}

/// Follow [units] through the flow steps of one block tree ([tree]) of the
/// transactions [records] (`revision` + per-tree step lists, oldest first).
void trackUnits(
  List<TrackedUnit> units,
  Iterable<(int, List<List<FlowStep>?>)> records,
  int tree,
) {
  for (final (revision, flows) in records) {
    final steps = tree < flows.length ? flows[tree] : null;
    if (steps == null) continue;
    for (var k = 0; k < steps.length; k++) {
      final step = steps[k];
      for (final u in units) {
        final block = u.block;
        if (block != null) {
          if (!step.covers(block)) continue;
          final m = step.map(block, u.offset);
          if (m == null) {
            u.tomb = FlowStep.tombKey(revision, k, block, u.offset);
            u.block = null;
          } else {
            u.block = m.$1;
            u.offset = m.$2;
          }
        } else if (u.tomb != null) {
          final back = step.revived[u.tomb];
          if (back != null) {
            u.block = back.$1;
            u.offset = back.$2;
            u.tomb = null;
          }
        }
      }
    }
  }
}

/// A [FlowStep] from explicit per-character moves: [beforeIds] /
/// [beforeLengths] and [afterIds] / [afterLengths] give the blocks, [moves]
/// the after-index of each before character (`-1`: deleted).
FlowStep flowStepFromMoves(
  List<String> beforeIds,
  List<int> beforeLengths,
  List<String> afterIds,
  List<int> afterLengths,
  List<int> moves,
  Map<String, (String, int)> revived,
) {
  Int32List starts(List<int> lengths) {
    final out = Int32List(lengths.length);
    var acc = 0;
    for (var i = 0; i < lengths.length; i++) {
      out[i] = acc;
      acc += lengths[i];
    }
    return out;
  }

  final runs = <int>[];
  var i = 0;
  while (i < moves.length) {
    final j = moves[i];
    if (j < 0) {
      i++;
      continue;
    }
    var len = 1;
    while (i + len < moves.length && moves[i + len] == j + len) {
      len++;
    }
    runs
      ..add(i)
      ..add(j)
      ..add(len);
    i += len;
  }
  return FlowStep(
    beforeIds,
    starts(beforeLengths),
    beforeLengths.fold(0, (a, b) => a + b),
    afterIds,
    starts(afterLengths),
    afterLengths.fold(0, (a, b) => a + b),
    Int32List.fromList(runs),
    revived,
  );
}
