library;

import '../../layout/text_shaper.dart';
import '../../render/layout_metadata.dart';
import '../../state/block_id.dart';
import '../../styles/column_config.dart';
import '../../styles/tab_stops.dart';
import '../../styles/writing_mode.dart';

abstract class LayoutBox {
  final String type;
  final String key;
  final double inlineOffset;
  final double blockOffset;
  final double inlineSize;
  final double blockSize;
  final double x;
  final double y;
  final double width;
  final double height;
  final WritingMode writingMode;
  final Direction direction;
  final dynamic computedStyle;
  final dynamic usedStyle;

  const LayoutBox(
      {required this.type,
      required this.key,
      required this.inlineOffset,
      required this.blockOffset,
      required this.inlineSize,
      required this.blockSize,
      required this.x,
      required this.y,
      required this.width,
      required this.height,
      required this.writingMode,
      required this.direction,
      this.computedStyle,
      this.usedStyle});
}

class BlockBox extends LayoutBox {
  final List<LayoutBox> children;
  final BlockId? ownerBlockId;
  const BlockBox(
      {required super.key,
      required super.inlineOffset,
      required super.blockOffset,
      required super.inlineSize,
      required super.blockSize,
      required super.x,
      required super.y,
      required super.width,
      required super.height,
      required super.writingMode,
      required super.direction,
      super.computedStyle,
      super.usedStyle,
      this.children = const [],
      this.ownerBlockId})
      : super(type: 'block');
}

class TableBox extends LayoutBox {
  final List<LayoutBox> children;
  final List<double> columnWidths;
  final List<double> rowHeights;
  final int headerRowCount;

  const TableBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    this.children = const [],
    this.columnWidths = const [],
    this.rowHeights = const [],
    this.headerRowCount = 0,
  }) : super(type: 'table');
}

class TableRowBox extends LayoutBox {
  final List<LayoutBox> children;

  const TableRowBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    this.children = const [],
  }) : super(type: 'table-row');
}

class TableCellBox extends LayoutBox {
  final List<LayoutBox> children;
  final int rowSpan;
  final int colSpan;

  const TableCellBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    this.children = const [],
    this.rowSpan = 1,
    this.colSpan = 1,
  }) : super(type: 'table-cell');
}

class TextRunBox extends LayoutBox {
  final String text;
  final int offsetLength;
  final int? logicalOffsetStart;
  final List<Cluster>? clusters;
  final int bidiLevel;
  final LeaderStyle? tabLeader;

  /// Render metadata of the atomic inline (inline-block / embed) this run
  /// was laid out from, e.g. a cross-reference field's `embedType`,
  /// `targetId`, `refMode` and `numberStyle`. `null` for ordinary text runs.
  ///
  /// Carries the atom's identity past layout so late passes (page-field
  /// substitution, PDF `/GoTo` links) can find it — the TS
  /// `InlineBlockBox.metadata`/`targetId` counterpart.
  final LayoutBoxMetadata? metadata;

  /// Render key of the atomic inline this run was laid out from
  /// (`${blockId}/inline/${i}` or `${tocId}/toc/${i}`); `null` for ordinary
  /// text runs. Matches the `embedKey` of the layout-field passes.
  final String? embedKey;

  /// Present only when a `text-transform` changed the DISPLAY length of this
  /// run relative to its SOURCE (state) span (TS
  /// `TextRunBox.sourceDisplayLengths`, e.g. `ß`→`SS` under `uppercase`):
  /// entry `i` is the number of display UTF-16 code units produced by source
  /// code unit `i`, so its length equals [offsetLength] (collapsed-away
  /// whitespace and forced breaks contribute `0`). `null` for a 1:1 run.
  final List<int>? sourceDisplayLengths;

  const TextRunBox(
      {required super.key,
      required super.inlineOffset,
      required super.blockOffset,
      required super.inlineSize,
      required super.blockSize,
      required super.x,
      required super.y,
      required super.width,
      required super.height,
      required super.writingMode,
      required super.direction,
      super.computedStyle,
      super.usedStyle,
      required this.text,
      this.offsetLength = 0,
      this.logicalOffsetStart,
      this.clusters,
      this.bidiLevel = 0,
      this.tabLeader,
      this.metadata,
      this.embedKey,
      this.sourceDisplayLengths})
      : super(type: 'text-run');

