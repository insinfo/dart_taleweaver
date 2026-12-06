/// CSS positioning substrate for the BFC: absolute containing blocks
/// (abc), deferred `position: absolute` children and the `position:
/// relative` paint-time offset.
///
/// Port of `packages/print/src/layout/abs-pos-context.ts`, the abc half of
/// `layout-context.ts` (`establishesAbsoluteContainingBlock`,
/// `AbsoluteContainingBlock`, `originFromAbc`) and `resolveRelativeOffset` /
/// `resolveInset` / `resolveBlockInset` from `bfc.ts`.
///
/// Dart has no `LayoutContext` object: [AbsoluteContainingBlockScope] carries
/// the abc half of it (the shared pending list + the `originFromAbc`
/// accumulator) through `layoutBlockTree`'s recursion.
library;

import '../../render/render_node.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/position.dart';
import '../../styles/writing_mode.dart';

/// Whether a box establishes an absolute containing block — the coordinate
/// frame `position: absolute` descendants resolve their `inset*` against
/// (CSS Positioned Layout 3 §3): it is positioned (`relative` / `absolute`)
/// OR carries a non-empty `transform` (CSS Transforms 1 §6).
bool establishesAbsoluteContainingBlock(ComputedStyle cs) {
  if (cs.position == Position.relative || cs.position == Position.absolute) {
    return true;
  }
  return cs.transform.isNotEmpty;
}

/// An abs-pos child captured during the in-flow walk, deferred to the second
/// pass of the box that establishes its abc (TS `PendingAbsChild`).
class PendingAbsChild {
  /// The render node to lay out in the second pass.
  final ElementBox node;

  /// The node's computed style (carries `position` / `inset*` / sizing).
  final ComputedStyle computedStyle;

  /// Where the in-flow algorithm would have placed the box's inline-start,
  /// in the abc-establishing box's own frame (the `auto`-inset fallback).
  final double staticInlineOffset;

  /// The box's static block offset in the abc-establishing box's frame.
  final double staticBlockOffset;

  const PendingAbsChild({
    required this.node,
    required this.computedStyle,
    required this.staticInlineOffset,
    required this.staticBlockOffset,
  });
}

/// The mutable pending list of abs-pos children whose containing block is a
/// given box (TS `AbsPosEnvironment`). Created fresh by the establishing box
/// and shared down its subtree, so a deep abs-pos descendant "rises" to the
/// nearest abc-establishing ancestor, which drains it post-loop.
class AbsPosEnvironment {
  final List<PendingAbsChild> _pending = [];

  /// Register a pending abs-pos child captured during the subtree walk.
  void register(PendingAbsChild child) => _pending.add(child);

  /// The pending children registered against this abc, in document order.
  List<PendingAbsChild> drain() => List.unmodifiable(_pending);
}

/// The abc in effect for a box being laid out (the abc half of TS
/// `LayoutContext`).
class AbsoluteContainingBlockScope {
  /// Shared pending list drained by the owning box.
  final AbsPosEnvironment pending;

  /// Whether the box laid out under this scope OWNS [pending] (it established
  /// the abc — or is the layout root) and so drains it in its second pass.
  final bool owns;

  /// Offset from the abc's frame to this box's frame (TS `originFromAbc`),
  /// accumulated through non-establishing in-flow ancestors so a captured
  /// static position stays expressed in the abc's frame.
  final double originInline;
  final double originBlock;

  const AbsoluteContainingBlockScope._(
      this.pending, this.owns, this.originInline, this.originBlock);

  /// The layout root's abc (TS `makeRootContext`): the root always owns one —
  /// an abs-pos box with no positioned ancestor resolves against the
  /// page / viewport content area.
  factory AbsoluteContainingBlockScope.root() =>
      AbsoluteContainingBlockScope._(AbsPosEnvironment(), true, 0, 0);

  /// The scope a child box laid out at `(childInline, childBlock)` (its
  /// in-flow position in this box's frame) inherits (TS `makeChildContext`):
  /// a fresh, owned abc when [childStyle] establishes one, else this scope
  /// with the child's position accumulated onto the origin.
  AbsoluteContainingBlockScope forChild(
    ComputedStyle childStyle, {
    double childInline = 0,
    double childBlock = 0,
  }) {
    if (establishesAbsoluteContainingBlock(childStyle)) {
      return AbsoluteContainingBlockScope._(AbsPosEnvironment(), true, 0, 0);
    }
    return AbsoluteContainingBlockScope._(
        pending, false, originInline + childInline, originBlock + childBlock);
  }
}

/// A `position: relative` paint-time physical offset (TS
/// `LayoutBox.relativeOffset`). The box's geometry stays PRE-offset; the
/// painter adds `(dx, dy)` to the box's accumulated origin, shifting the box
/// and its descendants together.
class RelativeOffset {
  final double dx;
  final double dy;

  const RelativeOffset(this.dx, this.dy);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelativeOffset && other.dx == dx && other.dy == dy;

  @override
  int get hashCode => Object.hash(dx, dy);

  @override
  String toString() => 'RelativeOffset(dx: $dx, dy: $dy)';
}

/// Resolve an `inset*` [value] against an axis size: `null` for `auto`, px
/// verbatim, a percent against [axisSize] — or `null` (= `auto`) when the
/// axis is indefinite ([axisSize] `null`), CSS Positioned Layout §5 (TS
/// `resolveBlockInset`). Accepts every inset representation the cascade may
/// leave (`'auto'`, [AutoLength], [ComputedAutoLength], [LengthValue],
/// [ComputedLengthValue], a bare [Length] / [ComputedLength], a `num`).
double? resolveInsetOrNull(Object? value, double? axisSize) {
  return switch (value) {
    null || 'auto' || AutoLength() || ComputedAutoLength() => null,
    num() => value.toDouble(),
    LengthValue(:final value) => resolveInsetOrNull(value, axisSize),
    ComputedLengthValue(:final value) => resolveInsetOrNull(value, axisSize),
    PxLength(:final value) || EmLength(:final value) => value,
    ComputedPxLength(:final value) => value,
    PercentLength(:final value) ||
    ComputedPercentLength(:final value) =>
      axisSize == null ? null : axisSize * value / 100,
    _ => null,
  };
}

/// Resolve a box's `position: relative` paint-time offset from its logical
/// `inset*` against its containing block (TS `resolveRelativeOffset`).
///
/// Inline axis: `inset-inline-start` wins (+start), else `inset-inline-end`
/// (−end). Block axis symmetric against [containingBlockSize] (`null` =
/// indefinite, so a percent block inset resolves to 0). The logical delta is
/// mapped to physical `(dx, dy)` through [logicalToPhysical] (the difference
/// of the shifted point and the origin, so the vertical-rl mirror base
/// cancels). Returns `null` when the box is not `relative` or both deltas
/// are 0.
RelativeOffset? resolveRelativeOffset(
  ComputedStyle cs,
  WritingMode writingMode,
  Direction direction,
  double containingInlineSize,
  double? containingBlockSize,
) {
  if (cs.position != Position.relative) return null;
  var inlineDelta = 0.0;
  final inlineStart =
      resolveInsetOrNull(cs.insetInlineStart, containingInlineSize);
  if (inlineStart != null) {
    inlineDelta = inlineStart;
  } else {
    final inlineEnd =
        resolveInsetOrNull(cs.insetInlineEnd, containingInlineSize);
    if (inlineEnd != null) inlineDelta = -inlineEnd;
  }
  var blockDelta = 0.0;
  if (!_isAuto(cs.insetBlockStart)) {
    blockDelta =
        resolveInsetOrNull(cs.insetBlockStart, containingBlockSize) ?? 0;
  } else if (!_isAuto(cs.insetBlockEnd)) {
    blockDelta =
        -(resolveInsetOrNull(cs.insetBlockEnd, containingBlockSize) ?? 0);
  }
  if (inlineDelta == 0 && blockDelta == 0) return null;
  final mirrorBase = containingBlockSize ?? 0;
  final origin = logicalToPhysical(
      const LogicalRect(
          inlineOffset: 0, blockOffset: 0, inlineSize: 0, blockSize: 0),
      writingMode,
      direction,
      containingInlineSize,
      mirrorBase);
  final shifted = logicalToPhysical(
      LogicalRect(
          inlineOffset: inlineDelta,
          blockOffset: blockDelta,
          inlineSize: 0,
          blockSize: 0),
      writingMode,
      direction,
      containingInlineSize,
      mirrorBase);
  return RelativeOffset(shifted.x - origin.x, shifted.y - origin.y);
}

bool _isAuto(Object? value) =>
    value == null ||
    value == 'auto' ||
    value is AutoLength ||
    value is ComputedAutoLength;
