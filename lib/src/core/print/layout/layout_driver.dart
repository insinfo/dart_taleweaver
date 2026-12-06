/// Print layout driver: bridges `State` -> `renderCascadedIncremental` ->
/// BFC/IFC/table/template layout -> pagination -> `List<PageBox>` with
/// block-level layout cache reuse across edits.
library;

import '../../components/component_registry.dart';
import '../../editor/block_parent_lookup.dart';
import '../../footnotes/policy.dart';
import '../../footnotes/types.dart';
import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../render/render.dart';
import '../../render/render_node.dart';
import '../../render/render_pipeline.dart';
import '../../state/block_id.dart';
import '../../state/state.dart';
import '../../state/suggestions.dart';
import '../../styles/computed_style.dart';
import '../../styles/property_meta.dart';
import '../../styles/style.dart';
import 'bfc.dart';
import 'collect_page_fields.dart';
import 'float_context.dart';
import 'float_flow.dart';
import 'layout_field_convergence.dart';
import 'layout_box.dart';
import 'layout_reuse.dart';
import 'page_box.dart';
import 'page_config.dart';
import 'page_of_field_target.dart';
import 'pagination.dart';
import 'physicalize_vertical.dart';
import 'resolve_page_fields.dart';
import 'substitute_layout_fields.dart';
import 'template_layout.dart';

/// Configuration for [LayoutDriver].
class LayoutConfig {
  final PrintLayoutConfig pageConfig;
  final TextShaper shaper;
  final ComponentRegistry registry;
  final ComputedStyle fallbackStyle;
  final Hyphenator? hyphenator;
  final SuggestionView suggestionView;

  LayoutConfig({
    this.pageConfig = const PrintLayoutConfig(),
    required this.shaper,
    required this.registry,
    ComputedStyle? fallbackStyle,
    this.hyphenator,
    this.suggestionView = SuggestionView.suggesting,
  }) : fallbackStyle = fallbackStyle ?? initialComputedStyle;
}

/// Stateful incremental layout driver for print pagination.
///
/// Caches the prior raw render tree, cascaded render tree, and per-block
/// [LayoutBox] geometry so edits to one block only re-render and re-measure
/// the affected blocks while reusing unchanged block geometry by reference.
class LayoutDriver {
  final LayoutConfig config;

  RenderOutput? _prevOutput;
  RenderNode? _prevCascaded;
  final BlockLayoutCache _blockCache = BlockLayoutCache();
  List<PageBox> _pages = const [];

  /// Anchor host block → page its top-level block starts on, from the last
  /// layout of a `restart-per-page` footnoted document: the page assignment
  /// the render pass numbers the inline footnote calls with.
  Map<BlockId, int>? _footnotePageNumbers;

  LayoutDriver(this.config);

  /// The most recently computed pages.
  List<PageBox> get pages => _pages;

  /// The most recently computed cascaded render tree, if any.
  RenderNode? get lastCascaded => _prevCascaded;

  /// The most recent render cycle's full output (main tree, footnote bodies,
  /// anchors + numbers). The next incremental [layout] renders against it
  /// (`renderStateIncremental(prev: …)`), so a footnote-bearing document
  /// reuses the cached anchor list when no anchor can have changed (FN-8).
  RenderOutput? get lastRenderOutput => _prevOutput;

  /// Cumulative block-level layout cache hits across [layout] calls.
  int get cacheHits => _blockCache.hits;

  /// Cumulative block-level layout cache misses across [layout] calls.
  int get cacheMisses => _blockCache.misses;

  /// Clear all render and block-level layout caches.
  void invalidateAll() {
    _prevOutput = null;
    _prevCascaded = null;
    _blockCache.clear();
    _footnotePageNumbers = null;
  }

