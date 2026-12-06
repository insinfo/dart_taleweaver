/// Selective revert of one recorded undo step ([UndoDelta]) over the CURRENT
/// document — the tw_doc counterpart of `Y.UndoManager` reverting only its own
/// items.
///
/// Every touched entry still equal to the step's after-state is put back to
/// its before-state exactly (the fast path: nothing else touched it since).
/// Otherwise the step is rebased over the later, untracked changes with a
/// three-way merge — base: the step's after-state, ours: its before-state,
/// theirs: the current document:
///
/// - block content is merged as a FLOW (the touched blocks' marks + their
///   characters / embeds, in document order), so a peer's split or merge that
///   moved the characters to another block is followed, and a peer's text
///   typed next to the reverted change survives;
/// - character / embed attrs, block fields, block attrs and side-table
///   records merge per key (a concurrent value wins over the reverted one);
/// - children lists merge as id sequences.
///
/// Selections are anchored like Yjs relative positions: an endpoint follows
/// the character on its left (the one on its right at a block start), and is
/// unresolvable (`null`) when that character is gone.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../block_id.dart';
import '../block_position.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../tw_doc.dart';
import 'flow_step.dart';
import 'sequence_diff.dart';
import 'undo_delta.dart';

/// The outcome of [revertDelta].
class RevertResult {
  /// Whether the document changed.
  final bool changed;

  /// The ids of the block-tree entries the revert changed.
  final Set<String> dirtyIds;

  /// Whether a side table or the meta map changed.
  final bool sideChanged;

  /// The revert itself as a step (before: the document before the revert).
  final UndoDelta inverse;

  /// The step's `from` selection, anchored in the reverted document.
  final Selection? restoredSelection;

  /// The step's `to` selection, anchored in the document before the revert
  /// (the [inverse] step's before-state).
  final Selection? inverseFromSelection;

  const RevertResult({
    required this.changed,
    required this.dirtyIds,
    required this.sideChanged,
    required this.inverse,
    required this.restoredSelection,
    required this.inverseFromSelection,
  });
}

const Set<String> _structural = {
  BlockFields.parentId,
  BlockFields.prevSiblingId,
  BlockFields.nextSiblingId,
  BlockFields.firstChildId,
  BlockFields.lastChildId,
};

