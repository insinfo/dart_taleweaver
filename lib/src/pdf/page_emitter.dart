/// Walks one positioned [PageBox] in two passes (background then foreground),
/// emitting a PDF content stream plus collected font/image handles, link rects,
/// and tagged-PDF marked-content references.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/cascade/character_attrs.dart';
import '../core/layout/mat2d.dart';
import '../core/print/cursor/boundary_mark_index.dart';
import '../core/print/layout/layout_box.dart';
import '../core/print/layout/line_extent.dart';
import '../core/print/layout/page_box.dart';
import '../core/print/layout/stacking_order.dart';
import '../core/print/layout/transform_matrix.dart';
import '../core/styles/computed_style.dart';
import '../core/styles/length.dart';
import '../core/styles/physical_sides.dart';
import '../core/styles/style.dart';
import '../core/styles/tab_stops.dart';
import '../core/styles/used_style.dart';
import '../core/styles/writing_mode.dart';
import '../core/url_safety.dart';
import 'color.dart';
import 'content_stream.dart';
import 'coordinate.dart';
import 'font_provider.dart';
import 'image_provider.dart';

/// One external URI link rect on a page: safe URL + PDF `/Rect` `[llx, lly, urx, ury]` in pt.
class PdfLinkRect {
  final String url;
  final List<double> rect;
  const PdfLinkRect({required this.url, required this.rect});
}

/// One internal `/GoTo` link rect on a page: target block id + PDF `/Rect` `[llx, lly, urx, ury]` in pt.
class PdfInternalLinkRect {
  final String targetId;
  final List<double> rect;
  const PdfInternalLinkRect({required this.targetId, required this.rect});
}

/// One emitted marked-content correlation: structure-leaf block id, MCID, and
/// whether the leaf is a list/footnote marker (`Lbl`) vs body content.
class PdfStructRef {
  final String blockId;
  final int mcid;
  final bool isMarker;
  const PdfStructRef({
    required this.blockId,
    required this.mcid,
    required this.isMarker,
  });
}

class PageEmitDeps {
  final PdfFontProvider provider;

  /// Map a provider `fontKey` to its stable `/Fn` resource name.
  final String Function(String fontKey) fontResourceName;

  /// Resolves layout image `src`s to embeddable handles. Absent ⇒ grey placeholder.
  final PdfImageProvider? imageProvider;

  /// Map a resolved image `imageKey` to its stable `/Imn` resource name.
  final String Function(String imageKey) imageResourceName;

  /// The set of block ids that are tagged structure leaves (tagged PDF).
  /// Absent (`null`) ⇒ no tagging at all.
  final Set<String>? structureBlockIds;

  /// Optional callback supplying an external hyperlink URL for a [TextRunBox].
  final String? Function(TextRunBox box)? linkOf;

  /// Optional callback supplying an internal navigation target block id for a
  /// [LayoutBox]. When `null`, [defaultInternalTargetOf] applies.
  final String? Function(LayoutBox box)? internalTargetOf;

  /// Map a [PdfExtGState.key] to its stable `/GSn` resource name. Absent ⇒
  /// page-local names `/GS0`, `/GS1`, … in first-use order.
  final String Function(String extGStateKey)? extGStateResourceName;

  const PageEmitDeps({
    required this.provider,
    required this.fontResourceName,
    this.imageProvider,
    required this.imageResourceName,
    this.structureBlockIds,
    this.linkOf,
    this.internalTargetOf,
    this.extGStateResourceName,
  });
}

class PageEmitResult {
  final Uint8List contentBytes;
  final List<PdfFontHandle> usedHandles;
  final List<PdfImageHandle> usedImages;
  final List<PdfLinkRect> linkRects;
  final List<PdfInternalLinkRect> internalLinkRects;
  final List<PdfStructRef> structRefs;

  /// Graphics states (`opacity` alphas) set on this page, in first-use order,
  /// deduped by [PdfExtGState.key]. Drives the caller's `/ExtGState`
  /// resources; empty when nothing on the page is translucent.
  final List<PdfExtGState> usedExtGStates;

  const PageEmitResult({
    required this.contentBytes,
    required this.usedHandles,
    required this.usedImages,
    required this.linkRects,
    required this.internalLinkRects,
    required this.structRefs,
    this.usedExtGStates = const [],
  });
}

enum _EmitRegion { body, header, footer, footnote }

/// The page content is emitted in two passes, mirroring the canvas renderer's
/// paint order: the BACKGROUND pass paints box backgrounds, borders and images
/// UNDER the text; the FOREGROUND pass emits glyphs, decorations and leaders.
enum _EmitPhase { background, foreground }

/// State inherited down the walk.
class _Frame {
  /// Page region of the subtree (tagging: header/footer are artifacts).
  final _EmitRegion region;

  /// The owning structure-leaf block id (tagged PDF).
  final String? ownerBlockId;

  /// Cumulative engine-space (px, y-down, page-origin) transform of the
  /// ancestors' CSS `transform`s; `null` = identity. Content is drawn under
  /// the equivalent `cm`, so only annotation rects (which `cm` does not
  /// affect) consult it.
  final Mat2D? ctm;

  /// Cumulative CSS `opacity` (product of the translucent ancestors).
  final double alpha;

  /// The computed style of the nearest NON-fragment ancestor (block, image,
  /// table part, column set). Line / run / marker fragments carry that
  /// block's style, so their `opacity` is not re-applied when it is the
  /// same style.
  final ComputedStyle? hostStyle;

  /// Inside a TOC entry container (`metadata.navTarget`): its whole-line
  /// `/GoTo` link wins, so a nested cross-reference atom adds none.
  final bool insideTocEntry;

  const _Frame({
    required this.region,
    required this.ownerBlockId,
    required this.ctm,
    required this.alpha,
    required this.hostStyle,
    this.insideTocEntry = false,
  });

  _Frame copyWith({
    String? ownerBlockId,
    Mat2D? ctm,
    double? alpha,
    ComputedStyle? hostStyle,
    bool clearHostStyle = false,
    bool? insideTocEntry,
  }) =>
      _Frame(
        region: region,
        ownerBlockId: ownerBlockId ?? this.ownerBlockId,
        ctm: ctm ?? this.ctm,
        alpha: alpha ?? this.alpha,
        hostStyle: clearHostStyle ? hostStyle : (hostStyle ?? this.hostStyle),
        insideTocEntry: insideTocEntry ?? this.insideTocEntry,
      );
}

double _fontSizeOf(ComputedStyle cs) {
  final fs = cs.fontSize;
  if (fs is num) return fs.toDouble();
  if (fs is ComputedPxLength) return fs.value;
  if (fs is PxLength) return fs.value;
  return 16.0;
}

String _sourceBlockIdOf(String key) {
  final slash = key.indexOf('/');
  final colon = key.indexOf(':');
  final hash = key.indexOf('#');
  var cut = key.length;
  if (slash >= 0 && slash < cut) cut = slash;
  if (colon >= 0 && colon < cut) cut = colon;
  if (hash >= 0 && hash < cut) cut = hash;
  return key.substring(0, cut);
}

bool _isMarkerKey(String key) =>
    key.startsWith('marker:') ||
    key.endsWith(':marker') ||
    key.contains('/marker');

/// The source block id that OWNS a marker (TS `markerOwnerKey`): a
/// synthesized marker box is keyed `${ownerKey}-marker`; strip that suffix
/// (or a legacy `marker:` prefix), then the key's source block id.
String _markerOwnerKey(String key) {
  if (key.startsWith('marker:')) {
    return _sourceBlockIdOf(key.substring('marker:'.length));
  }
  final base = key.endsWith('-marker') ? key.substring(0, key.length - 7) : key;
  return _sourceBlockIdOf(base);
}

List<LayoutBox>? _childrenOf(LayoutBox box) {
  if (box is BlockBox) return box.children;
  if (box is TableBox) return box.children;
  if (box is TableRowBox) return box.children;
  if (box is TableCellBox) return box.children;
  if (box is LineBox) return box.children;
  if (box is MultiColumnBox) return box.columns;
  if (box is PageBox) return box.children;
  return null;
}

bool _isVertical(WritingMode mode) =>
    mode == WritingMode.verticalRl || mode == WritingMode.verticalLr;

/// Line / run / marker boxes are FRAGMENTS of their block: they carry the
/// block's computed style and never re-apply its `transform` (canvas
/// `_paintBox`'s gate, CSS Transforms 1 §3).
bool _isFragment(LayoutBox box) =>
    box is LineBox || box is TextRunBox || box is MarkerBox;

/// The built-in internal `/GoTo` link sources (TS page-emitter): a TOC entry
/// container ([BlockBox] with `metadata.navTarget`, a whole-line click)
/// links to its heading; a cross-reference field atom — laid out as one
/// atomic [TextRunBox] carrying the atom's render metadata (TS
/// `InlineBlockBox.targetId`) — links to its `metadata.targetId` (every
/// mode: number, text, page, and the TOC page atoms). A broken reference (no
/// `targetId`) yields no link. An atom INSIDE a TOC entry is redundant with
/// the entry's link and is suppressed by the walk.
String? defaultInternalTargetOf(LayoutBox box) {
  if (box is BlockBox) return box.metadata?.navTarget?.value;
  if (box is! TextRunBox) return null;
  final md = box.metadata;
  if (md == null || md.embedType != 'cross-reference') return null;
  return md.targetId;
}

