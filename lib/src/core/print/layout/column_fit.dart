/// Multi-column flow distribution and column-height balancing.
///
/// Port of `packages/print/src/layout/column-fit.ts`.
library;

import 'dart:math' as math;

import '../../styles/writing_mode.dart';
import 'layout_box.dart';
import 'section_column_config.dart';

/// One column's slice of distributed content on a multi-column page.
class ColumnSlice {
  final int columnIndex;
  final List<LayoutBox> children;
  final double consumedBlockSize;

  const ColumnSlice({
    required this.columnIndex,
    required this.children,
    required this.consumedBlockSize,
  });
}

/// Result of distributing flow boxes into one multi-column page.
class ColumnFitResult {
  final List<ColumnSlice> columns;
  final List<LayoutBox> overflow;
  final double maxColumnHeight;

  const ColumnFitResult({
    required this.columns,
    required this.overflow,
    required this.maxColumnHeight,
  });

  bool get hasOverflow => overflow.isNotEmpty;
}

const double _balanceTolerance = 0.5;

LayoutBox _positionAtBlockOffset(LayoutBox box, double y) {
  if (box.blockOffset == y && box.y == y) return box;
  if (box is BlockBox) {
    return BlockBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      children: box.children,
      ownerBlockId: box.ownerBlockId,
    );
  }
  if (box is LineBox) {
    return LineBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      children: box.children,
      baseline: box.baseline,
      ownerBlockId: box.ownerBlockId,
      offsetStart: box.offsetStart,
      endsWithHyphen: box.endsWithHyphen,
      isBlockBoundaryLine: box.isBlockBoundaryLine,
    );
  }
  if (box is TableBox) {
    return TableBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      children: box.children,
      columnWidths: box.columnWidths,
      rowHeights: box.rowHeights,
      headerRowCount: box.headerRowCount,
    );
  }
  if (box is ImageBox) {
    return ImageBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      src: box.src,
      alt: box.alt,
    );
  }
  return box;
}

({BlockBox head, BlockBox tail})? _splitBlockBox(
  BlockBox box,
  double availableHeight,
) {
  if (box.children.length <= 1 || availableHeight <= 0) return null;

  var splitAt = 0;
  var headHeight = 0.0;
  while (splitAt < box.children.length) {
    final child = box.children[splitAt];
    if (headHeight + child.blockSize > availableHeight) break;
    headHeight += child.blockSize;
    splitAt++;
  }

  if (splitAt == 0 || splitAt >= box.children.length) return null;

  final headChildren = <LayoutBox>[];
  var hy = 0.0;
  for (var i = 0; i < splitAt; i++) {
    final c = box.children[i];
    headChildren.add(_positionAtBlockOffset(c, hy));
    hy += c.blockSize;
  }

  final tailChildren = <LayoutBox>[];
  var ty = 0.0;
  for (var i = splitAt; i < box.children.length; i++) {
    final c = box.children[i];
    tailChildren.add(_positionAtBlockOffset(c, ty));
    ty += c.blockSize;
  }

  final head = BlockBox(
    key: '${box.key}-col-head-$splitAt',
    inlineOffset: box.inlineOffset,
    blockOffset: 0,
    inlineSize: box.inlineSize,
    blockSize: hy,
    x: box.x,
    y: 0,
    width: box.width,
    height: hy,
    writingMode: box.writingMode,
    direction: box.direction,
    computedStyle: box.computedStyle,
    usedStyle: box.usedStyle,
    children: List.unmodifiable(headChildren),
    ownerBlockId: box.ownerBlockId,
  );
  final tail = BlockBox(
    key: '${box.key}-col-tail-$splitAt',
    inlineOffset: box.inlineOffset,
    blockOffset: 0,
    inlineSize: box.inlineSize,
    blockSize: ty,
    x: box.x,
    y: 0,
    width: box.width,
    height: ty,
    writingMode: box.writingMode,
    direction: box.direction,
    computedStyle: box.computedStyle,
    usedStyle: box.usedStyle,
    children: List.unmodifiable(tailChildren),
    ownerBlockId: box.ownerBlockId,
  );
  return (head: head, tail: tail);
}

