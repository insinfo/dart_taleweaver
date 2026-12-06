/// Intrinsic inline-axis sizes (min-content / max-content) of a render
/// subtree — CSS Sizing 3 §5/§6, `text-indent` per CSS Text §8.
///
/// Port of TS `packages/print/src/layout/intrinsic-sizes-pass.ts`. Feeds the
/// table formatting context's automatic column layout (CSS 2.1 §17.5.2.2 as
/// TS `table-fc.ts` implements it) and any shrink-to-fit consumer.
///
/// Dart deviation: a node without a computed style (a hand-built, uncascaded
/// tree) inherits [fallbackStyle] instead of contributing zero, and an
/// element without any `display` is block-level (inside a table walk: a
/// row / cell), matching the print template layout's reading of such trees.
library;

import 'dart:math' as math;

import '../../layout/text_intrinsic.dart';
import '../../layout/text_shaper.dart';
import '../../layout/text_transform.dart';
import '../../render/render_node.dart';
import '../../state/block_id.dart';
import '../../state/table_grid_core.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/style.dart';
import 'table_column_sizing.dart';
import 'table_grid.dart';

const _zero = IntrinsicContribution(
    minContent: 0, maxContent: 0, firstCluster: 0, restMin: 0);

/// Intrinsic `{minContent, maxContent}` of [node]. Results are memoized per
/// render-node key in [cache] (a warm entry short-circuits the subtree).
IntrinsicTextSize computeIntrinsicSizes(
    RenderNode node, TextShaper shaper, IntrinsicSizesCache cache,
    {ComputedStyle? fallbackStyle}) {
  final c = computeIntrinsicContribution(node, shaper, cache,
      fallbackStyle: fallbackStyle);
  return IntrinsicTextSize(minContent: c.minContent, maxContent: c.maxContent);
}

/// Intrinsic sizes of [node] measured as a BLOCK CONTAINER regardless of its
/// own display — the table FC measures every cell (including anonymous cells
/// synthesized around non-cell row content) this way (TS: a cell's display is
/// `table-cell`).
IntrinsicTextSize computeBlockContainerIntrinsicSizes(
    ElementBox node, TextShaper shaper, IntrinsicSizesCache cache,
    {ComputedStyle? fallbackStyle}) {
  final cached = cache.get(node.key);
  final c = cached ??
      _blockContribution(node, node.computedStyle ?? fallbackStyle, shaper,
          cache, fallbackStyle);
  if (cached == null) cache.set(node.key, c);
  return IntrinsicTextSize(minContent: c.minContent, maxContent: c.maxContent);
}

/// Intrinsic sizes of a table cell's BORDER box: its content's block-container
/// intrinsic sizes plus its own inline padding and borders.
///
/// Dart deviation from TS `collectIntrinsicSizes` (which feeds the content
/// sizes alone): the cell interior is laid out at the column width MINUS its
/// padding and borders, so without the chrome a max-content column (e.g. the
/// table component's 8px-padded, 1px-bordered cells) would wrap its own
/// widest line. For chrome-less cells (every TS table-fc test) this is
/// identical to TS. Percentage padding resolves against an indefinite basis
/// (0).
IntrinsicTextSize computeTableCellIntrinsicSizes(
    ElementBox cell, TextShaper shaper, IntrinsicSizesCache cache,
    {ComputedStyle? fallbackStyle}) {
  final content = computeBlockContainerIntrinsicSizes(cell, shaper, cache,
      fallbackStyle: fallbackStyle);
  final cs = cell.computedStyle ?? fallbackStyle;
  if (cs == null) return content;
  double px(ComputedLength v) => v is ComputedPxLength ? v.value : 0.0;
  double border(BorderStyle s, double w) => s == BorderStyle.none ? 0.0 : w;
  final chrome = px(cs.paddingInlineStart) +
      px(cs.paddingInlineEnd) +
      border(cs.borderInlineStartStyle, cs.borderInlineStartWidth) +
      border(cs.borderInlineEndStyle, cs.borderInlineEndWidth);
  if (chrome == 0) return content;
  return IntrinsicTextSize(
      minContent: content.minContent + chrome,
      maxContent: content.maxContent + chrome);
}

