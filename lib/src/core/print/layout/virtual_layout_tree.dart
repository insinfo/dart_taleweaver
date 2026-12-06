/// Virtualized lazy/cached page tree over [SectionPlan]s and [LayoutDriver].
///
/// Port of `packages/print/src/layout/virtual-layout-tree.ts`.
library;

import 'dart:math' as math;

import '../../editor/block_parent_lookup.dart';
import '../../footnotes/endnotes.dart';
import '../../footnotes/policy.dart';
import '../../render/render.dart';
import '../../render/render_node.dart';
import '../../render/render_pipeline.dart';
import '../../state/block_id.dart';
import '../../state/section_layout.dart';
import '../../state/state.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../page_slots.dart';
import 'bfc.dart';
import 'collect_page_fields.dart';
import 'float_context.dart';
import 'float_flow.dart';
import 'column_fit.dart';
import 'layout_box.dart';
import 'layout_driver.dart';
import 'layout_field_convergence.dart';
import 'layout_reuse.dart';
import 'page_box.dart';
import 'page_config.dart';
import 'page_features.dart';
import 'page_of_field_target.dart';
import 'pagination.dart';
import 'resolve_page_fields.dart';
import 'section_column_config.dart';
import 'physicalize_vertical.dart';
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

  /// The resolved footnote slot of this page (TS `PagePlanEntry` footnote
  /// fields); `null` on a footnote-free page.
  final FootnotePageSlice? footnotes;

  /// The resolved Word section layout (template variants, numbering).
  final SectionLayout layout;

  /// 0-based index of the page inside its section.
  final int localPageIndex;

  /// The page's displayed number (section restart / format applied).
  final PageLabel label;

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
    this.footnotes,
    this.layout = const SectionLayout(sectionId: null),
    this.localPageIndex = 0,
    this.label = const PageLabel(1),
  });

  _PageSlicePlan copyWith({
    List<LayoutBox>? children,
    Set<BlockId>? ownerBlockIds,
    int? pageIndex,
    double? blockOffset,
    int? localPageIndex,
    PageLabel? label,
  }) =>
      _PageSlicePlan(
        pageIndex: pageIndex ?? this.pageIndex,
        sectionIndex: sectionIndex,
        section: section,
        blockOffset: blockOffset ?? this.blockOffset,
        children: children ?? this.children,
        ownerBlockIds: ownerBlockIds ?? this.ownerBlockIds,
        rootStyle: rootStyle,
        topInset: topInset,
        bottomInset: bottomInset,
        footnotes: footnotes,
        layout: layout,
        localPageIndex: localPageIndex ?? this.localPageIndex,
        label: label ?? this.label,
      );

  /// The template id rendered in [region] on this page.
  BlockId? templateFor(String region, bool evenAndOddHeaders) =>
      templateForPage(layout, region,
          evenAndOddHeaders: evenAndOddHeaders,
          localPageIndex: localPageIndex,
          pageNumber: label.number);
}

/// Lazy, cached page tree over [SectionPlan] + [LayoutDriver].
///
/// Pages are materialized on demand via [getPage] and cached by page index.
/// Calling [invalidateDirty] evicts only the cached pages whose blocks were
/// touched by `dirtyIds`, keeping unaffected pages warm.
///
/// The page plan (TS `PagePlan`) answers block → page queries without
/// materializing pages: [pageIndexOfBlock], [pageSpanOfBlock],
/// [pageIndexOfTemplateBlock] and [pageIndexOfFootnoteBlock]. Footnoted
/// documents reserve a per-page footnote slot (TS `resolveFootnotes`),
/// materialized as [PageBox.footnoteSlot].
class VirtualLayoutTree {
  final LayoutDriver driver;
  final ColumnConfig defaultColumns;
  final bool balanceLastMultiColumnPage;

  State _state;
  List<SectionPlan> _sectionPlans = const [];
  List<SectionLayout> _sectionLayouts = const [];
  DocumentPageOptions _pageOptions = const DocumentPageOptions();

  /// First line number of each page (line-numbered sections only).
  Map<int, int> _lineNumberStarts = const {};
  List<_PageSlicePlan> _pagePlans = const [];
  final Map<int, PageBox> _pageCache = {};

  /// Per-top-level-block layout cache: an edit re-lays out only the blocks
  /// whose cascaded node changed.
  final BlockLayoutCache _blockCache = BlockLayoutCache();

  /// Late-binding resolver for layout-field runs (page-mode
  /// cross-references, TOC page atoms, page fields) over the current plan.
  FieldRunValue? _fieldRunValue;

  /// Converged main-body field values by embed key (change detection).
  Map<String, String> _fieldValues = const {};

  /// Top-level body block → page span (TS `PagePlan.pageSpanOfBlock`).
  PageSpanIndex _spans = const MapPageSpanIndex({});

  /// Header/footer body root → first page whose slot renders it.
  Map<BlockId, int> _templateFirstPage = const {};

  /// Footnote body root → first page whose footnote slot renders it.
  Map<BlockId, int> _footnoteFirstPage = const {};

