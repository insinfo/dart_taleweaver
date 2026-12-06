library;

import 'dart:math' as math;

import 'column_fit.dart';
import 'layout_box.dart';
import 'page_box.dart';
import 'page_config.dart';
import 'section_column_config.dart';
import 'field_convergence.dart';
import 'layout_field_convergence.dart' show LazyPageSpanIndex;
import 'page_of_field_target.dart' show pageSpanIndexFromPages;
import 'substitute_layout_fields.dart';
import 'template_layout.dart';
import '../../cascade/cascade_pass.dart';
import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../render/render_pipeline.dart';
import '../../components/component_registry.dart';
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../footnotes/numbering.dart';
import '../../footnotes/policy.dart';
import '../../footnotes/types.dart';
import '../../state/block_id.dart';
import '../../styles/writing_mode.dart';
import 'resolve_page_fields.dart' show FieldTextMeasurer;

class FieldLayoutPass {
  final BlockBox block;
  final Map<String, double> maxValueWidths;
  final BlockBox? headerSlot;
  final BlockBox? footerSlot;

  const FieldLayoutPass({
    required this.block,
    required this.maxValueWidths,
    this.headerSlot,
    this.footerSlot,
  });
}

class ConvergedBlockPagination {
  final List<PageBox> pages;
  final FieldConvergenceOutcome<_PaginationFieldIteration> convergence;

  const ConvergedBlockPagination(
      {required this.pages, required this.convergence});
}

// ── Page coordinate contract ────────────────────────────────────────────────
//
// Mirrors TS `paginate.ts` / `virtual-layout-tree.ts` (`PageBox` doc comment):
//
// * A [PageBox] is the WHOLE sheet: `inlineSize × blockSize` = the page size
//   (not the content area), placed at its document-strip `blockOffset`
//   (`pageIndex * (pageHeight + pageGap)` for uniform pages).
// * Its `children` and named slots carry PAGE-RELATIVE coordinates measured
//   from the sheet's top-left corner: the body content starts at
//   `(margins.left, effectiveTopInset)`, the header slot at
//   `(margins.left, 0)`, the footer slot at
//   `(margins.left, pageHeight − effectiveBottomInset)` and the footnote slot
//   at `pageHeight − effectiveBottomInset − footnoteSlotHeight`.
// * `effectiveTopInset = max(margins.top, headerHeight)` and
//   `effectiveBottomInset = max(margins.bottom, footerHeight)` (TS
//   `computeSlotInsets`): a tall header/footer grows its band and pushes the
//   body content area inwards.
//
// Every consumer (painter, cursor geometry, decorations, PDF) therefore
// accumulates `page.x/page.y + child.x/child.y`; page-local walkers start
// from `(0, 0)`.

/// Effective top inset (TS `effectiveTopInset`): the page margin, grown to
/// the header slot's natural height when the header is taller.
double effectiveTopInsetFor(PrintLayoutConfig config, {double header = 0}) =>
    math.max(config.margins.top, header);

/// Effective bottom inset (TS `effectiveBottomInset`), symmetric to
/// [effectiveTopInsetFor] for the footer slot.
double effectiveBottomInsetFor(PrintLayoutConfig config, {double footer = 0}) =>
    math.max(config.margins.bottom, footer);

/// [slot] (laid out at its own origin) placed in the page's header band:
/// page-relative origin `(margins.left, 0)`.
BlockBox? placeHeaderSlot(BlockBox? slot, PrintLayoutConfig config) =>
    slot == null
        ? null
        : translateLayoutBox(slot, config.margins.left, 0) as BlockBox;

/// [slot] (laid out at its own origin) placed in the page's footer band:
/// page-relative origin `(margins.left, pageHeight − bottomInset)`.
BlockBox? placeFooterSlot(
        BlockBox? slot, PrintLayoutConfig config, double bottomInset) =>
    slot == null
        ? null
        : translateLayoutBox(
                slot, config.margins.left, config.pageSize.height - bottomInset)
            as BlockBox;

/// Materializes optional rendered template bodies and installs them into the
/// named page slots before ordinary pagination. The render trees are expected
/// to be already cascaded when their styles carry page-specific geometry.
///
/// The template is laid out ONCE; its page-field atoms (rendered as the
/// placeholder when no concrete page was supplied) and page-mode
/// cross-references are bound per page after pagination
/// ([substituteFieldRuns]).
List<PageBox> paginateBlockWithTemplateSlots({
  required BlockBox block,
  required PrintLayoutConfig config,
  RenderNode? headerRender,
  RenderNode? footerRender,
  required TextShaper shaper,
  required ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
  dynamic computedStyle,
  dynamic usedStyle,
}) {
  final header = _layoutPageTemplate(
      headerRender, shaper, config.contentWidth, fallbackStyle, hyphenator);
  final footer = _layoutPageTemplate(
      footerRender, shaper, config.contentWidth, fallbackStyle, hyphenator);
  final pages = paginateBlock(
      block: block,
      config: config,
      computedStyle: computedStyle,
      usedStyle: usedStyle,
      headerSlot: header,
      footerSlot: footer);
  return substituteFieldRuns(
      pages,
      layoutFieldRunResolver(
          plan: LazyPageSpanIndex(() => pageSpanIndexFromPages(pages)),
          totalPages: pages.length),
      shaper: shaper);
}

/// Paginates the body and materializes a distinct template slot for each
/// one-based page. The factories may render page-number/page-count fields with
/// the supplied values before [layoutTemplateRenderNode] measures the slot.
List<PageBox> paginateBlockWithPerPageTemplateSlots({
  required BlockBox block,
  required PrintLayoutConfig config,
  RenderNode? Function(int pageNumber, int pageCount)? headerRenderForPage,
  RenderNode? Function(int pageNumber, int pageCount)? footerRenderForPage,
  required TextShaper shaper,
  required ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
  dynamic computedStyle,
  dynamic usedStyle,
}) =>
    _paginateWithPerPageSlots(
      block: block,
      config: config,
      computedStyle: computedStyle,
      usedStyle: usedStyle,
      headerFor: headerRenderForPage == null
          ? null
          : (page, count) => _layoutPageTemplate(
              headerRenderForPage(page, count),
              shaper,
              config.contentWidth,
              fallbackStyle,
              hyphenator),
      footerFor: footerRenderForPage == null
          ? null
          : (page, count) => _layoutPageTemplate(
              footerRenderForPage(page, count),
              shaper,
              config.contentWidth,
              fallbackStyle,
              hyphenator),
    );

/// End-to-end template pagination entry point. Template bodies are read from
/// `State`, rendered with the concrete page number/count, then materialized in
/// the corresponding named slots.
List<PageBox> paginateBlockWithStateTemplateSlots({
  required BlockBox block,
  required PrintLayoutConfig config,
  required State state,
  required ComponentRegistry registry,
  BlockId? headerBodyId,
  BlockId? footerBodyId,
  required TextShaper shaper,
  required ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
  dynamic computedStyle,
  dynamic usedStyle,
  FootnoteFlow? footnotes,
  FloatRelayout? floatRelayout,
}) {
  BlockBox? Function(int, int)? factory(BlockId? id) => id == null
      ? null
      : (page, count) => layoutTemplateRenderNode(
          root: renderCascadedTemplateBody(state, id, registry,
              pageNumber: page, pageCount: count),
          shaper: shaper,
          inlineSize: config.contentWidth,
          fallbackStyle: fallbackStyle,
          hyphenator: hyphenator);
  return _paginateWithPerPageSlots(
    block: block,
    config: config,
    computedStyle: computedStyle,
    usedStyle: usedStyle,
    headerFor: factory(headerBodyId),
    footerFor: factory(footerBodyId),
    footnotes: footnotes,
    floatRelayout: floatRelayout,
  );
}

/// Growing-slot pagination with per-page template bodies: paginate the body
/// with the current insets, lay out every page's header/footer for the
/// resulting page count, grow the insets to the tallest slot
/// (`max(margin, slotHeight)`, TS `computeSlotInsets`) and repeat until the
/// insets are stable (at most three passes).
List<PageBox> _paginateWithPerPageSlots({
  required BlockBox block,
  required PrintLayoutConfig config,
  BlockBox? Function(int pageNumber, int pageCount)? headerFor,
  BlockBox? Function(int pageNumber, int pageCount)? footerFor,
  dynamic computedStyle,
  dynamic usedStyle,
  FootnoteFlow? footnotes,
  FloatRelayout? floatRelayout,
}) {
  var top = config.margins.top;
  var bottom = config.margins.bottom;
  var pages = <PageBox>[];
  for (var pass = 0; pass < 3; pass++) {
    final bodyPages = paginateBlock(
        block: block,
        config: config,
        computedStyle: computedStyle,
        usedStyle: usedStyle,
        topInset: top,
        bottomInset: bottom,
        footnotes: footnotes,
        floatRelayout: floatRelayout);
    final pageCount = bodyPages.length;
    var maxHeader = 0.0;
    var maxFooter = 0.0;
    final slots = <({BlockBox? header, BlockBox? footer})>[];
    for (final page in bodyPages) {
      final header = headerFor?.call(page.pageIndex + 1, pageCount);
      final footer = footerFor?.call(page.pageIndex + 1, pageCount);
      if (header != null) maxHeader = math.max(maxHeader, header.blockSize);
      if (footer != null) maxFooter = math.max(maxFooter, footer.blockSize);
      slots.add((header: header, footer: footer));
    }
    pages = [
      for (var i = 0; i < bodyPages.length; i++)
        _withSlots(bodyPages[i],
            headerSlot: placeHeaderSlot(slots[i].header, config),
            footerSlot: placeFooterSlot(slots[i].footer, config, bottom)),
    ];
    final nextTop = effectiveTopInsetFor(config, header: maxHeader);
    final nextBottom = effectiveBottomInsetFor(config, footer: maxFooter);
    if ((nextTop - top).abs() < 0.01 && (nextBottom - bottom).abs() < 0.01) {
      break;
    }
    top = nextTop;
    bottom = nextBottom;
  }
  return pages;
}

