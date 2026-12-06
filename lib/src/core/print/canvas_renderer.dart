library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import '../state/block_position.dart';
import '../styles/computed_style.dart';
import '../styles/physical_sides.dart';
import '../styles/style.dart';
import '../styles/tab_stops.dart';
import '../styles/writing_mode.dart';
import 'canvas_export.dart';
import 'cursor/boundary_mark_index.dart';
import 'cursor/hit_test.dart';
import 'font_config.dart';
import 'formatting_marks.dart';
import 'layout/layout_box.dart';
import 'layout/line_extent.dart';
import 'layout/page_box.dart';
import 'layout/stacking_order.dart';
import 'layout/transform_matrix.dart';
import 'offscreen_surface.dart';

class MatchHighlightRect extends SelectionRect {
  final bool active;
  const MatchHighlightRect(super.x, super.y, super.width, super.height,
      {this.active = false});
}

class CommentHighlightRect extends SelectionRect {
  final String commentId;
  final bool active;
  const CommentHighlightRect(super.x, super.y, super.width, super.height,
      {required this.commentId, this.active = false});
}

class SuggestionHighlightRect extends SelectionRect {
  final String suggestionId;
  final bool active;
  const SuggestionHighlightRect(super.x, super.y, super.width, super.height,
      {required this.suggestionId, this.active = false});
}

/// Generic decoration band + underline overlay for print painting (e.g.
/// spellcheck wavy underlines, custom highlight bands).
class DecorationPaintRect extends SelectionRect {
  final String? fillColor;
  final String? underlineColor;
  final String underlineStyle; // 'solid' | 'wavy' | 'dotted'
  const DecorationPaintRect(super.x, super.y, super.width, super.height,
      {this.fillColor, this.underlineColor, this.underlineStyle = 'solid'});
}

const matchHighlightFill = 'rgba(255, 213, 0, 0.40)';
const activeMatchHighlightFill = 'rgba(255, 138, 0, 0.55)';
const commentHighlightFill = 'rgba(255, 199, 110, 0.35)';
const activeCommentHighlightFill = 'rgba(255, 167, 38, 0.55)';
const suggestionHighlightFill = 'rgba(45, 178, 168, 0.30)';
const activeSuggestionHighlightFill = 'rgba(20, 150, 140, 0.50)';

/// Exports a canvas using the browser's native encoder.
String canvasToDataUrl(web.HTMLCanvasElement canvas,
    {String format = 'image/png', double? quality}) {
  final type = validateCanvasImageFormat(format);
  return quality == null
      ? canvas.toDataURL(type)
      : canvas.toDataURL(type, quality.toJS);
}

/// Exports a canvas as a browser [Blob]. A null result is preserved when the
/// browser encoder declines the conversion.
Future<web.Blob?> canvasToBlob(web.HTMLCanvasElement canvas,
    {String format = 'image/png', double? quality}) {
  final type = validateCanvasImageFormat(format);
  final completer = Completer<web.Blob?>();
  final callback = ((web.Blob? blob) {
    if (!completer.isCompleted) completer.complete(blob);
  }).toJS;
  if (quality == null) {
    canvas.toBlob(callback, type);
  } else {
    canvas.toBlob(callback, type, quality.toJS);
  }
  return completer.future;
}

/// Per-renderer image element cache. The browser adapter can await image
/// loading and repaint once [HTMLImageElement.complete] becomes true.
class CanvasImageCache {
  final Map<String, web.HTMLImageElement> _images = {};
  final Map<String, List<void Function()>> _listeners = {};

  web.HTMLImageElement? getOrCreate(web.Document document, String src) {
    if (src.isEmpty) return null;
    return _images.putIfAbsent(src, () {
      final image = document.createElement('img') as web.HTMLImageElement;
      image.addEventListener(
          'load',
          ((web.Event _) {
            final listeners =
                _listeners.remove(src) ?? const <void Function()>[];
            for (final listener in List<void Function()>.of(listeners)) {
              listener();
            }
          }).toJS);
      image.addEventListener(
          'error',
          ((web.Event _) {
            // Keep the failed image cached, but release callbacks so a
            // permanently bad source cannot accumulate repaint listeners.
            _listeners.remove(src);
          }).toJS);
      image.src = src;
      return image;
    });
  }

  bool contains(String src) => _images.containsKey(src);