/// Per-code-point advances for a text leaf, one per encoded cluster (TS
/// `clusterAdvances`).
///
/// The shaped [TextRunBox.clusters] (run-relative UTF-16 ranges) are folded
/// onto the run's code points: a cluster's advance lands on the code point
/// its range starts at (interior code points of a ligature / grapheme get
/// `0`). When the clusters are absent or the folded count does not match the
/// encoded cluster count, `box.width` is split evenly.
List<double> _clusterAdvances(LayoutBox box, String text, int clusters) {
  final shaped = box is TextRunBox ? box.clusters : null;
  if (shaped != null && shaped.isNotEmpty) {
    final advanceAt = <int, double>{};
    for (final c in shaped) {
      advanceAt[c.start] = (advanceAt[c.start] ?? 0) + c.inlineAdvance;
    }
    final advances = <double>[];
    var u = 0;
    for (final rune in text.runes) {
      final units = rune > 0xffff ? 2 : 1;
      var sum = 0.0;
      for (var k = 0; k < units; k++) {
        sum += advanceAt[u + k] ?? 0;
      }
      u += units;
      advances.add(sum);
    }
    if (advances.length == clusters) return advances;
  }
  final each = clusters > 0 ? box.width / clusters : 0.0;
  return List<double>.filled(clusters, each);
}

class _PageEmitter {
  final PageEmitDeps deps;
  final PageBox page;
  final double pageHeightPx;
  ContentStreamBuilder builder = ContentStreamBuilder();
  final Map<String, PdfFontHandle> usedHandleByKey = {};
  final Map<String, PdfImageHandle> usedImageByKey = {};
  final Map<String, PdfExtGState> usedExtGStateByKey = {};
  final Map<String, String> _localExtGStateNames = {};
  final List<PdfLinkRect> linkRects = [];
  final List<PdfInternalLinkRect> internalLinkRects = [];
  final List<PdfStructRef> structRefs = [];
  int _nextMcid = 0;

  _PageEmitter(this.deps, this.page) : pageHeightPx = page.height;

  // ── Shared geometry helpers ────────────────────────────────────────────

  /// An annotation `/Rect` `[llx, lly, urx, ury]` (pt) for the engine rect
  /// `(x, y, w, h)` drawn under the engine transform [ctm]: annotations are
  /// not subject to `cm`, so a transformed rect becomes the axis-aligned
  /// bounds of its four transformed corners.
  List<double> _annotRect(double x, double y, double w, double h, Mat2D? ctm) {
    var x0 = x, y0 = y, x1 = x + w, y1 = y + h;
    if (ctm != null) {
      final corners = [
        applyMatrix(ctm, x, y),
        applyMatrix(ctm, x + w, y),
        applyMatrix(ctm, x, y + h),
        applyMatrix(ctm, x + w, y + h),
      ];
      x0 = corners.map((p) => p.x).reduce(math.min);
      x1 = corners.map((p) => p.x).reduce(math.max);
      y0 = corners.map((p) => p.y).reduce(math.min);
      y1 = corners.map((p) => p.y).reduce(math.max);
    }
    final (lx, ly, lw, lh) = rectYUp(x0, y0, x1 - x0, y1 - y0, pageHeightPx);
    return [lx, ly, lx + lw, ly + lh];
  }

  void _fillEngineRect(Rgb fill, double x, double y, double w, double h) {
    final (px, py, pw, ph) = rectYUp(x, y, w, h, pageHeightPx);
    builder.fillRect(fill, px, py, pw, ph);
  }

  String _extGStateName(PdfExtGState gs) {
    final namer = deps.extGStateResourceName;
    if (namer != null) return namer(gs.key);
    return _localExtGStateNames.putIfAbsent(
        gs.key, () => '/GS${_localExtGStateNames.length}');
  }

  // ── Text ───────────────────────────────────────────────────────────────

