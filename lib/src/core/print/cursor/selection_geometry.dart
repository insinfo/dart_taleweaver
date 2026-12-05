/// Visual highlight rectangles for a selection span (page-relative).
///
/// Port of `packages/print/src/cursor/selection-geometry.ts`, built on the
/// flat line index ([getLineIndex]), the per-line bidi view
/// ([selectionRectsForLineRange], [inlineCoordForOffset]) and the cursor
/// page plan ([CursorPagePlan]).
///
/// Coordinates follow the TS contract: page-relative (the page's document
/// strip offset is not added) with the page named by
/// [PageSelectionRect.pageIndex]. The legacy [selectionRectsAcrossPages] in
/// `hit_test.dart` keeps its document-strip coordinates for the painter.
///
/// Not ported (no Dart layout counterpart): the tracked ¶ / section-label
/// end-mark widening of the paragraph extension (TS `endMarkInterval`), the
/// `LineBox.endsAtFloat` clamp, the ancestor-clip of the extension and the
/// transform inverse. The block-boundary flag (TS
/// `LineBox.isBlockBoundaryLine`) is derived from state: a block's last own
/// line in the index whose end reaches the block's inline length.
library;

import '../../cursor/selection.dart';
import '../../layout/text_shaper.dart';
import '../../state/block_compare.dart'
    show comparePositions, selectionContextOf, spanEnd, spanStart;
import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/block_traversal.dart' show ancestorChain;
import '../../state/inline_content.dart';
import '../../state/span_iteration.dart' show clipSpanToText, isObjectBlock;
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import 'cursor_position.dart';
import 'line_bidi.dart';
import 'line_flatten.dart';

/// Visual highlight rectangle (TS `SelectionRect`), page-relative.
class PageSelectionRect {
  final double x;
  final double y;
  final double width;
  final double height;
  final int pageIndex;

  const PageSelectionRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.pageIndex,
  });

  @override
  bool operator ==(Object other) =>
      other is PageSelectionRect &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height &&
      other.pageIndex == pageIndex;

  @override
  int get hashCode => Object.hash(x, y, width, height, pageIndex);

  @override
  String toString() =>
      'PageSelectionRect(x: $x, y: $y, w: $width, h: $height, page: $pageIndex)';
}

const double _indicatorEpsilon = 1e-6;

bool _affinitiesDiffer(CaretAffinity? a, CaretAffinity? b) =>
    a != null && b != null && a != b;

/// Highlight rects for [span] over a positioned layout — a [LayoutBox] or a
/// `List<PageBox>` (TS `computeSelectionRects`). A paged layout
/// ([VirtualLayoutTree] / [CursorPageSource]) is routed to
/// [computeSelectionRectsAcrossPages]. Collapsed spans return `[]` unless
/// both affinities are given and differ (the bidi dual-caret case).
///
/// Object blocks (image, rule, table) are covered whole: the text part is
/// clipped off object endpoints and every covered object adds its box.
List<PageSelectionRect> computeSelectionRects(
  State state,
  Span span,
  Object layout, {
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
}) {
  if (cursorPageSourceOf(layout) != null) {
    return computeSelectionRectsAcrossPages(state, span, layout,
        shaper: shaper,
        anchorAffinity: anchorAffinity,
        focusAffinity: focusAffinity);
  }
  if (positionsEqual(span.anchor, span.focus) &&
      !_affinitiesDiffer(anchorAffinity, focusAffinity)) {
    return [];
  }
  final part = _textPartOf(state, span, anchorAffinity, focusAffinity);
  final objects = _coveredObjectRects(state, part.start, part.end, layout);
  final rects = _textSelectionRects(state, part.span, layout, shaper,
      part.anchorAffinity, part.focusAffinity, objects.skip);
  rects.addAll(objects.rects);
  return rects;
}

LineIndex _indexOf(Object layout) => switch (layout) {
      List<PageBox>() => getPagesLineIndex(layout),
      LayoutBox() => getLineIndex(layout),
      _ => throw ArgumentError.value(layout, 'layout', 'unsupported layout'),
    };