/// Revert [delta] (a step whose after-state the document once had) over the
/// live [doc], keeping every change made since that the step did not make.
///
/// [selFrom] is relative to the step's before-state, [selTo] to its
/// after-state. [records] are the transactions applied since the document
/// was last in the step's after-state (`null`: unknown — the step's
/// characters are then found by diffing).
RevertResult revertDelta(
  TwDoc doc,
  UndoDelta delta, {
  Selection? selFrom,
  Selection? selTo,
  List<TwTransactionRecord>? records,
}) {
  final rootValue = doc.meta['rootId'];
  final rootId = rootValue is String ? rootValue : null;
  // The step's own transactions, before → after.
  final own = delta.records == null || delta.recordsInverted
      ? null
      : [for (final r in delta.records!) r.steps];
  final since = records?.map((r) => r.steps).toList();
  final plans = <_TreePlan>[];
  final overrides = <List<FlowStep>?>[];
  for (final tree in TwTree.values) {
    final d = delta.trees[tree.index];
    final live = treeMap(doc, tree);
    if (d.isEmpty) {
      plans.add(_TreePlan(const {}, d.swapped(), null));
      overrides.add(null);
      continue;
    }
    var fast = true;
    for (final k in d.touched) {
      if (!twDeepEqual(live[k], d.after[k])) {
        fast = false;
        break;
      }
    }
    if (fast) {
      plans.add(_TreePlan(
        {for (final k in d.touched) k: d.before[k]},
        d.swapped(),
        null,
      ));
      // Exactly the step's own transactions undone, last first.
      overrides.add(own == null
          ? null
          : [
              for (final (revision, flows) in own.reversed)
                if (tree.index < flows.length && flows[tree.index] != null)
                  for (var k = flows[tree.index]!.length - 1; k >= 0; k--)
                    flows[tree.index]![k].inverted(revision, k),
            ]);
      continue;
    }
    final merge = _TreeMerge(d, live, since, own, tree.index, rootId)..run();
    overrides.add([merge.flowStep()]);
    final writes = merge.writes;
    plans.add(_TreePlan(
      writes,
      captureTreeDelta(
        MapTableView(live),
        OverlayTableView(writes, live),
        touched: writes.keys,
        rootId: rootId,
      ),
      merge,
    ));
  }

  // Side tables: per record, per field.
  final sideWrites = <Map<String, Map<String, dynamic>?>>[];
  final sideInverse = <SideDelta>[];
  for (final table in TwSideTable.values) {
    final sd = delta.sides[table.index];
    final live = sideMap(doc, table);
    final writes = <String, Map<String, dynamic>?>{};
    final invBefore = <String, Map<String, dynamic>?>{};
    final invAfter = <String, Map<String, dynamic>?>{};
    for (final k in sd.before.keys) {
      final a = sd.after[k];
      final b = sd.before[k];
      final c = live[k];
      Map<String, dynamic>? target;
      if (twDeepEqual(c, a)) {
        target = b;
      } else if (a != null && b != null && c != null) {
        target = _merge3Map(a, b, c);
      } else {
        target = c;
      }
      if (twDeepEqual(target, c)) continue;
      writes[k] = target;
      invBefore[k] = cloneEntry(c);
      invAfter[k] = cloneEntry(target);
    }
    sideWrites.add(writes);
    sideInverse.add(SideDelta(invBefore, invAfter));
  }

  // Meta: per key.
  final metaTarget = <String, dynamic>{};
  final metaKeys = <String>{};
  final metaInvBefore = <String, dynamic>{};
  for (final k in delta.meta.keys) {
    final hasA = delta.meta.after.containsKey(k);
    final hasC = doc.meta.containsKey(k);
    if (hasA != hasC || !twDeepEqual(delta.meta.after[k], doc.meta[k])) {
      continue; // changed since: keep the later value
    }
    metaKeys.add(k);
    if (hasC) metaInvBefore[k] = twDeepClone(doc.meta[k]);
    if (delta.meta.before.containsKey(k)) {
      metaTarget[k] = delta.meta.before[k];
    }
  }

  // Selections, computed before the document moves.
  final anyMerge = plans.any((p) => p.merge != null);
  Selection? restored;
  Selection? inverseFrom;
  if (!anyMerge) {
    restored = selFrom;
    inverseFrom = selTo;
  } else {
    bool existsAfter(BlockId id) {
      for (final tree in TwTree.values) {
        final plan = plans[tree.index];
        final live = treeMap(doc, tree);
        final w = plan.writes;
        final entry = w.containsKey(id.value) ? w[id.value] : live[id.value];
        if (entry != null) return true;
      }
      return false;
    }

    bool existsNow(BlockId id) =>
        TwTree.values.any((tree) => treeMap(doc, tree)[id.value] != null);

    Position? mapOurs(Position p) {
      for (final plan in plans) {
        final m = plan.merge;
        if (m == null) continue;
        final r = m.mapOurs(p);
        if (r != null) return r.position;
      }
      return existsAfter(p.blockId) ? p : null;
    }

    Position? mapBase(Position p) {
      for (final plan in plans) {
        final m = plan.merge;
        if (m == null) continue;
        final r = m.mapBaseToTheirs(p);
        if (r != null) return r.position;
      }
      return existsNow(p.blockId) ? p : null;
    }

    Selection? mapSel(Selection? s, Position? Function(Position) f) {
      if (s == null) return null;
      final anchor = f(s.anchor);
      final focus = s.anchor == s.focus ? anchor : f(s.focus);
      if (anchor == null || focus == null) return null;
      return Selection(anchor: anchor, focus: focus);
    }

    restored = mapSel(selFrom, mapOurs);
    inverseFrom = mapSel(selTo, mapBase);
  }

  final dirty = <String>{};
  for (final plan in plans) {
    dirty.addAll(plan.writes.keys);
  }
  final sideChanged = sideWrites.any((w) => w.isNotEmpty) ||
      metaKeys.any((k) =>
          metaTarget.containsKey(k) != doc.meta.containsKey(k) ||
          !twDeepEqual(metaTarget[k], doc.meta[k]));
  final changed = dirty.isNotEmpty || sideChanged;

  final metaInverse = MetaDelta(
    metaInvBefore,
    {for (final e in metaTarget.entries) e.key: twDeepClone(e.value)},
    metaKeys,
  );

  final revisionBefore = doc.revision;
  if (changed) {
    doc.transact(() {
      doc.overrideFlowSteps(overrides);
      for (final tree in TwTree.values) {
        final live = treeMap(doc, tree);
        for (final e in plans[tree.index].writes.entries) {
          final v = cloneEntry(e.value);
          if (v == null) {
            live.remove(e.key);
          } else {
            live[e.key] = v;
          }
          doc.markDirty(e.key);
        }
      }
      for (final table in TwSideTable.values) {
        final live = sideMap(doc, table);
        for (final e in sideWrites[table.index].entries) {
          final v = cloneEntry(e.value);
          if (v == null) {
            live.remove(e.key);
          } else {
            live[e.key] = v;
          }
        }
      }
      for (final k in metaKeys) {
        if (metaTarget.containsKey(k)) {
          doc.meta[k] = twDeepClone(metaTarget[k]);
        } else {
          doc.meta.remove(k);
        }
      }
    });
  }

  final logged = doc.transactionsSince(revisionBefore);
  return RevertResult(
    changed: changed,
    dirtyIds: dirty,
    sideChanged: sideChanged,
    inverse: UndoDelta(
      [for (final plan in plans) plan.inverse],
      sideInverse,
      metaInverse,
      records: logged == null || logged.length != 1 ? null : logged,
    ),
    restoredSelection: restored,
    inverseFromSelection: inverseFrom,
  );
}

class _TreePlan {
  final Map<String, Map<String, dynamic>?> writes;
  final TreeDelta inverse;
  final _TreeMerge? merge;
  _TreePlan(this.writes, this.inverse, this.merge);
}

// ---------------------------------------------------------------------------
// Three-way merges of values
// ---------------------------------------------------------------------------

bool _same(bool hasA, Object? a, bool hasB, Object? b) =>
    hasA == hasB && twDeepEqual(a, b);

/// Per-key three-way merge: a key the later side ([c]) left as in the base
/// ([a]) takes the reverted side's ([b]) value; otherwise the later value wins.
Map<String, dynamic> _merge3Map(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
  Map<String, dynamic> c,
) {
  final out = <String, dynamic>{};
  for (final k in {...a.keys, ...b.keys, ...c.keys}) {
    final hasA = a.containsKey(k);
    final hasB = b.containsKey(k);
    final hasC = c.containsKey(k);
    if (_same(hasA, a[k], hasC, c[k])) {
      if (hasB) out[k] = b[k];
    } else {
      final va = a[k];
      final vb = b[k];
      final vc = c[k];
      if (va is Map && vb is Map && vc is Map && k == BlockFields.attrs) {
        out[k] = _merge3Map(
          Map<String, dynamic>.from(va),
          Map<String, dynamic>.from(vb),
          Map<String, dynamic>.from(vc),
        );
      } else if (hasC) {
        out[k] = vc;
      }
    }
  }
  return out;
}

/// Block fields: like [_merge3Map], but the structural links stay the current
/// ones (children lists are merged separately) and `attrs` merge per key.
Map<String, dynamic> _merge3Fields(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
  Map<String, dynamic> c,
) {
  final out = <String, dynamic>{};
  for (final k in {...a.keys, ...b.keys, ...c.keys}) {
    if (_structural.contains(k)) {
      if (c.containsKey(k)) out[k] = c[k];
      continue;
    }
    final hasA = a.containsKey(k);
    final hasB = b.containsKey(k);
    final hasC = c.containsKey(k);
    if (_same(hasA, a[k], hasC, c[k])) {
      if (hasB) out[k] = b[k];
      continue;
    }
    final va = a[k];
    final vb = b[k];
    final vc = c[k];
    if (k == BlockFields.attrs && va is Map && vb is Map && vc is Map) {
      out[k] = _merge3Map(
        Map<String, dynamic>.from(va),
        Map<String, dynamic>.from(vb),
        Map<String, dynamic>.from(vc),
      );
    } else if (hasC) {
      out[k] = vc;
    }
  }
  return out;
}

/// Three-way merge of id sequences (children lists): the later order wins;
/// ids the reverted side removed are dropped, ids it adds are placed after
/// their nearest preceding neighbour (past the later side's own insertions).
List<String> mergeIdLists(
  List<String> base,
  List<String> ours,
  List<String> theirs,
) {
  if (_listEq(theirs, base)) return List<String>.of(ours);
  if (_listEq(ours, base)) return List<String>.of(theirs);
  final inBase = base.toSet();
  final inOurs = ours.toSet();
  final out = <String>[
    for (final id in theirs)
      if (!inBase.contains(id) || inOurs.contains(id)) id,
  ];
  final placed = out.toSet();
  for (var i = 0; i < ours.length; i++) {
    final id = ours[i];
    if (inBase.contains(id) || placed.contains(id)) continue;
    var at = -1;
    for (var j = i - 1; j >= 0; j--) {
      final idx = out.indexOf(ours[j]);
      if (idx >= 0) {
        at = idx + 1;
        // Past the later side's own insertions right after the neighbour.
        while (at < out.length &&
            !inBase.contains(out[at]) &&
            !inOurs.contains(out[at])) {
          at++;
        }
        break;
      }
    }
    if (at < 0) {
      at = 0;
      for (var j = i + 1; j < ours.length; j++) {
        final idx = out.indexOf(ours[j]);
        if (idx >= 0) {
          at = idx;
          break;
        }
      }
    }
    out.insert(at, id);
    placed.add(id);
  }
  return out;
}

bool _listEq(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Flows
// ---------------------------------------------------------------------------

/// One unit of a flow: a block mark, a UTF-16 code unit of text, or an embed.
class _Unit {
  final int key;
  final String? mark;
  final String? text;
  final String? embedType;
  final Map<String, dynamic> attrs;
  final Map<String, dynamic> props;

  const _Unit(
    this.key, {
    this.mark,
    this.text,
    this.embedType,
    this.attrs = const {},
    this.props = const {},
  });

  bool get isMark => mark != null;
}

class _Interner {
  final Map<String, int> _ids = {};
  int of(String s) => _ids.putIfAbsent(s, () => 0x10000 + _ids.length);
}

class _Flow {
  final List<_Unit> units = [];
  final Map<String, int> markIndex = {};
  final Map<String, int> blockLength = {};
  final List<String> ids;

  _Flow(this.ids, Map<String, dynamic>? Function(String) entryOf,
      _Interner interner) {
    for (final id in ids) {
      markIndex[id] = units.length;
      units.add(_Unit(interner.of('m\u0000$id'), mark: id));
      final content = entryOf(id)?[BlockFields.inlineContent];
      var length = 0;
      if (content is InlineContent) {
        for (final item in content.items) {
          switch (item) {
            case TextItem(:final text, :final attrs):
              for (var i = 0; i < text.length; i++) {
                units.add(
                    _Unit(text.codeUnitAt(i), text: text[i], attrs: attrs));
              }
              length += text.length;
            case EmbedItem(:final embedType, :final attrs, :final properties):
              units.add(_Unit(
                interner.of('e\u0000$embedType\u0000${_canonical(properties)}'),
                embedType: embedType,
                attrs: attrs,
                props: properties,
              ));
              length++;
          }
        }
      }
      blockLength[id] = length;
    }
  }

  /// The block owning unit [index] (the nearest mark at or before it).
  int markBefore(int index) {
    for (var i = index; i >= 0; i--) {
      if (units[i].isMark) return i;
    }
    return -1;
  }
}

String _canonical(Object? value) {
  try {
    return jsonEncode(_canon(value));
  } catch (_) {
    return value.toString();
  }
}

Object? _canon(Object? value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _canon(value[k])};
  }
  if (value is Iterable) return value.map(_canon).toList();
  return value.toString();
}

