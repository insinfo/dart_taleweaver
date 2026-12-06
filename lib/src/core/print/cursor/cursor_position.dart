/// Resolve a state [Position] to page-relative caret pixel coordinates.
///
/// Port of `packages/print/src/cursor/cursor-position.ts` (plus the page-plan
/// slice it consumes).
///
/// Coordinates follow the TS contract: page-relative (the page's own
/// document-strip offset is NOT added; `pageIndex` names the page), body
/// content already offset by the page margins. The legacy
/// [caretRectForPosition] in `hit_test.dart` keeps its document-strip
/// coordinates for the Canvas painter.
library;

import 'cursor_dev_mode.dart';
import '../../cursor/selection.dart';
import '../../layout/text_shaper.dart';
import '../../state/block_compare.dart' show selectionContextOf;
import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import '../layout/page_of_field_target.dart';
import '../layout/virtual_layout_tree.dart';
import 'line_bidi.dart';
import 'line_flatten.dart';

/// Pixel-position result for a resolved [Position] (TS `PixelPosition`).
class PixelPosition {
  final double x;

  /// Caret top (line block-start, page-relative).
  final double y;

  /// Caret extent along the block axis.
  final double height;
  final double lineY;
  final double lineHeight;
  final double lineMarginTop;
  final double lineMarginBottom;
  final int pageIndex;

  const PixelPosition({
    required this.x,
    required this.y,
    required this.height,
    required this.lineY,
    required this.lineHeight,
    this.lineMarginTop = 0,
    this.lineMarginBottom = 0,
    required this.pageIndex,
  });

  @override
  String toString() =>
      'PixelPosition(x: $x, y: $y, height: $height, page: $pageIndex)';
}

PixelPosition _defaultPixelPosition() => const PixelPosition(
    x: 0, y: 0, height: 16, lineY: 0, lineHeight: 16, pageIndex: 0);

/// A lazily materialized page sequence (TS `VirtualLayoutTree.getPage`).
abstract interface class CursorPageSource {
  int get pageCount;
  PageBox getPage(int index);
}

/// [CursorPageSource] over an already materialized page list.
class PageListSource implements CursorPageSource {
  final List<PageBox> pages;
  const PageListSource(this.pages);

  @override
  int get pageCount => pages.length;

  @override
  PageBox getPage(int index) => pages[index];
}

/// The page-plan queries of a page source that knows its plan without
/// materializing pages (TS `PagePlan` index methods).
abstract interface class CursorPagePlanIndex {
  ({int first, int last})? pageSpanOfBlock(BlockId blockId);
  int pageIndexOfTemplateBlock(BlockId blockId);
  int pageIndexOfFootnoteBlock(BlockId blockId);
}

/// [CursorPageSource] over a [VirtualLayoutTree]; its plan queries come
/// from the tree's page plan, so caret resolution materializes only the
/// pages it reads.
class VirtualTreePageSource implements CursorPageSource, CursorPagePlanIndex {
  final VirtualLayoutTree tree;
  const VirtualTreePageSource(this.tree);

  @override
  int get pageCount => tree.pageCount;

  @override
  PageBox getPage(int index) => tree.getPage(index);

  @override
  ({int first, int last})? pageSpanOfBlock(BlockId blockId) =>
      tree.pageSpanOfBlock(blockId);

  @override
  int pageIndexOfTemplateBlock(BlockId blockId) =>
      tree.pageIndexOfTemplateBlock(blockId);

  @override
  int pageIndexOfFootnoteBlock(BlockId blockId) =>
      tree.pageIndexOfFootnoteBlock(blockId);
}

/// Adapt a page-producing layout ([VirtualLayoutTree] or
/// [CursorPageSource]) to a [CursorPageSource]; `null` for anything else.
CursorPageSource? cursorPageSourceOf(Object layout) => switch (layout) {
      CursorPageSource() => layout,
      VirtualLayoutTree() => VirtualTreePageSource(layout),
      _ => null,
    };

