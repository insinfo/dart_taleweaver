/// Per-entry deltas recorded by the selective [TwUndoManager]: only the
/// entries an undo step changed (before / after), plus the structural context
/// (children lists of the touched parents, document order of the touched
/// inline-bearing blocks) the selective revert needs to rebase the step over
/// later, untracked changes.
library;

import '../tw_doc.dart';
import 'flow_step.dart';

export 'flow_step.dart'
    show
        TableView,
        MapTableView,
        OverlayTableView,
        childrenIn,
        documentOrder,
        isInlineBearing,
        parentOf;

/// The three block trees of a [TwDoc].
enum TwTree { blocks, embedContents, templateContents }

/// The record side-tables of a [TwDoc].
enum TwSideTable { listDefs, comments, suggestions }

Map<String, Map<String, dynamic>> treeMap(TwDoc doc, TwTree tree) =>
    switch (tree) {
      TwTree.blocks => doc.blocks,
      TwTree.embedContents => doc.embedContents,
      TwTree.templateContents => doc.templateContents,
    };

Map<String, Map<String, dynamic>> sideMap(TwDoc doc, TwSideTable table) =>
    switch (table) {
      TwSideTable.listDefs => doc.listDefs,
      TwSideTable.comments => doc.comments,
      TwSideTable.suggestions => doc.suggestions,
    };

/// Deep copy of an entry's field map (null stays null).
Map<String, dynamic>? cloneEntry(Map<String, dynamic>? entry) =>
    entry == null ? null : Map<String, dynamic>.from(twDeepClone(entry) as Map);

// ---------------------------------------------------------------------------
// Deltas
// ---------------------------------------------------------------------------

/// The change one undo step made to one block tree.
class TreeDelta {
  /// Touched entries before the step (`null`: the entry did not exist).
  final Map<String, Map<String, dynamic>?> before;

  /// Touched entries after the step.
  final Map<String, Map<String, dynamic>?> after;

  /// Children of every parent the step could have restructured, before /
  /// after (`null`: the parent did not exist).
  final Map<String, List<String>?> childrenBefore;
  final Map<String, List<String>?> childrenAfter;

  /// The touched inline-bearing blocks, in document order, before / after.
  final List<String> flowBefore;
  final List<String> flowAfter;

  TreeDelta({
    required this.before,
    required this.after,
    required this.childrenBefore,
    required this.childrenAfter,
    required this.flowBefore,
    required this.flowAfter,
  });

  bool get isEmpty => before.isEmpty;

  Iterable<String> get touched => before.keys;

  /// The inverse step.
  TreeDelta swapped() => TreeDelta(
        before: after,
        after: before,
        childrenBefore: childrenAfter,
        childrenAfter: childrenBefore,
        flowBefore: flowAfter,
        flowAfter: flowBefore,
      );
}

/// The change one undo step made to one record side-table.
class SideDelta {
  final Map<String, Map<String, dynamic>?> before;
  final Map<String, Map<String, dynamic>?> after;

  SideDelta(this.before, this.after);

  bool get isEmpty => before.isEmpty;

  SideDelta swapped() => SideDelta(after, before);
}

/// The change one undo step made to the document meta map: only the keys it
/// changed, with their presence on each side.
class MetaDelta {
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;
  final Set<String> keys;

  MetaDelta(this.before, this.after, this.keys);

  bool get isEmpty => keys.isEmpty;

  MetaDelta swapped() => MetaDelta(after, before, keys);
}

/// Everything one undo step changed.
class UndoDelta {
  final List<TreeDelta> trees; // indexed by TwTree.index
  final List<SideDelta> sides; // indexed by TwSideTable.index
  final MetaDelta meta;

  /// The logged transactions that made the step (`null`: unknown): they say
  /// exactly which characters it inserted, deleted or moved.
  final List<TwTransactionRecord>? records;

  /// Whether [records] go after → before (the step is their inverse).
  final bool recordsInverted;

  UndoDelta(this.trees, this.sides, this.meta,
      {this.records, this.recordsInverted = false});

  /// A copy with [records].
  UndoDelta withRecords(List<TwTransactionRecord>? records,
          {bool inverted = false}) =>
      UndoDelta(trees, sides, meta,
          records: records, recordsInverted: inverted);

  bool get isEmpty =>
      trees.every((t) => t.isEmpty) &&
      sides.every((s) => s.isEmpty) &&
      meta.isEmpty;

  /// Whether a side table or the meta map changed (the document root is then
  /// dirty for rendering).
  bool get touchesSideTables => sides.any((s) => !s.isEmpty) || !meta.isEmpty;

  UndoDelta swapped() => UndoDelta(
        [for (final t in trees) t.swapped()],
        [for (final s in sides) s.swapped()],
        meta.swapped(),
        records: records,
        recordsInverted: !recordsInverted,
      );
}

