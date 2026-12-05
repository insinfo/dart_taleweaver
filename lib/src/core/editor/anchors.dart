/// Host-held positions / ranges that stay correct through every later edit.
///
/// Port of `editor/anchors.ts`.
library;

import '../perf/perf_trace.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/extract_text.dart';
import '../state/position_mapping.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import 'mapping_log.dart';

/// Options for creating an [Anchor].
class AnchorOptions {
  /// Range only: insertions exactly at an edge join the range (default false —
  /// the range keeps its content; text typed at its edges stays outside).
  final bool? inclusive;

  /// Point only: which side the point sticks to on an insertion at it
  /// (default [Assoc.after]).
  final Assoc? assoc;

  const AnchorOptions({this.inclusive, this.assoc});
}

/// A live tracked point or range in a document.
abstract class Anchor {
  /// Current start (the point for a point anchor). Last known value once [deleted].
  Position get from;

  /// Current end (equals [from] for a point anchor).
  Position get to;

  /// The anchored content no longer exists (an edge's content deleted / unmappable).
  bool get deleted;

  /// The range's text differs from its text at creation (or [deleted]).
  bool get changed;

  /// Whether [dispose] has been called.
  bool get disposed;

  /// Stop tracking (frees it from the set).
  void dispose();
}

/// A set of [Anchor]s indexed by covered leaf blocks for O(dirty) advancement.
abstract class AnchorSet {
  /// Track `[from, to]` (or the point [from]) in [document], the controller's
  /// current document.
  Anchor create(
    Document document,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]);

  /// Like [create], but [from] / [to] are positions in an older document
  /// [version]: they are mapped to [current] through [log] first.
  ///
  /// Returns `null` when that version is no longer mappable (aged out of the
  /// log) or the content is already gone; the anchor starts `changed` when the
  /// range was edited since that version.
  Anchor? createAt(
    MappingLog log,
    Document current,
    Document version,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]);

  /// Carry every live anchor through one document transition.
  void advance(Document prev, Document next, PositionMapping mapping);

  /// Live anchor count.
  int get size;
}

class _AnchorImpl implements Anchor {
  final bool point;
  @override
  Position from;
  @override
  Position to;
  final Assoc fromAssoc;
  final Assoc toAssoc;
  final String text;
  final void Function(_AnchorImpl) _onDispose;

  /// Leaf blocks the anchor is indexed under (every block its span covers).
  Set<BlockId> indexed = const {};
  @override
  bool deleted = false;
  @override
  bool changed = false;
  @override
  bool disposed = false;

  _AnchorImpl({
    required this.point,
    required this.from,
    required this.to,
    required this.fromAssoc,
    required this.toAssoc,
    required this.text,
    required void Function(_AnchorImpl) onDispose,
  }) : _onDispose = onDispose;

  @override
  void dispose() {
    if (disposed) return;
    disposed = true;
    _onDispose(this);
  }
}

/// The anchored text (empty for a point / an unreadable span).
String _rangeText(Document document, Position from, Position to) {
  if (from == to) return '';
  try {
    return extractText(document, Span(anchor: from, focus: to));
  } catch (_) {
    return '';
  }
}

/// Snapshot the anchor's blocks in the current state so the next transition's
/// diff mapping has warm snapshots even for off-screen anchored paragraphs.
void _warm(Document document, Position from, Position to) {
  resolveBlock(document, from.blockId);
  if (to.blockId != from.blockId) {
    resolveBlock(document, to.blockId);
  }
}

class _AnchorSetImpl implements AnchorSet {
  final Map<BlockId, Set<_AnchorImpl>> _byBlock = {};
  int _size = 0;

  @override
  int get size => _size;

  List<BlockId> _covered(Document document, _AnchorImpl a) {
    if (a.from.blockId == a.to.blockId) return [a.from.blockId];
    try {
      return [
        for (final seg
            in iterateSpan(document, Span(anchor: a.from, focus: a.to)))
          seg.block.id,
      ];
    } catch (_) {
      return [a.from.blockId, a.to.blockId];
    }
  }

  void _index(_AnchorImpl a, List<BlockId> blocks) {
    recordSample('anchors.reindexed', 0);
    a.indexed = Set<BlockId>.of(blocks);
    for (final id in blocks) {
      (_byBlock[id] ??= <_AnchorImpl>{}).add(a);
    }
  }

  void _unindex(_AnchorImpl a) {
    for (final id in a.indexed) {
      final set = _byBlock[id];
      if (set == null) continue;
      set.remove(a);
      if (set.isEmpty) _byBlock.remove(id);
    }
    a.indexed = const {};
  }

  void _drop(_AnchorImpl a) {
    _unindex(a);
    _size--;
  }