  /// Footnote body → its leading-number marker text under the document
  /// numbering policy (resolved over the final page assignment).
  Map<BlockId, String> _footnoteMarkers = const {};
  FootnoteBodySource? _footnoteBodies;

  /// `restart-per-page` only: anchor host → page its top-level block starts
  /// on, from the previous plan (the render's call-marker numbering input).
  Map<BlockId, int>? _footnotePageNumbers;

  int _materializations = 0;

  /// The last render cycle (raw output + cascaded main tree): the next
  /// incremental [updateState] renders against it.
  RenderOutput? _lastRender;
  RenderNode? _lastCascaded;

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

  /// Resolved Word section layouts, aligned with [sectionPlans].
  List<SectionLayout> get sectionLayouts => _sectionLayouts;

  /// The displayed page number of every page (section restarts/formats).
  List<PageLabel> get pageLabels => [for (final plan in _pagePlans) plan.label];

  /// The header/footer template body rendered on page [index] in [region]
  /// (`header` / `footer`), honoring first-page / even-page variants.
  BlockId? templateIdOfPage(int index, String region) =>
      _pagePlans[index].templateFor(region, _pageOptions.evenAndOddHeaders);

  /// Total number of pages across all sections.
  int get pageCount => _pagePlans.length;

  /// Number of pages currently materialized in the page cache.
  int get materializedPageCount => _pageCache.length;

  /// Total page materializations since construction (cache misses of
  /// [getPage]; TS `__getGetPageDriverCountForTest`).
  int get materializationCount => _materializations;

  /// Cumulative top-level block layout cache hits across plan rebuilds.
  int get blockCacheHits => _blockCache.hits;

  /// Cumulative top-level block layouts (cache misses and bypasses).
  int get blockCacheMisses => _blockCache.misses;

  /// The render cycle the current plan was built from. An [updateState]
  /// with dirty ids renders incrementally against it
  /// (`renderStateIncremental(prev: …)`), so unchanged subtrees — and, for a
  /// footnote-bearing document, the anchor list + numbers when no anchor can
  /// have changed (FN-8) — are reused by reference.
  RenderOutput? get lastRenderOutput => _lastRender;

  /// First/last page a TOP-LEVEL body block occupies (every page it renders
  /// content on), or `null` when [blockId] is not a top-level body block
  /// (TS `PagePlan.pageSpanOfBlock`). Does not materialize pages.
  ({int first, int last})? pageSpanOfBlock(BlockId blockId) =>
      _spans.pageSpanOfBlock(blockId.value);

  /// The page where a top-level body block makes whole-block progress (its
  /// LAST page), or `-1` (TS `PagePlan.pageIndexOfBlock`).
  int pageIndexOfBlock(BlockId blockId) => pageSpanOfBlock(blockId)?.last ?? -1;

  /// First page whose header/footer slot renders the template body rooted at
  /// [blockId], or `-1` (TS `PagePlan.pageIndexOfTemplateBlock`).
  int pageIndexOfTemplateBlock(BlockId blockId) =>
      _templateFirstPage[blockId] ?? -1;

  /// First page whose footnote slot renders the footnote body rooted at
  /// [blockId], or `-1` (TS `PagePlan.pageIndexOfFootnoteBlock`).
  int pageIndexOfFootnoteBlock(BlockId blockId) =>
      _footnoteFirstPage[blockId] ?? -1;

  /// Fresh footnote bodies that START on page [index] (TS
  /// `PagePlanEntry.footnoteContentBlockIds`).
  List<BlockId> footnoteContentBlockIdsOf(int index) =>
      _pagePlans[index].footnotes?.footnoteContentBlockIds ?? const [];

  /// Footnote bodies continued onto page [index] from the previous page (TS
  /// `PagePlanEntry.footnoteContinuation`).
  List<BlockId> footnoteContinuationOf(int index) =>
      _pagePlans[index].footnotes?.footnoteContinuation ?? const [];

  /// Reserved footnote slot block size of page [index] (`0` = no slot).
  double footnoteSlotHeightOf(int index) =>
      _pagePlans[index].footnotes?.footnoteSlotHeight ?? 0;

  /// Document-strip block offset of page [index] (TS
  /// `PagePlanEntry.blockOffset`): the running sum of the previous pages'
  /// `pageBlockSize + pageGap`. It is the page frame's physical `y` in
  /// `horizontal-tb` and its physical `x` in the vertical modes.
  double pageBlockOffsetOf(int index) => _pagePlans[index].blockOffset;

  /// Effective page config of page [index] (TS `PagePlanEntry.pageConfig`).
  PrintLayoutConfig pageConfigOf(int index) =>
      _pagePlans[index].section.pageConfig;

  /// Document-strip extent (TS `PagePlan.totalBlockSize`): the last page's
  /// block offset plus its own block-size, no trailing gap; `0` when empty.
  double get totalBlockSize {
    if (_pagePlans.isEmpty) return 0;
    final last = _pagePlans.last;
    return last.blockOffset + last.section.pageConfig.pageSize.height;
  }