/// An anchor of a selection endpoint in a flow.
class _Anchor {
  final int unit;

  /// `true`: the endpoint is right after [unit]; `false`: right before it.
  final bool left;
  const _Anchor(this.unit, this.left);
}

_Anchor? _anchorIn(_Flow flow, Position p) {
  final mark = flow.markIndex[p.blockId.value];
  if (mark == null) return null;
  final length = flow.blockLength[p.blockId.value] ?? 0;
  final offset = p.offset.clamp(0, length);
  if (offset > 0) return _Anchor(mark + offset, true);
  if (length > 0) return _Anchor(mark + 1, false);
  return _Anchor(mark, true);
}

/// A mapped position: [position] is null when the endpoint's anchor is gone.
class _Mapped {
  final Position? position;
  const _Mapped(this.position);
}

// ---------------------------------------------------------------------------
// Tree merge (the slow path)
// ---------------------------------------------------------------------------

class _TreeMerge {
  final TreeDelta d;
  final Map<String, Map<String, dynamic>> live;

  /// The transactions since the step (theirs), and the step's own ones
  /// (ours → base); `null` when unknown.
  final List<(int, List<List<FlowStep>?>)>? records;
  final List<(int, List<List<FlowStep>?>)>? own;
  final int treeIndex;
  final String? rootId;

  final Map<String, Map<String, dynamic>?> writes = {};

  late _Flow _x; // base: the step's after-state
  late _Flow _o; // ours: the step's before-state
  late _Flow _t; // theirs: the current document
  late SequenceAlignment _xo;
  late SequenceAlignment _xt;
  final List<_Unit> _out = [];
  late List<int> _outOfO;

  /// The surviving marks, in order: block id → start index in [_out].
  final List<(String, int)> _marks = [];
  final Set<String> _markUniverse = {};

  _TreeMerge(
      this.d, this.live, this.records, this.own, this.treeIndex, this.rootId);

  /// The deletion identity of each ours character the step deleted (when
  /// its own transactions are known): a restored one is revived under it.
  final Map<int, String> _oursTombs = {};
  late List<int> _outOfT;

  void run() {
    final liveView = MapTableView(live);
    final order = documentOrder(liveView, rootId);
    final inlineOrder = <String>[
      for (final k in order)
        if (isInlineBearing(live[k])) k,
    ];
    final inlineIndex = <String, int>{
      for (var i = 0; i < inlineOrder.length; i++) inlineOrder[i]: i,
    };
    final touched = d.touched.toSet();

    List<String> theirsWindow(Iterable<String> extra, bool withNeighbours) {
      final ids = <String>{
        for (final k in [...touched, ...extra])
          if (inlineIndex.containsKey(k)) k,
      };
      if (withNeighbours) {
        for (final k in touched) {
          final i = inlineIndex[k];
          if (i == null) continue;
          if (i > 0) ids.add(inlineOrder[i - 1]);
          if (i + 1 < inlineOrder.length) ids.add(inlineOrder[i + 1]);
        }
      }
      final sorted = ids.toList()
        ..sort((a, b) => inlineIndex[a]!.compareTo(inlineIndex[b]!));
      // The block before the window takes content a removed leading mark
      // leaves behind.
      if (sorted.isNotEmpty) {
        final first = inlineIndex[sorted.first]!;
        if (first > 0) sorted.insert(0, inlineOrder[first - 1]);
      }
      return sorted;
    }

    final interner = _Interner();
    _x = _Flow(d.flowAfter, (k) => d.after[k], interner);
    _o = _Flow(d.flowBefore, (k) => d.before[k], interner);
    _xo = own == null ? _alignFlows(_x, _o) : _ownAlignment(own!);
    final tracked = records == null ? null : _track(records!);
    if (tracked != null) {
      // The step's characters followed through every later transaction.
      final holders = <String>{
        for (final p in tracked)
          if (p != null) p.$1,
      };
      _t = _Flow(theirsWindow(holders, false), (k) => live[k], interner);
      _xt = _trackedAlignment(tracked);
    } else {
      _t = _Flow(theirsWindow(const [], true), (k) => live[k], interner);
      _xt = _alignFlows(_x, _t);
    }
    _mergeFlows();
    _mergeStructure(liveView);
  }