  void _emitTextLeaf(
    LayoutBox box,
    String text,
    bool isMarker,
    double absX,
    double absY,
    _Frame frame,
  ) {
    if (text.isEmpty) return;
    final cs = box.computedStyle;
    if (cs is! ComputedStyle) return;
    final fontSize = _fontSizeOf(cs);
    final handle = deps.provider.resolveFont(cs);
    final encoded = deps.provider.encodeRun(handle, text);
    // A run with no SHOWN cluster paints nothing: return before registering
    // the handle or opening a tagged sequence.
    if (!encoded.clusters.any((c) => c.shown)) return;
    final key = handle.fontKey;
    usedHandleByKey.putIfAbsent(key, () => handle);

    // DART: synthesized small capitals sit on their full-size run's baseline.
    final baselineSize = smallCapsBaseFontSize(cs) ?? fontSize;
    final halfLeading = (box.height - baselineSize) / 2;
    final baselineEngineY = absY + halfLeading + baselineSize;
    final emTop = baselineEngineY - fontSize;
    final advances = _clusterAdvances(box, text, encoded.clusters.length);
    final rtl = box is TextRunBox && box.bidiLevel.isOdd;

    final fill = parseCssColor(cs.color.isEmpty ? '#000000' : cs.color);
    if (fill != null) builder.setFillColor(fill);

    final lefts = <double>[];
    var prefix = 0.0;
    for (final a in advances) {
      lefts.add(prefix);
      prefix += a;
    }

    final ids = deps.structureBlockIds;
    final owner =
        ids != null && isMarker ? _markerOwnerKey(box.key) : frame.ownerBlockId;
    final String tagged;
    if (ids == null) {
      tagged = 'none';
    } else if (frame.region == _EmitRegion.header ||
        frame.region == _EmitRegion.footer ||
        (box is MarkerBox && box.boundaryMark != null)) {
      // A suggested-boundary ¶ (change tracking) is an editing annotation,
      // not document content: an artifact, like header/footer content.
      tagged = 'artifact';
    } else if (owner != null && ids.contains(owner)) {
      tagged = 'span';
    } else {
      tagged = 'none';
    }

    var mcid = -1;
    if (tagged == 'artifact') {
      builder.beginArtifact();
    } else if (tagged == 'span') {
      mcid = _nextMcid++;
      builder.beginMarkedContent('Span', mcid);
    }

    final resourceName = deps.fontResourceName(key);
    for (var i = 0; i < encoded.clusters.length; i++) {
      final cluster = encoded.clusters[i];
      if (!cluster.shown) continue;
      final leftEngineX =
          rtl ? absX + box.width - (lefts[i] + advances[i]) : absX + lefts[i];
      final (px, py) = pointYUp(leftEngineX, baselineEngineY, pageHeightPx);
      builder.showTextAt(resourceName, fontSize, px, py, cluster.bytes);
    }

    if (box is TextRunBox) {
      final link = deps.linkOf?.call(box);
      if (link != null && isOpenableLinkUrl(link)) {
        linkRects.add(PdfLinkRect(
          url: link,
          rect: _annotRect(absX, absY, box.width, box.height, frame.ctm),
        ));
      }
    }

    // Text decorations — text runs and suggested-boundary ¶ glyphs (list /
    // footnote markers carry none).
    if (box is TextRunBox || (box is MarkerBox && box.boundaryMark != null)) {
      final decoFill = fill ?? pdfBlack;
      if (cs.underline) {
        _fillEngineRect(decoFill, absX, baselineEngineY + 1, box.width, 1);
      }
      if (cs.lineThrough) {
        _fillEngineRect(decoFill, absX, emTop + fontSize * 0.5, box.width, 1);
      }
    }

    if (tagged == 'artifact') {
      builder.endArtifact();
    } else if (tagged == 'span') {
      builder.endMarkedContent();
      structRefs.add(PdfStructRef(
        blockId: owner!,
        mcid: mcid,
        isMarker: isMarker,
      ));
    }
  }

  /// A tab run's leader (dot / dash / line) across its inline advance along
  /// the text baseline, in the text colour (TS `emitTabLeader` geometry):
  ///
  ///  - baseline at `absY + (height − fontSize) / 2 + fontSize`;
  ///  - `line`: one rule of thickness `max(0.5, fontSize·0.06)`;
  ///  - `dash`: segments of `max(2, fontSize·0.25)` with a 1.5× gap, starting
  ///    one gap in, each fully inside the advance;
  ///  - `dot`: circles of radius `max(0.5, fontSize·0.05)` every
  ///    `max(3, fontSize·0.35)`, resting on the baseline, one gap from each
  ///    edge.
  void _emitTabLeader(
      TextRunBox box, LeaderStyle leader, double absX, double absY) {
    final w = box.width;
    if (w <= 0) return;
    final cs = box.computedStyle;
    if (cs is! ComputedStyle) return;
    final fontSize = _fontSizeOf(cs);
    final color =
        parseCssColor(cs.color.isEmpty ? '#000000' : cs.color) ?? pdfBlack;
    final baselineEngineY = absY + (box.height - fontSize) / 2 + fontSize;

    switch (leader) {
      case LeaderStyle.line:
        final t = math.max(0.5, fontSize * 0.06);
        _fillEngineRect(color, absX, baselineEngineY - t, w, t);
      case LeaderStyle.dash:
        final t = math.max(0.5, fontSize * 0.06);
        final dashLen = math.max(2.0, fontSize * 0.25);
        final gap = dashLen * 1.5;
        final stride = dashLen + gap;
        for (var dx = gap; dx + dashLen <= w; dx += stride) {
          _fillEngineRect(color, absX + dx, baselineEngineY - t, dashLen, t);
        }
      case LeaderStyle.dot:
        final r = math.max(0.5, fontSize * 0.05);
        final gap = math.max(3.0, fontSize * 0.35);
        for (var dx = gap; dx <= w - gap; dx += gap) {
          final (px, py) =
              pointYUp(absX + dx, baselineEngineY - r, pageHeightPx);
          builder.fillCircle(color, px, py, r * pxToPt);
        }
      case LeaderStyle.none:
        break;
    }
  }

  // ── Background graphics ────────────────────────────────────────────────

