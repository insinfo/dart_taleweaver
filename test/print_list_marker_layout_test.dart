// List-item marker generation and the leaf block box model of the print
// layout — port of the TS `bfc.ts` "Marker generation" step (render-baked
// `computedStyle.markerText` → a generated marker box hanging in the item's
// padding gutter, auto-widened when the marker is wider, emitted only on the
// fragment where the item starts) and the BFC child placement (inline
// margins / borders / padding of a leaf block).
//
// Mock shaper: 8px per character, 16px lines.
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'support/print_layout_dump.dart';

final _shaper = createMockShaper(8, 16);

const _page = PrintLayoutConfig(
  pageSize: PrintPageSize(360, 800),
  margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
  pageGap: 24,
);

LayoutConfig _config([PrintLayoutConfig page = _page]) => LayoutConfig(
    pageConfig: page,
    shaper: _shaper,
    registry: createDefaultComponentRegistry());

LeafBlockNode _li(String text, int level, [String list = 'L1']) =>
    LeafBlockNode(
        type: 'list-item',
        attrs: {'listId': list, 'listLevel': level},
        inlineContent: InlineContent([TextItem(text: text)]));

LeafBlockNode _p(String text, [Map<String, Object?> attrs = const {}]) =>
    LeafBlockNode(
        type: 'paragraph',
        attrs: attrs,
        inlineContent: InlineContent([TextItem(text: text)]));

const _decimal = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
  ListLevelConfig(style: 'decimal', start: 1, restart: 'always'),
]);
const _bullets = ListDef(levels: [
  ListLevelConfig(style: 'disc', start: 1, restart: 'never'),
]);

State _doc(List<BlockNode> children) => buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: children),
      const {'L1': _decimal, 'B': _bullets},
      createTestAllocator('lm'),
    );

/// Every body block of [pages] by owner id (first fragment first).
List<BlockBox> _blocks(List<PageBox> pages) =>
    [for (final p in pages) ...p.children.whereType<BlockBox>()];

MarkerBox? _marker(BlockBox block) {
  if (block.children.isEmpty) return null;
  final line = block.children.first;
  if (line is! LineBox) return null;
  return line.children.whereType<MarkerBox>().firstOrNull;
}

/// Absolute (page-content) x of [marker] inside [block]'s first line.
double _markerX(BlockBox block, MarkerBox marker) =>
    block.x + block.children.first.x + marker.x;

ComputedStyle _style(Style s) => composeComputed(s, initialComputedStyle);

ElementBox _node(String key, String text, ComputedStyle style) =>
    ElementBox(key: key, style: const Style(), computedStyle: style, children: [
      TextBox(
          key: '$key-t',
          style: const Style(),
          text: text,
          computedStyle: style),
    ]);

