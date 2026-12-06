/// Per-page index of `¶` paragraph end-marks and section-break boundary marks,
/// clipped against page, table-cell, and multi-column ancestor clips.
///
/// Port of `packages/print/src/cursor/boundary-mark-index.ts`.
library;

import '../../state/block_id.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/line_extent.dart';
import '../layout/page_box.dart';
import 'ancestor_clip.dart';

/// One visible boundary mark (`¶` end-mark or section-break label) in
/// page-local physical coordinates.
class BoundaryMarkEntry {
  final BlockId blockId;

  /// Visible (clipped) left edge.
  final double x;

  /// Visible (clipped) top edge.
  final double y;

  /// Visible (clipped) width.
  final double width;

  /// Visible (clipped) height.
  final double height;

  /// Unclipped glyph origin X (for drawing with a clip rect).
  final double glyphX;

  /// Unclipped glyph origin Y (for drawing with a clip rect).
  final double glyphY;

  final int pageIndex;
  final bool isSectionBreak;

  /// The explicit layout [MarkerBox] this entry indexes (a tracked ¶ /
  /// section-break label placed by the layout, TS `BoundaryMarkRect.box`);
  /// `null` for a synthesized end-mark.
  final MarkerBox? box;

  const BoundaryMarkEntry({
    required this.blockId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.glyphX,
    required this.glyphY,
    required this.pageIndex,
    this.isSectionBreak = false,
    this.box,
  });

  bool contains(double px, double py) =>
      px >= x && px < x + width && py >= y && py < y + height;
}

/// Spatial and per-block index of visible boundary marks on one [PageBox].
class BoundaryMarkIndex {
  final int pageIndex;
  final List<BoundaryMarkEntry> all;
  final Map<BlockId, List<BoundaryMarkEntry>> byBlock;

  /// The explicit (layout-placed) marks by their [MarkerBox] (identity).
  final Map<MarkerBox, BoundaryMarkEntry> byBox;

  const BoundaryMarkIndex({
    required this.pageIndex,
    required this.all,
    required this.byBlock,
    this.byBox = const {},
  });

  bool get isEmpty => all.isEmpty;

  /// Hit-test visible boundary marks at page-local coordinates `(x, y)`.
  BoundaryMarkEntry? hitTest(double x, double y) {
    for (var i = all.length - 1; i >= 0; i--) {
      final entry = all[i];
      if (entry.contains(x, y)) return entry;
    }
    return null;
  }
}

class _LastLineRecord {
  final LineBox line;
  final double x;
  final double y;
  final ClipRect clip;

  const _LastLineRecord({
    required this.line,
    required this.x,
    required this.y,
    required this.clip,
  });
}

