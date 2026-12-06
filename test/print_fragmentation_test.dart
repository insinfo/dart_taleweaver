// Port of TS `layout/fragmentation.test.ts` (normalizeBreakValue,
// breakTokensEqual incl. spanning cells / column tokens / paraFlowStart)
// plus fragmentation edge cases of `layout/__tests__/bfc-fragmentation`,
// `ifc-fragmentation` and `table-fc-fragmentation` asserted on the Dart
// slice paginator (`paginateBlock`).
//
// Mock shaper: 8px per character, 16px lines; 600×200 pages without
// margins = 75 characters per line, 12 lines per page.
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/fragmentation.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

final _shaper = createMockShaper(8, 16);

const _page = PrintLayoutConfig(
    pageSize: PrintPageSize(600, 200),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 24);

ComputedStyle _style([Style style = const Style()]) =>
    composeComputed(style, initialComputedStyle);

BlockBox _para(String key, int lines, [Style style = const Style()]) =>
    layoutBlockText(
        key: key,
        text: ('word ' * (lines * 15)).trim(),
        ownerBlockId: BlockId(key),
        shaper: _shaper,
        style: _style(style),
        inlineSize: 600);

/// A leaf of block size [height] (an image / atomic block).
ImageBox _image(String key, double height, [Style style = const Style()]) =>
    ImageBox(
        key: key,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 100,
        blockSize: height,
        x: 0,
        y: 0,
        width: 100,
        height: height,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        computedStyle: _style(style),
        src: '/$key.png');

BlockBox _doc(List<LayoutBox> children) {
  final placed = <LayoutBox>[];
  var y = 0.0;
  for (final c in children) {
    placed.add(translateLayoutBox(c, 0, y - c.y));
    y += c.blockSize;
  }
  return BlockBox(
      key: 'doc',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 600,
      blockSize: y,
      x: 0,
      y: 0,
      width: 600,
      height: y,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: initialComputedStyle,
      children: placed);
}

List<PageBox> _paginate(List<LayoutBox> children) =>
    paginateBlock(block: _doc(children), config: _page);

List<String> _keys(PageBox page) => [
      for (final c in page.children)
        c is BlockBox ? (c.ownerBlockId?.value ?? c.key) : c.key,
    ];

/// A [rows]-row table, every row [rowHeight] tall; the first [header] rows
/// are header rows.
TableBox _table(String key, int rows, double rowHeight, {int header = 0}) {
  final rowBoxes = <LayoutBox>[
    for (var i = 0; i < rows; i++)
      TableRowBox(
          key: '$key-r$i',
          inlineOffset: 0,
          blockOffset: i * rowHeight,
          inlineSize: 600,
          blockSize: rowHeight,
          x: 0,
          y: i * rowHeight,
          width: 600,
          height: rowHeight,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr),
  ];
  return TableBox(
      key: key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 600,
      blockSize: rows * rowHeight,
      x: 0,
      y: 0,
      width: 600,
      height: rows * rowHeight,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: initialComputedStyle,
      children: rowBoxes,
      columnWidths: const [600],
      rowHeights: List.filled(rows, rowHeight),
      headerRowCount: header);
}

List<String> _rowKeys(PageBox page) => [
      for (final c in page.children)
        if (c is TableBox) ...c.children.map((r) => r.key),
    ];

