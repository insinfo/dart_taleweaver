/// Print page geometry (port of TS `PageConfig` / `PageMargins`,
/// `packages/core/src/state/page-config.ts`).
///
/// LOGICAL, like TS: [PrintPageSize.width] is the page's inline-size (TS
/// `pageInlineSize`) and [PrintPageSize.height] its block-size (TS
/// `pageBlockSize`); the margins follow the layout's horizontal projection —
/// [PrintPageMargins.top] / [PrintPageMargins.bottom] are the block-start /
/// block-end margins and [PrintPageMargins.left] / [PrintPageMargins.right]
/// the inline-start / inline-end margins. For a `horizontal-tb` document the
/// logical and physical readings coincide.
///
/// TS never converts a physical sheet into the logical config: the host
/// hands `EditorConfig.pageConfig` (already logical) to the layout driver,
/// and the page box maps it to physical through `logicalToPhysical` (a
/// vertical page is `pageBlockSize` wide and `pageInlineSize` tall). A
/// vertical document laid out on a physical sheet (e.g. portrait A4) must
/// therefore swap the axes BEFORE layout — use [PrintLayoutConfig.forSheet]
/// at the host boundary.
library;

import '../../styles/writing_mode.dart';

/// Logical page size: [width] = inline-size, [height] = block-size.
class PrintPageSize {
  /// Inline-size (TS `pageInlineSize`; the physical width only in
  /// `horizontal-tb`).
  final double width;

  /// Block-size (TS `pageBlockSize`; the physical height only in
  /// `horizontal-tb`).
  final double height;
  const PrintPageSize(this.width, this.height);

  /// TS `pageInlineSize`.
  double get inlineSize => width;

  /// TS `pageBlockSize`.
  double get blockSize => height;
}

/// Logical page margins in the horizontal projection: [top] = block-start,
/// [bottom] = block-end, [left] = inline-start, [right] = inline-end.
class PrintPageMargins {
  final double top;
  final double right;
  final double bottom;
  final double left;
  const PrintPageMargins(
      {this.top = 72, this.right = 72, this.bottom = 72, this.left = 72});
}

class PrintLayoutConfig {
  final PrintPageSize pageSize;
  final PrintPageMargins margins;
  final double pageGap;
  const PrintLayoutConfig(
      {this.pageSize = const PrintPageSize(612, 792),
      this.margins = const PrintPageMargins(),
      this.pageGap = 24});

  /// The logical config of a PHYSICAL sheet ([sheetWidth] × [sheetHeight],
  /// physical [sheetMargins]) for a document in [writingMode].
  ///
  /// `horizontal-tb` is the identity. In the vertical modes the inline axis
  /// runs down the sheet (inline-size = [sheetHeight], inline-start = top
  /// margin) and the block axis across it (block-size = [sheetWidth]); the
  /// block-start margin is the RIGHT edge for `vertical-rl` (columns
  /// progress right → left) and the LEFT edge for `vertical-lr`. So a
  /// `vertical-rl` portrait A4 yields columns `297mm − top − bottom` long,
  /// and the laid-out page is again `sheetWidth × sheetHeight` physically.
  factory PrintLayoutConfig.forSheet({
    required double sheetWidth,
    required double sheetHeight,
    PrintPageMargins sheetMargins = const PrintPageMargins(),
    WritingMode writingMode = WritingMode.horizontalTb,
    double pageGap = 24,
  }) {
    switch (writingMode) {
      case WritingMode.horizontalTb:
        return PrintLayoutConfig(
            pageSize: PrintPageSize(sheetWidth, sheetHeight),
            margins: sheetMargins,
            pageGap: pageGap);
      case WritingMode.verticalRl:
      case WritingMode.verticalLr:
        final rl = writingMode == WritingMode.verticalRl;
        return PrintLayoutConfig(
            pageSize: PrintPageSize(sheetHeight, sheetWidth),
            margins: PrintPageMargins(
                top: rl ? sheetMargins.right : sheetMargins.left,
                bottom: rl ? sheetMargins.left : sheetMargins.right,
                left: sheetMargins.top,
                right: sheetMargins.bottom),
            pageGap: pageGap);
    }
  }

  /// Content inline-size (TS `pageInlineSize − inlineStart − inlineEnd`).
  double get contentWidth => pageSize.width - margins.left - margins.right;

  /// Content block-size (TS `pageBlockSize − blockStart − blockEnd`).
  double get contentHeight => pageSize.height - margins.top - margins.bottom;

  /// Physical width of a page laid out in [writingMode] (TS
  /// `logicalToPhysical`: the block-size in a vertical mode).
  double physicalWidthIn(WritingMode writingMode) =>
      writingMode == WritingMode.horizontalTb
          ? pageSize.width
          : pageSize.height;

  /// Physical height of a page laid out in [writingMode] (the inline-size in
  /// a vertical mode).
  double physicalHeightIn(WritingMode writingMode) =>
      writingMode == WritingMode.horizontalTb
          ? pageSize.height
          : pageSize.width;
}