  /// Document-strip block offset → page index (TS
  /// `PagePlan.pageIndexAtBlockOffset`): binary search over the half-open
  /// `[blockOffset, nextBlockOffset)` intervals, clamped to the first / last
  /// page (`0` for an empty or single-page plan).
  int pageIndexAtBlockOffset(double y) {
    final last = _pagePlans.length - 1;
    if (last <= 0) return 0;
    if (y <= _pagePlans.first.blockOffset) return 0;
    if (y >= totalBlockSize) return last;
    var lo = 0;
    var hi = last;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_pagePlans[mid].blockOffset <= y) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// On-screen page slots (TS `syncPageDom` virtual branch: one slot per
  /// plan entry with its own size and gap), WITHOUT materializing a page.
  /// Each slot takes the page's physical frame size (see
  /// `page_slots.dart`): `pageInlineSize × pageBlockSize` in
  /// `horizontal-tb`, `pageBlockSize × pageInlineSize` in the vertical modes.
  List<PageSlotGeometry> get pageSlots => _pageSlots ??= stackPageSlots([
        for (final plan in _pagePlans)
          (
            width: plan.section.pageConfig
                .physicalWidthIn(plan.rootStyle.writingMode),
            height: plan.section.pageConfig
                .physicalHeightIn(plan.rootStyle.writingMode),
            gap: plan.section.pageConfig.pageGap,
          ),
      ]);
  List<PageSlotGeometry>? _pageSlots;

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
    _materializations++;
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
      final touchesHeader = slice.layout.templateIds.any(dirtyIds.contains) ||
          (slice.section.headerBlockId != null &&
              dirtyIds.contains(slice.section.headerBlockId));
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
    final oldMarkers = _footnoteMarkers;
    final incremental = dirtyIds != null &&
        (dirtyIds.isNotEmpty || identical(_state, nextState));
    _state = nextState;
    _rebuildPlan(dirtyIds: incremental ? dirtyIds : null);

    if (dirtyIds == null ||
        !_sameValues(oldFieldValues, _fieldValues) ||
        !_sameMarkers(oldMarkers, _footnoteMarkers)) {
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
          prev.label != next.label ||
          prev.localPageIndex != next.localPageIndex ||
          prev.layout.templateIds.any(dirtyIds.contains) ||
          prev.topInset != next.topInset ||
          prev.bottomInset != next.bottomInset ||
          prev.section.sectionId != next.section.sectionId ||
          !_sameFootnotes(prev.footnotes, next.footnotes) ||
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

  /// Rebuilds the page plan. [dirtyIds] — the blocks changed since the
  /// last render cycle — makes the render incremental (`null` = full).
  void _rebuildPlan({bool renumbered = false, Set<BlockId>? dirtyIds}) {
    final config = driver.config;
    _sectionPlans = buildSectionPlans(
      _state,
      config.pageConfig,
      defaultColumns: defaultColumns,
    );
    final layouts = resolveSectionLayouts(_state);
    _sectionLayouts = layouts.length == _sectionPlans.length
        ? layouts
        : [
            for (final plan in _sectionPlans)
              SectionLayout(sectionId: plan.sectionId, templates: {
                'header:$templateVariantDefault': plan.headerBlockId,
                'footer:$templateVariantDefault': plan.footerBlockId,
              }),
          ];
    _pageOptions = documentPageOptions(_state);
    final endnotes = endnoteEntries(_state);
    final endnotesBySection =
        endnotePlacement(_state) == endnotePlacementSection
            ? <BlockId?, List<EndnoteEntry>>{
                for (final e in endnotes)
                  e.sectionId: [
                    for (final x in endnotes)
                      if (x.sectionId == e.sectionId) x
                  ],
              }
            : const <BlockId?, List<EndnoteEntry>>{};

    final policy = documentFootnotePolicy(_state);
    if (policy.reset != 'restart-per-page') _footnotePageNumbers = null;

    // One render: the cascaded body plus the rendered footnote bodies
    // (`embedContents`), numbered with the previous page assignment under
    // `restart-per-page`; incremental against the previous cycle when the
    // dirty ids are known.
    final cycle = renderCascadedCycle(
      state: _state,
      registry: config.registry,
      prev: _lastRender,
      prevCascaded: _lastCascaded,
      dirtyIds: dirtyIds,
      suggestionView: config.suggestionView,
      pageNumbers: _footnotePageNumbers,
    );
    final rendered = cycle.output;
    final cascaded = cycle.cascaded;
    _lastRender = rendered;
    _lastCascaded = cascaded;
    final anchors = rendered.footnoteAnchors;
    final perPage = anchors.isNotEmpty && policy.reset == 'restart-per-page';
    if (!perPage) _footnotePageNumbers = null;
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

    final parentOf = makeBlockParentLookup(_state);
    final bodies = anchors.isEmpty
        ? null
        : RenderedFootnoteBodies(
            rendered: rendered.embedContents,
            shaper: config.shaper,
            fallbackStyle: config.fallbackStyle,
            hyphenator: config.hyphenator);
    _footnoteBodies = bodies;
    final measureMarker = fieldMeasurerFromShaper(config.shaper);
    final endnoteBodies = endnotes.isEmpty
        ? null
        : bodies ??
            RenderedFootnoteBodies(
                rendered: rendered.embedContents,
                shaper: config.shaper,
                fallbackStyle: config.fallbackStyle,
                hyphenator: config.hyphenator);

    // Top-level block → the layout-field embed keys it hosts.
    final fieldKeysByNode = <String, Set<String>>{};
    // Deleted blocks leave the block cache.
    _blockCache.retainKeys({
      for (final section in _sectionPlans)
        for (final blockId in section.blockIds) blockId.value,
    });

    List<_PageSlicePlan> buildSlices(Map<String, double> fieldWidths) {
      final slices = <_PageSlicePlan>[];
      var pageIndex = 0;
      var cumulativeBlockOffset = 0.0;
      // Footnote continuations still pending at a section end flow into the
      // next section's first page (TS sweeps across sections).
      var carries = const <FootnoteCarry>[];
      // Displayed page numbers (section restarts / formats, Word parity for
      // odd/even breaks and variants).
      final numbers = PageNumberCounter();

      for (var sIdx = 0; sIdx < _sectionPlans.length; sIdx++) {
        final section = _sectionPlans[sIdx];
        final layout = _sectionLayouts[sIdx];
        var localIndex = 0;
        final secCfg = section.pageConfig;
        final colCfg = section.columnConfig;
        final trackWidth = computeTrackInlineSize(secCfg.contentWidth, colCfg);
        // Growing slots (TS `computeSlotInsets`): a header/footer taller than
        // its margin band pushes the body content area inwards. Every
        // variant (first / even / default) the section can show counts.
        final topInset = effectiveTopInsetFor(secCfg,
            header: _variantSlotHeight(
                layout, 'header', section.headerBlockId, secCfg.contentWidth));
        final bottomInset = effectiveBottomInsetFor(secCfg,
            footer: _variantSlotHeight(
                layout, 'footer', section.footerBlockId, secCfg.contentWidth));
        final contentHeight = secCfg.pageSize.height - topInset - bottomInset;

        // Odd/even page section breaks: a blank page of the previous section
        // fills the parity gap (it is numbered, like in Word).
        if (sIdx > 0 &&
            slices.isNotEmpty &&
            (layout.breakType == sectionBreakOddPage ||
                layout.breakType == sectionBreakEvenPage)) {
          final wantOdd = layout.breakType == sectionBreakOddPage;
          if (numbers.peekStart(layout).isOdd != wantOdd) {
            final last = slices.last;
            slices.add(last.copyWith(
              pageIndex: pageIndex,
              blockOffset: cumulativeBlockOffset,
              children: const [],
              ownerBlockIds: <BlockId>{},
              localPageIndex: last.localPageIndex + 1,
              label: numbers.next(last.layout, sectionStart: false),
            ));
            pageIndex++;
            cumulativeBlockOffset += last.section.pageConfig.pageSize.height +
                last.section.pageConfig.pageGap;
          }
        }

        // Continuous section break: the section starts below the content of
        // the previous section's last page when it shares its paper size
        // (footnoted flows keep the next-page behavior).
        double? continueTop;
        if (sIdx > 0 &&
            layout.breakType == sectionBreakContinuous &&
            slices.isNotEmpty &&
            bodies == null &&
            slices.last.footnotes == null) {
          final last = slices.last;
          final lastCfg = last.section.pageConfig;
          if (lastCfg.pageSize.width == secCfg.pageSize.width &&
              lastCfg.pageSize.height == secCfg.pageSize.height) {
            final used = usedContentBottom(last.children) ?? last.topInset;
            final bottom = secCfg.pageSize.height - bottomInset;
            if (bottom - used > 24) continueTop = math.max(used, topInset);
          }
        }
        // Merges a laid-out first page into the previous section's last
        // page (continuous break).
        void mergeIntoLast(List<LayoutBox> children) {
          final last = slices.removeLast();
          slices.add(last.copyWith(
            children: [...last.children, ...children],
            ownerBlockIds: {
              ...last.ownerBlockIds,
              ..._collectOwnerBlockIds(children),
            },
          ));
        }

        // Lay out each top-level flow block in this section at trackWidth.
        // Adjacent block margins collapse (TS `bfc.ts`); the section flow
        // has no block boundary, so its first child's start margin and last
        // child's end margin are suppressed. A single-column section is a
        // BFC root: floats are placed, `clear` applies and the lines beside
        // a float narrow (TS `bfc.ts`). The multi-column fit stacks by block
        // size and does not read these offsets (floats stay in flow there).
        final sectionNodes = <ElementBox>[
          for (final blockId in section.blockIds)
            if (byKey[blockId.value] case final elem?) elem,
        ];
        final floats = colCfg.columnCount <= 1;
        FlowStack stackSection(Map<String, double> pushedFloats) =>
            stackFlowBlocks(
              nodes: sectionNodes,
              inlineSize: trackWidth,
              direction: rootStyle.direction,
              floats: floats,
              pushedFloats: pushedFloats,
              layoutInFlow: (i, exclusions) => _layoutFlowBlock(
                  sectionNodes[i],
                  trackWidth,
                  rootStyle,
                  fieldWidths,
                  fieldKeysByNode,
                  exclusions),
              layoutFloat: (i) =>
                  _layoutFloatBlock(sectionNodes[i], trackWidth, rootStyle),
              placeInFlow: _shiftY,
            );
        final stack = stackSection(const {});
        var flowBoxes = stack.children;
        var y = stack.blockSize;
        // Endnotes: after the last block of the document (or of each
        // section with `endnotePlacement: section-end`).
        final sectionEndnotes =
            endnotePlacement(_state) == endnotePlacementSection
                ? endnotesBySection[section.sectionId] ?? const <EndnoteEntry>[]
                : sIdx == _sectionPlans.length - 1
                    ? endnotes
                    : const <EndnoteEntry>[];
        if (sectionEndnotes.isNotEmpty && endnoteBodies != null) {
          final extra = buildEndnoteFlowBoxes(
            entries: sectionEndnotes,
            bodies: endnoteBodies,
            inlineSize: trackWidth,
            startY: y,
            measure: measureMarker,
            fallbackStyle: rootStyle,
            keyPrefix: section.sectionId?.value ?? _state.rootId.value,
            writingMode: rootStyle.writingMode,
            direction: rootStyle.direction,
          );
          if (extra.isNotEmpty) {
            flowBoxes = [...flowBoxes, ...extra];
            y = extra.last.y + extra.last.blockSize;
          }
        }
        final flowIndex = <String, int>{
          for (var i = 0; i < stack.children.length; i++)
            sectionNodes[stack.sourceIndices[i]].key: i,
        };

        void addSlice(List<LayoutBox> children, FootnotePageSlice? footnotes) {
          final owners = _collectOwnerBlockIds(children);
          if (footnotes != null) {
            for (final item in footnotes.footnotes) {
              owners.add(item.contentBlockId);
              owners.addAll(_collectOwnerBlockIds([item.box]));
            }
          }
          slices.add(_PageSlicePlan(
            pageIndex: pageIndex,
            sectionIndex: sIdx,
            section: section,
            blockOffset: cumulativeBlockOffset,
            children: children,
            ownerBlockIds: owners,
            rootStyle: rootStyle,
            topInset: topInset,
            bottomInset: bottomInset,
            footnotes: footnotes,
            layout: layout,
            localPageIndex: localIndex,
            label: numbers.next(layout, sectionStart: localIndex == 0),
          ));
          localIndex++;
          pageIndex++;
          cumulativeBlockOffset += secCfg.pageSize.height + secCfg.pageGap;
        }

        if (colCfg.columnCount > 1) {
          final keyPrefix =
              '${section.sectionId?.value ?? _state.rootId.value}-mc';
          if (bodies != null) {
            // The footnote pass over the columns (TS `resolveFootnotes`
            // multicol `fitBody`): each page's columns shrink into the
            // slot-reduced height; the slot spans the full content width.
            final sweep = sweepMultiColumnFootnotePages(
              boxes: flowBoxes,
              config: secCfg,
              topInset: topInset,
              bottomInset: bottomInset,
              columnConfig: colCfg,
              flow: FootnoteFlow(
                anchors: anchors,
                topLevelIndexOf: topLevelIndexResolver(flowIndex, parentOf),
                bodies: bodies,
                policy: policy,
                measureMarker: measureMarker,
              ),
              inbound: carries,
              drain: sIdx == _sectionPlans.length - 1,
              balanceLastPage: balanceLastMultiColumnPage,
              keyPrefix: keyPrefix,
              writingMode: rootStyle.writingMode,
              direction: rootStyle.direction,
              computedStyle: rootStyle,
            );
            carries = sweep.outbound;
            for (final p in sweep.pages) {
              addSlice(p.children, p);
            }
            continue;
          }
          final firstTop = continueTop;
          final multiPages = distributeIntoMultiColumnPages(
            boxes: flowBoxes,
            contentInlineSize: secCfg.contentWidth,
            pageContentHeight: contentHeight > 0 ? contentHeight : 0,
            columnConfig: colCfg,
            balanceLastPage: balanceLastMultiColumnPage,
            keyPrefix: keyPrefix,
            writingMode: rootStyle.writingMode,
            direction: rootStyle.direction,
            computedStyle: rootStyle,
            firstPageContentHeight: firstTop == null
                ? null
                : secCfg.pageSize.height - bottomInset - firstTop,
          );
          for (var m = 0; m < multiPages.length; m++) {
            final mcBox = multiPages[m];
            if (m == 0 && firstTop != null) {
              mergeIntoLast(
                  [translateLayoutBox(mcBox, secCfg.margins.left, firstTop)]);
              continue;
            }
            // Page-relative: the column set sits at the content origin.
            addSlice([translateLayoutBox(mcBox, secCfg.margins.left, topInset)],
                null);
          }
        } else {
          BlockBox sectionBoxOf(List<LayoutBox> children, double size) =>
              BlockBox(
                key: section.sectionId?.value ?? _state.rootId.value,
                inlineOffset: 0,
                blockOffset: 0,
                inlineSize: secCfg.contentWidth,
                blockSize: size,
                x: 0,
                y: 0,
                width: secCfg.contentWidth,
                height: size,
                writingMode: rootStyle.writingMode,
                direction: rootStyle.direction,
                computedStyle: rootStyle,
                children: children,
                ownerBlockId: section.sectionId ?? _state.rootId,
              );
          final sectionBox = sectionBoxOf(flowBoxes, y);
          if (bodies != null) {
            // The footnote pass (TS `resolveFootnotes`): reserve each page's
            // slot for the footnotes anchored in the blocks starting there.
            final sweep = sweepFootnotePages(
              block: sectionBox,
              config: secCfg,
              topInset: topInset,
              bottomInset: bottomInset,
              flow: FootnoteFlow(
                anchors: anchors,
                topLevelIndexOf: topLevelIndexResolver(flowIndex, parentOf),
                bodies: bodies,
                policy: policy,
                measureMarker: measureMarker,
              ),
              inbound: carries,
              drain: sIdx == _sectionPlans.length - 1,
            );
            carries = sweep.outbound;
            for (final p in sweep.pages) {
              addSlice(p.children, p);
            }
          } else {
            final paginated = paginateBlock(
              block: sectionBox,
              config: secCfg,
              computedStyle: rootStyle,
              topInset: topInset,
              bottomInset: bottomInset,
              firstPageTopInset: continueTop,
              // Cross-page float pushing (TS VL fast path: single-column,
              // footnote-free flows with a float / clear).
              floatRelayout: flowHasFloatOrClear(sectionNodes)
                  ? (pushed) {
                      final restacked = stackSection(pushed);
                      return sectionBoxOf(
                          restacked.children, restacked.blockSize);
                    }
                  : null,
            );
            for (var i = 0; i < paginated.length; i++) {
              if (i == 0 && continueTop != null) {
                mergeIntoLast(paginated[i].children);
                continue;
              }
              addSlice(paginated[i].children, null);
            }
          }
        }
      }

      return slices;
    }

    // Layout-dependent fields hosted by the body (page-mode cross-references,
    // TOC page atoms): converge their reservations, then bind late.
    // Collected per top-level block so a grown reservation only bypasses
    // the block cache for the blocks that host it.
    final fieldSpecs = <FieldSpec>[];
    for (final section in _sectionPlans) {
      for (final blockId in section.blockIds) {
        final node = byKey[blockId.value];
        if (node == null) continue;
        final specs = collectFieldSpecs(const {}, [node]);
        if (specs.isEmpty) continue;
        fieldSpecs.addAll(specs);
        fieldKeysByNode[node.key] = {for (final s in specs) s.embedKey};
      }
    }
    List<_PageSlicePlan> slices;
    PageSpanIndex index;
    var fieldValues = const <String, String>{};
    PageSpanIndex indexOf(List<_PageSlicePlan> plans) =>
        pageSpanIndexFromSlices([
          for (final p in plans) (pageIndex: p.pageIndex, children: p.children),
        ]);
    if (fieldSpecs.isEmpty) {
      slices = buildSlices(const {});
      index = indexOf(slices);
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
    final labels = [for (final p in slices) p.label];
    if (fieldSpecs.isNotEmpty && labels.any((l) => l.format != 'decimal') ||
        _sectionLayouts.any((l) => l.pageNumberStart != null)) {
      // Page-mode cross-references show the target page's DISPLAYED number
      // (section restart / format), like Word's PAGEREF.
      final relabeled = Map<String, String>.of(fieldValues);
      for (final spec in fieldSpecs) {
        if (!spec.isCrossRefPage || spec.targetId == null) continue;
        final page = pageOfFieldTarget(index, spec.targetId!, parentOf);
        if (page < 0 || page >= labels.length) continue;
        final style = spec.numberStyle == 'decimal'
            ? labels[page].format
            : spec.numberStyle;
        relabeled[spec.embedKey] = formatPageNumber(labels[page].number, style);
      }
      fieldValues = relabeled;
    }
    _fieldValues = fieldValues;
    _fieldRunValue = layoutFieldRunResolver(
      plan: index,
      totalPages: slices.length,
      parentOf: parentOf,
      globalFieldValues: fieldValues,
      pageLabelOf: (page) =>
          page >= 0 && page < labels.length ? labels[page] : null,
    );
    _lineNumberStarts = _computeLineNumberStarts(slices);

    _pagePlans = List.unmodifiable(slices);
    _pageSlots = null;
    _spans = index;
    _recordSlotMaps();

    // Footnote numbering over the resolved plan: each anchor's page is the
    // first page of its (top-level ancestor) host block (TS
    // `footnoteAnchorPageAssignment`).
    final hostPages = <BlockId, int>{
      for (final a in anchors)
        a.blockId: pageOfFieldTarget(index, a.blockId, parentOf),
    };
    _footnoteMarkers = footnoteMarkerTexts(anchors, policy, {
      for (final a in anchors) a.contentBlockId: hostPages[a.blockId]!,
    });
    if (perPage &&
        !renumbered &&
        !_samePageNumbers(hostPages, _footnotePageNumbers)) {
      // restart-per-page: the call markers' numbers depend on the pages
      // their anchors land on — re-render once with the resolved assignment.
      _footnotePageNumbers = hostPages;
      _rebuildPlan(
          renumbered: true, dirtyIds: {for (final a in anchors) a.blockId});
    }
  }

  /// Header/footer and footnote-body first-page maps (TS `PagePlan`
  /// `pageIndexOfTemplateBlock` / `pageIndexOfFootnoteBlock`).
  void _recordSlotMaps() {
    final templates = <BlockId, int>{};
    final footnotes = <BlockId, int>{};
    for (final plan in _pagePlans) {
      final header = plan.templateFor('header', _pageOptions.evenAndOddHeaders);
      final footer = plan.templateFor('footer', _pageOptions.evenAndOddHeaders);
      if (header != null) templates.putIfAbsent(header, () => plan.pageIndex);
      if (footer != null) templates.putIfAbsent(footer, () => plan.pageIndex);
      for (final item
          in plan.footnotes?.footnotes ?? const <FootnoteSlotItem>[]) {
        footnotes.putIfAbsent(item.contentBlockId, () => plan.pageIndex);
      }
    }
    _templateFirstPage = templates;
    _footnoteFirstPage = footnotes;
  }

  PageBox _materializePage(_PageSlicePlan plan) {
    final config = driver.config;
    final secCfg = plan.section.pageConfig;
    final totalPages = _pagePlans.length;

    BlockBox? layoutSlot(BlockId? id) {
      if (id == null) return null;
      final rendered = renderCascadedTemplateBody(
        _state,
        id,
        config.registry,
        pageNumber: plan.label.number,
        pageCount: totalPages,
        pageNumberFormat: plan.label.format,
      );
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
    final evenOdd = _pageOptions.evenAndOddHeaders;
    var headerSlot = placeHeaderSlot(
        layoutSlot(plan.templateFor('header', evenOdd)), secCfg);
    var footerSlot = placeFooterSlot(
        layoutSlot(plan.templateFor('footer', evenOdd)),
        secCfg,
        plan.bottomInset);

    final valueOf = _fieldRunValue;
    LayoutBox bind(LayoutBox box) => valueOf == null
        ? box
        : substituteFieldRunsInBox(box, valueOf,
            shaper: config.shaper, pageIndex: plan.pageIndex);
    final bodyChildren = [for (final child in plan.children) bind(child)];
    // Page color / watermark below the body, line numbers in the margin.
    final lineNumbering = plan.layout.lineNumbering;
    final lineStart = _lineNumberStarts[plan.pageIndex];
    final measure = fieldMeasurerFromShaper(config.shaper);
    final children = [
      ...pageBackgroundBoxes(
        options: _pageOptions,
        pageWidth: secCfg.pageSize.width,
        pageHeight: secCfg.pageSize.height,
        pageIndex: plan.pageIndex,
        measure: measure,
      ),
      ...bodyChildren,
      if (lineNumbering != null && lineStart != null)
        ...lineNumberBoxes(
          lines: collectNumberedLines(bodyChildren),
          firstNumber: lineStart,
          config: lineNumbering,
          measure: measure,
          fallbackStyle: plan.rootStyle,
          pageIndex: plan.pageIndex,
        ),
    ];
    // Header / footer distance from the page edge (Word `w:pgMar
    // w:header` / `w:footer`).
    final headerDistance = plan.layout.headerDistance;
    if (headerSlot != null && headerDistance != null) {
      headerSlot =
          translateLayoutBox(headerSlot, 0, headerDistance) as BlockBox;
    }
    final footerDistance = plan.layout.footerDistance;
    if (footerSlot != null && footerDistance != null) {
      final target =
          secCfg.pageSize.height - footerDistance - footerSlot.blockSize;
      footerSlot =
          translateLayoutBox(footerSlot, 0, target - footerSlot.y) as BlockBox;
    }
    if (headerSlot != null) headerSlot = bind(headerSlot) as BlockBox;
    if (footerSlot != null) footerSlot = bind(footerSlot) as BlockBox;

    // The footnote slot (TS `materializePage`): bodies stacked below the
    // separator gap, fresh numbered bodies with their hanging marker.
    final footnotes = plan.footnotes;
    var footnoteSlot = footnotes == null
        ? null
        : buildFootnoteSlot(
            slice: footnotes,
            config: secCfg,
            bottomInset: plan.bottomInset,
            pageIndex: plan.pageIndex,
            writingMode: plan.rootStyle.writingMode,
            direction: plan.rootStyle.direction,
            computedStyle: plan.rootStyle,
            markerTextOf: (id) => _footnoteMarkers[id],
            styleOf: _footnoteBodies?.styleOf,
            measureMarker: fieldMeasurerFromShaper(config.shaper),
          );
    if (footnoteSlot != null) footnoteSlot = bind(footnoteSlot) as BlockBox;

    return physicalizeVerticalPage(createPageBox(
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
      footnoteSlot: footnoteSlot,
      pageIndex: plan.pageIndex,
      computedStyle: plan.rootStyle,
      effectiveTopInset: plan.topInset,
      effectiveBottomInset: plan.bottomInset,
    ));
  }

  /// The tallest template [layout] can show in [region] (all variants).
  double _variantSlotHeight(
      SectionLayout layout, String region, BlockId? planId, double inlineSize) {
    var height = _slotHeight(planId, inlineSize);
    for (final variant in templateVariants) {
      final id = layout.template(region, variant);
      if (id == null || id == planId) continue;
      final h = _slotHeight(id, inlineSize);
      if (h > height) height = h;
    }
    return height;
  }

  /// First line number of every page of a line-numbered section.
  Map<int, int> _computeLineNumberStarts(List<_PageSlicePlan> slices) {
    if (!slices.any((s) => s.layout.lineNumbering != null)) return const {};
    final out = <int, int>{};
    var next = 1;
    int? section;
    for (final slice in slices) {
      final config = slice.layout.lineNumbering;
      final newSection = slice.sectionIndex != section;
      section = slice.sectionIndex;
      if (config == null) continue;
      if (config.mode == lineNumberingRestartPage ||
          (newSection &&
              (config.mode == lineNumberingRestartSection ||
                  slice.sectionIndex == 0 ||
                  next == 1))) {
        next = config.start;
      }
      out[slice.pageIndex] = next;
      next += collectNumberedLines(slice.children).length;
    }
    return out;
  }

  /// Natural block size of the template body [id] laid out at [inlineSize]
  /// (0 when absent) — the input of the growing-slot insets.
  double _slotHeight(BlockId? id, double inlineSize) {
    if (id == null) return 0;
    final config = driver.config;
    final rendered = renderCascadedTemplateBody(_state, id, config.registry,
        pageNumber: 1, pageCount: 1);
    return layoutTemplateRenderNode(
      root: rendered,
      shaper: config.shaper,
      inlineSize: inlineSize,
      fallbackStyle: config.fallbackStyle,
      hyphenator: config.hyphenator,
    ).blockSize;
  }

  /// Lays out a top-level flow block, reusing the cached box of an
  /// unchanged block (TS subtree reuse, `layout-reuse.ts`). A block hosting
  /// a grown layout-field reservation re-wraps outside the cache.
  LayoutBox _layoutFlowBlock(
    ElementBox node,
    double inlineSize,
    ComputedStyle fallbackStyle,
    Map<String, double> fieldWidths,
    Map<String, Set<String>> fieldKeysByNode, [
    LineExclusions? exclusions,
  ]) {
    final keys = fieldKeysByNode[node.key];
    final grown = fieldWidths.isEmpty || keys == null
        ? null
        : {
            for (final key in keys)
              if (fieldWidths[key] != null) key: fieldWidths[key]!,
          };
    if (grown != null && grown.isNotEmpty) {
      return _blockCache.bypass(() =>
          _layoutElement(node, inlineSize, fallbackStyle, grown, exclusions));
    }
    // Reused against the same floats only (TS `floatEnvDirtyBlockOffset`).
    return _blockCache.layoutOrReuse(node, inlineSize,
        () => _layoutElement(node, inlineSize, fallbackStyle, null, exclusions),
        exclusions: floatExclusionKey(exclusions));
  }

  /// A floated top-level block laid out at the origin (TS `sizeFloat`).
  LayoutBox _layoutFloatBlock(
      ElementBox node, double inlineSize, ComputedStyle fallbackStyle) {
    final config = driver.config;
    return _blockCache.layoutOrReuse(
        node,
        inlineSize,
        () => layoutFloatBox(
              node: node,
              containingInlineSize: inlineSize,
              shaper: config.shaper,
              fallbackStyle: fallbackStyle,
              hyphenator: config.hyphenator,
            ));
  }

  LayoutBox _layoutElement(
    ElementBox node,
    double inlineSize,
    ComputedStyle fallbackStyle, [
    Map<String, double>? fieldWidths,
    LineExclusions? exclusions,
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
        metadata: meta,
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

    return layoutLeafBlock(
      node: node,
      key: node.key,
      ownerBlockId: BlockId(node.key),
      shaper: config.shaper,
      style: style,
      inlineSize: inlineSize,
      hyphenator: config.hyphenator,
      fieldWidths: fieldWidths,
      exclusions: exclusions,
    );
  }
}

bool _sameMarkers(Map<BlockId, String> a, Map<BlockId, String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

bool _samePageNumbers(Map<BlockId, int> a, Map<BlockId, int>? b) {
  if (b == null || a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

/// Whether two pages' footnote slots are interchangeable (same reserved
/// height and the same body fragments, by reference).
bool _sameFootnotes(FootnotePageSlice? a, FootnotePageSlice? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.footnoteSlotHeight != b.footnoteSlotHeight ||
      a.footnotes.length != b.footnotes.length) {
    return false;
  }
  for (var i = 0; i < a.footnotes.length; i++) {
    final x = a.footnotes[i];
    final y = b.footnotes[i];
    if (x.contentBlockId != y.contentBlockId ||
        x.isFresh != y.isFresh ||
        x.box.blockSize != y.box.blockSize) {
      return false;
    }
  }
  return true;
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
      metadata: box.metadata,
      relativeOffset: box.relativeOffset,
      absoluteChildren: box.absoluteChildren,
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