/// Build a [BoundaryMarkIndex] for [page] in page-local physical coordinates.
///
/// Indexes:
/// 1. Explicit [MarkerBox]es with `isBoundaryMark == true` (clipped by their
///    `maxInlineSize` and ancestor clips).
/// 2. Synthesized `¶` end-marks at the visual end of the last [LineBox] of each
///    text-bearing block on [page] that did not already emit an explicit
///    boundary [MarkerBox], clipped against ancestor clips (page, table cell,
///    multi-column).
BoundaryMarkIndex buildBoundaryMarkIndex(
  PageBox page, {
  double glyphWidth = 8.0,
}) {
  final all = <BoundaryMarkEntry>[];
  final explicitBlocks = <BlockId>{};
  final lastLineByBlock = <BlockId, _LastLineRecord>{};

  final rootClip = pageClipRect(page);

  void walk(
    LayoutBox box,
    double parentX,
    double parentY,
    ClipRect currentClip,
  ) {
    if (box is TextRunBox) return;

    final x = parentX + box.x;
    final y = parentY + box.y;

    if (box is MarkerBox) {
      if (!box.isBoundaryMark || box.ownerBlockId == null) return;
      var markClip = currentClip;
      if (box.maxInlineSize != null) {
        final max = box.maxInlineSize!;
        if (box.writingMode == WritingMode.horizontalTb) {
          final cap = box.direction == Direction.rtl
              ? ClipRect(
                  x0: x + box.width - max,
                  y0: double.negativeInfinity,
                  x1: double.infinity,
                  y1: double.infinity,
                )
              : ClipRect(
                  x0: double.negativeInfinity,
                  y0: double.negativeInfinity,
                  x1: x + max,
                  y1: double.infinity,
                );
          markClip = intersectClip(markClip, cap);
        } else {
          final cap = box.direction == Direction.rtl
              ? ClipRect(
                  x0: double.negativeInfinity,
                  y0: y + box.height - max,
                  x1: double.infinity,
                  y1: double.infinity,
                )
              : ClipRect(
                  x0: double.negativeInfinity,
                  y0: double.negativeInfinity,
                  x1: double.infinity,
                  y1: y + max,
                );
          markClip = intersectClip(markClip, cap);
        }
      }
      final visible = intersectClip(
        markClip,
        ClipRect.fromLTWH(x, y, box.width, box.height),
      );
      if (visible.isEmpty) return;
      explicitBlocks.add(box.ownerBlockId!);
      all.add(BoundaryMarkEntry(
        blockId: box.ownerBlockId!,
        x: visible.x0,
        y: visible.y0,
        width: visible.width,
        height: visible.height,
        glyphX: x,
        glyphY: y,
        pageIndex: page.pageIndex,
        isSectionBreak: box.isSectionBreak,
        box: box,
      ));
      return;
    }

    if (box is LineBox && box.ownerBlockId != null) {
      lastLineByBlock[box.ownerBlockId!] = _LastLineRecord(
        line: box,
        x: x,
        y: y,
        clip: currentClip,
      );
    }

    final childClip = box is TableCellBox
        ? intersectClip(
            currentClip,
            ClipRect.fromLTWH(x, y, box.width, box.height),
          )
        : currentClip;

    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        final colClip = columnClipRect(box.columns, col, x, y, childClip);
        walk(col, x, y, colClip);
      }
    } else {
      final children = switch (box) {
        BlockBox(:final children) => children,
        TableBox(:final children) => children,
        TableRowBox(:final children) => children,
        TableCellBox(:final children) => children,
        LineBox(:final children) => children,
        _ => const <LayoutBox>[],
      };
      for (final child in children) {
        walk(child, x, y, childClip);
      }
    }
    // Abs-pos descendants (TS `collect` descends `absoluteChildren` in the
    // box's own frame).
    for (final child in box.absoluteChildren ?? const <LayoutBox>[]) {
      walk(child, x, y, childClip);
    }
  }

  if (page.headerSlot != null) walk(page.headerSlot!, 0, 0, rootClip);
  for (final child in page.children) {
    walk(child, 0, 0, rootClip);
  }
  if (page.footerSlot != null) walk(page.footerSlot!, 0, 0, rootClip);
  if (page.footnoteSlot != null) walk(page.footnoteSlot!, 0, 0, rootClip);

  // Synthesize ¶ end-marks for blocks that had LineBoxes but no explicit
  // MarkerBox boundary mark.
  for (final entry in lastLineByBlock.entries) {
    final blockId = entry.key;
    if (explicitBlocks.contains(blockId)) continue;
    final rec = entry.value;
    final line = rec.line;
    final isRtl = line.direction == Direction.rtl;
    // The ¶ hangs after the CONTENT's inline end (the line spans its whole
    // available band).
    final content = lineContentExtent(line);
    final glyphX =
        isRtl ? rec.x + content.start - glyphWidth : rec.x + content.end;
    final glyphY = rec.y;
    final glyphH = line.height > 0 ? line.height : 1.0;

    final visible = intersectClip(
      rec.clip,
      ClipRect.fromLTWH(glyphX, glyphY, glyphWidth, glyphH),
    );
    if (visible.isEmpty) continue;

    all.add(BoundaryMarkEntry(
      blockId: blockId,
      x: visible.x0,
      y: visible.y0,
      width: visible.width,
      height: visible.height,
      glyphX: glyphX,
      glyphY: glyphY,
      pageIndex: page.pageIndex,
      isSectionBreak: false,
    ));
  }

  final byBlock = <BlockId, List<BoundaryMarkEntry>>{};
  for (final m in all) {
    (byBlock[m.blockId] ??= <BoundaryMarkEntry>[]).add(m);
  }

  final byBox = Map<MarkerBox, BoundaryMarkEntry>.identity();
  for (final m in all) {
    if (m.box != null) byBox[m.box!] = m;
  }

  return BoundaryMarkIndex(
    pageIndex: page.pageIndex,
    byBox: byBox,
    all: List.unmodifiable(all),
    byBlock: Map.unmodifiable({
      for (final e in byBlock.entries)
        e.key: List<BoundaryMarkEntry>.unmodifiable(e.value),
    }),
  );
}

final Expando<BoundaryMarkIndex> _indexCache =
    Expando<BoundaryMarkIndex>('boundaryMarkIndex');

/// [buildBoundaryMarkIndex] of [page] (default glyph width), memoized by page
/// identity.
BoundaryMarkIndex boundaryMarkIndexOf(PageBox page) =>
    _indexCache[page] ??= buildBoundaryMarkIndex(page);

/// The indexed (visible, clipped) rect of the layout-placed mark [box] on
/// [page] (TS `boundaryMarkRectOf`); `null` when it is clipped away entirely
/// (or [box] is not a boundary mark of [page]). Page-local coordinates.
BoundaryMarkEntry? boundaryMarkRectOf(PageBox page, MarkerBox box) =>
    boundaryMarkIndexOf(page).byBox[box];