  /// Where each content unit of the base flow is now: followed through the
  /// flow steps of [records] (`null`: deleted since; marks stay `null`).
  List<(String, int)?> _track(List<(int, List<List<FlowStep>?>)> records) {
    final units = _unitsOf(_x);
    trackUnits(units.values.toList(), records, treeIndex);
    return [
      for (var i = 0; i < _x.units.length; i++)
        if (units[i]?.block case final b?) (b, units[i]!.offset) else null,
    ];
  }

  /// A [TrackedUnit] at each content unit of [flow], by unit index.
  static Map<int, TrackedUnit> _unitsOf(_Flow flow) {
    final out = <int, TrackedUnit>{};
    String? block;
    var mark = 0;
    for (var i = 0; i < flow.units.length; i++) {
      final u = flow.units[i];
      if (u.isMark) {
        block = u.mark;
        mark = i;
      } else if (block != null) {
        out[i] = TrackedUnit(block, i - mark - 1);
      }
    }
    return out;
  }

  /// The base ↔ ours alignment given by the step's own transactions: each
  /// ours character followed to where the step left it.
  SequenceAlignment _ownAlignment(List<(int, List<List<FlowStep>?>)> own) {
    final units = _unitsOf(_o);
    trackUnits(units.values.toList(), own, treeIndex);
    final pairs = <(int, int)>[];
    for (final e in units.entries) {
      final u = e.value;
      final block = u.block;
      if (block == null) {
        if (u.tomb != null) _oursTombs[e.key] = u.tomb!;
        continue;
      }
      final mark = _x.markIndex[block];
      if (mark == null) continue;
      if (u.offset < 0 || u.offset >= (_x.blockLength[block] ?? 0)) continue;
      final xi = mark + 1 + u.offset;
      if (_x.units[xi].key != _o.units[e.key].key) continue;
      pairs.add((xi, e.key));
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    return _withMarks(_x, _o, _increasing(pairs));
  }

  /// The base ↔ theirs alignment given by the [tracked] positions: the
  /// followed characters (an increasing subset, each still the same unit),
  /// plus the marks of the blocks that sit between them.
  SequenceAlignment _trackedAlignment(List<(String, int)?> tracked) {
    final xn = _x.units.length;
    final pairs = <(int, int)>[];
    for (var i = 0; i < xn; i++) {
      final p = tracked[i];
      if (p == null) continue;
      final mark = _t.markIndex[p.$1];
      if (mark == null) continue;
      if (p.$2 < 0 || p.$2 >= (_t.blockLength[p.$1] ?? 0)) continue;
      final ti = mark + 1 + p.$2;
      if (_t.units[ti].key != _x.units[i].key) continue;
      pairs.add((i, ti));
    }
    return _withMarks(_x, _t, _increasing(pairs));
  }

  /// The alignment of two flows: their characters by a diff (marks left
  /// out, so a block boundary never out-votes a character), then the marks.
  static SequenceAlignment _alignFlows(_Flow a, _Flow b) {
    final ai = <int>[];
    final bi = <int>[];
    for (var i = 0; i < a.units.length; i++) {
      if (!a.units[i].isMark) ai.add(i);
    }
    for (var i = 0; i < b.units.length; i++) {
      if (!b.units[i].isMark) bi.add(i);
    }
    final content = alignSequences(
      [for (final i in ai) a.units[i].key],
      [for (final i in bi) b.units[i].key],
    );
    final pairs = <(int, int)>[
      for (var k = 0; k < ai.length; k++)
        if (content.matchA[k] >= 0) (ai[k], bi[content.matchA[k]]),
    ];
    return _withMarks(a, b, pairs);
  }

  /// [pairs] (increasing character matches) plus each mark present in both
  /// flows that still sits between its aligned neighbours.
  static SequenceAlignment _withMarks(
      _Flow a, _Flow b, List<(int, int)> pairs) {
    final an = a.units.length;
    final bn = b.units.length;
    final matchA = Int32List(an)..fillRange(0, an, -1);
    final matchB = Int32List(bn)..fillRange(0, bn, -1);
    for (final (i, j) in pairs) {
      matchA[i] = j;
      matchB[j] = i;
    }
    for (final e in a.markIndex.entries) {
      final bj = b.markIndex[e.key];
      if (bj == null) continue;
      final ai = e.value;
      var prev = -1;
      for (var i = ai - 1; i >= 0; i--) {
        if (matchA[i] >= 0) {
          prev = matchA[i];
          break;
        }
      }
      var next = bn;
      for (var i = ai + 1; i < an; i++) {
        if (matchA[i] >= 0) {
          next = matchA[i];
          break;
        }
      }
      if (prev < bj && bj < next && matchB[bj] < 0) {
        matchA[ai] = bj;
        matchB[bj] = ai;
      }
    }
    return SequenceAlignment(matchA, matchB);
  }

  /// The longest subsequence of [pairs] (sorted by their first index) whose
  /// second index increases.
  static List<(int, int)> _increasing(List<(int, int)> pairs) {
    if (pairs.length < 2) return pairs;
    var ok = true;
    for (var i = 1; i < pairs.length; i++) {
      if (pairs[i].$2 <= pairs[i - 1].$2) {
        ok = false;
        break;
      }
    }
    if (ok) return pairs;
    final tails = <int>[];
    final prev = List<int>.filled(pairs.length, -1);
    for (var i = 0; i < pairs.length; i++) {
      var lo = 0;
      var hi = tails.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (pairs[tails[mid]].$2 < pairs[i].$2) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo > 0) prev[i] = tails[lo - 1];
      if (lo == tails.length) {
        tails.add(i);
      } else {
        tails[lo] = i;
      }
    }
    final out = <(int, int)>[];
    for (var i = tails.isEmpty ? -1 : tails.last; i >= 0; i = prev[i]) {
      out.add(pairs[i]);
    }
    return out.reversed.toList();
  }

