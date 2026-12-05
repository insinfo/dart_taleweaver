/// Pure-Dart CSS 9.5.1 float context for print layout.
///
/// Port of `packages/print/src/layout/float-context.ts`.
library;

import 'dart:math' as math;

import '../../styles/writing_mode.dart';

/// Supported float sides (physical `left`/`right` and logical
/// `inlineStart`/`inlineEnd`).
enum FloatSide {
  left,
  right,
  inlineStart,
  inlineEnd,
}

/// Supported `clear` values.
enum ClearSide {
  none,
  left,
  right,
  both,
  inlineStart,
  inlineEnd,
}

/// A placed float rectangle in logical BFC coordinates.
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

/// CSS 9.5.1 float environment tracking placed floats, line-band narrowing,
/// `clear`, and float-bottom release.
class FloatContext {
  final Direction direction;
  final List<PlacedFloat> _placed = [];

  FloatContext({this.direction = Direction.ltr});

  /// Unmodifiable view of all placed floats in placement order.
  List<PlacedFloat> get placedFloats => List.unmodifiable(_placed);

  /// Active floats overlapping [blockOffset].
  List<PlacedFloat> activeFloatsAt(double blockOffset) {
    return [
      for (final f in _placed)
        if (blockOffset >= f.blockOffset && blockOffset < f.blockEnd) f,
    ];
  }

  ({double inlineStartSize, double inlineEndSize}) _activeInsetsAt(
    double blockOffset,
    double containingInlineSize,
  ) {
    var startSize = 0.0;
    var endSize = 0.0;
    for (final f in _placed) {
      if (blockOffset < f.blockOffset || blockOffset >= f.blockEnd) continue;
      if (f.side == FloatSide.inlineStart) {
        startSize = math.max(startSize, f.inlineOffset + f.inlineSize);
      } else {
        endSize = math.max(endSize, containingInlineSize - f.inlineOffset);
      }
    }
    return (inlineStartSize: startSize, inlineEndSize: endSize);
  }

  /// Compute the available inline band at [blockOffset] within
  /// [containingInlineSize].
  AvailableLineBand availableLineBand(
    double blockOffset,
    double containingInlineSize,
  ) {
    final insets = _activeInsetsAt(blockOffset, containingInlineSize);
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
  /// [blockOffset] if no float bottom lies strictly below.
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

  FloatPlacement _computeLanding(
    FloatSide normalizedSide,
    double requestedBlockOffset,
    double inlineSize,
    double containingInlineSize,
  ) {
    var candidateY = requestedBlockOffset;
    for (var iter = 0; iter < 1000; iter++) {
      final active = _activeInsetsAt(candidateY, containingInlineSize);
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

  /// Non-mutating query returning where a float would land without placing it.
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

  /// Inject a pre-placed float verbatim (e.g. float shadow carried across pages).
  void seedPlaced(PlacedFloat placed) {
    _placed.add(placed);
  }

  /// Compute the cleared block-offset `>= currentBlockOffset` below all active
  /// floats matching [side].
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

  /// Release (prune) floats whose bottom edge is at or above [blockOffset],
  /// returning the number of floats released.
  int releaseFloatsAtOrAbove(double blockOffset) {
    final before = _placed.length;
    _placed.removeWhere((f) => f.blockEnd <= blockOffset);
    return before - _placed.length;
  }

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
