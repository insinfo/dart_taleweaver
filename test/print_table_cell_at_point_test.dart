import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/table_cell_at_point.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

// Hand-built positioned boxes (horizontal-tb / ltr, so logical == physical).

TextRunBox _text(String key, String text) => TextRunBox(
      key: key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 8.0 * text.length,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 8.0 * text.length,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      text: text,
      offsetLength: text.length,
    );

LineBox _line(String key, String text) => LineBox(
      key: key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 8.0 * text.length,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 8.0 * text.length,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: [_text('$key-run', text)],
    );

TableCellBox _cell(String key, double x, double y, double w, double h,
        {List<LayoutBox>? children, int rowSpan = 1, int colSpan = 1}) =>
    TableCellBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: w,
      blockSize: h,
      x: x,
      y: y,
      width: w,
      height: h,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children ?? [_line('$key-line', key)],
      rowSpan: rowSpan,
      colSpan: colSpan,
    );

TableRowBox _row(
        String key, double y, double w, double h, List<LayoutBox> cells) =>
    TableRowBox(
      key: key,
      inlineOffset: 0,
      blockOffset: y,
      inlineSize: w,
      blockSize: h,
      x: 0,
      y: y,
      width: w,
      height: h,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: cells,
    );

TableBox _table(String key, double x, double y, double w, double h,
        List<LayoutBox> rows) =>
    TableBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: w,
      blockSize: h,
      x: x,
      y: y,
      width: w,
      height: h,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: rows,
    );

BlockBox _block(String key, double x, double y, double w, double h,
        List<LayoutBox> children) =>
    BlockBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: w,
      blockSize: h,
      x: x,
      y: y,
      width: w,
      height: h,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
    );

PageBox _page(int index, List<LayoutBox> children, {BlockBox? headerSlot}) =>
    PageBox(
      key: 'page-$index',
      inlineOffset: 0,
      blockOffset: index * 1000.0,
      inlineSize: 400,
      blockSize: 1000,
      x: 0,
      y: index * 1000.0,
      width: 400,
      height: 1000,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
      headerSlot: headerSlot,
      pageIndex: index,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );

/// cols [200,200], rows [16,16]. A spans col0 rows 0–1 (physical rect
/// [0,0,200,32]); B = row0/col1; C = row1/col1.
TableBox _rowSpanTable({double x = 0, double y = 0, String prefix = ''}) =>
    _table('${prefix}t', x, y, 400, 32, [
      _row('${prefix}r0', 0, 400, 16, [
        _cell('${prefix}a', 0, 0, 200, 32, rowSpan: 2),
        _cell('${prefix}b', 200, 0, 200, 16),
      ]),
      _row('${prefix}r1', 16, 400, 16, [
        _cell('${prefix}c', 200, 0, 200, 16),
      ]),
    ]);