/// Distribute [boxes] sequentially across [columnCount] columns of height
/// [columnHeight], returning each column's slice and any remaining [overflow]
/// boxes that did not fit on this page.
ColumnFitResult fitColumnsOnPage({
  required List<LayoutBox> boxes,
  required double columnHeight,
  required int columnCount,
}) {
  final count = columnCount < 1 ? 1 : columnCount;
  final queue = List<LayoutBox>.of(boxes);
  final columns = <ColumnSlice>[];
  var maxHeight = 0.0;

  for (var col = 0; col < count; col++) {
    final placed = <LayoutBox>[];
    var consumed = 0.0;

    while (queue.isNotEmpty) {
      final next = queue.first;
      if (consumed + next.blockSize <= columnHeight) {
        queue.removeAt(0);
        placed.add(_positionAtBlockOffset(next, consumed));
        consumed += next.blockSize;
        continue;
      }

      // Try splitting a multi-line BlockBox at child boundaries.
      final remaining = columnHeight - consumed;
      if (next is BlockBox && remaining > 0) {
        final split = _splitBlockBox(next, remaining);
        if (split != null) {
          queue.removeAt(0);
          placed.add(_positionAtBlockOffset(split.head, consumed));
          consumed += split.head.blockSize;
          queue.insert(0, split.tail);
          break;
        }
      }

      // Guarantee forward progress: if column is still empty, place at least
      // one box (or its first child fragment if splittable).
      if (placed.isEmpty) {
        queue.removeAt(0);
        if (next is BlockBox && next.children.length > 1) {
          final first = next.children.first;
          final rest = next.children.sublist(1);
          var ry = 0.0;
          final tailChildren = <LayoutBox>[];
          for (final c in rest) {
            tailChildren.add(_positionAtBlockOffset(c, ry));
            ry += c.blockSize;
          }
          placed.add(_positionAtBlockOffset(
            BlockBox(
              key: '${next.key}-col-force-0',
              inlineOffset: next.inlineOffset,
              blockOffset: 0,
              inlineSize: next.inlineSize,
              blockSize: first.blockSize,
              x: next.x,
              y: 0,
              width: next.width,
              height: first.blockSize,
              writingMode: next.writingMode,
              direction: next.direction,
              computedStyle: next.computedStyle,
              usedStyle: next.usedStyle,
              children: [_positionAtBlockOffset(first, 0)],
              ownerBlockId: next.ownerBlockId,
            ),
            consumed,
          ));
          consumed += first.blockSize;
          queue.insert(
            0,
            BlockBox(
              key: '${next.key}-col-force-tail',
              inlineOffset: next.inlineOffset,
              blockOffset: 0,
              inlineSize: next.inlineSize,
              blockSize: ry,
              x: next.x,
              y: 0,
              width: next.width,
              height: ry,
              writingMode: next.writingMode,
              direction: next.direction,
              computedStyle: next.computedStyle,
              usedStyle: next.usedStyle,
              children: List.unmodifiable(tailChildren),
              ownerBlockId: next.ownerBlockId,
            ),
          );
        } else {
          placed.add(_positionAtBlockOffset(next, consumed));
          consumed += next.blockSize;
        }
      }
      break;
    }

    if (consumed > maxHeight) maxHeight = consumed;
    columns.add(ColumnSlice(
      columnIndex: col,
      children: List.unmodifiable(placed),
      consumedBlockSize: consumed,
    ));
  }

  return ColumnFitResult(
    columns: List.unmodifiable(columns),
    overflow: List.unmodifiable(queue),
    maxColumnHeight: maxHeight,
  );
}

