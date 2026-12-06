// Regression tests for the page coordinate contract (TS `PageBox`): a page is
// the whole sheet and its children carry PAGE-RELATIVE coordinates, with the
// body content box at (margins.left, effectiveTopInset) on EVERY page — not
// the document-flow offset the content had before pagination.
import 'dart:convert';

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/hit_test.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

const _config = PrintLayoutConfig(
    pageSize: PrintPageSize(400, 300),
    margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20));

/// 40 one-line paragraphs ("line 0" … "line 39").
State _fortyParagraphs() {
  var state = createEmptyDocument();
  // A split moves the typed text into a new head; `para` keeps its id on the
  // empty tail, where the next line is typed.
  final para = getBlock(state, state.rootId)!.firstChildId!;
  for (var i = 0; i < 40; i++) {
    final text = 'line $i';
    state =
        insertText(state, Position(blockId: para, offset: 0), text, const {})
            .state;
    state = splitBlockAtPosition(state,
            Position(blockId: para, offset: text.length), productionAllocator)
        .state;
  }
  return state;
}

LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
    pageConfig: _config,
    shaper: createMockShaper(8, 16),
    registry: createDefaultComponentRegistry()));

/// Asserts every body child of [page] lies inside its content box
/// (page-relative) and the first one starts at the content top.
void _expectInsideContentBox(PageBox page) {
  expect(page.inlineSize, _config.pageSize.width, reason: 'page = full sheet');
  expect(page.blockSize, _config.pageSize.height, reason: 'page = full sheet');
  final top = page.effectiveTopInset;
  final bottom = page.blockSize - page.effectiveBottomInset;
  expect(page.children, isNotEmpty);
  expect(page.children.first.y, top, reason: 'page ${page.pageIndex}');
  for (final child in page.children) {
    expect(child.x, greaterThanOrEqualTo(_config.margins.left));
    expect(child.x + child.width,
        lessThanOrEqualTo(_config.pageSize.width - _config.margins.right));
    expect(child.y, greaterThanOrEqualTo(top), reason: child.key);
    expect(child.y + child.blockSize, lessThanOrEqualTo(bottom),
        reason: child.key);
  }
}

LineBox _line(int i, double y) => LineBox(
    key: 'line-$i',
    inlineOffset: 0,
    blockOffset: y,
    inlineSize: 100,
    blockSize: 20,
    x: 0,
    y: y,
    width: 100,
    height: 20,
    writingMode: WritingMode.horizontalTb,
    direction: Direction.ltr,
    ownerBlockId: const BlockId('para'));

BlockBox _block(String key, double y, double h, List<LayoutBox> children) =>
    BlockBox(
        key: key,
        inlineOffset: 0,
        blockOffset: y,
        inlineSize: 100,
        blockSize: h,
        x: 0,
        y: y,
        width: 100,
        height: h,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        children: children,
        ownerBlockId: BlockId(key));

void main() {
  const small = PrintLayoutConfig(
      pageSize: PrintPageSize(300, 200),
      margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20));

  test('paragraphs on pages >= 2 are page-relative (LayoutDriver)', () {
    final pages = _driver().layout(_fortyParagraphs());
    expect(pages.length, greaterThanOrEqualTo(3));
    for (final page in pages.take(3)) {
      expect(page.blockOffset, page.pageIndex * (300 + _config.pageGap));
      _expectInsideContentBox(page);
    }
    // Same layout on every full page: page 2 mirrors page 0.
    expect([for (final c in pages[2].children) c.y].take(5),
        [for (final c in pages[0].children) c.y].take(5));
  });

  test('VirtualLayoutTree pages are page-relative too', () {
    final tree =
        VirtualLayoutTree(state: _fortyParagraphs(), driver: _driver());
    expect(tree.pageCount, greaterThanOrEqualTo(3));
    _expectInsideContentBox(tree.getPage(2));
  });

  test('a BlockBox fragment on page 3 re-bases its lines', () {
    // A 30pt intro then a 20-line (400pt) block taller than the 160pt
    // content box: 6 lines on page 1, 8 on page 2, 6 on page 3.
    final para = _block(
        'para', 30, 400, [for (var i = 0; i < 20; i++) _line(i, i * 20.0)]);
    final doc = _block('doc', 0, 430, [_block('intro', 0, 30, const []), para]);
    final pages = paginateBlock(block: doc, config: small);
    expect(pages, hasLength(3));
    expect([for (final p in pages) p.children.length], [2, 1, 1]);
    final fragment = pages[2].children.single as BlockBox;
    expect(fragment.key, 'para-fragment-14');
    expect(fragment.x, 20);
    expect(fragment.y, 20, reason: 'fragment starts at the content top');
    expect(fragment.blockSize, 120);
    expect([for (final l in fragment.children) l.key],
        [for (var i = 14; i < 20; i++) 'line-$i']);
    expect([
      for (final l in fragment.children) l.y
    ], [
      for (var i = 0; i < 6; i++) i * 20.0
    ], reason: 'lines are fragment-local, starting at 0');
    for (final page in pages) {
      for (final child in page.children) {
        for (final line in (child as BlockBox).children) {
          final absBottom = child.y + line.y + line.blockSize;
          expect(absBottom, lessThanOrEqualTo(200 - 20));
        }
      }
    }
    // Page 1: the intro keeps its place and the first fragment follows it.
    expect(pages[0].children[0].y, 20);
    expect(pages[0].children[1].y, 50);
    expect((pages[0].children[1] as BlockBox).children.first.y, 0);
  });

  test('a fragmented table is page-relative on page 3', () {
    final rows = [
      for (var i = 0; i < 12; i++)
        TableRowBox(
            key: 'row-$i',
            inlineOffset: 0,
            blockOffset: i * 30.0,
            inlineSize: 200,
            blockSize: 30,
            x: 0,
            y: i * 30.0,
            width: 200,
            height: 30,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr),
    ];
    final table = TableBox(
        key: 'table',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 200,
        blockSize: 360,
        x: 0,
        y: 0,
        width: 200,
        height: 360,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        children: rows,
        rowHeights: List.filled(12, 30.0),
        columnWidths: const [200],
        headerRowCount: 1);
    final pages =
        paginateBlock(block: _block('doc', 0, 360, [table]), config: small);
    expect(pages, hasLength(3));
    final fragment = pages[2].children.single as TableBox;
    expect(fragment.x, 20);
    expect(fragment.y, 20);
    // Repeated header row first, then the carried body rows, from 0.
    expect([for (final r in fragment.children) r.key],
        ['row-0', 'row-9', 'row-10', 'row-11']);
    expect([for (final r in fragment.children) r.y], [0, 30, 60, 90]);
    expect(fragment.y + fragment.blockSize, lessThanOrEqualTo(200 - 20));
    for (final page in pages) {
      expect(page.children.single.y, 20);
    }
  });

  test('caret on page 3 lies inside the page content rect', () {
    final pages = _driver().layout(_fortyParagraphs());
    final page = pages[2];
    final first = page.children.first as BlockBox;
    final blockId = first.ownerBlockId!;
    final caret =
        caretRectForPosition(page, Position(blockId: blockId, offset: 2));
    expect(caret, isNotNull);
    expect(caret!.x, greaterThanOrEqualTo(page.x + _config.margins.left));
    expect(caret.x,
        lessThanOrEqualTo(page.x + page.width - _config.margins.right));
    expect(caret.y, greaterThanOrEqualTo(page.y + page.effectiveTopInset));
    expect(caret.y + caret.height,
        lessThanOrEqualTo(page.y + page.height - page.effectiveBottomInset));
    // Hit-testing the caret point resolves back to the same block.
    final hit = hitTestPage(page, caret.x + 1, caret.y + caret.height / 2);
    expect(hit?.blockId, blockId);
  });

  test('PDF page emitter places page-2 text inside the MediaBox', () {
    final pages = _driver().layout(_fortyParagraphs());
    List<(double, double)> textOrigins(PageBox page) {
      final result = emitPageContent(
          page,
          PageEmitDeps(
              provider: createStandard14FontProvider(),
              fontResourceName: (_) => '/F0',
              imageResourceName: (_) => '/Im0'));
      final content = latin1.decode(result.contentBytes);
      return [
        for (final m in RegExp(r'(-?[\d.]+) (-?[\d.]+) Td').allMatches(content))
          (double.parse(m.group(1)!), double.parse(m.group(2)!)),
      ];
    }

    final (_, _, w, h) = mediaBoxOf(pages[1].width, pages[1].height);
    expect(w, 400 * pxToPt);
    expect(h, 300 * pxToPt);
    final page2 = textOrigins(pages[1]);
    expect(page2, isNotEmpty);
    for (final (x, y) in page2) {
      expect(x, inInclusiveRange(_config.margins.left * pxToPt, w));
      expect(y, inInclusiveRange(_config.margins.bottom * pxToPt, h));
    }
    // Page 2 lays out like page 1: same first text origin.
    expect(page2.first, textOrigins(pages[0]).first);
  });
}
