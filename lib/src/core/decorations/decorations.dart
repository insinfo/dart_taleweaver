/// View-only decorations: inline highlights, zero-width widgets, and block decorations.
///
/// Port of `decorations/decorations.ts`.
library;

import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/position_mapping.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';

/// Underline visual style for a [DecorationStyle].
class DecorationUnderline {
  final String? color;

  /// One of `'solid'`, `'wavy'`, `'dotted'`, `'dashed'`.
  final String? style;

  const DecorationUnderline({this.color, this.style});
}

/// Engine-drawn visual style shared by all backends.
class DecorationStyle {
  final String? backgroundColor;
  final DecorationUnderline? underline;

  const DecorationStyle({this.backgroundColor, this.underline});
}

/// Shared visual attributes for any decoration.
class DecorationAttrs {
  final DecorationStyle? style;
  final String? cssClass;
  final Map<String, String>? attributes;

  const DecorationAttrs({
    this.style,
    this.cssClass,
    this.attributes,
  });
}

/// Base class for all view-only decorations.
sealed class Decoration {
  final String id;
  final DecorationStyle? style;
  final String? cssClass;
  final Map<String, String>? attributes;
  final Object? data;

  const Decoration({
    required this.id,
    this.style,
    this.cssClass,
    this.attributes,
    this.data,
  });
}

/// Styles a text range `[from, to]`. Cross-block ranges decorate each block's slice.
class InlineDecoration extends Decoration {
  final Position from;
  final Position to;
  final bool inclusiveStart;
  final bool inclusiveEnd;

  const InlineDecoration({
    required super.id,
    required this.from,
    required this.to,
    this.inclusiveStart = false,
    this.inclusiveEnd = false,
    super.style,
    super.cssClass,
    super.attributes,
    super.data,
  });

  InlineDecoration copyWithPositions(Position nextFrom, Position nextTo) =>
      InlineDecoration(
        id: id,
        from: nextFrom,
        to: nextTo,
        inclusiveStart: inclusiveStart,
        inclusiveEnd: inclusiveEnd,
        style: style,
        cssClass: cssClass,
        attributes: attributes,
        data: data,
      );
}

/// Inserts non-document content at [at] without consuming any offset.
class WidgetDecoration extends Decoration {
  final Position at;
  final Assoc side;
  final String? text;
  final Object Function(Object doc)? toDom;

  const WidgetDecoration({
    required super.id,
    required this.at,
    this.side = Assoc.after,
    this.text,
    this.toDom,
    super.style,
    super.cssClass,
    super.attributes,
    super.data,
  });

  WidgetDecoration copyWithPosition(Position nextAt) => WidgetDecoration(
        id: id,
        at: nextAt,
        side: side,
        text: text,
        toDom: toDom,
        style: style,
        cssClass: cssClass,
        attributes: attributes,
        data: data,
      );
}

/// Applies attributes/visuals to a whole block.
class BlockDecoration extends Decoration {
  final BlockId blockId;

  const BlockDecoration({
    required super.id,
    required this.blockId,
    super.style,
    super.cssClass,
    super.attributes,
    super.data,
  });
}

/// One block's slice of an [InlineDecoration]: offsets `[start, end)`.
class InlineSegment {
  final InlineDecoration decoration;
  final int start;
  final int end;

  const InlineSegment({
    required this.decoration,
    required this.start,
    required this.end,
  });
}

/// Everything a backend needs to draw one block's decorations.
class BlockDecorations {
  final List<InlineSegment> inline;
  final List<WidgetDecoration> widgets;
  final List<BlockDecoration> block;

  const BlockDecorations({
    this.inline = const [],
    this.widgets = const [],
    this.block = const [],
  });

  bool get isEmpty => inline.isEmpty && widgets.isEmpty && block.isEmpty;
}

const BlockDecorations emptyBlockDecorations = BlockDecorations();

/// Immutable, block-indexed set of decorations valid against one [Document].
///
/// Mapping re-indexes only the decorations in the transition's dirty blocks;
/// per-block views keep reference identity for untouched blocks.
class DecorationSet {
  final Map<BlockId, BlockDecorations> _byBlock;
  final List<Decoration> _decorations;

  /// Decoration → the blocks it is indexed in (identity-keyed).
  final Map<Decoration, List<BlockId>> _blocksOf;