/// Binary-search the minimal balanced column height in `(0, maxColumnHeight]`
/// so that [boxes] pack into [columnCount] columns without overflow or forced
/// per-column spill (CSS `column-fill: balance`).
double balanceColumnHeight({
  required List<LayoutBox> boxes,
  required int columnCount,
  required double maxColumnHeight,
}) {
  if (columnCount <= 1 || boxes.isEmpty) return maxColumnHeight;

  bool stableFits(double h) {
    final fit = fitColumnsOnPage(
      boxes: boxes,
      columnHeight: h,
      columnCount: columnCount,
    );
    return !fit.hasOverflow &&
        fit.columns.every((c) => c.consumedBlockSize <= h);
  }

  if (!stableFits(maxColumnHeight)) return maxColumnHeight;

  var lo = 0.0;
  var hi = maxColumnHeight;
  while (hi - lo > _balanceTolerance) {
    final mid = (lo + hi) / 2.0;
    if (stableFits(mid)) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

/// Distribute [boxes] across one or more [MultiColumnBox] pages.
///
/// Each column track is positioned at `x = colIndex * (trackWidth + columnGap)`
/// where `trackWidth = computeTrackInlineSize(contentInlineSize, columnConfig)`.
/// When [balanceLastPage] is `true`, the final page uses [balanceColumnHeight]
/// to even out column heights.
List<MultiColumnBox> distributeIntoMultiColumnPages({
  required List<LayoutBox> boxes,
  required double contentInlineSize,
  required double pageContentHeight,
  required ColumnConfig columnConfig,
  bool balanceLastPage = true,
  String keyPrefix = 'multicol',
  WritingMode writingMode = WritingMode.horizontalTb,
  Direction direction = Direction.ltr,
  dynamic computedStyle,
  dynamic usedStyle,
}) {
  final count = columnConfig.columnCount < 1 ? 1 : columnConfig.columnCount;
  final gap = columnConfig.columnGap;
  final trackWidth = computeTrackInlineSize(contentInlineSize, columnConfig);

  final pages = <MultiColumnBox>[];
  var remaining = List<LayoutBox>.of(boxes);
  var pageIdx = 0;

  do {
    var fit = fitColumnsOnPage(
      boxes: remaining,
      columnHeight: pageContentHeight,
      columnCount: count,
    );

    if (!fit.hasOverflow &&
        balanceLastPage &&
        count > 1 &&
        remaining.isNotEmpty) {
      final balancedHeight = balanceColumnHeight(
        boxes: remaining,
        columnCount: count,
        maxColumnHeight: pageContentHeight,
      );
      fit = fitColumnsOnPage(
        boxes: remaining,
        columnHeight: balancedHeight,
        columnCount: count,
      );
    }

    final boxHeight = math.min(
      pageContentHeight,
      fit.maxColumnHeight > 0 ? fit.maxColumnHeight : 0.0,
    );

    final colBoxes = <BlockBox>[];
    for (var k = 0; k < fit.columns.length; k++) {
      final slice = fit.columns[k];
      final colX = direction == Direction.rtl
          ? (count - 1 - k) * (trackWidth + gap)
          : k * (trackWidth + gap);
      final colHeight =
          slice.consumedBlockSize > 0 ? slice.consumedBlockSize : boxHeight;
      colBoxes.add(BlockBox(
        key: '$keyPrefix-p$pageIdx-col-$k',
        inlineOffset: k * (trackWidth + gap),
        blockOffset: 0,
        inlineSize: trackWidth,
        blockSize: colHeight,
        x: colX,
        y: 0,
        width: trackWidth,
        height: colHeight,
        writingMode: writingMode,
        direction: direction,
        computedStyle: computedStyle,
        usedStyle: usedStyle,
        children: slice.children,
      ));
    }

    pages.add(MultiColumnBox(
      key: '$keyPrefix-p$pageIdx',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: contentInlineSize,
      blockSize: boxHeight,
      x: 0,
      y: 0,
      width: contentInlineSize,
      height: boxHeight,
      writingMode: writingMode,
      direction: direction,
      computedStyle: computedStyle,
      usedStyle: usedStyle,
      columns: List.unmodifiable(colBoxes),
      columnGap: gap,
      columnRule: columnConfig.columnRule,
    ));

    remaining = List<LayoutBox>.of(fit.overflow);
    pageIdx++;
  } while (remaining.isNotEmpty);

  return List.unmodifiable(pages);
}