  void _mergeFlows() {
    final xn = _x.units.length;
    final insO = List<List<int>>.generate(xn + 1, (_) => []);
    final insT = List<List<int>>.generate(xn + 1, (_) => []);
    final gapOfT = List<int>.filled(_t.units.length, -1);
    var last = -1;
    for (var i = 0; i < _o.units.length; i++) {
      final xi = _xo.matchB[i];
      if (xi >= 0) {
        last = xi;
      } else {
        insO[last + 1].add(i);
      }
    }
    last = -1;
    for (var i = 0; i < _t.units.length; i++) {
      final xi = _xt.matchB[i];
      if (xi >= 0) {
        last = xi;
      } else {
        insT[last + 1].add(i);
        gapOfT[i] = last + 1;
      }
    }
    _outOfO = List<int>.filled(_o.units.length, -1);
    _outOfT = List<int>.filled(_t.units.length, -1);
    final markPosO = <int, int>{};
    final markPosT = <int, int>{};
    for (var g = 0; g <= xn; g++) {
      for (final ti in insT[g]) {
        final u = _t.units[ti];
        if (u.isMark) {
          markPosT[ti] = _out.length;
        } else {
          _outOfT[ti] = _out.length;
          _out.add(u);
        }
      }
      for (final oi in insO[g]) {
        final u = _o.units[oi];
        if (u.isMark) {
          markPosO[oi] = _out.length;
        } else {
          _outOfO[oi] = _out.length;
          _out.add(u);
        }
      }
      if (g == xn) break;
      final x = _x.units[g];
      final oi = _xo.matchA[g];
      final ti = _xt.matchA[g];
      if (x.isMark) {
        if (oi >= 0) markPosO[oi] = _out.length;
        if (ti >= 0) markPosT[ti] = _out.length;
      } else if (oi >= 0 && ti >= 0) {
        _outOfO[oi] = _out.length;
        _outOfT[ti] = _out.length;
        _out.add(_mergeUnit(x, _o.units[oi], _t.units[ti]));
      }
    }

    // Marks: presence and position, three-way.
    _markUniverse
      ..addAll(_x.markIndex.keys)
      ..addAll(_o.markIndex.keys)
      ..addAll(_t.markIndex.keys);
    final placed = <(String, int)>[];
    for (final id in _markUniverse) {
      final xi = _x.markIndex[id];
      final oi = _o.markIndex[id];
      final ti = _t.markIndex[id];
      final inX = xi != null;
      final inO = oi != null;
      final inT = ti != null;
      final present = inX == inT ? inO : inT;
      if (!present) continue;
      bool fromOurs;
      if (inO && inT) {
        if (inX) {
          final aligned = _xt.matchA[xi] == ti;
          final g = gapOfT[ti];
          fromOurs = aligned || (g >= 0 && (g == xi || g == xi + 1));
        } else {
          fromOurs = false;
        }
      } else {
        fromOurs = inO;
      }
      final pos = fromOurs ? markPosO[oi] : markPosT[ti];
      placed.add((id, pos ?? _out.length));
    }
    // Order: by position; ties keep the later order, with the reverted
    // side's marks merged in.
    final byPos = <int, List<String>>{};
    for (final (id, pos) in placed) {
      byPos.putIfAbsent(pos, () => []).add(id);
    }
    final positions = byPos.keys.toList()..sort();
    for (final pos in positions) {
      final group = byPos[pos]!;
      List<String> sortedBy(Map<String, int> index) {
        final l = [
          for (final id in group)
            if (index.containsKey(id)) id,
        ]..sort((a, b) => index[a]!.compareTo(index[b]!));
        return l;
      }

      final ordered = group.length == 1
          ? group
          : mergeIdLists(sortedBy(_x.markIndex), sortedBy(_o.markIndex),
                  sortedBy(_t.markIndex))
              .where(group.contains)
              .toList();
      for (final id in group) {
        if (!ordered.contains(id)) ordered.add(id);
      }
      for (final id in ordered) {
        _marks.add((id, pos));
      }
    }
  }

  _Unit _mergeUnit(_Unit x, _Unit o, _Unit t) {
    final attrs = _merge3Map(x.attrs, o.attrs, t.attrs);
    final props = x.embedType == null
        ? const <String, dynamic>{}
        : _merge3Map(x.props, o.props, t.props);
    return _Unit(
      t.key,
      text: t.text,
      embedType: t.embedType,
      attrs: twDeepEqual(attrs, t.attrs) ? t.attrs : attrs,
      props:
          x.embedType == null || twDeepEqual(props, t.props) ? t.props : props,
    );
  }