List<PageSelectionRect> _textSelectionRects(
  State state,
  Span span,
  Object layout,
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
  bool Function(BlockId)? skip,
) {
  if (positionsEqual(span.anchor, span.focus) &&
      !_affinitiesDiffer(anchorAffinity, focusAffinity)) {
    return [];
  }
  final start = spanStart(state, span);
  final end = spanEnd(state, span);
  final anchorIsStart = comparePositions(state, span.anchor, span.focus) <= 0;
  final startAffinity = anchorIsStart ? anchorAffinity : focusAffinity;
  final endAffinity = anchorIsStart ? focusAffinity : anchorAffinity;

  final startPos = resolvePixelPosition(state, start, layout, shaper: shaper);
  final endPos = resolvePixelPosition(state, end, layout, shaper: shaper);
  if (startPos == null || endPos == null) return [];

  final index = _indexOf(layout);
  final filter =
      makeContextFilter(state, selectionContextOf(state, start.blockId));
  final allLines = filter(index.all);
  if (allLines.isEmpty) return [];
  final startIdx = findLineForPosition(allLines, start);
  final endIdx = findLineForPosition(allLines, end);
  if (startIdx < 0 || endIdx < 0) return [];

  final rects = <PageSelectionRect>[];
  for (var i = startIdx; i <= endIdx; i++) {
    final al = allLines[i];
    if (skip != null && skip(al.ownerBlockId)) continue;
    rects.addAll(_emitLineRect(
      al,
      _isBlockBoundaryLine(state, index, al),
      i == startIdx,
      i == endIdx,
      start.offset,
      end.offset,
      shaper,
      startAffinity,
      endAffinity,
    ));
  }
  return rects;
}

/// TS `LineBox.isBlockBoundaryLine`: the block's LAST own line in [index]
/// and its end reaches the block's inline length.
bool _isBlockBoundaryLine(State state, LineIndex index, AbsoluteLineBox al) {
  final own = index.linesOf(al.ownerBlockId);
  if (own.isEmpty || !identical(own.last.line, al.line)) return false;
  final content = resolveBlock(state, al.ownerBlockId)?.block.inlineContent;
  if (content == null) return true;
  return al.inlineOffsetEnd >= inlineContentLength(content);
}

/// Per-page rects given the span's resolved start/end pixel positions (TS
/// `computeSelectionRectsForPage`).
List<PageSelectionRect> computeSelectionRectsForPage(
  State state,
  Span span,
  PageBox pageBox,
  int pageIndex,
  PixelPosition startPos,
  PixelPosition endPos, {
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
}) =>
    computeSelectionRectsForPageRange(
        state, span, pageBox, pageIndex, startPos.pageIndex, endPos.pageIndex,
        shaper: shaper,
        anchorAffinity: anchorAffinity,
        focusAffinity: focusAffinity);

/// Rects for [span] over a paged layout ([VirtualLayoutTree] /
/// [CursorPageSource] / `List<PageBox>`), materializing only the spanned
/// pages (TS `computeSelectionRectsAcrossPages`).
List<PageSelectionRect> computeSelectionRectsAcrossPages(
  State state,
  Span span,
  Object tree, {
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
}) {
  final source = cursorPageSourceOf(tree) ??
      (tree is List<PageBox> ? PageListSource(tree) : null);
  if (source == null) {
    throw ArgumentError.value(tree, 'tree', 'expected a paged layout');
  }
  final start = spanStart(state, span);
  final end = spanEnd(state, span);
  final startPos = resolvePixelPosition(state, start, source, shaper: shaper);
  final endPos = resolvePixelPosition(state, end, source, shaper: shaper);
  if (startPos == null || endPos == null) return [];
  final startPage = _isTextPosition(state, start)
      ? startPos.pageIndex
      : _objectPages(state, source, start.blockId, startPos.pageIndex).first;
  final endPage = _isTextPosition(state, end)
      ? endPos.pageIndex
      : _objectPages(state, source, end.blockId, endPos.pageIndex).last;
  final rects = <PageSelectionRect>[];
  for (var p = startPage; p <= endPage; p++) {
    rects.addAll(computeSelectionRectsForPageRange(
        state, span, source.getPage(p), p, startPage, endPage,
        shaper: shaper,
        anchorAffinity: anchorAffinity,
        focusAffinity: focusAffinity));
  }
  return rects;
}

({int first, int last}) _objectPages(
    State state, CursorPageSource source, BlockId id, int page) {
  bool on(int p) =>
      _objectBoxes(source.getPage(p), state).any((b) => b.blockId == id);
  var first = page;
  var last = page;
  while (first > 0 && on(first - 1)) {
    first--;
  }
  while (last + 1 < source.pageCount && on(last + 1)) {
    last++;
  }
  return (first: first, last: last);
}

