// Footnote slots produced by the production drivers ([LayoutDriver] and
// [VirtualLayoutTree]) — port of the behaviour locked by TS
// `layout/resolve-footnotes.test.ts` (slot height, neighbour/self eviction,
// split + continuation, tail pages) and `footnotes/numbering.test.ts`
// policies as rendered into the slot markers.
//
// Mock shaper: 8px per char, 16px lines; paragraphs keep an 8px block gap
// (collapsed margins), so a 96px body area holds 4 paragraphs and the 67px
// left beside a one-line footnote slot holds 3. A fresh numbered footnote
// body is laid out at `contentWidth − footnoteBodyIndent` and the slot
// carries one `footnoteSeparatorHeight` gap above its bodies.
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

/// 320×96 pages, no margins: a 96px body area.
const _cfg = PrintLayoutConfig(
    pageSize: PrintPageSize(320, 96),
    margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
    pageGap: 10);

InlineItem _anchor(String body) => EmbedItem(
    embedType: footnoteAnchorEmbedType, properties: {'contentBlockId': body});

/// Paragraphs `p0..p{count-1}`; [anchors] maps a paragraph index to the
/// footnote bodies it anchors; [bodies] maps a body id to its paragraph
/// texts (paragraph ids `<body>-p<i>`).
State _doc(
  int count, {
  Map<int, List<String>> anchors = const {},
  Map<String, List<String>> bodies = const {},
  Map<String, dynamic>? rootAttrs,
  List<String>? texts,
}) =>
    buildDoc([
      const B('doc', 'document'),
      for (var i = 0; i < count; i++)
        B('p$i', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              TextItem(text: texts?[i] ?? 'para $i'),
              for (final body in anchors[i] ?? const <String>[]) _anchor(body),
            ])),
    ], embedContents: [
      for (final e in bodies.entries) ...[
        B(e.key, 'footnote-body'),
        for (var i = 0; i < e.value.length; i++)
          B('${e.key}-p$i', 'paragraph',
              parent: e.key, inline: txt(e.value[i])),
      ],
    ], rootAttrs: rootAttrs);

List<PageBox> _driver(State s) => driverFor(_cfg).layout(s);

/// Owner ids of the top-level body children of [page].
List<String> _bodyOwners(PageBox page) => [
      for (final c in page.children)
        if (c is BlockBox) c.ownerBlockId?.value ?? c.key else c.key,
    ];

List<MarkerBox> _markers(PageBox page) => [
      for (final c in page.footnoteSlot?.children ?? const <LayoutBox>[])
        if (c is MarkerBox) c,
    ];

List<String> _slotBodies(PageBox page) => [
      for (final c in page.footnoteSlot?.children ?? const <LayoutBox>[])
        if (c is BlockBox) c.key,
    ];