  /// The start index of each surviving mark's content in [_out] (the first
  /// mark also owns any content before it).
  int _startOf(int markOrdinal) =>
      markOrdinal == 0 ? 0 : _marks[markOrdinal].$2;

  InlineContent _contentOf(int markOrdinal) {
    final start = _startOf(markOrdinal);
    final end = markOrdinal + 1 < _marks.length
        ? _marks[markOrdinal + 1].$2
        : _out.length;
    final items = <InlineItem>[];
    for (var i = start; i < end; i++) {
      final u = _out[i];
      if (u.embedType != null) {
        items.add(EmbedItem(
          embedType: u.embedType!,
          attrs: u.attrs,
          properties: u.props,
        ));
      } else {
        items.add(TextItem(text: u.text ?? '', attrs: u.attrs));
      }
    }
    return InlineContent(mergeAdjacentTextItems(items));
  }

  /// The block and offset of output character [j].
  (String, int) _positionOf(int j) {
    var ordinal = 0;
    for (var i = 0; i < _marks.length; i++) {
      if (_startOf(i) <= j) ordinal = i;
    }
    return (_marks[ordinal].$1, j - _startOf(ordinal));
  }

  /// The exact [FlowStep] of this revert: where each current character goes,
  /// and which characters the step had deleted it brings back.
  FlowStep flowStep() {
    final beforeLengths = [for (final id in _t.ids) _t.blockLength[id] ?? 0];
    final afterIds = [for (final m in _marks) m.$1];
    final afterLengths = <int>[
      for (var i = 0; i < _marks.length; i++)
        (i + 1 < _marks.length ? _marks[i + 1].$2 : _out.length) - _startOf(i),
    ];
    final moves = <int>[
      for (var i = 0; i < _t.units.length; i++)
        if (!_t.units[i].isMark) _outOfT[i],
    ];
    final revived = <String, (String, int)>{};
    if (_marks.isNotEmpty) {
      _oursTombs.forEach((oi, tomb) {
        final j = _outOfO[oi];
        if (j >= 0) revived[tomb] = _positionOf(j);
      });
    }
    return flowStepFromMoves(
        _t.ids, beforeLengths, afterIds, afterLengths, moves, revived);
  }

  // -------------------------------------------------------------------------
  // Structure
  // -------------------------------------------------------------------------