  /// A copy with the given geometry / display text replaced; every other
  /// field — including [metadata] and [embedKey] — is preserved.
  TextRunBox copyWith({
    double? inlineOffset,
    double? blockOffset,
    double? inlineSize,
    double? x,
    double? y,
    double? width,
    String? text,
    List<Cluster>? clusters,
  }) =>
      TextRunBox(
          key: key,
          inlineOffset: inlineOffset ?? this.inlineOffset,
          blockOffset: blockOffset ?? this.blockOffset,
          inlineSize: inlineSize ?? this.inlineSize,
          blockSize: blockSize,
          x: x ?? this.x,
          y: y ?? this.y,
          width: width ?? this.width,
          height: height,
          writingMode: writingMode,
          direction: direction,
          computedStyle: computedStyle,
          usedStyle: usedStyle,
          text: text ?? this.text,
          offsetLength: offsetLength,
          logicalOffsetStart: logicalOffsetStart,
          clusters: clusters ?? this.clusters,
          bidiLevel: bidiLevel,
          tabLeader: tabLeader,
          metadata: metadata,
          embedKey: embedKey,
          sourceDisplayLengths: sourceDisplayLengths);
}

/// Replaced inline image box used by the Canvas backend.
class ImageBox extends LayoutBox {
  final String src;
  final String? alt;

  const ImageBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    required this.src,
    this.alt,
  }) : super(type: 'image');
}

class LineBox extends LayoutBox {
  final List<LayoutBox> children;
  final double baseline;
  final BlockId? ownerBlockId;

  /// UTF-16 offset of the first text run on this visual line.
  final int offsetStart;

  /// Whether wrapping inserted a synthetic hyphen at this line's end.
  final bool endsWithHyphen;

  /// Whether this is the LAST line of its block's inline formatting context
  /// (TS `LineBox.isBlockBoundaryLine`): the single line of a one-line block,
  /// the strut line of an empty block, or the final line of a wrapped /
  /// forced-broken block. Every other line is `false`.
  final bool isBlockBoundaryLine;
  const LineBox(
      {required super.key,
      required super.inlineOffset,
      required super.blockOffset,
      required super.inlineSize,
      required super.blockSize,
      required super.x,
      required super.y,
      required super.width,
      required super.height,
      required super.writingMode,
      required super.direction,
      super.computedStyle,
      super.usedStyle,
      this.children = const [],
      this.baseline = 0,
      this.ownerBlockId,
      this.offsetStart = 0,
      this.endsWithHyphen = false,
      this.isBlockBoundaryLine = false})
      : super(type: 'line');
}

/// Multi-column container box holding side-by-side column [BlockBox] tracks.
class MultiColumnBox extends LayoutBox {
  final List<BlockBox> columns;
  final double columnGap;
  final ColumnRule? columnRule;

  const MultiColumnBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    this.columns = const [],
    this.columnGap = 0,
    this.columnRule,
  }) : super(type: 'multicolumn');
}

/// Non-editable marker box (list marker, paragraph end `¶`, or section break).
class MarkerBox extends LayoutBox {
  final String text;
  final BlockId? ownerBlockId;
  final bool isBoundaryMark;
  final bool isSectionBreak;
  final double? maxInlineSize;

  const MarkerBox({
    required super.key,
    required super.inlineOffset,
    required super.blockOffset,
    required super.inlineSize,
    required super.blockSize,
    required super.x,
    required super.y,
    required super.width,
    required super.height,
    required super.writingMode,
    required super.direction,
    super.computedStyle,
    super.usedStyle,
    required this.text,
    this.ownerBlockId,
    this.isBoundaryMark = false,
    this.isSectionBreak = false,
    this.maxInlineSize,
  }) : super(type: 'marker');
}

