/// Pure-Dart CSS 9.5.1 float environment for print layout.
///
/// Port of `packages/print/src/layout/float-context.ts`
/// (`createFloatEnvironment`), plus the Dart [LineExclusions] seam the IFC
/// queries (TS `ifc.ts` `effectiveLineDims` reads `ctx.floatEnv` directly).
///
/// Coordinates are LOGICAL: `inlineOffset` from the BFC content box's
/// inline-start edge, `blockOffset` in the BFC's (document-cumulative) flow
/// frame. Sides are logical (`inline-start` / `inline-end`); the physical
/// `left` / `right` of [FloatSide] are normalized against the context
/// [FloatContext.direction] (a Dart convenience — TS floats are logical only).
library;

import 'dart:math' as math;

import '../../render/render_node.dart';
import '../../styles/style.dart' show Float, Clear;
import '../../styles/writing_mode.dart';

/// Supported float sides (physical `left`/`right` and logical
/// `inlineStart`/`inlineEnd`).
enum FloatSide {
  left,
  right,
  inlineStart,
  inlineEnd;

  /// The logical side of a cascaded `float` value (`null` for `none`).
  static FloatSide? fromFloat(Float float) => switch (float) {
        Float.none => null,
        Float.inlineStart => FloatSide.inlineStart,
        Float.inlineEnd => FloatSide.inlineEnd,
      };
}

/// Supported `clear` values.
enum ClearSide {
  none,
  left,
  right,
  both,
  inlineStart,
  inlineEnd;

  /// The logical side of a cascaded `clear` value.
  static ClearSide fromClear(Clear clear) => switch (clear) {
        Clear.none => ClearSide.none,
        Clear.inlineStart => ClearSide.inlineStart,
        Clear.inlineEnd => ClearSide.inlineEnd,
        Clear.both => ClearSide.both,
      };
}

/// A placed float rectangle in logical BFC coordinates (TS `PlacedFloat`).
class PlacedFloat {
  /// Normalized logical side (`FloatSide.inlineStart` or `FloatSide.inlineEnd`).
  final FloatSide side;
  final double inlineOffset;
  final double blockOffset;
  final double inlineSize;
  final double blockSize;

  const PlacedFloat({
    required this.side,
    required this.inlineOffset,
    required this.blockOffset,
    required this.inlineSize,
    required this.blockSize,
  });

  double get blockEnd => blockOffset + blockSize;
  double get inlineEnd => inlineOffset + inlineSize;

  /// This float translated by [dy] on the block axis.
  PlacedFloat shiftedBy(double dy) => dy == 0
      ? this
      : PlacedFloat(
          side: side,
          inlineOffset: inlineOffset,
          blockOffset: blockOffset + dy,
          inlineSize: inlineSize,
          blockSize: blockSize);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlacedFloat &&
          side == other.side &&
          inlineOffset == other.inlineOffset &&
          blockOffset == other.blockOffset &&
          inlineSize == other.inlineSize &&
          blockSize == other.blockSize;

  @override
  int get hashCode =>
      Object.hash(side, inlineOffset, blockOffset, inlineSize, blockSize);

  @override
  String toString() => 'PlacedFloat($side, inline: $inlineOffset+$inlineSize, '
      'block: $blockOffset+$blockSize)';
}

/// A float that did not fit the remaining block space on its page and was
/// deferred to the next page (TS `PushedFloat`): only the cascaded node and
/// its side — sizes are recomputed on the landing page.
class PushedFloat {
  final RenderNode node;
  final FloatSide side;
  const PushedFloat({required this.node, required this.side});
}

/// Result of placing (or peeking) a float in a [FloatContext].
class FloatPlacement {
  final double blockOffset;
  final double inlineOffset;