  /// Registers a repaint callback for an image that is not loaded yet.
  /// Returns immediately when the cached image is already complete.
  void onLoaded(String src, web.Document document, void Function() listener) {
    if (src.isEmpty) return;
    final image = getOrCreate(document, src);
    if (image == null) return;
    if (image.complete) {
      listener();
    } else {
      _listeners.putIfAbsent(src, () => []).add(listener);
    }
  }

  void clear() {
    _images.clear();
    _listeners.clear();
  }
}

void paintPage(web.CanvasRenderingContext2D context, PageBox page,
    {CanvasImageCache? imageCache,
    web.Document? document,
    Position? selectionAnchor,
    Position? selectionFocus,
    Position? caretPosition,
    Iterable<MatchHighlightRect> matchHighlights = const [],
    Iterable<CommentHighlightRect> commentHighlights = const [],
    Iterable<SuggestionHighlightRect> suggestionHighlights = const [],
    Iterable<DecorationPaintRect> decorations = const [],
    String selectionColor = 'rgba(80, 140, 255, 0.28)',
    String caretColor = '#1d4ed8',
    String? footnoteSeparatorColor,
    bool showFormattingMarks = false}) {
  context.save();
  try {
    _paintHighlightBand(context, suggestionHighlights, suggestionHighlightFill,
        activeSuggestionHighlightFill);
    _paintHighlightBand(context, commentHighlights, commentHighlightFill,
        activeCommentHighlightFill);
    _paintHighlightBand(
        context, matchHighlights, matchHighlightFill, activeMatchHighlightFill);
    _paintDecorationBands(context, decorations);
    if (selectionAnchor != null && selectionFocus != null) {
      context.save();
      context.fillStyle = selectionColor.toJS;
      for (final rect
          in selectionRectsForRange(page, selectionAnchor, selectionFocus)) {
        context.fillRect(rect.x, rect.y, rect.width, rect.height);
      }
      context.restore();
    }
    // TS no longer paints a footnote separator rule (the slot just reserves
    // the gap); a host may opt back in by passing [footnoteSeparatorColor].
    if (page.footnoteSlot != null && footnoteSeparatorColor != null) {
      final slot = page.footnoteSlot!;
      _paintFootnoteSeparator(
        context,
        page.x + slot.x,
        page.y + slot.y,
        slot.width,
        slot.height,
        slot.writingMode,
        footnoteSeparatorColor,
      );
    }
    final priorMarkPage = _markPage;
    _markPage = page;
    try {
      for (final child in _pageChildren(page)) {
        _paintBox(context, child, page.x, page.y,
            imageCache: imageCache, document: document);
      }
    } finally {
      _markPage = priorMarkPage;
    }
    if (showFormattingMarks) _paintFormattingMarks(context, page);
    _paintDecorationUnderlines(context, decorations);
    if (caretPosition != null) {
      final caret = caretRectForPosition(page, caretPosition);
      if (caret != null) {
        context.save();
        context.fillStyle = caretColor.toJS;
        if (_isVertical(page.writingMode)) {
          // Vertical caret contract (TS `PixelPosition`): `x` is the INLINE
          // coordinate (physical Y), `y` the line's block start (physical X)
          // and `height` its block extent — a horizontal bar across the line.
          context.fillRect(caret.y, caret.x, caret.height, 1);
        } else {
          context.fillRect(caret.x, caret.y, 1, caret.height);
        }
        context.restore();
      }
    }
  } finally {
    context.restore();
  }
}

void paintCanvas(web.HTMLCanvasElement canvas, Iterable<PageBox> pages,
    {CanvasImageCache? imageCache,
    web.Document? document,
    Position? selectionAnchor,
    Position? selectionFocus,
    Position? caretPosition,
    Iterable<MatchHighlightRect> matchHighlights = const [],
    Iterable<CommentHighlightRect> commentHighlights = const [],
    Iterable<SuggestionHighlightRect> suggestionHighlights = const [],
    Iterable<DecorationPaintRect> decorations = const [],
    String selectionColor = 'rgba(80, 140, 255, 0.28)',
    String caretColor = '#1d4ed8',
    String? footnoteSeparatorColor,
    bool showFormattingMarks = false}) {
  final context = canvas.getContext('2d');
  if (context is! web.CanvasRenderingContext2D) {
    throw StateError('CanvasRenderingContext2D is unavailable');
  }
  context.clearRect(0, 0, canvas.width.toDouble(), canvas.height.toDouble());
  for (final page in pages) {
    paintPage(context, page,
        imageCache: imageCache,
        document: document,
        selectionAnchor: selectionAnchor,
        selectionFocus: selectionFocus,
        caretPosition: caretPosition,
        matchHighlights: matchHighlights,
        commentHighlights: commentHighlights,
        suggestionHighlights: suggestionHighlights,
        decorations: decorations,
        selectionColor: selectionColor,
        caretColor: caretColor,
        footnoteSeparatorColor: footnoteSeparatorColor,
        showFormattingMarks: showFormattingMarks);
  }
}