  /// Render, lay out, and paginate [state] into [List<PageBox>].
  ///
  /// Pass [dirtyIds] from the state operation result to enable incremental
  /// render and block-level layout cache reuse.
  ///
  /// Footnoted documents get a [PageBox.footnoteSlot] per page (TS
  /// `resolveFootnotes`); under `restart-per-page` numbering the inline
  /// footnote calls are re-rendered once with the resulting page assignment.
  List<PageBox> layout(State state, {Set<BlockId>? dirtyIds}) {
    if (dirtyIds != null && dirtyIds.isEmpty && _pages.isNotEmpty) {
      return _pages;
    }
    final policy = documentFootnotePolicy(state);
    if (policy.reset != 'restart-per-page') _footnotePageNumbers = null;
    final pages = _layoutPass(state, dirtyIds, policy);
    // The render cycle's anchor list (reused from the previous cycle when no
    // anchor can have changed — FN-8), not a fresh O(N) walk.
    final anchors = _prevOutput!.footnoteAnchors;
    final perPage = anchors.isNotEmpty && policy.reset == 'restart-per-page';
    if (!perPage) {
      _footnotePageNumbers = null;
      return pages;
    }

    // restart-per-page: the call markers' numbers depend on the pages their
    // anchors land on. Re-render the anchor hosts once with the resolved
    // assignment (a renumbering may itself shift content; TS rebuilds after
    // layout the same way).
    final hostPages = _anchorHostPages(state, anchors);
    if (_samePages(hostPages, _footnotePageNumbers)) return pages;
    _footnotePageNumbers = hostPages;
    return _layoutPass(state, {for (final a in anchors) a.blockId}, policy);
  }

  /// Anchor host → first page of its top-level block on [_pages].
  Map<BlockId, int> _anchorHostPages(
      State state, List<FootnoteAnchorRef> anchors) {
    final spans = pageSpanIndexFromPages(_pages);
    final parentOf = makeBlockParentLookup(state);
    final out = <BlockId, int>{};
    for (final a in anchors) {
      BlockId? id = a.blockId;
      var steps = 0;
      while (id != null && steps++ < 1024) {
        final span = spans.pageSpanOfBlock(id.value);
        if (span != null) {
          out[a.blockId] = span.first;
          break;
        }
        id = parentOf(id);
      }
    }
    return out;
  }