/// [page] with its named header/footer slots replaced.
PageBox _withSlots(PageBox page,
        {required BlockBox? headerSlot, required BlockBox? footerSlot}) =>
    PageBox(
        key: page.key,
        inlineOffset: page.inlineOffset,
        blockOffset: page.blockOffset,
        inlineSize: page.inlineSize,
        blockSize: page.blockSize,
        x: page.x,
        y: page.y,
        width: page.width,
        height: page.height,
        writingMode: page.writingMode,
        direction: page.direction,
        computedStyle: page.computedStyle,
        usedStyle: page.usedStyle,
        children: page.children,
        headerSlot: headerSlot,
        footerSlot: footerSlot,
        footnoteSlot: page.footnoteSlot,
        pageIndex: page.pageIndex,
        effectiveTopInset: page.effectiveTopInset,
        effectiveBottomInset: page.effectiveBottomInset);

BlockBox? _layoutPageTemplate(RenderNode? render, TextShaper shaper,
    double inlineSize, ComputedStyle fallbackStyle, Hyphenator? hyphenator) {
  if (render == null) return null;
  return layoutTemplateRenderNode(
      root: render,
      shaper: shaper,
      inlineSize: inlineSize,
      fallbackStyle: fallbackStyle,
      hyphenator: hyphenator);
}

class _PaginationFieldIteration extends ConvergenceIteration {
  final List<PageBox> pages;

  _PaginationFieldIteration({
    required this.pages,
    required int pageCount,
    required Map<String, double> maxValueWidthByKey,
  }) : super(pageCount, maxValueWidthByKey);
}

/// Layout and paginate a document repeatedly while page-field reservations
/// converge. The callback owns the actual block/template layout and receives
/// only the overrides used by that pass; the returned pages and convergence
/// outcome always refer to the same final pass.
ConvergedBlockPagination paginateBlockWithFieldConvergence({
  required PrintLayoutConfig config,
  required List<ConvergenceField> fields,
  required FieldLayoutPass Function(Map<String, double> grownWidths) layout,
  int maxIterations = maxFieldConvergenceIterations,
  dynamic computedStyle,
  dynamic usedStyle,
}) {
  final outcome =
      runFieldConvergence<_PaginationFieldIteration>(fields, (grownWidths) {
    final pass = layout(grownWidths);
    final pages = paginateBlock(
        block: pass.block,
        config: config,
        computedStyle: computedStyle,
        usedStyle: usedStyle,
        headerSlot: pass.headerSlot,
        footerSlot: pass.footerSlot);
    return _PaginationFieldIteration(
        pages: pages,
        pageCount: pages.length,
        maxValueWidthByKey: pass.maxValueWidths);
  }, maxIterations: maxIterations);
  return ConvergedBlockPagination(
      pages: outcome.result.pages, convergence: outcome);
}

/// Paginates the children of [block] (laid out in one continuous document
/// flow, at the content width) into [PageBox]es following the page coordinate
/// contract above.
///
/// [headerSlot] / [footerSlot] are template bodies laid out at their own
/// origin; they are placed in the header/footer bands and grow the effective
/// insets when taller than the margins. [topInset] / [bottomInset] override
/// the minimum insets (defaults: the page margins) — used by callers that
/// reserve per-page slots themselves.
///
/// Each page maps one document-flow offset (the top of its first box) to the
/// content top, so the relative geometry of the boxes on a page (sibling
/// gaps, side-by-side floats) is preserved. A block that does not fit in
/// what is left of a page is fragmented at child (line) boundaries and a
/// table at row boundaries; a fragment's children are re-based so they start
/// at the fragment's origin. `break-before` / `break-after: page`,
/// `break-inside: avoid` and orphans / widows apply as in TS `fit-core.ts`
/// (see [_fitPage]).
///
/// With [footnotes] carrying anchors, pagination runs the footnote pass
/// ([sweepFootnotePages]): each page reserves a [PageBox.footnoteSlot] for
/// the footnotes anchored in the blocks starting on it, numbered per
/// [FootnoteFlow.policy].
///
/// Floats (`float != none` children) are out of flow: never fragmented, a
/// float taller than what is left of its page overflows it (TS legacy
/// `paginateRoot`). With [floatRelayout] (and no footnotes — TS gates float
/// pushing on the single-column, footnote-free virtualized fast path) a
/// float that does not fit the rest of its page is PUSHED to the top of the
/// next page (TS `enableFloatPushing`): the flow is re-stacked with the
/// float deferred to that page's document offset ([stackFlowBlocks]
/// `pushedFloats`) until the page assignment is stable. A float at the top of
/// its page is never pushed (it overflows instead — the TS empty-page bound).
List<PageBox> paginateBlock(
    {required BlockBox block,
    required PrintLayoutConfig config,
    dynamic computedStyle,
    dynamic usedStyle,
    BlockBox? headerSlot,
    BlockBox? footerSlot,
    double? topInset,
    double? bottomInset,
    FootnoteFlow? footnotes,
    FloatRelayout? floatRelayout,
    double? firstPageTopInset}) {
  final effectiveTop =
      math.max(topInset ?? config.margins.top, headerSlot?.blockSize ?? 0.0);
  final effectiveBottom = math.max(
      bottomInset ?? config.margins.bottom, footerSlot?.blockSize ?? 0.0);
  final placedHeader = placeHeaderSlot(headerSlot, config);
  final placedFooter = placeFooterSlot(footerSlot, config, effectiveBottom);

  PageBox makePage(int pageIndex, List<LayoutBox> children,
          [BlockBox? footnoteSlot]) =>
      createPageBox(
          key: '${block.key}-page-$pageIndex',
          inlineSize: config.pageSize.width,
          blockSize: config.pageSize.height,
          blockOffset: pageIndex * (config.pageSize.height + config.pageGap),
          writingMode: block.writingMode,
          direction: block.direction,
          containingInlineSize: config.pageSize.width,
          children: children,
          pageIndex: pageIndex,
          computedStyle: computedStyle ?? block.computedStyle,
          usedStyle: usedStyle ?? block.usedStyle,
          headerSlot: placedHeader,
          footerSlot: placedFooter,
          footnoteSlot: footnoteSlot,
          effectiveTopInset: effectiveTop,
          effectiveBottomInset: effectiveBottom);

  if (footnotes != null && footnotes.anchors.isNotEmpty) {
    final sweep = sweepFootnotePages(
        block: block,
        config: config,
        topInset: effectiveTop,
        bottomInset: effectiveBottom,
        flow: footnotes);
    final markers = footnoteMarkerTexts(
        footnotes.anchors, footnotes.policy, sweep.anchorPages);
    return [
      for (var i = 0; i < sweep.pages.length; i++)
        makePage(
            i,
            sweep.pages[i].children,
            buildFootnoteSlot(
                slice: sweep.pages[i],
                config: config,
                bottomInset: effectiveBottom,
                pageIndex: i,
                writingMode: block.writingMode,
                direction: block.direction,
                computedStyle: computedStyle ?? block.computedStyle,
                markerTextOf: (id) => markers[id],
                styleOf: footnotes.bodies.styleOf,
                measureMarker: footnotes.measureMarker)),
    ];
  }

  final pageHeight =
      math.max(0.0, config.pageSize.height - effectiveTop - effectiveBottom);
  List<_PageFit> fitAll(BlockBox source) {
    final fits = <_PageFit>[];
    var at = const FlowBreak(0);
    do {
      // A continuous section break starts the flow below content already on
      // its first page ([firstPageTopInset], page-relative).
      final first = fits.isEmpty &&
          firstPageTopInset != null &&
          firstPageTopInset > effectiveTop;
      final fit = first
          ? _fitPage(
              source,
              at,
              math.max(1.0, pageHeight - (firstPageTopInset - effectiveTop)),
              config.margins.left,
              firstPageTopInset)
          : _fitPage(source, at, pageHeight, config.margins.left, effectiveTop);
      fits.add(fit);
      at = fit.next;
    } while (at.childIndex < source.children.length);
    return fits;
  }

  var fits = fitAll(block);
  if (floatRelayout != null) {
    // Float pushing fixpoint (TS `enableFloatPushing`).
    final pushes = <String, double>{};
    final floatCount = block.children.where(_isFloatBox).length;
    for (var iter = 0; iter < 4 * floatCount + 2; iter++) {
      final push = _nextFloatPush(fits, pageHeight, pushes);
      if (push == null) break;
      pushes[push.key] = push.at;
      fits = fitAll(floatRelayout(Map.unmodifiable(pushes)));
    }
  }
  return [
    for (var i = 0; i < fits.length; i++) makePage(i, fits[i].children),
  ];
}

/// Re-stacks the paginated flow with floats deferred to document offsets
/// (float key → landing offset; [stackFlowBlocks] `pushedFloats`).
typedef FloatRelayout = BlockBox Function(Map<String, double> pushedFloats);

/// Whether [box] is a top-level float of a paginated flow.
/// The document-flow bottom the keep-with-next chain starting at child
/// [from] needs on one page: every child of the chain (each with
/// `break-after: avoid`) plus the opening part of the first child after it
/// — its first `orphans` lines for a paragraph, its first row for a table,
/// the whole box otherwise. `null` when nothing follows the chain (or a
/// forced break does), i.e. no constraint.
double? _keepWithNextBottom(List<LayoutBox> kids, int from) {
  var j = from;
  var last = from;
  while (j < kids.length) {
    final kid = kids[j];
    if (_isFloatBox(kid)) {
      j++;
      continue;
    }
    if (_styleOf(kid)?.breakAfter != BreakAfter.avoid) break;
    last = j;
    j++;
  }
  if (j >= kids.length) return null;
  final next = kids[j];
  final nextStyle = _styleOf(next);
  if (nextStyle?.breakBefore == BreakBefore.page ||
      nextStyle?.breakBefore == BreakBefore.column) {
    return null;
  }
  if (next is BlockBox &&
      next.children.length > 1 &&
      next.children.first is LineBox) {
    final orphans = nextStyle?.orphans ?? 2;
    final n = math.max(1, math.min(orphans, next.children.length));
    final line = next.children[n - 1];
    return next.y + line.y + line.blockSize;
  }
  if (next is TableBox && next.children.isNotEmpty) {
    final first = next.rowHeights.isNotEmpty
        ? next.rowHeights.first
        : next.children.first.blockSize;
    return next.y + first;
  }
  final chainBottom = kids[last].y + kids[last].blockSize;
  return math.max(chainBottom, next.y + next.blockSize);
}

bool _isFloatBox(LayoutBox box) {
  final style = _styleOf(box);
  return style != null && style.float != Float.none;
}

/// The first float of [fits] that must move (TS `bfc.ts` float pushing):
/// one below its page's top that does not fit the rest of the page goes to
/// the next page's document offset (or the page end on the last page); one
/// above its page's top (a stale landing) goes to the page's own start.
/// Landings already recorded in [pushes] are not retried (no progress).
({String key, double at})? _nextFloatPush(
    List<_PageFit> fits, double pageHeight, Map<String, double> pushes) {
  const eps = 1e-6;
  for (var p = 0; p < fits.length; p++) {
    final fit = fits[p];
    for (final f in fit.floats) {
      double? at;
      if (f.top < -eps) {
        at = fit.origin;
      } else if (f.top > eps && f.top + f.size > pageHeight + eps) {
        at = p + 1 < fits.length ? fits[p + 1].origin : fit.origin + pageHeight;
        // A landing at or above the current one makes no progress.
        if (at <= fit.origin + f.top + eps) at = null;
      }
      if (at == null || pushes[f.key] == at) continue;
      return (key: f.key, at: at);
    }
  }
  return null;
}

/// A resumable position in a paginated document flow (the Dart slice of TS
/// `BreakToken`): the top-level child to resume at and, for a fragmented
/// child, the first line / table row still to place (`0` = not started).
class FlowBreak {
  final int childIndex;
  final int fragmentStart;
  const FlowBreak(this.childIndex, [this.fragmentStart = 0]);

  /// Value equality — the flat analogue of TS `breakTokensEqual`, so a
  /// page-reuse gate can compare resume points.
  @override
  bool operator ==(Object other) =>
      other is FlowBreak &&
      other.childIndex == childIndex &&
      other.fragmentStart == fragmentStart;

  @override
  int get hashCode => Object.hash(childIndex, fragmentStart);

  @override
  String toString() => 'FlowBreak($childIndex, $fragmentStart)';
}

/// One page's fit (TS `fitOnePage`).
class _PageFit {
  /// Page-relative body children.
  final List<LayoutBox> children;

  /// Where the next page resumes; `childIndex == block.children.length` at
  /// the end of the flow.
  final FlowBreak next;

  /// Top-level child indexes whose FIRST fragment is placed on this page.
  final List<int> started;

  /// Document-flow block offset mapped to the content top of this page.
  final double origin;

  /// The floats placed on this page: key, page-relative top (from the
  /// content top) and block size.
  final List<({String key, double top, double size})> floats;

  const _PageFit(this.children, this.next, this.started,
      [this.origin = 0, this.floats = const []]);
}

/// Fit one page of [block]'s children starting at [at] into [pageHeight]
/// (TS `fitOnePage`). Content is mapped so the page's first box sits at the
/// content top ([top]) and the content inline start ([contentLeft]).
///
/// The first unit (a whole child, a line of a fragmented block or a table
/// row) is always placed, so a fit makes progress. A block that does not fit
/// in what is left of the page is fragmented at child (line) boundaries and
/// a table at row boundaries (repeating header rows); a fragment's children
/// are re-based so they start at the fragment's origin. [stopBefore] caps
/// the page before that top-level child index (the footnote atomic-block
/// rule); it never empties a page.
///
/// The CSS Fragmentation rules of TS `fit-core.ts` apply to the top-level
/// children ([ComputedStyle] of each box):
///
/// * `break-before: page` forces a break before a child that is not the
///   first on the page; `break-after: page` forces one after a child when
///   more children follow;
/// * `break-inside: avoid` pushes a child that would fragment whole to the
///   next page (first on the page it fragments anyway: "avoid is preferred
///   but not mandatory");
/// * a paragraph (a block of line boxes) keeps at least `orphans` lines on
///   the page and carries at least `widows` lines to the next one, and never
///   breaks between the two lines of a hyphenated word (TS
///   `fitLinesInIFC`); when no valid split exists the whole paragraph moves
///   on. First on the page the greedy split stands, so a fit always makes
///   progress.
_PageFit _fitPage(BlockBox block, FlowBreak at, double pageHeight,
    double contentLeft, double top,
    {int? stopBefore}) {
  final out = <LayoutBox>[];
  final started = <int>[];
  final floats = <({String key, double top, double size})>[];
  // Document-flow block offset mapped to the content top of this page.
  var pageOrigin = 0.0;

  // Extent the page would use if content reaching [docBottom] (a
  // document-flow offset) were added; a fresh page starts at [docTop].
  double extentWith(double docTop, double docBottom) =>
      out.isEmpty ? docBottom - docTop : docBottom - pageOrigin;

  // Places [box] (document-flow coordinates) on the page.
  void put(LayoutBox box) {
    if (out.isEmpty) pageOrigin = box.y;
    out.add(translateLayoutBox(box, contentLeft, top - pageOrigin));
  }

  final kids = block.children;
  var ci = at.childIndex;
  var sub = at.fragmentStart;

  // A float pushed to a landing INSIDE an in-flow child follows that child
  // in child order ([stackFlowBlocks]): it goes on the page holding the part
  // of the child it lands beside, placed with that part ([putAttached]).
  const eps = 1e-6;
  bool attached(int k) {
    var j = k - 1;
    while (j >= 0 && _isFloatBox(kids[j])) {
      j--;
    }
    if (j < 0) return false;
    final host = kids[j];
    final y = kids[k].y;
    return y >= host.y - eps && y < host.y + host.blockSize - eps;
  }

  void putFloat(int k) {
    final f = kids[k];
    put(f);
    floats.add((key: f.key, top: f.y - pageOrigin, size: f.blockSize));
    started.add(k);
  }

  // Places the floats attached to child [j] landing in [from, to).
  void putAttached(int j, double from, double to) {
    for (var k = j + 1; k < kids.length && _isFloatBox(kids[k]); k++) {
      final y = kids[k].y;
      if (attached(k) && y >= from - eps && y < to - eps) putFloat(k);
    }
  }

  // `true` when a forced `break-after: page` ends the page.
  bool breakAfter(LayoutBox child) =>
      _styleOf(child)?.breakAfter == BreakAfter.page && ci < kids.length;
  while (ci < kids.length) {
    if (sub == 0 && stopBefore != null && ci >= stopBefore && out.isNotEmpty) {
      break;
    }
    final child = kids[ci];
    final style = _styleOf(child);
    if (sub == 0 && _isFloatBox(child)) {
      // FLOAT (TS `bfc.ts`): out of flow — never fragmented and never
      // breaking the page by its size (a float taller than what is left
      // overflows). Placed tentatively: floats trailing the page that land
      // at or below where the next page starts move there (below).
      if (attached(ci)) {
        // Already placed with the part of its host it lands beside.
        ci++;
        continue;
      }
      putFloat(ci);
      ci++;
      continue;
    }
    if (sub == 0 && out.isNotEmpty) {
      // break-before: page — a forced break cannot precede the first piece
      // of content on a page.
      // A column break in a single-column flow is a page break (Word).
      if (style?.breakBefore == BreakBefore.page ||
          style?.breakBefore == BreakBefore.column) {
        break;
      }
      // break-after: avoid (Word "Manter com o próximo"): the chain of
      // children keeping with their successor moves on whole when it and
      // the opening lines of the child after it do not fit here.
      if (style?.breakAfter == BreakAfter.avoid) {
        final need = _keepWithNextBottom(kids, ci);
        if (need != null && extentWith(child.y, need) > pageHeight) break;
      }
    }
    final fits = extentWith(child.y, child.y + child.blockSize) <= pageHeight;
    if (sub == 0 &&
        !fits &&
        out.isNotEmpty &&
        style?.breakInside == BreakInside.avoid) {
      // break-inside: avoid — never fragment; move the whole child on.
      break;
    }
    if (child is BlockBox && child.children.length > 1 && (sub > 0 || !fits)) {
      final lines = child.children;
      final n = lines.length;
      final start = sub;
      final origin = start == 0 ? 0.0 : lines[start].y;
      double bottomAt(int end) => end == n
          ? child.blockSize
          : lines[end - 1].y + lines[end - 1].blockSize;
      // Break first when not even the next line fits in what is left.
      if (out.isNotEmpty &&
          extentWith(child.y + origin, child.y + bottomAt(start + 1)) >
              pageHeight) {
        break;
      }
      var end = start + 1;
      while (end < n &&
          extentWith(child.y + origin, child.y + bottomAt(end + 1)) <=
              pageHeight) {
        end++;
      }
      if (end < n && lines[start] is LineBox) {
        final placed = _fitLines(lines, start, end - start,
            orphans: style?.orphans ?? 2, widows: style?.widows ?? 2);
        if (placed == 0) {
          // No valid split: push the paragraph (remainder) whole.
          if (out.isNotEmpty) break;
        } else {
          end = start + placed;
        }
      }
      final height = bottomAt(end) - origin;
      put(BlockBox(
          key: '${child.key}-fragment-$start',
          inlineOffset: child.inlineOffset,
          blockOffset: child.blockOffset + origin,
          inlineSize: child.inlineSize,
          blockSize: height,
          x: child.x,
          y: child.y + origin,
          width: child.width,
          height: height,
          writingMode: child.writingMode,
          direction: child.direction,
          computedStyle: child.computedStyle,
          usedStyle: child.usedStyle,
          children: [
            for (var i = start; i < end; i++)
              translateLayoutBox(lines[i], 0, -origin),
          ],
          ownerBlockId: child.ownerBlockId,
          metadata: child.metadata,
          relativeOffset: child.relativeOffset,
          absoluteChildren: start == 0 ? child.absoluteChildren : null));
      if (start == 0) started.add(ci);
      putAttached(ci, start == 0 ? double.negativeInfinity : child.y + origin,
          end < n ? child.y + lines[end].y : double.infinity);
      if (end < n) {
        sub = end;
        break;
      }
      ci++;
      sub = 0;
      if (breakAfter(child)) break;
      continue;
    }
    if (child is TableBox && child.children.length > 1) {
      // Fragment tables at row boundaries. Each fragment re-stacks its rows
      // from 0 (repeated header rows first, then the body rows it carries);
      // cells stay row-relative. In document-flow terms a fragment sits where
      // its first body row sat in the unfragmented table, minus the repeated
      // header band.
      double rowHeight(int index) => index < child.rowHeights.length
          ? child.rowHeights[index]
          : child.children[index].blockSize;
      final rowOffsets = <double>[];
      var acc = 0.0;
      for (var i = 0; i < child.children.length; i++) {
        rowOffsets.add(acc);
        acc += rowHeight(i);
      }
      final headerCount =
          child.headerRowCount.clamp(0, child.children.length).toInt();
      final start = sub;
      final repeat = start > 0 && start >= headerCount ? headerCount : 0;
      final repeatedHeight =
          [for (var i = 0; i < repeat; i++) rowHeight(i)].fold(0.0, _add);
      final shift = rowOffsets[start] - repeatedHeight;
      final docTop = child.y + shift;
      // Break first when not even the next row (plus the repeated header)
      // fits — otherwise the forced-progress row would become a one-row
      // fragment that is then pushed to the next page anyway.
      if (out.isNotEmpty &&
          extentWith(docTop, child.y + rowOffsets[start] + rowHeight(start)) >
              pageHeight) {
        break;
      }
      var end = start + 1;
      while (end < child.children.length &&
          extentWith(docTop, child.y + rowOffsets[end] + rowHeight(end)) <=
              pageHeight) {
        end++;
      }
      final indices = [
        for (var i = 0; i < repeat; i++) i,
        for (var i = start; i < end; i++) i,
      ];
      final fragmentChildren = <LayoutBox>[];
      final fragmentHeights = <double>[];
      var y = 0.0;
      for (final i in indices) {
        fragmentChildren.add(_restackRow(child.children[i], y));
        fragmentHeights.add(rowHeight(i));
        y += rowHeight(i);
      }
      final fragmentSize = fragmentHeights.fold(0.0, _add);
      put(TableBox(
          key: '${child.key}-fragment-$start',
          inlineOffset: child.inlineOffset,
          blockOffset: child.blockOffset + shift,
          inlineSize: child.inlineSize,
          blockSize: fragmentSize,
          x: child.x,
          y: child.y + shift,
          width: child.width,
          height: fragmentSize,
          writingMode: child.writingMode,
          direction: child.direction,
          computedStyle: child.computedStyle,
          usedStyle: child.usedStyle,
          children: fragmentChildren,
          columnWidths: child.columnWidths,
          rowHeights: fragmentHeights,
          headerRowCount: repeat > 0 || start == 0 ? headerCount : 0));
      if (start == 0) started.add(ci);
      var nextTop = double.infinity;
      if (end < child.children.length) {
        final nextRepeat = end >= headerCount ? headerCount : 0;
        nextTop = child.y +
            rowOffsets[end] -
            [for (var i = 0; i < nextRepeat; i++) rowHeight(i)]
                .fold<double>(0.0, _add);
      }
      putAttached(ci, start == 0 ? double.negativeInfinity : docTop, nextTop);
      if (end < child.children.length) {
        sub = end;
        break;
      }
      ci++;
      sub = 0;
      if (breakAfter(child)) break;
      continue;
    }
    if (out.isNotEmpty && !fits) break;
    put(child);
    started.add(ci);
    putAttached(ci, double.negativeInfinity, double.infinity);
    ci++;
    sub = 0;
    if (breakAfter(child)) break;
  }
  if (sub == 0 && out.isNotEmpty) {
    // The floats visited last whose landing is at or past the next page's
    // start (the next child's top, or this page's bottom) open the next
    // page instead — unless that would leave this page empty.
    final windowEnd = math.min(ci < kids.length ? kids[ci].y : double.infinity,
        pageOrigin + pageHeight);
    var k = ci;
    while (k > at.childIndex &&
        _isFloatBox(kids[k - 1]) &&
        !attached(k - 1) &&
        kids[k - 1].y >= windowEnd - eps) {
      k--;
    }
    final evict = ci - k;
    if (evict > 0 && evict < out.length) {
      out.removeRange(out.length - evict, out.length);
      floats.removeRange(floats.length - evict, floats.length);
      started.removeRange(started.length - evict, started.length);
      ci = k;
    }
  }
  return _PageFit(out, FlowBreak(ci, sub), started, pageOrigin, floats);
}

/// The [ComputedStyle] a laid-out box carries, if any.
ComputedStyle? _styleOf(LayoutBox box) {
  final style = box.computedStyle;
  return style is ComputedStyle ? style : null;
}

/// Line-level fit of a paragraph fragment: of the [greedy] lines starting
/// at [start] that fit, how many may stay on the page (see
/// [constrainPlacedLines]); `0` = push the paragraph whole.
int _fitLines(List<LayoutBox> lines, int start, int greedy,
        {required int orphans, required int widows}) =>
    constrainPlacedLines(greedy, lines.length - start,
        orphans: orphans, widows: widows, endsWithHyphen: (i) {
      final line = lines[start + i];
      return line is LineBox && line.endsWithHyphen;
    });

/// The orphans / widows / hyphen-pair rules of TS `fitLinesInIFC` applied
/// to a greedy fit of [placed] of the [suffix] remaining lines of a
/// paragraph: at least [orphans] lines stay on this fragment, at least
/// [widows] lines carry to the next, and no break falls after a line that
/// ends a hyphenated word ([endsWithHyphen] of a suffix-relative line
/// index). Returns the number of lines to place; `0` = no valid break
/// (push the whole paragraph).
int constrainPlacedLines(int placed, int suffix,
    {required int orphans,
    required int widows,
    bool Function(int suffixIndex)? endsWithHyphen}) {
  if (placed <= 0) return 0;
  if (placed < suffix && placed < orphans) return 0;
  while (placed > 0 && placed < suffix && suffix - placed < widows) {
    placed--;
  }
  if (placed < suffix && placed < orphans) return 0;
  while (placed > 0 &&
      placed < suffix &&
      endsWithHyphen != null &&
      endsWithHyphen(placed - 1)) {
    placed--;
  }
  if (placed < suffix && placed < orphans) return 0;
  return placed;
}

/// Result of [fitLinesInIfc].
typedef FitLinesResult = ({int placedLineCount, int? resumeAtLine});

/// How many lines of a paragraph, resumed at [startLine], fit in
/// [remainingBlockSize] honoring orphans / widows / hyphen-pair back-off
/// (TS `fitLinesInIFC`). "Push the whole paragraph" is
/// `(placedLineCount: 0, resumeAtLine: startLine)`; a full fit resumes at
/// `null`.
FitLinesResult fitLinesInIfc(
  List<double> lineBlockSizes,
  List<bool>? lineEndsWithHyphen,
  int orphans,
  int widows,
  double remainingBlockSize,
  int startLine,
) {
  final suffix = math.max(0, lineBlockSizes.length - startLine);
  var used = 0.0;
  var greedy = 0;
  for (var i = 0; i < suffix; i++) {
    final h = lineBlockSizes[startLine + i];
    if (used + h > remainingBlockSize) break;
    used += h;
    greedy++;
  }
  final placed = constrainPlacedLines(greedy, suffix,
      orphans: orphans,
      widows: widows,
      endsWithHyphen: lineEndsWithHyphen == null
          ? null
          : (i) =>
              startLine + i < lineEndsWithHyphen.length &&
              lineEndsWithHyphen[startLine + i]);
  if (placed == 0) return (placedLineCount: 0, resumeAtLine: startLine);
  return (
    placedLineCount: placed,
    resumeAtLine: placed < suffix ? startLine + placed : null,
  );
}

double _add(double a, double b) => a + b;

/// [row] moved to block offset [y] inside its table fragment.
LayoutBox _restackRow(LayoutBox row, double y) {
  if (row is! TableRowBox || (row.y == y && row.blockOffset == y)) return row;
  return translateLayoutBox(row, 0, y - row.y);
}

/// Builds a stable block-to-page index from paginated layout boxes. Nested
/// table/cell/line descendants are included, allowing page cross-references
/// to resolve without coupling the render tree to pagination internals.
Map<BlockId, int> buildPageIndex(Iterable<PageBox> pages) {
  final result = <BlockId, int>{};
  void visit(LayoutBox box, int page) {
    if (box is BlockBox && box.ownerBlockId != null) {
      result.putIfAbsent(box.ownerBlockId!, () => page);
    }
    if (box is LineBox && box.ownerBlockId != null) {
      result.putIfAbsent(box.ownerBlockId!, () => page);
    }
    final children = switch (box) {
      BlockBox(:final children) ||
      TableBox(:final children) ||
      TableRowBox(:final children) ||
      TableCellBox(:final children) ||
      LineBox(:final children) =>
        children,
      _ => const <LayoutBox>[],
    };
    for (final child in children) visit(child, page);
  }

  for (final page in pages) {
    for (final child in page.children) visit(child, page.pageIndex);
    for (final slot in [page.headerSlot, page.footerSlot, page.footnoteSlot]) {
      if (slot != null) visit(slot, page.pageIndex);
    }
  }
  return result;
}

/// Paginates a block and fills a bottom slot with pre-laid footnote bodies
/// (legacy helper over already laid-out bodies; the production drivers use
/// the TS-faithful footnote pass, [paginateBlock] with a [FootnoteFlow]).
///
/// Anchors are assigned to the page containing their top-level host block.
/// Bodies that do not fit in the current slot are fragmented at child/line
/// boundaries and carried to following pages; a final continuation page is
/// created when necessary, and no body content is silently dropped.
///
/// The slot sits between the body content and the footer band, at
/// page-relative `(margins.left, pageHeight − effectiveBottomInset −
/// slotHeight)`; its bodies are stacked top-down in slot-local coordinates.
List<PageBox> paginateBlockWithFootnotes({
  required BlockBox block,
  required PrintLayoutConfig config,
  required Iterable<FootnoteAnchorRef> anchors,
  required Map<BlockId, BlockBox> bodies,
  dynamic computedStyle,
  dynamic usedStyle,
  BlockBox? headerSlot,
  BlockBox? footerSlot,
}) {
  final pages = paginateBlock(
      block: block,
      config: config,
      computedStyle: computedStyle,
      usedStyle: usedStyle,
      headerSlot: headerSlot,
      footerSlot: footerSlot);
  final assigned = <int, List<BlockId>>{};
  for (final anchor in anchors) {
    // Anchors may live below tables, embeds, or other nested layout boxes.
    // Walk each page recursively instead of checking only direct children.
    final pageIndex = anchor.blockId.value == block.key
        ? 0
        : pages.indexWhere(
            (page) => _pageContainsLayoutKey(page, anchor.blockId.value));
    if (pageIndex >= 0 && bodies.containsKey(anchor.contentBlockId)) {
      assigned.putIfAbsent(pageIndex, () => []).add(anchor.contentBlockId);
    }
  }

  // Continuation pages (beyond the body) reuse the last body page's frame.
  final frame = pages.last;
  final result = <PageBox>[];
  final carry = <BlockId>[];
  var fragmentSerial = 0;
  var pageIndex = 0;
  while (pageIndex < pages.length || carry.isNotEmpty) {
    final source = pageIndex < pages.length ? pages[pageIndex] : null;
    final topInset = (source ?? frame).effectiveTopInset;
    final bottomInset = (source ?? frame).effectiveBottomInset;
    final contentHeight =
        math.max(0.0, config.pageSize.height - topInset - bottomInset);
    final ids = <BlockId>[...carry, ...?assigned[pageIndex]];
    carry.clear();
    final slot = <LayoutBox>[];
    var usedHeight = 0.0;
    final availableHeight = source == null
        ? contentHeight
        : (contentHeight - _contentExtent(source)).clamp(0.0, contentHeight);
    for (final id in ids) {
      final body = bodies[id];
      if (body == null) continue;
      if (usedHeight + body.blockSize > availableHeight) {
        final remaining = availableHeight - usedHeight;
        final kids = body.children;
        if (kids.length > 1 && remaining > 0) {
          var split = 1;
          while (split < kids.length &&
              kids[split].y + kids[split].blockSize <= remaining) {
            split++;
          }
          if (split < kids.length) {
            final splitAt = kids[split].y;
            final first = _fragmentBlock(
                body, 0, split, splitAt, 0, '$id-prefix-${fragmentSerial++}');
            final rest = _fragmentBlock(
                body,
                split,
                kids.length,
                body.blockSize - splitAt,
                splitAt,
                '$id-rest-${fragmentSerial++}');
            final restId = BlockId(rest.key);
            bodies[restId] = rest;
            slot.add(_offsetBlock(first, usedHeight));
            usedHeight += first.blockSize;
            carry.add(restId);
            continue;
          }
        }
        carry.add(id);
        continue;
      }
      slot.add(_offsetBlock(body, usedHeight));
      usedHeight += body.blockSize;
    }
    if (source == null) {
      final footnote = _makeFootnoteSlot(
          block, config, slot, usedHeight, pageIndex, bottomInset);
      result.add(createPageBox(
          key: '${block.key}-page-$pageIndex',
          inlineSize: frame.inlineSize,
          blockSize: frame.blockSize,
          blockOffset: pageIndex * (config.pageSize.height + config.pageGap),
          writingMode: block.writingMode,
          direction: block.direction,
          containingInlineSize: config.pageSize.width,
          children: const [],
          footnoteSlot: footnote,
          headerSlot: frame.headerSlot,
          footerSlot: frame.footerSlot,
          pageIndex: pageIndex,
          computedStyle: computedStyle ?? block.computedStyle,
          usedStyle: usedStyle ?? block.usedStyle,
          effectiveTopInset: topInset,
          effectiveBottomInset: bottomInset));
    } else {
      final footnote = _makeFootnoteSlot(
          block, config, slot, usedHeight, source.pageIndex, bottomInset);
      result.add(createPageBox(
          key: source.key,
          inlineSize: source.inlineSize,
          blockSize: source.blockSize,
          blockOffset: source.blockOffset,
          writingMode: source.writingMode,
          direction: source.direction,
          containingInlineSize: config.pageSize.width,
          children: source.children,
          footnoteSlot: footnote,
          headerSlot: source.headerSlot,
          footerSlot: source.footerSlot,
          pageIndex: source.pageIndex,
          computedStyle: source.computedStyle,
          usedStyle: source.usedStyle,
          effectiveTopInset: source.effectiveTopInset,
          effectiveBottomInset: source.effectiveBottomInset));
    }
    pageIndex++;
  }
  return result;
}

bool _containsLayoutKey(LayoutBox box, String key) {
  if (box.key == key) return true;
  if (box is BlockBox && box.ownerBlockId?.value == key) return true;
  if (box is LineBox && box.ownerBlockId?.value == key) return true;
  final children = switch (box) {
    BlockBox(:final children) ||
    TableBox(:final children) ||
    TableRowBox(:final children) ||
    TableCellBox(:final children) ||
    LineBox(:final children) =>
      children,
    _ => const <LayoutBox>[],
  };
  return children.any((child) => _containsLayoutKey(child, key));
}

/// Block extent of [page]'s body content, measured from its content top
/// (`effectiveTopInset`) in page-relative coordinates.
double _contentExtent(PageBox page) {
  var extent = 0.0;
  for (final child in page.children) {
    // A legacy page may flatten the same bodies that are also exposed through
    // footnoteSlot; the named slot must not reduce the body content band.
    final namedSlots = [page.headerSlot, page.footerSlot, page.footnoteSlot];
    if (namedSlots.any((slot) =>
        slot != null &&
        slot.children.any((slotChild) => identical(slotChild, child)))) {
      continue;
    }
    final childExtent = child.y + child.blockSize - page.effectiveTopInset;
    if (childExtent > extent) extent = childExtent;
  }
  return extent;
}

bool _pageContainsLayoutKey(PageBox page, String key) {
  final seen = <LayoutBox>{};
  final candidates = <LayoutBox>[...page.children];
  candidates.addAll([
    if (page.headerSlot != null) page.headerSlot!,
    if (page.footerSlot != null) page.footerSlot!,
    if (page.footnoteSlot != null) page.footnoteSlot!,
  ]);
  return candidates.any((child) {
    if (!seen.add(child)) return false;
    return _containsLayoutKey(child, key);
  });
}

BlockBox _offsetBlock(BlockBox source, double blockOffset) =>
    translateLayoutBox(source, 0, blockOffset - source.y) as BlockBox;

/// The children `[start, end)` of [source] as a fragment of [blockSize] whose
/// children are re-based so the fragment's content starts at its own origin
/// ([origin] is the block-local offset of the fragment's first child).
BlockBox _fragmentBlock(BlockBox source, int start, int end, double blockSize,
        double origin, String key) =>
    BlockBox(
        key: key,
        inlineOffset: source.inlineOffset,
        blockOffset: source.blockOffset,
        inlineSize: source.inlineSize,
        blockSize: blockSize,
        x: source.x,
        y: source.y,
        width: source.width,
        height: blockSize,
        writingMode: source.writingMode,
        direction: source.direction,
        computedStyle: source.computedStyle,
        usedStyle: source.usedStyle,
        children: [
          for (var i = start; i < end; i++)
            translateLayoutBox(source.children[i], 0, -origin),
        ],
        ownerBlockId: source.ownerBlockId,
        metadata: source.metadata,
        relativeOffset: source.relativeOffset,
        absoluteChildren: start == 0 ? source.absoluteChildren : null);

BlockBox? _makeFootnoteSlot(
    BlockBox owner,
    PrintLayoutConfig config,
    List<LayoutBox> children,
    double height,
    int pageIndex,
    double bottomInset) {
  if (children.isEmpty) return null;
  final blockSize = height.clamp(0.0, config.pageSize.height);
  final blockOffset = config.pageSize.height - bottomInset - blockSize;
  return BlockBox(
    key: '${owner.key}-page-$pageIndex-footnote-slot',
    inlineOffset: config.margins.left,
    blockOffset: blockOffset,
    inlineSize: config.contentWidth,
    blockSize: blockSize,
    x: config.margins.left,
    y: blockOffset,
    width: config.contentWidth,
    height: blockSize,
    writingMode: owner.writingMode,
    direction: owner.direction,
    computedStyle: owner.computedStyle,
    usedStyle: owner.usedStyle,
    children: children,
  );
}

// ── Footnote slot pagination (port of TS `resolve-footnotes.ts`) ─────────────

/// Block size of the gap above the stacked footnote bodies inside a footnote
/// slot (TS `FOOTNOTE_SEPARATOR_HEIGHT`). Counted once per non-empty slot.
const double footnoteSeparatorHeight = 13;

/// Minimum body content block size a page keeps beneath its footnote slot
/// (TS `MIN_BODY_BLOCK_SIZE`).
const double footnoteMinBodyBlockSize = 16;

/// Fixed hanging indent a FRESH numbered footnote body reserves for its
/// leading number (TS `FOOTNOTE_BODY_INDENT`, = the list-item indent).
const double footnoteBodyIndent = 30;

/// Gap between a footnote body's hanging number and its text (TS
/// `FOOTNOTE_MARKER_GAP`).
const double footnoteMarkerGap = 4;

const int _maxFootnoteConvergenceIterations = 5;

/// The cascaded footnote bodies a footnote-bearing pagination lays into the
/// slots (TS `cascadedEmbedContents`).
abstract interface class FootnoteBodySource {
  /// The cascaded root style of body [contentBlockId] (its `markerText` is the
  /// rendered leading number), or `null` when the body is absent.
  ComputedStyle? styleOf(BlockId contentBlockId);

  /// Body [contentBlockId] laid out at [inlineSize], at its own origin, or
  /// `null` when absent.
  BlockBox? layout(BlockId contentBlockId, double inlineSize);
}

/// The footnote inputs of a pagination (TS `resolveFootnotes` parameters).
class FootnoteFlow {
  /// Ordered footnote anchors of the main document
  /// (`collectFootnoteAnchors`).
  final List<FootnoteAnchorRef> anchors;

  /// Index of the paginated block's top-level child hosting [hostBlockId]
  /// (directly or through a nested container), or `null` when the anchor is
  /// not in this flow.
  final int? Function(BlockId hostBlockId) topLevelIndexOf;

  final FootnoteBodySource bodies;
  final FootnoteNumberingPolicy policy;

  /// Measures the hanging number marker; markers get a zero inline size
  /// without it.
  final FieldTextMeasurer? measureMarker;

  const FootnoteFlow({
    required this.anchors,
    required this.topLevelIndexOf,
    required this.bodies,
    this.policy = defaultFootnoteNumberingPolicy,
    this.measureMarker,
  });
}

/// A footnote body carried to the next page (TS `FootnoteContinuation`):
/// [remainder] is the not-yet-placed tail of a split body, `null` for a body
/// that was deferred before it started.
class FootnoteCarry {
  final BlockId contentBlockId;
  final BlockBox? remainder;
  const FootnoteCarry(this.contentBlockId, this.remainder);
}

/// One body (or body fragment) placed in a page's footnote slot, laid out
/// at slot-local inline position, block origin `0`.
class FootnoteSlotItem {
  final BlockId contentBlockId;
  final BlockBox box;

  /// `true` on the page where the footnote STARTS (it shows its number).
  final bool isFresh;
  const FootnoteSlotItem(this.contentBlockId, this.box, this.isFresh);
}

/// One page of a footnote-aware pagination (the TS `PagePlanEntry` footnote
/// slice): the body children plus the resolved footnote slot.
class FootnotePageSlice {
  /// Page-relative body children.
  final List<LayoutBox> children;

  /// Slot items in slot order: inbound continuations, then fresh bodies.
  final List<FootnoteSlotItem> footnotes;

  /// Reserved slot block size (`0` = no slot), including
  /// [footnoteSeparatorHeight].
  final double footnoteSlotHeight;

  /// Fresh bodies that START on this page (TS `footnoteContentBlockIds`).
  final List<BlockId> footnoteContentBlockIds;

  /// Bodies continued from the previous page (TS `footnoteContinuation`).
  final List<BlockId> footnoteContinuation;

  /// Top-level child indexes whose first fragment is on this page.
  final List<int> startedChildren;

  const FootnotePageSlice({
    required this.children,
    this.footnotes = const [],
    this.footnoteSlotHeight = 0,
    this.footnoteContentBlockIds = const [],
    this.footnoteContinuation = const [],
    this.startedChildren = const [],
  });
}

/// Result of [sweepFootnotePages].
class FootnoteSweep {
  final List<FootnotePageSlice> pages;

  /// Carries still pending after the last page (only when not drained).
  final List<FootnoteCarry> outbound;

  /// Footnote body → 0-based (sweep-local) page its anchor block starts on
  /// (TS `footnoteAnchorPageAssignment`).
  final Map<BlockId, int> anchorPages;

  const FootnoteSweep(this.pages, this.outbound, this.anchorPages);
}

/// The footnote layout pass (TS `resolveFootnotes` + `computeSlotLayout`):
/// paginates [block]'s children like [paginateBlock], reserving on each page
/// a bottom slot for the footnotes whose anchor blocks START there, so the
/// page's body area shrinks by the slot (convergence: slot ⇄ which blocks
/// fit; a self-evicting anchor block travels with its footnote — the atomic
/// block rule). A body that does not fit splits at a line boundary and its
/// tail carries to the next page's slot top, re-laid out at the full slot
/// width; when the body flow ends with carries pending, continuation-only
/// pages drain them (unless [drain] is `false`, in which case they are
/// returned in [FootnoteSweep.outbound]).
///
/// [inbound] seeds the first page's continuations (a previous section's
/// carries).
FootnoteSweep sweepFootnotePages({
  required BlockBox block,
  required PrintLayoutConfig config,
  required double topInset,
  required double bottomInset,
  required FootnoteFlow flow,
  List<FootnoteCarry> inbound = const [],
  bool drain = true,
}) =>
    _sweepFootnotes(
      _SingleColumnFlow(block, config.margins.left, topInset),
      config: config,
      topInset: topInset,
      bottomInset: bottomInset,
      direction: block.direction,
      flow: flow,
      inbound: inbound,
      drain: drain,
    );

/// The footnote layout pass over a MULTI-COLUMN section (TS
/// `resolveFootnotes` multicol branch, `fitBody` → `fitColumnsOnPage`):
/// [boxes] are the section's top-level flow boxes laid out at the column
/// track width. Each page distributes the flow across the columns at the
/// slot-reduced height — the footnote slot spans the full page content width
/// below the columns — and the section's FINAL page balances its columns at
/// that height (`column-fill: balance`) when [balanceLastPage] is set.
///
/// Each page's body child is one [MultiColumnBox] at the page-relative
/// content origin; continuation-only pages carry no body child. Anchors map
/// to [boxes] indexes through [FootnoteFlow.topLevelIndexOf]; [inbound] /
/// [drain] / [FootnoteSweep.outbound] behave as in [sweepFootnotePages].
FootnoteSweep sweepMultiColumnFootnotePages({
  required List<LayoutBox> boxes,
  required PrintLayoutConfig config,
  required double topInset,
  required double bottomInset,
  required ColumnConfig columnConfig,
  required FootnoteFlow flow,
  List<FootnoteCarry> inbound = const [],
  bool drain = true,
  bool balanceLastPage = true,
  String keyPrefix = 'multicol',
  WritingMode writingMode = WritingMode.horizontalTb,
  Direction direction = Direction.ltr,
  dynamic computedStyle,
}) =>
    _sweepFootnotes(
      _MultiColumnFlow(
        boxes: boxes,
        contentLeft: config.margins.left,
        top: topInset,
        contentInlineSize: config.contentWidth,
        columnConfig: columnConfig,
        balanceLastPage: balanceLastPage,
        keyPrefix: keyPrefix,
        writingMode: writingMode,
        direction: direction,
        computedStyle: computedStyle,
      ),
      config: config,
      topInset: topInset,
      bottomInset: bottomInset,
      direction: direction,
      flow: flow,
      inbound: inbound,
      drain: drain,
    );

/// One page's body fit of a footnote-bearing flow.
class _FlowPageFit<C> {
  /// Page-relative body children.
  final List<LayoutBox> children;

  /// Where the next page resumes.
  final C next;

  /// Top-level child indexes whose FIRST fragment is placed on this page.
  final List<int> started;
  const _FlowPageFit(this.children, this.next, this.started);
}

/// The body fitter of a footnote sweep (TS `fitBody`): single-column
/// ([_SingleColumnFlow], TS `fitOnePage`) or multi-column
/// ([_MultiColumnFlow], TS `fitColumnsOnPage`). [C] is the resume cursor.
abstract class _BodyFlow<C> {
  /// Number of top-level children.
  int get length;

  /// Cursor at the start of the flow.
  C get start;

  /// First top-level child index not fully placed ([length] at the end).
  int childIndexOf(C at);

  /// Whether the child at [childIndexOf] was already started (a fragment
  /// continues on the next page).
  bool resumesInside(C at);

  /// Fits sweep page [pageIndex] at body [height], capped before top-level
  /// child [cap] (never emptying the page).
  _FlowPageFit<C> fit(C at, double height, int? cap, int pageIndex);
}

class _SingleColumnFlow implements _BodyFlow<FlowBreak> {
  final BlockBox block;
  final double contentLeft;
  final double top;
  const _SingleColumnFlow(this.block, this.contentLeft, this.top);

  @override
  int get length => block.children.length;

  @override
  FlowBreak get start => const FlowBreak(0);

  @override
  int childIndexOf(FlowBreak at) => at.childIndex;

  @override
  bool resumesInside(FlowBreak at) => at.fragmentStart > 0;

  @override
  _FlowPageFit<FlowBreak> fit(
      FlowBreak at, double height, int? cap, int pageIndex) {
    final fit = _fitPage(block, at, height, contentLeft, top, stopBefore: cap);
    return _FlowPageFit(fit.children, fit.next, fit.started);
  }
}

/// Multi-column resume cursor (TS `ColumnBreakToken`): the boxes still to
/// distribute (the first possibly a split tail), their top-level indexes,
/// and whether the first one was already started.
class _ColumnCursor {
  final List<LayoutBox> queue;
  final List<int> indexes;
  final bool continues;
  const _ColumnCursor(this.queue, this.indexes, this.continues);
}

class _MultiColumnFlow implements _BodyFlow<_ColumnCursor> {
  final List<LayoutBox> boxes;
  final double contentLeft;
  final double top;
  final double contentInlineSize;
  final ColumnConfig columnConfig;
  final bool balanceLastPage;
  final String keyPrefix;
  final WritingMode writingMode;
  final Direction direction;
  final dynamic computedStyle;

  const _MultiColumnFlow({
    required this.boxes,
    required this.contentLeft,
    required this.top,
    required this.contentInlineSize,
    required this.columnConfig,
    required this.balanceLastPage,
    required this.keyPrefix,
    required this.writingMode,
    required this.direction,
    this.computedStyle,
  });

  @override
  int get length => boxes.length;

  @override
  _ColumnCursor get start =>
      _ColumnCursor(boxes, [for (var i = 0; i < boxes.length; i++) i], false);

  @override
  int childIndexOf(_ColumnCursor at) =>
      at.indexes.isEmpty ? boxes.length : at.indexes.first;

  @override
  bool resumesInside(_ColumnCursor at) => at.continues;

  @override
  _FlowPageFit<_ColumnCursor> fit(
      _ColumnCursor at, double height, int? cap, int pageIndex) {
    if (at.queue.isEmpty) return _FlowPageFit(const [], at, const []);
    final count = columnConfig.columnCount < 1 ? 1 : columnConfig.columnCount;
    // TS `fitColumnsOnPage` `effectiveEnd`: a cap only binds past the
    // page's first child.
    var take = at.queue.length;
    if (cap != null && cap > childIndexOf(at)) {
      take = 0;
      while (take < at.indexes.length && at.indexes[take] < cap) {
        take++;
      }
    }
    final head = at.queue.sublist(0, take);
    var fit =
        fitColumnsOnPage(boxes: head, columnHeight: height, columnCount: count);
    // The section's final page (everything left fits, no footnote cap)
    // balances its columns at the (slot-reduced) height; balance only
    // redistributes, so the placed set is unchanged.
    if (!fit.hasOverflow &&
        take == at.queue.length &&
        balanceLastPage &&
        count > 1) {
      final balanced = balanceColumnHeight(
          boxes: head, columnCount: count, maxColumnHeight: height);
      fit = fitColumnsOnPage(
          boxes: head, columnHeight: balanced, columnCount: count);
    }
    // The overflow is the unplaced suffix of `head`, its first entry
    // possibly replaced by the split tail of a partially placed box.
    final left = fit.overflow.length;
    final firstLeft = head.length - left;
    final partial = left > 0 && !identical(fit.overflow.first, head[firstLeft]);
    final placedEnd = partial ? firstLeft + 1 : firstLeft;
    final started = [
      for (var i = at.continues ? 1 : 0; i < placedEnd; i++) at.indexes[i],
    ];
    final mc = buildMultiColumnPageBox(
      fit: fit,
      contentInlineSize: contentInlineSize,
      pageContentHeight: height,
      columnConfig: columnConfig,
      key: '$keyPrefix-p$pageIndex',
      writingMode: writingMode,
      direction: direction,
      computedStyle: computedStyle,
    );
    return _FlowPageFit(
      [translateLayoutBox(mc, contentLeft, top)],
      _ColumnCursor(
        [...fit.overflow, ...at.queue.sublist(take)],
        at.indexes.sublist(firstLeft),
        partial,
      ),
      started,
    );
  }
}

FootnoteSweep _sweepFootnotes<C>(
  _BodyFlow<C> body, {
  required PrintLayoutConfig config,
  required double topInset,
  required double bottomInset,
  required Direction direction,
  required FootnoteFlow flow,
  required List<FootnoteCarry> inbound,
  required bool drain,
}) {
  final n = body.length;
  final contentHeight =
      math.max(0.0, config.pageSize.height - topInset - bottomInset);
  final contentWidth = config.contentWidth;
  final rtl = direction == Direction.rtl;

  // Anchors of this flow, in document order, with their top-level index.
  final anchorIndex = <({BlockId id, int index})>[];
  for (final a in flow.anchors) {
    final index = flow.topLevelIndexOf(a.blockId);
    if (index == null || index < 0 || index >= n) continue;
    anchorIndex.add((id: a.contentBlockId, index: index));
  }

  final layoutCache = <(BlockId, bool), BlockBox?>{};
  BlockBox? layBody(BlockId id, bool fresh) =>
      layoutCache.putIfAbsent((id, fresh), () {
        final gutter = _footnoteGutter(flow.bodies.styleOf(id), fresh);
        final laid =
            flow.bodies.layout(id, math.max(0.0, contentWidth - gutter));
        if (laid == null) return null;
        final dx = rtl ? 0.0 : gutter;
        return translateLayoutBox(laid, dx - laid.x, -laid.y) as BlockBox;
      });

  List<BlockId> collect(Iterable<int> started) {
    final set = started.toSet();
    final out = <BlockId>[];
    for (final a in anchorIndex) {
      if (set.contains(a.index) && !out.contains(a.id)) out.add(a.id);
    }
    return out;
  }

  final pages = <FootnotePageSlice>[];
  final anchorPages = <BlockId, int>{};
  var at = body.start;
  var carries = inbound;
  // Defensive page bound: every page places body content or drains at least
  // one footnote line (forced on continuation-only pages).
  var bodyHeight = 0.0;
  for (final a in anchorIndex) {
    bodyHeight += layBody(a.id, true)?.blockSize ?? 0;
  }
  for (final c in inbound) {
    bodyHeight += c.remainder?.blockSize ??
        layBody(c.contentBlockId, false)?.blockSize ??
        0;
  }
  final maxPages = n * 2 + bodyHeight.ceil() + 2;

  while (pages.length <= maxPages) {
    final atEnd = body.childIndexOf(at) >= n;
    if (atEnd && (carries.isEmpty || !drain) && pages.isNotEmpty) break;

    _SlotLayout slotFor(List<BlockId> fresh) =>
        _computeSlotLayout(carries, fresh, layBody, contentHeight,
            force: atEnd);
    final pageIndex = pages.length;
    _FlowPageFit<C> fitAt(double height, int? cap) =>
        body.fit(at, height, cap, pageIndex);

    // Seed the candidate set from a no-slot fit, then iterate
    // collect → slot → re-fit → re-collect until the assigned set is stable.
    var fit = fitAt(contentHeight, null);
    var ids = collect(fit.started);
    late _SlotLayout slot;
    int? footnoteCap;
    final seen = <String>[];
    for (var iter = 0; iter < _maxFootnoteConvergenceIterations; iter++) {
      slot = slotFor(ids);
      fit = fitAt(contentHeight - slot.height, footnoteCap);
      final recollected = collect(fit.started);
      if (_sameIds(recollected, ids)) break;
      final key = recollected.map((id) => id.value).join('|');
      if (seen.contains(key)) {
        // Self-eviction 2-cycle: cap the page before the first anchor block
        // the slot-reduced fit cannot place, so it moves forward together
        // with its footnote.
        final placed = fit.started.toSet();
        final union = {...ids, ...recollected};
        final first = body.childIndexOf(at);
        int? contested;
        for (final a in anchorIndex) {
          if (!union.contains(a.id) || placed.contains(a.index)) continue;
          if (a.index > first && (contested == null || a.index < contested)) {
            contested = a.index;
          }
        }
        if (contested != null &&
            (footnoteCap == null || contested < footnoteCap)) {
          footnoteCap = contested;
          final from = body.resumesInside(at) ? first + 1 : first;
          ids = collect([for (var i = from; i < contested; i++) i]);
          slot = slotFor(ids);
          fit = fitAt(contentHeight - slot.height, footnoteCap);
        }
        break;
      }
      seen.add(key);
      ids = recollected;
    }

    for (final a in anchorIndex) {
      if (fit.started.contains(a.index)) {
        anchorPages.putIfAbsent(a.id, () => pages.length);
      }
    }
    pages.add(FootnotePageSlice(
      children: fit.children,
      footnotes: slot.items,
      footnoteSlotHeight: slot.height,
      footnoteContentBlockIds: slot.freshStarted,
      footnoteContinuation: [for (final c in carries) c.contentBlockId],
      startedChildren: fit.started,
    ));
    carries = slot.outbound;
    at = fit.next;
    if (body.childIndexOf(at) >= n && (carries.isEmpty || !drain)) break;
  }
  return FootnoteSweep(
      pages, body.childIndexOf(at) >= n ? carries : const [], anchorPages);
}

double _footnoteGutter(ComputedStyle? style, bool fresh) {
  final marker = style?.markerText;
  return fresh && marker != null && marker.isNotEmpty ? footnoteBodyIndent : 0;
}

