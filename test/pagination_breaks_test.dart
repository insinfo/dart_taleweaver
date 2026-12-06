// CSS Fragmentation rules of the print pagination — port of TS
// `layout/__tests__/fit-core.test.ts` (`fitLinesInIFC`, `fitOnePage`
// break-before / break-after / break-inside), `layout/column-fit.test.ts`
// and `integration/pagination-fragmentation.test.ts` (tall paragraph,
// break-before: page, widows).
//
// Mock shaper: 8px per character, 16px lines.
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/column_fit.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

final _shaper = createMockShaper(8, 16);

/// 600×200 pages, no margins: 75 characters per line, 12 lines per page.
const _page = PrintLayoutConfig(
    pageSize: PrintPageSize(600, 200),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 24);

ComputedStyle _style([Style style = const Style()]) =>
    composeComputed(style, initialComputedStyle);

/// A paragraph of [lines] full 75-character lines ("word " × 15).
BlockBox _para(String key, int lines, [Style style = const Style()]) =>
    layoutBlockText(
        key: key,
        text: ('word ' * (lines * 15)).trim(),
        ownerBlockId: BlockId(key),
        shaper: _shaper,
        style: _style(style),
        inlineSize: 600);

/// The document flow: [children] stacked top-down without gaps.
BlockBox _doc(List<BlockBox> children) {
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

int _lines(LayoutBox box) => switch (box) {
      LineBox() => 1,
      BlockBox(:final children) => children.fold(0, (n, c) => n + _lines(c)),
      _ => 0,
    };

int _pageLines(PageBox page) => page.children.fold(0, (n, c) => n + _lines(c));

/// Owner ids of [page]'s top-level children.
List<String> _owners(PageBox page) => [
      for (final c in page.children)
        if (c is BlockBox) c.ownerBlockId?.value ?? c.key,
    ];

List<PageBox> _paginate(List<BlockBox> children) =>
    paginateBlock(block: _doc(children), config: _page);

void main() {
  group('fitLinesInIfc (TS fitLinesInIFC, IFC D.1–D.5)', () {
    final sizes = List<double>.filled(10, 16);

    test('all lines fit → all placed, resume null', () {
      final r = fitLinesInIfc(sizes, null, 2, 2, 1000, 0);
      expect(r.placedLineCount, 10);
      expect(r.resumeAtLine, isNull);
    });

    test('greedy partial fit honoring remaining space', () {
      final r = fitLinesInIfc(sizes, null, 2, 2, 16 * 5 + 3, 0);
      expect(r.placedLineCount, 5);
      expect(r.resumeAtLine, 5);
    });

    test('orphans constraint pushes the whole paragraph', () {
      final r = fitLinesInIfc(sizes, null, 3, 2, 16 * 2, 0);
      expect(r.placedLineCount, 0);
      expect(r.resumeAtLine, 0);
    });

    test('widows back-off reduces the placed line count', () {
      // 9 of 10 fit; widows 3 → keep 7, carry 3.
      final r = fitLinesInIfc(sizes, null, 2, 3, 16 * 9, 0);
      expect(r.placedLineCount, 7);
      expect(r.resumeAtLine, 7);
    });

    test('hyphen-pair back-off when the last placed line ends a hyphen', () {
      final hyphens = List<bool>.filled(10, false)..[4] = true;
      final r = fitLinesInIfc(sizes, hyphens, 2, 2, 16 * 5, 0);
      expect(r.placedLineCount, 4);
      expect(r.resumeAtLine, 4);
    });

    test('nothing fits → push whole (placed 0, resume at startLine)', () {
      final r = fitLinesInIfc(sizes, null, 2, 2, 10, 3);
      expect(r.placedLineCount, 0);
      expect(r.resumeAtLine, 3);
    });

    test('resume from a mid-paragraph startLine considers only the suffix', () {
      final r = fitLinesInIfc(sizes, null, 2, 2, 1000, 6);
      expect(r.placedLineCount, 4);
      expect(r.resumeAtLine, isNull);
    });

    test('widows back-off that stays within orphans keeps the backed-off count',
        () {
      final r = fitLinesInIfc(sizes, null, 2, 4, 16 * 8, 0);
      expect(r.placedLineCount, 6);
      expect(r.resumeAtLine, 6);
    });

    test('widows back-off that re-violates orphans pushes the paragraph', () {
      // 4 lines; 3 fit; widows 2 → 2 placed; orphans 3 → push whole.
      final r = fitLinesInIfc(List.filled(4, 16), null, 3, 2, 16 * 3, 0);
      expect(r.placedLineCount, 0);
      expect(r.resumeAtLine, 0);
    });
  });

  group('pagination integration — within-block fragmentation', () {
    test('fragments a tall paragraph across two pages', () {
      final pages = _paginate([_para('p', 20)]);
      expect(pages.length, greaterThanOrEqualTo(2));
      expect(pages.fold<int>(0, (n, p) => n + _pageLines(p)), 20);
    });

    test(
        'splits a paragraph that straddles the page bottom (not only blocks '
        'taller than a page)', () {
      // 10 + 5 lines: 2 lines of p1 fit under p0 on the 12-line page.
      final pages = _paginate([_para('p0', 10), _para('p1', 5)]);
      expect(pages, hasLength(2));
      expect(_owners(pages[0]), ['p0', 'p1']);
      expect(_pageLines(pages[0]), 12);
      expect(_pageLines(pages[1]), 3);
    });

    test('respects break-before: page on a body paragraph', () {
      final pages = _paginate([
        _para('p1', 1),
        _para('p2', 1, const Style(breakBefore: BreakBefore.page)),
      ]);
      expect(pages, hasLength(2));
      expect(_owners(pages[1]), ['p2']);
    });

    test('break-before: page on the first child of a page is a no-op', () {
      final pages = _paginate(
          [_para('p1', 1, const Style(breakBefore: BreakBefore.page))]);
      expect(pages, hasLength(1));
    });

    test('break-after: page forces the NEXT child to a new page', () {
      final pages = _paginate([
        _para('p1', 1, const Style(breakAfter: BreakAfter.page)),
        _para('p2', 1),
        _para('p3', 1),
      ]);
      expect(pages, hasLength(2));
      expect(_owners(pages[0]), ['p1']);
      expect(_owners(pages[1]), ['p2', 'p3']);
    });

    test('break-after: page on the last child adds no page', () {
      final pages = _paginate([
        _para('p1', 1),
        _para('p2', 1, const Style(breakAfter: BreakAfter.page)),
      ]);
      expect(pages, hasLength(1));
    });

    test('honors the widows constraint', () {
      // 14 lines on a 12-line page; widows 5 → at least 5 on page 2.
      final pages = _paginate([_para('p', 14, const Style(widows: 5))]);
      expect(pages.fold<int>(0, (n, p) => n + _pageLines(p)), 14);
      expect(pages.length, greaterThanOrEqualTo(2));
      expect(_pageLines(pages[1]), greaterThanOrEqualTo(5));
      expect(_pageLines(pages[0]), 9);
    });

    test('default widows (2): never a single line carried over', () {
      // 13 lines: greedy would leave 1 line for page 2.
      final pages = _paginate([_para('p', 13)]);
      expect([for (final p in pages) _pageLines(p)], [11, 2]);
    });

    test(
        'orphans: a paragraph that could only leave fewer than `orphans` '
        'lines at the page bottom moves on whole', () {
      // 11 lines of p0 leave 1 line: p1 (orphans 2) moves to page 2.
      final pages = _paginate([_para('p0', 11), _para('p1', 4)]);
      expect(_owners(pages[0]), ['p0']);
      expect(_owners(pages[1]), ['p1']);
      expect(_pageLines(pages[1]), 4);
      // With orphans 1 the single line stays.
      final relaxed = _paginate([
        _para('p0', 11),
        _para('p1', 4, const Style(orphans: 1, widows: 1)),
      ]);
      expect(_owners(relaxed[0]), ['p0', 'p1']);
      expect(_pageLines(relaxed[0]), 12);
    });

    test('break-inside: avoid pushes a paragraph that would split whole', () {
      final pages = _paginate([
        _para('p0', 10),
        _para('p1', 4, const Style(breakInside: BreakInside.avoid)),
      ]);
      expect(_owners(pages[0]), ['p0']);
      expect(_owners(pages[1]), ['p1']);
      expect(_pageLines(pages[1]), 4);
    });

    test(
        'break-inside: avoid on a paragraph taller than a page still '
        'fragments when first on the page (avoid is not mandatory)', () {
      final pages = _paginate(
          [_para('p', 20, const Style(breakInside: BreakInside.avoid))]);
      expect(pages, hasLength(2));
      expect(pages.fold<int>(0, (n, p) => n + _pageLines(p)), 20);
    });

    test('no break between the two lines of a hyphenated word', () {
      LineBox line(int i, {bool hyphen = false}) => LineBox(
          key: 'l$i',
          inlineOffset: 0,
          blockOffset: i * 16.0,
          inlineSize: 600,
          blockSize: 16,
          x: 0,
          y: i * 16.0,
          width: 600,
          height: 16,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          ownerBlockId: const BlockId('h'),
          endsWithHyphen: hyphen);
      final para = BlockBox(
          key: 'h',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: 600,
          blockSize: 16 * 16,
          x: 0,
          y: 0,
          width: 600,
          height: 16 * 16,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          computedStyle: initialComputedStyle,
          ownerBlockId: const BlockId('h'),
          children: [for (var i = 0; i < 16; i++) line(i, hyphen: i == 11)]);
      final pages = _paginate([para]);
      // Line 11 (the 12th) ends a hyphenated word: the page backs off to 11.
      expect([for (final p in pages) _pageLines(p)], [11, 5]);
    });
  });

  group('fitColumnsOnPage — fragmentation rules per column', () {
    // Single-line paragraphs at a 280px track; 64px columns hold 4 lines.
    BlockBox para(String key, int lines, [Style style = const Style()]) =>
        layoutBlockText(
            key: key,
            text: ('word ' * (lines * 7)).trim(),
            ownerBlockId: BlockId(key),
            shaper: _shaper,
            style: _style(style),
            inlineSize: 280);

    List<String> keys(ColumnSlice col) => [
          for (final c in col.children)
            if (c is BlockBox) c.ownerBlockId?.value ?? c.key,
        ];

    test('break-before: page forces a column break', () {
      final fit = fitColumnsOnPage(boxes: [
        para('a', 1),
        para('b', 1, const Style(breakBefore: BreakBefore.page)),
      ], columnHeight: 64, columnCount: 2);
      expect(keys(fit.columns[0]), ['a']);
      expect(keys(fit.columns[1]), ['b']);
    });

    test('break-after: page forces a column break', () {
      final fit = fitColumnsOnPage(boxes: [
        para('a', 1, const Style(breakAfter: BreakAfter.page)),
        para('b', 1),
      ], columnHeight: 64, columnCount: 2);
      expect(keys(fit.columns[0]), ['a']);
      expect(keys(fit.columns[1]), ['b']);
    });

    test('break-inside: avoid moves a splitting box to the next column', () {
      final fit = fitColumnsOnPage(boxes: [
        para('a', 2),
        para('b', 3, const Style(breakInside: BreakInside.avoid)),
      ], columnHeight: 64, columnCount: 2);
      expect(keys(fit.columns[0]), ['a']);
      expect(keys(fit.columns[1]), ['b']);
      expect(fit.columns[1].children.single.blockSize, 48);
    });

    test('widows: a paragraph never leaves a single line for the next column',
        () {
      // 5 lines in 4-line columns: 3 + 2 instead of 4 + 1.
      final fit = fitColumnsOnPage(
          boxes: [para('a', 5)], columnHeight: 64, columnCount: 2);
      expect(fit.columns[0].consumedBlockSize, 48);
      expect(fit.columns[1].consumedBlockSize, 32);
      expect(fit.hasOverflow, isFalse);
    });

    test('a single paragraph fragments across the column boundary', () {
      final fit = fitColumnsOnPage(
          boxes: [para('a', 6)], columnHeight: 64, columnCount: 2);
      expect(fit.columns[0].consumedBlockSize, 64);
      expect(fit.columns[1].consumedBlockSize, 32);
    });
  });

  group('production drivers honor the paragraph `breakBefore` attr', () {
    // 320×96 pages: four single-line paragraphs (with their 8px gaps) fit.
    const cfg = PrintLayoutConfig(
        pageSize: PrintPageSize(320, 96),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0));
    final s = buildDoc([
      const B('doc', 'document'),
      B('p0', 'paragraph', parent: 'doc', inline: txt('a')),
      B('p1', 'paragraph',
          parent: 'doc',
          inline: txt('b'),
          attrs: const {'breakBefore': 'page'}),
      B('p2', 'paragraph', parent: 'doc', inline: txt('c')),
    ]);

    test('LayoutDriver starts the paragraph on a new page', () {
      final pages = driverFor(cfg).layout(s);
      expect(pages, hasLength(2));
      expect(_owners(pages[0]), ['p0']);
      expect(_owners(pages[1]), ['p1', 'p2']);
    });

    test('VirtualLayoutTree plans the same break', () {
      final tree = VirtualLayoutTree(state: s, driver: driverFor(cfg));
      expect(tree.pageCount, 2);
      expect(tree.pageIndexOfBlock(bid('p0')), 0);
      expect(tree.pageIndexOfBlock(bid('p1')), 1);
      expect(tree.pageIndexOfBlock(bid('p2')), 1);
    });
  });
}
