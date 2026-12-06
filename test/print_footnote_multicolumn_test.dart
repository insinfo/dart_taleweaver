// Footnotes anchored in multi-column sections — port of TS
// `layout/resolve-footnotes.test.ts` "multicol ColumnBreakToken threading
// (3.5a)" / 3.5b / F-1 / T4b and `virtual-layout-tree.multicolumn.test.ts`
// "#499 — footnote anchored in a multi-column section".
//
// Mock shaper: 8px per char, 16px lines. The multi-column fit stacks the
// column boxes by block size, so a 64px column holds four single-line
// paragraphs. A one-line footnote reserves 16 + footnoteSeparatorHeight
// (29px) of the page, spanning the full content width below the columns.
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/print/layout/section_column_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

PrintLayoutConfig _page(double height, {double width = 600}) =>
    PrintLayoutConfig(
        pageSize: PrintPageSize(width, height),
        margins: const PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 10);

InlineItem _anchor(String body) => EmbedItem(
    embedType: footnoteAnchorEmbedType, properties: {'contentBlockId': body});

/// Footnote bodies: body id → its paragraph texts.
List<B> _bodies(Map<String, List<String>> bodies) => [
      for (final e in bodies.entries) ...[
        B(e.key, 'footnote-body'),
        for (var i = 0; i < e.value.length; i++)
          B('${e.key}-p$i', 'paragraph',
              parent: e.key, inline: txt(e.value[i])),
      ],
    ];

/// Paragraphs `<prefix>0..` under `doc`; [anchors] maps a paragraph index
/// to the footnote bodies it anchors.
State _doc(
  int count, {
  String prefix = 'b',
  String? text,
  Map<int, List<String>> anchors = const {},
  Map<String, List<String>> bodies = const {},
}) =>
    buildDoc([
      const B('doc', 'document'),
      for (var i = 0; i < count; i++)
        B('$prefix$i', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              TextItem(text: text ?? '$prefix $i'),
              for (final body in anchors[i] ?? const <String>[]) _anchor(body),
            ])),
    ], embedContents: _bodies(bodies));

VirtualLayoutTree _tree(State s, PrintLayoutConfig cfg,
        {ColumnConfig columns =
            const ColumnConfig(columnCount: 2, columnGap: 48)}) =>
    VirtualLayoutTree(
        state: s, driver: driverFor(cfg), defaultColumns: columns);

MultiColumnBox _columns(PageBox page) =>
    page.children.whereType<MultiColumnBox>().single;

/// Owner ids of the paragraphs (or fragments) in [column].
List<String> _owners(BlockBox column) => [
      for (final c in column.children)
        if (c is BlockBox) c.ownerBlockId?.value ?? c.key,
    ];

int _lineCount(LayoutBox box) => switch (box) {
      LineBox() => 1,
      BlockBox(:final children) =>
        children.fold(0, (n, c) => n + _lineCount(c)),
      _ => 0,
    };

int _slotLines(PageBox page) => [
      for (final c in page.footnoteSlot?.children ?? const <LayoutBox>[])
        _lineCount(c),
    ].fold(0, (a, b) => a + b);