bool _sameIds(List<BlockId> a, List<BlockId> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _SlotLayout {
  final double height;
  final List<FootnoteSlotItem> items;
  final List<BlockId> freshStarted;
  final List<FootnoteCarry> outbound;
  const _SlotLayout(this.height, this.items, this.freshStarted, this.outbound);
}

/// Greedy fill + split + carry-all-overflow of ONE page's footnote slot (TS
/// `computeSlotLayout`): the inbound carries, then the page's fresh bodies,
/// bounded by `pageContentHeight − MIN_BODY − SEPARATOR`. The overflowing
/// body splits at a line boundary; everything after it carries unchanged.
/// [force] places at least one line (a continuation-only page must drain).
_SlotLayout _computeSlotLayout(
  List<FootnoteCarry> inbound,
  List<BlockId> fresh,
  BlockBox? Function(BlockId id, bool fresh) layBody,
  double pageContentHeight, {
  bool force = false,
}) {
  final work = <(BlockId, BlockBox?, bool)>[
    for (final c in inbound) (c.contentBlockId, c.remainder, false),
    for (final id in fresh) (id, null, true),
  ];
  final maxSlot = math.max(0.0,
      pageContentHeight - footnoteMinBodyBlockSize - footnoteSeparatorHeight);
  var remaining = maxSlot;
  final items = <FootnoteSlotItem>[];
  final started = <BlockId>[];
  final outbound = <FootnoteCarry>[];
  var overflowed = false;
  for (final (id, remainder, isFresh) in work) {
    if (overflowed) {
      outbound.add(FootnoteCarry(id, remainder));
      continue;
    }
    final box = remainder ?? layBody(id, isFresh);
    if (box == null) continue;
    final split =
        _splitFootnoteBody(box, remaining, force: force && items.isEmpty);
    final head = split.head;
    if (head == null ||
        (head.blockSize > remaining && !(force && items.isEmpty))) {
      outbound.add(FootnoteCarry(id, remainder));
      overflowed = true;
      continue;
    }
    items.add(FootnoteSlotItem(id, head, isFresh));
    if (isFresh) started.add(id);
    remaining -= head.blockSize;
    var tail = split.tail;
    if (tail != null) {
      if (isFresh) {
        // A continuation repeats no number: no marker gutter, so the tail is
        // re-laid out at the FULL slot width (TS lays a continuation with
        // `fullWidthCtx`), resuming where the narrowed head stopped.
        final full = layBody(id, false);
        if (full != null && full.inlineSize != box.inlineSize) {
          tail = _continuationAtFullWidth(full, box, split.resume!) ??
              translateLayoutBox(tail, -tail.x, 0) as BlockBox;
        }
      }
      outbound.add(FootnoteCarry(id, tail));
      overflowed = true;
    }
  }
  if (items.isEmpty) return _SlotLayout(0, const [], started, outbound);
  var sum = 0.0;
  for (final item in items) {
    sum += item.box.blockSize;
  }
  return _SlotLayout(sum + footnoteSeparatorHeight, items, started, outbound);
}

/// Where a split footnote body resumes (the Dart slice of TS
/// `BlockBreakToken`): the child [index] the tail starts at and, when that
/// child itself split, its [inner] resume point.
class _BodyResume {
  final int index;
  final _BodyResume? inner;
  const _BodyResume(this.index, [this.inner]);
}

/// Split [box] (block origin `0`) so its head fits [available]: whole
/// children that fit stay in the head and the first overflowing nested block
/// is split recursively at a line boundary. The tail is re-based to start at
/// its own origin; [resume] locates it in [box]. A `null` head means nothing
/// fits; [force] places at least the first leaf.
({BlockBox? head, BlockBox? tail, double consumed, _BodyResume? resume})
    _splitFootnoteBody(BlockBox box, double available, {bool force = false}) {
  if (box.blockSize <= available) {
    return (head: box, tail: null, consumed: box.blockSize, resume: null);
  }
  final kids = box.children;
  final headKids = <LayoutBox>[];
  LayoutBox? splitTail;
  _BodyResume? innerResume;
  var i = 0;
  var cut = 0.0;
  for (; i < kids.length; i++) {
    final k = kids[i];
    if (k.y + k.blockSize <= available) {
      headKids.add(k);
      continue;
    }
    if (k is BlockBox && k.children.isNotEmpty) {
      final inner = _splitFootnoteBody(
          translateLayoutBox(k, 0, -k.y) as BlockBox, available - k.y,
          force: force && headKids.isEmpty);
      if (inner.head != null) {
        headKids.add(translateLayoutBox(inner.head!, 0, k.y));
        if (inner.tail != null) {
          splitTail = inner.tail;
          innerResume = inner.resume;
          cut = k.y + inner.consumed;
        }
        i++;
        break;
      }
    }
    if (force && headKids.isEmpty) {
      headKids.add(k);
      i++;
    }
    break;
  }
  if (headKids.isEmpty) {
    return (head: null, tail: box, consumed: 0.0, resume: null);
  }
  final rest = kids.sublist(i);
  if (splitTail == null && rest.isEmpty) {
    return (head: box, tail: null, consumed: box.blockSize, resume: null);
  }
  var headSize = 0.0;
  for (final k in headKids) {
    headSize = math.max(headSize, k.y + k.blockSize);
  }
  // The tail starts at the split point: the split child's tail at 0, the
  // following children shifted up by the consumed extent.
  final shift = splitTail != null ? cut : rest.first.y;
  final tailKids = <LayoutBox>[
    if (splitTail != null) splitTail,
    for (final k in rest) translateLayoutBox(k, 0, -shift),
  ];
  return (
    head: _withChildren(box, headKids, headSize),
    tail: _withChildren(box, tailKids, math.max(0.0, box.blockSize - shift)),
    consumed: shift,
    resume:
        splitTail != null ? _BodyResume(i - 1, innerResume) : _BodyResume(i),
  );
}

/// The continuation of a footnote body split at [at] in its gutter-narrowed
/// layout [narrow], rebuilt from its full-width layout [full] (TS re-lays a
/// continuation at the full slot width): every block after the split point
/// comes from [full]; the remaining lines of a paragraph split mid-way keep
/// their wrap (line boxes do not correspond across widths, so no text is
/// skipped or repeated) and move to the full-width box. Block origin `0`;
/// `null` when the two layouts' block structures disagree.
BlockBox? _continuationAtFullWidth(
    BlockBox full, BlockBox narrow, _BodyResume at) {
  final fk = full.children;
  final nk = narrow.children;
  if (at.index >= nk.length) return null;
  if (nk[at.index] is LineBox) {
    // Inside a paragraph: its remaining lines, re-based to the top and
    // re-aligned to the wider inline end in RTL.
    final origin = nk[at.index].y;
    final dx = narrow.direction == Direction.rtl
        ? full.inlineSize - narrow.inlineSize
        : 0.0;
    return _withChildren(
        translateLayoutBox(full, 0, -full.y) as BlockBox,
        [
          for (var i = at.index; i < nk.length; i++)
            translateLayoutBox(nk[i], dx, -origin),
        ],
        math.max(0.0, narrow.blockSize - origin));
  }
  if (fk.length != nk.length) return null;
  final kids = <LayoutBox>[];
  double shift;
  var from = at.index;
  final inner = at.inner;
  if (inner != null) {
    final f = fk[at.index];
    final n = nk[at.index];
    if (f is! BlockBox || n is! BlockBox) return null;
    final head = _continuationAtFullWidth(f, n, inner);
    if (head == null) return null;
    kids.add(translateLayoutBox(head, 0, -head.y));
    shift = head.blockSize - (f.y + f.blockSize);
    from = at.index + 1;
  } else {
    shift = -fk[at.index].y;
  }
  for (var i = from; i < fk.length; i++) {
    kids.add(translateLayoutBox(fk[i], 0, shift));
  }
  return _withChildren(translateLayoutBox(full, 0, -full.y) as BlockBox, kids,
      math.max(0.0, full.blockSize + shift));
}

BlockBox _withChildren(BlockBox box, List<LayoutBox> children, double size) =>
    BlockBox(
        key: box.key,
        inlineOffset: box.inlineOffset,
        blockOffset: box.blockOffset,
        inlineSize: box.inlineSize,
        blockSize: size,
        x: box.x,
        y: box.y,
        width: box.width,
        height: size,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: children,
        ownerBlockId: box.ownerBlockId,
        metadata: box.metadata,
        relativeOffset: box.relativeOffset,
        absoluteChildren: box.absoluteChildren);

/// Footnote BODY marker texts by body id under [policy] (TS
/// `footnoteNumbers` + the list-style suffix: `"1."`, symbols bare);
/// `restart-per-page` restarts per [anchorPages] (body → anchor page).
Map<BlockId, String> footnoteMarkerTexts(List<FootnoteAnchorRef> anchors,
    FootnoteNumberingPolicy policy, Map<BlockId, int> anchorPages) {
  if (anchors.isEmpty) return const {};
  final numbers = footnoteNumbers(anchors, policy,
      pageAssignment: policy.reset == 'restart-per-page'
          ? {
              for (final a in anchors)
                a.contentBlockId: anchorPages[a.contentBlockId] ?? 0
            }
          : null);
  final suffix = policy.format == 'symbol' ? '' : '.';
  return {
    for (final e in numbers.entries) e.key: '${e.value.formatted}$suffix',
  };
}

/// Materialize a page's footnote slot (TS `materializePage` footnote slot):
/// a [BlockBox] keyed `footnote-slot-<pageIndex>` at page-relative
/// `(margins.left, pageHeight − bottomInset − slotHeight)`, its bodies
/// stacked below the [footnoteSeparatorHeight] gap and each FRESH numbered
/// body preceded by a hanging [MarkerBox] in its gutter. `null` when the
/// slice reserves no slot.
BlockBox? buildFootnoteSlot({
  required FootnotePageSlice slice,
  required PrintLayoutConfig config,
  required double bottomInset,
  required int pageIndex,
  required WritingMode writingMode,
  required Direction direction,
  dynamic computedStyle,
  String? Function(BlockId contentBlockId)? markerTextOf,
  ComputedStyle? Function(BlockId contentBlockId)? styleOf,
  FieldTextMeasurer? measureMarker,
}) {
  final height = slice.footnoteSlotHeight;
  if (height <= 0) return null;
  final width = config.contentWidth;
  final children = <LayoutBox>[];
  var cursor = footnoteSeparatorHeight;
  for (final item in slice.footnotes) {
    final placed = translateLayoutBox(item.box, 0, cursor - item.box.y);
    children.add(placed);
    final style = styleOf?.call(item.contentBlockId);
    if (item.isFresh && _footnoteGutter(style, true) > 0) {
      final text =
          markerTextOf?.call(item.contentBlockId) ?? style!.markerText!;
      final markerWidth = measureMarker?.call(text, style!) ?? 0.0;
      final line = _firstLine(placed);
      final markerX = direction == Direction.rtl
          ? width - footnoteBodyIndent + footnoteMarkerGap
          : footnoteBodyIndent - markerWidth - footnoteMarkerGap;
      final markerY = line?.y ?? placed.y;
      final markerH = line?.size ?? 16.0;
      children.add(MarkerBox(
          key: '${item.contentBlockId.value}-marker',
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
          text: text));
    }
    cursor += item.box.blockSize;
  }
  final y = config.pageSize.height - bottomInset - height;
  return BlockBox(
    key: 'footnote-slot-$pageIndex',
    inlineOffset: config.margins.left,
    blockOffset: y,
    inlineSize: width,
    blockSize: height,
    x: config.margins.left,
    y: y,
    width: width,
    height: height,
    writingMode: writingMode,
    direction: direction,
    computedStyle: computedStyle,
    children: children,
  );
}

/// Slot-local block offset and size of [box]'s first line (descending the
/// first-child chain), or `null` when it has none.
({double y, double size})? _firstLine(LayoutBox box) {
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

/// [FootnoteBodySource] over the RENDERED (uncascaded) footnote bodies of a
/// [RenderOutput.embedContents]: each body is cascaded on first use and laid
/// out through [layoutTemplateRenderNode].
class RenderedFootnoteBodies implements FootnoteBodySource {
  final Map<BlockId, RenderNode> rendered;
  final TextShaper shaper;
  final ComputedStyle fallbackStyle;
  final Hyphenator? hyphenator;
  final Map<BlockId, RenderNode?> _cascaded = {};

  RenderedFootnoteBodies({
    required this.rendered,
    required this.shaper,
    required this.fallbackStyle,
    this.hyphenator,
  });

  RenderNode? _node(BlockId id) => _cascaded.putIfAbsent(id, () {
        final node = rendered[id];
        return node == null ? null : cascadePass(node);
      });

  @override
  ComputedStyle? styleOf(BlockId contentBlockId) {
    final node = _node(contentBlockId);
    return node is ElementBox ? node.computedStyle ?? fallbackStyle : null;
  }

  @override
  BlockBox? layout(BlockId contentBlockId, double inlineSize) {
    final node = _node(contentBlockId);
    if (node == null) return null;
    return layoutTemplateRenderNode(
        root: node,
        shaper: shaper,
        inlineSize: inlineSize,
        fallbackStyle: fallbackStyle,
        hyphenator: hyphenator);
  }
}

/// Resolves an anchor host to the index of its top-level flow block:
/// [indexByKey] maps top-level block keys to their index; nested hosts
/// (table-cell paragraphs) climb [parentOf] to the nearest indexed ancestor.
int? Function(BlockId hostBlockId) topLevelIndexResolver(
        Map<String, int> indexByKey, BlockId? Function(BlockId id) parentOf) =>
    (BlockId hostBlockId) {
      BlockId? id = hostBlockId;
      var steps = 0;
      while (id != null && steps++ < 1024) {
        final index = indexByKey[id.value];
        if (index != null) return index;
        id = parentOf(id);
      }
      return null;
    };
