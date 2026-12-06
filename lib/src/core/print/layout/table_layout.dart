/// Geometry composition for the print table formatting context.
library;

import '../../render/layout_metadata.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart' show VerticalAlign;
import '../../styles/writing_mode.dart';
import 'layout_box.dart';
import 'table_column_sizing.dart' show autoTableColumnWidths;
import 'table_grid.dart';

class TableCellInput {
  final BlockId key;
  final LayoutBox box;
  final LayoutBoxMetadata? metadata;
  const TableCellInput(this.key, this.box, [this.metadata]);
}

/// Compose positioned table geometry from per-cell interior boxes.
///
/// [columnWidths] follows the TS table FC contract: fractions of
/// [inlineSize] (see [resolveTableColumnWidths]); pass
/// [columnWidthsResolved] when they are already used px widths (the caller
/// laid the cell interiors out at those widths).
///
/// Row heights follow TS `table-fc.ts` Pass B/C: a row is as tall as its
/// tallest single-row cell; a rowSpan cell taller than the rows it spans
/// distributes the deficit across them (proportionally to their current
/// heights, equally when all are zero). Cell boxes are positioned
/// ROW-relative (block offset 0 inside their [TableRowBox]) and are as tall
/// as the rows they span.
TableBox composeTableLayout({
  required String key,
  required List<List<TableCellInput>> rows,
  required double inlineSize,
  required WritingMode writingMode,
  required Direction direction,
  List<double>? columnWidths,
  bool columnWidthsResolved = false,
  List<String>? rowKeys,
  int headerRowCount = 0,
  dynamic computedStyle,
  dynamic usedStyle,
  List<double>? rowMinHeights,
}) {
  final grid = assignPrintTableGrid([
    for (final row in rows)
      [for (final cell in row) GridCellInput(cell.key, cell.metadata)],
  ]);
  final widths = columnWidthsResolved && columnWidths != null
      ? _padWidths(columnWidths, grid.columnCount)
      : resolveTableColumnWidths(columnWidths, grid.columnCount, inlineSize);
  final heights = List<double>.filled(rows.length, 0);
  final byId = <BlockId, TableCellInput>{
    for (final row in rows)
      for (final cell in row) cell.key: cell,
  };
  // Pass B — base row heights from cells spanning exactly one row.
  final spanning = <({int row, int span, double size})>[];
  for (final placement in grid.cells) {
    final input = byId[placement.cellId];
    if (input == null || placement.gridRow >= heights.length) continue;
    final span =
        placement.rowSpan.clamp(1, heights.length - placement.gridRow).toInt();
    if (span == 1) {
      if (input.box.blockSize > heights[placement.gridRow]) {
        heights[placement.gridRow] = input.box.blockSize;
      }
    } else {
      spanning
          .add((row: placement.gridRow, span: span, size: input.box.blockSize));
    }
  }
  // Pass C — distribute each rowSpan cell's deficit over its rows until
  // stable (heights only grow, so this converges within spanning.length + 1).
  if (spanning.isNotEmpty) {
    var changed = true;
    var iterations = 0;
    while (changed && iterations++ <= spanning.length) {
      changed = false;
      for (final cell in spanning) {
        var current = 0.0;
        for (var r = cell.row; r < cell.row + cell.span; r++) {
          current += heights[r];
        }
        final deficit = cell.size - current;
        if (deficit <= 1e-9) continue;
        for (var r = cell.row; r < cell.row + cell.span; r++) {
          heights[r] += current > 0
              ? deficit * (heights[r] / current)
              : deficit / cell.span;
        }
        changed = true;
      }
    }
  }
  // Word `w:trHeight w:hRule="atLeast"`: a row is at least its minimum.
  if (rowMinHeights != null) {
    for (var r = 0; r < heights.length && r < rowMinHeights.length; r++) {
      if (rowMinHeights[r] > heights[r]) heights[r] = rowMinHeights[r];
    }
  }
  final xOffsets = _offsets(widths);
  final yOffsets = _offsets(heights);
  final cellsByRow = List.generate(rows.length, (_) => <LayoutBox>[]);
  for (final placement in grid.cells) {
    final input = byId[placement.cellId];
    if (input == null) continue;
    if (placement.gridRow >= cellsByRow.length) continue;
    final cellWidth = _sum(widths, placement.gridCol, placement.colSpan);
    final cellHeight = _sum(heights, placement.gridRow, placement.rowSpan);
    // Row-relative: the enclosing TableRowBox already carries the row's
    // block offset (TS `createTableCellBox(key, inlineOffset, 0, ...)`).
    cellsByRow[placement.gridRow].add(TableCellBox(
        key: input.box.key,
        inlineOffset: xOffsets[placement.gridCol],
        blockOffset: 0,
        inlineSize: cellWidth,
        blockSize: cellHeight,
        x: xOffsets[placement.gridCol],
        y: 0,
        width: cellWidth,
        height: cellHeight,
        writingMode: writingMode,
        direction: direction,
        computedStyle: input.box.computedStyle,
        usedStyle: input.box.usedStyle,
        children: _alignCellContent(
            input.box is BlockBox
                ? (input.box as BlockBox).children
                : [input.box],
            input.box,
            cellHeight,
            writingMode),
        rowSpan: placement.rowSpan,
        colSpan: placement.colSpan));
  }
  final rowBoxes = <LayoutBox>[];
  for (var row = 0; row < rows.length; row++) {
    rowBoxes.add(TableRowBox(
        key: rowKeys != null && row < rowKeys.length
            ? rowKeys[row]
            : '$key-row-$row',
        inlineOffset: 0,
        blockOffset: yOffsets[row],
        inlineSize: inlineSize,
        blockSize: heights[row],
        x: 0,
        y: yOffsets[row],
        width: inlineSize,
        height: heights[row],
        writingMode: writingMode,
        direction: direction,
        children: cellsByRow[row]));
  }
  return TableBox(
      key: key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: inlineSize,
      blockSize: _sum(heights, 0, heights.length),
      x: 0,
      y: 0,
      width: inlineSize,
      height: _sum(heights, 0, heights.length),
      writingMode: writingMode,
      direction: direction,
      computedStyle: computedStyle,
      usedStyle: usedStyle,
      children: rowBoxes,
      columnWidths: widths,
      rowHeights: heights,
      headerRowCount: headerRowCount);
}

