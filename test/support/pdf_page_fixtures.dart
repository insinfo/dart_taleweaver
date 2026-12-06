/// Layout-box fixtures for the page-emitter tests (ports of the TS
/// `page-emitter.test.ts` / `page-emitter-structure.test.ts` stubs).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';
import 'package:taleweaver/src/core/styles/used_style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';

/// Latin-1 decode of a content stream (TS `new TextDecoder("latin1")`).
String decodeLatin1Bytes(Uint8List b) => latin1.decode(b);

/// Count non-overlapping occurrences of [pattern] in [s].
int countMatches(String s, Pattern pattern) => pattern.allMatches(s).length;

/// A [ComputedStyle] with neutral defaults; the fields the page emitter reads
/// are parameterised.
ComputedStyle peStyle({
  double fontSize = 12,
  String color = '#000000',
  String backgroundColor = 'transparent',
  bool underline = false,
  bool lineThrough = false,
  List<TransformFn> transform = const [],
  TransformOrigin transformOrigin = const TransformOrigin(
    x: Length.percent(50),
    y: Length.percent(50),
  ),
  double opacity = 1.0,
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
      fontFamily: 'sans-serif',
      fontSize: fontSize,
      fontWeight: FontWeight.normal,
      fontStyle: FontStyle.normal,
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
      transform: transform,
      transformOrigin: transformOrigin,
      opacity: opacity,
    );

/// A [UsedStyle] with per-side borders (TS `NO_BORDER_USED_STYLE` when every
/// width is 0).
UsedStyle peUsed({
  double blockStartWidth = 0,
  BorderStyle blockStartStyle = BorderStyle.none,
  double blockEndWidth = 0,
  BorderStyle blockEndStyle = BorderStyle.none,
  double inlineStartWidth = 0,
  BorderStyle inlineStartStyle = BorderStyle.none,
  double inlineEndWidth = 0,
  BorderStyle inlineEndStyle = BorderStyle.none,
  String color = '#000000',
}) =>
    UsedStyle(
      display: Display.block,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      boxSizing: BoxSizing.contentBox,
      marginBlockStart: 0,
      marginBlockEnd: 0,
      marginInlineStart: 0,
      marginInlineEnd: 0,
      paddingBlockStart: 0,
      paddingBlockEnd: 0,
      paddingInlineStart: 0,
      paddingInlineEnd: 0,
      borderBlockStartWidth: blockStartWidth,
      borderBlockEndWidth: blockEndWidth,
      borderInlineStartWidth: inlineStartWidth,
      borderInlineEndWidth: inlineEndWidth,
      borderBlockStartStyle: blockStartStyle,
      borderBlockEndStyle: blockEndStyle,
      borderInlineStartStyle: inlineStartStyle,
      borderInlineEndStyle: inlineEndStyle,
      borderBlockStartColor: color,
      borderBlockEndColor: color,
      borderInlineStartColor: color,
      borderInlineEndColor: color,
      backgroundColor: 'transparent',
      fontFamily: 'sans-serif',
      fontSize: 12,
      fontWeight: FontWeight.normal,
      fontStyle: FontStyle.normal,
      underline: false,
      lineThrough: false,
      lineHeight: 14,
      color: '#000000',
      whiteSpace: WhiteSpace.normal,
      verticalAlign: VerticalAlign.baseline,
      textAlign: TextAlign.start,
      textIndent: 0,
      textWrap: TextWrap.wrap,
      hyphens: Hyphens.none,
      language: 'en',
      hyphenateLimitChars: const [5, 2, 2],
      overflowWrap: OverflowWrap.normal,
      letterSpacing: 0,
      wordSpacing: 0,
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
    );

/// The all-zero-border used style (TS `NO_BORDER_USED_STYLE`).
final UsedStyle noBorderUsedStyle = peUsed();

/// Shaped clusters from TS-style per-UTF-16-code-unit `clusterWidths`: one
/// cluster per code unit carrying its width (interior units of a grapheme
/// carry 0 in the TS convention, which folds the same way).
List<Cluster> clustersFromWidths(List<double> widths) => [
      for (var i = 0; i < widths.length; i++)
        Cluster(
          start: i,
          end: i + 1,
          inlineAdvance: widths[i],
          isLigature: false,
          glyphs: const [],
        ),
    ];

/// A text run (TS `textRun` stub). `clusterWidths` become shaped
/// [TextRunBox.clusters]; the TS `link` field is supplied through
/// `PageEmitDeps.linkOf` in Dart (see [linkOfMap]).
TextRunBox peRun({
  required String text,
  required double x,
  required double y,
  required double width,
  required double height,
  required double fontSize,
  String color = '#000000',
  List<double>? clusterWidths,
  int bidiLevel = 0,
  String key = 'run',
  bool underline = false,
  bool lineThrough = false,
  LeaderStyle? tabLeader,
  LayoutBoxMetadata? metadata,
  ComputedStyle? style,
}) =>
    TextRunBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: bidiLevel.isOdd ? Direction.rtl : Direction.ltr,
      computedStyle: style ??
          peStyle(
            fontSize: fontSize,
            color: color,
            underline: underline,
            lineThrough: lineThrough,
          ),
      usedStyle: noBorderUsedStyle,
      text: text,
      offsetLength: text.length,
      clusters:
          clusterWidths == null ? null : clustersFromWidths(clusterWidths),
      bidiLevel: bidiLevel,
      tabLeader: tabLeader,
      metadata: metadata,
    );

