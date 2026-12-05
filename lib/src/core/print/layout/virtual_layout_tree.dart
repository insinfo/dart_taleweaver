/// Virtualized lazy/cached page tree over [SectionPlan]s and [LayoutDriver].
///
/// Port of `packages/print/src/layout/virtual-layout-tree.ts`.
library;

import '../../editor/block_parent_lookup.dart';
import '../../render/render.dart';
import '../../render/render_node.dart';
import '../../render/render_pipeline.dart';
import '../../state/block_id.dart';
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import 'bfc.dart';
import 'block_margins.dart';
import 'collect_page_fields.dart';
import 'column_fit.dart';
import 'layout_box.dart';
import 'layout_driver.dart';
import 'layout_field_convergence.dart';
import 'page_box.dart';
import 'page_of_field_target.dart';
import 'pagination.dart';
import 'resolve_page_fields.dart';
import 'section_column_config.dart';
import 'section_plan.dart';
import 'substitute_layout_fields.dart';
import 'template_layout.dart';

class _PageSlicePlan {
  final int pageIndex;
  final int sectionIndex;
  final SectionPlan section;
  final double blockOffset;
  final List<LayoutBox> children;
  final Set<BlockId> ownerBlockIds;
  final ComputedStyle rootStyle;

  /// Effective top/bottom insets of the page (TS `effectiveTopInset` /
  /// `effectiveBottomInset`): the section margins grown to the section's
  /// header/footer natural height.
  final double topInset;
  final double bottomInset;

  const _PageSlicePlan({
    required this.pageIndex,
    required this.sectionIndex,
    required this.section,
    required this.blockOffset,
    required this.children,
    required this.ownerBlockIds,
    required this.rootStyle,
    required this.topInset,
    required this.bottomInset,
  });
}

/// Lazy, cached page tree over [SectionPlan] + [LayoutDriver].
///
/// Pages are materialized on demand via [getPage] and cached by page index.
/// Calling [invalidateDirty] evicts only the cached pages whose blocks were
/// touched by `dirtyIds`, keeping unaffected pages warm.
class VirtualLayoutTree {
  final LayoutDriver driver;
  final ColumnConfig defaultColumns;
  final bool balanceLastMultiColumnPage;

  State _state;
  List<SectionPlan> _sectionPlans = const [];
  List<_PageSlicePlan> _pagePlans = const [];
  final Map<int, PageBox> _pageCache = {};

  /// Late-binding resolver for layout-field runs (page-mode
  /// cross-references, TOC page atoms, page fields) over the current plan.
  FieldRunValue? _fieldRunValue;

  /// Converged main-body field values by embed key (change detection).
  Map<String, String> _fieldValues = const {};

  VirtualLayoutTree({
    required State state,
    required this.driver,
    this.defaultColumns = defaultColumnConfig,
    this.balanceLastMultiColumnPage = true,
  }) : _state = state {
    _rebuildPlan();
  }

  /// The current document [State].
  State get state => _state;

  /// Ordered [SectionPlan]s for the current document.
  List<SectionPlan> get sectionPlans => _sectionPlans;

  /// Total number of pages across all sections.
  int get pageCount => _pagePlans.length;

  /// Number of pages currently materialized in the page cache.
  int get materializedPageCount => _pageCache.length;

  /// Materialize (or return cached) [PageBox] for 0-based [index].
  ///
  /// Throws [RangeError] if [index] is out of bounds.
  PageBox getPage(int index) {
    if (index < 0 || index >= _pagePlans.length) {
      throw RangeError.index(index, _pagePlans, 'index');
    }
    final cached = _pageCache[index];
    if (cached != null) return cached;

    final plan = _pagePlans[index];
    final page = _materializePage(plan);
    _pageCache[index] = page;
    return page;
  }

  /// Return materialized pages for the inclusive range `[from, to]`, clamped
  /// to `[0, pageCount - 1]`.
  List<PageBox> getPages(int from, int to) {
    if (_pagePlans.isEmpty) return const [];
    final start = from < 0 ? 0 : from;
    final end = to >= _pagePlans.length ? _pagePlans.length - 1 : to;
    if (start > end) return const [];
    return [for (var i = start; i <= end; i++) getPage(i)];
  }

  /// Materialize and return all pages in order.
  List<PageBox> allPages() => List.unmodifiable([
        for (var i = 0; i < _pagePlans.length; i++) getPage(i),
      ]);