void main() {
  group('resolveFootnotes — multicol threading (3.5a/3.5b/F-1/T4b)', () {
    test(
        'footnote-FREE 2-column pages before the footnote page keep their '
        'blocks (column threading)', () {
      // 12 single-line paras, 2 columns, 64px page ⇒ 8 blocks/page.
      final s = _doc(12, anchors: {
        8: ['fn8']
      }, bodies: {
        'fn8': ['note']
      });
      final tree = _tree(s, _page(64));
      for (var i = 0; i < 8; i++) {
        expect(tree.pageSpanOfBlock(bid('b$i')), (first: 0, last: 0),
            reason: 'b$i');
      }
      for (var i = 8; i < 12; i++) {
        expect(tree.pageSpanOfBlock(bid('b$i'))!.first, greaterThan(0),
            reason: 'b$i');
      }
      expect(tree.footnoteSlotHeightOf(0), 0);
      expect(tree.pageIndexOfFootnoteBlock(bid('fn8')), 1);
      expect(_columns(tree.getPage(0)).columns, hasLength(2));
    });

    test(
        'a footnote-BEARING 2-column page re-fits its columns at the '
        'slot-reduced height (columns kept, slot below at full width)', () {
      final s = _doc(12, anchors: {
        0: ['fn0']
      }, bodies: {
        'fn0': ['note']
      });
      final tree = _tree(s, _page(64));
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fn0')]);
      final slotHeight = tree.footnoteSlotHeightOf(0);
      expect(slotHeight, 16 + footnoteSeparatorHeight);
      final page = tree.getPage(0);
      final mc = _columns(page);
      expect(mc.columns, hasLength(2));
      final reduced = 64 - slotHeight;
      for (final col in mc.columns) {
        expect(col.blockSize, lessThanOrEqualTo(reduced));
      }
      // 35px columns hold two lines each: b0,b1 | b2,b3.
      expect(_owners(mc.columns[0]), ['b0', 'b1']);
      expect(_owners(mc.columns[1]), ['b2', 'b3']);
      final slot = page.footnoteSlot!;
      expect(slot.y, 64 - slotHeight);
      expect(slot.inlineSize, 600);
      expect(mc.y + mc.blockSize, lessThanOrEqualTo(slot.y));
      // Every block is still placed exactly once.
      for (var i = 0; i < 12; i++) {
        expect(tree.pageSpanOfBlock(bid('b$i')), isNotNull, reason: 'b$i');
      }
      expect(tree.pageIndexOfBlock(bid('b4')), 1);
    });

    test(
        'F-1: a footnote page capped at a section boundary does not drop the '
        'next section', () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('s1', 'section', parent: 'doc', attrs: {'columnCount': 2}),
        B('b0', 'paragraph',
            parent: 's1',
            inline:
                InlineContent([const TextItem(text: 'b 0'), _anchor('fn0')])),
        for (var i = 1; i < 4; i++)
          B('b$i', 'paragraph', parent: 's1', inline: txt('b $i')),
        const B('s2', 'section', parent: 'doc', attrs: {'columnCount': 2}),
        for (var i = 4; i < 8; i++)
          B('b$i', 'paragraph', parent: 's2', inline: txt('b $i')),
      ],
          embedContents: _bodies({
            'fn0': ['note']
          }));
      final tree = VirtualLayoutTree(state: s, driver: driverFor(_page(64)));
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fn0')]);
      expect(_columns(tree.getPage(0)).columns, hasLength(2));
      for (var i = 4; i < 8; i++) {
        final span = tree.pageSpanOfBlock(bid('b$i'));
        expect(span, isNotNull, reason: 'b$i');
        expect(span!.first, greaterThan(0), reason: 'b$i');
      }
    });

    test(
        'T4b: a footnote-bearing FINAL multicol page BALANCES its columns '
        'at the slot-reduced height', () {
      final s = _doc(4, anchors: {
        0: ['fn0']
      }, bodies: {
        'fn0': ['note']
      });
      final tree = _tree(s, _page(128));
      expect(tree.pageCount, 1);
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fn0')]);
      final reduced = 128 - tree.footnoteSlotHeightOf(0);
      final mc = _columns(tree.getPage(0));
      // FILL would put all four 16px paragraphs (64px ≤ 99px) in column 0.
      expect(mc.blockSize, lessThan(reduced));
      expect(_owners(mc.columns[0]), ['b0', 'b1']);
      expect(_owners(mc.columns[1]), ['b2', 'b3']);
      // Without balancing the final page FILLs column 0.
      final unbalanced = VirtualLayoutTree(
          state: s,
          driver: driverFor(_page(128)),
          defaultColumns: const ColumnConfig(columnCount: 2, columnGap: 48),
          balanceLastMultiColumnPage: false);
      final fill = _columns(unbalanced.getPage(0));
      expect(_owners(fill.columns[0]), ['b0', 'b1', 'b2', 'b3']);
      expect(fill.columns[1].children, isEmpty);
    });

    test(
        'self-eviction in a column: the anchor block travels forward with '
        'its footnote (atomic-block rule)', () {
      // 8 paragraphs fill page 0's two columns; b7's own slot would evict
      // half of them.
      final s = _doc(12, anchors: {
        7: ['fn']
      }, bodies: {
        'fn': ['note']
      });
      final tree = _tree(s, _page(64));
      expect(tree.footnoteSlotHeightOf(0), 0);
      expect(tree.pageIndexOfBlock(bid('b6')), 0);
      expect(tree.pageSpanOfBlock(bid('b7'))!.first, 1);
      expect(tree.pageIndexOfFootnoteBlock(bid('fn')), 1);
      expect(tree.footnoteContentBlockIdsOf(1), [bid('fn')]);
    });
  });

  group('#499 — footnote anchored in a multi-column section', () {
    // 600px content, 2 columns, 40px gap → 280px tracks (35 chars/line). A
    // 55-char paragraph is one line at 600px but two (32px) at the track.
    const paraText = 'The quick brown fox jumps over the lazy sleeping doggo.';
    const columns = ColumnConfig(columnCount: 2, columnGap: 40);

    test('materializes the multicol footnote page at the TRACK width', () {
      final s = _doc(6, prefix: 'p', text: paraText, anchors: {
        0: ['fn0']
      }, bodies: {
        'fn0': ['note']
      });
      final tree = _tree(s, _page(200), columns: columns);
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fn0')]);
      expect(tree.footnoteSlotHeightOf(0), 16 + footnoteSeparatorHeight);
      final page = tree.getPage(0);
      final mc = _columns(page);
      expect(mc.columns, hasLength(2));
      expect(mc.columns[0].children, isNotEmpty);
      expect(mc.columns[1].children, isNotEmpty);
      expect(mc.columns[0].children.first.blockSize, 32);
      expect(mc.columns[0].inlineSize, 280);
      expect(page.footnoteSlot, isNotNull);
    });

    test('materializes a NON-FINAL multicol footnote page', () {
      final s = _doc(12, prefix: 'q', text: paraText, anchors: {
        0: ['fnA']
      }, bodies: {
        'fnA': ['note']
      });
      final tree = _tree(s, _page(64), columns: columns);
      expect(tree.pageCount, greaterThanOrEqualTo(2));
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fnA')]);
      final page = tree.getPage(0);
      final mc = _columns(page);
      expect(mc.columns[0].children, isNotEmpty);
      expect(mc.columns[1].children, isNotEmpty);
      expect(page.footnoteSlot, isNotNull);
      // No paragraph is lost: each one starts on some page.
      for (var i = 0; i < 12; i++) {
        expect(tree.pageSpanOfBlock(bid('q$i')), isNotNull, reason: 'q$i');
      }
    });
  });

  group('multicol footnote continuations', () {
    test('a split footnote continues into the next (single-column) section',
        () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('s1', 'section', parent: 'doc', attrs: {'columnCount': 2}),
        B('a0', 'paragraph',
            parent: 's1',
            inline: InlineContent([const TextItem(text: 'a'), _anchor('fn')])),
        const B('s2', 'section', parent: 'doc'),
        B('c0', 'paragraph', parent: 's2', inline: txt('c 0')),
      ],
          embedContents: _bodies({
            'fn': [for (var i = 0; i < 6; i++) 'n$i']
          }));
      final tree = VirtualLayoutTree(state: s, driver: driverFor(_page(96)));
      expect(tree.pageCount, 2);
      final p0 = tree.getPage(0);
      expect(_columns(p0).columns, hasLength(2));
      expect(_slotLines(p0), 3);
      expect(tree.footnoteContinuationOf(1), [bid('fn')]);
      expect(_slotLines(tree.getPage(1)), 3);
    });

    test(
        'a trailing multicol section drains its footnote on '
        'continuation-only pages', () {
      final s = _doc(1, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': [for (var i = 0; i < 10; i++) 'n$i']
      });
      final tree = _tree(s, _page(96));
      expect(tree.pageCount, 4);
      final pages = tree.allPages();
      expect(_columns(pages[0]).columns, hasLength(2));
      for (final p in pages.skip(1)) {
        expect(p.children, isEmpty);
      }
      expect([for (final p in pages) _slotLines(p)], [3, 3, 3, 1]);
    });
  });
}