  /// Provenance for cheap diffs: the set this one was mapped / patched from,
  /// and the blocks it re-indexed.
  final DecorationSet? _base;
  final Set<BlockId>? _touched;

  DecorationSet._(this._byBlock, this._decorations, this._blocksOf,
      [this._base, this._touched]);

  /// Every decoration in the set.
  List<Decoration> get decorations => _decorations;

  /// The decorations to draw in [blockId] (shared empty value when none).
  BlockDecorations forBlock(BlockId blockId) =>
      _byBlock[blockId] ?? emptyBlockDecorations;

  /// Block IDs that have at least one decoration.
  Iterable<BlockId> blockIds() => _byBlock.keys;

  bool get isEmpty => _decorations.isEmpty;
}

/// Shared empty [DecorationSet].
final DecorationSet emptyDecorationSet = DecorationSet._(
    const {}, const [], Map<Decoration, List<BlockId>>.identity());

/// The decorations covering [position]: inline slices whose `[start, end)`
/// contains its offset, and widgets anchored exactly at it (`decorationsAt`).
List<Decoration> decorationsAt(DecorationSet set, Position position) {
  final block = set.forBlock(position.blockId);
  final out = <Decoration>[];
  for (final seg in block.inline) {
    if (seg.start <= position.offset && position.offset < seg.end) {
      out.add(seg.decoration);
    }
  }
  for (final w in block.widgets) {
    if (w.at.offset == position.offset) out.add(w);
  }
  return out;
}

class _BlockBuilder {
  final inline = <InlineSegment>[];
  final widgets = <WidgetDecoration>[];
  final block = <BlockDecoration>[];

  /// Freeze the slot (TS `freezeBlock`): inline slices by `(start, end)`,
  /// widgets by `(offset, side)` — both stable.
  BlockDecorations build() => BlockDecorations(
        inline: List.unmodifiable(_stableSorted(
            inline,
            (x, y) =>
                x.start - y.start != 0 ? x.start - y.start : x.end - y.end)),
        widgets: List.unmodifiable(
            _stableSorted<WidgetDecoration>(widgets, _widgetOrder)),
        block: List.unmodifiable(block),
      );
}

List<T> _stableSorted<T>(List<T> xs, int Function(T, T) cmp) {
  final indexed = [for (var i = 0; i < xs.length; i++) (i, xs[i])];
  indexed.sort((a, b) {
    final c = cmp(a.$2, b.$2);
    return c != 0 ? c : a.$1 - b.$1;
  });
  return [for (final e in indexed) e.$2];
}

int _assocSign(Assoc a) => a == Assoc.before ? -1 : 1;

int _widgetOrder(WidgetDecoration x, WidgetDecoration y) {
  final d = x.at.offset - y.at.offset;
  return d != 0 ? d : _assocSign(x.side) - _assocSign(y.side);
}

/// The offset length of [id]'s inline content, or `null` when [id] is not a
/// leaf (text-bearing) block of [document].
int? _leafLength(Document document, BlockId id) {
  final content = resolveBlock(document, id)?.block.inlineContent;
  return content == null ? null : inlineContentLength(content);
}

/// Index [d] into [builders]; returns the blocks it landed in, or `null` when
/// it does not resolve in [document].
///
/// Port of `indexDecoration` (`decorations.ts`).
List<BlockId>? _indexDecoration(
  Document document,
  Decoration d,
  Map<BlockId, _BlockBuilder> builders,
) {
  switch (d) {
    case BlockDecoration():
      if (resolveBlock(document, d.blockId) == null) return null;
      (builders[d.blockId] ??= _BlockBuilder()).block.add(d);
      return [d.blockId];
    case WidgetDecoration():
      final len = _leafLength(document, d.at.blockId);
      if (len == null || d.at.offset < 0 || d.at.offset > len) return null;
      (builders[d.at.blockId] ??= _BlockBuilder()).widgets.add(d);
      return [d.at.blockId];
    case InlineDecoration():
      final fromLen = _leafLength(document, d.from.blockId);
      final toLen = _leafLength(document, d.to.blockId);
      if (fromLen == null || toLen == null) return null;
      if (d.from.offset < 0 ||
          d.from.offset > fromLen ||
          d.to.offset < 0 ||
          d.to.offset > toLen) {
        return null;
      }
      if (d.from.blockId == d.to.blockId) {
        if (d.from.offset >= d.to.offset) return null;
        (builders[d.from.blockId] ??= _BlockBuilder()).inline.add(
              InlineSegment(
                  decoration: d, start: d.from.offset, end: d.to.offset),
            );
        return [d.from.blockId];
      }
      final List<BlockRange> ranges;
      try {
        if (comparePositions(document, d.from, d.to) >= 0) return null;
        ranges =
            iterateSpan(document, Span(anchor: d.from, focus: d.to)).toList();
      } catch (_) {
        // Different selection contexts / unreachable: not a drawable range.
        return null;
      }
      final blocks = <BlockId>[];
      for (final r in ranges) {
        // An empty piece is kept only at the range's two ends: a
        // paragraph-boundary suggestion's range `[(L, len), (R, 0)]` covers
        // no character, and its ¶ (drawn on L or R) is styled through these
        // zero-length segments.
        if (r.rangeEnd <= r.rangeStart &&
            r.block.id != d.from.blockId &&
            r.block.id != d.to.blockId) {
          continue;
        }
        (builders[r.block.id] ??= _BlockBuilder()).inline.add(
              InlineSegment(
                  decoration: d, start: r.rangeStart, end: r.rangeEnd),
            );
        blocks.add(r.block.id);
      }
      return blocks.isEmpty ? null : blocks;
  }
}