/// [computeSelectionRectsForPage] given only the page indices the span's
/// start / end land on (TS `computeSelectionRectsForPageRange`).
List<PageSelectionRect> computeSelectionRectsForPageRange(
  State state,
  Span span,
  PageBox pageBox,
  int pageIndex,
  int startPage,
  int endPage, {
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
}) {
  if (positionsEqual(span.anchor, span.focus) &&
      !_affinitiesDiffer(anchorAffinity, focusAffinity)) {
    return [];
  }
  if (pageIndex < startPage || pageIndex > endPage) return [];
  final part = _textPartOf(state, span, anchorAffinity, focusAffinity);
  final objects = _coveredObjectRects(state, part.start, part.end, pageBox);
  final rects = _textSelectionRectsForPage(
    state,
    part.span,
    pageBox,
    pageIndex,
    part.startMoved ? null : startPage,
    part.endMoved ? null : endPage,
    shaper,
    part.anchorAffinity,
    part.focusAffinity,
    objects.skip,
  );
  rects.addAll(objects.rects);
  return rects;
}

List<PageSelectionRect> _textSelectionRectsForPage(
  State state,
  Span span,
  PageBox pageBox,
  int pageIndex,
  int? startPage,
  int? endPage,
  TextShaper? shaper,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
  bool Function(BlockId)? skip,
) {
  if (positionsEqual(span.anchor, span.focus) &&
      !_affinitiesDiffer(anchorAffinity, focusAffinity)) {
    return [];
  }
  final start = spanStart(state, span);
  final end = spanEnd(state, span);
  final anchorIsStart = comparePositions(state, span.anchor, span.focus) <= 0;
  final startAffinity = anchorIsStart ? anchorAffinity : focusAffinity;
  final endAffinity = anchorIsStart ? focusAffinity : anchorAffinity;

  final index = getLineIndex(pageBox);
  final filter =
      makeContextFilter(state, selectionContextOf(state, start.blockId));
  final pageLines = filter(index.all);
  if (pageLines.isEmpty) return [];

  final startHere = startPage == null
      ? _lineHolding(pageLines, start) >= 0
      : pageIndex == startPage;
  final endHere = endPage == null
      ? _lineHolding(pageLines, end) >= 0
      : pageIndex == endPage;
  final lo = startHere
      ? findLineForPosition(pageLines, start)
      : (startPage == null && !_linesFrom(state, pageLines, start) ? -1 : 0);
  final hi = endHere
      ? findLineForPosition(pageLines, end)
      : (endPage == null && !_linesUpTo(state, pageLines, end)
          ? -1
          : pageLines.length - 1);
  if (lo < 0 || hi < 0) return [];

  final rects = <PageSelectionRect>[];
  for (var i = lo; i <= hi; i++) {
    final pl = pageLines[i];
    if (skip != null && skip(pl.ownerBlockId)) continue;
    rects.addAll(_emitLineRect(
      pl,
      _isBlockBoundaryLine(state, index, pl),
      startHere && i == lo,
      endHere && i == hi,
      start.offset,
      end.offset,
      shaper,
      startAffinity,
      endAffinity,
    ));
  }
  return rects;
}

int _lineHolding(List<AbsoluteLineBox> lines, Position pos) =>
    lines.indexWhere((l) =>
        l.ownerBlockId == pos.blockId &&
        l.inlineOffsetStart <= pos.offset &&
        pos.offset <= l.inlineOffsetEnd);

bool _linesFrom(State state, List<AbsoluteLineBox> lines, Position start) =>
    lines.isNotEmpty &&
    comparePositions(
            state,
            Position(
                blockId: lines.first.ownerBlockId,
                offset: lines.first.inlineOffsetStart),
            start) >=
        0;

bool _linesUpTo(State state, List<AbsoluteLineBox> lines, Position end) =>
    lines.isNotEmpty &&
    comparePositions(
            state,
            Position(
                blockId: lines.last.ownerBlockId,
                offset: lines.last.inlineOffsetEnd),
            end) <=
        0;

class _TextPart {
  final Span span;
  final CaretAffinity? anchorAffinity;
  final CaretAffinity? focusAffinity;
  final Position start;
  final Position end;
  final bool startMoved;
  final bool endMoved;

