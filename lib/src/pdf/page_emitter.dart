/// Walks one positioned [PageBox] in two passes (background then foreground),
/// emitting a PDF content stream plus collected font/image handles, link rects,
/// and tagged-PDF marked-content references.
library;

import 'dart:typed_data';

import '../core/print/layout/layout_box.dart';
import '../core/print/layout/page_box.dart';
import '../core/print/layout/stacking_order.dart';
import '../core/styles/computed_style.dart';
import '../core/styles/length.dart';
import '../core/styles/physical_sides.dart';
import '../core/styles/style.dart';
import '../core/styles/used_style.dart';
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

  const PageEmitDeps({
    required this.provider,
    required this.fontResourceName,
    this.imageProvider,
    required this.imageResourceName,
    this.structureBlockIds,
    this.linkOf,
    this.internalTargetOf,
  });
}

class PageEmitResult {
  final Uint8List contentBytes;
  final List<PdfFontHandle> usedHandles;
  final List<PdfImageHandle> usedImages;
  final List<PdfLinkRect> linkRects;
  final List<PdfInternalLinkRect> internalLinkRects;
  final List<PdfStructRef> structRefs;

  const PageEmitResult({
    required this.contentBytes,
    required this.usedHandles,
    required this.usedImages,
    required this.linkRects,
    required this.internalLinkRects,
    required this.structRefs,
  });
}

enum _EmitRegion { body, header, footer, footnote }

enum _EmitPhase { background, foreground }

