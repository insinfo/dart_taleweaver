/// Word page features layered onto the section page plan: endnote flow
/// boxes, line numbers, watermark and page color.
///
/// Everything here produces ordinary [LayoutBox]es (block boxes with a
/// computed style, marker boxes) so the canvas painter, the PDF emitter and
/// the cursor geometry consume them without special cases. Decoration boxes
/// carry no `ownerBlockId`, so hit-testing and block → page indexes ignore
/// them.
library;

import 'dart:math' as math;

import '../../cascade/compose.dart';
import '../../footnotes/endnotes.dart';
import '../../state/section_layout.dart';
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/position.dart';
import '../../styles/property_meta.dart';
import '../../styles/style.dart';
import '../../styles/writing_mode.dart';
import '../../render/layout_metadata.dart';
import 'layout_box.dart';
import 'pagination.dart'
    show FootnoteBodySource, footnoteBodyIndent, footnoteMarkerGap;
import 'resolve_page_fields.dart';

/// Key prefix of every generated page decoration box.
const String pageDecorationKeyPrefix = 'tw-page-decoration';

/// Whether [state] needs the section-aware page plan (the virtual layout
/// tree) instead of the single-geometry layout driver: explicit sections,
/// header/footer variants, page numbering, line numbering, watermark, page
/// color or endnotes.
bool usesSectionLayout(State state) {
  final root = getBlock(state, state.rootId);
  if (root == null) return false;
  final attrs = root.attrs;
  if (attrs['titlePage'] == true ||
      attrs['evenAndOddHeaders'] == true ||
      attrs['pageNumberStart'] != null ||
      (attrs['pageNumberFormat'] != null &&
          attrs['pageNumberFormat'] != 'decimal') ||
      attrs['lineNumbering'] is Map ||
      attrs['watermarkText'] is String ||
      attrs['pageColor'] is String ||
      attrs['headerDistance'] is num ||
      attrs['footerDistance'] is num ||
      attrs['columnCount'] is num && (attrs['columnCount'] as num) > 1) {
    return true;
  }
  var id = root.firstChildId;
  var guard = 0;
  while (id != null && guard++ < 1 << 20) {
    final child = getBlock(state, id);
    if (child == null) break;
    if (child.type == 'section') return true;
    id = child.nextSiblingId;
  }
  return collectEndnoteAnchors(state).isNotEmpty;
}

ComputedStyle _style(Style specified, [ComputedStyle? parent]) =>
    composeComputed(specified, parent ?? initialComputedStyle);

