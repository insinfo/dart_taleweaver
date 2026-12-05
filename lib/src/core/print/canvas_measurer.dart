/// Deprecated Canvas-backed [TextMeasurer] adapter.
///
/// Port of `packages/print/src/canvas-measurer.ts`.
library;

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../layout/text_measurer.dart';
import 'canvas_shaper.dart';

/// Options for `createCanvasMeasurer`.
final class CanvasMeasurerOptions {
  /// Reserved for future caching options. The implementation no longer caches
  /// measurement results; measurement happens via the shaper.
  final int? cacheSize;

  const CanvasMeasurerOptions({this.cacheSize});
}

const _deprecationWarning = '[taleweaver/print] createCanvasMeasurer is '
    'deprecated. Use createCanvasShaper(canvas) directly: per-glyph cluster '
    'info is needed by the IFC, and createCanvasMeasurer synthesizes equal '
    'per-character widths via division (wrong for proportional fonts). '
    'EditorConfig.measurer accepts TextShaper directly.';

/// Creates a [TextMeasurer] backed by a Canvas 2D context.
///
/// Deprecated: use [createCanvasShaper] directly. The measurer adapter
/// synthesizes per-character widths by dividing the total string width by
/// character count, which produces equal advances for every glyph (visibly
/// wrong for any proportional font). The shaper provides true per-cluster
/// advances and UAX #14 break opportunities the IFC needs.
///
/// Internally a thin adapter over [createCanvasShaper] kept for backwards
/// compatibility. In development builds (assertions enabled, the Dart
/// equivalent of `NODE_ENV !== "production"`) it logs a console warning
/// pointing callers at the shaper.
@Deprecated('Use createCanvasShaper(canvas) directly.')
TextMeasurer createCanvasMeasurer(
  web.HTMLCanvasElement canvas, [
  CanvasMeasurerOptions? options,
]) {
  assert(() {
    web.console.warn(_deprecationWarning.toJS);
    return true;
  }());
  return adaptShaperToMeasurer(createCanvasShaper(canvas));
}
