// Table cells are block formatting contexts (TS `print/src/layout/table-fc.ts`):
// each cell's block children are laid out as blocks — leaf paragraphs through
// the IFC (owned by the PARAGRAPH id), nested tables recursively — instead of
// flattening the cell's text into one cell-owned paragraph.
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/hit_test.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/template_layout.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

// 400x300 page, 20px margins -> 360x260 content; mock glyph 8px, line 16px.
const _pageConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(400, 300),
  margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20),
);
const _perPage = 16;

LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
      pageConfig: _pageConfig,
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));

LeafBlockNode _p(String text,
        {Map<String, dynamic> attrs = const {}, List<InlineItem>? items}) =>
    LeafBlockNode(
      type: 'paragraph',
      attrs: attrs,
      inlineContent: InlineContent(items ?? [TextItem(text: text)]),
    );

ContainerBlockNode _cell(List<BlockNode> children) =>
    ContainerBlockNode(type: 'table-cell', children: children);

ContainerBlockNode _row(List<ContainerBlockNode> cells) =>
    ContainerBlockNode(type: 'table-row', children: cells);

ContainerBlockNode _table(List<ContainerBlockNode> rows,
        {int? headerRowCount}) =>
    ContainerBlockNode(
        type: 'table',
        attrs: {
          'columnWidths': [0.5, 0.5],
          if (headerRowCount != null) 'headerRowCount': headerRowCount,
        },
        children: rows);

/// The paragraph whose plain text is [text] (first in document order).
BlockId _paragraph(State state, String text) {
  for (final block in iterateBlocksInDocumentOrder(state)) {
    if (block.type != 'paragraph') continue;
    final content = block.inlineContent;
    if (content == null) continue;
    final plain = content.items.whereType<TextItem>().map((t) => t.text).join();
    if (plain == text) return block.id;
  }
  throw StateError('no paragraph "$text"');
}

Iterable<LayoutBox> _descendants(LayoutBox box) sync* {
  yield box;
  final children = switch (box) {
    PageBox(:final children) ||
    BlockBox(:final children) ||
    LineBox(:final children) ||
    TableBox(:final children) ||
    TableRowBox(:final children) ||
    TableCellBox(:final children) =>
      children,
    _ => const <LayoutBox>[],
  };
  for (final child in children) {
    yield* _descendants(child);
  }
}

/// Used `margin-block-end` of the cascaded block [id] in [driver]'s last
/// layout (the paragraph default is `0.5em`; read rather than hard-coded so
/// the expectation follows the cascade's em resolution).
double _marginBlockEnd(LayoutDriver driver, BlockId id) {
  ElementBox? find(RenderNode node) {
    if (node is! ElementBox) return null;
    if (node.key == id.value) return node;
    for (final child in node.children) {
      final hit = find(child);
      if (hit != null) return hit;
    }
    return null;
  }

  final margin = find(driver.lastCascaded!)!.computedStyle!.marginBlockEnd;
  return switch (margin) {
    ComputedLengthValue(value: ComputedPxLength(:final value)) => value,
    _ => 0.0,
  };
}

T _only<T>(Iterable<LayoutBox> boxes, bool Function(T) test) =>
    boxes.whereType<T>().where(test).single;

