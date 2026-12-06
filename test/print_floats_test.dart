// CSS 9.5 floats in the print layout — ports of the float cases of TS
// `packages/print/src/integration/image-wrap.test.ts`,
// `integration/floats-real.test.ts`, `layout/bfc.test.ts` ("BFC — floats",
// clearance) and `integration/floats-pagination.test.ts`, plus the
// production wiring (LayoutDriver / VirtualLayoutTree, cache reuse).
//
// TS `layoutBlock(root, …, makeRootContext(cs, W))` maps to Dart
// `layoutBlockTree(root: …, inlineSize: W)`; the TS virtualized float
// pushing (measure + materialize) maps to `stackFlowBlocks` +
// `paginateBlock(floatRelayout: …)`, the production path of both drivers.
//
// Accepted divergences:
// - Dart `layoutBlockTree` has no anonymous inline-run groups: a TS parent
//   mixing floats and bare text children is ported with the text wrapped in
//   a `display: block` paragraph (same float environment — a non-BFC block
//   inherits its parent's).
// - TS `inFlowConsumed` has no Dart `layoutBlockTree` counterpart; the
//   in-flow extent is read from `stackFlowBlocks` (`FlowStack
//   .inFlowBlockSize`).
// - The TS float-pushing list-counter test is not ported: Dart list markers
//   are render-baked (`markerText`) and never counted by the layout.
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/float_flow.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart' as pc;

final TextShaper _shaper10 = createMockShaper(10, 16);

ElementBox _cascade(ElementBox root) => cascadePass(root) as ElementBox;

/// TS `layoutBlock(cascadePass(root), 0, 0, makeRootContext(cs, width))`.
BlockBox _layout(ElementBox root, double width, {TextShaper? shaper}) =>
    layoutBlockTree(
      root: _cascade(root),
      shaper: shaper ?? _shaper10,
      inlineSize: width,
      fallbackStyle: initialComputedStyle,
    );

ElementBox _float(String key, Float side, double w, double h,
        {List<RenderNode> children = const [], LayoutBoxMetadata? meta}) =>
    createElementBox(
        key,
        Style(display: Display.block, float: side, inlineSize: w, blockSize: h),
        children,
        meta);

ElementBox _block(String key, List<RenderNode> children,
        {Clear? clear,
        double? blockSize,
        double marginBlockStart = 0,
        Display display = Display.block,
        WhiteSpace? whiteSpace}) =>
    createElementBox(
        key,
        Style(
          display: display,
          clear: clear,
          blockSize: blockSize,
          whiteSpace: whiteSpace,
          marginBlockStart: marginBlockStart == 0
              ? null
              : LengthOrAuto.length(Length.px(marginBlockStart)),
        ),
        children);

ElementBox _textBlock(String key, String text, {Clear? clear}) =>
    _block(key, [createTextBox('$key-t', const Style(), text)], clear: clear);

LayoutBox? _find(LayoutBox box, String key) {
  if (box.key == key) return box;
  final kids = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    LineBox(:final children) => children,
    _ => const <LayoutBox>[],
  };
  for (final c in kids) {
    final r = _find(c, key);
    if (r != null) return r;
  }
  return null;
}

void _collectLines(
    LayoutBox box, double dy, List<({LineBox line, double y})> out) {
  if (box is LineBox) {
    out.add((line: box, y: dy + box.y));
    return;
  }
  final kids = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    _ => const <LayoutBox>[],
  };
  final base = box is PageBox ? 0.0 : dy + box.y;
  for (final c in kids) {
    _collectLines(c, base, out);
  }
}

/// Every line under [box] with its block offset in [box]'s frame.
List<({LineBox line, double y})> _lines(LayoutBox box) {
  final out = <({LineBox line, double y})>[];
  final kids = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    _ => const <LayoutBox>[],
  };
  for (final c in kids) {
    _collectLines(c, 0, out);
  }
  return out;
}

/// The text-bearing lines under [box] (skips the empty strut line of a
/// childless float block).
List<({LineBox line, double y})> _textLines(LayoutBox box) =>
    _lines(box).where((l) => l.line.children.isNotEmpty).toList();

const double _contentW = 500;
const double _w = 100;
const double _h = 32;
const _longText = 'alpha bravo charl delta echox foxtr golfx hotel india juliz '
    'kiloz limaa mikee novem oscar papaa quebe romeo';

// ── floats-pagination harness (TS `buildTree`) ─────────────────────────────

/// 600×80 pages (5 lines of the 8×16 mock shaper), no margins.
const _pageConfig = PrintLayoutConfig(
    pageSize: PrintPageSize(600, 80),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 20);

final TextShaper _shaper8 = createMockShaper(8, 16);

ElementBox _para(String id, int n, {Clear? clear}) => createElementBox(
        id,
        Style(display: Display.block, whiteSpace: WhiteSpace.pre, clear: clear),
        [
          createTextBox('$id-t', const Style(whiteSpace: WhiteSpace.pre),
              [for (var i = 0; i < n; i++) '$id$i'].join('\n')),
        ]);

/// Lays the document [children] out through the production flow
/// ([stackFlowBlocks]: leaf blocks via `layoutLeafBlock`, floats via
/// `layoutFloatBox`) and paginates it with float pushing.
List<PageBox> _paginate(List<ElementBox> children,
    {bool pushing = true, PrintLayoutConfig config = _pageConfig}) {
  final root = _cascade(
      createElementBox('root', const Style(display: Display.block), children));
  final nodes = root.children.cast<ElementBox>();
  final width = config.contentWidth;
  BlockBox stack(Map<String, double> pushed) {
    final s = stackFlowBlocks(
      nodes: nodes,
      inlineSize: width,
      pushedFloats: pushed,
      layoutInFlow: (i, exclusions) => layoutLeafBlock(
        node: nodes[i],
        key: nodes[i].key,
        ownerBlockId: BlockId(nodes[i].key),
        shaper: _shaper8,
        style: nodes[i].computedStyle!,
        inlineSize: width,
        exclusions: exclusions,
      ),
      layoutFloat: (i) => layoutFloatBox(
          node: nodes[i],
          containingInlineSize: width,
          shaper: _shaper8,
          fallbackStyle: initialComputedStyle),
      placeInFlow: (box, y) => translateLayoutBox(box, 0, y - box.y),
    );
    return BlockBox(
      key: 'root',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: width,
      blockSize: s.blockSize,
      x: 0,
      y: 0,
      width: width,
      height: s.blockSize,
      writingMode: root.computedStyle!.writingMode,
      direction: root.computedStyle!.direction,
      computedStyle: root.computedStyle,
      children: s.children,
    );
  }

  return paginateBlock(
      block: stack(const {}),
      config: config,
      floatRelayout: pushing ? stack : null);
}