/// "Mostrar/ocultar ¶": the paragraph mark after every paragraph's last
/// line ([formattingMarksOf]), in the run's font and colour, drawn like the
/// synthetic hyphen (baseline at the line's block end).
void _paintFormattingMarks(web.CanvasRenderingContext2D context, PageBox page) {
  for (final mark in formattingMarksOf(page)) {
    context.save();
    try {
      final style = mark.style;
      if (style != null) {
        context.fillStyle = style.color.toJS;
        context.font = buildCssFontStringFromComputed(style);
      }
      _inInlineFrame(context, mark.line, mark.x, mark.y,
          (ix, iy, inline, block) {
        final width =
            mark.rtl ? context.measureText(mark.glyph).width.toDouble() : 0;
        context.fillText(
            mark.glyph, ix + mark.inlineOffset - width, iy + block);
      });
    } finally {
      context.restore();
    }
  }
}

void _paintHighlightBand(web.CanvasRenderingContext2D context,
    Iterable<SelectionRect> rects, String inactive, String active) {
  final values = List<SelectionRect>.of(rects);
  if (values.isEmpty) return;
  context.fillStyle = inactive.toJS;
  for (final rect in values) {
    if (rect is MatchHighlightRect && rect.active ||
        rect is CommentHighlightRect && rect.active ||
        rect is SuggestionHighlightRect && rect.active) {
      continue;
    }
    context.fillRect(rect.x, rect.y, rect.width, rect.height);
  }
  context.fillStyle = active.toJS;
  for (final rect in values) {
    if (rect is MatchHighlightRect && rect.active ||
        rect is CommentHighlightRect && rect.active ||
        rect is SuggestionHighlightRect && rect.active) {
      context.fillRect(rect.x, rect.y, rect.width, rect.height);
    }
  }
}

void _paintBox(web.CanvasRenderingContext2D context, LayoutBox box,
    double parentX, double parentY,
    {CanvasImageCache? imageCache,
    web.Document? document,
    bool skipOpacity = false}) {
  // `position: relative` paint-time offset (TS `paintBox`): the geometry is
  // PRE-offset; shifting the accumulated origin moves the box AND its
  // descendants.
  final rel = box.relativeOffset;
  final x = parentX + box.x + (rel?.dx ?? 0);
  final y = parentY + box.y + (rel?.dy ?? 0);
  final style = box.computedStyle;

  // `opacity < 1` GROUP compositing (TS `paintOpacityGroup`): the whole
  // atomic subtree renders into an offscreen surface at full opacity, which
  // is composited ONCE at `globalAlpha = opacity` (CSS opacity grouping).
  if (!skipOpacity && style is ComputedStyle && style.opacity < 1) {
    _paintOpacityGroup(context, box, x, y,
        imageCache: imageCache, document: document);
    return;
  }

  // A transformable box with a `transform` paints under a saved canvas
  // matrix — the SAME matrix `line_flatten.transformAt` inverts for the
  // hit-test (`boxTransformMatrix`). Line / run / marker fragments carry
  // their block's style and never re-apply it.
  final matrix = box is LineBox || box is TextRunBox || box is MarkerBox
      ? null
      : boxTransformMatrix(style, x, y, box.width, box.height);
  if (matrix == null) {
    _paintBoxContent(context, box, x, y,
        imageCache: imageCache, document: document);
    return;
  }
  context.save();
  try {
    context.transform(
        matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f);
    _paintBoxContent(context, box, x, y,
        imageCache: imageCache, document: document);
  } finally {
    context.restore();
  }
}