/// Build an immutable [DecorationSet] indexed against [document].
///
/// Decorations that do not resolve in [document] (unknown block, offset past
/// the end, inverted or empty same-block range, endpoints in different
/// selection contexts) are dropped — they are not part of the set's
/// [DecorationSet.decorations] either: a host result computed against an
/// older document must not break the editor. A cross-block range keeps its
/// EMPTY pieces at its two end blocks (the ¶ of a paragraph-boundary
/// suggestion is styled through them); empty pieces in between are dropped.
DecorationSet createDecorationSet(
  Document document,
  Iterable<Decoration> decorations,
) {
  final builders = <BlockId, _BlockBuilder>{};
  final indexed = <Decoration>[];
  final blocksOf = Map<Decoration, List<BlockId>>.identity();
  for (final d in decorations) {
    if (blocksOf.containsKey(d)) continue;
    final blocks = _indexDecoration(document, d, builders);
    if (blocks != null) {
      indexed.add(d);
      blocksOf[d] = blocks;
    }
  }
  if (indexed.isEmpty) return emptyDecorationSet;
  final byBlock = <BlockId, BlockDecorations>{
    for (final entry in builders.entries) entry.key: entry.value.build(),
  };
  return DecorationSet._(
      Map.unmodifiable(byBlock), List.unmodifiable(indexed), blocksOf);
}

/// Carry one decoration through [mapping] (TS `mapDecoration`): `null` when it
/// no longer maps; the same instance when nothing moved.
Decoration? _mapDecoration(
    Decoration d, PositionMapping mapping, Document next) {
  switch (d) {
    case BlockDecoration():
      // ProseMirror: a node decoration survives only while its node maps
      // intact — a block split, merged into, renamed or removed drops it.
      return resolveBlock(next, d.blockId) == null ||
              mapping.restructured(d.blockId)
          ? null
          : d;
    case WidgetDecoration():
      final m = mapping.map(d.at, d.side).position;
      if (m == null) return null;
      return m == d.at ? d : d.copyWithPosition(m);
    case InlineDecoration():
      final from = mapping
          .map(d.from, d.inclusiveStart ? Assoc.before : Assoc.after)
          .position;
      final to = mapping
          .map(d.to, d.inclusiveEnd ? Assoc.after : Assoc.before)
          .position;
      if (from == null || to == null) return null;
      if (from == d.from && to == d.to) return d;
      return d.copyWithPositions(from, to);
  }
}

