/// Block-axis margin collapsing for the print block formatting contexts.
///
/// Port of the margin bookkeeping in TS `bfc.ts` `layoutBlock` (CSS 2.1
/// §8.3.1 as Taleweaver implements it):
///
/// - adjacent in-flow siblings collapse to `max(prevEnd, nextStart)`;
/// - the FIRST child's `margin-block-start` is suppressed when the parent has
///   no block-start padding/border (it "collapses through" the parent; the
///   parent does not grow by it), symmetrically the LAST child's
///   `margin-block-end` when the parent has no block-end padding/border;
/// - an empty block (zero block size, no padding/border) collapses its own
///   start/end margins together and carries them into the next collapse
///   without advancing the flow;
/// - clearance interrupts collapsing (the cleared box's start margin adds,
///   the pending end margin is consumed);
/// - an anonymous inline-run box has no margins and resets the pending end
///   margin.
///
/// Shared by the template / table-cell flows (`template_layout.dart`), the
/// top-level document flow ([LayoutDriver], [VirtualLayoutTree]) and
/// [layoutBlockTree].
library;

import 'dart:math' as math;

import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/style.dart';

/// Used `margin-block-start` / `margin-block-end` of [style], percentages
/// resolved against [containingInlineSize] (CSS: margins resolve against the
/// containing block's INLINE size); `auto` is 0 on the block axis.
({double start, double end}) usedBlockMargins(
    ComputedStyle? style, double containingInlineSize) {
  if (style == null) return (start: 0.0, end: 0.0);
  return (
    start: _resolve(style.marginBlockStart, containingInlineSize),
    end: _resolve(style.marginBlockEnd, containingInlineSize),
  );
}

double _resolve(ComputedLengthOrAuto value, double basis) => switch (value) {
      ComputedAutoLength() => 0.0,
      ComputedLengthValue(value: ComputedPxLength(:final value)) => value,
      ComputedLengthValue(value: ComputedPercentLength(:final value)) =>
        basis * value / 100.0,
    };

double _len(ComputedLength value, double basis) => switch (value) {
      ComputedPxLength(:final value) => value,
      ComputedPercentLength(:final value) => basis * value / 100.0,
    };

/// Whether [style] has no block-start (resp. block-end) padding and border —
/// TS `noTopBoundary` / `noBottomBoundary`. A null style (uncascaded) has no
/// boundary.
({bool start, bool end}) noBlockBoundaries(
    ComputedStyle? style, double containingInlineSize) {
  if (style == null) return (start: true, end: true);
  double border(BorderStyle s, double width) =>
      s == BorderStyle.none ? 0.0 : width;
  final start = _len(style.paddingBlockStart, containingInlineSize) +
      border(style.borderBlockStartStyle, style.borderBlockStartWidth);
  final end = _len(style.paddingBlockEnd, containingInlineSize) +
      border(style.borderBlockEndStyle, style.borderBlockEndWidth);
  return (start: start == 0, end: end == 0);
}

/// Running margin-collapse state of one block container's in-flow children.
///
/// Usage per in-flow block child:
/// ```dart
/// final y = collapser.offsetBefore(cursor, margins.start);
/// // lay out / place the child at y
/// cursor = collapser.place(y, child.blockSize, margins.start, margins.end);
/// ```
/// and at the end `cursor + collapser.trailing()` is the content extent.
class BlockMarginCollapser {
  /// Parent has no block-start padding/border: the first child's start
  /// margin is suppressed.
  final bool noTopBoundary;

  /// Parent has no block-end padding/border: the last child's end margin is
  /// suppressed.
  final bool noBottomBoundary;

  double _prevEnd = 0;
  bool _hasChildren = false;
  double _preAdvance = 0;

  BlockMarginCollapser(
      {required this.noTopBoundary, required this.noBottomBoundary});

  /// Block offset at which the border box of the next in-flow child starts,
  /// given the flow [cursor] (bottom of the previous child's border box, or
  /// the content top) and the child's used [marginStart]. [clearance] is
  /// true when the child was moved down by `clear` (the cursor is then the
  /// cleared position).
  double offsetBefore(double cursor, double marginStart,
      {bool clearance = false}) {
    _preAdvance = cursor;
    if (clearance) {
      _prevEnd = 0;
      return cursor + marginStart;
    }
    if (_hasChildren) return cursor + math.max(_prevEnd, marginStart);
    return cursor + (noTopBoundary ? 0 : marginStart);
  }

  /// Record the child placed at [offset] (as returned by [offsetBefore]) with
  /// border-box [blockSize]; returns the new flow cursor. An empty child
  /// (`blockSize == 0`) collapses through: the cursor reverts to where it was
  /// before the margin advance and its margins join the pending end margin.
  double place(
      double offset, double blockSize, double marginStart, double marginEnd) {
    _hasChildren = true;
    if (blockSize == 0) {
      _prevEnd = math.max(_prevEnd, math.max(marginStart, marginEnd));
      return _preAdvance;
    }
    _prevEnd = marginEnd;
    return offset + blockSize;
  }

  /// Block offset at which an empty child collapsed through by [place] sits
  /// (TS places it at the pre-advance offset).
  double get emptyChildOffset => _preAdvance;

  /// An anonymous inline-run box (no margins) occupies the flow: it starts at
  /// the cursor without consuming the pending end margin, which it resets.
  void anonymous() {
    _hasChildren = true;
    _prevEnd = 0;
  }

  /// The trailing end margin added after the last child (0 when the parent
  /// has no block-end boundary).
  double trailing() => noBottomBoundary ? 0 : _prevEnd;
}