void main() {
  group('locateTableCellAtPoint (positioned-tree cell locator)', () {
    test(
        "locates the owning cell by physical rect — incl. a rowSpan cell's "
        'lower region', () {
      final table = _rowSpanTable();
      expect(locateTableCellAtPoint(table, 50, 8)?.cell.key, 'a');
      expect(locateTableCellAtPoint(table, 250, 8)?.cell.key, 'b');
      expect(locateTableCellAtPoint(table, 250, 24)?.cell.key, 'c');
      // Lower region (y=24 is in row 1's band) -> the spanning cell A, and its
      // returned origin is the TOP row's origin (0,0) — not row 1's.
      final locA = locateTableCellAtPoint(table, 50, 24);
      expect(locA?.cell.key, 'a');
      expect(locA?.absX, 0);
      expect(locA?.absY, 0);
      // A non-spanning cell's origin is its own physical top-left.
      final locC = locateTableCellAtPoint(table, 250, 24);
      expect(locC?.absX, 200);
      expect(locC?.absY, 16);
    });

    test('returns null for a point outside the table', () {
      final table = _table('t', 0, 0, 400, 16, [
        _row('r0', 0, 400, 16, [
          _cell('a', 0, 0, 200, 16),
          _cell('b', 200, 0, 200, 16),
        ]),
      ]);
      expect(locateTableCellAtPoint(table, 50, 9999), isNull); // below
      expect(locateTableCellAtPoint(table, 9999, 8), isNull); // right
    });

    test('returns null for a ragged empty grid slot', () {
      // Row 1 has no cell in col 0 (and A does not span) -> empty slot.
      final table = _table('t', 0, 0, 400, 32, [
        _row('r0', 0, 400, 16, [
          _cell('a', 0, 0, 200, 16),
          _cell('b', 200, 0, 200, 16),
        ]),
        _row('r1', 16, 400, 16, [_cell('c', 200, 0, 200, 16)]),
      ]);
      expect(locateTableCellAtPoint(table, 50, 24), isNull);
    });

    test('nested table resolves to the innermost cell', () {
      final inner = _table('it', 10, 0, 100, 16, [
        _row('ir0', 0, 100, 16, [_cell('inner', 0, 0, 100, 16)]),
      ]);
      final outer = _table('t', 0, 0, 400, 16, [
        _row('r0', 0, 400, 16, [
          _cell('outer', 0, 0, 200, 16, children: [inner]),
          _cell('b', 200, 0, 200, 16),
        ]),
      ]);
      final hit = locateTableCellAtPoint(outer, 50, 8);
      expect(hit?.cell.key, 'inner');
      expect(hit?.absX, 10);
      expect(hit?.absY, 0);
      // Inside the outer cell but outside the nested table -> outer cell.
      expect(locateTableCellAtPoint(outer, 150, 8)?.cell.key, 'outer');
    });

    test('accumulates block offsets and gates on pageIndex (page-local)', () {
      final page0 = _page(0, [
        _block('b0', 0, 0, 400, 100, [_line('l0', 'x')]),
      ]);
      final page1 = _page(1, [
        _block('wrap', 20, 40, 400, 100, [_rowSpanTable(prefix: 'p1')]),
      ]);
      final root = _block('root', 0, 0, 400, 2000, [page0, page1]);
      // Page 1 is walked from its own (0,0) origin: table at (20,40).
      final hit = locateTableCellAtPoint(root, 230, 64, pageIndex: 1);
      expect(hit?.cell.key, 'p1c');
      expect(hit?.absX, 220);
      expect(hit?.absY, 56);
      // Same point on page 0 hits no table.
      expect(locateTableCellAtPoint(root, 230, 64), isNull);
    });

    test('walks the header slot of a page', () {
      final page = _page(0, const [],
          headerSlot:
              _block('hdr', 0, 0, 400, 32, [_rowSpanTable(prefix: 'h')]));
      expect(locateTableCellAtPoint(page, 50, 24)?.cell.key, 'ha');
    });

    test('descends MultiColumnBox columns', () {
      final col0 = _block('col0', 0, 0, 190, 100, [_line('cl', 'x')]);
      final col1 = _block('col1', 210, 0, 190, 100, [
        _table('ct', 0, 0, 190, 16, [
          _row('cr', 0, 190, 16, [_cell('colcell', 0, 0, 190, 16)]),
        ]),
      ]);
      final mc = MultiColumnBox(
        key: 'mc',
        inlineOffset: 0,
        blockOffset: 10,
        inlineSize: 400,
        blockSize: 100,
        x: 0,
        y: 10,
        width: 400,
        height: 100,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        columns: [col0, col1],
        columnGap: 20,
      );
      final hit = locateTableCellAtPoint(mc, 300, 15);
      expect(hit?.cell.key, 'colcell');
      expect(hit?.absX, 210);
      expect(hit?.absY, 10);
      expect(locateTableCellAtPoint(mc, 50, 15), isNull);
    });
  });
}