/// Map a [DecorationSet] across a state transition using [mapping].
///
/// Inline ranges shrink/grow with edits (edge behaviour from
/// `inclusiveStart`/`inclusiveEnd`); a decoration whose range is entirely
/// deleted disappears, as does a widget whose position is unmappable and a
/// block decoration whose block was removed or restructured. Only decorations
/// indexed in the transition's dirty blocks are re-mapped and re-indexed;
/// everything else is reused by reference.
DecorationSet mapDecorationSet(
  DecorationSet set,
  Document nextDocument,
  PositionMapping mapping,
) {
  if (set.isEmpty || mapping.identity) return set;
  final dirty = mapping.dirty;
  if (dirty == null) {
    // Unknown change set: map everything.
    final mapped = <Decoration>[];
    for (final d in set.decorations) {
      final m = _mapDecoration(d, mapping, nextDocument);
      if (m != null) mapped.add(m);
    }
    return createDecorationSet(nextDocument, mapped);
  }
  // Candidates: every decoration drawn in a dirty block (a multi-block inline
  // range is indexed in each block it covers).
  final candidates = Set<Decoration>.identity();
  for (final id in dirty) {
    final b = set.forBlock(id);
    for (final x in b.inline) {
      candidates.add(x.decoration);
    }
    candidates.addAll(b.widgets);
    candidates.addAll(b.block);
  }
  if (candidates.isEmpty) return set;
  final replacements = <Decoration>[];
  for (final d in candidates) {
    final m = _mapDecoration(d, mapping, nextDocument);
    if (m != null) replacements.add(m);
  }
  return _rebuild(set, candidates, replacements, nextDocument);
}

/// [set] with [removed] dropped and [added] indexed against [next]; blocks
/// whose view did not change keep it by reference (TS `rebuild`).
DecorationSet _rebuild(
  DecorationSet set,
  Set<Decoration> removed,
  List<Decoration> added,
  Document next,
) {
  final touched = <BlockId>{};
  for (final d in removed) {
    touched.addAll(set._blocksOf[d] ?? const <BlockId>[]);
  }
  final builders = <BlockId, _BlockBuilder>{};
  final indexed = Map<Decoration, List<BlockId>>.identity();
  for (final d in added) {
    if (indexed.containsKey(d)) continue;
    final blocks = _indexDecoration(next, d, builders);
    if (blocks != null) indexed[d] = blocks;
  }
  touched.addAll(builders.keys);

  final byBlock = Map<BlockId, BlockDecorations>.of(set._byBlock);
  for (final id in touched) {
    final old = set.forBlock(id);
    final slot = builders[id] ?? _BlockBuilder();
    for (final x in old.inline) {
      if (!removed.contains(x.decoration)) slot.inline.add(x);
    }
    for (final w in old.widgets) {
      if (!removed.contains(w)) slot.widgets.add(w);
    }
    for (final k in old.block) {
      if (!removed.contains(k)) slot.block.add(k);
    }
    final fresh = slot.build();
    if (fresh.isEmpty) {
      byBlock.remove(id);
    } else {
      byBlock[id] = _blockDecosEqual(old, fresh) ? old : fresh;
    }
  }

  final blocksOf = Map<Decoration, List<BlockId>>.identity();
  final decorations = <Decoration>[];
  for (final d in set.decorations) {
    if (removed.contains(d)) {
      final again = indexed.remove(d);
      if (again == null) continue;
      blocksOf[d] = again;
    } else {
      blocksOf[d] = set._blocksOf[d] ?? const [];
    }
    decorations.add(d);
  }
  for (final e in indexed.entries) {
    if (blocksOf.containsKey(e.key)) continue;
    blocksOf[e.key] = e.value;
    decorations.add(e.key);
  }
  if (decorations.isEmpty) return emptyDecorationSet;
  return DecorationSet._(Map.unmodifiable(byBlock),
      List.unmodifiable(decorations), blocksOf, set, touched);
}

/// The blocks a decoration names directly (its endpoints).
List<BlockId> _blocksOfDecoration(Decoration d) => switch (d) {
      BlockDecoration() => [d.blockId],
      WidgetDecoration() => [d.at.blockId],
      InlineDecoration() => [d.from.blockId, d.to.blockId],
    };

/// Replace every decoration drawn in [blocks] with [replacements] (indexed
/// against [document]), leaving all other blocks untouched.
DecorationSet patchDecorationSet(
  DecorationSet set,
  Document document,
  Set<BlockId> blocks,
  Iterable<Decoration> replacements,
) {
  final added = replacements.toList();
  final removed = Set<Decoration>.identity();
  for (final id in blocks) {
    final b = set.forBlock(id);
    for (final x in b.inline) {
      removed.add(x.decoration);
    }
    removed.addAll(b.widgets);
    removed.addAll(b.block);
  }
  // A decoration naming a patched block that did not index there (e.g. an
  // unresolvable endpoint) is replaced too.
  for (final d in set.decorations) {
    if (_blocksOfDecoration(d).any(blocks.contains)) removed.add(d);
  }
  if (removed.isEmpty && added.isEmpty) return set;
  return _rebuild(set, removed, added, document);
}