void main() {
  group('normalizeBreakValue', () {
    const cases = {
      'auto': NormalizedBreak.auto,
      'page': NormalizedBreak.page,
      'always': NormalizedBreak.page,
      'avoid': NormalizedBreak.avoid,
      'avoid-page': NormalizedBreak.avoid,
      'recto': NormalizedBreak.auto,
      'verso': NormalizedBreak.auto,
      'left': NormalizedBreak.auto,
      'right': NormalizedBreak.auto,
      'column': NormalizedBreak.auto,
      'region': NormalizedBreak.auto,
      'avoid-column': NormalizedBreak.auto,
      'avoid-region': NormalizedBreak.auto,
    };
    for (final e in cases.entries) {
      test('normalizes ${e.key} → ${e.value.name}', () {
        expect(normalizeBreakValue(e.key), e.value);
      });
    }

    test('treats unknown strings as auto', () {
      expect(normalizeBreakValue('garbage'), NormalizedBreak.auto);
    });
  });

  group('TableBreakToken.spanningCells', () {
    test('a bare table token (no spanning cells) has spanningCells == null',
        () {
      const tok = TableBreakToken(resumeAtRow: 2);
      expect(tok.spanningCells, isNull);
      expect(tok.spanningCells ?? const [], isEmpty);
    });

    test(
        'accepts a spanning-cell continuation carrying grid placement + '
        'interior token', () {
      const tok = TableBreakToken(resumeAtRow: 2, spanningCells: [
        SpanningCellContinuation(
            cellId: BlockId('cellA'),
            gridRow: 0,
            gridCol: 0,
            rowSpan: 3,
            colSpan: 1,
            interiorBreakToken: BlockBreakToken(resumeChildIndex: 1)),
      ]);
      expect(tok.spanningCells, hasLength(1));
      final c = tok.spanningCells!.first;
      expect(c.cellId, 'cellA');
      expect(c.rowSpan, 3);
      expect(c.interiorBreakToken, isA<BlockBreakToken>());
    });
  });

  group('breakTokensEqual — spanningCells awareness', () {
    SpanningCellContinuation cont(int rowSpan) => SpanningCellContinuation(
        cellId: const BlockId('a'),
        gridRow: 0,
        gridCol: 0,
        rowSpan: rowSpan,
        colSpan: 1,
        interiorBreakToken: const BlockBreakToken(resumeChildIndex: 1));

    test('same resumeAtRow + no spanning cells → equal', () {
      expect(
          breakTokensEqual(const TableBreakToken(resumeAtRow: 2),
              const TableBreakToken(resumeAtRow: 2)),
          isTrue);
    });

    test('same resumeAtRow but DIFFERENT spanning continuations → NOT equal',
        () {
      expect(
          breakTokensEqual(
              TableBreakToken(resumeAtRow: 2, spanningCells: [cont(3)]),
              TableBreakToken(resumeAtRow: 2, spanningCells: [cont(2)])),
          isFalse);
    });

    test('absent spanningCells ≡ empty list', () {
      expect(
          breakTokensEqual(const TableBreakToken(resumeAtRow: 2),
              const TableBreakToken(resumeAtRow: 2, spanningCells: [])),
          isTrue);
    });

    test('identical spanning continuations → equal', () {
      expect(
          breakTokensEqual(
              TableBreakToken(resumeAtRow: 2, spanningCells: [cont(3)]),
              TableBreakToken(resumeAtRow: 2, spanningCells: [cont(3)])),
          isTrue);
    });
  });

  group('breakTokensEqual — ColumnBreakToken', () {
    test('two equal column tokens (same index, null child) → equal', () {
      expect(
          breakTokensEqual(const ColumnBreakToken(resumeColumnIndex: 1),
              const ColumnBreakToken(resumeColumnIndex: 1)),
          isTrue);
    });

    test('resumeColumnIndex is compared', () {
      const base = ColumnBreakToken(resumeColumnIndex: 0);
      expect(
          breakTokensEqual(base, const ColumnBreakToken(resumeColumnIndex: 0)),
          isTrue);
      expect(
          breakTokensEqual(base, const ColumnBreakToken(resumeColumnIndex: 1)),
          isFalse);
    });

    test('recurses into the inner BFC child token', () {
      ColumnBreakToken withChild(int index) => ColumnBreakToken(
          resumeColumnIndex: 2,
          resumeChildToken: BlockBreakToken(
              resumeChildIndex: index,
              resumeChildToken:
                  const IfcBreakToken(resumeAtLine: 2, paraFlowStart: 0)));
      expect(breakTokensEqual(withChild(3), withChild(3)), isTrue);
      expect(breakTokensEqual(withChild(3), withChild(4)), isFalse);
    });

    test('a column token is never equal to a same-shaped block token', () {
      expect(
          breakTokensEqual(const ColumnBreakToken(resumeColumnIndex: 1),
              const BlockBreakToken(resumeChildIndex: 1)),
          isFalse);
    });

    test('innerBfcToken unwraps a column token, identity otherwise', () {
      const inner = BlockBreakToken(resumeChildIndex: 3);
      expect(
          innerBfcToken(const ColumnBreakToken(
              resumeColumnIndex: 0, resumeChildToken: inner)),
          same(inner));
      expect(innerBfcToken(inner), same(inner));
      expect(innerBfcToken(null), isNull);
    });
  });

  group('breakTokensEqual — IfcBreakToken paraFlowStart', () {
    test('IFC tokens differing only in paraFlowStart are NOT equal', () {
      const a = IfcBreakToken(resumeAtLine: 2, paraFlowStart: 64);
      expect(
          breakTokensEqual(
              a, const IfcBreakToken(resumeAtLine: 2, paraFlowStart: 80)),
          isFalse);
      expect(
          breakTokensEqual(
              a, const IfcBreakToken(resumeAtLine: 2, paraFlowStart: 64)),
          isTrue);
    });
  });

  test('FlowBreak has value equality (the flat resume point)', () {
    expect(const FlowBreak(2, 3), const FlowBreak(2, 3));
    expect(const FlowBreak(2, 3).hashCode, const FlowBreak(2, 3).hashCode);
    expect(const FlowBreak(2, 3) == const FlowBreak(2, 0), isFalse);
    expect(const FlowBreak(1), const FlowBreak(1, 0));
  });

  group('BFC fragmentation edge cases (paginateBlock)', () {
    test('places all children when they fit', () {
      final pages = _paginate([_para('a', 2), _para('b', 2)]);
      expect(pages, hasLength(1));
      expect(_keys(pages.single), ['a', 'b']);
    });

    test('stops at the first child that does not fit', () {
      final pages =
          _paginate([_image('i0', 120), _image('i1', 120), _image('i2', 50)]);
      expect(pages.map(_keys), [
        ['i0'],
        ['i1', 'i2'],
      ]);
    });

    test(
        'overflow rule: an oversize first child is placed anyway (alone on '
        'an empty fragment) and the next sibling moves on', () {
      final pages = _paginate([_image('big', 500), _image('next', 20)]);
      expect(pages.map(_keys), [
        ['big'],
        ['next'],
      ]);
      expect(pages.first.children.single.blockSize, 500);
    });

    test(
        'oversize break-inside: avoid child alone on an empty fragment is '
        'placed anyway', () {
      final pages = _paginate([
        _image('big', 500, const Style(breakInside: BreakInside.avoid)),
      ]);
      expect(pages, hasLength(1));
      expect(_keys(pages.single), ['big']);
    });

    test(
        'does NOT apply the overflow rule when preceding siblings are '
        'already placed', () {
      final pages = _paginate([_image('small', 20), _image('big', 500)]);
      expect(pages.map(_keys), [
        ['small'],
        ['big'],
      ]);
    });

    test('break-after: avoid is treated as auto (no forced break)', () {
      final pages = _paginate([
        _para('a', 1, const Style(breakAfter: BreakAfter.avoid)),
        _para('b', 1),
      ]);
      expect(pages, hasLength(1));
    });

    test('break-before: avoid is not a forced break', () {
      final pages = _paginate([
        _para('a', 1),
        _para('b', 1, const Style(breakBefore: BreakBefore.avoid)),
      ]);
      expect(pages, hasLength(1));
    });

    test(
        'a resumed fragment rebases its lines so the first emitted line '
        'starts at the fragment origin', () {
      final pages = _paginate([_para('p', 20)]);
      expect(pages, hasLength(2));
      final second = pages[1].children.single as BlockBox;
      expect(second.key, 'p-fragment-${12 - 0}');
      expect((second.children.first as LineBox).y, 0);
      // Page-relative: the fragment sits at the content top.
      expect(second.y, 0);
    });
  });

  group('Table fragmentation edge cases (paginateBlock)', () {
    test('places all rows when the table fits', () {
      final pages = _paginate([_table('t', 4, 20)]);
      expect(pages, hasLength(1));
      expect(_rowKeys(pages.single), ['t-r0', 't-r1', 't-r2', 't-r3']);
    });

    test('stops at the row that overflows', () {
      final pages = _paginate([_table('t', 12, 30)]);
      expect(_rowKeys(pages.first), [for (var i = 0; i < 6; i++) 't-r$i']);
      expect(_rowKeys(pages[1]), [for (var i = 6; i < 12; i++) 't-r$i']);
    });

    test(
        're-lays the header row at the top of a continuation fragment; the '
        'first fragment does not repeat it', () {
      final pages = _paginate([_table('t', 12, 30, header: 1)]);
      expect(_rowKeys(pages.first), [for (var i = 0; i < 6; i++) 't-r$i']);
      expect(_rowKeys(pages[1]).first, 't-r0');
      expect(_rowKeys(pages[1]).skip(1).first, 't-r6');
      final cont = pages[1].children.single as TableBox;
      expect(cont.headerRowCount, 1);
      // Rows restack from 0 in the fragment.
      expect(cont.children.first.y, 0);
      expect(cont.children[1].y, 30);
    });

    test(
        'a continuation that itself fragments re-emits the header on EACH page',
        () {
      final pages = _paginate([_table('t', 20, 30, header: 1)]);
      expect(pages.length, greaterThanOrEqualTo(3));
      for (final page in pages.skip(1)) {
        expect(_rowKeys(page).first, 't-r0');
      }
      final bodyRows =
          pages.expand(_rowKeys).where((k) => k != 't-r0').toList();
      expect(bodyRows, [for (var i = 1; i < 20; i++) 't-r$i']);
    });

    test(
        'PROGRESS: header + next body row overflowing still places exactly '
        'one body row on a fresh page', () {
      // Header 150 + body rows 100: header+row (250) never fits a 200 page.
      final rows = <LayoutBox>[];
      final heights = [150.0, 100.0, 100.0];
      var y = 0.0;
      for (var i = 0; i < heights.length; i++) {
        rows.add(TableRowBox(
            key: 't-r$i',
            inlineOffset: 0,
            blockOffset: y,
            inlineSize: 600,
            blockSize: heights[i],
            x: 0,
            y: y,
            width: 600,
            height: heights[i],
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr));
        y += heights[i];
      }
      final table = TableBox(
          key: 't',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: 600,
          blockSize: y,
          x: 0,
          y: 0,
          width: 600,
          height: y,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          computedStyle: initialComputedStyle,
          children: rows,
          columnWidths: const [600],
          rowHeights: heights,
          headerRowCount: 1);
      final pages = _paginate([table]);
      expect(pages.map(_rowKeys), [
        ['t-r0'],
        ['t-r0', 't-r1'],
        ['t-r0', 't-r2'],
      ]);
    });
  });
}