/// Render [box]'s atomic subtree into an offscreen surface translated so
/// its painted origin `(x, y)` is the surface origin, then composite it at
/// the box's opacity (TS `paintOpacityGroup`). Nested groups composite into
/// their parent group's surface first.
void _paintOpacityGroup(
    web.CanvasRenderingContext2D context, LayoutBox box, double x, double y,
    {CanvasImageCache? imageCache, web.Document? document}) {
  final opacity = (box.computedStyle as ComputedStyle).opacity;
  final surface = createOffscreenSurface(box.width, box.height);
  final rel = box.relativeOffset;
  // parentX/Y chosen so the box's SHIFTED origin lands on (0, 0): `x`
  // already includes the relative offset, which must not apply twice.
  _paintBox(
      surface.ctx, box, -(box.x + (rel?.dx ?? 0)), -(box.y + (rel?.dy ?? 0)),
      imageCache: imageCache, document: document, skipOpacity: true);
  final prior = context.globalAlpha;
  context.globalAlpha = opacity;
  context.drawImage(surface.canvas, x, y);
  context.globalAlpha = prior;
}

/// Paint [box]'s positioned / stacking children after its in-flow content:
/// abs-pos children in document order on the common path, or §E.2 buckets
/// 6 (positioned z auto|0 and z-less stacking contexts, tree order) then 7
/// (positive z, ascending) when [partition] is set (TS
/// `paintContainerChildren`).
void _paintPositionedChildren(web.CanvasRenderingContext2D context,
    LayoutBox box, StackingPartition? partition, double x, double y,
    {CanvasImageCache? imageCache, web.Document? document}) {
  final later = partition == null
      ? (box.absoluteChildren ?? const <LayoutBox>[])
      : [...partition.bucket6, ...partition.posZ];
  for (final child in later) {
    _paintBox(context, child, x, y, imageCache: imageCache, document: document);
  }
}

