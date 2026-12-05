library;

import 'dart:math' as math;

import 'layout_box.dart';
import 'page_box.dart';
import 'page_config.dart';
import 'field_convergence.dart';
import 'layout_field_convergence.dart' show LazyPageSpanIndex;
import 'page_of_field_target.dart' show pageSpanIndexFromPages;
import 'substitute_layout_fields.dart';
import 'template_layout.dart';
import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../render/render.dart';
import '../../components/component_registry.dart';
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../footnotes/types.dart';
import '../../state/block_id.dart';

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
}) {
  BlockBox? Function(int, int)? factory(BlockId? id) => id == null
      ? null
      : (page, count) => layoutTemplateRenderNode(
          root: renderTemplateBody(state, id, registry,
                  pageNumber: page, pageCount: count)
              .root,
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
        bottomInset: bottom);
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
/// gaps, side-by-side floats) is preserved. Blocks taller than a page are
/// fragmented at child (line) boundaries and tables at row boundaries; a
/// fragment's children are re-based so they start at the fragment's origin.
List<PageBox> paginateBlock(
    {required BlockBox block,
    required PrintLayoutConfig config,
    dynamic computedStyle,
    dynamic usedStyle,
    BlockBox? headerSlot,
    BlockBox? footerSlot,
    double? topInset,
    double? bottomInset}) {
  final effectiveTop =
      math.max(topInset ?? config.margins.top, headerSlot?.blockSize ?? 0.0);
  final effectiveBottom = math.max(
      bottomInset ?? config.margins.bottom, footerSlot?.blockSize ?? 0.0);
  final placedHeader = placeHeaderSlot(headerSlot, config);
  final placedFooter = placeFooterSlot(footerSlot, config, effectiveBottom);
  final pageHeight =
      math.max(0.0, config.pageSize.height - effectiveTop - effectiveBottom);
  final contentLeft = config.margins.left;

  final pages = <PageBox>[];
  var pageChildren = <LayoutBox>[];
  // Document-flow block offset mapped to the content top of the current page.
  var pageOrigin = 0.0;
  var pageIndex = 0;
  void flush() {
    pages.add(createPageBox(
        key: '${block.key}-page-$pageIndex',
        inlineSize: config.pageSize.width,
        blockSize: config.pageSize.height,
        blockOffset: pageIndex * (config.pageSize.height + config.pageGap),
        writingMode: block.writingMode,
        direction: block.direction,
        containingInlineSize: config.pageSize.width,
        children: pageChildren,
        pageIndex: pageIndex,
        computedStyle: computedStyle ?? block.computedStyle,
        usedStyle: usedStyle ?? block.usedStyle,
        headerSlot: placedHeader,
        footerSlot: placedFooter,
        effectiveTopInset: effectiveTop,
        effectiveBottomInset: effectiveBottom));
    pageIndex++;
    pageChildren = <LayoutBox>[];
  }

  // Extent the current page would use if content reaching [docBottom] (a
  // document-flow offset) were added; a fresh page starts at [docTop].
  double extentWith(double docTop, double docBottom) =>
      pageChildren.isEmpty ? docBottom - docTop : docBottom - pageOrigin;

  // Places [box] (document-flow coordinates) on the current page.
  void put(LayoutBox box) {
    if (pageChildren.isEmpty) pageOrigin = box.y;
    pageChildren
        .add(translateLayoutBox(box, contentLeft, effectiveTop - pageOrigin));
  }

  void addBlockFragments(BlockBox child) {
    final kids = child.children;
    final n = kids.length;
    var start = 0;
    while (start < n) {
      final origin = start == 0 ? 0.0 : kids[start].y;
      double bottomAt(int end) => end == n
          ? child.blockSize
          : kids[end - 1].y + kids[end - 1].blockSize;
      // Move to a fresh page first when not even the next child fits in what
      // is left of this one.
      if (pageChildren.isNotEmpty &&
          extentWith(child.y + origin, child.y + bottomAt(start + 1)) >
              pageHeight) {
        flush();
      }
      var end = start + 1;
      while (end < n &&
          extentWith(child.y + origin, child.y + bottomAt(end + 1)) <=
              pageHeight) {
        end++;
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
              translateLayoutBox(kids[i], 0, -origin),
          ],
          ownerBlockId: child.ownerBlockId));
      start = end;
    }
  }

  // Fragment tables at row boundaries when a table crosses a page. Each
  // fragment re-stacks its rows from 0 (repeated header rows first, then the
  // body rows it carries); cells stay row-relative. In document-flow terms a
  // fragment sits where its first body row sat in the unfragmented table,
  // minus the repeated header band.
  void addTableFragments(TableBox child) {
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
    var start = 0;
    while (start < child.children.length) {
      final repeat = start > 0 && start >= headerCount ? headerCount : 0;
      final repeatedHeight =
          [for (var i = 0; i < repeat; i++) rowHeight(i)].fold(0.0, _add);
      final shift = rowOffsets[start] - repeatedHeight;
      final docTop = child.y + shift;
      // Move to a fresh page first when not even the next row (plus the
      // repeated header) fits in what is left of this one — otherwise the
      // forced-progress row would become a one-row fragment that is then
      // pushed to the next page anyway.
      if (pageChildren.isNotEmpty &&
          extentWith(docTop, child.y + rowOffsets[start] + rowHeight(start)) >
              pageHeight) {
        flush();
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
      start = end;
    }
  }

  void addChild(LayoutBox child) {
    if (child is BlockBox &&
        child.children.length > 1 &&
        child.blockSize > pageHeight) {
      addBlockFragments(child);
      return;
    }
    if (child is TableBox && child.children.length > 1) {
      addTableFragments(child);
      return;
    }
    if (pageChildren.isNotEmpty &&
        extentWith(child.y, child.y + child.blockSize) > pageHeight) {
      flush();
    }
    put(child);
  }

  for (final child in block.children) {
    addChild(child);
  }
  if (pageChildren.isNotEmpty || pages.isEmpty) flush();
  return pages;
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

/// Paginates a block and reserves a bottom slot for its footnote bodies.
///
/// Anchors are assigned to the page containing their top-level host block.
/// Bodies that do not fit in the current slot are fragmented at child/line
/// boundaries and carried to following pages; a final continuation page is
/// created when necessary, and no body content is silently dropped.
/// Paginates a block and reserves a bottom slot for its footnote bodies.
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
        ownerBlockId: source.ownerBlockId);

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
