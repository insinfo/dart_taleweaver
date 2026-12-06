/// Shared fixtures for the emit-pdf / tagged-pdf / pdf-emitter test ports
/// (TS `packages/pdf/src/{emit-pdf,tagged-pdf,pdf-emitter}.test.ts`).
library;

import 'dart:convert';

import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';

/// TS `nth`: index into [list], throwing a descriptive error when absent.
T nth<T>(List<T> list, int i, [String what = 'element']) {
  if (i < 0 || i >= list.length) {
    throw StateError('expected $what at index $i');
  }
  return list[i];
}

/// A full [ComputedStyle] with the given text-relevant fields; every other
/// property takes its initial value.
ComputedStyle makeComputedStyle({
  String fontFamily = 'sans',
  double fontSize = 12,
  FontWeight fontWeight = FontWeight.normal,
  FontStyle fontStyle = FontStyle.normal,
  String color = '#000000',
  String backgroundColor = 'transparent',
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
      underline: false,
      lineThrough: false,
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

/// Concatenated latin1 text of EVERY page's content stream, decompressed
/// (TS `allContentText`).
String allContentText(ParsedPdf pdf) {
  final parts = <String>[];
  for (final body in pdf.pageBodies()) {
    parts.add(pageContent(pdf, body));
  }
  return parts.join('\n');
}

/// The decompressed content stream of one page body (TS `pageContent`).
String pageContent(ParsedPdf pdf, String pageBody) {
  final m = RegExp(r'/Contents\s+(\d+)\s+0\s+R').firstMatch(pageBody);
  if (m == null) throw StateError('page body missing /Contents ref');
  final stream = pdf.streamObject(int.parse(m.group(1)!));
  if (stream == null) throw StateError('page content stream not found');
  return latin1.decode(stream.payload);
}

/// The catalog (`/Root`) dict body.
String catalogBody(ParsedPdf pdf) {
  final rootId = pdf.rootId();
  if (rootId == null) throw StateError('no /Root');
  return pdf.object(rootId) ?? '';
}

/// Object ids of the `/Pages /Kids` array, in page-index order.
List<int> pageKidIds(ParsedPdf pdf) {
  final cat = catalogBody(pdf);
  final pagesRef = RegExp(r'/Pages (\d+) 0 R').firstMatch(cat);
  if (pagesRef == null) throw StateError('catalog missing /Pages');
  final pagesBody = pdf.object(int.parse(pagesRef.group(1)!)) ?? '';
  final kids = RegExp(r'/Kids\s+\[([^\]]*)\]').firstMatch(pagesBody);
  if (kids == null) throw StateError('pages dict missing /Kids');
  return RegExp(r'(\d+)\s+0\s+R')
      .allMatches(kids.group(1)!)
      .map((m) => int.parse(m.group(1)!))
      .toList();
}

/// Object id of the `/Page` dict at [pageIndex] (TS `pageObjIdAt`).
int pageObjIdAt(ParsedPdf pdf, int pageIndex) =>
    nth(pageKidIds(pdf), pageIndex, 'page obj id');

/// All `N 0 R` ids inside the first `/Annots [...]` of [pageBody].
List<int>? annotIdsOf(String pageBody) {
  final am = RegExp(r'/Annots \[([^\]]*)\]').firstMatch(pageBody);
  if (am == null) return null;
  return RegExp(r'(\d+) 0 R')
      .allMatches(am.group(1)!)
      .map((m) => int.parse(m.group(1)!))
      .toList();
}

/// A synthetic text-run (TS `run`): `width = text.length * 8`, `height = 16`,
/// font-size 12, family `sans`.
TextRunBox textRun(
  String text,
  double x,
  double y, {
  int fontWeight = 400,
  String? key,
  LayoutBoxMetadata? metadata,
}) =>
    TextRunBox(
      key: key ?? 'run:$text@$x,$y',
      inlineOffset: x,
      blockOffset: y,
      inlineSize: text.length * 8,
      blockSize: 16,
      x: x,
      y: y,
      width: text.length * 8.0,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: makeComputedStyle(
        fontWeight: fontWeight == 400
            ? FontWeight.normal
            : FontWeight.number(fontWeight),
      ),
      text: text,
      offsetLength: text.length,
      metadata: metadata,
    );

/// A [PageBox] of `width × height` px carrying [children].
PageBox pageOf(
  List<LayoutBox> children, {
  double width = 200,
  double height = 100,
  BlockBox? footnoteSlot,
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
      headerSlot: null,
      footerSlot: null,
      footnoteSlot: footnoteSlot,
      pageIndex: pageIndex,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );
