/// Word-style table formatting and table-structure commands (Dart-only).
///
/// Cell formatting is ordinary, JSON-safe block data so it survives
/// undo/redo, collaboration, the binary/JSON serializers and DOCX:
///
/// * `shading` on a `table-cell`: a CSS hex color (`#rrggbb`), Word `w:shd`.
/// * `borders` on a `table-cell`: `{top|right|bottom|left: {width, color,
///   style}}` with `width` in points and `style` `solid` | `none`; a missing
///   side keeps the default grid line (Word `w:tcBorders`).
/// * `verticalAlign` on a `table-cell`: `top` | `middle` | `bottom` (`w:vAlign`).
/// * `cellWidth` on a `table-cell`: percentage (0–100] of the table width,
///   mirrored from `columnWidths` so browser flow honours manual widths.
/// * `rowHeight` on a `table-row`: minimum height in points (`w:trHeight`).
/// * `tableStyle` / `autofit` on a `table`: the gallery style applied and the
///   AutoFit mode (`content` | `window` | `fixed`).
///
/// Every function returns an [OperationResult]; a no-op returns the input
/// [State] unchanged (identical), which [ApplyOperationAction] treats as no
/// change.
library;

import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../state.dart';
import '../table_cell_span.dart';
import '../tw_doc.dart';
import 'insert_tab.dart' show tabEmbedType;

const String cellShadingAttr = 'shading';
const String cellBordersAttr = 'borders';
const String cellVerticalAlignAttr = 'verticalAlign';
const String cellWidthAttr = 'cellWidth';
const String rowHeightAttr = 'rowHeight';
const String tableStyleAttr = 'tableStyle';
const String tableAutofitAttr = 'autofit';

const List<String> borderSides = ['top', 'right', 'bottom', 'left'];

final RegExp _hexColor = RegExp(r'^#[0-9a-fA-F]{6}$');

/// True for a `#rrggbb` color accepted by cell shading and borders.
bool isTableHexColor(Object? value) =>
    value is String && _hexColor.hasMatch(value);

/// One real cell positioned on the table grid.
class TableGridCell {
  final Block cell;
  final int row;
  final int col;
  final int rowSpan;
  final int colSpan;

  const TableGridCell({
    required this.cell,
    required this.row,
    required this.col,
    required this.rowSpan,
    required this.colSpan,
  });

  int get lastRow => row + rowSpan - 1;
  int get lastCol => col + colSpan - 1;
}

/// The positioned cells of [tableId] (HTML-style spans: covered slots have
/// no cell block), plus row ids and the grid column count.
({List<Block> rows, List<TableGridCell> cells, int columns})? tableGridOf(
    State state, BlockId tableId) {
  final table = getBlock(state, tableId);
  if (table == null || table.type != 'table') return null;
  final rows = _children(state, table);
  final occupied = <int>[];
  final cells = <TableGridCell>[];
  var columns = 0;
  for (var r = 0; r < rows.length; r++) {
    var c = 0;
    for (final cell in _children(state, rows[r])) {
      if (cell.type != 'table-cell') continue;
      while (c < occupied.length && occupied[c] > r) {
        c++;
      }
      final rowSpan = spanValue(cell.attrs['rowSpan']) ?? 1;
      final colSpan = spanValue(cell.attrs['colSpan']) ?? 1;
      cells.add(TableGridCell(
          cell: cell, row: r, col: c, rowSpan: rowSpan, colSpan: colSpan));
      for (var k = 0; k < colSpan; k++) {
        while (occupied.length <= c + k) {
          occupied.add(0);
        }
        occupied[c + k] = r + rowSpan;
      }
      c += colSpan;
      if (c > columns) columns = c;
    }
  }
  return (rows: rows, cells: cells, columns: columns);
}

List<Block> _children(State state, Block parent) {
  final out = <Block>[];
  var id = parent.firstChildId;
  final guard = blockCount(state) + 1;
  while (id != null && out.length <= guard) {
    final child = getBlock(state, id);
    if (child == null) break;
    out.add(child);
    id = child.nextSiblingId;
  }
  return out;
}

/// Merge attribute [patches] into blocks: a `null` value removes the key.
/// Blocks whose attrs would not change are skipped; with no effective change
/// the input [state] is returned unchanged.
OperationResult patchBlockAttrs(
  State state,
  Map<BlockId, Map<String, Object?>> patches,
) {
  final effective = <BlockId, Map<String, dynamic>>{};
  for (final entry in patches.entries) {
    final block = getBlock(state, entry.key);
    if (block == null) continue;
    final next = Map<String, dynamic>.of(block.attrs);
    for (final p in entry.value.entries) {
      if (p.value == null) {
        next.remove(p.key);
      } else {
        next[p.key] = p.value;
      }
    }
    if (!twDeepEqual(next, Map<String, dynamic>.of(block.attrs))) {
      effective[entry.key] = next;
    }
  }
  if (effective.isEmpty) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  return applyOperation(state, (doc) {
    for (final entry in effective.entries) {
      final map = doc.getBlockMap(entry.key.value);
      if (map == null) continue;
      map[BlockFields.attrs] = entry.value;
      doc.markDirty(entry.key.value);
    }
  });
}

/// Applies (or clears, with a null/invalid [color]) cell shading.
OperationResult setCellShading(
    State state, Iterable<BlockId> cells, String? color) {
  final value = isTableHexColor(color) ? color!.toLowerCase() : null;
  return patchBlockAttrs(state, {
    for (final id in cells) id: {cellShadingAttr: value},
  });
}

/// Sets the vertical alignment of [cells] (`top` clears the attribute,
/// because it is the default).
OperationResult setCellVerticalAlign(
    State state, Iterable<BlockId> cells, String align) {
  if (align != 'top' && align != 'middle' && align != 'bottom') {
    return OperationResult(state: state, dirtyIds: const {});
  }
  return patchBlockAttrs(state, {
    for (final id in cells)
      id: {cellVerticalAlignAttr: align == 'top' ? null : align},
  });
}

/// The Word Borders gallery presets.
enum TableBorderPreset { all, outside, inside, none, top, bottom, left, right }

Map<String, dynamic> _side(double width, String color) =>
    {'width': width, 'color': color, 'style': 'solid'};

const Map<String, dynamic> _noSide = {
  'width': 0,
  'color': '#000000',
  'style': 'none'
};

/// Applies a border [preset] to the cells of [tableId] inside the grid
/// rectangle [rows] × [cols] (defaults to the whole table). [width] is in
/// points and [color] a `#rrggbb` value.
OperationResult setTableBorders(
  State state,
  BlockId tableId,
  TableBorderPreset preset, {
  double width = 0.5,
  String color = '#000000',
  ({int minRow, int maxRow, int minCol, int maxCol})? region,
}) {
  final grid = tableGridOf(state, tableId);
  if (grid == null || grid.cells.isEmpty) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final safeWidth = width.isFinite && width > 0 ? width.clamp(0.25, 6.0) : 0.5;
  final safeColor = isTableHexColor(color) ? color.toLowerCase() : '#000000';
  final minRow = region?.minRow ?? 0;
  final maxRow = region?.maxRow ?? grid.rows.length - 1;
  final minCol = region?.minCol ?? 0;
  final maxCol = region?.maxCol ?? grid.columns - 1;
  final solid = _side(safeWidth.toDouble(), safeColor);
  final patches = <BlockId, Map<String, Object?>>{};
  for (final slot in grid.cells) {
    if (slot.lastRow < minRow ||
        slot.row > maxRow ||
        slot.lastCol < minCol ||
        slot.col > maxCol) {
      continue;
    }
    final outer = <String, bool>{
      'top': slot.row <= minRow,
      'bottom': slot.lastRow >= maxRow,
      'left': slot.col <= minCol,
      'right': slot.lastCol >= maxCol,
    };
    final raw = slot.cell.attrs[cellBordersAttr];
    final current = <String, dynamic>{
      if (raw is Map)
        for (final e in raw.entries)
          if (e.key is String && e.value is Map) e.key as String: e.value,
    };
    for (final side in borderSides) {
      final isOuter = outer[side]!;
      final apply = switch (preset) {
        TableBorderPreset.all => true,
        TableBorderPreset.none => true,
        TableBorderPreset.outside => isOuter,
        TableBorderPreset.inside => !isOuter,
        TableBorderPreset.top => side == 'top' && isOuter,
        TableBorderPreset.bottom => side == 'bottom' && isOuter,
        TableBorderPreset.left => side == 'left' && isOuter,
        TableBorderPreset.right => side == 'right' && isOuter,
      };
      if (!apply) continue;
      current[side] =
          preset == TableBorderPreset.none ? Map.of(_noSide) : Map.of(solid);
    }
    patches[slot.cell.id] = {cellBordersAttr: current};
  }
  return patchBlockAttrs(state, patches);
}

/// A table-style gallery entry.
class TableStylePreset {
  final String id;
  final String label;
  final String? headerShading;
  final String? bandShading;
  final String? borderColor;
  final double borderWidth;
  final bool outerOnly;
  final bool boldHeader;

  const TableStylePreset({
    required this.id,
    required this.label,
    this.headerShading,
    this.bandShading,
    this.borderColor,
    this.borderWidth = 0.5,
    this.outerOnly = false,
    this.boldHeader = false,
  });
}

/// The built-in Word-like table style gallery.
const List<TableStylePreset> tableStylePresets = [
  TableStylePreset(
      id: 'grid', label: 'Tabela de grade', borderColor: '#000000'),
  TableStylePreset(id: 'plain', label: 'Tabela simples'),
  TableStylePreset(
      id: 'grid-header',
      label: 'Grade com cabeçalho',
      borderColor: '#8eaadb',
      headerShading: '#d9e2f3',
      boldHeader: true),
  TableStylePreset(
      id: 'banded',
      label: 'Listras',
      borderColor: '#bfbfbf',
      bandShading: '#f2f2f2'),
  TableStylePreset(
      id: 'banded-header',
      label: 'Listras com cabeçalho',
      borderColor: '#9cc2e5',
      headerShading: '#bdd6ee',
      bandShading: '#deeaf6',
      boldHeader: true),
  TableStylePreset(
      id: 'accent',
      label: 'Destaque',
      borderColor: '#70ad47',
      borderWidth: 1,
      headerShading: '#e2efd9',
      outerOnly: true,
      boldHeader: true),
];

TableStylePreset? tableStylePresetById(String id) {
  for (final preset in tableStylePresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// Applies gallery [preset] to the whole table: cell shading, borders and
/// (optionally) bold header text, recorded under `tableStyle`.
OperationResult applyTableStyle(
    State state, BlockId tableId, TableStylePreset preset) {
  final grid = tableGridOf(state, tableId);
  final table = getBlock(state, tableId);
  if (grid == null || table == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final rawHeader = table.attrs['headerRowCount'];
  final headerRows = rawHeader is int && rawHeader > 0 ? rawHeader : 1;
  final hasHeader = preset.headerShading != null || preset.boldHeader;
  final patches = <BlockId, Map<String, Object?>>{
    tableId: {tableStyleAttr: preset.id},
  };
  final boldCells = <BlockId>{};
  for (final slot in grid.cells) {
    final header = hasHeader && slot.row < headerRows;
    String? shading;
    if (header) {
      shading = preset.headerShading;
    } else if (preset.bandShading != null) {
      final bodyIndex = slot.row - (hasHeader ? headerRows : 0);
      if (bodyIndex.isEven) shading = preset.bandShading;
    }
    Map<String, dynamic> borders;
    final color = preset.borderColor;
    if (color == null) {
      borders = {for (final side in borderSides) side: Map.of(_noSide)};
    } else {
      borders = {};
      for (final side in borderSides) {
        final outer = switch (side) {
          'top' => slot.row == 0,
          'bottom' => slot.lastRow >= grid.rows.length - 1,
          'left' => slot.col == 0,
          _ => slot.lastCol >= grid.columns - 1,
        };
        borders[side] = preset.outerOnly && !outer
            ? (header && side == 'bottom'
                ? _side(preset.borderWidth, color)
                : Map.of(_noSide))
            : _side(preset.borderWidth, color);
      }
    }
    patches[slot.cell.id] = {
      cellShadingAttr: shading,
      cellBordersAttr: borders,
    };
    if (header && preset.boldHeader) boldCells.add(slot.cell.id);
  }
  final styled = patchBlockAttrs(state, patches);
  if (boldCells.isEmpty) return styled;
  final bolded = _setBoldInCells(styled.state, boldCells);
  return OperationResult(
    state: bolded.state,
    dirtyIds: {...styled.dirtyIds, ...bolded.dirtyIds},
  );
}

OperationResult _setBoldInCells(State state, Set<BlockId> cells) {
  final updates = <BlockId, InlineContent>{};
  for (final cellId in cells) {
    final cell = getBlock(state, cellId);
    if (cell == null) continue;
    for (final leaf in _leavesOf(state, cell)) {
      final content = leaf.inlineContent;
      if (content == null || content.items.isEmpty) continue;
      var changed = false;
      final items = [
        for (final item in content.items)
          if (item is TextItem && item.attrs['bold'] != true)
            () {
              changed = true;
              return TextItem(
                  text: item.text, attrs: {...item.attrs, 'bold': true});
            }()
          else
            item,
      ];
      if (changed) {
        updates[leaf.id] = InlineContent(mergeAdjacentTextItems(items));
      }
    }
  }
  if (updates.isEmpty) return OperationResult(state: state, dirtyIds: const {});
  return applyOperation(state, (doc) {
    for (final entry in updates.entries) {
      final map = doc.getBlockMap(entry.key.value);
      if (map == null) continue;
      map[BlockFields.inlineContent] = entry.value;
      doc.markDirty(entry.key.value);
    }
  });
}

List<Block> _leavesOf(State state, Block container) {
  final out = <Block>[];
  void walk(Block block) {
    if (block.inlineContent != null) {
      out.add(block);
      return;
    }
    for (final child in _children(state, block)) {
      walk(child);
    }
  }

  walk(container);
  return out;
}

/// Clears every cell format and the gallery style of [tableId].
OperationResult clearTableStyle(State state, BlockId tableId) {
  final grid = tableGridOf(state, tableId);
  if (grid == null) return OperationResult(state: state, dirtyIds: const {});
  return patchBlockAttrs(state, {
    tableId: {tableStyleAttr: null},
    for (final slot in grid.cells)
      slot.cell.id: {cellShadingAttr: null, cellBordersAttr: null},
  });
}

List<double> _normalizedWidths(List<double> widths) {
  final sum = widths.fold<double>(0, (a, b) => a + b);
  if (sum <= 0) return [for (final _ in widths) 1 / widths.length];
  return [for (final w in widths) w / sum];
}

List<double> _currentWidths(Block table, int columns) {
  final raw = table.attrs['columnWidths'];
  if (raw is List &&
      raw.length == columns &&
      raw.every((w) => w is num && w.isFinite && w > 0)) {
    return _normalizedWidths([for (final w in raw) (w as num).toDouble()]);
  }
  return [for (var k = 0; k < columns; k++) 1 / columns];
}

double _round4(double v) => (v * 10000).roundToDouble() / 10000;

OperationResult _writeWidths(State state, BlockId tableId, List<double> widths,
    {Map<String, Object?> tableExtra = const {}}) {
  final grid = tableGridOf(state, tableId);
  if (grid == null) return OperationResult(state: state, dirtyIds: const {});
  final rounded = [for (final w in widths) _round4(w)];
  final patches = <BlockId, Map<String, Object?>>{
    tableId: {'columnWidths': rounded, ...tableExtra},
  };
  for (final slot in grid.cells) {
    var sum = 0.0;
    for (var k = slot.col; k <= slot.lastCol && k < widths.length; k++) {
      sum += widths[k];
    }
    patches[slot.cell.id] = {cellWidthAttr: _round4(sum * 100)};
  }
  return patchBlockAttrs(state, patches);
}

/// Distribui colunas: every grid column receives the same width.
OperationResult distributeTableColumns(State state, BlockId tableId) {
  final grid = tableGridOf(state, tableId);
  if (grid == null || grid.columns == 0) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  return _writeWidths(state, tableId,
      [for (var k = 0; k < grid.columns; k++) 1 / grid.columns]);
}

/// Sets grid column [column] to [fraction] (0–1) of the table width and
/// scales the remaining columns proportionally.
OperationResult setTableColumnWidth(
    State state, BlockId tableId, int column, double fraction) {
  final grid = tableGridOf(state, tableId);
  final table = getBlock(state, tableId);
  if (grid == null ||
      table == null ||
      column < 0 ||
      column >= grid.columns ||
      !fraction.isFinite) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final columns = grid.columns;
  if (columns == 1) return _writeWidths(state, tableId, const [1.0]);
  final target = fraction.clamp(0.02, 0.98).toDouble();
  final widths = _currentWidths(table, columns);
  final others = 1 - widths[column];
  final next = <double>[];
  for (var k = 0; k < columns; k++) {
    if (k == column) {
      next.add(target);
    } else {
      next.add(others <= 0
          ? (1 - target) / (columns - 1)
          : widths[k] / others * (1 - target));
    }
  }
  return _writeWidths(state, tableId, next);
}

/// Sets (or clears, with null) the minimum height of [rows] in points.
OperationResult setTableRowHeight(
    State state, Iterable<BlockId> rows, double? heightPt) {
  final value = heightPt != null && heightPt.isFinite && heightPt > 0
      ? (heightPt * 100).roundToDouble() / 100
      : null;
  return patchBlockAttrs(state, {
    for (final id in rows) id: {rowHeightAttr: value},
  });
}

/// AutoFit: `content` shrinks the table to its content, `window` fills the
/// text width and `fixed` freezes the current column widths.
OperationResult setTableAutofit(State state, BlockId tableId, String mode) {
  final grid = tableGridOf(state, tableId);
  final table = getBlock(state, tableId);
  if (grid == null || table == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  switch (mode) {
    case 'content':
      return patchBlockAttrs(state, {
        tableId: {tableAutofitAttr: 'content'},
        for (final slot in grid.cells) slot.cell.id: {cellWidthAttr: null},
      });
    case 'window':
      return patchBlockAttrs(state, {
        tableId: {tableAutofitAttr: null},
      });
    case 'fixed':
      return _writeWidths(state, tableId, _currentWidths(table, grid.columns),
          tableExtra: {tableAutofitAttr: 'fixed'});
  }
  return OperationResult(state: state, dirtyIds: const {});
}

// ── Structure: sort, convert ────────────────────────────────────────────

/// Plain text of every leaf inside [block] (paragraphs joined by a space).
String blockPlainText(State state, Block block) {
  final parts = <String>[];
  for (final leaf in _leavesOf(state, block)) {
    final buffer = StringBuffer();
    for (final item in leaf.inlineContent!.items) {
      if (item is TextItem) buffer.write(item.text);
      if (item is EmbedItem && item.embedType == tabEmbedType) {
        buffer.write('\t');
      }
    }
    parts.add(buffer.toString());
  }
  return parts.join(' ').trim();
}

/// Sort-key kinds offered by the Classificar dialog.
enum TableSortType { text, number, date }

num? _parseNumber(String text) {
  final cleaned = text
      .replaceAll(RegExp(r'[^\d,.\-]'), '')
      .replaceAll('.', '')
      .replaceAll(',', '.');
  return num.tryParse(cleaned);
}

DateTime? _parseDate(String text) {
  final match =
      RegExp(r'(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})').firstMatch(text);
  if (match != null) {
    var year = int.parse(match.group(3)!);
    if (year < 100) year += 2000;
    return DateTime(
        year, int.parse(match.group(2)!), int.parse(match.group(1)!));
  }
  return DateTime.tryParse(text.trim());
}

int _compareKeys(String a, String b, TableSortType type) {
  switch (type) {
    case TableSortType.number:
      final x = _parseNumber(a);
      final y = _parseNumber(b);
      if (x == null && y == null) break;
      if (x == null) return 1;
      if (y == null) return -1;
      return x.compareTo(y);
    case TableSortType.date:
      final x = _parseDate(a);
      final y = _parseDate(b);
      if (x == null && y == null) break;
      if (x == null) return 1;
      if (y == null) return -1;
      return x.compareTo(y);
    case TableSortType.text:
      break;
  }
  return _foldAccents(a.toLowerCase()).compareTo(_foldAccents(b.toLowerCase()));
}

String _foldAccents(String text) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    final index = from.indexOf(char);
    buffer.write(index < 0 ? char : to[index]);
  }
  return buffer.toString();
}

/// Sorts the body rows of [tableId] by the text of grid [column].
///
/// Header rows (`headerRowCount`, or the first row when [hasHeader]) stay in
/// place. Like Word, a table whose body rows contain vertically merged cells
/// is not sorted (the input state is returned).
OperationResult sortTableRows(
  State state,
  BlockId tableId, {
  required int column,
  bool descending = false,
  TableSortType type = TableSortType.text,
  bool hasHeader = false,
}) {
  final grid = tableGridOf(state, tableId);
  final table = getBlock(state, tableId);
  if (grid == null || table == null || grid.rows.length < 2) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final rawHeader = table.attrs['headerRowCount'];
  var headerRows = rawHeader is int && rawHeader > 0 ? rawHeader : 0;
  if (hasHeader && headerRows == 0) headerRows = 1;
  if (headerRows >= grid.rows.length - 1) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  for (final slot in grid.cells) {
    if (slot.row >= headerRows && slot.rowSpan > 1) {
      return OperationResult(state: state, dirtyIds: const {});
    }
  }
  final keys = <BlockId, String>{};
  for (final slot in grid.cells) {
    if (slot.col <= column && column <= slot.lastCol) {
      keys[grid.rows[slot.row].id] = blockPlainText(state, slot.cell);
    }
  }
  final body = grid.rows.sublist(headerRows);
  final indexed = [for (var i = 0; i < body.length; i++) (i, body[i])];
  indexed.sort((a, b) {
    var result = _compareKeys(keys[a.$2.id] ?? '', keys[b.$2.id] ?? '', type);
    if (descending) result = -result;
    return result != 0 ? result : a.$1.compareTo(b.$1);
  });
  final order = [
    ...grid.rows.sublist(0, headerRows).map((r) => r.id),
    ...indexed.map((e) => e.$2.id),
  ];
  if (List.generate(order.length, (i) => order[i] == grid.rows[i].id)
      .every((same) => same)) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  return applyOperation(state, (doc) {
    _relinkChildren(doc, tableId, order);
  });
}

void _relinkChildren(TwDoc doc, BlockId parentId, List<BlockId> order) {
  for (var i = 0; i < order.length; i++) {
    final map = doc.getBlockMap(order[i].value);
    if (map == null) continue;
    if (i == 0) {
      map.remove(BlockFields.prevSiblingId);
    } else {
      map[BlockFields.prevSiblingId] = order[i - 1].value;
    }
    if (i == order.length - 1) {
      map.remove(BlockFields.nextSiblingId);
    } else {
      map[BlockFields.nextSiblingId] = order[i + 1].value;
    }
    doc.markDirty(order[i].value);
  }
  final parent = doc.getBlockMap(parentId.value);
  if (parent != null && order.isNotEmpty) {
    parent[BlockFields.firstChildId] = order.first.value;
    parent[BlockFields.lastChildId] = order.last.value;
    doc.markDirty(parentId.value);
  }
}

/// Separator used by the table ↔ text converters.
enum TableTextSeparator { tab, semicolon, comma, paragraph }

List<List<InlineItem>> _splitItems(
    List<InlineItem> items, TableTextSeparator separator) {
  final parts = <List<InlineItem>>[<InlineItem>[]];
  final char = switch (separator) {
    TableTextSeparator.semicolon => ';',
    TableTextSeparator.comma => ',',
    _ => null,
  };
  for (final item in items) {
    if (separator == TableTextSeparator.tab &&
        item is EmbedItem &&
        item.embedType == tabEmbedType) {
      parts.add(<InlineItem>[]);
      continue;
    }
    if (item is TextItem &&
        (char != null || separator == TableTextSeparator.tab)) {
      final splitter = char ?? '\t';
      final pieces = item.text.split(splitter);
      for (var k = 0; k < pieces.length; k++) {
        if (k > 0) parts.add(<InlineItem>[]);
        var text = pieces[k];
        if (char != null) text = text.trimLeft();
        if (text.isNotEmpty)
          parts.last.add(TextItem(text: text, attrs: item.attrs));
      }
      continue;
    }
    parts.last.add(item);
  }
  return parts;
}

/// Converts sibling text paragraphs [paragraphIds] (main tree, same parent,
/// contiguous) into a table, splitting each paragraph at [separator]. Returns
/// the result and the first new cell paragraph, or null when the selection
/// cannot be converted.
({OperationResult result, BlockId firstParagraph, BlockId tableId})?
    convertTextToTable(
  State state,
  List<BlockId> paragraphIds,
  TableTextSeparator separator,
  IdAllocator allocator,
) {
  if (paragraphIds.isEmpty) return null;
  final blocks = <Block>[];
  for (final id in paragraphIds) {
    final block = getBlock(state, id);
    if (block == null ||
        block.inlineContent == null ||
        block.parentId == null ||
        (block.type != 'paragraph' &&
            block.type != 'heading' &&
            block.type != 'list-item')) {
      return null;
    }
    if (blocks.isNotEmpty &&
        (block.parentId != blocks.first.parentId ||
            blocks.last.nextSiblingId != block.id)) {
      return null;
    }
    blocks.add(block);
  }
  final parentId = blocks.first.parentId!;
  final parent = getBlock(state, parentId);
  if (parent == null ||
      parent.type == 'table-cell' ||
      parent.type == 'table-row') {
    return null;
  }
  final rows = [
    for (final block in blocks)
      separator == TableTextSeparator.paragraph
          ? [block.inlineContent!.items.toList()]
          : _splitItems(block.inlineContent!.items, separator),
  ];
  var columns = 1;
  for (final row in rows) {
    if (row.length > columns) columns = row.length;
  }
  if (columns > 63) return null;
  final tableId = allocator.allocate();
  final rowIds = [for (final _ in rows) allocator.allocate()];
  final cellIds = [
    for (final _ in rows)
      [for (var c = 0; c < columns; c++) allocator.allocate()]
  ];
  final paraIds = [
    for (final _ in rows)
      [for (var c = 0; c < columns; c++) allocator.allocate()]
  ];
  final before = blocks.first.prevSiblingId;
  final after = blocks.last.nextSiblingId;
  final trailing = after == null ? allocator.allocate() : null;
  final widths = [for (var c = 0; c < columns; c++) _round4(1 / columns)];
  final result = applyOperation(state, (doc) {
    for (final block in blocks) {
      doc.deleteBlock(block.id.value);
    }
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < columns; c++) {
        final items = c < rows[r].length ? rows[r][c] : const <InlineItem>[];
        doc.setBlockMap(cellIds[r][c].value, {
          BlockFields.type: 'table-cell',
          BlockFields.attrs: <String, dynamic>{},
          BlockFields.parentId: rowIds[r].value,
          if (c > 0) BlockFields.prevSiblingId: cellIds[r][c - 1].value,
          if (c < columns - 1)
            BlockFields.nextSiblingId: cellIds[r][c + 1].value,
          BlockFields.firstChildId: paraIds[r][c].value,
          BlockFields.lastChildId: paraIds[r][c].value,
        });
        doc.setBlockMap(paraIds[r][c].value, {
          BlockFields.type: 'paragraph',
          BlockFields.attrs: <String, dynamic>{},
          BlockFields.parentId: cellIds[r][c].value,
          BlockFields.inlineContent:
              InlineContent(mergeAdjacentTextItems(items)),
        });
      }
      doc.setBlockMap(rowIds[r].value, {
        BlockFields.type: 'table-row',
        BlockFields.attrs: <String, dynamic>{},
        BlockFields.parentId: tableId.value,
        if (r > 0) BlockFields.prevSiblingId: rowIds[r - 1].value,
        if (r < rows.length - 1) BlockFields.nextSiblingId: rowIds[r + 1].value,
        BlockFields.firstChildId: cellIds[r].first.value,
        BlockFields.lastChildId: cellIds[r].last.value,
      });
    }
    final next = after ?? trailing!;
    doc.setBlockMap(tableId.value, {
      BlockFields.type: 'table',
      BlockFields.attrs: <String, dynamic>{'columnWidths': widths},
      BlockFields.parentId: parentId.value,
      if (before != null) BlockFields.prevSiblingId: before.value,
      BlockFields.nextSiblingId: next.value,
      BlockFields.firstChildId: rowIds.first.value,
      BlockFields.lastChildId: rowIds.last.value,
    });
    if (trailing != null) {
      doc.setBlockMap(trailing.value, {
        BlockFields.type: 'paragraph',
        BlockFields.attrs: <String, dynamic>{},
        BlockFields.parentId: parentId.value,
        BlockFields.prevSiblingId: tableId.value,
        BlockFields.inlineContent: const InlineContent([]),
      });
    } else {
      doc.getBlockMap(after!.value)?[BlockFields.prevSiblingId] = tableId.value;
      doc.markDirty(after.value);
    }
    if (before != null) {
      doc.getBlockMap(before.value)?[BlockFields.nextSiblingId] = tableId.value;
      doc.markDirty(before.value);
    }
    final parentMap = doc.getBlockMap(parentId.value);
    if (parentMap != null) {
      if (before == null) parentMap[BlockFields.firstChildId] = tableId.value;
      if (trailing != null) parentMap[BlockFields.lastChildId] = trailing.value;
      doc.markDirty(parentId.value);
    }
  });
  return (
    result: result,
    firstParagraph: paraIds.first.first,
    tableId: tableId,
  );
}