/// Paint [box] and its subtree with origin `(x, y)` (its relative offset
/// already applied), honouring the §E.2 stacking order of its children.
void _paintBoxContent(
    web.CanvasRenderingContext2D context, LayoutBox box, double x, double y,
    {CanvasImageCache? imageCache, web.Document? document}) {
  final style = box.computedStyle;
  // §E.2 bucket 1: negative-z stacking children paint BELOW this box's own
  // background (TS `paintNegativeZBeforeBackground`). `null` partition = the
  // common document-order path.
  final partition =
      needsStackingReorder(box) ? partitionStackingChildren(box) : null;
  if (partition != null) {
    for (final c in partition.negZ) {
      _paintBox(context, c, x, y, imageCache: imageCache, document: document);
    }
  }
  if (box is ImageBox && imageCache != null && document != null) {
    final image = imageCache.getOrCreate(document, box.src);
    if (image == null) return;
    if (image.complete) {
      context.drawImage(image, x, y, box.width, box.height);
    }
    return;
  }
  if (style is ComputedStyle &&
      style.backgroundColor.isNotEmpty &&
      style.backgroundColor != 'transparent') {
    context.fillStyle = style.backgroundColor.toJS;
    context.fillRect(x, y, box.width, box.height);
  }
  if (box is MarkerBox && box.boundaryMark != null) {
    _paintBoundaryMark(context, box, box.boundaryMark!, x, y);
    return;
  }
  if (style is ComputedStyle && box is! TextRunBox && box is! LineBox) {
    _paintBorders(context, x, y, box.width, box.height, style,
        resolveLogicalSides(_BoxSideContext(box.writingMode, box.direction)));
  }
  // Horizontal line (TS canvas-renderer `metadata.horizontalLine`): a thin
  // #dadce0 rule, 8px inset each side, vertically centred.
  if (box is BlockBox && box.metadata?.horizontalLine == true) {
    context.fillStyle = '#dadce0'.toJS;
    context.fillRect(x + 8, y + box.height / 2 - 0.5, box.width - 16, 1);
  }
  if (box is MarkerBox) {
    // TS marker arm: a generated glyph (footnote body number, list marker)
    // painted as text in its own style. Boundary marks (¶ / section-break
    // labels) are drawn by the decoration/boundary-mark painters instead.
    if (box.isBoundaryMark || box.text.isEmpty) return;
    if (style is ComputedStyle) {
      context.fillStyle = style.color.toJS;
      context.font = buildCssFontStringFromComputed(style);
    }
    _inInlineFrame(context, box, x, y, (ix, iy, inline, block) {
      context.fillText(box.text, ix, iy + block);
    });
    return;
  }
  if (box is TextRunBox) {
    if (style is ComputedStyle) {
      context.fillStyle = style.color.toJS;
      // Same CSS font shorthand the shaper measured with (weight, style).
      context.font = buildCssFontStringFromComputed(style);
    }
    _inInlineFrame(context, box, x, y, (ix, iy, inline, block) {
      if (box.tabLeader != null && box.tabLeader != LeaderStyle.none) {
        _paintTabLeader(context, ix, iy, inline, block, box.tabLeader!,
            style is ComputedStyle ? style.color : '#000000');
        return;
      }
      context.fillText(box.text, ix, iy + block);
      if (style is ComputedStyle) {
        if (style.underline) {
          context.fillStyle = style.color.toJS;
          context.fillRect(ix, iy + block - 1, inline, 1);
        }
        if (style.lineThrough) {
          context.fillStyle = style.color.toJS;
          context.fillRect(ix, iy + block * 0.5, inline, 1);
        }
      }
    });
    return;
  }
  if (box is MultiColumnBox) {
    // Port of the TS multicolumn arm: each column (a BlockBox in this box's
    // frame) paints with origin (x, y); then the CSS `column-rule` is drawn
    // as a solid line centred in every gap between adjacent columns,
    // spanning the BOX's block extent (an empty trailing column has 0 size).
    for (final column in partition?.inFlow ?? box.columns) {
      _paintBox(context, column, x, y,
          imageCache: imageCache, document: document);
    }
    _paintPositionedChildren(context, box, partition, x, y,
        imageCache: imageCache, document: document);
    final rule = box.columnRule;
    if (rule != null &&
        rule.width > 0 &&
        rule.style != BorderStyle.none &&
        box.columns.length > 1) {
      context.fillStyle = rule.color.toJS;
      final vertical = box.writingMode == WritingMode.verticalRl ||
          box.writingMode == WritingMode.verticalLr;
      for (var k = 0; k < box.columns.length - 1; k++) {
        final a = box.columns[k];
        final b = box.columns[k + 1];
        if (vertical) {
          final gapCenterY = y + (a.y + a.height + b.y) / 2;
          context.fillRect(
              x, gapCenterY - rule.width / 2, box.width, rule.width);
        } else {
          final gapCenterX = x + (a.x + a.width + b.x) / 2;
          context.fillRect(
              gapCenterX - rule.width / 2, y, rule.width, box.height);
        }
      }
    }
    return;
  }
  if (box is PageBox ||
      box is BlockBox ||
      box is LineBox ||
      box is TableBox ||
      box is TableRowBox ||
      box is TableCellBox) {
    final children = switch (box) {
      PageBox() => _pageChildren(box),
      _ => partition?.inFlow ?? stackingChildrenOf(box),
    };
    for (final child in children) {
      _paintBox(context, child, x, y,
          imageCache: imageCache, document: document);
    }
    _paintPositionedChildren(context, box, partition, x, y,
        imageCache: imageCache, document: document);
    if (box is LineBox && box.endsWithHyphen) {
      if (style is ComputedStyle) {
        context.fillStyle = style.color.toJS;
        context.font = buildCssFontStringFromComputed(style);
      }
      // After the content's inline end (the line spans its available band).
      final contentEnd = lineContentInlineEnd(box);
      _inInlineFrame(context, box, x, y, (ix, iy, inline, block) {
        context.fillText('-', ix + contentEnd, iy + block);
      });
    }
  }
}

/// The page whose boundary-mark index clips the tracked ¶ marks being
/// painted (TS `PaintState.markRoot`); set by [paintPage].
PageBox? _markPage;