/// A full deep copy of every store of a [TwDoc].
class DocSnapshot {
  final List<Map<String, Map<String, dynamic>>> trees;
  final List<Map<String, Map<String, dynamic>>> sides;
  final Map<String, dynamic> meta;

  DocSnapshot._(this.trees, this.sides, this.meta);

  factory DocSnapshot.take(TwDoc doc) => DocSnapshot._(
        [
          doc.snapshotBlocks(),
          doc.snapshotEmbedContents(),
          doc.snapshotTemplateContents(),
        ],
        [
          doc.snapshotListDefs(),
          doc.snapshotComments(),
          doc.snapshotSuggestions(),
        ],
        doc.snapshotMeta(),
      );

  /// Put every store of [doc] back to this snapshot.
  void restoreInto(TwDoc doc) {
    doc.restoreBlocks(trees[0]);
    doc.restoreEmbedContents(trees[1]);
    doc.restoreTemplateContents(trees[2]);
    doc.restoreListDefs(sides[0]);
    doc.restoreComments(sides[1]);
    doc.restoreSuggestions(sides[2]);
    doc.restoreMeta(meta);
  }
}

/// Capture the delta of one block tree between [before] and [after], for the
/// [touched] ids (computed from the two views when omitted).
TreeDelta captureTreeDelta(
  TableView before,
  TableView after, {
  Iterable<String>? touched,
  String? rootId,
}) {
  final ids = <String>{};
  if (touched != null) {
    for (final k in touched) {
      if (!twDeepEqual(before[k], after[k])) ids.add(k);
    }
  } else {
    for (final k in before.keys) {
      if (!twDeepEqual(before[k], after[k])) ids.add(k);
    }
    for (final k in after.keys) {
      if (before[k] == null && after[k] != null) ids.add(k);
    }
  }
  final b = <String, Map<String, dynamic>?>{};
  final a = <String, Map<String, dynamic>?>{};
  for (final k in ids) {
    b[k] = cloneEntry(before[k]);
    a[k] = cloneEntry(after[k]);
  }
  final parents = <String>{};
  for (final k in ids) {
    parents.add(k);
    final pb = parentOf(before[k]);
    final pa = parentOf(after[k]);
    if (pb != null) parents.add(pb);
    if (pa != null) parents.add(pa);
  }
  final cb = <String, List<String>?>{};
  final ca = <String, List<String>?>{};
  for (final p in parents) {
    final lb = childrenIn(before, p);
    final la = childrenIn(after, p);
    if ((lb == null || lb.isEmpty) && (la == null || la.isEmpty)) continue;
    cb[p] = lb;
    ca[p] = la;
  }
  List<String> flowOf(TableView view) => sortInDocumentOrder(
      view,
      {
        for (final k in ids)
          if (isInlineBearing(view[k])) k
      },
      rootId);

  return TreeDelta(
    before: b,
    after: a,
    childrenBefore: cb,
    childrenAfter: ca,
    flowBefore: ids.isEmpty ? const [] : flowOf(before),
    flowAfter: ids.isEmpty ? const [] : flowOf(after),
  );
}

/// Capture the delta of one record side-table.
SideDelta captureSideDelta(
  Map<String, Map<String, dynamic>> before,
  Map<String, Map<String, dynamic>> after,
) {
  final b = <String, Map<String, dynamic>?>{};
  final a = <String, Map<String, dynamic>?>{};
  for (final k in {...before.keys, ...after.keys}) {
    if (twDeepEqual(before[k], after[k])) continue;
    b[k] = cloneEntry(before[k]);
    a[k] = cloneEntry(after[k]);
  }
  return SideDelta(b, a);
}

/// Capture the delta of the meta map.
MetaDelta captureMetaDelta(
  Map<String, dynamic> before,
  Map<String, dynamic> after,
) {
  final keys = <String>{};
  for (final k in {...before.keys, ...after.keys}) {
    if (before.containsKey(k) != after.containsKey(k) ||
        !twDeepEqual(before[k], after[k])) {
      keys.add(k);
    }
  }
  return MetaDelta(
    {
      for (final k in keys)
        if (before.containsKey(k)) k: twDeepClone(before[k]),
    },
    {
      for (final k in keys)
        if (after.containsKey(k)) k: twDeepClone(after[k]),
    },
    keys,
  );
}

/// The delta between a full [snapshot] and the live [doc].
UndoDelta captureDocDelta(DocSnapshot snapshot, TwDoc doc) {
  final rootId = doc.meta['rootId'];
  return UndoDelta(
    [
      for (final tree in TwTree.values)
        captureTreeDelta(
          MapTableView(snapshot.trees[tree.index]),
          MapTableView(treeMap(doc, tree)),
          rootId: rootId is String ? rootId : null,
        ),
    ],
    [
      for (final side in TwSideTable.values)
        captureSideDelta(snapshot.sides[side.index], sideMap(doc, side)),
    ],
    captureMetaDelta(snapshot.meta, doc.meta),
  );
}