  void _emitBoxBackgroundGraphics(LayoutBox box, double absX, double absY) {
    final cs = box.computedStyle;
    if (cs is! ComputedStyle) return;
    final bg = cs.backgroundColor;
    if (bg != 'transparent' && bg.isNotEmpty) {
      final fill = parseCssColor(bg);
      if (fill != null)
        _fillEngineRect(fill, absX, absY, box.width, box.height);
    }
  }

  void _emitBoxBorders(LayoutBox box, double absX, double absY) {
    final us = box.usedStyle;
    if (us is! UsedStyle) return;
    final sides = physicalBorderSides(us);
    final w = box.width;
    final h = box.height;

    void emit(String color, double ex, double ey, double ew, double eh) =>
        _fillEngineRect(parseCssColor(color) ?? pdfBlack, ex, ey, ew, eh);

    if (sides.topWidth > 0 && sides.topStyle != BorderStyle.none) {
      emit(sides.topColor, absX, absY, w, sides.topWidth);
    }
    if (sides.bottomWidth > 0 && sides.bottomStyle != BorderStyle.none) {
      emit(sides.bottomColor, absX, absY + h - sides.bottomWidth, w,
          sides.bottomWidth);
    }
    if (sides.leftWidth > 0 && sides.leftStyle != BorderStyle.none) {
      emit(sides.leftColor, absX, absY, sides.leftWidth, h);
    }
    if (sides.rightWidth > 0 && sides.rightStyle != BorderStyle.none) {
      emit(sides.rightColor, absX + w - sides.rightWidth, absY,
          sides.rightWidth, h);
    }
  }

  /// The CSS `column-rule` of a multi-column set: a solid line centred in
  /// every gap between adjacent columns, spanning the set's block extent
  /// (canvas renderer's multicolumn arm).
  void _emitColumnRule(MultiColumnBox box, double absX, double absY) {
    final rule = box.columnRule;
    if (rule == null ||
        rule.width <= 0 ||
        rule.style == BorderStyle.none ||
        box.columns.length < 2) {
      return;
    }
    final fill = parseCssColor(rule.color) ?? pdfBlack;
    final vertical = _isVertical(box.writingMode);
    for (var k = 0; k < box.columns.length - 1; k++) {
      final a = box.columns[k];
      final b = box.columns[k + 1];
      if (vertical) {
        final gapCenterY = absY + (a.y + a.height + b.y) / 2;
        _fillEngineRect(
            fill, absX, gapCenterY - rule.width / 2, box.width, rule.width);
      } else {
        final gapCenterX = absX + (a.x + a.width + b.x) / 2;
        _fillEngineRect(
            fill, gapCenterX - rule.width / 2, absY, rule.width, box.height);
      }
    }
  }

  void _emitImage(ImageBox box, double absX, double absY, _Frame frame) {
    final handle = deps.imageProvider?.resolveImage(box.src);
    final (xPt, yBottomPt, wPt, hPt) =
        rectYUp(absX, absY, box.width, box.height, pageHeightPx);

    final ids = deps.structureBlockIds;
    final taggable = ids != null;
    final candOwner = frame.ownerBlockId ?? _sourceBlockIdOf(box.key);
    final asSpan = taggable &&
        frame.region != _EmitRegion.header &&
        frame.region != _EmitRegion.footer &&
        ids.contains(candOwner);

    var mcid = -1;
    if (asSpan) {
      mcid = _nextMcid++;
      builder.beginMarkedContent('Span', mcid);
    } else if (taggable) {
      builder.beginArtifact();
    }

    if (handle != null) {
      usedImageByKey.putIfAbsent(handle.imageKey, () => handle);
      builder.drawImageXObject(
        deps.imageResourceName(handle.imageKey),
        [wPt, 0, 0, hPt, xPt, yBottomPt],
      );
    } else {
      builder.fillRect(
          parseCssColor('#f0f0f0') ?? pdfBlack, xPt, yBottomPt, wPt, hPt);
    }

    if (asSpan) {
      builder.endMarkedContent();
      structRefs.add(PdfStructRef(
        blockId: candOwner,
        mcid: mcid,
        isMarker: false,
      ));
    } else if (taggable) {
      builder.endArtifact();
    }
  }

  /// A horizontal-rule fill for a block flagged `metadata.horizontalLine`
  /// (an `<hr>`): a thin `#dadce0` rect, 8px inset each side, vertically
  /// centred — mirroring the canvas renderer's HR paint (TS
  /// `emitHorizontalRule`).
  void _emitHorizontalRule(LayoutBox box, double absX, double absY) {
    if (box is! BlockBox || box.metadata?.horizontalLine != true) return;
    final fill = parseCssColor('#dadce0') ?? pdfBlack;
    _fillEngineRect(
        fill, absX + 8, absY + box.height / 2 - 0.5, box.width - 16, 1);
  }

