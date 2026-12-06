// Parity port of `packages/print/src/layout/physicalize-vertical.test.ts` and
// `vertical-geometry.test.ts`, adapted to the Dart contract: the Dart layout
// passes produce the horizontal-tb PROJECTION of every writing mode, and
// `physicalizeVertical` bakes the whole logical→physical map (inline axis →
// physical Y; block axis → physical X, mirrored for vertical-rl).
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/physicalize_vertical.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

/// A box in the horizontal projection: x/width inline, y/height block.
BlockBox _block(String key, WritingMode wm,
        {double x = 0,
        double y = 0,
        double inlineSize = 100,
        double blockSize = 50,
        Direction direction = Direction.ltr,
        List<LayoutBox> children = const []}) =>
    BlockBox(
        key: key,
        inlineOffset: x,
        blockOffset: y,
        inlineSize: inlineSize,
        blockSize: blockSize,
        x: x,
        y: y,
        width: inlineSize,
        height: blockSize,
        writingMode: wm,
        direction: direction,
        children: children);

TextRunBox _run(String key, WritingMode wm,
        {double x = 0, double y = 0, double w = 16, double h = 16}) =>
    TextRunBox(
        key: key,
        inlineOffset: x,
        blockOffset: y,
        inlineSize: w,
        blockSize: h,
        x: x,
        y: y,
        width: w,
        height: h,
        writingMode: wm,
        direction: Direction.ltr,
        text: 'ab',
        offsetLength: 2);

PageBox _page(WritingMode wm,
        {required List<LayoutBox> children,
        BlockBox? headerSlot,
        double inlineSize = 200,
        double blockSize = 1000,
        int pageIndex = 0}) =>
    createPageBox(
        key: 'page-$pageIndex',
        inlineSize: inlineSize,
        blockSize: blockSize,
        blockOffset: pageIndex * (blockSize + 20),
        writingMode: wm,
        direction: Direction.ltr,
        containingInlineSize: inlineSize,
        children: children,
        headerSlot: headerSlot,
        pageIndex: pageIndex);

State _vDoc(String wm, String text) => buildDoc([
      B('doc', 'document', attrs: {'writingMode': wm}),
      B('p', 'paragraph',
          parent: 'doc', attrs: {'writingMode': wm}, inline: txt(text)),
    ]);

List<LineBox> _linesOf(BlockBox para) =>
    para.children.whereType<LineBox>().toList();

BlockBox _paragraphOf(PageBox page) => page.children
    .whereType<BlockBox>()
    .firstWhere((b) => b.ownerBlockId == BlockId('p'));