  void _mergeStructure(MapTableView liveView) {
    final touched = d.touched.toSet();
    final finalMarks = <String, int>{
      for (var i = 0; i < _marks.length; i++) _marks[i].$1: i,
    };
    final universe = <String>{...touched, ..._markUniverse};
    final exists = <String, bool>{};
    for (final k in universe) {
      final c = live[k];
      if (_markUniverse.contains(k) && (c == null || isInlineBearing(c))) {
        exists[k] = finalMarks.containsKey(k);
      } else if (touched.contains(k)) {
        final eA = d.after[k] != null;
        final eB = d.before[k] != null;
        final eC = c != null;
        exists[k] = eA == eC ? eB : eC;
      } else {
        exists[k] = c != null;
      }
    }
    bool finalExists(String id) => exists[id] ?? live[id] != null;
    String? parentFinal(String k) {
      final c = live[k];
      if (c != null) return parentOf(c);
      return parentOf(d.before[k] ?? d.after[k]);
    }

    // A parent with a surviving child survives.
    for (var changed = true; changed;) {
      changed = false;
      for (final k in universe) {
        if (exists[k] != true) continue;
        final p = parentFinal(k);
        if (p != null && exists[p] == false) {
          exists[p] = true;
          changed = true;
        }
      }
      for (final k in universe) {
        if (exists[k] != false || live[k] == null) continue;
        final kids = childrenIn(liveView, k) ?? const [];
        if (kids.any(finalExists)) {
          exists[k] = true;
          changed = true;
        }
      }
    }

    // Fields.
    final fields = <String, Map<String, dynamic>>{};
    Map<String, dynamic> fieldsOf(String k) => fields.putIfAbsent(k, () {
          final a = d.after[k];
          final b = d.before[k];
          final c = live[k];
          Map<String, dynamic> f;
          if (!touched.contains(k) || (c != null && a == null && b == null)) {
            f = Map<String, dynamic>.of(c ?? const {});
          } else if (c == null) {
            f = Map<String, dynamic>.of(b ?? a ?? const {});
          } else {
            f = _merge3Fields(a ?? const {}, b ?? const {}, c);
          }
          final ordinal = finalMarks[k];
          if (ordinal != null) {
            final content = _contentOf(ordinal);
            final current = c?[BlockFields.inlineContent];
            final same = current is InlineContent &&
                twDeepEqual(
                    InlineContent(mergeAdjacentTextItems(current.items)),
                    content);
            f[BlockFields.inlineContent] = same ? current : content;
          }
          return f;
        });

    // Children lists.
    final stored = <String>{...d.childrenBefore.keys, ...d.childrenAfter.keys};
    final parents = <String>{...stored};
    for (final k in universe) {
      final c = live[k];
      if (c != null && exists[k] == false) {
        final p = parentOf(c);
        if (p != null) parents.add(p);
      }
    }
    final lists = <String, List<String>>{};
    final theirsLists = <String, List<String>>{};
    for (final p in parents) {
      if (!finalExists(p)) continue;
      final theirs = childrenIn(liveView, p) ?? const <String>[];
      theirsLists[p] = theirs;
      final merged = stored.contains(p)
          ? mergeIdLists(d.childrenAfter[p] ?? const [],
              d.childrenBefore[p] ?? const [], theirs)
          : theirs;
      lists[p] = [
        for (final id in merged)
          if (finalExists(id)) id
      ];
    }
    // One parent per child: prefer the current one, else the reverted one.
    final owners = <String, List<String>>{};
    lists.forEach((p, l) {
      for (final id in l) {
        owners.putIfAbsent(id, () => []).add(p);
      }
    });
    owners.forEach((id, ps) {
      if (ps.length < 2) return;
      final preferred = parentFinal(id);
      final keep = ps.contains(preferred) ? preferred : ps.first;
      for (final p in ps) {
        if (p != keep) lists[p]!.remove(id);
      }
    });
    // A restored block with no home is dropped.
    for (var changed = true; changed;) {
      changed = false;
      for (final k in universe) {
        if (exists[k] != true || live[k] != null) continue;
        final p = parentOf(d.before[k] ?? d.after[k]);
        if (p == null) continue;
        if (!(lists[p]?.contains(k) ?? false)) {
          exists[k] = false;
          for (final l in lists.values) {
            l.remove(k);
          }
          changed = true;
        }
      }
    }

    // Links.
    final linked = <String, Map<String, dynamic>>{};
    Map<String, dynamic> linkFields(String id) => linked.putIfAbsent(id, () {
          if (universe.contains(id)) return fieldsOf(id);
          return Map<String, dynamic>.of(live[id] ?? const {});
        });
    void setOrRemove(Map<String, dynamic> f, String key, String? value) {
      if (value == null) {
        f.remove(key);
      } else {
        f[key] = value;
      }
    }

    lists.forEach((p, l) {
      final theirs = theirsLists[p] ?? const <String>[];
      if (_listEq(l, theirs) &&
          l.every((id) => live[id] != null) &&
          (!universe.contains(p) || live[p] != null)) {
        return; // unchanged
      }
      final pf = linkFields(p);
      setOrRemove(pf, BlockFields.firstChildId, l.isEmpty ? null : l.first);
      setOrRemove(pf, BlockFields.lastChildId, l.isEmpty ? null : l.last);
      for (var i = 0; i < l.length; i++) {
        final f = linkFields(l[i]);
        f[BlockFields.parentId] = p;
        setOrRemove(f, BlockFields.prevSiblingId, i > 0 ? l[i - 1] : null);
        setOrRemove(
            f, BlockFields.nextSiblingId, i + 1 < l.length ? l[i + 1] : null);
      }
    });

    // Writes.
    for (final k in universe) {
      if (exists[k] == true) {
        final f = linked[k] ?? fieldsOf(k);
        if (!twDeepEqual(f, live[k])) writes[k] = f;
      } else if (live[k] != null) {
        writes[k] = null;
      }
    }
    linked.forEach((id, f) {
      if (universe.contains(id)) return;
      if (!twDeepEqual(f, live[id])) writes[id] = f;
    });
  }

  // -------------------------------------------------------------------------
  // Selection anchors
  // -------------------------------------------------------------------------

  /// [p] (relative to the step's before-state) in the reverted document;
  /// `null` when [p]'s block is not part of this merge.
  _Mapped? mapOurs(Position p) {
    final anchor = _anchorIn(_o, p);
    if (anchor == null) return null;
    final u = _o.units[anchor.unit];
    if (u.isMark) {
      for (var i = 0; i < _marks.length; i++) {
        if (_marks[i].$1 == u.mark) {
          return _Mapped(Position(blockId: BlockId(u.mark!), offset: 0));
        }
      }
      return const _Mapped(null);
    }
    final j = _outOfO[anchor.unit];
    if (j < 0 || _marks.isEmpty) return const _Mapped(null);
    var ordinal = 0;
    for (var i = 0; i < _marks.length; i++) {
      if (_startOf(i) <= j) ordinal = i;
    }
    final offset = j - _startOf(ordinal) + (anchor.left ? 1 : 0);
    return _Mapped(
        Position(blockId: BlockId(_marks[ordinal].$1), offset: offset));
  }

  /// [p] (relative to the step's after-state) in the current document.
  _Mapped? mapBaseToTheirs(Position p) {
    final anchor = _anchorIn(_x, p);
    if (anchor == null) return null;
    final u = _x.units[anchor.unit];
    if (u.isMark) {
      return _t.markIndex.containsKey(u.mark)
          ? _Mapped(Position(blockId: BlockId(u.mark!), offset: 0))
          : const _Mapped(null);
    }
    final ti = _xt.matchA[anchor.unit];
    if (ti < 0) return const _Mapped(null);
    final mark = _t.markBefore(ti);
    if (mark < 0) return const _Mapped(null);
    final offset = ti - mark - 1 + (anchor.left ? 1 : 0);
    return _Mapped(
        Position(blockId: BlockId(_t.units[mark].mark!), offset: offset));
  }
}