/// The endnote area appended after the last flow box of a section: a short
/// separator rule then every endnote body (laid out at [inlineSize] minus
/// the marker gutter) with its hanging number. Boxes are stacked from
/// [startY] in section-flow coordinates; each entry is one unbreakable flow
/// unit.
List<LayoutBox> buildEndnoteFlowBoxes({
  required List<EndnoteEntry> entries,
  required FootnoteBodySource bodies,
  required double inlineSize,
  required double startY,
  required FieldTextMeasurer measure,
  required ComputedStyle fallbackStyle,
  required String keyPrefix,
  WritingMode writingMode = WritingMode.horizontalTb,
  Direction direction = Direction.ltr,
}) {
  if (entries.isEmpty) return const [];
  final out = <LayoutBox>[];
  var y = startY;
  const separatorSpace = 12.0;
  final separatorWidth = math.min(144.0, inlineSize / 3);
  out.add(BlockBox(
    key: '$keyPrefix-endnote-separator',
    inlineOffset: 0,
    blockOffset: y,
    inlineSize: separatorWidth,
    blockSize: separatorSpace,
    x: 0,
    y: y,
    width: separatorWidth,
    height: separatorSpace,
    writingMode: writingMode,
    direction: direction,
    computedStyle: fallbackStyle,
    children: [
      BlockBox(
        key: '$keyPrefix-endnote-separator-rule',
        inlineOffset: 0,
        blockOffset: separatorSpace / 2,
        inlineSize: separatorWidth,
        blockSize: 0.75,
        x: 0,
        y: separatorSpace / 2,
        width: separatorWidth,
        height: 0.75,
        writingMode: writingMode,
        direction: direction,
        computedStyle: _style(const Style(backgroundColor: '#000000')),
      ),
    ],
  ));
  y += separatorSpace;
  final bodyWidth = math.max(0.0, inlineSize - footnoteBodyIndent);
  for (final entry in entries) {
    final laid = bodies.layout(entry.contentBlockId, bodyWidth);
    if (laid == null) continue;
    final style = bodies.styleOf(entry.contentBlockId) ?? fallbackStyle;
    final body = translateLayoutBox(
        laid,
        (direction == Direction.rtl ? 0.0 : footnoteBodyIndent) - laid.x,
        -laid.y);
    final text = entry.number;
    final markerWidth = measure(text, style);
    final firstLine = _firstLineOf(body);
    final markerX = direction == Direction.rtl
        ? inlineSize - footnoteBodyIndent + footnoteMarkerGap
        : footnoteBodyIndent - markerWidth - footnoteMarkerGap;
    final markerY = firstLine?.y ?? 0.0;
    final markerH = firstLine?.size ?? 16.0;
    final marker = MarkerBox(
      key: '${entry.contentBlockId.value}-endnote-marker',
      inlineOffset: markerX,
      blockOffset: markerY,
      inlineSize: markerWidth,
      blockSize: markerH,
      x: markerX,
      y: markerY,
      width: markerWidth,
      height: markerH,
      writingMode: writingMode,
      direction: direction,
      computedStyle: style,
      text: text,
    );
    final height = body.blockSize;
    final inner = BlockBox(
      key: '${entry.contentBlockId.value}-endnote-entry',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: inlineSize,
      blockSize: height,
      x: 0,
      y: 0,
      width: inlineSize,
      height: height,
      writingMode: writingMode,
      direction: direction,
      computedStyle: fallbackStyle,
      children: [body, marker],
    );
    // One wrapper child: pagination keeps the whole entry together.
    out.add(BlockBox(
      key: '${entry.contentBlockId.value}-endnote',
      inlineOffset: 0,
      blockOffset: y,
      inlineSize: inlineSize,
      blockSize: height,
      x: 0,
      y: y,
      width: inlineSize,
      height: height,
      writingMode: writingMode,
      direction: direction,
      computedStyle: fallbackStyle,
      children: [inner],
      metadata: const LayoutBoxMetadata(blockType: 'endnote'),
    ));
    y += height;
  }
  return out;
}

({double y, double size})? _firstLineOf(LayoutBox box) {
  var offset = 0.0;
  LayoutBox? cur = box;
  while (cur != null) {
    offset += cur.y;
    if (cur is LineBox) return (y: offset, size: cur.blockSize);
    final kids = cur is BlockBox ? cur.children : const <LayoutBox>[];
    cur = kids.isEmpty ? null : kids.first;
  }
  return null;
}

/// A numbered body line found on a page: page-relative position and the
/// style its number is drawn in.
class NumberedLine {
  final double x;
  final double y;
  final double height;
  final ComputedStyle? style;
  const NumberedLine(this.x, this.y, this.height, this.style);
}

/// The body lines of a page in reading order (columns left to right):
/// every [LineBox] of the flow outside tables, endnotes and decorations.
List<NumberedLine> collectNumberedLines(List<LayoutBox> children) {
  final out = <NumberedLine>[];
  void visit(LayoutBox box, double ox, double oy) {
    final x = ox + box.x;
    final y = oy + box.y;
    if (box.key.startsWith(pageDecorationKeyPrefix)) return;
    if (box is TableBox || box is ImageBox) return;
    if (box is BlockBox && box.metadata?.blockType == 'endnote') return;
    if (box is LineBox) {
      final style = box.computedStyle;
      out.add(NumberedLine(
          x, y, box.blockSize, style is ComputedStyle ? style : null));
      return;
    }
    if (box is MultiColumnBox) {
      for (final column in box.columns) {
        visit(column, x, y);
      }
      return;
    }
    if (box is BlockBox) {
      for (final child in box.children) {
        visit(child, x, y);
      }
    }
  }

  for (final child in children) {
    visit(child, 0, 0);
  }
  return out;
}