  /// Invalidate cached pages touched by [dirtyIds].
  ///
  /// When [dirtyIds] is `null`, clears the entire page cache.
  /// When [dirtyIds] is empty, no cached pages are evicted.
  void invalidateDirty(Set<BlockId>? dirtyIds) {
    if (dirtyIds == null) {
      _pageCache.clear();
      return;
    }
    if (dirtyIds.isEmpty) return;

    final toRemove = <int>[];
    for (final entry in _pageCache.entries) {
      final idx = entry.key;
      if (idx >= _pagePlans.length) {
        toRemove.add(idx);
        continue;
      }
      final slice = _pagePlans[idx];
      final touchesSection = slice.section.sectionId != null &&
          dirtyIds.contains(slice.section.sectionId);
      final touchesHeader = slice.section.headerBlockId != null &&
          dirtyIds.contains(slice.section.headerBlockId);
      final touchesFooter = slice.section.footerBlockId != null &&
          dirtyIds.contains(slice.section.footerBlockId);
      final touchesBody =
          slice.ownerBlockIds.any((id) => dirtyIds.contains(id));
      if (touchesSection || touchesHeader || touchesFooter || touchesBody) {
        toRemove.add(idx);
      }
    }
    for (final idx in toRemove) {
      _pageCache.remove(idx);
    }
  }

  /// Update the tree to [nextState], rebuilding the page plan and preserving
  /// cached pages that are unaffected by [dirtyIds].
  void updateState(State nextState, {Set<BlockId>? dirtyIds}) {
    if (identical(_state, nextState) && dirtyIds != null && dirtyIds.isEmpty) {
      return;
    }
    final oldPlans = _pagePlans;
    final oldFieldValues = _fieldValues;
    _state = nextState;
    _rebuildPlan();

    if (dirtyIds == null || !_sameValues(oldFieldValues, _fieldValues)) {
      // A field whose target moved to another page shows a new value on a
      // page whose own blocks may be untouched: re-materialize everything.
      _pageCache.clear();
      return;
    }
    if (dirtyIds.isEmpty && oldPlans.length == _pagePlans.length) {
      return;
    }

    // Evict any cached page whose index is now out of range, whose section
    // geometry changed, or whose blocks intersect dirtyIds.
    final toRemove = <int>[];
    for (final idx in _pageCache.keys) {
      if (idx >= _pagePlans.length || idx >= oldPlans.length) {
        toRemove.add(idx);
        continue;
      }
      final prev = oldPlans[idx];
      final next = _pagePlans[idx];
      if (prev.blockOffset != next.blockOffset ||
          prev.topInset != next.topInset ||
          prev.bottomInset != next.bottomInset ||
          prev.section.sectionId != next.section.sectionId ||
          prev.ownerBlockIds.length != next.ownerBlockIds.length ||
          !prev.ownerBlockIds.containsAll(next.ownerBlockIds) ||
          next.ownerBlockIds.any((id) => dirtyIds.contains(id)) ||
          (next.section.sectionId != null &&
              dirtyIds.contains(next.section.sectionId))) {
        toRemove.add(idx);
      }
    }
    for (final idx in toRemove) {
      _pageCache.remove(idx);
    }
  }