/// The page-plan queries the cursor resolvers need (TS `PagePlan` slice).
///
/// A source that is a [CursorPagePlanIndex] (a [VirtualLayoutTree]) answers
/// from its page plan without materializing pages. Any other source (a
/// materialized page list) derives the plan from its pages: top-level body
/// spans via [pageSpanIndexFromPages], header/footer and footnote carriers
/// by scanning the named slots.
class CursorPagePlan {
  final CursorPageSource source;
  final CursorPagePlanIndex? _index;
  PageSpanIndex? _spans;
  final Map<BlockId, int> _templateFirstPage = {};
  final Map<BlockId, int> _footnoteFirstPage = {};
  bool _slotsScanned = false;

  CursorPagePlan(this.source)
      : _index = source is CursorPagePlanIndex
            ? source as CursorPagePlanIndex
            : null;

  int get pageCount => source.pageCount;

  PageSpanIndex get _spanIndex => _spans ??= pageSpanIndexFromPages([
        for (var i = 0; i < source.pageCount; i++) source.getPage(i),
      ]);

  /// First/last page a TOP-LEVEL body block occupies, or `null`.
  ({int first, int last})? pageSpanOfBlock(BlockId blockId) => _index != null
      ? _index.pageSpanOfBlock(blockId)
      : _spanIndex.pageSpanOfBlock(blockId.value);

  /// The block's whole-block-progress (LAST) page, or `-1` when it is not a
  /// top-level body child.
  int pageIndexOfBlock(BlockId blockId) => pageSpanOfBlock(blockId)?.last ?? -1;

  /// Records slot ROOT ids only, like the TS plan maps: a header/footer
  /// slot box is keyed by its template-body root id; each child of a
  /// footnote slot is one footnote body (keyed by its body root id, plus a
  /// `-prefix-N` / `-rest-N` suffix when the body was fragmented).
  void _scanSlots() {
    if (_slotsScanned) return;
    _slotsScanned = true;
    for (var i = 0; i < source.pageCount; i++) {
      final page = source.getPage(i);
      for (final slot in [page.headerSlot, page.footerSlot]) {
        if (slot != null) _record(slot, i, _templateFirstPage);
      }
      for (final body in page.footnoteSlot?.children ?? const <LayoutBox>[]) {
        _record(body, i, _footnoteFirstPage);
      }
    }
  }

  static final RegExp _fragmentSuffix = RegExp(r'(-(prefix|rest)-\d+)+$');

  static void _record(LayoutBox box, int pageIndex, Map<BlockId, int> out) {
    final owner = box is BlockBox ? box.ownerBlockId : null;
    final key = box.key.replaceFirst(_fragmentSuffix, '');
    for (final id in [
      if (owner != null) owner,
      if (key.isNotEmpty) BlockId(key)
    ]) {
      out.putIfAbsent(id, () => pageIndex);
    }
  }

  /// First page whose header/footer slot carries [blockId], or `-1`.
  int pageIndexOfTemplateBlock(BlockId blockId) {
    if (_index != null) return _index.pageIndexOfTemplateBlock(blockId);
    _scanSlots();
    return _templateFirstPage[blockId] ?? -1;
  }

  /// First page whose footnote slot carries [blockId], or `-1`.
  int pageIndexOfFootnoteBlock(BlockId blockId) {
    if (_index != null) return _index.pageIndexOfFootnoteBlock(blockId);
    _scanSlots();
    return _footnoteFirstPage[blockId] ?? -1;
  }
}

/// Resolve a state [position] to pixel coordinates (TS
/// `resolvePixelPosition`).
///
/// [layout] is either a positioned tree — a [LayoutBox] (a page or a
/// non-paginated block) or a `List<PageBox>` — whose line index is walked as
/// a whole, or a lazily paged layout ([VirtualLayoutTree] /
/// [CursorPageSource]) resolved page-by-page through the page plan, including
/// header/footer slot ([caretPageHint]-aware), footnote-body and nested
/// main-tree (table-cell) blocks.
///
/// [shaper] is only consulted for runs without attached clusters.
PixelPosition? resolvePixelPosition(
  State state,
  Position position,
  Object layout, {
  TextShaper? shaper,
  int? caretPageHint,
  CaretAffinity? caretAffinity,
}) {
  if (resolveBlock(state, position.blockId) == null) return null;
  final source = cursorPageSourceOf(layout);
  if (source != null) {
    return _resolveInPagedLayout(state, position, CursorPagePlan(source),
        shaper, caretPageHint, caretAffinity);
  }
  final LineIndex index;
  final List<LayoutBox> roots;
  if (layout is List<PageBox>) {
    index = getPagesLineIndex(layout);
    roots = layout;
  } else if (layout is LayoutBox) {
    index = getLineIndex(layout);
    roots = [layout];
  } else {
    throw ArgumentError.value(layout, 'layout',
        'expected LayoutBox, List<PageBox>, VirtualLayoutTree or CursorPageSource');
  }
  final ownLines = index.linesOf(position.blockId);
  if (ownLines.isEmpty) {
    for (final root in roots) {
      final baseline = findBlockBaseline(root, position.blockId);
      if (baseline != null) return baseline;
    }
    return _defaultPixelPosition();
  }
  return resolvePositionInOwnLines(ownLines, position,
      shaper: shaper, caretAffinity: caretAffinity);
}