/// The extended contribution (with the `firstCluster` / `restMin` split that
/// lets an enclosing block indent its first formatted line).
IntrinsicContribution computeIntrinsicContribution(
    RenderNode node, TextShaper shaper, IntrinsicSizesCache cache,
    {ComputedStyle? fallbackStyle}) {
  final cached = cache.get(node.key);
  if (cached != null) return cached;
  final c = _uncached(node, shaper, cache, fallbackStyle);
  cache.set(node.key, c);
  return c;
}

IntrinsicContribution _uncached(RenderNode node, TextShaper shaper,
    IntrinsicSizesCache cache, ComputedStyle? fallback) {
  final cs = node.computedStyle ?? fallback;
  if (node is TextBox) return _textContribution(node, cs, shaper);
  if (node is! ElementBox || cs == null) return _zero;
  // A tab embed is an atomic inline-block whose advance is position
  // dependent: reserve `defaultTabStop` as a conservative advance.
  if (node.metadata?.embedType == 'tab') {
    final d = cs.defaultTabStop;
    return IntrinsicContribution(
        minContent: d, maxContent: d, firstCluster: d, restMin: d);
  }
  switch (displayForIntrinsics(node)) {
    case Display.inline:
      return _inlineContribution(node, cs, shaper, cache);
    case Display.table:
      final t = _tableIntrinsicSizes(node, cs, shaper, cache);
      // A table is block-level: no first formatted line to indent.
      return IntrinsicContribution(
          minContent: t.minContent,
          maxContent: t.maxContent,
          firstCluster: 0,
          restMin: t.minContent);
    case Display.tableRow || Display.none:
      return _zero;
    case Display.block ||
          Display.listItem ||
          Display.inlineBlock ||
          Display.tableCell ||
          Display.flowRoot ||
          Display.contents:
      return _blockContribution(node, cs, shaper, cache, cs);
  }
}

/// Display used by the intrinsic pass: the computed display, else the
/// specified one, else (uncascaded, display-less) block; an element carrying
/// `columnWidths` is a table (the print table predicate).
Display displayForIntrinsics(ElementBox node) {
  if (node.metadata?.columnWidths != null) return Display.table;
  return node.computedStyle?.display ?? node.style.display ?? Display.block;
}

bool _isInlineChild(RenderNode child) {
  if (child is TextBox) return true;
  if (child is! ElementBox) return false;
  if (child.metadata?.embedType != null) return true;
  final display = child.computedStyle?.display ?? child.style.display;
  return display == Display.inline || display == Display.inlineBlock;
}

/// TS `flattenContents`: `display: contents` children are replaced by their
/// own (recursively flattened) children.
List<RenderNode> flattenContents(List<RenderNode> children) {
  bool isContents(RenderNode n) =>
      n is ElementBox &&
      (n.computedStyle?.display ?? n.style.display) == Display.contents;
  if (!children.any(isContents)) return children;
  return [
    for (final c in children)
      if (isContents(c)) ...flattenContents((c as ElementBox).children) else c,
  ];
}