void main() {
  group('list markers (LayoutDriver)', () {
    test(
        'an ordered item indents its lines by its padding and hangs "1." in '
        'the gutter', () {
      final pages = createLayoutDriver(_config())
          .layout(_doc([_p('Para'), _li('Item one', 0), _li('Item two', 0)]));
      final blocks = _blocks(pages);
      final para = blocks[0];
      final item = blocks[1];
      expect(_marker(para), isNull);
      // list-item padding: 30px + level × 30px.
      expect(item.children.first.x, 30);
      final m = _marker(item)!;
      expect(m.text, '1.');
      expect(m.width, 16);
      // contentEdge − markerWidth − gap.
      expect(_markerX(item, m), 30 - 16 - listMarkerGap);
      expect(m.height, item.children.first.height);
      expect(m.key, '${item.key}:marker');
      expect(m.ownerBlockId, item.ownerBlockId);
      expect(_marker(blocks[2])!.text, '2.');
    });

    test('nested levels indent further and restart their counter', () {
      final pages = createLayoutDriver(_config()).layout(_doc([
        _li('a', 0),
        _li('b', 1),
        _li('c', 1),
        _li('d', 0),
      ]));
      final blocks = _blocks(pages);
      expect(
          [for (final b in blocks) _marker(b)!.text], ['1.', '1.', '2.', '2.']);
      expect(blocks[1].children.first.x, 60);
      expect(_markerX(blocks[1], _marker(blocks[1])!), 60 - 16 - 4);
    });

    test('a bullet list hangs its glyph without a trailing dot', () {
      final pages = createLayoutDriver(_config())
          .layout(_doc([_li('x', 0, 'B'), _li('y', 0, 'B')]));
      final markers = [for (final b in _blocks(pages)) _marker(b)!.text];
      expect(markers, hasLength(2));
      expect(markers.first, markers.last);
      expect(markers.first.endsWith('.'), isFalse);
    });

    test('only the first line of a wrapped item carries the marker', () {
      final pages =
          createLayoutDriver(_config()).layout(_doc([_li('word ' * 30, 0)]));
      final item = _blocks(pages).single;
      expect(item.children.length, greaterThan(1));
      final markerLines = item.children
          .whereType<LineBox>()
          .where((l) => l.children.whereType<MarkerBox>().isNotEmpty);
      expect(markerLines, hasLength(1));
      expect(identical(markerLines.single, item.children.first), isTrue);
      // Every line wraps inside the content box.
      for (final l in item.children) {
        expect(l.x, 30);
        expect(l.x + l.width, lessThanOrEqualTo(360));
      }
    });

    test(
        'a list item split across pages shows its marker only on the page '
        'where it starts', () {
      const small = PrintLayoutConfig(
        pageSize: PrintPageSize(360, 64),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 8,
      );
      final pages = createLayoutDriver(_config(small))
          .layout(_doc([_li('word ' * 40, 0)]));
      expect(pages.length, greaterThan(1));
      final fragments = _blocks(pages);
      expect(_marker(fragments.first), isNotNull);
      for (final f in fragments.skip(1)) {
        expect(_marker(f), isNull);
      }
    });

    test('VirtualLayoutTree pages carry the same markers', () {
      final state = _doc([_p('Para'), _li('Item one', 0), _li('Item two', 1)]);
      final driverPages = createLayoutDriver(_config()).layout(state);
      final tree = VirtualLayoutTree(
          state: state, driver: createLayoutDriver(_config()));
      expect(dumpPages(tree.allPages()).contains('marker "1."'), isTrue);
      expect([for (final c in tree.getPage(0).children) dumpBox(c)],
          [for (final c in driverPages.first.children) dumpBox(c)]);
    });

    test('a list item inside a table cell gets its marker too', () {
      final pages = createLayoutDriver(_config()).layout(_doc([
        ContainerBlockNode(type: 'table', children: [
          ContainerBlockNode(type: 'table-row', children: [
            ContainerBlockNode(type: 'table-cell', children: [_li('cell', 0)]),
          ]),
        ]),
      ]));
      expect(dumpPages(pages), contains('marker "1."'));
    });
  });

  group('layoutLeafBlock (leaf box model + marker)', () {
    test('a paragraph without box-model properties is unchanged', () {
      final style = _style(const Style());
      final node = _node('p', 'hello', style);
      final plain = layoutBlockInline(
          node: node,
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      final leaf = layoutLeafBlock(
          node: node,
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      expect(dumpBox(leaf), dumpBox(plain));
    });

    test('inline margins, borders and padding inset the lines', () {
      final style = _style(Style(
        marginInlineStart: LengthOrAuto.length(Length.px(20)),
        marginInlineEnd: LengthOrAuto.length(Length.px(10)),
        paddingInlineStart: Length.px(5),
        paddingBlockStart: Length.px(3),
        paddingBlockEnd: Length.px(2),
        borderInlineStartStyle: BorderStyle.solid,
        borderInlineStartWidth: 1,
      ));
      final box = layoutLeafBlock(
          node: _node('p', 'hello', style),
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      expect(box.x, 20);
      expect(box.width, 170);
      expect(box.children.first.x, 6);
      expect(box.children.first.y, 3);
      expect(box.height, 3 + 16 + 2);
    });

    test('auto-widens the gutter when the marker + gap exceeds the padding',
        () {
      final style = _style(const Style(markerText: '10.'));
      final box = layoutLeafBlock(
          node: _node('p', 'item', style),
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      // "10." = 24px + 4px gap; padding was 0.
      expect(box.children.first.x, 28);
      final m = _marker(box)!;
      expect(box.children.first.x + m.x, 0);
      expect(box.usedStyle['paddingInlineStart'], 28);
    });

    test('an inside marker sits at the content edge (no widening)', () {
      final style = _style(const Style(
          markerText: '1.',
          listStylePosition: ListStylePosition.inside,
          paddingInlineStart: Length.px(30)));
      final box = layoutLeafBlock(
          node: _node('p', 'item', style),
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      final m = _marker(box)!;
      expect(box.children.first.x + m.x, 30);
    });

    test('rtl: the padding gutter and the marker are on the right', () {
      final style = _style(const Style(
          markerText: '1.',
          direction: Direction.rtl,
          paddingInlineStart: Length.px(30)));
      final box = layoutLeafBlock(
          node: _node('p', 'abc', style),
          key: 'p',
          ownerBlockId: const BlockId('p'),
          shaper: _shaper,
          style: style,
          inlineSize: 200);
      final line = box.children.first;
      // Content box [0, 170): the RTL line ends at the content's right edge.
      expect(line.x + line.width, closeTo(170, 1e-9));
      final m = _marker(box)!;
      expect(line.x + m.x, 170 + listMarkerGap);
    });
  });

  group('paragraph indentation (marginInlineStart attr)', () {
    test('an indented paragraph is offset by its inline-start margin', () {
      final pages = createLayoutDriver(_config()).layout(_doc([
        _p('plain'),
        _p('indented', const {'marginInlineStart': 48}),
      ]));
      final blocks = _blocks(pages);
      expect(blocks[0].x, 0);
      expect(blocks[1].x, 48);
      expect(blocks[1].width, 360 - 48);
    });
  });
}
