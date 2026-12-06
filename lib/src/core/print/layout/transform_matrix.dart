/// CSS `transform` → [Mat2D] builders shared by the painter and the
/// hit-test thread.
///
/// Port of `fromTransformFns` / `resolveTransformOrigin` from
/// `packages/core/src/layout/mat2d.ts`. The painter (`canvas_renderer.dart`)
/// and the cursor flatten (`line_flatten.dart` `transformAt`) both derive the
/// box matrix through [boxTransformMatrix], so the painted matrix and the
/// baked hit-test inverse are byte-identical.
library;

import '../../layout/mat2d.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/position.dart';

/// Resolve a transform translation / origin [value] to px. `px` / `em` (em is
/// cascade-flattened to px before layout; the symbolic form is handled
/// defensively) resolve directly; `percent` resolves against [percentBasis]
/// (the box's own border-box width for x, height for y — CSS Transforms 1
/// §6). A bare `num` is px shorthand; anything else resolves to `0`.
double resolveTransformLength(Object? value, double percentBasis) {
  return switch (value) {
    num() => value.toDouble(),
    PxLength(:final value) => value,
    EmLength(:final value) => value,
    PercentLength(:final value) => value / 100 * percentBasis,
    ComputedPxLength(:final value) => value,
    ComputedPercentLength(:final value) => value / 100 * percentBasis,
    _ => 0.0,
  };
}

/// The matrix of a single [TransformFn] (TS `transformFnMatrix`).
Mat2D transformFnMatrix(TransformFn fn, double boxWidth, double boxHeight) {
  switch (fn.fn) {
    case 'translate':
      return translate(resolveTransformLength(fn.tx, boxWidth),
          resolveTransformLength(fn.ty, boxHeight));
    case 'translateX':
      return translate(resolveTransformLength(fn.tx, boxWidth), 0);
    case 'translateY':
      return translate(0, resolveTransformLength(fn.ty, boxHeight));
    case 'rotate':
      return rotate(fn.angleRad ?? 0);
    case 'scale':
      return scale(fn.sx ?? 1, fn.sy ?? fn.sx ?? 1);
    default:
      return identityMatrix;
  }
}

/// The cumulative matrix of [fns] applied ABOUT the origin
/// `(originX, originY)`, in the canvas accumulation order:
///
///   translate(origin) ∘ fn1 ∘ fn2 ∘ … ∘ translate(−origin)
///
/// (TS `fromTransformFns`). [boxWidth] / [boxHeight] resolve percent
/// translations. Identity for an empty list.
Mat2D fromTransformFns(
  List<TransformFn> fns,
  double originX,
  double originY,
  double boxWidth,
  double boxHeight,
) {
  var m = translate(originX, originY);
  for (final fn in fns) {
    m = compose(m, transformFnMatrix(fn, boxWidth, boxHeight));
  }
  return compose(m, translate(-originX, -originY));
}

/// Resolve a [TransformOrigin] to an absolute `(x, y)` in the frame where the
/// box's top-left is `(boxX, boxY)` (TS `resolveTransformOrigin`).
({double x, double y}) resolveTransformOrigin(
  TransformOrigin origin,
  double boxX,
  double boxY,
  double boxWidth,
  double boxHeight,
) =>
    (
      x: boxX + resolveTransformLength(origin.x, boxWidth),
      y: boxY + resolveTransformLength(origin.y, boxHeight),
    );

/// The forward matrix of [style]'s `transform` for a box whose border box is
/// `(absX, absY, width, height)` in the current frame, pivoting about its
/// resolved `transform-origin`; `null` when the style carries no transform.
///
/// The single seam the painter (`ctx.transform`) and the hit-test flatten
/// (`transformAt`) share.
Mat2D? boxTransformMatrix(
  Object? style,
  double absX,
  double absY,
  double width,
  double height,
) {
  if (style is! ComputedStyle || style.transform.isEmpty) return null;
  final origin =
      resolveTransformOrigin(style.transformOrigin, absX, absY, width, height);
  return fromTransformFns(style.transform, origin.x, origin.y, width, height);
}