  const FloatPlacement({
    required this.blockOffset,
    required this.inlineOffset,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FloatPlacement &&
          blockOffset == other.blockOffset &&
          inlineOffset == other.inlineOffset;

  @override
  int get hashCode => Object.hash(blockOffset, inlineOffset);

  @override
  String toString() => 'FloatPlacement(block: $blockOffset, '
      'inline: $inlineOffset)';
}

/// Inline sizes occupied by floats at one block offset (TS
/// `availableInlineSizeAt` result).
class FloatInsets {
  /// Inline size occupied on the inline-start side.
  final double inlineStartSize;

  /// Inline size occupied on the inline-end side.
  final double inlineEndSize;

  const FloatInsets(
      {required this.inlineStartSize, required this.inlineEndSize});

  static const none = FloatInsets(inlineStartSize: 0, inlineEndSize: 0);

  bool get isEmpty => inlineStartSize == 0 && inlineEndSize == 0;

  @override
  bool operator ==(Object other) =>
      other is FloatInsets &&
      other.inlineStartSize == inlineStartSize &&
      other.inlineEndSize == inlineEndSize;

  @override
  int get hashCode => Object.hash(inlineStartSize, inlineEndSize);

  @override
  String toString() => 'FloatInsets($inlineStartSize, $inlineEndSize)';
}

/// Available inline band for a line box at a given block offset.
class AvailableLineBand {
  /// Inline offset where the line can start (occupied by start-side floats).
  final double inlineStart;

  /// Inline offset where the line must end (`containingInlineSize - endInset`).
  final double inlineEnd;

  /// Width occupied by inline-start floats at this block offset.
  final double inlineStartInset;

  /// Width occupied by inline-end floats at this block offset.
  final double inlineEndInset;

  const AvailableLineBand({
    required this.inlineStart,
    required this.inlineEnd,
    required this.inlineStartInset,
    required this.inlineEndInset,
  });

  /// Net available inline width (`>= 0`).
  double get availableWidth => math.max(0.0, inlineEnd - inlineStart);
}

FloatSide _normalizeFloatSide(FloatSide side, Direction direction) {
  return switch (side) {
    FloatSide.inlineStart => FloatSide.inlineStart,
    FloatSide.inlineEnd => FloatSide.inlineEnd,
    FloatSide.left =>
      direction == Direction.rtl ? FloatSide.inlineEnd : FloatSide.inlineStart,
    FloatSide.right =>
      direction == Direction.rtl ? FloatSide.inlineStart : FloatSide.inlineEnd,
  };
}

/// CSS 9.5.1 float environment (TS `FloatEnvironment`): one per BFC root;
/// tracks placed floats and computes placement per the rules:
///   - a float must not overlap an earlier float on the same side;
///   - when a float doesn't fit at the requested block-offset, it's pushed
///     below the next float bottom.
class FloatContext {
  final Direction direction;
  final List<PlacedFloat> _placed = [];
  final List<PushedFloat> _pushed = [];

  FloatContext({this.direction = Direction.ltr});

  /// Unmodifiable view of all placed floats in placement order (TS
  /// `getPlacedFloats`).
  List<PlacedFloat> get placedFloats => List.unmodifiable(_placed);

  /// Whether no float was placed.
  bool get isEmpty => _placed.isEmpty;

  /// Active floats overlapping [blockOffset].
  List<PlacedFloat> activeFloatsAt(double blockOffset) {
    return [
      for (final f in _placed)
        if (blockOffset >= f.blockOffset && blockOffset < f.blockEnd) f,
    ];
  }

  /// Inline size occupied per side at [blockOffset] (TS
  /// `availableInlineSizeAt` / `activeAt`).
  ///
  /// TS parity: the inline-end occupancy is the MAX inline size of the active
  /// inline-end floats (TS assumes each inline-end float is flush with the
  /// container end), while the inline-start one is the max inline END edge.
  FloatInsets availableInlineSizeAt(
    double blockOffset, [
    double containingInlineSize = 0,
  ]) {
    var startSize = 0.0;
    var endSize = 0.0;
    for (final f in _placed) {
      if (blockOffset < f.blockOffset) continue;
      if (blockOffset >= f.blockEnd) continue;
      if (f.side == FloatSide.inlineStart) {
        startSize = math.max(startSize, f.inlineOffset + f.inlineSize);
      } else {
        endSize = math.max(endSize, f.inlineSize);
      }
    }
    if (startSize == 0 && endSize == 0) return FloatInsets.none;
    return FloatInsets(inlineStartSize: startSize, inlineEndSize: endSize);
  }

  /// The available inline band at [blockOffset] within
  /// [containingInlineSize].
  AvailableLineBand availableLineBand(
    double blockOffset,
    double containingInlineSize,
  ) {
    final insets = availableInlineSizeAt(blockOffset, containingInlineSize);
    final start = insets.inlineStartSize;
    final end = math.max(start, containingInlineSize - insets.inlineEndSize);
    return AvailableLineBand(
      inlineStart: start,
      inlineEnd: end,
      inlineStartInset: insets.inlineStartSize,
      inlineEndInset: insets.inlineEndSize,
    );
  }

  /// Smallest float block-bottom strictly greater than [blockOffset], or
  /// [blockOffset] if no float bottom lies strictly below (so a caller can
  /// detect "no progress").
  double nextFloatBottomBelow(double blockOffset) {
    var candidate = double.infinity;
    for (final f in _placed) {
      final bottom = f.blockEnd;
      if (bottom > blockOffset && bottom < candidate) {
        candidate = bottom;
      }
    }
    return candidate.isInfinite ? blockOffset : candidate;
  }

  /// Lowest float block-edge across all placed floats (`0.0` if none).
  double lowestFloatBlockEdge() {
    var bottom = 0.0;
    for (final f in _placed) {
      if (f.blockEnd > bottom) bottom = f.blockEnd;
    }
    return bottom;
  }

  /// Pure landing computation (TS `computeLanding`): reads but never mutates
  /// the placed floats.
  FloatPlacement _computeLanding(
    FloatSide normalizedSide,
    double requestedBlockOffset,
    double inlineSize,
    double containingInlineSize,
  ) {
    var candidateY = requestedBlockOffset;
    for (var iter = 0; iter < 1000; iter++) {
      final active = availableInlineSizeAt(candidateY, containingInlineSize);
      final free =
          containingInlineSize - active.inlineStartSize - active.inlineEndSize;
      if (free >= inlineSize) {
        final inlineOffset = normalizedSide == FloatSide.inlineStart
            ? active.inlineStartSize
            : containingInlineSize - active.inlineEndSize - inlineSize;
        return FloatPlacement(
          blockOffset: candidateY,
          inlineOffset: inlineOffset,
        );
      }
      final next = nextFloatBottomBelow(candidateY);
      if (next <= candidateY) {
        // No float below: place anyway (overflows the container).
        final inlineOffset = normalizedSide == FloatSide.inlineStart
            ? 0.0
            : math.max(0.0, containingInlineSize - inlineSize);
        return FloatPlacement(
          blockOffset: candidateY,
          inlineOffset: inlineOffset,
        );
      }
      candidateY = next;
    }
    throw StateError('FloatContext: exceeded placement iteration limit');
  }

  /// Non-mutating query returning where a float would land without placing
  /// it (TS `peekPlaceFloat`).
  FloatPlacement peekPlaceFloat({
    required FloatSide side,
    required double requestedBlockOffset,
    required double inlineSize,
    required double containingInlineSize,
  }) {
    final normalized = _normalizeFloatSide(side, direction);
    return _computeLanding(
      normalized,
      requestedBlockOffset,
      inlineSize,
      containingInlineSize,
    );
  }

  /// Place a float per CSS 9.5.1 and record it in this context.
  FloatPlacement placeFloat({
    required FloatSide side,
    required double requestedBlockOffset,
    required double inlineSize,
    required double blockSize,
    required double containingInlineSize,
  }) {
    final normalized = _normalizeFloatSide(side, direction);
    final landing = _computeLanding(
      normalized,
      requestedBlockOffset,
      inlineSize,
      containingInlineSize,
    );
    _placed.add(PlacedFloat(
      side: normalized,
      inlineOffset: landing.inlineOffset,
      blockOffset: landing.blockOffset,
      inlineSize: inlineSize,
      blockSize: blockSize,
    ));
    return landing;
  }

  /// Inject a pre-placed float verbatim (TS `seedPlaced`: e.g. a float
  /// shadow carried across pages). No placement logic runs.
  void seedPlaced(PlacedFloat placed) {
    _placed.add(placed);
  }

  /// Record a float deferred to the next page (TS `pushFloat`). Pushing does
  /// NOT create an exclusion region nor affect placement / clearance.
  void pushFloat(PushedFloat pushed) => _pushed.add(pushed);

  /// The floats pushed to the next page, in push order (TS `pushedFloats`).
  List<PushedFloat> get pushedFloats => List.unmodifiable(_pushed);

  /// The cleared block-offset `>= currentBlockOffset` below every placed
  /// float matching [side] (TS `clearance`; physical sides normalize against
  /// [direction]).
  double clear(ClearSide side, double currentBlockOffset) {
    if (side == ClearSide.none) return currentBlockOffset;
    var bottom = currentBlockOffset;
    final matchStart = side == ClearSide.both ||
        side == ClearSide.inlineStart ||
        (side == ClearSide.left && direction == Direction.ltr) ||
        (side == ClearSide.right && direction == Direction.rtl);
    final matchEnd = side == ClearSide.both ||
        side == ClearSide.inlineEnd ||
        (side == ClearSide.right && direction == Direction.ltr) ||
        (side == ClearSide.left && direction == Direction.rtl);

    for (final f in _placed) {
      final matches = (matchStart && f.side == FloatSide.inlineStart) ||
          (matchEnd && f.side == FloatSide.inlineEnd);
      if (matches && f.blockEnd > bottom) {
        bottom = f.blockEnd;
      }
    }
    return bottom;
  }

  /// TS `clearance` spelling of [clear].
  double clearance(ClearSide side, double currentBlockOffset) =>
      clear(side, currentBlockOffset);

  /// Release (prune) floats whose bottom edge is at or above [blockOffset],
  /// returning the number of floats released.
  int releaseFloatsAtOrAbove(double blockOffset) {
    final before = _placed.length;
    _placed.removeWhere((f) => f.blockEnd <= blockOffset);
    return before - _placed.length;
  }

  /// A copy of this context (placed floats only).
  FloatContext copy() =>
      FloatContext(direction: direction).._placed.addAll(_placed);

  /// Lowest block-offset where this context differs from [prev], or
  /// [double.infinity] if identical.
  double dirtyBlockOffsetSince(FloatContext prev) {
    if (identical(prev, this)) return double.infinity;
    final prevFloats = prev._placed;
    final currFloats = _placed;
    var minDirty = double.infinity;
    final maxLen = math.max(prevFloats.length, currFloats.length);
    for (var i = 0; i < maxLen; i++) {
      final p = i < prevFloats.length ? prevFloats[i] : null;
      final c = i < currFloats.length ? currFloats[i] : null;
      if (p == null || c == null || p != c) {
        final offset = p?.blockOffset ?? c?.blockOffset ?? 0.0;
        if (offset < minDirty) minDirty = offset;
      }
    }
    return minDirty;
  }
}

/// The float exclusions an inline formatting context wraps against (TS
/// `ifc.ts` `effectiveLineDims` / the float push-below loop).
///
/// Block offsets are in the IFC's OWN frame (the first line's top is the
/// paragraph's content top); [flowOffset] maps them to the float
/// environment's frame (TS `paraFlowStart + (lineBlockOffset -
/// blockOffset)`).
class LineExclusions {
  final FloatContext env;

  /// The float-environment block offset of the IFC frame's origin.
  final double flowOffset;

  const LineExclusions(this.env, this.flowOffset);

  /// Float insets at IFC-frame block offset [y].
  FloatInsets insetsAt(double y) => env.availableInlineSizeAt(flowOffset + y);

  /// The smallest float bottom strictly below IFC-frame [y], in the IFC
  /// frame; [y] itself when none.
  double nextFloatBottomBelow(double y) =>
      env.nextFloatBottomBelow(flowOffset + y) - flowOffset;

  /// Whether some float reaches below IFC-frame [y] (the IFC may be narrowed
  /// at or after it).
  bool affectsFrom(double y) => env.lowestFloatBlockEdge() > flowOffset + y;

  /// The floats that can affect a box starting at IFC-frame [y], relative to
  /// the IFC frame (a layout-cache key: equal signatures ⇒ equal wraps).
  List<PlacedFloat> signatureFrom(double y) => [
        for (final f in env._placed)
          if (f.blockEnd > flowOffset + y) f.shiftedBy(-flowOffset),
      ];
}