/// A tracked ¶ (see [BoundaryMarkPlacement]), clipped to its visible rect
/// from the boundary-mark index (cell border box, column gap, page box,
/// float cap); a mark clipped away entirely is not painted (TS
/// `paintBoundaryMark`):
///
///  - ¶: the glyph at the box origin, with its kind's underline / strike;
///  - section kind: Word's double dotted rule across the box (caret → line
///    end) with the label centred, underlined (insertion) / struck (join).
///
/// In the author colour. Glyph geometry follows this painter's text runs
/// (alphabetic baseline at the box's block end).
void _paintBoundaryMark(web.CanvasRenderingContext2D context, MarkerBox box,
    BoundaryMarkPlacement placement, double x, double y) {
  final page = _markPage;
  final rect = page == null ? null : boundaryMarkRectOf(page, box);
  if (page != null && rect == null) return;
  final style = box.computedStyle;
  if (style is! ComputedStyle) return;
  final clipped =
      rect != null && (rect.width < box.width || rect.height < box.height);
  context.save();
  try {
    if (clipped) {
      // The visible rect in this paint frame (the index frame differs by a
      // constant).
      context.beginPath();
      context.rect(x + (rect.x - rect.glyphX), y + (rect.y - rect.glyphY),
          rect.width, rect.height);
      context.clip();
    }
    context.fillStyle = style.color.toJS;
    context.font = buildCssFontStringFromComputed(style);
    final label = placement.labelInlineSize;
    _inInlineFrame(context, box, x, y, (ix, iy, inline, block) {
      if (label == null) {
        context.fillText(box.text, ix, iy + block);
        if (style.underline) context.fillRect(ix, iy + block - 1, inline, 1);
        if (style.lineThrough) {
          context.fillRect(ix, iy + block * 0.5, inline, 1);
        }
        return;
      }
      final labelStart = math.max(0.0, (inline - label) / 2);
      final mid = block / 2;
      const gap = 6.0;
      const dot = 2.0;
      for (var p = 0.0; p + dot <= inline; p += 2 * dot) {
        if (p + dot > labelStart - gap && p < labelStart + label + gap) {
          continue;
        }
        for (final off in const [-1.5, 1.5]) {
          context.fillRect(ix + p, iy + mid + off - 0.5, dot, 1);
        }
      }
      context.fillText(box.text, ix + labelStart, iy + block);
      if (style.underline) {
        context.fillRect(ix + labelStart, iy + block - 1, label, 1);
      }
      if (style.lineThrough) {
        context.fillRect(ix + labelStart, iy + block * 0.5, label, 1);
      }
    });
  } finally {
    context.restore();
  }
}

bool _isVertical(WritingMode mode) =>
    mode == WritingMode.verticalRl || mode == WritingMode.verticalLr;

/// Run [paint] in [box]'s INLINE-axis frame, handing it the frame origin and
/// the box's `(inline, block)` extents.
///
/// horizontal-tb: the physical frame itself (`inline = width`,
/// `block = height`). Vertical modes: the canvas is rotated 90° clockwise
/// about the box's physical top-right corner, so the local +x axis runs
/// down physical Y (the inline axis, glyph advance) and the local block
/// axis runs from the line-over (physical right) edge toward physical left
/// — CSS `text-orientation: mixed` sideways glyphs, identical in
/// `vertical-rl` and `vertical-lr`. Painters written for horizontal runs
/// (baseline, underline, strike, leaders, hyphen) therefore work unchanged.
void _inInlineFrame(
    web.CanvasRenderingContext2D context,
    LayoutBox box,
    double x,
    double y,
    void Function(double ix, double iy, double inline, double block) paint) {
  if (!_isVertical(box.writingMode)) {
    paint(x, y, box.width, box.height);
    return;
  }
  context.save();
  try {
    context.translate(x + box.width, y);
    context.rotate(math.pi / 2);
    paint(0, 0, box.height, box.width);
  } finally {
    context.restore();
  }
}

/// Writing mode / direction of a box as a [LogicalSideContext].
class _BoxSideContext implements LogicalSideContext {
  @override
  final WritingMode writingMode;
  @override
  final Direction direction;
  const _BoxSideContext(this.writingMode, this.direction);
}

/// Return body children plus a named slot when a caller supplied the modern
/// PageBox shape. Older pagination results still flatten slot children into
/// [PageBox.children], so identity checks avoid painting them twice.
List<LayoutBox> _pageChildren(PageBox page) {
  final result = <LayoutBox>[...page.children];
  for (final slot in [page.headerSlot, page.footerSlot, page.footnoteSlot]) {
    if (slot == null) continue;
    final flattened = slot.children.any(
        (child) => page.children.any((existing) => identical(existing, child)));
    if (!flattened) result.add(slot);
  }
  return result;
}