  /// A tracked ¶ / section-break label (see [BoundaryMarkPlacement]),
  /// clipped to its visible rect from the boundary-mark index (cell border
  /// box, column gap, page box, float cap); a mark clipped away entirely is
  /// not emitted (TS `emitBoundaryMark`):
  ///
  ///  - ¶: the glyph (+ its underline / strike);
  ///  - section kind: a double dotted rule across the box (caret → line
  ///    end) with the label centred, underlined (insertion) / struck (join),
  ///    in the author colour. In vertical writing mode the rule runs along
  ///    the strip; the label is omitted (the PDF text path draws horizontal
  ///    runs only).
  ///
  /// Both are artifacts ([_emitTextLeaf] wraps a boundary-mark leaf in
  /// `/Artifact` when tagging is active; the rule is wrapped here). The PDF
  /// paints untransformed, so every clip applies in one flat frame.
  void _emitBoundaryMark(MarkerBox box, BoundaryMarkPlacement placement,
      double absX, double absY, _Frame frame) {
    final rect = boundaryMarkRectOf(page, box);
    if (rect == null) return;
    final clipped = rect.width < box.width || rect.height < box.height;
    if (clipped) {
      builder.saveState();
      final (x, y, w, h) = rectYUp(absX + (rect.x - rect.glyphX),
          absY + (rect.y - rect.glyphY), rect.width, rect.height, pageHeightPx);
      builder.clipRect(x, y, w, h);
    }
    final label = placement.labelInlineSize;
    if (label == null) {
      _emitTextLeaf(box, box.text, true, absX, absY, frame);
    } else {
      final cs = box.computedStyle;
      final color = cs is ComputedStyle ? cs.color : '#000000';
      final fill = parseCssColor(color) ?? pdfBlack;
      final vertical = _isVertical(box.writingMode);
      final inlineSize = vertical ? box.height : box.width;
      final mid = (vertical ? box.width : box.height) / 2;
      final labelStart = math.max(0.0, (inlineSize - label) / 2);
      const gap = 6.0;
      const dot = 2.0;
      final tagged = deps.structureBlockIds != null;
      if (tagged) builder.beginArtifact();
      for (var p = 0.0; p + dot <= inlineSize; p += 2 * dot) {
        if (!vertical &&
            p + dot > labelStart - gap &&
            p < labelStart + label + gap) {
          continue;
        }
        for (final off in const [-1.5, 1.5]) {
          if (vertical) {
            _fillEngineRect(fill, absX + mid + off - 0.5, absY + p, 1, dot);
          } else {
            _fillEngineRect(fill, absX + p, absY + mid + off - 0.5, dot, 1);
          }
        }
      }
      if (tagged) builder.endArtifact();
      if (!vertical) {
        // The label as its own leaf (its measured width), so the glyphs are
        // spaced and the decorations drawn under the label only.
        final labelBox = MarkerBox(
          key: box.key,
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: label,
          blockSize: box.height,
          x: 0,
          y: 0,
          width: label,
          height: box.height,
          writingMode: box.writingMode,
          direction: box.direction,
          computedStyle: box.computedStyle,
          usedStyle: box.usedStyle,
          text: box.text,
          ownerBlockId: box.ownerBlockId,
          isBoundaryMark: true,
          isSectionBreak: box.isSectionBreak,
          boundaryMark: placement,
        );
        _emitTextLeaf(
            labelBox, labelBox.text, true, absX + labelStart, absY, frame);
      }
    }
    if (clipped) builder.restoreState();
  }

  // ── Walk ───────────────────────────────────────────────────────────────

  /// Emit [box] (origin = parent origin + its offset + `position: relative`
  /// shift) for [phase]. A box with a CSS `transform` and/or `opacity < 1`
  /// emits under `q [cm] [gs] … Q`, mirroring the canvas renderer's
  /// `ctx.transform` / `globalAlpha`.
  void walk(LayoutBox box, double parentAbsX, double parentAbsY,
      _EmitPhase phase, _Frame frame) {
    final rel = box.relativeOffset;
    final absX = parentAbsX + box.x + (rel?.dx ?? 0);
    final absY = parentAbsY + box.y + (rel?.dy ?? 0);

    final cs = box.computedStyle is ComputedStyle
        ? box.computedStyle as ComputedStyle
        : null;
    final fragment = _isFragment(box);

    // The SAME matrix the canvas `ctx.transform`s with (and the hit-test
    // inverts): engine px, page-origin frame, pivoting about the resolved
    // `transform-origin`.
    final matrix = fragment
        ? null
        : boxTransformMatrix(cs, absX, absY, box.width, box.height);
    // `opacity` is not inherited; a fragment that merely carries its block's
    // style must not apply the block's opacity a second time.
    final translucent =
        cs != null && cs.opacity < 1 && !(fragment && cs == frame.hostStyle);
    final alpha =
        translucent ? frame.alpha * cs.opacity.clamp(0.0, 1.0) : frame.alpha;

    var inner = frame;
    if (!fragment) inner = inner.copyWith(hostStyle: cs, clearHostStyle: true);
    if (matrix != null) {
      inner = inner.copyWith(
          ctm: frame.ctm == null ? matrix : compose(frame.ctm!, matrix));
    }
    if (translucent) inner = inner.copyWith(alpha: alpha);

    if (matrix == null && !translucent) {
      _walkContent(box, absX, absY, phase, inner);
      return;
    }
    // Emit the subtree into a scratch stream first: a phase in which the
    // box paints nothing leaves no empty `q cm … Q` (and registers no
    // graphics state).
    // Name the graphics state up front so names follow document (pre-)order;
    // it is registered as used only if the subtree paints.
    final gs = translucent ? PdfExtGState.opacity(alpha) : null;
    final gsName = gs == null ? null : _extGStateName(gs);
    final outer = builder;
    final scratch = ContentStreamBuilder();
    builder = scratch;
    try {
      _walkContent(box, absX, absY, phase, inner);
    } finally {
      builder = outer;
    }
    if (scratch.isEmpty) return;
    builder.saveState();
    if (matrix != null) {
      final (a, b, c, d, e, f) = matrixYUp(matrix.a, matrix.b, matrix.c,
          matrix.d, matrix.e, matrix.f, pageHeightPx);
      builder.concatMatrix(a, b, c, d, e, f);
    }
    if (gs != null) {
      usedExtGStateByKey.putIfAbsent(gs.key, () => gs);
      builder.setGraphicsState(gsName!);
    }
    builder
      ..append(scratch)
      ..restoreState();
  }

