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
      // The target really lives on page 3.
      expect(
          _descendants(pages[2])
              .any((b) => b is LineBox && b.ownerBlockId == target),
          isTrue);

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
      expect(xref.text, '3');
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
      final pages = _driver().layout(state);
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
      expect(secondCaret.y - firstCaret.y, 16);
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
      final pages = _driver().layout(big);
      expect(pages.length, greaterThan(1));
      final fragments = [
        for (final page in pages) ...page.children.whereType<TableBox>()
      ];
      expect(fragments.length, pages.length);
      // Every row: cell chrome (2 * (4 + 1)) + one 16px line.
      expect(fragments.first.rowHeights.first, 26);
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
      // One fragment per page, each filling the page (10 rows of 26px in
      // 260px) except the last; rows re-stack from 0 inside each fragment.
      expect(fragments.first.children, hasLength(10));
      expect(fragments[1].children, hasLength(10));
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
  });
}