/// A read-only union of several sets drawn in argument order (later sets
/// nest inside earlier ones). A block decorated by only one layer returns that
/// layer's per-block view by reference.
DecorationSet mergeDecorationSets(List<DecorationSet> layers) {
  final live = layers.where((l) => !l.isEmpty).toList();
  if (live.isEmpty) return emptyDecorationSet;
  if (live.length == 1) return live.single;

  final allDecorations = <Decoration>[];
  final blocksOf = Map<Decoration, List<BlockId>>.identity();
  final ids = <BlockId>{};
  for (final layer in live) {
    allDecorations.addAll(layer.decorations);
    blocksOf.addAll(layer._blocksOf);
    ids.addAll(layer.blockIds());
  }
  final byBlock = <BlockId, BlockDecorations>{};
  for (final id in ids) {
    final parts = [
      for (final l in live)
        if (!identical(l.forBlock(id), emptyBlockDecorations)) l.forBlock(id),
    ];
    if (parts.isEmpty) continue;
    byBlock[id] = parts.length == 1
        ? parts.single
        : BlockDecorations(
            inline: List.unmodifiable([for (final p in parts) ...p.inline]),
            widgets: List.unmodifiable(_stableSorted<WidgetDecoration>(
                [for (final p in parts) ...p.widgets], _widgetOrder)),
            block: List.unmodifiable([for (final p in parts) ...p.block]),
          );
  }
  return DecorationSet._(
      Map.unmodifiable(byBlock), List.unmodifiable(allDecorations), blocksOf);
}

/// Block ids whose drawn decorations differ between [prev] and [next].
///
/// Proportional to the change when [next] was derived from [prev] (mapped /
/// patched); otherwise a full value comparison over both sets' blocks.
Set<BlockId> changedDecorationBlocks(DecorationSet prev, DecorationSet next) {
  if (identical(prev, next)) return <BlockId>{};
  final changed = <BlockId>{};
  if (identical(next._base, prev) && next._touched != null) {
    for (final id in next._touched) {
      if (!_blockDecosEqual(prev.forBlock(id), next.forBlock(id))) {
        changed.add(id);
      }
    }
    return changed;
  }
  final all = <BlockId>{...prev.blockIds(), ...next.blockIds()};
  for (final id in all) {
    if (!_blockDecosEqual(prev.forBlock(id), next.forBlock(id))) {
      changed.add(id);
    }
  }
  return changed;
}

/// Whether two decorations DRAW the same (id + visual attrs). Value-based,
/// so a host that rebuilds an equal set every change re-draws nothing. `data`
/// is not compared (TS `sameLook`).
bool _sameLook(Decoration x, Decoration y) {
  if (identical(x, y)) return true;
  final xs = x.style, ys = y.style;
  return x.id == y.id &&
      x.cssClass == y.cssClass &&
      xs?.backgroundColor == ys?.backgroundColor &&
      xs?.underline?.color == ys?.underline?.color &&
      xs?.underline?.style == ys?.underline?.style &&
      (xs?.underline == null) == (ys?.underline == null) &&
      _recordEqual(x.attributes, y.attributes);
}

bool _recordEqual(Map<String, String>? a, Map<String, String>? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

bool _blockDecosEqual(BlockDecorations a, BlockDecorations b) {
  if (identical(a, b)) return true;
  if (a.inline.length != b.inline.length ||
      a.widgets.length != b.widgets.length ||
      a.block.length != b.block.length) {
    return false;
  }
  for (var i = 0; i < a.inline.length; i++) {
    final x = a.inline[i], y = b.inline[i];
    if (x.start != y.start || x.end != y.end) return false;
    if (!_sameLook(x.decoration, y.decoration)) return false;
  }
  for (var i = 0; i < a.widgets.length; i++) {
    final x = a.widgets[i], y = b.widgets[i];
    if (!_sameLook(x, y)) return false;
    if (x.at.offset != y.at.offset ||
        x.side != y.side ||
        x.text != y.text ||
        x.toDom != y.toDom) {
      return false;
    }
  }
  for (var i = 0; i < a.block.length; i++) {
    if (!_sameLook(a.block[i], b.block[i])) return false;
  }
  return true;
}