/// Line-number marker boxes for [lines] numbered from [firstNumber] under
/// [config]: only multiples of `countBy` are printed, right-aligned
/// `distance` points before the line's inline start.
List<LayoutBox> lineNumberBoxes({
  required List<NumberedLine> lines,
  required int firstNumber,
  required LineNumbering config,
  required FieldTextMeasurer measure,
  required ComputedStyle fallbackStyle,
  required int pageIndex,
}) {
  final out = <LayoutBox>[];
  var n = firstNumber;
  for (final line in lines) {
    if (n % config.countBy == 0) {
      final style = line.style ?? fallbackStyle;
      final numberStyle = _style(
          Style(
            fontSize: PxLength(_fontSizePx(style) * 0.9),
            color: '#555555',
            fontFamily: style.fontFamily,
          ),
          initialComputedStyle);
      final text = '$n';
      final width = measure(text, numberStyle);
      final x = line.x - config.distance - width;
      out.add(MarkerBox(
        key: '$pageDecorationKeyPrefix-line-$pageIndex-$n',
        inlineOffset: x,
        blockOffset: line.y,
        inlineSize: width,
        blockSize: line.height,
        x: x,
        y: line.y,
        width: width,
        height: line.height,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        computedStyle: numberStyle,
        text: text,
      ));
    }
    n++;
  }
  return out;
}

double _fontSizePx(ComputedStyle style) {
  final size = style.fontSize;
  if (size is num) return size.toDouble();
  if (size is PxLength) return size.value;
  if (size is ComputedPxLength) return size.value;
  return 16;
}

/// Background (page color) and diagonal text watermark of a page, painted
/// below the body content.
List<LayoutBox> pageBackgroundBoxes({
  required DocumentPageOptions options,
  required double pageWidth,
  required double pageHeight,
  required int pageIndex,
  required FieldTextMeasurer measure,
}) {
  final out = <LayoutBox>[];
  final color = options.pageColor;
  if (color != null) {
    out.add(BlockBox(
      key: '$pageDecorationKeyPrefix-color-$pageIndex',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: pageWidth,
      blockSize: pageHeight,
      x: 0,
      y: 0,
      width: pageWidth,
      height: pageHeight,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: _style(Style(backgroundColor: color)),
    ));
  }
  final text = options.watermarkText;
  if (text != null) {
    final diagonal = math.sqrt(pageWidth * pageWidth + pageHeight * pageHeight);
    var size = 72.0;
    ComputedStyle textStyle(double px) => _style(Style(
          fontSize: PxLength(px),
          color: options.watermarkColor,
          fontWeight: FontWeight.bold,
        ));
    var width = measure(text, textStyle(size));
    final target = diagonal * 0.7;
    if (width > 0) {
      size = (size * target / width).clamp(18.0, 160.0);
      width = measure(text, textStyle(size));
    }
    final style = textStyle(size);
    final height = size * 1.2;
    final x = (pageWidth - width) / 2;
    final y = (pageHeight - height) / 2;
    final angle = -math.atan2(pageHeight, pageWidth);
    out.add(BlockBox(
      key: '$pageDecorationKeyPrefix-watermark-$pageIndex',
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
      computedStyle: _style(Style(
        transform: [TransformFn.rotate(angle)],
        opacity: 0.5,
      )),
      children: [
        MarkerBox(
          key: '$pageDecorationKeyPrefix-watermark-text-$pageIndex',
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
          computedStyle: style,
          text: text,
        ),
      ],
    ));
  }
  return out;
}

/// Bottom of the laid-out content of a page (page-relative), or `null`.
double? usedContentBottom(List<LayoutBox> children) {
  double? bottom;
  for (final child in children) {
    if (child.key.startsWith(pageDecorationKeyPrefix)) continue;
    final b = child.y + child.blockSize;
    if (bottom == null || b > bottom) bottom = b;
  }
  return bottom;
}