/// Used px column widths for a table of [count] columns laid out at [total].
///
/// Mirrors TS `table-fc.ts`: explicit `columnWidths` are FRACTIONS of the
/// table inline size (create-table writes `1 / cols` each). When every
/// specified width is <= 1 they are treated as fractions (re-normalized when
/// they sum past 1, e.g. DOCX equal weights `[1, 1]`); larger values are
/// legacy px widths. Missing / non-positive columns share the remainder; no
/// widths at all split [total] equally. (Without `columnWidths` the template
/// table FC does not call this: it sizes columns from the cells' intrinsic
/// min/max-content — [autoTableColumnWidths]; this equal split only serves
/// callers that compose pre-laid cells without a render tree.)
List<double> resolveTableColumnWidths(
    List<double>? input, int count, double total) {
  if (count <= 0) return const [];
  final raw = List<double>.generate(
      count, (i) => input != null && i < input.length ? input[i] : 0);
  final positive = raw.where((value) => value > 0);
  final fractional = positive.isNotEmpty && positive.every((v) => v <= 1);
  if (fractional) {
    final sum = positive.fold(0.0, (a, b) => a + b);
    final scale = sum > 1 + 1e-9 ? total / sum : total;
    for (var i = 0; i < raw.length; i++) {
      if (raw[i] > 0) raw[i] *= scale;
    }
  }
  return _normalizeWidths(raw, count, total);
}

List<double> _padWidths(List<double> widths, int count) => [
      for (var i = 0; i < count; i++) i < widths.length ? widths[i] : 0.0,
    ];

List<double> _normalizeWidths(List<double>? input, int count, double total) {
  if (count <= 0) return const [];
  final widths = List<double>.generate(
      count, (i) => input != null && i < input.length ? input[i] : 0);
  final specified = widths.fold(0.0, (sum, value) => sum + value);
  final missing = widths.where((value) => value <= 0).length;
  final remainder = (total - specified).clamp(0, double.infinity).toDouble();
  final fallback = missing > 0 ? remainder / missing : 0.0;
  for (var i = 0; i < widths.length; i++) {
    if (widths[i] <= 0) widths[i] = fallback;
  }
  if (widths.every((value) => value == 0)) {
    final equal = total / count;
    for (var i = 0; i < widths.length; i++) widths[i] = equal;
  }
  return widths;
}

/// CSS `vertical-align: middle | bottom` on a table cell (Word `w:vAlign`):
/// the cell's content moves down by the free block space of its rows.
List<LayoutBox> _alignCellContent(List<LayoutBox> children, LayoutBox content,
    double cellHeight, WritingMode writingMode) {
  if (writingMode != WritingMode.horizontalTb) return children;
  final style = content.computedStyle;
  final align = style is ComputedStyle ? style.verticalAlign : null;
  final factor = switch (align) {
    VerticalAlign.middle => .5,
    VerticalAlign.bottom => 1.0,
    _ => 0.0,
  };
  final free = cellHeight - content.blockSize;
  if (factor == 0 || free <= 1e-9) return children;
  final dy = free * factor;
  return [for (final child in children) translateLayoutBox(child, 0, dy)];
}

List<double> _offsets(List<double> values) {
  final result = List<double>.filled(values.length, 0);
  var sum = 0.0;
  for (var i = 0; i < values.length; i++) {
    result[i] = sum;
    sum += values[i];
  }
  return result;
}

double _sum(List<double> values, int start, int span) {
  var result = 0.0;
  for (var i = start; i < start + span && i < values.length; i++) {
    result += values[i];
  }
  return result;
}
