/// Minimal deterministic materialization of a cascaded template render tree.
///
/// Template bodies are block-oriented. This adapter preserves each direct
/// rendered child as a block-level layout box and flattens its inline text for
/// the existing IFC/BFC text measurer. Rich block/table fragmentation remains
/// owned by the normal layout producer; this function supplies the geometry
/// boundary needed by named page slots.
library;

import '../../cascade/cascade_pass.dart';
import '../../layout/hyphenator.dart';
import '../../layout/text_intrinsic.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/style.dart';
import 'bfc.dart';
import 'block_margins.dart';
import 'intrinsic_sizes_pass.dart';
import 'layout_box.dart';
import 'table_column_sizing.dart';
import 'table_grid.dart';
import 'table_layout.dart';

/// [fieldWidths] carries grown layout-field reservations by render key into
/// the leaf paragraphs' [layoutBlockInline] (e.g. TOC page atoms).
BlockBox layoutTemplateRenderNode({
  required RenderNode root,
  required TextShaper shaper,
  required double inlineSize,
  required ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
  Map<String, double>? fieldWidths,
}) {
  final children = <LayoutBox>[];
  // The slot producers hand a RAW (uncascaded) template body in, which drops
  // every authored style on the floor. A body that declares a writing mode
  // or direction must still reach layout in that axis frame (the vertical
  // physicalize pass and the cursor read it from the boxes), so such a body
  // is cascaded here — the tree TS lays header/footer bodies out from.
  if (_isRawWithWritingAxis(root)) root = cascadePass(root);
  if (root is ElementBox) {
    var leftFloat = 0.0;
    var rightFloat = 0.0;
    var flowOffset = 0.0;
    var floatBottom = 0.0;
    var leftFloatBottom = 0.0;
    var rightFloatBottom = 0.0;
    final ctx = _FlowContext(
        shaper: shaper,
        fallbackStyle: root.computedStyle ?? fallbackStyle,
        hyphenator: hyphenator,
        fieldWidths: fieldWidths,
        intrinsics: createIntrinsicSizesCache());
    // In-flow block children collapse their block margins (TS `bfc.ts`). The
    // template root's own padding is not applied here, so it has no block
    // boundary: the first child's start margin and the last child's end
    // margin are suppressed.
    final margins =
        BlockMarginCollapser(noTopBoundary: true, noBottomBoundary: true);
    for (final child in root.children) {
      if (child is ElementBox &&
          (child.metadata?.columnWidths != null ||
              child.style.display == Display.table)) {
        final m = usedBlockMargins(child.computedStyle, inlineSize);
        final table = _layoutTable(child, ctx, inlineSize);
        final y = margins.offsetBefore(flowOffset, m.start);
        children.add(_place(table, 0, y));
        flowOffset = margins.place(y, table.blockSize, m.start, m.end);
        continue;
      }
      final image = child is ElementBox ? child.metadata?.image : null;
      if (image != null) {
        final style =
            child.computedStyle ?? root.computedStyle ?? fallbackStyle;
        final float = child.style.float ?? style.float;
        final isFloat = float != Float.none;
        // Floats are out of flow: no margin collapsing, no flow advance.
        final m = usedBlockMargins(isFloat ? null : style, inlineSize);
        var offset =
            isFloat ? flowOffset : margins.offsetBefore(flowOffset, m.start);
        if (isFloat && leftFloat + rightFloat + image.width > inlineSize) {
          // A new float cannot share the current line with the existing
          // floats.  Start a fresh float band below their bottom edge.
          offset = floatBottom > flowOffset ? floatBottom : flowOffset;
          leftFloat = 0;
          rightFloat = 0;
          flowOffset = offset;
        }
        final x =
            float == Float.inlineEnd ? inlineSize - image.width : leftFloat;
        children.add(ImageBox(
            key: child.key,
            inlineOffset: 0,
            blockOffset: offset,
            inlineSize: image.width,
            blockSize: image.height,
            x: x,
            y: offset,
            width: image.width,
            height: image.height,
            writingMode: style.writingMode,
            direction: style.direction,
            computedStyle: style,
            src: image.src,
            alt: image.alt));
        if (isFloat) {
          floatBottom = floatBottom > offset + image.height
              ? floatBottom
              : offset + image.height;
          if (float == Float.inlineEnd) {
            rightFloat += image.width;
            rightFloatBottom = rightFloatBottom > offset + image.height
                ? rightFloatBottom
                : offset + image.height;
          } else {
            leftFloat += image.width;
            leftFloatBottom = leftFloatBottom > offset + image.height
                ? leftFloatBottom
                : offset + image.height;
          }
        } else {
          flowOffset = margins.place(offset, image.height, m.start, m.end);
        }
        continue;
      }
      final text = _textContent(child);
      if (text.isEmpty) continue;
      var cleared = false;
      if (flowOffset >= floatBottom && floatBottom > 0) {
        leftFloat = 0;
        rightFloat = 0;
      }
      final style = child.computedStyle ?? root.computedStyle ?? fallbackStyle;
      final clear = child.style.clear ?? style.clear;
      if (clear != Clear.none) {
        final clearBottom = switch (clear) {
          Clear.inlineStart => leftFloatBottom,
          Clear.inlineEnd => rightFloatBottom,
          Clear.both => floatBottom,
          Clear.none => 0.0,
        };
        if (clearBottom > flowOffset) {
          flowOffset = clearBottom;
          cleared = true;
        }
      }
      // A bare text run at the root is an anonymous inline box (no margins).
      final m = child is ElementBox
          ? usedBlockMargins(style, inlineSize)
          : (start: 0.0, end: 0.0);
      final y = child is ElementBox
          ? margins.offsetBefore(flowOffset, m.start, clearance: cleared)
          : flowOffset;
      final availableInline = (inlineSize - leftFloat - rightFloat)
          .clamp(1.0, inlineSize)
          .toDouble();
      // A leaf paragraph (inline content only) keeps its inline semantics —
      // atomic embeds (page fields, images, footnote markers), per-run
      // styles, alignment and tabs — via [layoutBlockInline]. Containers with
      // nested block children keep the flattened text path.
      final laidOut = child is ElementBox && _isInlineLeaf(child)
          ? layoutLeafBlock(
              node: child,
              key: child.key,
              ownerBlockId: BlockId(_ownerKey(child.key)),
              shaper: shaper,
              style: style,
              inlineSize: availableInline,
              blockOffset: y,
              hyphenator: hyphenator,
              fieldWidths: fieldWidths)
          : layoutBlockText(
              key: child.key,
              text: text,
              ownerBlockId: BlockId(_ownerKey(child.key)),
              shaper: shaper,
              style: style,
              inlineSize: availableInline,
              blockOffset: y,
              hyphenator: hyphenator);
      children.add(_offsetInline(laidOut, leftFloat));
      if (child is ElementBox) {
        flowOffset = margins.place(y, laidOut.blockSize, m.start, m.end);
      } else {
        margins.anonymous();
        flowOffset = y + laidOut.blockSize;
      }
    }
  } else {
    final text = _textContent(root);
    if (text.isNotEmpty) {
      children.add(layoutBlockText(
          key: root.key,
          text: text,
          ownerBlockId: BlockId(_ownerKey(root.key)),
          shaper: shaper,
          style: root.computedStyle ?? fallbackStyle,
          inlineSize: inlineSize,
          hyphenator: hyphenator));
    }
  }
  final style = root.computedStyle ?? fallbackStyle;
  final blockSize = children.fold<double>(0, (max, box) {
    final bottom = box.blockOffset + box.blockSize;
    return bottom > max ? bottom : max;
  });
  return BlockBox(
      key: root.key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: inlineSize,
      blockSize: blockSize,
      x: 0,
      y: 0,
      width: inlineSize,
      height: blockSize,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      children: children);
}

LayoutBox _offsetInline(LayoutBox source, double delta) {
  if (delta == 0) return source;
  if (source is BlockBox) {
    return BlockBox(
        key: source.key,
        inlineOffset: source.inlineOffset + delta,
        blockOffset: source.blockOffset,
        inlineSize: source.inlineSize,
        blockSize: source.blockSize,
        x: source.x + delta,
        y: source.y,
        width: source.width,
        height: source.height,
        writingMode: source.writingMode,
        direction: source.direction,
        computedStyle: source.computedStyle,
        usedStyle: source.usedStyle,
        children: source.children
            .map((child) => _offsetInline(child, delta))
            .toList(),
        ownerBlockId: source.ownerBlockId,
        metadata: source.metadata);
  }
  if (source is LineBox) {
    return LineBox(
        key: source.key,
        inlineOffset: source.inlineOffset + delta,
        blockOffset: source.blockOffset,
        inlineSize: source.inlineSize,
        blockSize: source.blockSize,
        x: source.x + delta,
        y: source.y,
        width: source.width,
        height: source.height,
        writingMode: source.writingMode,
        direction: source.direction,
        computedStyle: source.computedStyle,
        usedStyle: source.usedStyle,
        children: source.children
            .map((child) => _offsetInline(child, delta))
            .toList(),
        baseline: source.baseline,
        ownerBlockId: source.ownerBlockId,
        offsetStart: source.offsetStart,
        endsWithHyphen: source.endsWithHyphen,
        isBlockBoundaryLine: source.isBlockBoundaryLine);
  }
  if (source is TextRunBox) {
    return source.copyWith(
        inlineOffset: source.inlineOffset + delta, x: source.x + delta);
  }
  return source;
}

