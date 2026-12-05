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
class DecorationSet {
  final Map<BlockId, BlockDecorations> _byBlock;
  final List<Decoration> _decorations;

  DecorationSet._(this._byBlock, this._decorations);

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
final DecorationSet emptyDecorationSet = DecorationSet._(const {}, const []);

class _BlockBuilder {
  final inline = <InlineSegment>[];
  final widgets = <WidgetDecoration>[];
  final block = <BlockDecoration>[];

  BlockDecorations build() => BlockDecorations(
        inline: List.unmodifiable(inline),
        widgets: List.unmodifiable(widgets),
        block: List.unmodifiable(block),
      );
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
  for (final d in decorations) {
    if (_indexDecoration(document, d, builders) != null) indexed.add(d);
  }
  if (indexed.isEmpty) return emptyDecorationSet;
  final byBlock = <BlockId, BlockDecorations>{
    for (final entry in builders.entries) entry.key: entry.value.build(),
  };
  return DecorationSet._(Map.unmodifiable(byBlock), List.unmodifiable(indexed));
}

/// Map a [DecorationSet] across a state transition using [mapping].
DecorationSet mapDecorationSet(
  DecorationSet set,
  Document nextDocument,
  PositionMapping mapping,
) {
  if (set.isEmpty || mapping.identity) return set;
  if (mapping.dirty == null) return emptyDecorationSet;

  final dirty = mapping.dirty!;
  final nextDecorations = <Decoration>[];
  var anyChanged = false;

  for (final d in set.decorations) {
    if (d is InlineDecoration) {
      final touchesStart = dirty.contains(d.from.blockId);
      final touchesEnd = dirty.contains(d.to.blockId);
      if (!touchesStart && !touchesEnd && !mapping.touches(d.from, d.to)) {
        nextDecorations.add(d);
        continue;
      }
      anyChanged = true;
      final mappedFrom = mapping.map(
        d.from,
        d.inclusiveStart ? Assoc.before : Assoc.after,
      );
      final mappedTo = mapping.map(
        d.to,
        d.inclusiveEnd ? Assoc.after : Assoc.before,
      );
      if (mappedFrom.position == null || mappedTo.position == null) continue;
      if (resolveBlock(nextDocument, mappedFrom.position!.blockId) == null ||
          resolveBlock(nextDocument, mappedTo.position!.blockId) == null) {
        continue;
      }
      if (comparePositions(
              nextDocument, mappedFrom.position!, mappedTo.position!) >=
          0) {
        continue; // collapsed to empty — drop
      }
      nextDecorations
          .add(d.copyWithPositions(mappedFrom.position!, mappedTo.position!));
    } else if (d is WidgetDecoration) {
      if (!dirty.contains(d.at.blockId)) {
        nextDecorations.add(d);
        continue;
      }
      anyChanged = true;
      final mapped = mapping.map(d.at, d.side);
      if (mapped.position == null || mapped.deleted) continue;
      if (resolveBlock(nextDocument, mapped.position!.blockId) == null) {
        continue;
      }
      nextDecorations.add(d.copyWithPosition(mapped.position!));
    } else if (d is BlockDecoration) {
      if (!dirty.contains(d.blockId)) {
        nextDecorations.add(d);
        continue;
      }
      if (mapping.restructured(d.blockId) ||
          resolveBlock(nextDocument, d.blockId) == null) {
        anyChanged = true;
        continue;
      }
      nextDecorations.add(d);
    }
  }

  if (!anyChanged) return set;
  return createDecorationSet(nextDocument, nextDecorations);
}

/// Replace decorations touching [blocks] with [replacements], keeping all
/// decorations in untouched blocks.
DecorationSet patchDecorationSet(
  DecorationSet set,
  Document document,
  Set<BlockId> blocks,
  Iterable<Decoration> replacements,
) {
  if (blocks.isEmpty) return set;
  final kept = <Decoration>[];
  for (final d in set.decorations) {
    if (d is InlineDecoration &&
        (blocks.contains(d.from.blockId) || blocks.contains(d.to.blockId))) {
      continue;
    }
    if (d is WidgetDecoration && blocks.contains(d.at.blockId)) continue;
    if (d is BlockDecoration && blocks.contains(d.blockId)) continue;
    kept.add(d);
  }
  kept.addAll(replacements);
  return createDecorationSet(document, kept);
}

/// Merge multiple [DecorationSet] layers bottom-to-top into a single view.
DecorationSet mergeDecorationSets(List<DecorationSet> layers) {
  final nonEmpty = layers.where((l) => !l.isEmpty).toList();
  if (nonEmpty.isEmpty) return emptyDecorationSet;
  if (nonEmpty.length == 1) return nonEmpty.single;

  final allDecorations = <Decoration>[];
  final byBlock = <BlockId, _BlockBuilder>{};
  for (final layer in nonEmpty) {
    allDecorations.addAll(layer.decorations);
    for (final id in layer.blockIds()) {
      final bd = layer.forBlock(id);
      final builder = byBlock[id] ??= _BlockBuilder();
      builder.inline.addAll(bd.inline);
      builder.widgets.addAll(bd.widgets);
      builder.block.addAll(bd.block);
    }
  }
  return DecorationSet._(
    Map.unmodifiable({
      for (final e in byBlock.entries) e.key: e.value.build(),
    }),
    List.unmodifiable(allDecorations),
  );
}

/// Return the set of block IDs whose decorations differ between [prev] and [next].
Set<BlockId> changedDecorationBlocks(DecorationSet prev, DecorationSet next) {
  if (identical(prev, next)) return const <BlockId>{};
  final all = <BlockId>{...prev.blockIds(), ...next.blockIds()};
  final changed = <BlockId>{};
  for (final id in all) {
    final a = prev.forBlock(id);
    final b = next.forBlock(id);
    if (!identical(a, b) && !_blockDecosEqual(a, b)) {
      changed.add(id);
    }
  }
  return changed;
}

bool _blockDecosEqual(BlockDecorations a, BlockDecorations b) {
  if (a.inline.length != b.inline.length ||
      a.widgets.length != b.widgets.length ||
      a.block.length != b.block.length) {
    return false;
  }
  for (var i = 0; i < a.inline.length; i++) {
    if (a.inline[i].decoration.id != b.inline[i].decoration.id ||
        a.inline[i].start != b.inline[i].start ||
        a.inline[i].end != b.inline[i].end) {
      return false;
    }
  }
  for (var i = 0; i < a.widgets.length; i++) {
    if (a.widgets[i].id != b.widgets[i].id ||
        a.widgets[i].at != b.widgets[i].at) {
      return false;
    }
  }
  for (var i = 0; i < a.block.length; i++) {
    if (a.block[i].id != b.block[i].id) return false;
  }
  return true;
}
