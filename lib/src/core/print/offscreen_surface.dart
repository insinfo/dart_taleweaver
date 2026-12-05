/// Offscreen-surface seam for `opacity` group compositing.
///
/// Port of `packages/print/src/offscreen-surface.ts`.
///
/// A box with `opacity < 1` paints its WHOLE atomic subtree into a temporary
/// offscreen surface at full opacity, then composites that surface onto the
/// parent canvas with `globalAlpha = opacity` (CSS opacity grouping: one
/// translucent region, not additive per-child alpha).
///
/// The surface is obtained through an INJECTABLE FACTORY so the paint path is
/// testable: a test installs a fake factory ([setOffscreenSurfaceFactory])
/// that records the requested sizes / draw calls. The default factory uses a
/// DETACHED `<canvas>` element; its 2D context is a genuine
/// `CanvasRenderingContext2D` and the element is itself a `CanvasImageSource`.
///
/// The factory is a library-level singleton seam;
/// [resetOffscreenSurfaceFactory] restores the default so a test's fake never
/// leaks across tests.
library;

import 'package:web/web.dart' as web;

/// An offscreen drawing surface: a 2D context to paint the opacity group into,
/// plus the backing image source the parent `drawImage`s.
///
/// An interface (not a final class) so tests can supply fakes.
abstract interface class OffscreenSurface {
  /// Creates a surface from an existing context and its backing image.
  const factory OffscreenSurface({
    required web.CanvasRenderingContext2D ctx,
    required web.CanvasImageSource canvas,
  }) = _OffscreenSurface;

  /// The 2D context the group subtree paints into (at full opacity).
  web.CanvasRenderingContext2D get ctx;

  /// The backing image the parent composites via `ctx.drawImage(canvas, x, y)`.
  web.CanvasImageSource get canvas;
}

final class _OffscreenSurface implements OffscreenSurface {
  @override
  final web.CanvasRenderingContext2D ctx;
  @override
  final web.CanvasImageSource canvas;

  const _OffscreenSurface({required this.ctx, required this.canvas});
}

/// Creates an offscreen surface of the given device-pixel size.
typedef OffscreenSurfaceFactory = OffscreenSurface Function(
    double width, double height);

/// The default factory: a detached `HTMLCanvasElement` + its 2D context.
///
/// Zero-area requests are clamped to 1x1 (a 0 dimension yields an unusable
/// context). Throws [StateError] if the 2D context can't be obtained, surfacing
/// the gap rather than silently dropping the opacity group.
OffscreenSurface _defaultFactory(double width, double height) {
  final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement;
  canvas.width = _atLeastOne(width);
  canvas.height = _atLeastOne(height);
  final ctx = canvas.getContext('2d');
  if (ctx is! web.CanvasRenderingContext2D) {
    throw StateError('opacity compositing could not obtain a 2D context from '
        'the offscreen canvas');
  }
  return OffscreenSurface(ctx: ctx, canvas: canvas);
}

/// `Math.max(1, Math.ceil(v))`, treating NaN like 0.
int _atLeastOne(double value) {
  if (value.isNaN || value <= 1) return 1;
  if (value.isInfinite) {
    throw ArgumentError.value(value, 'size', 'offscreen surface size');
  }
  return value.ceil();
}

OffscreenSurfaceFactory _activeFactory = _defaultFactory;

/// The factory the renderer calls to obtain an opacity-group offscreen surface.
OffscreenSurface createOffscreenSurface(double width, double height) =>
    _activeFactory(width, height);

/// Install a custom offscreen-surface factory (used by tests to inject a fake).
void setOffscreenSurfaceFactory(OffscreenSurfaceFactory factory) {
  _activeFactory = factory;
}

/// Restore the default detached-`<canvas>`-backed factory.
void resetOffscreenSurfaceFactory() {
  _activeFactory = _defaultFactory;
}