IntrinsicContribution _textContribution(
    TextBox node, ComputedStyle? cs, TextShaper shaper) {
  if (cs == null || node.text.isEmpty) return _zero;
  // DART: hidden text (`display: none` run) takes no space.
  if (cs.display == Display.none) return _zero;
  // Shape the DISPLAY text under `text-transform` (e.g. `ß`→`SS`).
  final text = cs.textTransform != TextTransform.none
      ? transformRun(node.text, cs.textTransform).display
      : node.text;
  final run = shaper.shape(text, cs, cs.direction);
  final clusters = run.clusters;
  // min-content = the widest UNBREAKABLE SEGMENT between two UAX #14 break
  // opportunities (not the widest single cluster). Under `hyphens: none` a
  // soft hyphen's in-word break is dropped (it sits at `index - 1`).
  final noHyphenBreaks = cs.hyphens == Hyphens.none;
  final breakOffsets = <int>{
    for (final b in run.breakOpportunities)
      if (!(noHyphenBreaks &&
          b.clusterIndex > 0 &&
          b.clusterIndex - 1 < text.length &&
          text.codeUnitAt(b.clusterIndex - 1) == 0x00ad))
        b.clusterIndex,
  };
  var widestSegment = 0.0;
  var segWidth = 0.0;
  for (final cl in clusters) {
    if (segWidth > 0 && breakOffsets.contains(cl.start)) {
      if (segWidth > widestSegment) widestSegment = segWidth;
      segWidth = 0;
    }
    segWidth += cl.inlineAdvance;
  }
  if (segWidth > widestSegment) widestSegment = segWidth;
  // `overflow-wrap: anywhere` makes the within-word break count for
  // min-content: it collapses to the widest single cluster.
  final minContent = cs.overflowWrap == OverflowWrap.anywhere
      ? run.minClusterInlineSize
      : math.max(run.minClusterInlineSize, widestSegment);
  final firstCluster = clusters.isEmpty ? 0.0 : clusters.first.inlineAdvance;
  // Keep `max(firstCluster, restMin) == minContent`.
  double restMin;
  if (firstCluster < minContent) {
    restMin = minContent;
  } else {
    var tailMax = 0.0;
    for (final cl in clusters.skip(1)) {
      if (cl.inlineAdvance > tailMax) tailMax = cl.inlineAdvance;
    }
    restMin = tailMax;
  }
  return IntrinsicContribution(
      minContent: minContent,
      maxContent: run.unbreakableRunInlineSize,
      firstCluster: firstCluster,
      restMin: restMin);
}

double? _definiteInlineSize(dynamic value) => switch (value) {
      num() => value.toDouble(),
      ComputedPxLength(:final value) => value,
      ComputedLengthValue(value: ComputedPxLength(:final value)) => value,
      PxLength(:final value) => value,
      _ => null,
    };

IntrinsicContribution _blockContribution(ElementBox node, ComputedStyle? cs,
    TextShaper shaper, IntrinsicSizesCache cache, ComputedStyle? fallback) {
  final isInlineBlock = cs?.display == Display.inlineBlock ||
      (cs == null && node.style.display == Display.inlineBlock);
  // A DEFINITE (px) inline size is both min- and max-content.
  final definite = _definiteInlineSize(cs?.inlineSize ?? node.style.inlineSize);
  if (definite != null) {
    return IntrinsicContribution(
        minContent: definite,
        maxContent: definite,
        firstCluster: isInlineBlock ? definite : 0,
        restMin: definite);
  }
  // A percentage indent resolves against an indefinite basis → 0.
  final indent = switch (cs?.textIndent) {
    ComputedPxLength(:final value) => value,
    _ => 0.0,
  };

  var containerMin = 0.0;
  var containerMax = 0.0;
  var runMax = 0.0;
  var runRestMin = 0.0;
  var runFirstCluster = 0.0;
  var runHasFirstChild = false;
  var runActive = false;
  var processedAnyChild = false;
  var currentRunIsLeading = false;

  void flushRun() {
    if (!runActive) return;
    var runMin = math.max(runFirstCluster, runRestMin);
    var foldedMax = runMax;
    if (currentRunIsLeading && indent != 0) {
      runMin = math.max(0.0, math.max(indent + runFirstCluster, runRestMin));
      foldedMax = math.max(0.0, runMax + indent);
    }
    if (runMin > containerMin) containerMin = runMin;
    if (foldedMax > containerMax) containerMax = foldedMax;
    runActive = false;
    runMax = 0;
    runRestMin = 0;
    runFirstCluster = 0;
    runHasFirstChild = false;
    currentRunIsLeading = false;
  }

  for (final child in flattenContents(node.children)) {
    final c = computeIntrinsicContribution(child, shaper, cache,
        fallbackStyle: cs ?? fallback);
    if (_isInlineChild(child)) {
      if (!runActive) {
        runActive = true;
        runMax = 0;
        runRestMin = 0;
        runFirstCluster = 0;
        runHasFirstChild = false;
        currentRunIsLeading = !processedAnyChild;
      }
      runMax += c.maxContent;
      if (!runHasFirstChild) {
        runFirstCluster = c.firstCluster;
        runRestMin = math.max(runRestMin, c.restMin);
        runHasFirstChild = true;
      } else {
        runRestMin = math.max(runRestMin, c.minContent);
      }
    } else {
      flushRun();
      if (c.minContent > containerMin) containerMin = c.minContent;
      if (c.maxContent > containerMax) containerMax = c.maxContent;
    }
    processedAnyChild = true;
  }
  flushRun();
  return IntrinsicContribution(
      minContent: containerMin,
      maxContent: containerMax,
      firstCluster: isInlineBlock ? containerMin : 0,
      restMin: containerMin);
}