/// Shared inputs of the table / cell formatting contexts.
class _FlowContext {
  final TextShaper shaper;
  final ComputedStyle fallbackStyle;
  final Hyphenator? hyphenator;
  final Map<String, double>? fieldWidths;

  /// Intrinsic-size memo of one template layout call (auto table layout).
  final IntrinsicSizesCache intrinsics;

  const _FlowContext({
    required this.shaper,
    required this.fallbackStyle,
    required this.hyphenator,
    required this.fieldWidths,
    required this.intrinsics,
  });

  _FlowContext withFallback(ComputedStyle style) => _FlowContext(
      shaper: shaper,
      fallbackStyle: style,
      hyphenator: hyphenator,
      fieldWidths: fieldWidths,
      intrinsics: intrinsics);
}

class _RowGroup {
  final String key;
  final List<ElementBox> cells;
  const _RowGroup(this.key, this.cells);
}

/// TS `anonymousBlockKey`: the key of an anonymous row / cell / block box.
String _anonymousBlockKey(String parentKey, int positionalIndex) =>
    '$parentKey/anon[$positionalIndex]';

Display? _displayOf(ElementBox node) =>
    node.computedStyle?.display ?? node.style.display;

/// A table child is a row when it says so; an UNSTYLED element (no display
/// at all, e.g. a hand-built uncascaded tree) keeps the legacy row reading.
bool _isRowElement(RenderNode node) =>
    node is ElementBox &&
    (_displayOf(node) == Display.tableRow || _displayOf(node) == null);

bool _isCellElement(RenderNode node) =>
    node is ElementBox &&
    (_displayOf(node) == Display.tableCell || _displayOf(node) == null);

/// TS `groupTableRows` + `groupRowCells`: bare cells (and any other non-row
/// content) directly in the table form anonymous rows; non-cell content in a
/// row forms anonymous cells (`<parent>/anon[<index>]`).
List<_RowGroup> _groupTableRows(ElementBox table, ComputedStyle tableStyle) {
  final out = <_RowGroup>[];
  List<RenderNode>? pending;
  void flush() {
    final content = pending;
    if (content == null) return;
    final key = _anonymousBlockKey(table.key, out.length);
    out.add(_RowGroup(key, _groupRowCells(key, content, tableStyle)));
    pending = null;
  }

  for (final child in table.children) {
    if (_isRowElement(child)) {
      flush();
      final row = child as ElementBox;
      out.add(_RowGroup(
          row.key,
          _groupRowCells(
              row.key, row.children, row.computedStyle ?? tableStyle)));
    } else {
      (pending ??= <RenderNode>[]).add(child);
    }
  }
  flush();
  return out;
}

List<ElementBox> _groupRowCells(
    String rowKey, List<RenderNode> children, ComputedStyle rowStyle) {
  final out = <ElementBox>[];
  List<RenderNode>? pending;
  void flush() {
    final content = pending;
    if (content == null) return;
    pending = null;
    // Whitespace-only text between cells produces no anonymous cell.
    if (content.every((n) => n is TextBox && n.text.trim().isEmpty)) return;
    out.add(ElementBox(
        key: _anonymousBlockKey(rowKey, out.length),
        style: const Style(display: Display.tableCell),
        computedStyle: rowStyle,
        children: content));
  }

  for (final child in children) {
    if (_isCellElement(child)) {
      flush();
      out.add(child as ElementBox);
    } else {
      (pending ??= <RenderNode>[]).add(child);
    }
  }
  flush();
  return out;
}

/// TS `table-fc.ts` `layoutTable`: every cell is its own block formatting
/// context laid out at the summed width of the columns it spans. Its block
/// children stack vertically — leaf paragraphs through the IFC
/// ([layoutBlockInline], owned by the PARAGRAPH id so caret / hit-test /
/// selection resolve to paragraph positions and per-run styles, alignment,
/// atomic embeds and layout-field atoms survive), nested tables
/// recursively. The cell box is as tall as its stacked content plus its own
/// padding and borders.
TableBox _layoutTable(ElementBox table, _FlowContext ctx, double inlineSize) {
  final style = table.computedStyle ?? ctx.fallbackStyle;
  final groups = _groupTableRows(table, style);
  final grid = assignPrintTableGrid([
    for (final row in groups)
      [
        for (final cell in row.cells)
          GridCellInput(BlockId(cell.key), cell.metadata)
      ],
  ]);
  final explicit = table.metadata?.columnWidths;
  // TS `layoutTable`: explicit `columnWidths` are fractions of the table's
  // inline size; without them the AUTO layout sizes columns from the cells'
  // min/max-content (CSS 2.1 §17.5.2.2 as TS implements it).
  final widths = explicit != null && explicit.isNotEmpty
      ? resolveTableColumnWidths(explicit, grid.columnCount, inlineSize)
      : autoTableColumnWidths(
          columnIntrinsicsFromGrid(grid, [
            for (final row in groups)
              for (final cell in row.cells)
                computeTableCellIntrinsicSizes(cell, ctx.shaper, ctx.intrinsics,
                    fallbackStyle: style),
          ]),
          inlineSize);
  final placements = {for (final p in grid.cells) p.cellId.value: p};
  final rows = <List<TableCellInput>>[];
  final rowKeys = <String>[];
  for (final row in groups) {
    final cells = <TableCellInput>[];
    for (final cell in row.cells) {
      final placement = placements[cell.key];
      var cellInline = 0.0;
      if (placement != null) {
        for (var c = placement.gridCol;
            c < placement.gridCol + placement.colSpan && c < widths.length;
            c++) {
          cellInline += widths[c];
        }
      }
      final box = _layoutContainer(cell, cellInline, ctx.withFallback(style),
          isCell: true);
      cells.add(TableCellInput(BlockId(cell.key), box, cell.metadata));
    }
    rows.add(cells);
    rowKeys.add(row.key);
  }
  return composeTableLayout(
      key: table.key,
      rows: rows,
      rowKeys: rowKeys,
      inlineSize: inlineSize,
      writingMode: style.writingMode,
      direction: style.direction,
      columnWidths: widths,
      columnWidthsResolved: true,
      headerRowCount: table.metadata?.headerRowCount ?? 0,
      computedStyle: style,
      rowMinHeights: _rowMinHeights(table, groups));
}