  const _TextPart(this.span, this.anchorAffinity, this.focusAffinity,
      this.start, this.end, this.startMoved, this.endMoved);
}

_TextPart _textPartOf(
  State state,
  Span span,
  CaretAffinity? anchorAffinity,
  CaretAffinity? focusAffinity,
) {
  final anchorIsStart = comparePositions(state, span.anchor, span.focus) <= 0;
  final start = anchorIsStart ? span.anchor : span.focus;
  final end = anchorIsStart ? span.focus : span.anchor;
  if (_isTextPosition(state, start) && _isTextPosition(state, end)) {
    return _TextPart(
        span, anchorAffinity, focusAffinity, start, end, false, false);
  }
  final clipped = clipSpanToText(state, span);
  final startAffinity = anchorIsStart ? anchorAffinity : focusAffinity;
  final endAffinity = anchorIsStart ? focusAffinity : anchorAffinity;
  final startMoved = !positionsEqual(clipped.anchor, start);
  final endMoved = !positionsEqual(clipped.focus, end);
  return _TextPart(clipped, startMoved ? null : startAffinity,
      endMoved ? null : endAffinity, start, end, startMoved, endMoved);
}

bool _isTextPosition(State state, Position pos) =>
    resolveBlock(state, pos.blockId)?.block.inlineContent != null;

/// One object-block box fragment on a page (TS `getObjectBoxes` entry).
class _ObjectBox {
  final BlockId blockId;
  final double x;
  final double y;
  final double width;
  final double height;
  final int pageIndex;

  const _ObjectBox(
      this.blockId, this.x, this.y, this.width, this.height, this.pageIndex);
}

final RegExp _fragmentSuffix = RegExp(r'(-fragment-\d+)+$');

/// Object-block box fragments (TS `getObjectBoxes`) on a page / page list,
/// page-relative, outermost only (an image inside a covered table cell is
/// still listed; the covered-table filter drops it). Paginated fragment keys
/// (`<id>-fragment-N`) resolve to their block.
List<_ObjectBox> _objectBoxes(Object tree, State state) {
  final pages = switch (tree) {
    PageBox() => [tree],
    List<PageBox>() => tree,
    _ => const <PageBox>[],
  };
  return [for (final page in pages) ..._pageObjectBoxes(page, state)];
}

List<_ObjectBox> _pageObjectBoxes(PageBox page, State state) {
  final out = <_ObjectBox>[];
  void walk(LayoutBox box, double px, double py) {
    if (box is TextRunBox || box is MarkerBox || box is LineBox) return;
    final x = px + box.x;
    final y = py + box.y;
    if (box is BlockBox || box is TableBox || box is ImageBox) {
      final owner = box is BlockBox ? box.ownerBlockId : null;
      final id = owner ?? BlockId(box.key.replaceFirst(_fragmentSuffix, ''));
      final block = resolveBlock(state, id)?.block;
      if (block != null && isObjectBlock(block)) {
        out.add(
            _ObjectBox(block.id, x, y, box.width, box.height, page.pageIndex));
        if (block.type != 'table') return;
      }
    }
    for (final child in cursorChildrenOf(box)) {
      walk(child, x, y);
    }
  }

  for (final root in [
    page.headerSlot,
    ...page.children,
    page.footerSlot,
    page.footnoteSlot,
  ]) {
    if (root != null) walk(root, 0, 0);
  }
  return out;
}

class _CoveredObjects {
  final List<PageSelectionRect> rects;
  final bool Function(BlockId)? skip;
  const _CoveredObjects(this.rects, this.skip);
}

