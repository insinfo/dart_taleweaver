/// Ancestor clipping geometry for content that hangs past its line box
/// (such as `¶` boundary marks and selection extensions) inside pages,
/// table cells, and multi-column tracks.
///
/// Port of `packages/print/src/cursor/ancestor-clip.ts`.
library;

import 'dart:math' as math;

import '../layout/layout_box.dart';
import '../layout/page_box.dart';

/// Half-open axis-aligned clip rectangle `[x0, x1) × [y0, y1)`.
class ClipRect {
  final double x0;
  final double y0;
  final double x1;
  final double y1;

  const ClipRect({
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
  });

  /// Convenience constructor from top-left `(x, y)` and `(width, height)`.
  const ClipRect.fromLTWH(double x, double y, double width, double height)
      : x0 = x,
        y0 = y,
        x1 = x + width,
        y1 = y + height;

  double get width => math.max(0.0, x1 - x0);
  double get height => math.max(0.0, y1 - y0);
  bool get isEmpty => x1 <= x0 || y1 <= y0;

  bool contains(double x, double y) => x >= x0 && x < x1 && y >= y0 && y < y1;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ClipRect &&
          x0 == other.x0 &&
          y0 == other.y0 &&
          x1 == other.x1 &&
          y1 == other.y1;

  @override
  int get hashCode => Object.hash(x0, y0, x1, y1);

  @override
  String toString() => 'ClipRect(x0: $x0, y0: $y0, x1: $x1, y1: $y1)';
}

/// Unbounded clip rectangle (nothing clipped).
const ClipRect unclippedRect = ClipRect(
  x0: double.negativeInfinity,
  y0: double.negativeInfinity,
  x1: double.infinity,
  y1: double.infinity,
);

/// Intersect two clip rectangles.
ClipRect intersectClip(ClipRect a, ClipRect b) => ClipRect(
      x0: math.max(a.x0, b.x0),
      y0: math.max(a.y0, b.y0),
      x1: math.min(a.x1, b.x1),
      y1: math.min(a.y1, b.y1),
    );

/// Clip [rect] against every ancestor clip in [ancestors].
///
/// Returns `null` when the resulting visible region is empty (`x1 <= x0` or
/// `y1 <= y0`).
ClipRect? clipRectToAncestors(ClipRect rect, Iterable<ClipRect> ancestors) {
  var current = rect;
  for (final ancestor in ancestors) {
    current = intersectClip(current, ancestor);
    if (current.isEmpty) return null;
  }
  return current.isEmpty ? null : current;
}

/// Clip rectangle of a [PageBox] in page-local coordinates.
ClipRect pageClipRect(PageBox page) => ClipRect(
      x0: 0,
      y0: 0,
      x1: page.width,
      y1: page.height,
    );

/// Clip rectangle for a column [col] inside a [MultiColumnBox] at `(parentX, parentY)`.
///
/// Widens the column's clip span into the inter-column gap up to neighboring
/// columns' near edges (so hanging marks may extend into the gap without
/// overlapping an adjacent column), intersected with [parentClip].
ClipRect columnClipRect(
  List<LayoutBox> columns,
  LayoutBox col,
  double parentX,
  double parentY,
  ClipRect parentClip,
) {
  var x0 = double.negativeInfinity;
  var x1 = double.infinity;
  var y0 = double.negativeInfinity;
  var y1 = double.infinity;
  for (final other in columns) {
    if (identical(other, col)) continue;
    if (other.x + other.width <= col.x) {
      x0 = math.max(x0, parentX + other.x + other.width);
    } else if (other.x >= col.x + col.width) {
      x1 = math.min(x1, parentX + other.x);
    } else if (other.y + other.height <= col.y) {
      y0 = math.max(y0, parentY + other.y + other.height);
    } else if (other.y >= col.y + col.height) {
      y1 = math.min(y1, parentY + other.y);
    }
  }
  return intersectClip(parentClip, ClipRect(x0: x0, y0: y0, x1: x1, y1: y1));
}