/// The px `min-block-size` of each row element (Word row height "pelo
/// menos"); 0 for an anonymous row or one without a minimum.
List<double> _rowMinHeights(ElementBox table, List<_RowGroup> groups) {
  final styles = <String, ComputedStyle?>{
    for (final child in table.children)
      if (child is ElementBox) child.key: child.computedStyle,
  };
  return [
    for (final row in groups)
      switch (styles[row.key]?.minBlockSize) {
        ComputedPxLength(:final value) when value > 0 => value,
        _ => 0.0,
      },
  ];
}

/// Border + padding of a block container, resolved against [inlineSize].
({double inlineStart, double inlineEnd, double blockStart, double blockEnd})
    _chrome(ComputedStyle style, double inlineSize) {
  double len(ComputedLength value) => switch (value) {
        ComputedPxLength(:final value) => value,
        ComputedPercentLength(:final value) => inlineSize * value / 100.0,
      };
  double border(BorderStyle s, double width) =>
      s == BorderStyle.none ? 0.0 : width;
  return (
    inlineStart: len(style.paddingInlineStart) +
        border(style.borderInlineStartStyle, style.borderInlineStartWidth),
    inlineEnd: len(style.paddingInlineEnd) +
        border(style.borderInlineEndStyle, style.borderInlineEndWidth),
    blockStart: len(style.paddingBlockStart) +
        border(style.borderBlockStartStyle, style.borderBlockStartWidth),
    blockEnd: len(style.paddingBlockEnd) +
        border(style.borderBlockEndStyle, style.borderBlockEndWidth),
  );
}

/// Lay out a block container (a table cell, or a nested container inside
/// one) as a BFC: its border + padding inset the content box, then its
/// children flow vertically ([_layoutFlow]). A container holding only inline
/// content (a cell whose text sits directly in it) is its own IFC, owned by
/// the container's id.
BlockBox _layoutContainer(ElementBox node, double inlineSize, _FlowContext ctx,
    {bool isCell = false}) {
  final style = node.computedStyle ?? ctx.fallbackStyle;
  final chrome = _chrome(style, inlineSize);
  final contentInline = (inlineSize - chrome.inlineStart - chrome.inlineEnd)
      .clamp(0.0, double.infinity)
      .toDouble();
  final children = <LayoutBox>[];
  double contentHeight;
  if (_isInlineLeaf(node)) {
    final laid = layoutBlockInline(
        node: node,
        key: node.key,
        ownerBlockId: BlockId(_ownerKey(node.key)),
        shaper: ctx.shaper,
        style: style,
        inlineSize: contentInline,
        hyphenator: ctx.hyphenator,
        fieldWidths: ctx.fieldWidths);
    for (final line in laid.children) {
      children.add(_place(
          line, chrome.inlineStart + line.x, chrome.blockStart + line.y));
    }
    contentHeight = laid.blockSize;
  } else {
    final boundaries = noBlockBoundaries(style, inlineSize);
    contentHeight = _layoutFlow(node, contentInline, ctx.withFallback(style),
        chrome.inlineStart, chrome.blockStart, children,
        noTopBoundary: boundaries.start, noBottomBoundary: boundaries.end);
  }
  final blockSize = chrome.blockStart + contentHeight + chrome.blockEnd;
  return BlockBox(
      key: node.key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: inlineSize,
      blockSize: blockSize,
      x: 0,
      y: 0,
      width: inlineSize,
      height: blockSize,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      children: children,
      ownerBlockId: isCell ? null : BlockId(_ownerKey(node.key)));
}