_CoveredObjects _coveredObjectRects(
  State state,
  Position start,
  Position end,
  Object tree,
) {
  final rects = <PageSelectionRect>[];
  if (start.blockId == end.blockId) return _CoveredObjects(rects, null);
  final boxes = _objectBoxes(tree, state);
  if (boxes.isEmpty) return _CoveredObjects(rects, null);
  final context = selectionContextOf(state, start.blockId);
  final inStart = _ancestorIds(state, start.blockId);
  final inEnd = _ancestorIds(state, end.blockId);
  final covered = <BlockId, bool>{};
  bool isCovered(BlockId id) => covered.putIfAbsent(id, () {
        final pos = Position(blockId: id, offset: 0);
        return selectionContextOf(state, id) == context &&
            comparePositions(state, start, pos) <= 0 &&
            comparePositions(state, pos, end) <= 0 &&
            (id == start.blockId || !inStart.contains(id)) &&
            (id == end.blockId || !inEnd.contains(id));
      });
  final coveredTables = <BlockId>{};
  for (final b in boxes) {
    if (isCovered(b.blockId) &&
        resolveBlock(state, b.blockId)?.block.type == 'table') {
      coveredTables.add(b.blockId);
    }
  }
  bool insideCoveredTable(BlockId id) {
    if (coveredTables.isEmpty) return false;
    final chain = _ancestorIds(state, id);
    for (var i = 1; i < chain.length; i++) {
      if (coveredTables.contains(chain[i])) return true;
    }
    return false;
  }

  for (final b in boxes) {
    if (!isCovered(b.blockId) || insideCoveredTable(b.blockId)) continue;
    rects.add(PageSelectionRect(
        x: b.x,
        y: b.y,
        width: b.width,
        height: b.height,
        pageIndex: b.pageIndex));
  }
  return _CoveredObjects(
      rects, coveredTables.isNotEmpty ? insideCoveredTable : null);
}

List<BlockId> _ancestorIds(State state, BlockId id) {
  final block = resolveBlock(state, id)?.block;
  if (block == null) return const [];
  return [for (final b in ancestorChain(state, block)) b.id];
}

PageSelectionRect _physicalRectFromAxes(AxisMap am, double inlineLo,
    double inlineHi, double blockLo, double blockSize, int pageIndex) {
  final extent = inlineHi - inlineLo;
  if (am.inline == 'x') {
    return PageSelectionRect(
        x: inlineLo,
        y: blockLo,
        width: extent,
        height: blockSize,
        pageIndex: pageIndex);
  }
  return PageSelectionRect(
      x: blockLo,
      y: inlineLo,
      width: blockSize,
      height: extent,
      pageIndex: pageIndex);
}

class _Interval {
  double lo;
  double hi;
  _Interval(this.lo, this.hi);
}

List<PageSelectionRect> _emitLineRect(
  AbsoluteLineBox al,
  bool isBlockBoundaryLine,
  bool isGlobalFirst,
  bool isGlobalLast,
  int selectionStartOffset,
  int selectionEndOffset,
  TextShaper? shaper,
  CaretAffinity? startAffinity,
  CaretAffinity? endAffinity,
) {
  final line = al.line;
  final am = axisMapFor(line.writingMode, line.direction);
  final edges = _computeLineEdges(al, am);
  final ext = isBlockBoundaryLine && !isGlobalLast
      ? _paragraphExtension(al, am, shaper, edges.trailingStyle)
      : null;
  final blockLo = lineCoordOf(al, am.block);
  final blockSize = lineSizeAlong(al, am.block);

  final spans = <_Interval>[];
  void push(double lo, double hi) {
    if (hi - lo > 0) spans.add(_Interval(lo, hi));
  }

  List<PageSelectionRect> done() {
    if (ext != null) {
      _Interval? touching;
      for (final sp in spans) {
        if (sp.hi >= ext.lo - _indicatorEpsilon &&
            sp.lo <= ext.hi + _indicatorEpsilon) {
          touching = sp;
          break;
        }
      }
      if (touching != null) {
        if (ext.lo < touching.lo) touching.lo = ext.lo;
        if (ext.hi > touching.hi) touching.hi = ext.hi;
      } else {
        push(ext.lo, ext.hi);
      }
    }
    return [
      for (final sp in spans)
        _physicalRectFromAxes(
            am, sp.lo, sp.hi, blockLo, blockSize, al.pageIndex),
    ];
  }

  if (!isGlobalFirst && !isGlobalLast) {
    push(edges.lo, edges.hi);
    return done();
  }
  final lineStart = line.inlineOffsetStart;
  final lineEnd = line.inlineOffsetEnd;
  final rangeStart = isGlobalFirst
      ? (selectionStartOffset > lineStart ? selectionStartOffset : lineStart)
      : lineStart;
  final rangeEnd = isGlobalLast
      ? (selectionEndOffset < lineEnd ? selectionEndOffset : lineEnd)
      : lineEnd;

  final view = buildLineBidiView(al);
  if (view.isEmpty) return done();

  if (isGlobalFirst &&
      isGlobalLast &&
      startAffinity != null &&
      endAffinity != null) {
    final sx =
        inlineCoordForOffset(view, rangeStart, startAffinity, shaper: shaper);
    final ex =
        inlineCoordForOffset(view, rangeEnd, endAffinity, shaper: shaper);
    push(sx < ex ? sx : ex, sx < ex ? ex : sx);
    return done();
  }
  if (isGlobalFirst && !isGlobalLast && startAffinity != null) {
    push(inlineCoordForOffset(view, rangeStart, startAffinity, shaper: shaper),
        edges.hi);
    return done();
  }
  if (isGlobalLast && !isGlobalFirst && endAffinity != null) {
    push(edges.lo,
        inlineCoordForOffset(view, rangeEnd, endAffinity, shaper: shaper));
    return done();
  }
  for (final seg in selectionRectsForLineRange(view, rangeStart, rangeEnd,
      shaper: shaper)) {
    push(seg.xLo, seg.xHi);
  }
  return done();
}