IntrinsicContribution _inlineContribution(ElementBox node, ComputedStyle cs,
    TextShaper shaper, IntrinsicSizesCache cache) {
  var sum = 0.0;
  var restMin = 0.0;
  var firstCluster = 0.0;
  var hasFirst = false;
  for (final child in flattenContents(node.children)) {
    final c =
        computeIntrinsicContribution(child, shaper, cache, fallbackStyle: cs);
    sum += c.maxContent;
    if (!hasFirst) {
      firstCluster = c.firstCluster;
      restMin = math.max(restMin, c.restMin);
      hasFirst = true;
    } else {
      restMin = math.max(restMin, c.minContent);
    }
  }
  return IntrinsicContribution(
      minContent: math.max(firstCluster, restMin),
      maxContent: sum,
      firstCluster: firstCluster,
      restMin: restMin);
}

/// A table child is a row when it says so; a display-less (uncascaded)
/// element keeps the print template layout's legacy row / cell reading.
bool _isTableRow(RenderNode node) =>
    node is ElementBox && _tablePartDisplay(node, Display.tableRow);

bool _isTableCell(RenderNode node) =>
    node is ElementBox && _tablePartDisplay(node, Display.tableCell);

bool _tablePartDisplay(ElementBox node, Display wanted) {
  final display = node.computedStyle?.display ?? node.style.display;
  return display == null || display == wanted;
}

/// TS `computeTableIntrinsicSizes`: rows → cells placed on the table grid,
/// per-column min/max via the span-aware distributor; the table's
/// min/max-content are the column sums.
IntrinsicTextSize _tableIntrinsicSizes(ElementBox node, ComputedStyle cs,
    TextShaper shaper, IntrinsicSizesCache cache) {
  final gridRows = <List<GridCellInput>>[];
  final measures = <IntrinsicTextSize>[];
  for (final row in flattenContents(node.children)) {
    if (!_isTableRow(row)) continue;
    final rowEl = row as ElementBox;
    final rowStyle = rowEl.computedStyle ?? cs;
    final inputs = <GridCellInput>[];
    for (final cell in flattenContents(rowEl.children)) {
      if (!_isTableCell(cell)) continue;
      final cellEl = cell as ElementBox;
      inputs.add(GridCellInput(BlockId(cellEl.key), cellEl.metadata));
      measures.add(computeTableCellIntrinsicSizes(cellEl, shaper, cache,
          fallbackStyle: rowStyle));
    }
    gridRows.add(inputs);
  }
  final columns =
      columnIntrinsicsFromGrid(assignPrintTableGrid(gridRows), measures);
  return IntrinsicTextSize(
      minContent: columns.colMins.fold(0.0, (a, b) => a + b),
      maxContent: columns.colMaxes.fold(0.0, (a, b) => a + b));
}

/// Fold the per-cell [measures] (document order, 1:1 with [grid]'s cells)
/// into per-column min/max via [distributeColumnIntrinsics] (TS
/// `collectIntrinsicSizes` tail).
ColumnIntrinsics columnIntrinsicsFromGrid(
    TableGrid grid, List<IntrinsicTextSize> measures) {
  final cells = <SpannedCellIntrinsic>[];
  for (var i = 0; i < grid.cells.length; i++) {
    final placement = grid.cells[i];
    final m = i < measures.length ? measures[i] : null;
    cells.add(SpannedCellIntrinsic(
        gridCol: placement.gridCol,
        colSpan: placement.colSpan,
        min: m?.minContent ?? 0,
        max: m?.maxContent ?? 0));
  }
  return distributeColumnIntrinsics(cells, grid.columnCount);
}