void main() {
  group('LayoutDriver table cells (TS table-fc: each cell is a BFC)', () {
    late State state;
    late BlockId boldPara;
    late BlockId first;
    late BlockId second;
    late BlockId target;

    setUp(() {
      state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          _p('Intro'),
          _table([
            _row([
              _cell([
                _p('', attrs: const {
                  'textAlign': 'center'
                }, items: const [
                  TextItem(text: 'Bold', attrs: {'bold': true}),
                  TextItem(text: ' p.'),
                ]),
              ]),
              _cell([_p('B')]),
            ]),
            _row([
              _cell([_p('First'), _p('Second')]),
              _cell([_p('D')]),
            ]),
          ]),
          for (var i = 0; i < 2 * _perPage; i++) _p('Filler $i'),
        ]),
        const <String, ListDef>{},
        createTestAllocator('table-cell-layout'),
      );
      boldPara = _paragraph(state, 'Bold p.');
      first = _paragraph(state, 'First');
      second = _paragraph(state, 'Second');
      target = _paragraph(state, 'Filler ${2 * _perPage - 1}');
      state = insertCrossReference(
              state, Position(blockId: boldPara, offset: 7), target, 'page')
          .state;
    });

    test(
        'cell paragraph keeps run styles, alignment and the substituted '
        'page-mode cross-reference', () {
      final pages = _driver().layout(state);
      expect(pages.length, greaterThanOrEqualTo(3));
      // The target lives past page 2 (its exact page depends on paragraph
      // margins); the cross-reference must show that page's 1-based number.
      final targetPage = pages.indexWhere((page) => _descendants(page)
          .any((b) => b is LineBox && b.ownerBlockId == target));
      expect(targetPage, greaterThanOrEqualTo(2));

      final table = pages.first.children.whereType<TableBox>().single;
      // Fractional column widths (create-table writes 1/cols) resolve to px.
      expect(table.columnWidths, [180, 180]);

      final paraBox = _only<BlockBox>(
          _descendants(table), (b) => b.ownerBlockId == boldPara);
      final line = paraBox.children.whereType<LineBox>().single;
      expect(line.ownerBlockId, boldPara);
      final runs = line.children.whereType<TextRunBox>().toList();

      final bold = runs.singleWhere((r) => r.text == 'Bold');
      expect((bold.computedStyle as ComputedStyle).fontWeight, FontWeight.bold);
      final plain = runs.singleWhere((r) => r.text == ' p.');
      expect(
          (plain.computedStyle as ComputedStyle).fontWeight, FontWeight.normal);

      // The cross-reference is ONE atomic unit, bound to the target's page.
      final xref = runs
          .singleWhere((r) => r.metadata?.embedType == crossReferenceEmbedType);
      expect(xref.text, '${targetPage + 1}');
      expect(xref.offsetLength, 1);
      expect(xref.embedKey, '${boldPara.value}/inline/2');

      // Centered: the line content sits in the middle of the cell's content
      // box (cell padding 8 + border 1 on each side -> 162px).
      expect(paraBox.width, 162);
      final left =
          runs.map((r) => line.x + r.x).reduce((a, b) => a < b ? a : b);
      final right = runs
          .map((r) => line.x + r.x + r.width)
          .reduce((a, b) => a > b ? a : b);
      expect(left, greaterThan(30));
      expect(left, closeTo(paraBox.width - right, 1e-6));
    });

    test('no line inside the table is owned by a cell id', () {
      final pages = _driver().layout(state);
      final table = pages.first.children.whereType<TableBox>().single;
      final cellIds = {
        for (final cell in _descendants(table).whereType<TableCellBox>())
          BlockId(cell.key)
      };
      expect(cellIds, hasLength(4));
      final owners = {
        for (final line in _descendants(table).whereType<LineBox>())
          line.ownerBlockId
      };
      expect(owners.intersection(cellIds), isEmpty);
      expect(owners, containsAll([boldPara, first, second]));
    });

    test('caret / hit-test round-trip inside a 2-paragraph cell', () {
      final driver = _driver();
      final pages = driver.layout(state);
      final page = pages.first;
      final table = page.children.whereType<TableBox>().single;
      final row0Height = table.rowHeights.first;

      for (final position in [
        Position(blockId: first, offset: 2),
        Position(blockId: second, offset: 3),
        Position(blockId: second, offset: 0),
      ]) {
        final caret = caretRectForPosition(page, position);
        expect(caret, isNotNull, reason: '$position');
        // Second-row cell: below row 0 but not double-offset by it.
        expect(caret!.y, greaterThan(page.y + table.y + row0Height));
        expect(
            caret.y,
            lessThan(page.y +
                table.y +
                table.rowHeights.take(2).reduce((a, b) => a + b)));
        final hit = hitTestPage(page, caret.x + 1, caret.y + caret.height / 2);
        expect(
            hit, Position(blockId: position.blockId, offset: position.offset),
            reason: '$position');
      }

      // The two paragraphs stack vertically inside the cell.
      final firstCaret =
          caretRectForPosition(page, Position(blockId: first, offset: 0))!;
      final secondCaret =
          caretRectForPosition(page, Position(blockId: second, offset: 0))!;
      // One 16px line plus the first paragraph's collapsed end margin (TS
      // `bfc.ts` sibling collapse: max(end of First, start of Second)).
      expect(secondCaret.y - firstCaret.y, 16 + _marginBlockEnd(driver, first));
      expect(secondCaret.x, firstCaret.x);

      // A selection spanning both cell paragraphs paints one rect per line.
      final rects = selectionRectsAcrossPages(
          pages,
          Position(blockId: first, offset: 1),
          Position(blockId: second, offset: 4));
      expect(rects, hasLength(2));
      expect(rects.first.width, 4 * 8);
      expect(rects.last.width, 4 * 8);
    });

    test(
        'table fragmentation repeats the header row with paragraph-owned lines',
        () {
      final big = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          _table([
            _row([
              _cell([_p('Head A')]),
              _cell([_p('Head B')]),
            ]),
            for (var r = 0; r < 24; r++)
              _row([
                _cell([_p('R$r A')]),
                _cell([_p('R$r B')]),
              ]),
          ], headerRowCount: 1),
        ]),
        const <String, ListDef>{},
        createTestAllocator('table-header-repeat'),
      );
      final head = _paragraph(big, 'Head A');
      final driver = _driver();
      final pages = driver.layout(big);
      // Every row: cell chrome (2 * (4 + 1)) + one 16px line + the cell
      // paragraph's end margin (kept: the cell has block-end padding, so the
      // last child's margin does not collapse through it — TS `bfc.ts`).
      final rowHeight = 26 + _marginBlockEnd(driver, head);
      final rowsPerPage = (260 / rowHeight).floor();
      expect(pages.length, greaterThan(1));
      final fragments = [
        for (final page in pages) ...page.children.whereType<TableBox>()
      ];
      expect(fragments.length, pages.length);
      expect(fragments.first.rowHeights.first, rowHeight);
      for (final fragment in fragments) {
        final headerRow = fragment.children.first as TableRowBox;
        final owners = {
          for (final line in _descendants(headerRow).whereType<LineBox>())
            line.ownerBlockId
        };
        expect(owners, contains(head));
      }
      // Body rows are not duplicated across fragments.
      final bodyRowKeys = [
        for (final fragment in fragments)
          ...fragment.children.skip(1).map((row) => row.key)
      ];
      expect(bodyRowKeys.toSet().length, bodyRowKeys.length);
      expect(bodyRowKeys, hasLength(24));
      // One fragment per page, each filling the page (as many rows of
      // [rowHeight] as fit in 260px) except the last; rows re-stack from 0
      // inside each fragment.
      expect(fragments.first.children, hasLength(rowsPerPage));
      expect(fragments[1].children, hasLength(rowsPerPage));
      for (final fragment in fragments) {
        var y = 0.0;
        for (final row in fragment.children) {
          expect(row.y, y);
          y += row.height;
        }
        expect(fragment.height, y);
      }
    });
  });

  group('template / table-fc parity (ported from table-fc.test.ts)', () {
    final shaper = createMockShaper(8, 16);

    ElementBox cellOf(String key, List<RenderNode> children,
            [LayoutBoxMetadata? metadata]) =>
        createElementBox(
            key, const Style(display: Display.tableCell), children, metadata);

    ElementBox rowOf(String key, List<RenderNode> cells) =>
        createElementBox(key, const Style(display: Display.tableRow), cells);

    TableBox layOut(ElementBox table, double inlineSize) {
      final host = cascadePass(createElementBox(
          'host', const Style(display: Display.block), [table])) as ElementBox;
      final box = layoutTemplateRenderNode(
          root: host,
          shaper: shaper,
          inlineSize: inlineSize,
          fallbackStyle: initialComputedStyle);
      return box.children.single as TableBox;
    }

    ElementBox tableOf(List<RenderNode> rows, {List<double>? widths}) =>
        createElementBox('t', const Style(display: Display.table), rows,
            widths == null ? null : LayoutBoxMetadata(columnWidths: widths));

    test('distributes column widths by fractions', () {
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('c0-0', [createTextBox('a', const Style(), 'x')]),
              cellOf('c0-1', [createTextBox('b', const Style(), 'y')]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          600);
      expect(out.columnWidths, [300, 300]);
    });

    test('row height = max cell height; cells stretch to the row', () {
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('c0-0', [createTextBox('a', const Style(), 'x')]),
              cellOf('c0-1', [
                createTextBox(
                    'b', const Style(), 'longer text that wraps in this cell')
              ]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          200);
      final row = out.children.single as TableRowBox;
      expect(row.height, greaterThanOrEqualTo(32));
      for (final cell in row.children) {
        expect(cell.height, row.height);
      }
    });

    test('a colSpan-2 cell spans both columns; the next row routes around it',
        () {
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('c0', [createTextBox('t0', const Style(), 'x')],
                  const LayoutBoxMetadata(colSpan: 2)),
            ]),
            rowOf('r1', [
              cellOf('c1a', [createTextBox('t1', const Style(), 'y')]),
              cellOf('c1b', [createTextBox('t2', const Style(), 'z')]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          600);
      expect(out.columnWidths, [300, 300]);
      final banner =
          (out.children[0] as TableRowBox).children.single as TableCellBox;
      expect(banner.inlineOffset, 0);
      expect(banner.inlineSize, 600);
      expect(banner.colSpan, 2);
      final r1 = out.children[1] as TableRowBox;
      expect([
        for (final c in r1.children) [c.inlineOffset, c.inlineSize]
      ], [
        [0, 300],
        [300, 300]
      ]);
    });

    test('rowSpan-2 cell spans both rows; the next row routes around it', () {
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('a', [createTextBox('ta', const Style(), 'a')],
                  const LayoutBoxMetadata(rowSpan: 2)),
              cellOf('b', [createTextBox('tb', const Style(), 'b')]),
            ]),
            rowOf('r1', [
              cellOf('c', [createTextBox('tc', const Style(), 'c')]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          400);
      final r0 = out.children[0] as TableRowBox;
      final r1 = out.children[1] as TableRowBox;
      final a = r0.children.first as TableCellBox;
      expect(a.rowSpan, 2);
      expect(a.inlineOffset, 0);
      expect(a.blockOffset, 0);
      expect(a.blockSize, r0.blockSize + r1.blockSize);
      final c = r1.children.single as TableCellBox;
      expect(c.inlineOffset, 200);
      // Cells are row-relative; rows stack.
      expect(c.blockOffset, 0);
      expect(r1.blockOffset, r0.blockSize);
    });

    test('rowSpan cell taller than its rows distributes the deficit', () {
      ElementBox block(String key, String text) => createElementBox(
          key,
          const Style(display: Display.block),
          [createTextBox('$key/0', const Style(), text)]);
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf(
                  'a',
                  [block('ap0', 'x'), block('ap1', 'y'), block('ap2', 'z')],
                  const LayoutBoxMetadata(rowSpan: 2)),
              cellOf('b', [createTextBox('tb', const Style(), 'b')]),
            ]),
            rowOf('r1', [
              cellOf('c', [createTextBox('tc', const Style(), 'c')]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          400);
      final r0 = out.children[0] as TableRowBox;
      final r1 = out.children[1] as TableRowBox;
      expect(r0.blockSize, 24);
      expect(r1.blockSize, 24);
      final a = r0.children.first as TableCellBox;
      expect(a.blockSize, 48);
      // The three block children stack inside the cell, each owning its lines.
      expect([
        for (final p in a.children) (p as BlockBox).ownerBlockId
      ], [
        const BlockId('ap0'),
        const BlockId('ap1'),
        const BlockId('ap2'),
      ]);
      expect([for (final p in a.children) p.y], [0, 16, 32]);
    });

    test('bare table-cell children are wrapped in an anonymous row', () {
      final out = layOut(
          createElementBox('tbl', const Style(display: Display.table), [
            cellOf('c1', [createTextBox('t1', const Style(), 'a')]),
            cellOf('c2', [createTextBox('t2', const Style(), 'b')]),
          ]),
          200);
      final row = out.children.single as TableRowBox;
      expect(row.key, 'tbl/anon[0]');
      expect([for (final c in row.children) c.key], ['c1', 'c2']);
    });

    test('mixed bare cells and real rows', () {
      final out = layOut(
          createElementBox('tbl2', const Style(display: Display.table), [
            cellOf('bc', [createTextBox('bt', const Style(), 'bare')]),
            rowOf('rr', [
              cellOf('rc', [createTextBox('rt', const Style(), 'real')]),
            ]),
          ]),
          200);
      expect([for (final r in out.children) r.key], ['tbl2/anon[0]', 'rr']);
    });

    test('non-cell content in a row gets an anonymous cell', () {
      final out = layOut(
          createElementBox('tbl4', const Style(display: Display.table), [
            rowOf('r4', [
              cellOf('rc1', [createTextBox('rt1', const Style(), 'a')]),
              createElementBox('para', const Style(display: Display.block),
                  [createTextBox('bt1', const Style(), 'between')]),
              cellOf('rc2', [createTextBox('rt2', const Style(), 'b')]),
            ]),
          ]),
          300);
      final row = out.children.single as TableRowBox;
      expect(
          [for (final c in row.children) c.key], ['rc1', 'r4/anon[1]', 'rc2']);
      // The wrapped paragraph keeps its own id as line owner.
      final anon = row.children[1] as TableCellBox;
      expect(
          _descendants(anon)
              .whereType<LineBox>()
              .map((l) => l.ownerBlockId)
              .toSet(),
          {const BlockId('para')});
    });

    test('a nested table is laid out recursively at the cell width', () {
      final inner = createElementBox(
          'inner',
          const Style(display: Display.table),
          [
            rowOf('ir', [
              cellOf('ic1', [
                createElementBox('ip1', const Style(display: Display.block),
                    [createTextBox('ip1/0', const Style(), 'deep')]),
              ]),
              cellOf('ic2', [createTextBox('it2', const Style(), 'x')]),
            ]),
          ],
          const LayoutBoxMetadata(columnWidths: [0.5, 0.5]));
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('outer', [
                createElementBox('op', const Style(display: Display.block),
                    [createTextBox('op/0', const Style(), 'above')]),
                inner,
              ]),
              cellOf('side', [createTextBox('s', const Style(), 's')]),
            ]),
          ], widths: [
            0.5,
            0.5
          ]),
          400);
      final outer =
          (out.children.single as TableRowBox).children.first as TableCellBox;
      final nested = outer.children.whereType<TableBox>().single;
      expect(nested.inlineSize, 200);
      expect(nested.columnWidths, [100, 100]);
      // Stacked below the paragraph that precedes it in the cell.
      expect(nested.y, 16);
      expect(outer.blockSize, 32);
      final deep = _only<BlockBox>(
          _descendants(nested), (b) => b.ownerBlockId == const BlockId('ip1'));
      expect(deep.children.whereType<LineBox>().single.ownerBlockId,
          const BlockId('ip1'));
    });

    // --- Automatic table layout (no `columnWidths`), TS table-fc.ts. ---

    test(
        'table with no explicit column widths uses auto-layout from '
        'per-cell intrinsic sizes', () {
      // "abc" max 24, "abcde" max 40; sumMax 64 <= 200 -> colMaxes.
      final out = layOut(
          tableOf([
            rowOf('r', [
              cellOf('c1a', [createTextBox('t1', const Style(), 'abc')]),
              cellOf('c1b', [createTextBox('t2', const Style(), 'abcde')]),
            ]),
          ]),
          200);
      expect(out.columnWidths, [24, 40]);
      // The table box keeps the available inline size.
      expect(out.inlineSize, 200);
      final cells = (out.children.single as TableRowBox).children;
      expect([for (final c in cells) (c.inlineOffset, c.inlineSize)],
          [(0.0, 24.0), (24.0, 40.0)]);
      // Max-content columns: each cell holds one unwrapped line.
      expect(out.rowHeights, [16]);
    });

    test('auto-layout uses colMin widths when table overflows', () {
      // Each cell is one unbreakable word: min == max; sumMin 64 >= 30.
      final out = layOut(
          tableOf([
            rowOf('r2', [
              cellOf('c2a', [createTextBox('t3', const Style(), 'abc')]),
              cellOf('c2b', [createTextBox('t4', const Style(), 'abcde')]),
            ]),
          ]),
          30);
      expect(out.columnWidths[0], closeTo(24, 1e-9));
      expect(out.columnWidths[1], closeTo(40, 1e-9));
    });

    test('auto-layout distributes the slack between min and max content', () {
      // Segments keep their trailing space (UAX #14 breaks AFTER it, as in
      // TS): "aa bb" min 24 ("aa ") / max 40, "cccc dddd" min 40 / max 72.
      // available 80: slack 80 - 64 = 16 over range 48 ->
      // col0 24 + 16 * 16/48, col1 40 + 16 * 32/48 (sum 80).
      final out = layOut(
          tableOf([
            rowOf('r', [
              cellOf('a', [createTextBox('ta', const Style(), 'aa bb')]),
              cellOf('b', [createTextBox('tb', const Style(), 'cccc dddd')]),
            ]),
          ]),
          80);
      expect(out.columnWidths[0], closeTo(24 + 16 * 16 / 48, 1e-9));
      expect(out.columnWidths[1], closeTo(40 + 16 * 32 / 48, 1e-9));
      expect(out.columnWidths.reduce((a, b) => a + b), closeTo(80, 1e-9));
    });

    test(
        "auto-layout distributes a colSpan-2 cell's width across its columns "
        '(§17.4)', () {
      // Banner "abcdefgh" (max 64) over span-1 bases [24, 16]: the 24px
      // shortfall splits proportionally -> [38.4, 25.6].
      final out = layOut(
          tableOf([
            rowOf('r0', [
              cellOf('c0', [createTextBox('t0', const Style(), 'abcdefgh')],
                  const LayoutBoxMetadata(colSpan: 2)),
            ]),
            rowOf('r1', [
              cellOf('c1a', [createTextBox('t1', const Style(), 'abc')]),
              cellOf('c1b', [createTextBox('t2', const Style(), 'ab')]),
            ]),
          ]),
          200);
      expect(out.columnWidths[0], closeTo(38.4, 1e-9));
      expect(out.columnWidths[1], closeTo(25.6, 1e-9));
      final banner =
          (out.children.first as TableRowBox).children.single as TableCellBox;
      expect(banner.inlineSize, closeTo(64, 1e-9));
    });

    test('auto-layout measures anonymous cells around non-cell row content',
        () {
      final out = layOut(
          tableOf([
            rowOf('r', [
              createTextBox('bare', const Style(), 'abcdef'),
              cellOf('c', [createTextBox('t', const Style(), 'ab')]),
            ]),
          ]),
          300);
      expect(out.columnWidths, [48, 16]);
    });

    test('an empty table-columnWidths list falls back to auto layout', () {
      final out = layOut(
          tableOf([
            rowOf('r', [
              cellOf('a', [createTextBox('ta', const Style(), 'abc')]),
            ]),
          ], widths: const []),
          200);
      expect(out.columnWidths, [24]);
    });
  });

  group('auto table layout through LayoutDriver', () {
    test(
        'table-component cells (8px padding, 1px border) get max-content '
        'columns that include their chrome, so no cell text wraps', () {
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          ContainerBlockNode(type: 'table', children: [
            _row([
              _cell([_p('Name')]),
              _cell([_p('Value')]),
            ]),
          ]),
        ]),
        const <String, ListDef>{},
        createTestAllocator('auto-table'),
      );
      final page = _driver().layout(state).first;
      final table = page.children.whereType<TableBox>().single;
      // max-content 4 * 8 / 5 * 8 plus 2 * (8 + 1) chrome each.
      expect(table.columnWidths, [32 + 18, 40 + 18]);
      final lines = _descendants(table).whereType<LineBox>().toList();
      expect(lines, hasLength(2));
    });
  });

  group('cell block margins (TS bfc.ts margin collapsing in a cell BFC)', () {
    final shaper = createMockShaper(8, 16);

    ElementBox para(String key, String text,
            {double start = 0, double end = 0}) =>
        createElementBox(
            key,
            Style(
                display: Display.block,
                marginBlockStart: LengthOrAuto.length(Length.px(start)),
                marginBlockEnd: LengthOrAuto.length(Length.px(end))),
            [createTextBox('$key/t', const Style(), text)]);

    TableCellBox cellWith(Style cellStyle, List<RenderNode> children) {
      final host = cascadePass(
          createElementBox('host', const Style(display: Display.block), [
        createElementBox(
            't',
            const Style(display: Display.table),
            [
              createElementBox('r', const Style(display: Display.tableRow),
                  [createElementBox('c', cellStyle, children)]),
            ],
            const LayoutBoxMetadata(columnWidths: [1])),
      ])) as ElementBox;
      final box = layoutTemplateRenderNode(
          root: host,
          shaper: shaper,
          inlineSize: 200,
          fallbackStyle: initialComputedStyle);
      final table = box.children.single as TableBox;
      return (table.children.single as TableRowBox).children.single
          as TableCellBox;
    }

    BlockBox child(TableCellBox cell, String key) =>
        cell.children.whereType<BlockBox>().singleWhere((b) => b.key == key);

    test('adjacent sibling margins collapse to the larger one', () {
      final cell = cellWith(const Style(display: Display.tableCell), [
        para('p1', 'a', end: 30),
        para('p2', 'b', start: 10),
      ]);
      expect(child(cell, 'p1').y, 0);
      // p1 ends at 16; gap = max(30, 10) = 30.
      expect(child(cell, 'p2').y, 46);
    });

    test(
        'first / last child margins are suppressed without block padding or '
        'border (they collapse through the cell)', () {
      final cell = cellWith(const Style(display: Display.tableCell), [
        para('p', 'a', start: 30, end: 20),
      ]);
      expect(child(cell, 'p').y, 0);
      expect(cell.blockSize, 16);
    });

    test('first / last child margins are honored inside cell padding', () {
      final cell = cellWith(
          const Style(
              display: Display.tableCell,
              paddingBlockStart: Length.px(4),
              paddingBlockEnd: Length.px(5)),
          [para('p', 'a', start: 30, end: 20)]);
      expect(child(cell, 'p').y, 4 + 30);
      expect(cell.blockSize, 4 + 30 + 16 + 20 + 5);
    });

    test('a cell border also keeps the first child margin', () {
      final cell = cellWith(
          const Style(
              display: Display.tableCell,
              borderBlockStartWidth: 1,
              borderBlockStartStyle: BorderStyle.solid),
          [para('p', 'a', start: 12)]);
      expect(child(cell, 'p').y, 1 + 12);
    });

    test(
        'an anonymous inline run carries no margin and swallows the pending '
        'end margin (TS anonymous box)', () {
      final cell = cellWith(
          const Style(
              display: Display.tableCell, paddingBlockStart: Length.px(2)),
          [
            para('p1', 'a', end: 30),
            createTextBox('bare', const Style(), 'loose'),
            para('p2', 'b', start: 10),
          ]);
      final p1 = child(cell, 'p1');
      final anonymous = child(cell, 'c/anon[0]');
      expect(p1.y, 2);
      // The anonymous box starts right below p1 (TS keeps no gap).
      expect(anonymous.y, 2 + 16);
      // p2 collapses against 0 (the anonymous box's margin): its own 10.
      expect(child(cell, 'p2').y, 2 + 16 + 16 + 10);
    });
  });
}