  List<PageBox> _layoutPass(
      State state, Set<BlockId>? dirtyIds, FootnoteNumberingPolicy policy) {
    // One render + cascade per pass, incremental against the previous cycle
    // (its full output threads the FN-8 footnote anchor reuse).
    final cycle = renderCascadedCycle(
      state: state,
      registry: config.registry,
      prev: _prevOutput,
      prevCascaded: _prevCascaded,
      dirtyIds: dirtyIds,
      suggestionView: config.suggestionView,
      pageNumbers: _footnotePageNumbers,
    );
    final rendered = cycle.output;
    final cascaded = cycle.cascaded;
    final anchors = rendered.footnoteAnchors;

    _prevOutput = rendered;
    _prevCascaded = cascaded;

    final contentWidth = config.pageConfig.contentWidth;
    final flowNodes = <ElementBox>[];

    BlockId? headerBodyId;
    BlockId? footerBodyId;

    void collectBodyNodes(RenderNode node) {
      if (node is! ElementBox) return;
      final meta = node.metadata;
      if (meta?.headerBlockId is String) {
        headerBodyId ??= BlockId(meta!.headerBlockId as String);
      } else if (meta?.headerBlockId is BlockId) {
        headerBodyId ??= meta!.headerBlockId as BlockId;
      }
      if (meta?.footerBlockId is String) {
        footerBodyId ??= BlockId(meta!.footerBlockId as String);
      } else if (meta?.footerBlockId is BlockId) {
        footerBodyId ??= meta!.footerBlockId as BlockId;
      }

      // Unwrap document / section containers into their flow children.
      final isContainer =
          node.key == state.rootId.value || meta?.blockType == 'section';
      if (isContainer) {
        for (final child in node.children) {
          collectBodyNodes(child);
        }
        return;
      }
      flowNodes.add(node);
    }

    collectBodyNodes(cascaded);

    // Prune deleted blocks from the cache.
    final activeKeys = {for (final node in flowNodes) node.key};
    _blockCache.retainKeys(activeKeys);

    // Layout-dependent fields hosted by the body (page-mode cross-references,
    // TOC page atoms), keyed per top-level flow block.
    final fieldSpecs = <FieldSpec>[];
    final fieldKeysByNode = <String, Set<String>>{};
    for (final node in flowNodes) {
      final specs = collectFieldSpecs(const {}, [node]);
      if (specs.isEmpty) continue;
      fieldSpecs.addAll(specs);
      fieldKeysByNode[node.key] = {for (final s in specs) s.embedKey};
    }

    final rootStyle = cascaded.computedStyle ?? config.fallbackStyle;
    final parentOf = makeBlockParentLookup(state);

    // Footnote pass inputs (TS `resolveFootnotes`): anchors resolve to their
    // top-level flow block; bodies are the rendered `embedContents`.
    final footnotes = anchors.isEmpty
        ? null
        : FootnoteFlow(
            anchors: anchors,
            topLevelIndexOf: topLevelIndexResolver({
              for (var i = 0; i < flowNodes.length; i++) flowNodes[i].key: i
            }, parentOf),
            bodies: RenderedFootnoteBodies(
                rendered: rendered.embedContents,
                shaper: config.shaper,
                fallbackStyle: config.fallbackStyle,
                hyphenator: config.hyphenator),
            policy: policy,
            measureMarker: fieldMeasurerFromShaper(config.shaper),
          );

    final hasFloats = flowHasFloatOrClear(flowNodes);

    List<PageBox> layoutAndPaginate(Map<String, double> fieldWidths) {
      LayoutBox layoutFlowNode(ElementBox node, LineExclusions? exclusions) {
        final keys = fieldKeysByNode[node.key];
        final grown = fieldWidths.isEmpty || keys == null
            ? null
            : {
                for (final key in keys)
                  if (fieldWidths[key] != null) key: fieldWidths[key]!,
              };
        if (grown != null && grown.isNotEmpty) {
          // A grown field reservation re-wraps the host block; the cached
          // (reservation-free) geometry stays valid for the next layout.
          return _blockCache.bypass(
              () => _layoutBlockNode(node, contentWidth, grown, exclusions));
        }
        // Unchanged blocks keep their box by reference (TS subtree reuse,
        // `layout-reuse.ts`) — against the same floats only.
        return _blockCache.layoutOrReuse(node, contentWidth,
            () => _layoutBlockNode(node, contentWidth, null, exclusions),
            exclusions: floatExclusionKey(exclusions));
      }

      // Stack flow children vertically into a single document BlockBox,
      // collapsing adjacent block margins (TS `bfc.ts`: the root has no
      // block boundary, so the first child's start margin and the last
      // child's end margin are suppressed), placing floats and applying
      // `clear` (the document root is a BFC root that encloses its floats).
      // Pagination maps each page's first box to the content top, which
      // truncates the margin before a page break (CSS Fragmentation §5.4).
      BlockBox stackDocument(Map<String, double> pushedFloats) {
        final stack = stackFlowBlocks(
          nodes: flowNodes,
          inlineSize: contentWidth,
          direction: rootStyle.direction,
          pushedFloats: pushedFloats,
          layoutInFlow: (i, exclusions) =>
              layoutFlowNode(flowNodes[i], exclusions),
          layoutFloat: (i) => _blockCache.layoutOrReuse(flowNodes[i],
              contentWidth, () => _layoutFloatNode(flowNodes[i], contentWidth)),
          placeInFlow: _shiftBlockOffset,
        );
        return BlockBox(
          key: state.rootId.value,
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: contentWidth,
          blockSize: stack.blockSize,
          x: 0,
          y: 0,
          width: contentWidth,
          height: stack.blockSize,
          writingMode: rootStyle.writingMode,
          direction: rootStyle.direction,
          computedStyle: rootStyle,
          children: stack.children,
          ownerBlockId: state.rootId,
        );
      }

      final documentBox = stackDocument(const {});
      // Cross-page float pushing (TS VL fast path: single-column,
      // footnote-free documents with a float / clear).
      final floatRelayout =
          hasFloats && footnotes == null ? stackDocument : null;

      if (headerBodyId != null || footerBodyId != null) {
        return paginateBlockWithStateTemplateSlots(
          block: documentBox,
          config: config.pageConfig,
          state: state,
          registry: config.registry,
          headerBodyId: headerBodyId,
          footerBodyId: footerBodyId,
          shaper: config.shaper,
          fallbackStyle: config.fallbackStyle,
          hyphenator: config.hyphenator,
          computedStyle: rootStyle,
          footnotes: footnotes,
          floatRelayout: floatRelayout,
        );
      }
      return paginateBlock(
        block: documentBox,
        config: config.pageConfig,
        computedStyle: rootStyle,
        footnotes: footnotes,
        floatRelayout: floatRelayout,
      );
    }

    List<PageBox> pages;
    PageSpanIndex index;
    var globalFieldValues = const <String, String>{};
    if (fieldSpecs.isEmpty) {
      pages = layoutAndPaginate(const {});
      final laid = pages;
      index = LazyPageSpanIndex(() => pageSpanIndexFromPages(laid));
    } else {
      final outcome = convergeLayoutFields<List<PageBox>>(
        specs: fieldSpecs,
        measureWidth: fieldMeasurerFromShaper(config.shaper),
        parentOf: parentOf,
        layoutPass: (fieldWidths) {
          final laid = layoutAndPaginate(fieldWidths);
          return LayoutFieldPass(
            layout: laid,
            pageCount: laid.length,
            index: pageSpanIndexFromPages(laid),
          );
        },
      );
      pages = outcome.result.pass.layout;
      index = outcome.result.pass.index;
      globalFieldValues = outcome.result.globalFieldValues;
    }

    // Late binding: page-mode cross-references (body, TOC, templates) and
    // page fields take their values from the converged pagination.
    _pages = physicalizeVerticalPages(substituteFieldRuns(
      pages,
      layoutFieldRunResolver(
        plan: index,
        totalPages: pages.length,
        parentOf: parentOf,
        globalFieldValues: globalFieldValues,
      ),
      shaper: config.shaper,
    ));
    return _pages;
  }

