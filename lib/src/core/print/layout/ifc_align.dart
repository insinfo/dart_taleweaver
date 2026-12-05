/// Port of `print/src/layout/ifc-align.ts`: pure helpers for `text-align`
/// offsets and justification spacing used by the inline formatting context.
library;

import 'dart:math' as math;

import '../../styles/style.dart';
import '../../styles/writing_mode.dart';

/// Computes the LOGICAL inline-axis offset to add to a line's inline-start
/// position so its content is aligned per [textAlign] within
/// [lineInlineSize].
///
/// The result is a logical inline-start delta (distance from the line's
/// inline-start edge); physical left/right resolution happens downstream:
///   - start   → 0       (content stays at the inline-start edge)
///   - end     → gap     (content pushed to the inline-end edge)
///   - center  → gap / 2 (content centered)
///   - justify → 0       (start-equivalent; the IFC's justify pass
///                        distributes the gap, see [computeJustifyExpansions])
///
/// The offset is direction-independent in the logical inline axis;
/// [direction] is retained for the pure-function contract.
///
/// Returns a non-negative offset; 0 when the content fills (or overflows)
/// the line.
double computeAlignmentOffset(
  double lineInlineSize,
  double contentWidth,
  TextAlign textAlign,
  Direction direction,
) {
  final gap = math.max(0.0, lineInlineSize - contentWidth);
  if (gap == 0) return 0;
  switch (textAlign) {
    case TextAlign.center:
      return gap / 2;
    case TextAlign.end:
      return gap;
    case TextAlign.justify:
      // Justify does not shift the line; it widens interior inter-word
      // spaces instead.
      return 0;
    case TextAlign.start:
      return 0;
  }
}

/// Distributes a justification [gap] across [spaceCount] interior inter-word
/// spaces.
///
/// Returns a per-space added width whose SUM is EXACTLY the non-negative
/// clamped gap (no sub-pixel drift). Each space starts at `floor(gap / N)`;
/// the integer remainder `floor(gap) - floor(gap / N) * N` is spread one whole
/// unit at a time across the LEADING spaces, and a final reconciliation step
/// folds any residual (whole or fractional) into the FIRST space so the sum
/// equals the clamped gap exactly. Hence `out[0] >= out[last]`.
///
/// A negative [gap] (content overflows) clamps to all-zero expansions.
/// Returns an empty list when [spaceCount] is 0 or negative.
List<double> computeJustifyExpansions(double gap, int spaceCount) {
  if (spaceCount <= 0) return <double>[];
  final clampedGap = math.max(0.0, gap);
  final base = (clampedGap / spaceCount).floorToDouble();
  // Whole-unit remainder distributed across the leading spaces. For
  // fractional gaps the fractional leftover is absorbed by the
  // reconciliation below.
  final wholeRemainder = clampedGap.floorToDouble() - base * spaceCount;
  final out = List<double>.generate(
    spaceCount,
    (i) => i < wholeRemainder ? base + 1 : base,
  );
  // Reconciliation: fold the exact residual into the first space so the sum
  // is exactly clampedGap, independent of floating-point rounding.
  var actualSum = 0.0;
  for (final v in out) {
    actualSum += v;
  }
  if (actualSum != clampedGap) {
    out[0] = out[0] + (clampedGap - actualSum);
  }
  return out;
}