  void _walkContent(
      LayoutBox box, double absX, double absY, _EmitPhase phase, _Frame frame) {
    var childFrame = frame;
    final ids = deps.structureBlockIds;
    if (ids != null) {
      String? owner;
      if (box is LineBox) {
        owner = box.ownerBlockId?.value;
      } else if (box is BlockBox) {
        final cand = box.ownerBlockId?.value ?? _sourceBlockIdOf(box.key);
        if (ids.contains(cand)) owner = cand;
      } else if (box is ImageBox) {
        final cand = _sourceBlockIdOf(box.key);
        if (ids.contains(cand)) owner = cand;
      }
      if (owner != null) childFrame = childFrame.copyWith(ownerBlockId: owner);
    }

    // Internal /GoTo links are collected FOREGROUND-only (walk runs twice).
    // Two sources: a TOC entry container (`metadata.navTarget`, whole-line
    // click) and a cross-ref atom. A cross-ref atom INSIDE a TOC entry is
    // redundant with the container's whole-line link → suppressed.
    final tocEntry = box is BlockBox && box.metadata?.navTarget != null;
    if (phase == _EmitPhase.foreground) {
      final targetId = (deps.internalTargetOf ?? defaultInternalTargetOf)(box);
      if (targetId != null && (tocEntry || !frame.insideTocEntry)) {
        internalLinkRects.add(PdfInternalLinkRect(
          targetId: targetId,
          rect: _annotRect(absX, absY, box.width, box.height, frame.ctm),
        ));
      }
    }
    if (tocEntry) childFrame = childFrame.copyWith(insideTocEntry: true);

    if (box is MarkerBox && box.boundaryMark != null) {
      // A tracked ¶ / section-break label (change tracking): an editing
      // annotation, emitted foreground-only inside `/Artifact` marked content.
      if (phase == _EmitPhase.foreground) {
        _emitBoundaryMark(box, box.boundaryMark!, absX, absY, frame);
      }
      return;
    }

    if (box is MarkerBox) {
      // TS `TextLeafBox` includes markers: a generated glyph (footnote body
      // number, list marker) is emitted as text.
      if (phase == _EmitPhase.foreground &&
          !box.isBoundaryMark &&
          box.text.isNotEmpty) {
        // A MarkerBox is always a marker (TS `box.type === "marker"`).
        _emitTextLeaf(box, box.text, true, absX, absY, childFrame);
      }
      return;
    }

    if (box is TextRunBox) {
      if (phase == _EmitPhase.foreground) {
        final leader = box.tabLeader;
        if (leader != null || box.text == '\t') {
          // A tab paints its leader (if any) INSTEAD of its `\t` glyph
          // (canvas `_paintTabLeader`; a bare `\t` is invisible on canvas,
          // while WinAnsi would substitute `?`).
          if (leader != null && leader != LeaderStyle.none) {
            _emitTabLeader(box, leader, absX, absY);
          }
        } else {
          _emitTextLeaf(
              box, box.text, _isMarkerKey(box.key), absX, absY, childFrame);
        }
      }
      return;
    }

    if (box is ImageBox) {
      if (phase == _EmitPhase.background) {
        _emitBoxBackgroundGraphics(box, absX, absY);
        _emitBoxBorders(box, absX, absY);
        _emitImage(box, absX, absY, childFrame);
      }
      return;
    }

    void walkChild(LayoutBox child, _EmitPhase childPhase) =>
        walk(child, absX, absY, childPhase, childFrame);
    // A stacking participant paints ATOMICALLY (both phases in one go) at its
    // §E.2 slot (TS `paintStackingChildAtomic`).
    void walkAtomic(LayoutBox child) {
      walkChild(child, _EmitPhase.background);
      walkChild(child, _EmitPhase.foreground);
    }

    // §E.2 stacking order (TS `paintContainerChildren`): `null` = the common
    // document-order path (children, then abs-pos children).
    final partition =
        needsStackingReorder(box) ? partitionStackingChildren(box) : null;

    if (phase == _EmitPhase.background) {
      // Bucket 1 (negative z) sits BELOW this box's own background.
      for (final child in partition?.negZ ?? const <LayoutBox>[]) {
        walkAtomic(child);
      }
      _emitBoxBackgroundGraphics(box, absX, absY);
      _emitBoxBorders(box, absX, absY);
      _emitHorizontalRule(box, absX, absY);
    }

    if (partition == null) {
      for (final child in _childrenOf(box) ?? const <LayoutBox>[]) {
        walkChild(child, phase);
      }
      for (final child in box.absoluteChildren ?? const <LayoutBox>[]) {
        walkChild(child, phase);
      }
    } else {
      for (final child in partition.inFlow) {
        walkChild(child, phase);
      }
      // Buckets 6 then 7, atomically, gated to the foreground phase so each
      // runs once and composites above the in-flow content.
      if (phase == _EmitPhase.foreground) {
        for (final child in [...partition.bucket6, ...partition.posZ]) {
          walkAtomic(child);
        }
      }
    }

    if (phase == _EmitPhase.foreground) {
      if (box is MultiColumnBox) _emitColumnRule(box, absX, absY);
      if (box is LineBox) _emitLineHyphen(box, absX, absY, childFrame);
    }
  }