PixelPosition? _resolveInPagedLayout(
  State state,
  Position position,
  CursorPagePlan plan,
  TextShaper? shaper,
  int? caretPageHint,
  CaretAffinity? caretAffinity,
) {
  final tree = plan.source;
  final endPage = plan.pageIndexOfBlock(position.blockId);

  if (endPage < 0) {
    final resolvedPage =
        resolveTemplateBlockPage(state, plan, position.blockId, caretPageHint);
    if (resolvedPage >= 0) {
      final onResolved = _resolveSlotOnPage(
          tree, resolvedPage, position, shaper, caretAffinity);
      if (onResolved != null) return onResolved;
      if (caretPageHint != null) {
        final defaultPage =
            resolveTemplateBlockPage(state, plan, position.blockId, null);
        if (defaultPage >= 0 && defaultPage != resolvedPage) {
          final onDefault = _resolveSlotOnPage(
              tree, defaultPage, position, shaper, caretAffinity);
          if (onDefault != null) return onDefault;
        }
      }
    }

    final footnotePage = resolveFootnoteBlockPage(state, plan, position);
    if (footnotePage >= 0) {
      final page = tree.getPage(footnotePage);
      final lines = getLineIndex(page).linesOf(position.blockId);
      if (lines.isNotEmpty) {
        return resolvePositionInOwnLines(lines, position,
            shaper: shaper, caretAffinity: caretAffinity);
      }
      final baseline = findBlockBaseline(page, position.blockId);
      if (baseline != null) return baseline;
    }

    final nestedPage = resolveNestedMainTreeBlockPage(state, plan, position);
    if (nestedPage >= 0) {
      final page = tree.getPage(nestedPage);
      final lines = getLineIndex(page).linesOf(position.blockId);
      if (lines.isNotEmpty) {
        return resolvePositionInOwnLines(lines, position,
            shaper: shaper, caretAffinity: caretAffinity);
      }
      final baseline = findBlockBaseline(page, position.blockId);
      if (baseline != null) return baseline;
    }
    // Stale caret on a block that maps to no page: dev-throw (programmer
    // error); prod degrades to an unresolvable caret.
    devThrowUnmappedCaret('resolveInVirtualTree', position.blockId.value);
    return null;
  }

  final span = plan.pageSpanOfBlock(position.blockId);
  final firstPage =
      span != null ? (span.first < endPage ? span.first : endPage) : endPage;

  var pageIndex = endPage;
  List<AbsoluteLineBox> ownLines;
  while (true) {
    final page = tree.getPage(pageIndex);
    ownLines = getLineIndex(page).linesOf(position.blockId);
    if (ownLines.isEmpty) {
      final baseline = findBlockBaseline(page, position.blockId);
      if (baseline != null) return baseline;
      if (pageIndex <= firstPage) return _defaultPixelPosition();
      pageIndex--;
      continue;
    }
    final firstStart = ownLines.first.inlineOffsetStart;
    final settleHere = position.offset > firstStart ||
        (position.offset == firstStart && caretAffinity != 'before');
    if (settleHere || pageIndex <= firstPage) break;
    pageIndex--;
  }

  final lastOwn = ownLines.last;
  if (position.offset == lastOwn.inlineOffsetEnd &&
      pageIndex + 1 < plan.pageCount &&
      caretAffinity != 'before') {
    final nextOwn =
        getLineIndex(tree.getPage(pageIndex + 1)).linesOf(position.blockId);
    if (nextOwn.isNotEmpty) {
      return resolvePositionInOwnLines([nextOwn.first], position,
          shaper: shaper, caretAffinity: caretAffinity);
    }
  }
  return resolvePositionInOwnLines(ownLines, position,
      shaper: shaper, caretAffinity: caretAffinity);
}