/// [box] moved by the physical delta `(dx, dy)`; its logical offsets move by
/// the same amounts (pagination only translates horizontal-tb content along
/// the block axis). Descendants are parent-relative, so only the box itself
/// is rebuilt. Returns [box] unchanged for a zero delta.
LayoutBox translateLayoutBox(LayoutBox box, double dx, double dy) {
  if (dx == 0 && dy == 0) return box;
  final inlineOffset = box.inlineOffset + dx;
  final blockOffset = box.blockOffset + dy;
  final x = box.x + dx;
  final y = box.y + dy;
  return switch (box) {
    BlockBox() => BlockBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: box.children,
        ownerBlockId: box.ownerBlockId),
    TableBox() => TableBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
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
        headerRowCount: box.headerRowCount),
    TableRowBox() => TableRowBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: box.children),
    TableCellBox() => TableCellBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: box.children,
        rowSpan: box.rowSpan,
        colSpan: box.colSpan),
    TextRunBox() => box.copyWith(
        inlineOffset: inlineOffset, blockOffset: blockOffset, x: x, y: y),
    ImageBox() => ImageBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        src: box.src,
        alt: box.alt),
    LineBox() => LineBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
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
        isBlockBoundaryLine: box.isBlockBoundaryLine),
    MultiColumnBox() => MultiColumnBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        columns: box.columns,
        columnGap: box.columnGap,
        columnRule: box.columnRule),
    MarkerBox() => MarkerBox(
        key: box.key,
        inlineOffset: inlineOffset,
        blockOffset: blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        text: box.text,
        ownerBlockId: box.ownerBlockId,
        isBoundaryMark: box.isBoundaryMark,
        isSectionBreak: box.isSectionBreak,
        maxInlineSize: box.maxInlineSize),
    _ => box,
  };
}

/// [box] rebuilt with new PHYSICAL geometry `(x, y, width, height)` and,
/// for container boxes, new [children] (for a [MultiColumnBox], its
/// `columns`, which must then all be [BlockBox]es). The LOGICAL fields
/// (`inlineOffset`/`blockOffset`/`inlineSize`/`blockSize`) and every other
/// field are preserved — the counterpart of the TS factory re-run in
/// `rebuildBoxWithOffsets`, used by the vertical physicalize pass
/// (`physicalize_vertical.dart`) to bake the logical→physical mapping.
///
/// A [children] list on a leaf box is ignored. Unknown box types (e.g. a
/// `PageBox`, whose frame is rebuilt by its own pass) are returned as is.
LayoutBox rebuildLayoutBoxPhysical(
  LayoutBox box, {
  required double x,
  required double y,
  required double width,
  required double height,
  List<LayoutBox>? children,
}) {
  return switch (box) {
    BlockBox() => BlockBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children ?? box.children,
        ownerBlockId: box.ownerBlockId),
    TableBox() => TableBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children ?? box.children,
        columnWidths: box.columnWidths,
        rowHeights: box.rowHeights,
        headerRowCount: box.headerRowCount),
    TableRowBox() => TableRowBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children ?? box.children),
    TableCellBox() => TableCellBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children ?? box.children,
        rowSpan: box.rowSpan,
        colSpan: box.colSpan),
    TextRunBox() => TextRunBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        text: box.text,
        offsetLength: box.offsetLength,
        logicalOffsetStart: box.logicalOffsetStart,
        clusters: box.clusters,
        bidiLevel: box.bidiLevel,
        tabLeader: box.tabLeader,
        metadata: box.metadata,
        embedKey: box.embedKey,
        sourceDisplayLengths: box.sourceDisplayLengths),
    ImageBox() => ImageBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        src: box.src,
        alt: box.alt),
    LineBox() => LineBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children ?? box.children,
        baseline: box.baseline,
        ownerBlockId: box.ownerBlockId,
        offsetStart: box.offsetStart,
        endsWithHyphen: box.endsWithHyphen,
        isBlockBoundaryLine: box.isBlockBoundaryLine),
    MultiColumnBox() => MultiColumnBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        columns: children == null
            ? box.columns
            : [for (final c in children) c as BlockBox],
        columnGap: box.columnGap,
        columnRule: box.columnRule),
    MarkerBox() => MarkerBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: width,
        height: height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        text: box.text,
        ownerBlockId: box.ownerBlockId,
        isBoundaryMark: box.isBoundaryMark,
        isSectionBreak: box.isSectionBreak,
        maxInlineSize: box.maxInlineSize),
    _ => box,
  };
}