/// Paint the four logical borders of a box on the physical sides [sides]
/// resolves them to (TS `physicalBorderSides`: block-start is the top in
/// horizontal-tb, the right edge in `vertical-rl`, the left in
/// `vertical-lr`; inline-start follows `direction`).
void _paintBorders(web.CanvasRenderingContext2D context, double x, double y,
    double width, double height, ComputedStyle style, LogicalSideMap sides) {
  void paintSide(PhysicalSide side, BorderStyle borderStyle, double thickness,
      String color) {
    if (borderStyle == BorderStyle.none || thickness <= 0) return;
    context.fillStyle = color.toJS;
    switch (side) {
      case PhysicalSide.top:
        context.fillRect(x, y, width, thickness);
      case PhysicalSide.bottom:
        context.fillRect(x, y + height - thickness, width, thickness);
      case PhysicalSide.left:
        context.fillRect(x, y, thickness, height);
      case PhysicalSide.right:
        context.fillRect(x + width - thickness, y, thickness, height);
    }
  }

  paintSide(sides.blockStart, style.borderBlockStartStyle,
      style.borderBlockStartWidth, style.borderBlockStartColor);
  paintSide(sides.blockEnd, style.borderBlockEndStyle,
      style.borderBlockEndWidth, style.borderBlockEndColor);
  paintSide(sides.inlineStart, style.borderInlineStartStyle,
      style.borderInlineStartWidth, style.borderInlineStartColor);
  paintSide(sides.inlineEnd, style.borderInlineEndStyle,
      style.borderInlineEndWidth, style.borderInlineEndColor);
}

void _paintTabLeader(web.CanvasRenderingContext2D context, double x, double y,
    double width, double height, LeaderStyle leader, String color) {
  if (width <= 0) return;
  context.save();
  try {
    context.fillStyle = color.toJS;
    final baselineY = y + height - 2;
    switch (leader) {
      case LeaderStyle.dot:
        for (var dx = x + 2; dx < x + width - 2; dx += 5) {
          context.fillRect(dx, baselineY, 1.5, 1.5);
        }
      case LeaderStyle.dash:
        for (var dx = x + 2; dx < x + width - 4; dx += 8) {
          context.fillRect(dx, baselineY, 4, 1);
        }
      case LeaderStyle.line:
        context.fillRect(x, baselineY, width, 1);
      case LeaderStyle.none:
        break;
    }
  } finally {
    context.restore();
  }
}

/// A short rule just before the footnote slot's block-start edge, spanning
/// 35% of its inline extent: above the slot in horizontal-tb, right of it in
/// `vertical-rl`, left of it in `vertical-lr`.
void _paintFootnoteSeparator(
    web.CanvasRenderingContext2D context,
    double x,
    double y,
    double slotWidth,
    double slotHeight,
    WritingMode writingMode,
    String color) {
  final inlineExtent = _isVertical(writingMode) ? slotHeight : slotWidth;
  if (inlineExtent <= 0) return;
  context.save();
  try {
    context.fillStyle = color.toJS;
    final ruleLength = inlineExtent * 0.35;
    switch (writingMode) {
      case WritingMode.horizontalTb:
        context.fillRect(x, y - 4, ruleLength, 1);
      case WritingMode.verticalRl:
        context.fillRect(x + slotWidth + 3, y, 1, ruleLength);
      case WritingMode.verticalLr:
        context.fillRect(x - 4, y, 1, ruleLength);
    }
  } finally {
    context.restore();
  }
}

void _paintDecorationBands(web.CanvasRenderingContext2D context,
    Iterable<DecorationPaintRect> decorations) {
  for (final rect in decorations) {
    if (rect.fillColor == null || rect.fillColor!.isEmpty) continue;
    context.fillStyle = rect.fillColor!.toJS;
    context.fillRect(rect.x, rect.y, rect.width, rect.height);
  }
}

void _paintDecorationUnderlines(web.CanvasRenderingContext2D context,
    Iterable<DecorationPaintRect> decorations) {
  for (final rect in decorations) {
    if (rect.underlineColor == null || rect.underlineColor!.isEmpty) continue;
    context.save();
    try {
      context.strokeStyle = rect.underlineColor!.toJS;
      context.lineWidth = 1;
      final baseY = rect.y + rect.height - 1;
      context.beginPath();
      if (rect.underlineStyle == 'wavy') {
        const wave = 4.0;
        var x = rect.x;
        var up = true;
        context.moveTo(x, baseY);
        while (x < rect.x + rect.width) {
          final nextX = (x + wave / 2).clamp(rect.x, rect.x + rect.width);
          context.lineTo(nextX, up ? baseY - 1.5 : baseY + 1.5);
          x = nextX;
          up = !up;
        }
      } else {
        context.moveTo(rect.x, baseY);
        context.lineTo(rect.x + rect.width, baseY);
      }
      context.stroke();
    } finally {
      context.restore();
    }
  }
}