/// A block box (TS `{ type: "block", … }` stub).
BlockBox peBlock({
  String key = 'block',
  required double x,
  required double y,
  required double width,
  required double height,
  List<LayoutBox> children = const [],
  ComputedStyle? style,
  UsedStyle? used,
  BlockId? ownerBlockId,
  LayoutBoxMetadata? metadata,
}) =>
    BlockBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? peStyle(),
      usedStyle: used ?? noBorderUsedStyle,
      children: children,
      ownerBlockId: ownerBlockId,
      metadata: metadata,
    );

/// A line box owned by [ownerBlockId] (TS `createLineBox`).
LineBox peLine({
  String key = 'line',
  required double x,
  required double y,
  required double width,
  double height = 16,
  List<LayoutBox> children = const [],
  String? ownerBlockId,
  ComputedStyle? style,
  bool endsWithHyphen = false,
}) =>
    LineBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? peStyle(),
      usedStyle: noBorderUsedStyle,
      children: children,
      baseline: height,
      ownerBlockId: ownerBlockId == null ? null : BlockId(ownerBlockId),
      endsWithHyphen: endsWithHyphen,
    );

/// A marker box (TS `createMarkerBox`).
MarkerBox peMarker({
  required String key,
  required double x,
  required double y,
  required double width,
  double height = 16,
  required String text,
  ComputedStyle? style,
}) =>
    MarkerBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? peStyle(),
      usedStyle: noBorderUsedStyle,
      text: text,
    );

/// An image box (TS: a block box carrying `metadata.image`).
ImageBox peImage(String src, double width, double height, double x, double y,
        {String key = 'img', ComputedStyle? style}) =>
    ImageBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: width,
      blockSize: height,
      x: x,
      y: y,
      width: width,
      height: height,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: style ?? peStyle(),
      usedStyle: noBorderUsedStyle,
      src: src,
    );

/// A 200×100 page (TS `page(children)`), optional named slots.
PageBox pePage(
  List<LayoutBox> children, {
  double width = 200,
  double height = 100,
  BlockBox? headerSlot,
  BlockBox? footerSlot,
  BlockBox? footnoteSlot,
}) =>
    PageBox(
      key: 'page-0',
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
      computedStyle: peStyle(),
      usedStyle: noBorderUsedStyle,
      children: children,
      headerSlot: headerSlot,
      footerSlot: footerSlot,
      footnoteSlot: footnoteSlot,
      pageIndex: 0,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );

/// `PageEmitDeps` with the Standard-14 provider, `/F0` / `/Im0` names.
PageEmitDeps peDeps({
  PdfFontProvider? provider,
  PdfImageProvider? imageProvider,
  Set<String>? structureBlockIds,
  String? Function(TextRunBox box)? linkOf,
  String? Function(LayoutBox box)? internalTargetOf,
}) =>
    PageEmitDeps(
      provider: provider ?? createStandard14FontProvider(),
      fontResourceName: (_) => '/F0',
      imageProvider: imageProvider,
      imageResourceName: (_) => '/Im0',
      structureBlockIds: structureBlockIds,
      linkOf: linkOf,
      internalTargetOf: internalTargetOf,
    );

/// A `linkOf` resolving each run by identity from [links] (the TS
/// `TextRunBox.link` field).
String? Function(TextRunBox box) linkOfMap(Map<TextRunBox, String> links) =>
    (box) => links[box];