  void _rebuildPlan() {
    final config = driver.config;
    _sectionPlans = buildSectionPlans(
      _state,
      config.pageConfig,
      defaultColumns: defaultColumns,
    );

    final cascaded = renderCascadedIncremental(
      state: _state,
      registry: config.registry,
      oldRender: null,
      oldCascaded: null,
      suggestionView: config.suggestionView,
    );
    final rootStyle = cascaded.computedStyle ?? config.fallbackStyle;

    // Index cascaded ElementBoxes by key for O(1) lookup per section block.
    final byKey = <String, ElementBox>{};
    void indexNodes(RenderNode node) {
      if (node is! ElementBox) return;
      byKey[node.key] = node;
      for (final child in node.children) {
        indexNodes(child);
      }
    }

    indexNodes(cascaded);

    List<_PageSlicePlan> buildSlices(Map<String, double> fieldWidths) {
      final slices = <_PageSlicePlan>[];
      var pageIndex = 0;
      var cumulativeBlockOffset = 0.0;

      for (var sIdx = 0; sIdx < _sectionPlans.length; sIdx++) {
        final section = _sectionPlans[sIdx];
        final secCfg = section.pageConfig;
        final colCfg = section.columnConfig;
        final trackWidth = computeTrackInlineSize(secCfg.contentWidth, colCfg);
        // Growing slots (TS `computeSlotInsets`): a header/footer taller than
        // its margin band pushes the body content area inwards.
        final topInset = effectiveTopInsetFor(secCfg,
            header: _slotHeight(section.headerBlockId, secCfg.contentWidth));
        final bottomInset = effectiveBottomInsetFor(secCfg,
            footer: _slotHeight(section.footerBlockId, secCfg.contentWidth));
        final contentHeight = secCfg.pageSize.height - topInset - bottomInset;

        // Lay out each top-level flow block in this section at trackWidth.
        // Adjacent block margins collapse (TS `bfc.ts`); the section flow
        // has no block boundary, so its first child's start margin and last
        // child's end margin are suppressed. The multi-column fit stacks by
        // block size and does not read these offsets.
        final flowBoxes = <LayoutBox>[];
        var y = 0.0;
        final margins =
            BlockMarginCollapser(noTopBoundary: true, noBottomBoundary: true);
        for (final blockId in section.blockIds) {
          final elem = byKey[blockId.value];
          if (elem == null) continue;
          final laid = _layoutElement(elem, trackWidth, rootStyle, fieldWidths);
          final m = usedBlockMargins(elem.computedStyle, trackWidth);
          final at = margins.offsetBefore(y, m.start);
          y = margins.place(at, laid.blockSize, m.start, m.end);
          flowBoxes.add(_shiftY(
              laid, laid.blockSize == 0 ? margins.emptyChildOffset : at));
        }

        if (colCfg.columnCount > 1) {
          final multiPages = distributeIntoMultiColumnPages(
            boxes: flowBoxes,
            contentInlineSize: secCfg.contentWidth,
            pageContentHeight: contentHeight > 0 ? contentHeight : 0,
            columnConfig: colCfg,
            balanceLastPage: balanceLastMultiColumnPage,
            keyPrefix: '${section.sectionId?.value ?? _state.rootId.value}-mc',
            writingMode: rootStyle.writingMode,
            direction: rootStyle.direction,
            computedStyle: rootStyle,
          );
          for (final mcBox in multiPages) {
            final owners = _collectOwnerBlockIds([mcBox]);
            slices.add(_PageSlicePlan(
              pageIndex: pageIndex,
              sectionIndex: sIdx,
              section: section,
              blockOffset: cumulativeBlockOffset,
              // Page-relative: the column set sits at the content origin.
              children: [
                translateLayoutBox(mcBox, secCfg.margins.left, topInset)
              ],
              ownerBlockIds: owners,
              rootStyle: rootStyle,
              topInset: topInset,
              bottomInset: bottomInset,
            ));
            pageIndex++;
            cumulativeBlockOffset += secCfg.pageSize.height + secCfg.pageGap;
          }
        } else {
          final sectionBox = BlockBox(
            key: section.sectionId?.value ?? _state.rootId.value,
            inlineOffset: 0,
            blockOffset: 0,
            inlineSize: secCfg.contentWidth,
            blockSize: y,
            x: 0,
            y: 0,
            width: secCfg.contentWidth,
            height: y,
            writingMode: rootStyle.writingMode,
            direction: rootStyle.direction,
            computedStyle: rootStyle,
            children: flowBoxes,
            ownerBlockId: section.sectionId ?? _state.rootId,
          );
          final paginated = paginateBlock(
            block: sectionBox,
            config: secCfg,
            computedStyle: rootStyle,
            topInset: topInset,
            bottomInset: bottomInset,
          );
          for (final p in paginated) {
            final owners = _collectOwnerBlockIds(p.children);
            slices.add(_PageSlicePlan(
              pageIndex: pageIndex,
              sectionIndex: sIdx,
              section: section,
              blockOffset: cumulativeBlockOffset,
              children: p.children,
              ownerBlockIds: owners,
              rootStyle: rootStyle,
              topInset: topInset,
              bottomInset: bottomInset,
            ));
            pageIndex++;
            cumulativeBlockOffset += secCfg.pageSize.height + secCfg.pageGap;
          }
        }
      }
      return slices;
    }

    // Layout-dependent fields hosted by the body (page-mode cross-references,
    // TOC page atoms): converge their reservations, then bind late.
    final fieldSpecs = collectFieldSpecs(const {}, [
      for (final section in _sectionPlans)
        for (final blockId in section.blockIds)
          if (byKey[blockId.value] != null) byKey[blockId.value]!,
    ]);
    final parentOf = makeBlockParentLookup(_state);
    List<_PageSlicePlan> slices;
    PageSpanIndex index;
    var fieldValues = const <String, String>{};
    PageSpanIndex indexOf(List<_PageSlicePlan> plans) =>
        pageSpanIndexFromSlices([
          for (final p in plans) (pageIndex: p.pageIndex, children: p.children),
        ]);
    if (fieldSpecs.isEmpty) {
      slices = buildSlices(const {});
      final laid = slices;
      index = LazyPageSpanIndex(() => indexOf(laid));
    } else {
      final outcome = convergeLayoutFields<List<_PageSlicePlan>>(
        specs: fieldSpecs,
        measureWidth: fieldMeasurerFromShaper(config.shaper),
        parentOf: parentOf,
        layoutPass: (fieldWidths) {
          final laid = buildSlices(fieldWidths);
          return LayoutFieldPass(
              layout: laid, pageCount: laid.length, index: indexOf(laid));
        },
      );
      slices = outcome.result.pass.layout;
      index = outcome.result.pass.index;
      fieldValues = outcome.result.globalFieldValues;
    }
    _fieldValues = fieldValues;
    _fieldRunValue = layoutFieldRunResolver(
      plan: index,
      totalPages: slices.length,
      parentOf: parentOf,
      globalFieldValues: fieldValues,
    );

    _pagePlans = List.unmodifiable(slices);
  }

  PageBox _materializePage(_PageSlicePlan plan) {
    final config = driver.config;
    final secCfg = plan.section.pageConfig;
    final totalPages = _pagePlans.length;

    BlockBox? layoutSlot(BlockId? id) {
      if (id == null) return null;
      final rendered = renderTemplateBody(
        _state,
        id,
        config.registry,
        pageNumber: plan.pageIndex + 1,
        pageCount: totalPages,
      ).root;
      return layoutTemplateRenderNode(
        root: rendered,
        shaper: config.shaper,
        inlineSize: secCfg.contentWidth,
        fallbackStyle: config.fallbackStyle,
        hyphenator: config.hyphenator,
      );
    }

    // Page-relative slot origins (TS `materializePage`): header at
    // `(left, 0)`, footer at `(left, pageHeight − effectiveBottomInset)`.
    var headerSlot =
        placeHeaderSlot(layoutSlot(plan.section.headerBlockId), secCfg);
    var footerSlot = placeFooterSlot(
        layoutSlot(plan.section.footerBlockId), secCfg, plan.bottomInset);

    final valueOf = _fieldRunValue;
    LayoutBox bind(LayoutBox box) => valueOf == null
        ? box
        : substituteFieldRunsInBox(box, valueOf,
            shaper: config.shaper, pageIndex: plan.pageIndex);
    final children = [for (final child in plan.children) bind(child)];
    if (headerSlot != null) headerSlot = bind(headerSlot) as BlockBox;
    if (footerSlot != null) footerSlot = bind(footerSlot) as BlockBox;

    return createPageBox(
      key:
          '${plan.section.sectionId?.value ?? _state.rootId.value}-page-${plan.pageIndex}',
      inlineSize: secCfg.pageSize.width,
      blockSize: secCfg.pageSize.height,
      blockOffset: plan.blockOffset,
      writingMode: plan.rootStyle.writingMode,
      direction: plan.rootStyle.direction,
      containingInlineSize: secCfg.pageSize.width,
      children: children,
      headerSlot: headerSlot,
      footerSlot: footerSlot,
      pageIndex: plan.pageIndex,
      computedStyle: plan.rootStyle,
      effectiveTopInset: plan.topInset,
      effectiveBottomInset: plan.bottomInset,
    );
  }

  /// Natural block size of the template body [id] laid out at [inlineSize]
  /// (0 when absent) — the input of the growing-slot insets.
  double _slotHeight(BlockId? id, double inlineSize) {
    if (id == null) return 0;
    final config = driver.config;
    final rendered = renderTemplateBody(_state, id, config.registry,
            pageNumber: 1, pageCount: 1)
        .root;
    return layoutTemplateRenderNode(
      root: rendered,
      shaper: config.shaper,
      inlineSize: inlineSize,
      fallbackStyle: config.fallbackStyle,
      hyphenator: config.hyphenator,
    ).blockSize;
  }

  LayoutBox _layoutElement(
    ElementBox node,
    double inlineSize,
    ComputedStyle fallbackStyle, [
    Map<String, double>? fieldWidths,
  ]) {
    final config = driver.config;
    final style = node.computedStyle ?? fallbackStyle;
    final meta = node.metadata;

    if (meta?.columnWidths != null || node.style.display == Display.table) {
      final wrapped = createElementBox(
        '${node.key}-table-host',
        const Style(display: Display.block),
        [node],
      );
      // Cell paragraphs are laid out through the IFC, so grown layout-field
      // reservations (page-mode cross-references in cells) apply here too.
      final laid = layoutTemplateRenderNode(
        root: wrapped,
        shaper: config.shaper,
        inlineSize: inlineSize,
        fallbackStyle: style,
        hyphenator: config.hyphenator,
        fieldWidths: fieldWidths,
      );
      return laid.children.isNotEmpty ? laid.children.first : laid;
    }

    if (meta?.image != null) {
      final img = meta!.image!;
      return ImageBox(
        key: node.key,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: img.width,
        blockSize: img.height,
        x: 0,
        y: 0,
        width: img.width,
        height: img.height,
        writingMode: style.writingMode,
        direction: style.direction,
        computedStyle: style,
        src: img.src,
        alt: img.alt,
      );
    }

    if (meta?.horizontalLine == true) {
      return BlockBox(
        key: node.key,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: inlineSize,
        blockSize: 1.0,
        x: 0,
        y: 0,
        width: inlineSize,
        height: 1.0,
        writingMode: style.writingMode,
        direction: style.direction,
        computedStyle: style,
        ownerBlockId: BlockId(node.key),
      );
    }

    if (meta?.tableOfContents == true) {
      return layoutTemplateRenderNode(
        root: node,
        shaper: config.shaper,
        inlineSize: inlineSize,
        fallbackStyle: style,
        hyphenator: config.hyphenator,
        fieldWidths: fieldWidths,
      );
    }

    return layoutBlockInline(
      node: node,
      key: node.key,
      ownerBlockId: BlockId(node.key),
      shaper: config.shaper,
      style: style,
      inlineSize: inlineSize,
      hyphenator: config.hyphenator,
      fieldWidths: fieldWidths,
    );
  }
}

bool _sameValues(Map<String, String> a, Map<String, String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

Set<BlockId> _collectOwnerBlockIds(List<LayoutBox> boxes) {
  final out = <BlockId>{};
  void walk(LayoutBox box) {
    if (box is BlockBox && box.ownerBlockId != null) {
      out.add(box.ownerBlockId!);
    } else if (box is LineBox && box.ownerBlockId != null) {
      out.add(box.ownerBlockId!);
    } else if (box is ImageBox || box is TableBox) {
      out.add(BlockId(box.key));
    }
    if (box is MultiColumnBox) {
      for (final col in box.columns) {
        walk(col);
      }
    } else {
      final children = switch (box) {
        BlockBox(:final children) => children,
        TableBox(:final children) => children,
        TableRowBox(:final children) => children,
        TableCellBox(:final children) => children,
        LineBox(:final children) => children,
        _ => const <LayoutBox>[],
      };
      for (final c in children) {
        walk(c);
      }
    }
  }

  for (final b in boxes) {
    walk(b);
  }
  return out;
}

LayoutBox _shiftY(LayoutBox box, double y) {
  if (box.blockOffset == y && box.y == y) return box;
  if (box is BlockBox) {
    return BlockBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      children: box.children,
      ownerBlockId: box.ownerBlockId,
    );
  }
  if (box is TableBox) {
    return TableBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      children: box.children,
      columnWidths: box.columnWidths,
      rowHeights: box.rowHeights,
      headerRowCount: box.headerRowCount,
    );
  }
  if (box is ImageBox) {
    return ImageBox(
      key: box.key,
      inlineOffset: box.inlineOffset,
      blockOffset: y,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      x: box.x,
      y: y,
      width: box.width,
      height: box.height,
      writingMode: box.writingMode,
      direction: box.direction,
      computedStyle: box.computedStyle,
      usedStyle: box.usedStyle,
      src: box.src,
      alt: box.alt,
    );
  }
  return box;
}