void main() {
  group('physicalizeVertical — no-op for horizontal-tb', () {
    test('returns a horizontal-tb box UNCHANGED (same reference)', () {
      final box = _block('b', WritingMode.horizontalTb,
          children: [_run('r', WritingMode.horizontalTb)]);
      expect(identical(physicalizeVertical(box, 1000), box), isTrue);
    });

    test('returns a horizontal-tb page list UNCHANGED (same reference)', () {
      final pages = [
        _page(WritingMode.horizontalTb,
            children: [_block('b', WritingMode.horizontalTb)])
      ];
      expect(identical(physicalizeVerticalPages(pages), pages), isTrue);
    });
  });

  group('physicalizeVertical — vertical-rl block-axis mirror', () {
    test("mirrors a single box's physical x against its container block-size",
        () {
      final box = _block('b', WritingMode.verticalRl,
          x: 0, y: 30, inlineSize: 100, blockSize: 50);
      final p = physicalizeVertical(box, 1000);
      expect(p.x, 1000 - 30 - 50);
      expect(p.y, 0);
      expect(p.width, 50);
      expect(p.height, 100);
      // Logical fields are preserved.
      expect(p.blockOffset, 30);
      expect(p.inlineSize, 100);
      expect(p.blockSize, 50);
    });

    test(
        'mirrors each box against ITS OWN container, composing the correct ABS x (nested 2 levels)',
        () {
      const pageBlock = 1000.0;
      final grandchild = _block('g', WritingMode.verticalRl,
          y: 20, inlineSize: 100, blockSize: 30);
      final container = _block('c', WritingMode.verticalRl,
          y: 100, inlineSize: 100, blockSize: 200, children: [grandchild]);
      final p = physicalizeVertical(container, pageBlock) as BlockBox;
      final g = p.children.single;
      // abs x = P − b1 − b2 − s2.
      expect(p.x + g.x, pageBlock - 100 - 20 - 30);
    });

    test('mirrors deep children (text-run leaves under a vertical-rl block)',
        () {
      final line = LineBox(
          key: 'l',
          inlineOffset: 0,
          blockOffset: 16,
          inlineSize: 100,
          blockSize: 16,
          x: 0,
          y: 16,
          width: 100,
          height: 16,
          writingMode: WritingMode.verticalRl,
          direction: Direction.ltr,
          children: [_run('r', WritingMode.verticalRl, x: 24)]);
      final para = _block('p', WritingMode.verticalRl,
          inlineSize: 100, blockSize: 32, children: [line]);
      final p = physicalizeVertical(para, 1000) as BlockBox;
      final l = p.children.single as LineBox;
      final r = l.children.single;
      expect(l.x, 32 - 16 - 16);
      expect(l.y, 0);
      expect(r.x, 0);
      expect(r.y, 24);
      expect(r.width, 16);
      expect(r.height, 16);
    });

    test('preserves the RTL inline-axis coordinate through the mirror', () {
      // RTL: the horizontal projection already carries the mirrored inline
      // coordinate (x = CIS − inlineOffset − inlineSize = 200 − 10 − 60).
      final box = BlockBox(
          key: 'b',
          inlineOffset: 10,
          blockOffset: 0,
          inlineSize: 60,
          blockSize: 20,
          x: 130,
          y: 0,
          width: 60,
          height: 20,
          writingMode: WritingMode.verticalRl,
          direction: Direction.rtl);
      final p = physicalizeVertical(box, 500);
      expect(p.y, 130);
      expect(p.height, 60);
      expect(p.x, 500 - 0 - 20);
    });
  });

  group('physicalizeVertical — vertical-lr (no mirror, transpose only)', () {
    test('x = block offset, y = inline offset, sizes swapped', () {
      final box = _block('b', WritingMode.verticalLr,
          x: 5, y: 30, inlineSize: 100, blockSize: 50);
      final p = physicalizeVertical(box, 1000);
      expect(p.x, 30);
      expect(p.y, 5);
      expect(p.width, 50);
      expect(p.height, 100);
    });
  });

  group('physicalizeVertical — PageBox frame vs content', () {
    final content = _block('body', WritingMode.verticalRl,
        y: 40, inlineSize: 200, blockSize: 100);
    final header = _block('hdr', WritingMode.verticalRl,
        y: 0, inlineSize: 200, blockSize: 30);
    final page = _page(WritingMode.verticalRl,
        children: [content], headerSlot: header, pageIndex: 1);
    final phys = physicalizeVerticalPage(page);

    test('does NOT mirror the PageBox frame (pages stack along physical X)',
        () {
      expect(phys.x, page.blockOffset);
      expect(phys.y, 0);
      expect(phys.width, 1000);
      expect(phys.height, 200);
    });

    test('mirrors the page CONTENT against the FULL page block-size', () {
      final body = phys.children.single;
      expect(body.x, 1000 - 40 - 100);
      expect(body.y, 0);
    });

    test('mirrors the named header slot', () {
      expect(phys.headerSlot!.x, 1000 - 0 - 30);
    });

    test('a slot root adopts the page writing mode (page layout context)', () {
      final hSlot = _block('hdr', WritingMode.horizontalTb,
          blockSize: 30,
          children: [
            _block('hp', WritingMode.verticalRl, inlineSize: 200, blockSize: 16)
          ]);
      final p = physicalizeVerticalPage(
          _page(WritingMode.verticalRl, children: const [], headerSlot: hSlot));
      expect(p.headerSlot!.writingMode, WritingMode.verticalRl);
      expect(p.headerSlot!.x, 1000 - 30);
      expect(p.headerSlot!.children.single.x, 30 - 16);
    });

    test('is idempotent: a physicalized page is returned as is', () {
      expect(identical(physicalizeVerticalPage(phys), phys), isTrue);
      final list = [phys];
      expect(identical(physicalizeVerticalPages(list), list), isTrue);
    });
  });

  // vertical-geometry.test.ts — a real "aa bb cc" paragraph through the Dart
  // pipeline (20px inline × 1000px block page, mock shaper 8×16).
  const config = PrintLayoutConfig(
      pageSize: PrintPageSize(20, 1000),
      margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
      pageGap: 20);

  group('P3.3 vertical-geometry — vertical-rl multi-line paragraph', () {
    final page =
        layoutPages(_vDoc('vertical-rl', 'aa bb cc'), config: config).first;
    final para = _paragraphOf(page);
    final lines = _linesOf(para);

    test('wraps into (at least) three lines', () {
      expect(lines.length, greaterThanOrEqualTo(3));
    });

    test('stacks line boxes RIGHT → LEFT along physical X (mirror visible)',
        () {
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].x, lessThan(lines[i - 1].x));
      }
    });

    test(
        "each line's physical x is the block-axis mirror against the paragraph block-size",
        () {
      for (final line in lines) {
        expect(line.x, para.blockSize - line.blockOffset - line.blockSize);
      }
      expect(lines.first.x, para.blockSize - lines.first.blockSize);
      expect(lines.first.x, greaterThan(0));
    });

    test("runs each line's inline extent along physical Y", () {
      for (final line in lines) {
        expect(line.width, line.blockSize);
        expect(line.height, greaterThanOrEqualTo(16));
        expect(line.y, 0);
      }
    });

    test('absolute line coords: 984 / 968 / 952 on physical X, absY = 0', () {
      final abs = getPagesLineIndex([page]).linesOf(BlockId('p'));
      expect([for (final l in abs) l.absoluteX], [984, 968, 952]);
      expect([for (final l in abs) l.absoluteY], [0, 0, 0]);
    });
  });

  group('P3.3 vertical-geometry — vertical-lr multi-line paragraph', () {
    final page =
        layoutPages(_vDoc('vertical-lr', 'aa bb cc'), config: config).first;
    final para = _paragraphOf(page);
    final lines = _linesOf(para);

    test('stacks line boxes LEFT → RIGHT along physical X (NO mirror)', () {
      expect(lines.length, greaterThanOrEqualTo(3));
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].x, greaterThan(lines[i - 1].x));
      }
    });

    test("each line's physical x is the un-mirrored block offset", () {
      for (final line in lines) {
        expect(line.x, line.blockOffset);
        expect(line.width, line.blockSize);
      }
    });

    test('absolute line coords: 0 / 16 / 32 on physical X', () {
      final abs = getPagesLineIndex([page]).linesOf(BlockId('p'));
      expect([for (final l in abs) l.absoluteX], [0, 16, 32]);
    });
  });

  group('P3.3 vertical-geometry — horizontal-tb control', () {
    final page =
        layoutPages(_vDoc('horizontal-tb', 'aa bb cc'), config: config).first;
    final lines = _linesOf(_paragraphOf(page));

    test('stacks line boxes TOP → BOTTOM along physical Y, no transpose', () {
      expect(lines.length, greaterThanOrEqualTo(3));
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].y, greaterThan(lines[i - 1].y));
      }
      for (final line in lines) {
        expect(line.width, line.inlineSize);
        expect(line.height, line.blockSize);
      }
    });
  });

  group(
      'physicalizeVertical — mirror against the FULL page block-size under NON-ZERO margins (C-1)',
      () {
    const marginConfig = PrintLayoutConfig(
        pageSize: PrintPageSize(600, 400),
        margins: PrintPageMargins(top: 40, right: 30, bottom: 40, left: 30),
        pageGap: 20);

    test('body paragraph mirrors against 400, not the 320 content size', () {
      final page =
          layoutPages(_vDoc('vertical-rl', 'x'), config: marginConfig).first;
      final para = _paragraphOf(page);
      // Page-relative block offset of the body = top margin (40).
      expect(para.x, 400 - 40 - para.blockSize);
      expect(para.x, isNot(320 - 40 - para.blockSize));
      // Inline-start margin lands on physical Y.
      expect(para.y, 30);
    });
  });
}