  void _remap(_AnchorImpl a, Document next, PositionMapping mapping) {
    final wasEmpty = a.from == a.to;
    final f = mapping.map(a.from, a.fromAssoc);
    final t = a.point ? f : mapping.map(a.to, a.toAssoc);
    // A point is deleted only when the content on BOTH of its sides went.
    final otherAssoc = a.fromAssoc == Assoc.after ? Assoc.before : Assoc.after;
    final pointGone =
        a.point && f.deleted && mapping.map(a.from, otherAssoc).deleted;
    if (f.position == null || t.position == null || pointGone) {
      a.deleted = true;
      a.changed = true;
      return;
    }
    final touched = !a.point && mapping.touches(a.from, a.to);
    a.from = f.position!;
    a.to = t.position!;
    if (!a.point && comparePositions(next, a.from, a.to) > 0) {
      a.to = a.from; // never inverted
    }
    if (!a.point && !wasEmpty && a.from == a.to) {
      a.deleted = true; // all of the range's content was removed
      a.changed = true;
      return;
    }
    if (touched && !a.changed) {
      a.changed = _rangeText(next, a.from, a.to) != a.text;
    }
  }

  _AnchorImpl _make(
    Document document,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]) {
    final point = to == null;
    final end = to ?? from;
    late final Position start;
    late final Position stop;
    if (!point && comparePositions(document, end, from) < 0) {
      start = end;
      stop = from;
    } else {
      start = from;
      stop = end;
    }
    final inclusive = options.inclusive == true;
    final pointAssoc = options.assoc ?? Assoc.after;
    final a = _AnchorImpl(
      point: point,
      from: start,
      to: stop,
      fromAssoc: point ? pointAssoc : (inclusive ? Assoc.before : Assoc.after),
      toAssoc: point ? pointAssoc : (inclusive ? Assoc.after : Assoc.before),
      text: point ? '' : _rangeText(document, start, stop),
      onDispose: (x) {
        if (!x.deleted) _drop(x);
      },
    );
    _index(a, _covered(document, a));
    _warm(document, a.from, a.to);
    _size++;
    return a;
  }

  @override
  Anchor create(
    Document document,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]) =>
      _make(document, from, to, options);

  @override
  Anchor? createAt(
    MappingLog log,
    Document current,
    Document version,
    Position from, [
    Position? to,
    AnchorOptions options = const AnchorOptions(),
  ]) {
    if (identical(version, current)) return _make(current, from, to, options);
    final mapping = log.mappingFrom(version);
    if (mapping == null) return null;
    final inclusive = options.inclusive == true;
    if (to == null) {
      final assoc = options.assoc ?? Assoc.after;
      final r = mapping.map(from, assoc);
      final other = assoc == Assoc.after ? Assoc.before : Assoc.after;
      final gone = r.deleted && mapping.map(from, other).deleted;
      return r.position == null || gone
          ? null
          : _make(current, r.position!, null, options);
    }
    final f =
        mapping.map(from, inclusive ? Assoc.before : Assoc.after).position;
    final t = mapping.map(to, inclusive ? Assoc.after : Assoc.before).position;
    if (f == null || t == null) return null;
    if (from != to && f == t) return null; // content removed
    final anchor = _make(current, f, t, options);
    if (mapping.touches(from, to)) anchor.changed = true;
    return anchor;
  }

  @override
  void advance(Document prev, Document next, PositionMapping mapping) {
    if (mapping.identity || _size == 0) return;
    final visit = <_AnchorImpl>{};
    final dirty = mapping.dirty;
    if (dirty == null) {
      for (final set in _byBlock.values) {
        visit.addAll(set);
      }
    } else {
      for (final id in dirty) {
        final set = _byBlock[id];
        if (set != null) visit.addAll(set);
      }
    }
    for (final a in visit) {
      recordSample('anchors.remapped', 0);
      final from = a.from;
      final to = a.to;
      final blocks = a.indexed;
      _remap(a, next, mapping);
      if (a.deleted) {
        _unindex(a);
        _size--;
        continue;
      }
      var structural = dirty == null;
      if (!structural) {
        for (final id in dirty) {
          if (!blocks.contains(id)) {
            structural = true;
            break;
          }
        }
      }
      if (from.blockId != a.from.blockId ||
          to.blockId != a.to.blockId ||
          structural) {
        _unindex(a);
        _index(a, _covered(next, a));
      }
      _warm(next, a.from, a.to);
    }
  }
}

/// Create a new [AnchorSet].
AnchorSet createAnchorSet() => _AnchorSetImpl();

/// Map [position] from an older document [version] to [current] through [log]:
/// returns a [MappedPosition], or `null` when the version has aged out of the
/// bounded log (or precedes a document replacement).
MappedPosition? mapPositionFrom(
  MappingLog log,
  Document current,
  Document version,
  Position position, [
  Assoc assoc = Assoc.after,
]) {
  if (identical(version, current)) {
    return MappedPosition(position: position, deleted: false);
  }
  final mapping = log.mappingFrom(version);
  return mapping?.map(position, assoc);
}