/// Which PAGE a header/footer template-block caret renders on (TS
/// `resolveTemplateBlockPage`): the slot-root fast path, then the
/// selection-context root of a body descendant; a valid in-range
/// [caretPageHint] wins over the default first carrying page. `-1` when
/// [blockId] is not a template block.
int resolveTemplateBlockPage(
  State state,
  CursorPagePlan plan,
  BlockId blockId,
  int? caretPageHint,
) {
  var page = plan.pageIndexOfTemplateBlock(blockId);
  if (page < 0) {
    final root = selectionContextOf(state, blockId);
    if (root != null && root != state.rootId) {
      page = plan.pageIndexOfTemplateBlock(root);
    }
  }
  if (page < 0) return -1;
  if (caretPageHint != null &&
      caretPageHint >= 0 &&
      caretPageHint < plan.pageCount) {
    return caretPageHint;
  }
  return page;
}

PixelPosition? _resolveSlotOnPage(
  CursorPageSource tree,
  int pageIndex,
  Position position,
  TextShaper? shaper,
  CaretAffinity? caretAffinity,
) {
  final page = tree.getPage(pageIndex);
  final slotLines = getLineIndex(page).linesOf(position.blockId);
  if (slotLines.isNotEmpty) {
    return resolvePositionInOwnLines(slotLines, position,
        shaper: shaper, caretAffinity: caretAffinity);
  }
  return findBlockBaseline(page, position.blockId);
}

/// Which PAGE a FOOTNOTE-body caret's offset lives on (TS
/// `resolveFootnoteBlockPage`): from the page the body's slot starts on,
/// walk forward to the page carrying the caret block's lines that owns the
/// offset. `-1` when the block is not a footnote body.
int resolveFootnoteBlockPage(
  State state,
  CursorPagePlan plan,
  Position position,
) {
  var startPage = plan.pageIndexOfFootnoteBlock(position.blockId);
  if (startPage < 0) {
    final root = selectionContextOf(state, position.blockId);
    if (root != null && root != state.rootId) {
      startPage = plan.pageIndexOfFootnoteBlock(root);
    }
  }
  if (startPage < 0) return -1;
  var pageIndex = startPage;
  final lastPage = plan.pageCount - 1;
  var lastFound = -1;
  while (true) {
    final lines =
        getLineIndex(plan.source.getPage(pageIndex)).linesOf(position.blockId);
    if (lines.isNotEmpty) {
      lastFound = pageIndex;
      if (position.offset <= lines.last.inlineOffsetEnd ||
          pageIndex >= lastPage) {
        return pageIndex;
      }
    }
    if (pageIndex >= lastPage) return lastFound >= 0 ? lastFound : startPage;
    pageIndex++;
  }
}

/// Which PAGE a MAIN-tree block nested in a top-level container (e.g. a
/// table-cell paragraph) lives on (TS `resolveNestedMainTreeBlockPage`):
/// climb `parentId` to the nearest page-mapped ancestor, then forward-walk
/// its span to the page carrying the block's lines. `-1` when no ancestor
/// is mapped.
int resolveNestedMainTreeBlockPage(
  State state,
  CursorPagePlan plan,
  Position position,
) {
  BlockId? ancestorId;
  BlockId? id = position.blockId;
  var steps = 0;
  while (id != null && id != state.rootId) {
    if (++steps > 1024) return -1;
    if (plan.pageIndexOfBlock(id) >= 0) {
      ancestorId = id;
      break;
    }
    final resolved = resolveBlock(state, id);
    if (resolved == null) return -1;
    id = resolved.block.parentId;
  }
  if (ancestorId == null) return -1;
  final span = plan.pageSpanOfBlock(ancestorId);
  final firstPage = span?.first ?? plan.pageIndexOfBlock(ancestorId);
  final lastPage = span?.last ?? firstPage;
  var lastFound = -1;
  for (var p = firstPage; p <= lastPage; p++) {
    final lines =
        getLineIndex(plan.source.getPage(p)).linesOf(position.blockId);
    if (lines.isNotEmpty) {
      lastFound = p;
      if (position.offset <= lines.last.inlineOffsetEnd || p >= lastPage) {
        return p;
      }
    }
  }
  return lastFound >= 0 ? lastFound : firstPage;
}