/// The ¶ extension of a block-boundary line (inline coords): `width("  ")`
/// anchored at the caret paint position of `(P, len)` with `'before'`
/// affinity, along the base direction.
_Interval _paragraphExtension(
  AbsoluteLineBox al,
  AxisMap am,
  TextShaper? shaper,
  Object? trailingStyle,
) {
  final w = _measureTwoSpaces(al, shaper, trailingStyle);
  final caret = resolvePositionInOwnLines(
      [al], Position(blockId: al.ownerBlockId, offset: al.inlineOffsetEnd),
      shaper: shaper, caretAffinity: 'before');
  return am.inlineReversed
      ? _Interval(caret.x - w, caret.x)
      : _Interval(caret.x, caret.x + w);
}

/// Width of `"  "` in the trailing style: shaped with [shaper] when given,
/// otherwise two space advances read off the line's clusters, otherwise the
/// line's block extent (≈ two spaces at a 0.5em space).
double _measureTwoSpaces(
    AbsoluteLineBox al, TextShaper? shaper, Object? trailingStyle) {
  final style = trailingStyle is ComputedStyle
      ? trailingStyle
      : (al.line.computedStyle is ComputedStyle
          ? al.line.computedStyle as ComputedStyle
          : null);
  if (shaper != null && style != null) {
    return shaper
        .shape('  ', style, al.line.direction)
        .clusters
        .fold<double>(0, (s, c) => s + c.inlineAdvance);
  }
  for (final run in al.line.children.whereType<TextRunBox>()) {
    final clusters = run.clusters;
    if (clusters == null) continue;
    for (final c in clusters) {
      if (c.end - c.start == 1 &&
          c.start < run.text.length &&
          run.text[c.start] == ' ' &&
          c.inlineAdvance > 0) {
        return c.inlineAdvance * 2;
      }
    }
  }
  return al.line.blockSize;
}

({double lo, double hi, Object? trailingStyle}) _computeLineEdges(
    AbsoluteLineBox al, AxisMap am) {
  final leaves = collectLineLeaves(al.line, al.absoluteX, al.absoluteY);
  if (leaves.isEmpty) {
    final c = lineCoordOf(al, am.inline);
    return (lo: c, hi: c, trailingStyle: al.line.computedStyle);
  }
  var lo = coordOf(leaves.first, am.inline);
  var hi = lo + sizeAlong(leaves.first, am.inline);
  for (final leaf in leaves) {
    final l = coordOf(leaf, am.inline);
    if (l < lo) lo = l;
    final h = l + sizeAlong(leaf, am.inline);
    if (h > hi) hi = h;
  }
  return (lo: lo, hi: hi, trailingStyle: leaves.last.box.computedStyle);
}

/// The object-selection outline rect of an atomic block (TS
/// `computeObjectSelectionRect`), or `null` when [blockId] is not an object
/// block present in [layout] (a [PageBox] or `List<PageBox>`).
PageSelectionRect? computeObjectSelectionRect(
  State state,
  BlockId blockId,
  Object layout,
) {
  for (final e in _objectBoxes(layout, state)) {
    if (e.blockId != blockId) continue;
    return PageSelectionRect(
        x: e.x,
        y: e.y,
        width: e.width,
        height: e.height,
        pageIndex: e.pageIndex);
  }
  return null;
}
