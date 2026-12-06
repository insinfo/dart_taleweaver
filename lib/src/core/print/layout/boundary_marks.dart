/// The tracked ¶ / section-break label boxes of a text block (change
/// tracking).
///
/// Port of `packages/print/src/layout/boundary-marks.ts`, adapted to the
/// Dart layout's coordinate contract: the BFC lays every writing mode out in
/// its horizontal-tb projection (`x`/`width` = inline axis, already
/// RTL-mirrored; vertical modes are physicalized after pagination), and the
/// mark is attached to the block's LAST line as a trailing, line-relative
/// child (as the list marker rides on the first line) so it travels with
/// that line through post-layout fragmentation and is physicalized with it.
library;

import 'dart:math' as math;

import '../../cascade/compose.dart';
import '../../layout/text_shaper.dart';
import '../../render/layout_metadata.dart';
import '../../state/block_position.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../styles/writing_mode.dart';
import '../cursor/cursor_position.dart' show resolvePositionInOwnLines;
import '../cursor/line_bidi.dart' show buildLineBidiView;
import '../cursor/line_flatten.dart';
import 'layout_box.dart';

/// The paragraph-mark glyph.
const String pilcrowGlyph = '¶';

/// The label of a section-end item (Word: "Section Break"); the backend owns
/// the text.
const String sectionBreakMarkLabel = 'Section Break';

/// [lines] (a text block's IFC lines, block-child frame) with the tracked ¶
/// box of [metadata]'s `endMark` appended to the block's last line — the ¶
/// glyph, or (a section kind, a section-end item) Word's section-break label
/// over the line remainder. Returns [lines] unchanged when the block carries
/// no `endMark` or its last line is not the block's boundary line (a
/// fragment without the block's last line gets no ¶).
///
/// The glyph is anchored at the CARET position of `(block, len)` on the
/// block's last line — resolved by the caret geometry itself (bidi, the
/// trailing-space clamp, the empty line) — and advances along the line's
/// base inline direction from there. It takes no line space, never reflows
/// and may HANG past the content edge. A section kind spans from the caret
/// to the line end (at least one ¶ glyph wide); its label is centred in it.
/// Style: the block's last text run (the block style when empty),
/// underlined for insertion kinds, struck for join kinds, in the
/// suggestion's author colour.
List<LayoutBox> withBoundaryMarks(
  List<LayoutBox> lines,
  LayoutBoxMetadata? metadata,
  TextShaper shaper,
) {
  final mark = metadata?.endMark;
  if (mark == null) return lines;
  final ownIdx = <int>[
    for (var i = 0; i < lines.length; i++)
      if (lines[i] is LineBox) i,
  ];
  if (ownIdx.isEmpty) return lines;
  final lastIdx = ownIdx.last;
  final last = lines[lastIdx] as LineBox;
  if (!last.isBlockBoundaryLine || last.ownerBlockId == null) return lines;
  final own = [for (final i in ownIdx) lines[i] as LineBox];
  final box = boundaryMarkBox(mark, last, own, shaper);
  return [
    for (var i = 0; i < lines.length; i++)
      i == lastIdx ? _withTrailingChild(last, box) : lines[i],
  ];
}

