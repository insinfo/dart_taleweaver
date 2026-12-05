import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_of_field_target.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

BlockId _bid(String s) => BlockId(s);

// A fixture plan: only top-level blocks are indexed (mirrors recordBlockMaps).
PageSpanIndex _planWith(Map<String, ({int first, int last})> spans) =>
    MapPageSpanIndex(spans);

// A fixture parent map.
BlockParentLookup _parentOfFrom(Map<String, String?> parents) {
  return (BlockId id) {
    final p = parents[id];
    return p == null ? null : _bid(p);
  };
}

BlockBox _owned(String owner, double y) => BlockBox(
      key: '$owner@$y',
      inlineOffset: 0,
      blockOffset: y,
      inlineSize: 100,
      blockSize: 10,
      x: 0,
      y: y,
      width: 100,
      height: 10,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      ownerBlockId: _bid(owner),
    );

PageBox _page(int index, List<LayoutBox> children) => PageBox(
      key: 'page-$index',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 100,
      blockSize: 100,
      x: 0,
      y: 0,
      width: 100,
      height: 100,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
      pageIndex: index,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );

void main() {
  group('pageOfFieldTarget', () {
    test('top-level target -> its own first page (exact)', () {
      final plan = _planWith({'h1': (first: 3, last: 3)});
      expect(pageOfFieldTarget(plan, _bid('h1'), null), 3);
    });

    test('N1: target in a single-page container -> the container page', () {
      final plan = _planWith({'tbl': (first: 2, last: 2)});
      final parentOf = _parentOfFrom(
          {'h': 'cell', 'cell': 'row', 'row': 'tbl', 'tbl': null});
      expect(pageOfFieldTarget(plan, _bid('h'), parentOf), 2);
    });

    test(
        'N2: target in a page-spanning container -> container-start '
        "(the ancestor's first page)", () {
      final plan = _planWith({'tbl': (first: 4, last: 6)});
      final parentOf = _parentOfFrom({'h': 'cell', 'cell': 'tbl', 'tbl': null});
      expect(pageOfFieldTarget(plan, _bid('h'), parentOf), 4);
    });

    test("nested but no parentOf capability -> -1 (today's broken-ref)", () {
      final plan = _planWith({'tbl': (first: 2, last: 2)});
      expect(pageOfFieldTarget(plan, _bid('h'), null), -1);
      expect(pageOfFieldTarget(plan, _bid('h')), -1);
    });

    test('orphan (no indexed ancestor) -> -1', () {
      final plan = _planWith({});
      final parentOf = _parentOfFrom({'h': 'x', 'x': null});
      expect(pageOfFieldTarget(plan, _bid('h'), parentOf), -1);
    });

    test('cycle guard: a parent cycle terminates and returns -1', () {
      final plan = _planWith({});
      final parentOf = _parentOfFrom({'a': 'b', 'b': 'a'});
      expect(nearestTopLevelIndexedAncestor(parentOf, plan, _bid('a')), isNull);
      expect(pageOfFieldTarget(plan, _bid('a'), parentOf), -1);
    });
  });

  group('PageSpanIndex adapters', () {
    test('pageSpanIndexFromPages records first/last page of top-level blocks',
        () {
      final pages = [
        _page(0, [_owned('p1', 0), _owned('tbl', 10)]),
        _page(1, [_owned('tbl', 0)]),
        _page(2, [_owned('tbl', 0), _owned('p2', 10)]),
      ];
      final plan = pageSpanIndexFromPages(pages);
      expect(plan.pageSpanOfBlock('p1'), (first: 0, last: 0));
      expect(plan.pageSpanOfBlock('tbl'), (first: 0, last: 2));
      expect(plan.pageSpanOfBlock('p2'), (first: 2, last: 2));
      expect(plan.pageSpanOfBlock('missing'), isNull);
      final parentOf = _parentOfFrom({'h': 'cell', 'cell': 'tbl', 'tbl': null});
      expect(pageOfFieldTarget(plan, _bid('h'), parentOf), 0);
      expect(pageOfFieldTarget(plan, _bid('p2'), parentOf), 2);
    });

    test('pageSpanIndexFromFirstPages adapts a first-page index', () {
      final plan = pageSpanIndexFromFirstPages({_bid('a'): 5});
      expect(plan.pageSpanOfBlock('a'), (first: 5, last: 5));
      expect(pageOfFieldTarget(plan, _bid('a')), 5);
    });

    test(
        'pageSpanIndexFromPages indexes tables, images and multi-column '
        'tracks by key', () {
      const table = TableBox(
        key: 'tbl-fragment-3',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 10,
        blockSize: 10,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
      );
      const image = ImageBox(
        key: 'img',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 10,
        blockSize: 10,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        src: 'a.png',
      );
      final columns = MultiColumnBox(
        key: 'mc',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 10,
        blockSize: 10,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        columns: [
          BlockBox(
            key: 'col-0',
            inlineOffset: 0,
            blockOffset: 0,
            inlineSize: 10,
            blockSize: 10,
            x: 0,
            y: 0,
            width: 10,
            height: 10,
            writingMode: WritingMode.horizontalTb,
            direction: Direction.ltr,
            children: [_owned('inCol', 0)],
          ),
        ],
      );
      final plan = pageSpanIndexFromPages([
        _page(0, [table]),
        _page(1, [table, image]),
        _page(2, [columns]),
      ]);
      expect(plan.pageSpanOfBlock('tbl'), (first: 0, last: 1));
      expect(plan.pageSpanOfBlock('img'), (first: 1, last: 1));
      expect(plan.pageSpanOfBlock('inCol'), (first: 2, last: 2));
      expect(plan.pageSpanOfBlock('mc'), isNull);
    });
  });
}
