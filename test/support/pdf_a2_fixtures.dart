/// Layout fixtures shared by the ported pdf font/writer tests (fork A2):
/// a minimal [ComputedStyle] builder, a text-run builder and a page builder.
library;

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

/// A [ComputedStyle] with neutral defaults; only the font/color fields the
/// pdf providers read are parameterised.
ComputedStyle a2Style({
  String fontFamily = 'sans-serif',
  double fontSize = 12,
  FontWeight fontWeight = FontWeight.normal,
  FontStyle fontStyle = FontStyle.normal,
  String color = '#000000',
  String backgroundColor = 'transparent',
  bool underline = false,
  bool lineThrough = false,
}) =>
    ComputedStyle(
      display: Display.block,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      inlineSize: const LengthOrAuto.auto(),
      blockSize: const LengthOrAuto.auto(),
      minInlineSize: const LengthOrAuto.auto(),
      minBlockSize: const LengthOrAuto.auto(),
      maxInlineSize: const LengthOrAuto.auto(),
      maxBlockSize: const LengthOrAuto.auto(),
      boxSizing: BoxSizing.contentBox,
      marginBlockStart: const ComputedLengthValue(ComputedLength.px(0)),
      marginBlockEnd: const ComputedLengthValue(ComputedLength.px(0)),
      marginInlineStart: const ComputedLengthValue(ComputedLength.px(0)),
      marginInlineEnd: const ComputedLengthValue(ComputedLength.px(0)),
      paddingBlockStart: const ComputedLength.px(0),
      paddingBlockEnd: const ComputedLength.px(0),
      paddingInlineStart: const ComputedLength.px(0),
      paddingInlineEnd: const ComputedLength.px(0),
      borderBlockStartWidth: 0,
      borderBlockEndWidth: 0,
      borderInlineStartWidth: 0,
      borderInlineEndWidth: 0,
      borderBlockStartStyle: BorderStyle.none,
      borderBlockEndStyle: BorderStyle.none,
      borderInlineStartStyle: BorderStyle.none,
      borderInlineEndStyle: BorderStyle.none,
      borderBlockStartColor: 'black',
      borderBlockEndColor: 'black',
      borderInlineStartColor: 'black',
      borderInlineEndColor: 'black',
      backgroundColor: backgroundColor,
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      underline: underline,
      lineThrough: lineThrough,
      lineHeight: 1.2,
      color: color,
      whiteSpace: WhiteSpace.normal,
      verticalAlign: VerticalAlign.baseline,
      textAlign: TextAlign.start,
      textIndent: const ComputedLength.px(0),
      textWrap: TextWrap.wrap,
      hyphens: Hyphens.none,
      language: 'en',
      hyphenateLimitChars: const [5, 2, 2],
      overflowWrap: OverflowWrap.normal,
      letterSpacing: 0.0,
      wordSpacing: 0.0,
      textTransform: TextTransform.none,
      fontFeatureSettings: const [],
      tabStops: const [],
      defaultTabStop: 48,
      float: Float.none,
      clear: Clear.none,
      breakBefore: BreakBefore.auto,
      breakAfter: BreakAfter.auto,
      breakInside: BreakInside.auto,
      widows: 2,
      orphans: 2,
      listStyleType: ListStyleType.none,
      listStylePosition: ListStylePosition.outside,
      position: Position.staticPosition,
      insetBlockStart: const LengthOrAuto.auto(),
      insetBlockEnd: const LengthOrAuto.auto(),
      insetInlineStart: const LengthOrAuto.auto(),
      insetInlineEnd: const LengthOrAuto.auto(),
      zIndex: 'auto',
      transform: const [],
      transformOrigin: const TransformOrigin(
        x: Length.percent(50),
        y: Length.percent(50),
      ),
      opacity: 1.0,
    );

/// A horizontal text run at ([x],[y]) whose width is `text.length * 8` (the TS
/// fixtures' uniform 8px `clusterWidths`).
TextRunBox a2Run(
  String text,
  double x,
  double y,
  String fontFamily, {
  String key = 'run',
  double fontSize = 12,
}) =>
    TextRunBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: text.length * 8.0,
      blockSize: 16,
      x: x,
      y: y,
      width: text.length * 8.0,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: a2Style(fontFamily: fontFamily, fontSize: fontSize),
      text: text,
      offsetLength: text.length,
    );

/// A horizontal page box with the given [children] and no slots.
PageBox a2Page(
  List<LayoutBox> children, {
  double width = 200,
  double height = 100,
  int pageIndex = 0,
}) =>
    PageBox(
      key: 'page-$pageIndex',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: width,
      blockSize: height,
      x: 0,
      y: 0,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
      pageIndex: pageIndex,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );
