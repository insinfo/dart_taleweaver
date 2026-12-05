// Block-axis margin collapsing in the print BFCs — port of the margin cases
// of TS `packages/print/src/layout/bfc.test.ts` ("margin collapse: adjacent
// siblings / parent-first child / parent-last child / empty block",
// "clearance + margin-collapse interaction"), exercised on the shared
// collapser, the template flow, the top-level document flow (LayoutDriver /
// VirtualLayoutTree) and layoutBlockTree.
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/block_margins.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/template_layout.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

/// Stack [children] (`(blockSize, marginStart, marginEnd)`) through a
/// collapser; returns each child's offset and the content extent.
({List<double> offsets, double extent}) _stack(
    BlockMarginCollapser m, List<(double, double, double)> children) {
  var cursor = 0.0;
  final offsets = <double>[];
  for (final (size, start, end) in children) {
    final y = m.offsetBefore(cursor, start);
    cursor = m.place(y, size, start, end);
    offsets.add(size == 0 ? m.emptyChildOffset : y);
  }
  return (offsets: offsets, extent: cursor + m.trailing());
}

BlockMarginCollapser _root({bool top = true, bool bottom = true}) =>
    BlockMarginCollapser(noTopBoundary: top, noBottomBoundary: bottom);

ElementBox _para(String key, String text,
        {double start = 0, double end = 0, Clear? clear}) =>
    createElementBox(
        key,
        Style(
            display: Display.block,
            clear: clear,
            marginBlockStart: LengthOrAuto.length(Length.px(start)),
            marginBlockEnd: LengthOrAuto.length(Length.px(end))),
        [createTextBox('$key/t', const Style(), text)]);

const _config = PrintLayoutConfig(
    pageSize: PrintPageSize(400, 300),
    margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20));

LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
    pageConfig: _config,
    shaper: createMockShaper(8, 16),
    registry: createDefaultComponentRegistry()));

LeafBlockNode _p(String text, {double? start, double? end}) => LeafBlockNode(
    type: 'paragraph',
    attrs: {
      if (start != null) 'marginBlockStart': start,
      if (end != null) 'marginBlockEnd': end,
    },
    inlineContent: InlineContent([TextItem(text: text)]));

State _doc(List<LeafBlockNode> paragraphs) => buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: paragraphs),
    const <String, ListDef>{},
    createTestAllocator('block-margins'));

void main() {
  group('BlockMarginCollapser (TS bfc.ts margin bookkeeping)', () {
    test('collapses adjacent sibling margins to max', () {
      final r = _stack(_root(), [(20, 0, 30), (20, 10, 0)]);
      // c1 ends at 20; gap = max(30, 10) = 30; c2 starts at 50.
      expect(r.offsets, [0, 50]);
    });

    test(
        'first child marginBlockStart is suppressed when the parent has no '
        'top padding/border', () {
      final r = _stack(_root(), [(20, 30, 0)]);
      expect(r.offsets, [0]);
      expect(r.extent, 20);
    });

    test('first child marginBlockStart is honored with a top boundary', () {
      final r = _stack(_root(top: false), [(20, 30, 0)]);
      expect(r.offsets, [30]);
    });

    test(
        'last child marginBlockEnd is suppressed when the parent has no '
        'bottom padding/border', () {
      expect(_stack(_root(), [(20, 0, 30)]).extent, 20);
    });

    test('last child marginBlockEnd is honored with a bottom boundary', () {
      expect(_stack(_root(bottom: false), [(20, 0, 30)]).extent, 50);
    });

    test('empty block margins collapse together', () {
      // c1 0..10; empty's combined margin max(20, 30) = 30; c2 at 40.
      final r = _stack(_root(), [(10, 0, 0), (0, 20, 30), (10, 0, 0)]);
      expect(r.offsets, [0, 10, 40]);
    });

    test('clearance interrupts collapsing: the start margin adds', () {
      final m = _root();
      var cursor = m.place(m.offsetBefore(0, 0), 10, 0, 25);
      // Cleared down to 50: the pending 25 is consumed, the 20 adds.
      cursor = 50;
      expect(m.offsetBefore(cursor, 20, clearance: true), 70);
    });

    test('an anonymous box resets the pending end margin', () {
      final m = _root();
      var cursor = m.place(m.offsetBefore(0, 0), 10, 0, 30);
      m.anonymous();
      cursor += 16;
      expect(m.offsetBefore(cursor, 5), cursor + 5);
    });

    test('usedBlockMargins resolves px, percent and auto', () {
      final cs = (cascadePass(createElementBox(
              'p',
              Style(
                  display: Display.block,
                  marginBlockStart: LengthOrAuto.length(Length.percent(10)),
                  marginBlockEnd: LengthOrAuto.auto()),
              const [])) as ElementBox)
          .computedStyle;
      final m = usedBlockMargins(cs, 300);
      expect(m.start, 30);
      expect(m.end, 0);
      expect(usedBlockMargins(null, 300), (start: 0.0, end: 0.0));
    });
  });

  group('template flow (layoutTemplateRenderNode root)', () {
    final shaper = createMockShaper(8, 16);

    BlockBox layOut(List<RenderNode> children) => layoutTemplateRenderNode(
        root: cascadePass(createElementBox(
            'root', const Style(display: Display.block), children)),
        shaper: shaper,
        inlineSize: 200,
        fallbackStyle: initialComputedStyle);

    test('sibling paragraphs collapse; root edges suppress outer margins', () {
      final box = layOut([
        _para('p1', 'a', start: 12, end: 30),
        _para('p2', 'b', start: 10, end: 40),
      ]);
      expect([for (final c in box.children) c.y], [0, 16 + 30]);
      // The last end margin does not extend the root.
      expect(box.blockSize, 16 + 30 + 16);
    });

    test('clearance prevents marginBlockStart collapse (CSS 8.3.1)', () {
      // A 50px float, then a cleared paragraph with a 20px start margin:
      // clearance to 50, then the margin adds -> 70.
      final box = layOut([
        createElementBox(
            'f1',
            const Style(display: Display.block, float: Float.inlineStart),
            const [],
            const LayoutBoxMetadata(
                image: ImageMetadata(src: 'x.png', width: 100, height: 50))),
        _para('c', 'x', start: 20, clear: Clear.inlineStart),
      ]);
      expect(box.children.firstWhere((b) => b.key == 'c').y, 70);
    });
  });

  group('document flow (LayoutDriver / VirtualLayoutTree)', () {
    test(
        'top-level paragraphs collapse their margins; the first start and '
        'last end margins are suppressed', () {
      final state = _doc([
        _p('one', start: 12, end: 10),
        _p('two', start: 24, end: 6),
        _p('three', start: 0, end: 30),
      ]);
      final page = _driver().layout(state).single;
      final top = page.effectiveTopInset;
      expect([for (final c in page.children) c.y - top],
          [0, 16 + 24, 16 + 24 + 16 + 6]);
    });

    test('a margin before a page break is truncated (next page starts flush)',
        () {
      // 260px content; 16px lines with 20px collapsed gaps: 36px per
      // paragraph -> paragraphs at 0, 36, ..., 216 (7 fit: 216 + 16 <= 260).
      final state = _doc([for (var i = 0; i < 10; i++) _p('p$i', end: 20)]);
      final pages = _driver().layout(state);
      expect(pages, hasLength(2));
      final first = pages.first;
      expect(first.children, hasLength(7));
      expect([for (final c in first.children) c.y - first.effectiveTopInset],
          [for (var i = 0; i < 7; i++) i * 36.0]);
      // Page 2's first paragraph sits at the content top: the 20px margin
      // before the break is not carried over.
      final second = pages[1];
      expect(second.children.first.y, second.effectiveTopInset);
      expect(second.children[1].y - second.children.first.y, 36);
    });

    test('VirtualLayoutTree pages match the LayoutDriver margin geometry', () {
      final state = _doc([
        for (var i = 0; i < 10; i++) _p('p$i', start: 4, end: i.isEven ? 20 : 8)
      ]);
      final driverPages = _driver().layout(state);
      final tree = VirtualLayoutTree(state: state, driver: _driver());
      expect(tree.pageCount, driverPages.length);
      for (var i = 0; i < tree.pageCount; i++) {
        final page = tree.getPage(i);
        expect([
          for (final c in page.children) (c.key, c.y)
        ], [
          for (final c in driverPages[i].children) (c.key, c.y)
        ], reason: 'page $i');
      }
    });

    test('default paragraph margin is the cascaded 0.5em marginBlockEnd', () {
      final state = _doc([_p('one'), _p('two')]);
      final driver = _driver();
      final page = driver.layout(state).single;
      final cascaded = driver.lastCascaded! as ElementBox;
      ElementBox find(RenderNode n, String id) {
        if (n is ElementBox && n.key == id) return n;
        for (final c in (n as ElementBox).children.whereType<ElementBox>()) {
          try {
            return find(c, id);
          } on StateError {
            continue;
          }
        }
        throw StateError('missing $id');
      }

      final firstId = (page.children.first as BlockBox).ownerBlockId!;
      final gap =
          usedBlockMargins(find(cascaded, firstId.value).computedStyle, 360)
              .end;
      expect(page.children[1].y - page.children.first.y, 16 + gap);
      expect(gap, greaterThan(0));
    });
  });

  group('layoutBlockTree', () {
    final shaper = createMockShaper(8, 16);

    BlockBox tree(Style rootStyle, List<RenderNode> children) =>
        layoutBlockTree(
            root: cascadePass(createElementBox('root', rootStyle, children))
                as ElementBox,
            shaper: shaper,
            inlineSize: 200,
            fallbackStyle: initialComputedStyle);

    test('siblings collapse and unbounded edges are suppressed', () {
      final box = tree(const Style(display: Display.block), [
        _para('a', 'x', start: 30, end: 30),
        _para('b', 'y', start: 10, end: 40),
      ]);
      expect([for (final c in box.children) c.y], [0, 46]);
      expect(box.blockSize, 62);
    });

    test('padding keeps the first / last child margins', () {
      final box = tree(
          const Style(
              display: Display.block,
              paddingBlockStart: Length.px(5),
              paddingBlockEnd: Length.px(5)),
          [_para('a', 'x', start: 30, end: 20)]);
      expect(box.children.single.y, 35);
      expect(box.blockSize, 5 + 30 + 16 + 20 + 5);
    });
  });
}