  /// A floated top-level block laid out at the origin (its own BFC; TS
  /// `sizeFloat`).
  LayoutBox _layoutFloatNode(ElementBox node, double inlineSize) =>
      layoutFloatBox(
        node: node,
        containingInlineSize: inlineSize,
        shaper: config.shaper,
        fallbackStyle: config.fallbackStyle,
        hyphenator: config.hyphenator,
      );

  LayoutBox _layoutBlockNode(ElementBox node, double inlineSize,
      [Map<String, double>? fieldWidths, LineExclusions? exclusions]) {
    final style = node.computedStyle ?? config.fallbackStyle;
    final meta = node.metadata;

    // Table block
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

    // Image block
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

    // Horizontal line block
    if (meta?.horizontalLine == true) {
      const height = 1.0;
      return BlockBox(
        key: node.key,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: inlineSize,
        blockSize: height,
        x: 0,
        y: 0,
        width: inlineSize,
        height: height,
        writingMode: style.writingMode,
        direction: style.direction,
        computedStyle: style,
        ownerBlockId: BlockId(node.key),
        metadata: meta,
      );
    }

    // Table of contents / nested container of block entries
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

    // Standard text-bearing block (paragraph, heading, list-item, etc.)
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

bool _samePages(Map<BlockId, int> a, Map<BlockId, int>? b) {
  if (b == null || a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

/// Factory creating a [LayoutDriver] for [config].
LayoutDriver createLayoutDriver(LayoutConfig config) => LayoutDriver(config);

LayoutBox _shiftBlockOffset(LayoutBox box, double y) {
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