  /// The synthetic hyphen of a line broken at a (soft / automatic) hyphen
  /// opportunity: a `-` of advance `fontSize · 0.5` at the line's inline end,
  /// in the line's style (canvas renderer's `endsWithHyphen` arm). Horizontal
  /// lines only — the PDF text path draws horizontal runs.
  void _emitLineHyphen(LineBox line, double absX, double absY, _Frame frame) {
    if (!line.endsWithHyphen) return;
    if (_isVertical(line.writingMode)) return;
    final cs = line.computedStyle;
    if (cs is! ComputedStyle) return;
    final advance = _fontSizeOf(cs) * 0.5;
    // After the content's inline end (the line spans its available band).
    final hyphenX = lineContentInlineEnd(line);
    final hyphen = TextRunBox(
      key: '${line.key}/hyphen',
      inlineOffset: hyphenX,
      blockOffset: 0,
      inlineSize: advance,
      blockSize: line.height,
      x: hyphenX,
      y: 0,
      width: advance,
      height: line.height,
      writingMode: line.writingMode,
      direction: line.direction,
      computedStyle: cs,
      usedStyle: line.usedStyle,
      text: '-',
    );
    _emitTextLeaf(hyphen, '-', false, absX + hyphen.x, absY + hyphen.y, frame);
  }
}

/// Walk one positioned [PageBox], emitting backgrounds/borders/images first,
/// then foreground text glyphs, decorations and tab leaders. Boxes carrying a
/// CSS `transform` / `opacity < 1` emit under `q cm … gs … Q`.
PageEmitResult emitPageContent(PageBox page, PageEmitDeps deps) {
  final emitter = _PageEmitter(deps, page);

  // Body children carry the body region (taggable → MCID); each PRESENT slot
  // is walked with its own region. Emission ORDER is body → header → footer
  // → footnote (preserves the untagged byte-golden output).
  final rootGroups = <({List<LayoutBox> roots, _EmitRegion region})>[
    (roots: page.children, region: _EmitRegion.body),
    if (page.headerSlot != null)
      (roots: [page.headerSlot!], region: _EmitRegion.header),
    if (page.footerSlot != null)
      (roots: [page.footerSlot!], region: _EmitRegion.footer),
    if (page.footnoteSlot != null)
      (roots: [page.footnoteSlot!], region: _EmitRegion.footnote),
  ];

  for (final phase in const [_EmitPhase.background, _EmitPhase.foreground]) {
    for (final group in rootGroups) {
      final frame = _Frame(
        region: group.region,
        ownerBlockId: null,
        ctm: null,
        alpha: 1,
        hostStyle: null,
      );
      for (final r in group.roots) {
        emitter.walk(r, 0, 0, phase, frame);
      }
    }
  }

  return PageEmitResult(
    contentBytes: emitter.builder.toBytes(),
    usedHandles: emitter.usedHandleByKey.values.toList(),
    usedImages: emitter.usedImageByKey.values.toList(),
    linkRects: emitter.linkRects,
    internalLinkRects: emitter.internalLinkRects,
    structRefs: emitter.structRefs,
    usedExtGStates: emitter.usedExtGStateByKey.values.toList(),
  );
}