/// The tracked ¶ box of [mark] for [line] (the block's last line, one of
/// [lines]), line-relative (TS `endMarkBox`).
MarkerBox boundaryMarkBox(
  BoundaryMarkMetadata mark,
  LineBox line,
  List<LineBox> lines,
  TextShaper shaper,
) {
  final blockId = line.ownerBlockId!;
  final offset = line.inlineOffsetEnd;
  // Block-child frame: a line's own (x, y) is its coordinate here. The
  // caret runs on the horizontal projection the layout is still in.
  final frame = <AbsoluteLineBox>[
    for (final l in lines)
      if (l.ownerBlockId == blockId)
        AbsoluteLineBox(
            line: _horizontal(l), absoluteX: l.x, absoluteY: l.y, pageIndex: 0),
  ];
  final caret = resolvePositionInOwnLines(
      frame, createPosition(blockId, offset),
      shaper: shaper);
  final rtl = line.direction == Direction.rtl;
  final lineSize = line.width;
  // The caret's physical inline coordinate → a logical inline offset along
  // the line; the mark's logical inline-start is the caret, so it advances
  // forward (leftward in RTL).
  final along = rtl ? line.x + lineSize - caret.x : caret.x - line.x;
  final runStyle = _lastRunStyle(line, frame.last);
  final style = composeComputed(
    Style(
      color: mark.color ?? runStyle.color,
      underline: mark.kind.contains('split') || mark.kind.contains('insert'),
      lineThrough: mark.kind.contains('join'),
    ),
    runStyle,
  );
  double measure(String text) =>
      shaper.shape(text, style, style.direction).unbreakableRunInlineSize;
  final glyph = measure(pilcrowGlyph);
  final section = mark.kind.startsWith('section');
  final inlineSize = section ? math.max(glyph, lineSize - along) : glyph;
  final placement = BoundaryMarkPlacement(
    blockId: blockId,
    offset: offset,
    mark: mark,
    labelInlineSize: section ? measure(sectionBreakMarkLabel) : null,
  );
  // Line-relative physical (horizontal projection) inline-start.
  final x = rtl ? lineSize - along - inlineSize : along;
  return MarkerBox(
    key: '${blockId.value}-end-mark',
    inlineOffset: x,
    blockOffset: 0,
    inlineSize: inlineSize,
    blockSize: line.blockSize,
    x: x,
    y: 0,
    width: inlineSize,
    height: line.height,
    writingMode: line.writingMode,
    direction: line.direction,
    computedStyle: style,
    usedStyle: line.usedStyle,
    text: section ? sectionBreakMarkLabel : pilcrowGlyph,
    ownerBlockId: blockId,
    isBoundaryMark: true,
    isSectionBreak: section,
    boundaryMark: placement,
  );
}

/// The style of [line]'s logically last text run; the line's (block) style
/// when it has none (TS `lastRunStyle`).
ComputedStyle _lastRunStyle(LineBox line, AbsoluteLineBox at) {
  final view = buildLineBidiView(at);
  for (var i = view.logicalLeaves.length - 1; i >= 0; i--) {
    final leaf = view.logicalLeaves[i].leaf;
    final cs = leaf.box.computedStyle;
    if (leaf.kind == LineLeafKind.textRun && cs is ComputedStyle) return cs;
  }
  final cs = line.computedStyle;
  return cs is ComputedStyle ? cs : composeComputed(const Style(), null);
}

/// [line] re-labelled `horizontal-tb`: the BFC frame is the horizontal
/// projection of every writing mode, so the caret geometry must run on the
/// `x` inline axis.
LineBox _horizontal(LineBox line) =>
    line.writingMode == WritingMode.horizontalTb
        ? line
        : LineBox(
            key: line.key,
            inlineOffset: line.inlineOffset,
            blockOffset: line.blockOffset,
            inlineSize: line.width,
            blockSize: line.height,
            x: line.x,
            y: line.y,
            width: line.width,
            height: line.height,
            writingMode: WritingMode.horizontalTb,
            direction: line.direction,
            computedStyle: line.computedStyle,
            usedStyle: line.usedStyle,
            children: line.children,
            baseline: line.baseline,
            ownerBlockId: line.ownerBlockId,
            offsetStart: line.offsetStart,
            endsWithHyphen: line.endsWithHyphen,
            isBlockBoundaryLine: line.isBlockBoundaryLine);

/// [line] with [last] appended to its children.
LineBox _withTrailingChild(LineBox line, LayoutBox last) => LineBox(
    key: line.key,
    inlineOffset: line.inlineOffset,
    blockOffset: line.blockOffset,
    inlineSize: line.inlineSize,
    blockSize: line.blockSize,
    x: line.x,
    y: line.y,
    width: line.width,
    height: line.height,
    writingMode: line.writingMode,
    direction: line.direction,
    computedStyle: line.computedStyle,
    usedStyle: line.usedStyle,
    relativeOffset: line.relativeOffset,
    absoluteChildren: line.absoluteChildren,
    children: [...line.children, last],
    baseline: line.baseline,
    ownerBlockId: line.ownerBlockId,
    offsetStart: line.offsetStart,
    endsWithHyphen: line.endsWithHyphen,
    isBlockBoundaryLine: line.isBlockBoundaryLine);