/// Converts [tableId] into one paragraph per row, the cells joined by
/// [separator] (a tab atom, `;` or `,`), or one paragraph per cell for
/// [TableTextSeparator.paragraph]. Inline formatting is preserved.
({OperationResult result, BlockId firstParagraph})? convertTableToText(
  State state,
  BlockId tableId,
  TableTextSeparator separator,
  IdAllocator allocator,
) {
  final grid = tableGridOf(state, tableId);
  final table = getBlock(state, tableId);
  if (grid == null || table == null || table.parentId == null) return null;
  final parentId = table.parentId!;
  final lines = <List<InlineItem>>[];
  for (var r = 0; r < grid.rows.length; r++) {
    final cells = grid.cells.where((slot) => slot.row == r).toList()
      ..sort((a, b) => a.col.compareTo(b.col));
    if (separator == TableTextSeparator.paragraph) {
      for (final slot in cells) {
        for (final leaf in _leavesOf(state, slot.cell)) {
          lines.add(leaf.inlineContent!.items.toList());
        }
      }
      continue;
    }
    final line = <InlineItem>[];
    for (var k = 0; k < cells.length; k++) {
      if (k > 0) {
        line.add(switch (separator) {
          TableTextSeparator.semicolon => const TextItem(text: ';'),
          TableTextSeparator.comma => const TextItem(text: ','),
          _ => const EmbedItem(embedType: tabEmbedType),
        });
      }
      final leaves = _leavesOf(state, cells[k].cell);
      for (var p = 0; p < leaves.length; p++) {
        if (p > 0) line.add(const TextItem(text: ' '));
        line.addAll(leaves[p].inlineContent!.items);
      }
    }
    lines.add(line);
  }
  if (lines.isEmpty) lines.add(<InlineItem>[]);
  final ids = [for (final _ in lines) allocator.allocate()];
  final subtree = <BlockId>{};
  void collect(Block block) {
    subtree.add(block.id);
    for (final child in _children(state, block)) {
      collect(child);
    }
  }

  collect(table);
  final before = table.prevSiblingId;
  final after = table.nextSiblingId;
  final result = applyOperation(state, (doc) {
    for (final id in subtree) {
      doc.deleteBlock(id.value);
    }
    for (var k = 0; k < lines.length; k++) {
      doc.setBlockMap(ids[k].value, {
        BlockFields.type: 'paragraph',
        BlockFields.attrs: <String, dynamic>{},
        BlockFields.parentId: parentId.value,
        if (k > 0)
          BlockFields.prevSiblingId: ids[k - 1].value
        else if (before != null)
          BlockFields.prevSiblingId: before.value,
        if (k < lines.length - 1)
          BlockFields.nextSiblingId: ids[k + 1].value
        else if (after != null)
          BlockFields.nextSiblingId: after.value,
        BlockFields.inlineContent:
            InlineContent(mergeAdjacentTextItems(lines[k])),
      });
    }
    if (before != null) {
      doc.getBlockMap(before.value)?[BlockFields.nextSiblingId] =
          ids.first.value;
      doc.markDirty(before.value);
    }
    if (after != null) {
      doc.getBlockMap(after.value)?[BlockFields.prevSiblingId] = ids.last.value;
      doc.markDirty(after.value);
    }
    final parentMap = doc.getBlockMap(parentId.value);
    if (parentMap != null) {
      if (before == null) parentMap[BlockFields.firstChildId] = ids.first.value;
      if (after == null) parentMap[BlockFields.lastChildId] = ids.last.value;
      doc.markDirty(parentId.value);
    }
  });
  return (result: result, firstParagraph: ids.first);
}