/// Stack [parent]'s block-level children vertically at ([originX],
/// [originY]) into [out]; returns the stacked content height (including the
/// last child's end margin unless [noBottomBoundary]). Consecutive
/// inline-level children (text / inline elements next to blocks) are wrapped
/// in an anonymous block (`<parent>/anon[<i>]`, TS `group-children`) owned
/// by the parent.
///
/// Block children's `margin-block-*` collapse as in TS `bfc.ts`
/// ([BlockMarginCollapser]): siblings collapse to the larger margin, the
/// first / last child's outer margin is suppressed when the parent has no
/// block-start / block-end padding or border, anonymous inline runs carry no
/// margin.
double _layoutFlow(ElementBox parent, double inlineSize, _FlowContext ctx,
    double originX, double originY, List<LayoutBox> out,
    {required bool noTopBoundary, required bool noBottomBoundary}) {
  var cursor = originY;
  var anonymousIndex = 0;
  List<RenderNode>? pendingInline;
  final margins = BlockMarginCollapser(
      noTopBoundary: noTopBoundary, noBottomBoundary: noBottomBoundary);

  void add(LayoutBox box, ElementBox? source) {
    if (source == null) {
      // Anonymous inline-run box: no margins.
      out.add(_place(box, originX + box.x, cursor));
      margins.anonymous();
      cursor += box.blockSize;
      return;
    }
    final m = usedBlockMargins(source.computedStyle, inlineSize);
    final y = margins.offsetBefore(cursor, m.start);
    cursor = margins.place(y, box.blockSize, m.start, m.end);
    out.add(_place(box, originX + box.x,
        box.blockSize == 0 ? margins.emptyChildOffset : y));
  }

  void flushInline() {
    final content = pendingInline;
    pendingInline = null;
    if (content == null ||
        content.every((n) => n is TextBox && n.text.trim().isEmpty)) {
      return;
    }
    final anonymous = ElementBox(
        key: _anonymousBlockKey(parent.key, anonymousIndex++),
        style: const Style(),
        computedStyle: ctx.fallbackStyle,
        children: content);
    add(
        layoutBlockInline(
            node: anonymous,
            key: anonymous.key,
            ownerBlockId: BlockId(_ownerKey(parent.key)),
            shaper: ctx.shaper,
            style: ctx.fallbackStyle,
            inlineSize: inlineSize,
            hyphenator: ctx.hyphenator,
            fieldWidths: ctx.fieldWidths),
        null);
  }

  for (final child in parent.children) {
    if (child is! ElementBox || _isInlineLevel(child)) {
      (pendingInline ??= <RenderNode>[]).add(child);
      continue;
    }
    flushInline();
    final display = _displayOf(child);
    if (display == Display.none) continue;
    final style = child.computedStyle ?? ctx.fallbackStyle;
    final meta = child.metadata;
    if (meta?.columnWidths != null || display == Display.table) {
      add(_layoutTable(child, ctx, inlineSize), child);
    } else if (meta?.image != null) {
      final image = meta!.image!;
      add(
          ImageBox(
              key: child.key,
              inlineOffset: 0,
              blockOffset: 0,
              inlineSize: image.width,
              blockSize: image.height,
              x: 0,
              y: 0,
              width: image.width,
              height: image.height,
              writingMode: style.writingMode,
              direction: style.direction,
              computedStyle: style,
              src: image.src,
              alt: image.alt),
          child);
    } else if (meta?.horizontalLine == true) {
      add(
          BlockBox(
              key: child.key,
              inlineOffset: 0,
              blockOffset: 0,
              inlineSize: inlineSize,
              blockSize: 1,
              x: 0,
              y: 0,
              width: inlineSize,
              height: 1,
              writingMode: style.writingMode,
              direction: style.direction,
              computedStyle: style,
              ownerBlockId: BlockId(_ownerKey(child.key)),
              metadata: meta),
          child);
    } else if (_isInlineLeaf(child)) {
      add(
          layoutLeafBlock(
              node: child,
              key: child.key,
              ownerBlockId: BlockId(_ownerKey(child.key)),
              shaper: ctx.shaper,
              style: style,
              inlineSize: inlineSize,
              hyphenator: ctx.hyphenator,
              fieldWidths: ctx.fieldWidths),
          child);
    } else {
      add(_layoutContainer(child, inlineSize, ctx), child);
    }
  }
  flushInline();
  return cursor + margins.trailing() - originY;
}