/// Resolve [position] against its block's own lines (block-filtered, in
/// document order; non-empty) (TS `resolvePositionInOwnLines`).
PixelPosition resolvePositionInOwnLines(
  List<AbsoluteLineBox> ownLines,
  Position position, {
  TextShaper? shaper,
  CaretAffinity? caretAffinity,
}) {
  final picked = pickSoftWrapLine(ownLines, position, caretAffinity);
  final target = ownLines[picked >= 0 ? picked : 0];
  final line = target.line;
  final am = axisMapFor(line.writingMode, line.direction);
  final view = buildLineBidiView(target);
  if (view.isEmpty) {
    final base = lineCoordOf(target, am.inline);
    final x = am.inlineReversed ? base + line.inlineSize : base;
    return _pixelPositionForLine(target, x, am);
  }
  final start = line.inlineOffsetStart;
  final end = line.inlineOffsetEnd;
  final stateOffset = position.offset < start
      ? start
      : (position.offset > end ? end : position.offset);
  final owner = findLeafOwner(view.logicalLeaves, stateOffset, caretAffinity);
  final rawX = caretInlineCoordInLeaf(owner, stateOffset, am, shaper: shaper);
  final lo = coordOf(owner.leaf, am.inline);
  final hi = lo + sizeAlong(owner.leaf, am.inline);
  final x = rawX < lo ? lo : (rawX > hi ? hi : rawX);
  return _pixelPositionForLine(target, x, am);
}

PixelPosition _pixelPositionForLine(
    AbsoluteLineBox target, double x, AxisMap am) {
  final blockStart = lineCoordOf(target, am.block);
  final blockExtent = lineSizeAlong(target, am.block);
  return PixelPosition(
    x: x,
    y: blockStart,
    height: blockExtent,
    lineY: blockStart,
    lineHeight: blockExtent,
    pageIndex: target.pageIndex,
  );
}

/// Defensive fallback for a block without line boxes: the top-left of the
/// block-level box keyed [blockId] (TS `findBlockBaseline`). Walks pages'
/// header, body, footer and footnote slots from the page-local origin.
PixelPosition? findBlockBaseline(
  LayoutBox box,
  BlockId blockId, {
  double parentX = 0,
  double parentY = 0,
  int pageIndex = 0,
}) {
  if (box is PageBox) {
    final ordered = <LayoutBox?>[
      box.headerSlot,
      ...box.children,
      box.footerSlot,
      box.footnoteSlot,
    ];
    for (final child in ordered) {
      if (child == null) continue;
      final found = findBlockBaseline(child, blockId, pageIndex: box.pageIndex);
      if (found != null) return found;
    }
    return null;
  }
  if (box is TextRunBox || box is MarkerBox) return null;
  final absX = parentX + box.x;
  final absY = parentY + box.y;
  final owner = box is BlockBox ? box.ownerBlockId : null;
  if (box is! LineBox && (box.key == blockId.value || owner == blockId)) {
    final am = axisMapFor(box.writingMode, box.direction);
    final inlineCoord = am.inline == 'x' ? absX : absY;
    final blockCoord = am.block == 'x' ? absX : absY;
    final raw = am.block == 'x' ? box.width : box.height;
    final extent = raw > 0 ? raw : 16.0;
    return PixelPosition(
      x: inlineCoord,
      y: blockCoord,
      height: extent,
      lineY: blockCoord,
      lineHeight: extent,
      pageIndex: pageIndex,
    );
  }
  for (final child in cursorChildrenOf(box)) {
    final found = findBlockBaseline(child, blockId,
        parentX: absX, parentY: absY, pageIndex: pageIndex);
    if (found != null) return found;
  }
  return null;
}