/// Moves block [blockId] one position up (`delta < 0`) or down among its
/// siblings (Word's Alt+Shift+↑/↓). Returns the input state when the block
/// is already at that edge.
OperationResult moveBlockAmongSiblings(
    State state, BlockId blockId, int delta) {
  final block = getBlock(state, blockId);
  if (block == null || block.parentId == null || delta == 0) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final parent = getBlock(state, block.parentId!);
  if (parent == null) return OperationResult(state: state, dirtyIds: const {});
  final order = _children(state, parent).map((b) => b.id).toList();
  final index = order.indexOf(blockId);
  final target = index + (delta < 0 ? -1 : 1);
  if (index < 0 || target < 0 || target >= order.length) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  final other = getBlock(state, order[target]);
  // Never move an object past the paragraph that must follow it (invariant
  // I), and never swap with a structural container (section, table row).
  if (other == null || other.inlineContent == null) {
    return OperationResult(state: state, dirtyIds: const {});
  }
  order[index] = order[target];
  order[target] = blockId;
  return applyOperation(state, (doc) {
    _relinkChildren(doc, parent.id, order);
  });
}

/// Attr-bag helper kept public for the UI: the border map of [cell].
Map<String, Map<String, dynamic>> cellBordersOf(ReadonlyAttrs attrs) {
  final raw = attrs[cellBordersAttr];
  if (raw is! Map) return const {};
  return {
    for (final e in raw.entries)
      if (e.key is String && e.value is Map)
        e.key as String: Map<String, dynamic>.from(e.value as Map),
  };
}