/// Whether [node] participates in its parent's inline formatting context
/// (TS `isInlineChild`): text, inline embeds, inline / inline-block boxes.
bool _isInlineLevel(ElementBox node) {
  if (node.metadata?.embedType != null) return true;
  return switch (_displayOf(node)) {
    Display.inline || Display.inlineBlock || Display.contents => true,
    _ => false,
  };
}

/// [box] moved to ([x], [y]) in its parent's coordinate space. Descendants
/// are parent-relative, so only the box itself is rewritten.
LayoutBox _place(LayoutBox box, double x, double y) {
  if (box.x == x && box.y == y) return box;
  final dx = x - box.x;
  final dy = y - box.y;
  return switch (box) {
    BlockBox() => BlockBox(
        key: box.key,
        inlineOffset: box.inlineOffset + dx,
        blockOffset: box.blockOffset + dy,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: box.children,
        ownerBlockId: box.ownerBlockId,
        metadata: box.metadata),
    LineBox() => LineBox(
        key: box.key,
        inlineOffset: box.inlineOffset + dx,
        blockOffset: box.blockOffset + dy,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        children: box.children,
        baseline: box.baseline,
        ownerBlockId: box.ownerBlockId,
        offsetStart: box.offsetStart,
        endsWithHyphen: box.endsWithHyphen,
        isBlockBoundaryLine: box.isBlockBoundaryLine),
    TableBox() => TableBox(
        key: box.key,
        inlineOffset: box.inlineOffset + dx,
        blockOffset: box.blockOffset + dy,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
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
        headerRowCount: box.headerRowCount),
    ImageBox() => ImageBox(
        key: box.key,
        inlineOffset: box.inlineOffset + dx,
        blockOffset: box.blockOffset + dy,
        inlineSize: box.inlineSize,
        blockSize: box.blockSize,
        x: x,
        y: y,
        width: box.width,
        height: box.height,
        writingMode: box.writingMode,
        direction: box.direction,
        computedStyle: box.computedStyle,
        usedStyle: box.usedStyle,
        src: box.src,
        alt: box.alt),
    _ => box,
  };
}

String _textContent(RenderNode node) {
  if (node is TextBox) return node.text;
  if (node is ElementBox) {
    final parts = <String>[];
    for (final child in node.children) {
      final text = _textContent(child);
      if (text.isNotEmpty) parts.add(text);
    }
    // Element children represent block/container boundaries in a template;
    // text runs remain contiguous because they are TextBox children directly.
    final hasElementChild = node.children.any((child) => child is ElementBox);
    return parts.join(hasElementChild ? '\n' : '');
  }
  return '';
}

/// Whether [node] holds only inline content (text runs and inline/atomic
/// elements) — i.e. it is a leaf paragraph, not a block container.
bool _isInlineLeaf(ElementBox node) {
  for (final child in node.children) {
    if (child is! ElementBox) continue;
    if (child.metadata?.embedType != null) continue;
    // TS `isInlineChild`: an uncascaded display-less element is block-level.
    final display = child.computedStyle?.display ?? child.style.display;
    switch (display) {
      case Display.inline ||
            Display.inlineBlock ||
            Display.none ||
            Display.contents:
        continue;
      default:
        return false;
    }
  }
  return true;
}

String _ownerKey(String key) {
  final slash = key.indexOf('/');
  return slash < 0 ? key : key.substring(0, slash);
}

/// Whether [root] is a raw render tree (no computed style anywhere on its
/// element spine) that declares a `writingMode` or `direction` somewhere.
bool _isRawWithWritingAxis(RenderNode root) {
  var declares = false;
  bool walk(RenderNode node) {
    if (node is! ElementBox) return true;
    if (node.computedStyle != null) return false;
    if (node.style.writingMode != null || node.style.direction != null) {
      declares = true;
    }
    for (final child in node.children) {
      if (!walk(child)) return false;
    }
    return true;
  }

  return walk(root) && declares;
}