class _McidCounter {
  int next = 0;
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

String _markerOwnerKey(String key) {
  if (key.startsWith('marker:')) {
    return _sourceBlockIdOf(key.substring('marker:'.length));
  }
  return _sourceBlockIdOf(key);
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

/// The built-in internal `/GoTo` link source (TS page-emitter's
/// `InlineBlockBox.targetId` rule): a cross-reference field atom — laid out
/// as one atomic [TextRunBox] carrying the atom's render metadata — links to
/// its `metadata.targetId` (every mode: number, text, page, and the TOC page
/// atoms). A broken reference (no `targetId`) yields no link.
String? defaultInternalTargetOf(LayoutBox box) {
  if (box is! TextRunBox) return null;
  final md = box.metadata;
  if (md == null || md.embedType != 'cross-reference') return null;
  return md.targetId;
}

List<double> _clusterAdvances(TextRunBox box, int clusters) {
  final each = clusters > 0 ? box.width / clusters : 0.0;
  return List<double>.filled(clusters, each);
}

void _emitTextLeaf(
  TextRunBox box,
  double absX,
  double absY,
  double pageHeightPx,
  ContentStreamBuilder builder,
  PageEmitDeps deps,
  Map<String, PdfFontHandle> usedHandleByKey,
  List<PdfLinkRect> linkRects,
  _EmitRegion region,
  String? ownerBlockId,
  _McidCounter mcidCounter,
  List<PdfStructRef> structRefs,
) {
  if (box.text.isEmpty) return;
  final cs = box.computedStyle;
  if (cs is! ComputedStyle) return;
  final fontSize = _fontSizeOf(cs);
  final handle = deps.provider.resolveFont(cs);
  final encoded = deps.provider.encodeRun(handle, box.text);
  if (!encoded.clusters.any((c) => c.shown)) return;
  final key = handle.fontKey;
  usedHandleByKey.putIfAbsent(key, () => handle);

  final halfLeading = (box.height - fontSize) / 2;
  final baselineEngineY = absY + halfLeading + fontSize;
  final advances = _clusterAdvances(box, encoded.clusters.length);

  final fill = parseCssColor(cs.color.isEmpty ? '#000000' : cs.color);
  if (fill != null) builder.setFillColor(fill);

  final lefts = <double>[];
  var prefix = 0.0;
  for (final a in advances) {
    lefts.add(prefix);
    prefix += a;
  }

  final ids = deps.structureBlockIds;
  final isMarker = _isMarkerKey(box.key);
  final owner =
      ids != null && isMarker ? _markerOwnerKey(box.key) : ownerBlockId;
  final String tagged;
  if (ids == null) {
    tagged = 'none';
  } else if (region == _EmitRegion.header || region == _EmitRegion.footer) {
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
    mcid = mcidCounter.next++;
    builder.beginMarkedContent('Span', mcid);
  }

  final resourceName = deps.fontResourceName(key);
  for (var i = 0; i < encoded.clusters.length; i++) {
    final cluster = encoded.clusters[i];
    if (!cluster.shown) continue;
    final leftEngineX = absX + lefts[i];
    final (px, py) = pointYUp(leftEngineX, baselineEngineY, pageHeightPx);
    builder.showTextAt(resourceName, fontSize, px, py, cluster.bytes);
  }

  final link = deps.linkOf?.call(box);
  if (link != null && isOpenableLinkUrl(link)) {
    final (lx, ly, lw, lh) =
        rectYUp(absX, absY, box.width, box.height, pageHeightPx);
    linkRects.add(PdfLinkRect(url: link, rect: [lx, ly, lx + lw, ly + lh]));
  }

  final decoFill = fill ?? pdfBlack;
  if (cs.underline) {
    final (x, y, w, h) = rectYUp(
      absX,
      absY + halfLeading + fontSize + 1,
      box.width,
      1,
      pageHeightPx,
    );
    builder.fillRect(decoFill, x, y, w, h);
  }
  if (cs.lineThrough) {
    final (x, y, w, h) = rectYUp(
      absX,
      absY + halfLeading + fontSize * 0.5,
      box.width,
      1,
      pageHeightPx,
    );
    builder.fillRect(decoFill, x, y, w, h);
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

void _emitBoxBackgroundGraphics(
  LayoutBox box,
  double absX,
  double absY,
  double pageHeightPx,
  ContentStreamBuilder builder,
) {
  final cs = box.computedStyle;
  if (cs is! ComputedStyle) return;
  final bg = cs.backgroundColor;
  if (bg != 'transparent' && bg.isNotEmpty) {
    final fill = parseCssColor(bg);
    if (fill != null) {
      final (x, y, w, h) =
          rectYUp(absX, absY, box.width, box.height, pageHeightPx);
      builder.fillRect(fill, x, y, w, h);
    }
  }
}

void _emitBoxBorders(
  LayoutBox box,
  double absX,
  double absY,
  double pageHeightPx,
  ContentStreamBuilder builder,
) {
  final us = box.usedStyle;
  if (us is! UsedStyle) return;
  final sides = physicalBorderSides(us);
  final w = box.width;
  final h = box.height;

  void emit(String color, double ex, double ey, double ew, double eh) {
    final fill = parseCssColor(color) ?? pdfBlack;
    final (x, y, rw, rh) = rectYUp(ex, ey, ew, eh, pageHeightPx);
    builder.fillRect(fill, x, y, rw, rh);
  }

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
    emit(sides.rightColor, absX + w - sides.rightWidth, absY, sides.rightWidth,
        h);
  }
}

void _emitImage(
  ImageBox box,
  double absX,
  double absY,
  double pageHeightPx,
  ContentStreamBuilder builder,
  PageEmitDeps deps,
  Map<String, PdfImageHandle> usedImageByKey,
  _EmitRegion region,
  String? ownerBlockId,
  _McidCounter mcidCounter,
  List<PdfStructRef> structRefs,
) {
  final handle = deps.imageProvider?.resolveImage(box.src);
  final (xPt, yBottomPt, wPt, hPt) =
      rectYUp(absX, absY, box.width, box.height, pageHeightPx);

  final ids = deps.structureBlockIds;
  final taggable = ids != null;
  final candOwner = ownerBlockId ?? _sourceBlockIdOf(box.key);
  final asSpan = taggable &&
      region != _EmitRegion.header &&
      region != _EmitRegion.footer &&
      ids.contains(candOwner);

  var mcid = -1;
  if (asSpan) {
    mcid = mcidCounter.next++;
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

void _walk(
  LayoutBox box,
  double parentAbsX,
  double parentAbsY,
  double pageHeightPx,
  _EmitPhase phase,
  ContentStreamBuilder builder,
  PageEmitDeps deps,
  Map<String, PdfFontHandle> usedHandleByKey,
  Map<String, PdfImageHandle> usedImageByKey,
  List<PdfLinkRect> linkRects,
  List<PdfInternalLinkRect> internalLinkRects,
  _EmitRegion region,
  String? ownerBlockId,
  _McidCounter mcidCounter,
  List<PdfStructRef> structRefs,
) {
  // `position: relative` paint-time offset (TS `paintBox`): geometry is
  // PRE-offset; the shift moves the box and its descendants.
  final rel = box.relativeOffset;
  final absX = parentAbsX + box.x + (rel?.dx ?? 0);
  final absY = parentAbsY + box.y + (rel?.dy ?? 0);

  var childOwnerBlockId = ownerBlockId;
  final ids = deps.structureBlockIds;
  if (ids != null) {
    if (box is LineBox) {
      if (box.ownerBlockId != null) {
        childOwnerBlockId = box.ownerBlockId!.value;
      }
    } else if (box is BlockBox) {
      final cand = box.ownerBlockId?.value ?? _sourceBlockIdOf(box.key);
      if (ids.contains(cand)) childOwnerBlockId = cand;
    } else if (box is ImageBox) {
      final cand = _sourceBlockIdOf(box.key);
      if (ids.contains(cand)) childOwnerBlockId = cand;
    }
  }

  if (phase == _EmitPhase.foreground) {
    final targetId = (deps.internalTargetOf ?? defaultInternalTargetOf)(box);
    if (targetId != null) {
      final (lx, ly, lw, lh) =
          rectYUp(absX, absY, box.width, box.height, pageHeightPx);
      internalLinkRects.add(PdfInternalLinkRect(
        targetId: targetId,
        rect: [lx, ly, lx + lw, ly + lh],
      ));
    }
  }

  if (box is MarkerBox) {
    // TS `TextLeafBox` includes markers: a generated glyph (footnote body
    // number, list marker) is emitted as text. Boundary marks are not.
    if (phase == _EmitPhase.foreground &&
        !box.isBoundaryMark &&
        box.text.isNotEmpty) {
      _emitTextLeaf(
        TextRunBox(
          key: box.key,
          inlineOffset: box.inlineOffset,
          blockOffset: box.blockOffset,
          inlineSize: box.inlineSize,
          blockSize: box.blockSize,
          x: box.x,
          y: box.y,
          width: box.width,
          height: box.height,
          writingMode: box.writingMode,
          direction: box.direction,
          computedStyle: box.computedStyle,
          usedStyle: box.usedStyle,
          text: box.text,
        ),
        absX,
        absY,
        pageHeightPx,
        builder,
        deps,
        usedHandleByKey,
        linkRects,
        region,
        childOwnerBlockId,
        mcidCounter,
        structRefs,
      );
    }
    return;
  }

  if (box is TextRunBox) {
    if (phase == _EmitPhase.foreground) {
      _emitTextLeaf(
        box,
        absX,
        absY,
        pageHeightPx,
        builder,
        deps,
        usedHandleByKey,
        linkRects,
        region,
        childOwnerBlockId,
        mcidCounter,
        structRefs,
      );
    }
    return;
  }

  if (box is ImageBox) {
    if (phase == _EmitPhase.background) {
      _emitBoxBackgroundGraphics(box, absX, absY, pageHeightPx, builder);
      _emitBoxBorders(box, absX, absY, pageHeightPx, builder);
      _emitImage(
        box,
        absX,
        absY,
        pageHeightPx,
        builder,
        deps,
        usedImageByKey,
        region,
        childOwnerBlockId,
        mcidCounter,
        structRefs,
      );
    }
    return;
  }

  void walkChild(LayoutBox child, _EmitPhase childPhase) => _walk(
        child,
        absX,
        absY,
        pageHeightPx,
        childPhase,
        builder,
        deps,
        usedHandleByKey,
        usedImageByKey,
        linkRects,
        internalLinkRects,
        region,
        childOwnerBlockId,
        mcidCounter,
        structRefs,
      );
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
    _emitBoxBackgroundGraphics(box, absX, absY, pageHeightPx, builder);
    _emitBoxBorders(box, absX, absY, pageHeightPx, builder);
  }

  if (partition == null) {
    for (final child in _childrenOf(box) ?? const <LayoutBox>[]) {
      walkChild(child, phase);
    }
    for (final child in box.absoluteChildren ?? const <LayoutBox>[]) {
      walkChild(child, phase);
    }
    return;
  }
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

/// Walk one positioned [PageBox], emitting backgrounds/borders/images first,
/// then foreground text glyphs and decorations.
PageEmitResult emitPageContent(PageBox page, PageEmitDeps deps) {
  final builder = ContentStreamBuilder();
  final usedHandleByKey = <String, PdfFontHandle>{};
  final usedImageByKey = <String, PdfImageHandle>{};
  final linkRects = <PdfLinkRect>[];
  final internalLinkRects = <PdfInternalLinkRect>[];
  final mcidCounter = _McidCounter();
  final structRefs = <PdfStructRef>[];
  final pageHeightPx = page.height;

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
      for (final r in group.roots) {
        _walk(
          r,
          0,
          0,
          pageHeightPx,
          phase,
          builder,
          deps,
          usedHandleByKey,
          usedImageByKey,
          linkRects,
          internalLinkRects,
          group.region,
          null,
          mcidCounter,
          structRefs,
        );
      }
    }
  }

  return PageEmitResult(
    contentBytes: builder.toBytes(),
    usedHandles: usedHandleByKey.values.toList(),
    usedImages: usedImageByKey.values.toList(),
    linkRects: linkRects,
    internalLinkRects: internalLinkRects,
    structRefs: structRefs,
  );
}