/// Number of line boxes under [box].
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
  group('footnote slot geometry (LayoutDriver)', () {
    test('a footnote-free document has no footnote slot', () {
      final pages = _driver(_doc(8));
      expect(pages.every((p) => p.footnoteSlot == null), isTrue);
    });

    test(
        'a single footnote reserves body + separator and evicts the blocks '
        'that no longer fit to the next page', () {
      final pages = _driver(_doc(6, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': ['note']
      }));
      expect(pages, hasLength(2));
      final slot = pages[0].footnoteSlot!;
      expect(slot.key, 'footnote-slot-0');
      expect(slot.blockSize, 16 + footnoteSeparatorHeight);
      // Page-relative: the slot sits on the bottom inset (0 here).
      expect(slot.y, 96 - slot.blockSize);
      expect(slot.x, 0);
      // 96 − 29 = 67px of body: three paragraphs (4 without the slot); p3
      // is evicted to the next page.
      expect(_bodyOwners(pages[0]), ['p0', 'p1', 'p2']);
      expect(_bodyOwners(pages[1]), ['p3', 'p4', 'p5']);
      expect(pages[1].footnoteSlot, isNull);
      // The body starts below the separator gap, indented past the gutter,
      // with its hanging number.
      final body = slot.children.whereType<BlockBox>().single;
      expect(body.key, 'fn');
      expect(body.y, footnoteSeparatorHeight);
      expect(body.x, footnoteBodyIndent);
      final marker = _markers(pages[0]).single;
      expect(marker.text, '1.');
      expect(marker.x + marker.width, footnoteBodyIndent - footnoteMarkerGap);
      expect(marker.y, footnoteSeparatorHeight);
      // The body area never overlaps the slot.
      for (final c in pages[0].children) {
        expect(c.y + c.blockSize, lessThanOrEqualTo(slot.y));
      }
    });

    test('two footnotes on one page stack: height = sum + one separator', () {
      final pages = _driver(_doc(3, anchors: {
        0: ['fa'],
        1: ['fb'],
      }, bodies: {
        'fa': ['a'],
        'fb': ['b'],
      }));
      final slot = pages[0].footnoteSlot!;
      expect(slot.blockSize, 32 + footnoteSeparatorHeight);
      expect(_slotBodies(pages[0]), ['fa', 'fb']);
      expect(_markers(pages[0]).map((m) => m.text), ['1.', '2.']);
    });

    test(
        'self-eviction: an anchor block whose own footnote evicts it travels '
        'forward WITH its footnote (atomic-block rule)', () {
      // p3 is the marginal block: it fits without the slot, its own slot
      // evicts it.
      final pages = _driver(_doc(7, anchors: {
        3: ['fn']
      }, bodies: {
        'fn': ['note']
      }));
      expect(_bodyOwners(pages[0]), ['p0', 'p1', 'p2']);
      expect(pages[0].footnoteSlot, isNull);
      expect(_bodyOwners(pages[1]).first, 'p3');
      expect(_slotBodies(pages[1]), ['fn']);
    });

    test(
        'a body taller than the bounded slot SPLITS at a line boundary; the '
        'remainder continues at the top of the next slot without a number', () {
      final pages = _driver(_doc(6, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': [for (var i = 0; i < 6; i++) 'n$i']
      }));
      // Bounded area: 96 − 16 (min body) − 13 (separator) = 67 → three
      // footnote paragraphs (16 + 8 + 16 + 8 + 16).
      expect(_slotLines(pages[0]), 3);
      expect(_markers(pages[0]).map((m) => m.text), ['1.']);
      expect(_bodyOwners(pages[0]), ['p0']);
      expect(_slotLines(pages[1]), 3);
      expect(_markers(pages[1]), isEmpty);
      expect(_slotBodies(pages[1]), ['fn']);
      // Every footnote line is placed exactly once.
      final total = pages.fold<int>(0, (n, p) => n + _slotLines(p));
      expect(total, 6);
    });

    test(
        'a footnote chain longer than the body drains on continuation-only '
        'pages (no footnote line lost)', () {
      final pages = _driver(_doc(1, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': [for (var i = 0; i < 10; i++) 'n$i']
      }));
      expect(pages, hasLength(4));
      expect(_bodyOwners(pages[0]), ['p0']);
      for (final p in pages.skip(1)) {
        expect(p.children, isEmpty);
      }
      expect([for (final p in pages) _slotLines(p)], [3, 3, 3, 1]);
      expect(pages[3].blockOffset, 3 * (96 + 10));
    });

    test('the slot sits above a footer band (bottom inset)', () {
      const cfg = PrintLayoutConfig(
          pageSize: PrintPageSize(320, 200),
          margins: PrintPageMargins(top: 20, right: 10, bottom: 30, left: 10));
      final pages = driverFor(cfg).layout(_doc(2, anchors: {
        1: ['fn']
      }, bodies: {
        'fn': ['note']
      }));
      final slot = pages.single.footnoteSlot!;
      expect(slot.x, 10);
      expect(slot.y + slot.blockSize, 200 - 30);
      expect(slot.inlineSize, 300);
    });
  });

  group('footnote numbering policy in the slot markers', () {
    State twoPages(Map<String, dynamic>? attrs) => _doc(10,
        anchors: {
          0: ['fa'],
          9: ['fb'],
        },
        bodies: {
          'fa': ['a'],
          'fb': ['b'],
        },
        rootAttrs: attrs);

    List<String> markers(List<PageBox> pages) =>
        [for (final p in pages) ..._markers(p).map((m) => m.text)];

    test('continuous (default) numbers across pages', () {
      final pages = _driver(twoPages(null));
      expect(pages.length, greaterThan(1));
      expect(markers(pages), ['1.', '2.']);
    });

    test('restart-per-page restarts the counter on each anchor page', () {
      final pages =
          _driver(twoPages({'footnoteNumberingReset': 'restart-per-page'}));
      expect(markers(pages), ['1.', '1.']);
    });

    test('symbol format is not dotted', () {
      final pages = _driver(twoPages({'footnoteNumberingFormat': 'symbol'}));
      expect(markers(pages), ['*', '†']);
    });

    test(
        'restart-per-page re-renders the inline call markers with the page '
        'assignment', () {
      final pages =
          _driver(twoPages({'footnoteNumberingReset': 'restart-per-page'}));
      String hostText(String id) {
        final out = StringBuffer();
        void walk(LayoutBox box, bool inHost) {
          final host = inHost ||
              (box is BlockBox && box.ownerBlockId?.value == id) ||
              (box is LineBox && box.ownerBlockId?.value == id);
          if (box is TextRunBox && host) out.write(box.text);
          for (final c in switch (box) {
            BlockBox(:final children) || LineBox(:final children) => children,
            _ => const <LayoutBox>[],
          }) {
            walk(c, host);
          }
        }

        for (final p in pages) {
          for (final c in p.children) {
            walk(c, false);
          }
        }
        return out.toString();
      }

      expect(hostText('p0'), endsWith('1'));
      expect(hostText('p9'), endsWith('1'));
    });
  });

  group('VirtualLayoutTree footnote slots + page plan', () {
    State splitDoc() => _doc(6, anchors: {
          0: ['fn']
        }, bodies: {
          'fn': [for (var i = 0; i < 6; i++) 'n$i']
        });

    test('matches the LayoutDriver pagination (slot heights, bodies, markers)',
        () {
      for (final s in [
        splitDoc(),
        _doc(7, anchors: {
          5: ['fn']
        }, bodies: {
          'fn': ['note']
        }),
        _doc(1, anchors: {
          0: ['fn']
        }, bodies: {
          'fn': [for (var i = 0; i < 10; i++) 'n$i']
        }),
      ]) {
        final driven = _driver(s);
        final tree = VirtualLayoutTree(state: s, driver: driverFor(_cfg));
        final virtual = tree.allPages();
        expect(virtual.length, driven.length);
        for (var i = 0; i < driven.length; i++) {
          expect(virtual[i].footnoteSlot?.blockSize,
              driven[i].footnoteSlot?.blockSize,
              reason: 'page $i');
          expect(virtual[i].footnoteSlot?.y, driven[i].footnoteSlot?.y);
          expect(_slotBodies(virtual[i]), _slotBodies(driven[i]));
          expect(_slotLines(virtual[i]), _slotLines(driven[i]));
          expect(_markers(virtual[i]).map((m) => m.text),
              _markers(driven[i]).map((m) => m.text));
          expect(_bodyOwners(virtual[i]), _bodyOwners(driven[i]));
        }
      }
    });

    test('the plan exposes footnote assignment without materializing pages',
        () {
      final tree =
          VirtualLayoutTree(state: splitDoc(), driver: driverFor(_cfg));
      expect(tree.pageIndexOfFootnoteBlock(bid('fn')), 0);
      expect(tree.pageIndexOfFootnoteBlock(bid('p0')), -1);
      expect(tree.footnoteContentBlockIdsOf(0), [bid('fn')]);
      expect(tree.footnoteContinuationOf(0), isEmpty);
      expect(tree.footnoteContentBlockIdsOf(1), isEmpty);
      expect(tree.footnoteContinuationOf(1), [bid('fn')]);
      expect(tree.footnoteSlotHeightOf(0), 64 + footnoteSeparatorHeight);
      expect(tree.pageSpanOfBlock(bid('p0')), (first: 0, last: 0));
      expect(tree.pageIndexOfBlock(bid('p5')), tree.pageCount - 1);
      expect(tree.pageIndexOfBlock(bid('fn')), -1);
      expect(tree.materializationCount, 0);
      expect(tree.materializedPageCount, 0);
    });

    test('a spanning block reports its whole page span', () {
      final words = [for (var i = 0; i < 60; i++) 'xxxx'].join(' ');
      final tree = VirtualLayoutTree(
          state: _doc(2, texts: [words, 'tail']), driver: driverFor(_cfg));
      final span = tree.pageSpanOfBlock(bid('p0'))!;
      expect(span.first, 0);
      expect(span.last, greaterThan(0));
      expect(tree.pageIndexOfBlock(bid('p0')), span.last);
      expect(tree.materializationCount, 0);
    });

    test('header/footer slots are materialized and mapped by the plan', () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('sec', 'section',
            parent: 'doc',
            attrs: {'headerBlockId': 'hdr', 'footerBlockId': 'ftr'}),
        for (var i = 0; i < 12; i++)
          B('p$i', 'paragraph', parent: 'sec', inline: txt('para $i')),
      ], templateContents: [
        const B('hdr', 'template-body'),
        B('hdr-p', 'paragraph', parent: 'hdr', inline: txt('header')),
        const B('ftr', 'template-body'),
        B('ftr-p', 'paragraph', parent: 'ftr', inline: txt('footer')),
      ]);
      final tree = VirtualLayoutTree(
          state: s,
          driver: driverFor(const PrintLayoutConfig(
              pageSize: PrintPageSize(320, 128),
              margins:
                  PrintPageMargins(top: 16, right: 0, bottom: 16, left: 0))));
      expect(tree.pageCount, greaterThan(1));
      expect(tree.pageIndexOfTemplateBlock(bid('hdr')), 0);
      expect(tree.pageIndexOfTemplateBlock(bid('ftr')), 0);
      expect(tree.pageIndexOfTemplateBlock(bid('p0')), -1);
      final last = tree.getPage(tree.pageCount - 1);
      expect(last.headerSlot, isNotNull);
      expect(last.footerSlot, isNotNull);
      expect(last.footerSlot!.y, 128 - last.effectiveBottomInset);
    });

    test('continuations carry across a section boundary', () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('s1', 'section', parent: 'doc'),
        B('a0', 'paragraph',
            parent: 's1',
            inline: InlineContent([const TextItem(text: 'a'), _anchor('fn')])),
        const B('s2', 'section', parent: 'doc'),
        B('b0', 'paragraph', parent: 's2', inline: txt('b 0')),
      ], embedContents: [
        const B('fn', 'footnote-body'),
        for (var i = 0; i < 6; i++)
          B('fn-p$i', 'paragraph', parent: 'fn', inline: txt('n$i')),
      ]);
      final tree = VirtualLayoutTree(state: s, driver: driverFor(_cfg));
      expect(tree.pageCount, 2);
      expect(tree.footnoteContinuationOf(1), [bid('fn')]);
      final p1 = tree.getPage(1);
      expect(_bodyOwners(p1), ['b0']);
      expect(_slotLines(p1), 3);
      expect(_markers(p1), isEmpty);
    });

    test('editing a footnote body re-materializes its slot page', () {
      final s = _doc(3, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': ['note']
      });
      final tree = VirtualLayoutTree(state: s, driver: driverFor(_cfg));
      expect(tree.getPage(0).footnoteSlot!.blockSize,
          16 + footnoteSeparatorHeight);
      // 'note ' × 10 wraps over two lines at the 290px gutter width.
      final next = _doc(3, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': ['note ' * 10]
      });
      tree.updateState(next, dirtyIds: {bid('fn-p0')});
      expect(tree.getPage(0).footnoteSlot!.blockSize,
          32 + footnoteSeparatorHeight);
    });
  });

  group('footnote continuation at full width (TS fullWidthCtx)', () {
    /// The slot's body boxes (no markers) of [page].
    List<BlockBox> slotBoxes(PageBox page) => [
          for (final c in page.footnoteSlot?.children ?? const <LayoutBox>[])
            if (c is BlockBox) c,
        ];

    /// Words of every text run under [box], in order.
    List<String> words(LayoutBox box) => switch (box) {
          TextRunBox(:final text) =>
            text.split(' ').where((w) => w.isNotEmpty).toList(),
          BlockBox(:final children) || LineBox(:final children) => [
              for (final c in children) ...words(c)
            ],
          _ => const <String>[],
        };

    test(
        'a continuation repeats no number, so it is laid out at the full slot '
        'width (no 30px gutter)', () {
      final pages = _driver(_doc(6, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': [for (var i = 0; i < 6; i++) 'n$i']
      }));
      final head = slotBoxes(pages[0]).single;
      expect(head.x, footnoteBodyIndent);
      expect(head.inlineSize, 320 - footnoteBodyIndent);
      final tail = slotBoxes(pages[1]).single;
      expect(tail.x, 0);
      expect(tail.inlineSize, 320);
      for (final para in tail.children.whereType<BlockBox>()) {
        expect(para.inlineSize, 320);
      }
      expect(_markers(pages[1]), isEmpty);
    });

    test(
        'a body split MID-paragraph keeps every word exactly once; the '
        'following paragraphs re-wrap at the full width', () {
      // 290px gutter width → 36 chars/line; 320px → 40 chars/line.
      final long = List.generate(40, (i) => 'w${i.toString().padLeft(2, '0')}');
      final tailText = List.generate(9, (i) => 't$i').join(' ');
      final s = _doc(1, anchors: {
        0: ['fn']
      }, bodies: {
        'fn': [long.join(' '), '$tailText $tailText'],
      });
      for (final pages in [
        _driver(s),
        VirtualLayoutTree(state: s, driver: driverFor(_cfg)).allPages(),
      ]) {
        expect(pages.length, greaterThan(1));
        final all = [
          for (final p in pages)
            for (final b in slotBoxes(p)) ...words(b),
        ];
        expect(all, [...long, ...'$tailText $tailText'.split(' ')]);
        for (final p in pages.skip(1)) {
          for (final b in slotBoxes(p)) {
            expect(b.x, 0);
            expect(b.inlineSize, 320);
          }
        }
        // The second paragraph lives wholly in a continuation and is wrapped
        // at 320px: 18 × 2-char words ("tN ") → 53 chars over two lines
        // (40 + 13) instead of the gutter width's 36 + 17.
        final second = [
          for (final p in pages.skip(1))
            for (final b in slotBoxes(p))
              for (final para in b.children.whereType<BlockBox>())
                if (para.ownerBlockId?.value == 'fn-p1') para,
        ].single;
        expect(second.inlineSize, 320);
        final firstLine = second.children.whereType<LineBox>().first;
        expect(words(firstLine).join(' ').length, greaterThan(36));
      }
    });
  });
}