void main() {
  group('image-wrap topology (TS integration/image-wrap.test.ts)', () {
    ElementBox imgFloat(String key, double h) =>
        _float(key, Float.inlineStart, _w, h,
            meta: LayoutBoxMetadata(
                image: ImageMetadata(src: 'x.png', width: _w, height: h)));

    test(
        'wrap:left image float pushes the overlapping paragraph lines right '
        'by W, returns to full width below', () {
      final out = _layout(
          createElementBox('root', const Style(display: Display.block), [
            imgFloat('img', _h),
            _textBlock('para', _longText),
          ]),
          _contentW);
      final imgBox = _find(out, 'img')!;
      expect(imgBox.inlineOffset, 0);
      expect(imgBox.x, 0);
      expect(imgBox.inlineSize, _w);
      expect(imgBox.blockSize, _h);

      final lines = _lines(out);
      expect(lines.length, greaterThanOrEqualTo(3));
      final overlapping = lines.where((l) => l.y < _h).toList();
      final below = lines.where((l) => l.y >= _h).toList();
      expect(overlapping.length, greaterThanOrEqualTo(2));
      expect(below.length, greaterThanOrEqualTo(1));
      for (final l in overlapping) {
        expect(l.line.inlineOffset, _w);
        expect(l.line.x, _w);
        expect(l.line.inlineSize, _contentW - _w);
      }
      expect(overlapping.map((l) => l.y).toList()..sort(), [0, 16]);
      for (final l in below) {
        expect(l.line.inlineOffset, 0);
        expect(l.line.x, 0);
        expect(l.line.inlineSize, _contentW);
      }
      expect(below.first.y, _h);
    });

    test(
        'control: the SAME paragraph with NO preceding float lays out '
        'full-width on every line', () {
      final out = _layout(
          createElementBox('root-control', const Style(display: Display.block),
              [_textBlock('para', _longText)]),
          _contentW);
      final lines = _lines(out);
      expect(lines.length, greaterThanOrEqualTo(3));
      for (final l in lines) {
        expect(l.line.inlineOffset, 0);
        expect(l.line.x, 0);
        expect(l.line.inlineSize, _contentW);
      }
      expect(lines.first.y, 0);
    });

    test(
        'page-fit characterization: a float TALLER than the page space, '
        'alone on its page, OVERFLOWS it (placed, not split or re-pushed)', () {
      const floatH = 40.0;
      final pages = _paginate([imgFloat('tall', floatH)],
          config: const PrintLayoutConfig(
              pageSize: PrintPageSize(_contentW, 20),
              margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0)));
      expect(pages, hasLength(1));
      final tall = _find(pages.single, 'tall')!;
      expect(tall.y, 0);
      expect(tall.blockSize, floatH);
    });
  });

  group('BFC — floats (TS layout/bfc.test.ts)', () {
    test('a left-floated child is placed and BFC encloses it', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block), [
            _float('img', Float.inlineStart, 100, 50),
            _textBlock('t', 'x'),
          ]),
          500);
      expect(out.height, greaterThanOrEqualTo(50));
    });

    test('the in-flow extent excludes an overflowing float (≠ box.blockSize)',
        () {
      final out = _layout(
          createElementBox('root', const Style(display: Display.block), [
            _float('f', Float.inlineStart, 50, 200),
            _textBlock('p', 'x'),
          ]),
          500);
      expect(out.blockSize, greaterThanOrEqualTo(200));
      final p = _find(out, 'p')!;
      expect(p.y + p.blockSize, lessThan(200));
    });

    test("clear: 'inline-start' pushes a block below active floats", () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block), [
            _float('f', Float.inlineStart, 50, 100),
            _block('after', const [], clear: Clear.inlineStart, blockSize: 20),
          ]),
          500);
      final after = out.children.firstWhere((c) => c.key == 'after');
      expect(after.y, greaterThanOrEqualTo(100));
    });

    test('a right-floated child is placed at the right edge', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block),
              [_float('img', Float.inlineEnd, 100, 50)]),
          500);
      final f = out.children.firstWhere((c) => c.key == 'img');
      expect(f, isA<BlockBox>());
      expect(f.x, 400);
    });

    test('L-A: float box has consistent logical AND physical position', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block),
              [_float('f', Float.inlineStart, 80, 40)]),
          500);
      final f = out.children.firstWhere((c) => c.key == 'f');
      expect(f.inlineOffset, 0);
      expect(f.blockOffset, 0);
      expect(f.x, 0);
      expect(f.y, 0);
      expect(f.inlineSize, 80);
      expect(f.x, f.inlineOffset);
      expect(f.y, f.blockOffset);
    });

    test('L-A: right-float has consistent logical AND physical position', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block),
              [_float('img', Float.inlineEnd, 100, 50)]),
          500);
      final f = out.children.firstWhere((c) => c.key == 'img');
      expect(f.x, 400);
      expect(f.inlineOffset, f.x);
      expect(f.y, f.blockOffset);
    });

    test(
        "L-A: stacked floats — second float's logical/physical position "
        'matches', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block), [
            _float('f1', Float.inlineStart, 80, 30),
            _float('f2', Float.inlineStart, 80, 30),
          ]),
          100);
      final f1 = out.children.firstWhere((c) => c.key == 'f1');
      final f2 = out.children.firstWhere((c) => c.key == 'f2');
      expect(f1.inlineOffset, f1.x);
      expect(f1.blockOffset, f1.y);
      expect(f2.inlineOffset, f2.x);
      expect(f2.blockOffset, f2.y);
      expect(f2.blockOffset, greaterThan(0));
    });

    test('clearance prevents marginBlockStart collapse with parent', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.flowRoot), [
            _float('f1', Float.inlineStart, 100, 50),
            _block('c', [createTextBox('t', const Style(), 'x')],
                clear: Clear.inlineStart, marginBlockStart: 20),
          ]),
          500);
      expect(_find(out, 'c')!.y, 70);
    });
  });

  group('Real CSS 9.5 floats (TS integration/floats-real.test.ts)', () {
    test('two same-side floats stack vertically when first fills container',
        () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.flowRoot), [
            _float('f1', Float.inlineStart, 200, 50),
            _float('f2', Float.inlineStart, 200, 50),
          ]),
          200);
      expect(_find(out, 'f2')!.y, 50);
    });

    test(
        'inline-start and inline-end floats coexist when widths sum less than '
        'container', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.flowRoot), [
            _float('fs', Float.inlineStart, 80, 50),
            _float('fe', Float.inlineEnd, 80, 50),
          ]),
          200);
      expect(_find(out, 'fs')!.blockOffset, 0);
      expect(_find(out, 'fe')!.blockOffset, 0);
    });

    test('below-min-content line starts below float (line push)', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block), [
            _float('f', Float.inlineStart, 150, 30),
            _textBlock('t', 'XXXXXX'),
          ]),
          200);
      expect(out.blockSize, greaterThanOrEqualTo(30));
      // 60px of text does not fit the 50px beside the float: pushed below.
      expect(_textLines(out).first.y, 30);
    });

    test(
        'clearance + margin-collapse: cleared box gets clearance + '
        'uncollapsed margin', () {
      final out = _layout(
          createElementBox('p', const Style(display: Display.block), [
            _float('f', Float.inlineStart, 100, 40),
            _block('clr', const [],
                clear: Clear.inlineStart, blockSize: 20, marginBlockStart: 15),
          ]),
          300);
      expect(_find(out, 'clr')!.blockOffset, greaterThanOrEqualTo(40));
    });

    test('self-collapsing flow-root with floats encloses them (clearfix)', () {
      final out = _layout(
          createElementBox('c', const Style(display: Display.flowRoot),
              [_float('f1', Float.inlineStart, 100, 50)]),
          500);
      expect(out.blockSize, greaterThanOrEqualTo(50));
    });

    test(
        "float whose explicit width doesn't fit at requested offset is pushed "
        'below (cross-side)', () {
      final out = _layout(
          createElementBox(
              'ec-parent', const Style(display: Display.flowRoot), [
            _float('ec-f-left', Float.inlineStart, 300, 50),
            _float('ec-f-right', Float.inlineEnd, 250, 50),
          ]),
          500);
      expect(_find(out, 'ec-f-right')!.y, 50);
    });

    test(
        'clear: inline-start lands block below float bottom even without '
        'margin', () {
      final out = _layout(
          createElementBox('clr-parent', const Style(display: Display.block), [
            _float('clr-float', Float.inlineStart, 100, 60),
            _block('clr-block', const [],
                clear: Clear.inlineStart, blockSize: 20),
          ]),
          500);
      expect(_find(out, 'clr-block')!.blockOffset, greaterThanOrEqualTo(60));
    });

    test(
        'floats on both sides leave inadequate gap — inline-content line '
        'pushed below', () {
      final out = _layout(
          createElementBox('bs-parent', const Style(display: Display.block), [
            _float('bs-f-left', Float.inlineStart, 160, 60),
            _float('bs-f-right', Float.inlineEnd, 100, 60),
            _textBlock('bs-text', 'HELLO'),
          ]),
          300);
      expect(_textLines(out).first.y, greaterThanOrEqualTo(60));
    });

    test(
        'atomic float (no children, explicit blockSize) reports blockSize H, '
        'not content-derived 0', () {
      final out = _layout(
          createElementBox('af-parent', const Style(display: Display.block),
              [_float('atomic-float', Float.inlineStart, 100, 32)]),
          500);
      final f = _find(out, 'atomic-float')!;
      expect(f.blockSize, 32);
      expect(f.inlineSize, 100);
      expect(f.inlineOffset, 0);
      expect(f.blockOffset, 0);
    });

    test(
        'float WITH text content shorter than explicit blockSize reports H '
        'AND preserves its content children', () {
      final out = _layout(
          createElementBox('tf-parent', const Style(display: Display.block), [
            _float('tall-float', Float.inlineStart, 60, 80,
                children: [createTextBox('tf-text', const Style(), 'WORDS')]),
          ]),
          500);
      final f = _find(out, 'tall-float')! as BlockBox;
      expect(f.blockSize, 80);
      expect(f.inlineSize, 60);
      expect(f.children, isNotEmpty);
      expect(_lines(f).first.line.blockSize, 16);
    });

    test(
        'Dart: a BFC root sibling (flow-root) gets a fresh float environment '
        '(TS: not narrowed beside the outer float)', () {
      final out = _layout(
          createElementBox('root', const Style(display: Display.block), [
            _float('f', Float.inlineStart, 100, 40),
            _block('fr', [createTextBox('fr-t', const Style(), 'abc')],
                display: Display.flowRoot),
          ]),
          500);
      final line = _textLines(out).single;
      expect(line.line.x, 0);
      expect(line.line.inlineSize, 500);
    });

    test(
        'Dart: RTL — an inline-start float sits at the physical right and '
        'the lines narrow from the right', () {
      final out = _layout(
          createElementBox('root',
              const Style(display: Display.block, direction: Direction.rtl), [
            _float('f', Float.inlineStart, 100, 32),
            _textBlock('p', _longText),
          ]),
          500);
      expect(_find(out, 'f')!.x, 400);
      final first = _textLines(out).first;
      expect(first.line.x, 0);
      expect(first.line.inlineSize, 400);
    });
  });

  group('#528 cross-page float pushing (TS integration/floats-pagination)', () {
    test(
        'a float that does not fit the remaining page space is pushed to the '
        'top of the next page', () {
      final pages = _paginate([
        _para('a', 3),
        _float('f', Float.inlineStart, 200, 40),
        _para('b', 6),
      ]);
      expect(_find(pages[0], 'f'), isNull,
          reason: 'float must NOT be on page 1');
      final f = _find(pages[1], 'f');
      expect(f, isNotNull, reason: 'float must be on page 2');
      expect(f!.y, 0, reason: 'float at page-2 content top');
      // In-flow content after the float keeps flowing on page 1.
      expect(_lines(pages[0]).length, greaterThanOrEqualTo(5));
      // Lines beside the float on page 2 are narrowed.
      final first = _textLines(pages[1]).first;
      expect(first.line.inlineSize, lessThan(600));
      expect(first.line.x, 200);
    });

    test('a float pushed off the LAST page lands on a NEW trailing page', () {
      final pages =
          _paginate([_para('a', 5), _float('f', Float.inlineStart, 200, 40)]);
      expect(pages.length, greaterThanOrEqualTo(2));
      expect(_find(pages[0], 'f'), isNull);
      final f = _find(pages[1], 'f');
      expect(f, isNotNull);
      expect(f!.y, 0);
      expect(_textLines(pages[1]), isEmpty);
    });

    test(
        'a clear block after a pushed float on the source page is NOT '
        'cleared by it', () {
      final pages = _paginate([
        _para('a', 3),
        _float('f', Float.inlineStart, 200, 40),
        _para('c', 1, clear: Clear.both),
      ]);
      expect(_find(pages[0], 'f'), isNull);
      expect(_find(pages[1], 'f'), isNotNull);
      final c = _find(pages[0], 'c');
      expect(c, isNotNull);
      expect(c!.y, 48);
    });

    test('a clear block on the landing page IS cleared by the pushed float',
        () {
      final pages = _paginate([
        _para('a', 5),
        _float('f', Float.inlineStart, 200, 40),
        _para('c', 1, clear: Clear.inlineStart),
      ]);
      final f = _find(pages[1], 'f');
      expect(f, isNotNull);
      expect(f!.y, 0);
      final c = _find(pages[1], 'c');
      expect(c, isNotNull);
      expect(c!.y, greaterThanOrEqualTo(40));
    });

    test(
        'two same-side pushed floats land in source order; an opposite-side '
        'pushed float coexists at the top', () {
      final pages = _paginate([
        _para('a', 4),
        _float('f0', Float.inlineStart, 500, 40),
        _float('f1', Float.inlineStart, 200, 30),
        _float('f2', Float.inlineEnd, 80, 25),
        _para('b', 8),
      ]);
      for (final k in ['f0', 'f1', 'f2']) {
        expect(_find(pages[0], k), isNull, reason: '$k pushed off page 1');
        expect(_find(pages[1], k), isNotNull, reason: '$k on page 2');
      }
      expect(_find(pages[1], 'f0')!.y, 0);
      expect(_find(pages[1], 'f1')!.y, 40);
      expect(_find(pages[1], 'f2')!.y, 0);
    });

    test(
        'a float taller than a whole page overflows (is placed, not '
        're-pushed) — bounded page count', () {
      final pages =
          _paginate([_para('a', 4), _float('f', Float.inlineStart, 200, 200)]);
      expect(pages.length, lessThan(10));
      expect(_find(pages[0], 'f'), isNull);
      final f = _find(pages[1], 'f');
      expect(f, isNotNull);
      expect(f!.y, 0);
    });

    test(
        'without pushing (TS legacy paginateRoot) the float overflows its '
        'source page', () {
      final pages = _paginate([
        _para('a', 3),
        _float('f', Float.inlineStart, 200, 40),
        _para('b', 6),
      ], pushing: false);
      final f = _find(pages[0], 'f');
      expect(f, isNotNull);
      expect(f!.y, 48);
      expect(f.y + f.blockSize, greaterThan(80));
    });
  });

  group('production wiring (LayoutDriver / VirtualLayoutTree)', () {
    State imageDoc({String wrap = 'left', bool withImage = true}) =>
        pc.buildDoc([
          const pc.B('doc', 'document'),
          for (var i = 0; i < 3; i++)
            pc.B('a$i', 'paragraph', parent: 'doc', inline: pc.txt('a$i')),
          if (withImage)
            pc.B('img', 'image', parent: 'doc', attrs: {
              'src': 'i.png',
              'width': 200,
              'height': 40,
              'wrap': wrap,
            }),
          for (var i = 0; i < 6; i++)
            pc.B('b$i', 'paragraph', parent: 'doc', inline: pc.txt('b$i')),
        ]);

    test(
        'LayoutDriver and VirtualLayoutTree push a non-fitting image float '
        'to the next page and narrow the lines beside it', () {
      final state = imageDoc();
      final driverPages = pc.layoutPages(state, config: _pageConfig);
      final vtPages = pc.virtualTree(state, config: _pageConfig).getPages(0, 2);
      for (final pages in [driverPages, vtPages]) {
        expect(_find(pages[0], 'img'), isNull);
        final img = _find(pages[1], 'img')!;
        expect(img.y, 0);
        expect(img.x, 0);
        final besides = _textLines(pages[1]).where((l) => l.y < 40).toList();
        expect(besides, isNotEmpty);
        for (final l in besides) {
          expect(l.line.x, 200);
          expect(l.line.inlineSize, 400);
        }
      }
    });

    test('a float-affected block is not reused against different floats', () {
      final driver = pc.driverFor(pc.pageConfig(width: 500, height: 2000),
          shaper: createMockShaper(8, 16));
      final leftDoc = imageDoc(wrap: 'left');
      final narrowed = driver.layout(leftDoc);
      double xOf(List<PageBox> pages, String id) => _lines(pages.first)
          .firstWhere((l) => l.line.ownerBlockId == BlockId(id))
          .line
          .x;
      expect(xOf(narrowed, 'b0'), 200);
      // Same render nodes for the paragraphs, a right float instead: the
      // cached (left-narrowed) b0 must not be reused.
      final right = driver.layout(imageDoc(wrap: 'right'));
      expect(xOf(right, 'b0'), 0);
      expect(
          _lines(right.first)
              .firstWhere((l) => l.line.ownerBlockId == const BlockId('b0'))
              .line
              .inlineSize,
          300);
      // The float gone: full width again.
      final none = driver.layout(imageDoc(withImage: false));
      expect(xOf(none, 'b0'), 0);
      expect(
          _lines(none.first)
              .firstWhere((l) => l.line.ownerBlockId == const BlockId('b0'))
              .line
              .inlineSize,
          500);
      // An incremental pass over the SAME floats reuses the blocks (the
      // narrowed ones included: same float signature).
      driver.layout(leftDoc);
      final hits = driver.cacheHits;
      final again = driver.layout(leftDoc, dirtyIds: {const BlockId('b5')});
      expect(driver.cacheHits, greaterThan(hits));
      expect(xOf(again, 'b0'), 200);
    });
  });
}
