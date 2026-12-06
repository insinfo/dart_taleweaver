// Parity port of the TS cursor-position suites
// (`packages/print/src/cursor/{cursor-position,cursor-textalign,
// trailing-space-clamp,soft-hyphen-caret,tab-stops-caret,overflow-wrap-caret,
// vertical-cursor-position,cursor-position-virtual,cursor-position-multicolumn,
// cursor-table-cell,cursor-footnote-page,header-slot-cursor,
// footer-caret-page-hint}.test.ts`).
//
// Layouts come from the real Dart pipeline (LayoutDriver, mock shaper 8x16);
// see `print_cursor_parity_helpers.dart`.
import 'dart:math' as math;

import 'package:taleweaver/src/core/footnotes/collect_anchors.dart';
import 'package:taleweaver/src/core/print/cursor/cursor_dev_mode.dart';
import 'package:taleweaver/src/core/print/cursor/line_navigation.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/ops/create_table.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart'
    show footnoteAnchorEmbedType;
import 'package:taleweaver/src/core/styles/column_config.dart';
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_bidi.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/position_from_pixel.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

Position pos(String id, int offset) =>
    Position(blockId: bid(id), offset: offset);

PixelPosition? px(State s, Object layout, String id, int offset,
        {int? hint, String? affinity}) =>
    resolvePixelPosition(s, pos(id, offset), layout,
        shaper: mockShaper, caretPageHint: hint, caretAffinity: affinity);

void main() {
  group('cursor-position.test.ts: resolvePixelPosition (new)', () {
    test('returns origin for offset 0 of a single paragraph', () {
      final s = singleParagraph('hello');
      final r = px(s, layoutPages(s), 'p', 0)!;
      expect(r.x, 0);
      expect(r.y, 0);
      expect(r.pageIndex, 0);
    });

    test('returns correct x for mid-text of a single paragraph', () {
      final s = singleParagraph('hello');
      final r = px(s, layoutPages(s), 'p', 3)!;
      expect(r.x, 24);
      expect(r.y, 0);
      expect(r.height, 16);
    });

    test(
        "places cursor past trailing space (user-reported: cursor 'stuck' after space)",
        () {
      final s = singleParagraph('abc ');
      expect(px(s, layoutPages(s), 'p', 4)!.x, 32);
    });

    test(
        'places cursor past N trailing spaces (regression for multi-space tokenization)',
        () {
      final s = singleParagraph('abc  ');
      expect(px(s, layoutPages(s), 'p', 5)!.x, 40);
    });

    test(
        '#308: caret at offsets inside LEADING whitespace under normal lands at x=0',
        () {
      final s = singleParagraph('   hello', whiteSpace: 'normal');
      final l = layoutPages(s);
      for (final off in [0, 1, 2]) {
        expect(px(s, l, 'p', off)!.x, 0);
      }
      expect(px(s, l, 'p', 3)!.x, 0);
      expect(px(s, l, 'p', 4)!.x, 8);
      expect(px(s, l, 'p', 8)!.x, 40);
    });

    test(
        '#308: caret at every offset of an all-whitespace paragraph under normal lands at x=0',
        () {
      final s = singleParagraph('   ', whiteSpace: 'normal');
      final l = layoutPages(s);
      for (final off in [0, 1, 2, 3]) {
        expect(px(s, l, 'p', off)!.x, 0);
      }
    });

    test(
        "offset inside a collapsed inter-word whitespace tail clamps to the run's right edge",
        () {
      final s =
          singleParagraph('dsajidosja idoajs  dsajiodj', whiteSpace: 'normal');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 18)!.x, 144);
      expect(px(s, l, 'p', 19)!.x, 144);
      expect(px(s, l, 'p', 27)!.x, 208);
    });

    String twoHundred() => List.filled(20, 'abcdefghi ').join();

    test("wraps to line 2 when offset falls past line 1's break", () {
      final s = singleParagraph(twoHundred());
      final r = px(s, layoutPages(s), 'p', 100)!;
      expect(r.y, 16);
      expect(r.x, lessThanOrEqualTo(8));
    });

    test(
        "honors caretAffinity 'before' at a soft-wrap boundary — stays at line 1's end (#474 B2)",
        () {
      final s = singleParagraph(twoHundred());
      final l = layoutPages(s);
      final after = px(s, l, 'p', 100, affinity: 'after')!;
      expect(after.y, 16);
      expect(after.x, lessThanOrEqualTo(8));
      final before = px(s, l, 'p', 100, affinity: 'before')!;
      expect(before.y, 0);
      expect(before.x, greaterThan(8));
    });

    test('returns y past first paragraph for offset 0 of a second paragraph',
        () {
      final s = paragraphs(['hello', 'world'], ids: ['p1', 'p2']);
      final r = px(s, layoutPages(s), 'p2', 0)!;
      expect(r.x, 0);
      expect(r.y, greaterThan(0));
    });

    test(
        'returns pageIndex === 1 for a position in the 4th paragraph with pagination',
        () {
      final s = paragraphs(['line1', 'line2', 'line3', 'line4', 'line5'],
          ids: ['p1', 'p2', 'p3', 'p4', 'p5']);
      final l = layoutPages(s,
          config: pageConfigWith(
              width: 800, height: 60, top: 10, bottom: 10, left: 0, right: 0));
      expect(px(s, l, 'p4', 0)!.pageIndex, greaterThanOrEqualTo(1));
    });

    test('returns null for an unknown blockId', () {
      final s = singleParagraph('hello');
      expect(px(s, layoutPages(s), 'missing', 0), isNull);
    });

    test('returns baseline coords for offset 0 of an empty block', () {
      final s = singleParagraph('');
      final r = px(s, layoutPages(s), 'p', 0)!;
      expect(r.x, 0);
      expect(r.y, 0);
      expect(r.pageIndex, 0);
    });

    test('returns coords at the embed boundary for a position on an embed item',
        () {
      final s = buildDoc([
        const B('doc', 'document'),
        const B('p', 'paragraph',
            parent: 'doc',
            inline: InlineContent([
              TextItem(text: 'ab'),
              EmbedItem(
                  embedType: 'fn-anchor', properties: {'contentBlockId': 'fn'}),
              TextItem(text: 'cd'),
            ])),
      ], embedContents: [
        B('fn', 'paragraph', inline: txt('body')),
      ]);
      final l = layoutPages(s);
      final e = px(s, l, 'p', 2)!;
      expect(e.x, 16);
      expect(e.y, 0);
      final cd = px(s, l, 'p', 3)!;
      expect(cd.x, 16);
      expect(cd.y, 0);
      final mid = px(s, l, 'p', 4)!;
      expect(mid.x, 24);
      expect(mid.y, 0);
    });

    State transformed(String text, String transform) => buildDoc([
          const B('doc', 'document'),
          B('p', 'paragraph',
              parent: 'doc',
              inline: InlineContent([
                TextItem(text: text, attrs: {'textTransform': transform}),
              ])),
        ]);

    test(
        'remaps within-leaf STATE offset to display index for a length-changing transform (ß→SS)',
        () {
      final s = transformed('aß', 'uppercase');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 0)!.x, 0);
      expect(px(s, l, 'p', 1)!.x, 8);
      expect(px(s, l, 'p', 2)!.x, 24);
    });

    test(
        'leaves the caret unchanged for a 1:1 transform (uppercase, no length change)',
        () {
      final s = transformed('ab', 'uppercase');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 1)!.x, 8);
      expect(px(s, l, 'p', 2)!.x, 16);
    });

    test(
        'leaves the caret unchanged for an untransformed leaf (text-transform: none)',
        () {
      final s = transformed('aß', 'none');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 1)!.x, 8);
      expect(px(s, l, 'p', 2)!.x, 16);
    });

    test(
        'uniform RTL run: caret X decreases monotonically (offset 0 → right edge, end → left edge)',
        () {
      final s = singleParagraph('אבג');
      final l = layoutPages(s);
      final xs = [
        for (final o in [0, 1, 2, 3]) px(s, l, 'p', o)!.x
      ];
      expect(xs, [24, 16, 8, 0]);
    });

    test(
        'mixed LTR+RTL (no space): caret X tracks the bidi visual layout; the run-boundary offset is a DUAL caret',
        () {
      final s = singleParagraph('abcאבג');
      final l = layoutPages(s);
      double x(int o, [String? a]) => px(s, l, 'p', o, affinity: a)!.x;
      expect(x(0), 0);
      expect(x(1), 8);
      expect(x(2), 16);
      expect(x(4), 40);
      expect(x(5), 32);
      expect(x(6), 24);
      expect(x(3, 'after'), 48);
      expect(x(3, 'before'), 24);
      expect(x(3), 48);
    });

    test(
        'mixed LTR+space+RTL: caret X tracks the bidi visual layout; the space↔Hebrew offset is a DUAL caret',
        () {
      final s = singleParagraph('abc אבג');
      final l = layoutPages(s);
      double x(int o, [String? a]) => px(s, l, 'p', o, affinity: a)!.x;
      expect(x(0), 0);
      expect(x(3), 24);
      expect(x(5), 48);
      expect(x(6), 40);
      expect(x(7), 32);
      expect(x(4, 'after'), 56);
      expect(x(4, 'before'), 32);
    });

    test(
        'RTL run followed by a clamped trailing space (#338): caret pins to the correct physical edges',
        () {
      final s = singleParagraph('אבג ');
      final l = layoutPages(s);
      double x(int o, [String? a]) => px(s, l, 'p', o, affinity: a)!.x;
      expect(x(0), 24);
      expect(x(1), 16);
      expect(x(2), 8);
      expect(x(3, 'before'), 0);
      expect(x(3, 'after'), 24);
      expect(x(4), 32);
    });
  });

  // ───────────────────────── cursor-textalign.test.ts ─────────────────────
  const charW = 8.0;
  State aligned(String text, String align) =>
      singleParagraph(text, whiteSpace: 'normal', attrs: {'textAlign': align});
  double alignedLineStart(List<PageBox> layout) {
    final lines = getPagesLineIndex(layout).linesOf(bid('p'));
    expect(lines.length, 1);
    final first = lines.first.line.children.whereType<TextRunBox>().firstOrNull;
    return lines.first.absoluteX + (first?.x ?? 0);
  }

  group(
      "cursor-textalign.test.ts: textAlign caret/selection/hit-test geometry (no double-count of the line's alignment offset)",
      () {
    const text = 'centerme';
    const contentW = text.length * charW;
    const expectedLineStart = (800 - contentW) / 2;

    test('precondition: the centered line really has a nonzero physical x', () {
      final l = layoutPages(aligned(text, 'center'));
      expect(alignedLineStart(l), expectedLineStart);
      expect(alignedLineStart(l), greaterThan(0));
    });

    test(
        'caret at offset 0 of a centered line lands at the centered line start (not +offset)',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 0)!.x, alignedLineStart(l));
    });

    test(
        'caret at an interior offset of a centered line === lineStart + measureWidth(prefix)',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      expect(px(s, l, 'p', 3)!.x, alignedLineStart(l) + 3 * charW);
    });

    test('caret at end offset of a centered line === lineStart + content width',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      expect(px(s, l, 'p', text.length)!.x, alignedLineStart(l) + contentW);
    });

    test(
        'selection covering the whole centered line: left edge === centered line start (not over-shifted)',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      final rects = selRects(l, 'p', 0, text.length);
      expect(rects.length, 1);
      expect(rects[0].x, alignedLineStart(l));
      expect(rects[0].width, contentW);
    });

    test(
        'selection of an interior slice of a centered line: left edge === lineStart + prefix',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      final rects = selRects(l, 'p', 3, 6);
      expect(rects.length, 1);
      expect(rects[0].x, alignedLineStart(l) + 3 * charW);
      expect(rects[0].width, 3 * charW);
    });

    test(
        "hit-test at a centered glyph's x round-trips to the correct offset (caret x matches)",
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      final start = alignedLineStart(l);
      final line = getPagesLineIndex(l).linesOf(bid('p')).first;
      final y = line.absoluteY + line.line.blockSize / 2;
      final hit = resolvePositionFromPixel(s, l, start + 3 * charW + 2, y,
          shaper: mockShaper)!;
      expect(hit.position.blockId, bid('p'));
      expect(hit.position.offset, 3);
      expect(px(s, l, 'p', hit.position.offset)!.x, start + 3 * charW);
    });

    test(
        'hit-test in the empty band LEFT of a centered line clamps to offset 0 at the line start',
        () {
      final s = aligned(text, 'center');
      final l = layoutPages(s);
      final line = getPagesLineIndex(l).linesOf(bid('p')).first;
      final y = line.absoluteY + line.line.blockSize / 2;
      final hit = resolvePositionFromPixel(s, l, 10, y, shaper: mockShaper)!;
      expect(hit.position.blockId, bid('p'));
      expect(hit.position.offset, 0);
      expect(px(s, l, 'p', 0)!.x, alignedLineStart(l));
    });

    test(
        'no-regression: start-aligned line is byte-identical (caret/selection from x=0)',
        () {
      final s = aligned(text, 'start');
      final l = layoutPages(s);
      expect(alignedLineStart(l), 0);
      expect(px(s, l, 'p', 3)!.x, 3 * charW);
      final rects = selRects(l, 'p', 0, text.length);
      expect(rects[0].x, 0);
      expect(rects[0].width, contentW);
    });
  });

  group(
      'cursor-textalign.test.ts: textAlign justify: partial selection has no inter-word gaps (#justify-selection-gap)',
      () {
    test(
        "selecting a justified line's content yields ONE contiguous rect (no gaps at stretched spaces)",
        () {
      final s = aligned('aa bb cc dd', 'justify');
      final l = layoutPages(s, inlineSize: 70);
      final lines = getPagesLineIndex(l).linesOf(bid('p'));
      expect(lines.length, greaterThanOrEqualTo(2));
      final line1 = lines.first;
      final rects =
          selRects(l, 'p', line1.inlineOffsetStart, line1.inlineOffsetEnd);
      expect(rects.length, 1);
      expect(rects[0].x, 0);
      expect(rects[0].width, 70);
    });
  });

  // ─────────────────────── trailing-space-clamp.test.ts ────────────────────
  const eps = 1e-6;
  double contentEdgeOf(List<PageBox> l) {
    final line0 = getPagesLineIndex(l).linesOf(bid('p')).first;
    return line0.absoluteX + line0.line.inlineSize;
  }

  group(
      'trailing-space-clamp.test.ts: #338 P2 — trailing-space CLAMP: caret on-page through the hung run',
      () {
    const n = 40;
    test(
        'LOAD-BEARING: caret for EVERY offset in the hung trailing run stays at or before the content edge',
        () {
      final s = singleParagraph('word${' ' * n}');
      final l = layoutPages(s, inlineSize: 80);
      expect(getPagesLineIndex(l).linesOf(bid('p')), hasLength(1));
      final edge = contentEdgeOf(l);
      for (var off = 4; off <= 4 + n; off++) {
        expect(px(s, l, 'p', off)!.x, lessThanOrEqualTo(edge + eps));
      }
    });

    test(
        'the END offset (after all N spaces) resolves exactly to the content edge',
        () {
      final s = singleParagraph('word${' ' * n}');
      final l = layoutPages(s, inlineSize: 80);
      expect(px(s, l, 'p', 4 + n)!.x, closeTo(contentEdgeOf(l), 1e-6));
    });

    test('NO-REGRESSION: a normal word caret (no clamp needed) is unchanged',
        () {
      final s = singleParagraph('hello');
      expect(px(s, layoutPages(s), 'p', 3)!.x, 24);
    });
  });

  group(
      'trailing-space-clamp.test.ts: #338 P2 — trailing-space CLAMP: hit-test past the edge',
      () {
    test(
        'a click past the content edge (in the hung region) resolves to the end-of-trailing-run offset, on the correct line',
        () {
      const n = 20;
      final s = singleParagraph('word${' ' * n}');
      final l = layoutPages(s, inlineSize: 80);
      final lines = getPagesLineIndex(l).linesOf(bid('p'));
      expect(lines, hasLength(1));
      final hit = resolvePositionFromPixel(
          s, l, contentEdgeOf(l) + 500, lines.first.absoluteY + 1,
          shaper: mockShaper)!;
      expect(hit.position.blockId, bid('p'));
      expect(hit.position.offset, 4 + n);
    });
  });

  group(
      'trailing-space-clamp.test.ts: #338 P2 — trailing-space CLAMP: selection over a hung run',
      () {
    test(
        'a selection covering the trailing spaces does NOT produce a rect past the content edge',
        () {
      const n = 20;
      final s = singleParagraph('word${' ' * n}');
      final l = layoutPages(s, inlineSize: 80);
      final edge = contentEdgeOf(l);
      final rects = selRects(l, 'p', 4, 4 + n);
      expect(rects, isNotEmpty);
      for (final r in rects) {
        expect(r.x + r.width, lessThanOrEqualTo(edge + eps));
      }
    });
  });

  group(
      'trailing-space-clamp.test.ts: #338 P2 — trailing-space CLAMP: centered line composition (case 7)',
      () {
    test(
        'a centered line with trailing spaces keeps the caret within the line; no crash',
        () {
      final s =
          singleParagraph('hi${' ' * 20}', attrs: {'textAlign': 'center'});
      final l = layoutPages(s, inlineSize: 80);
      final lines = getPagesLineIndex(l).linesOf(bid('p'));
      expect(lines, hasLength(1));
      final left = lines.first.absoluteX;
      final right = left + lines.first.line.inlineSize;
      final r = px(s, l, 'p', 22)!;
      expect(r.x, greaterThanOrEqualTo(left - eps));
      expect(r.x, lessThanOrEqualTo(right + eps));
    });
  });

  group(
      'trailing-space-clamp.test.ts: #340 — caret on-page for trailing spaces INSIDE an inline element',
      () {
    // TS hand-lays `<p>aaaa<em>bbbb    </em></p>` through the BFC; here the
    // same content runs through the real pipeline as two differently styled
    // text items (the `em` → a bold run), container 72px.
    const lead = 'aaaa';
    const em = 'bbbb    ';
    const total = lead.length + em.length;
    State doc() => buildDoc([
          const B('doc', 'document'),
          const B('p', 'paragraph',
              parent: 'doc',
              attrs: {'whiteSpace': 'break-spaces'},
              inline: InlineContent([
                TextItem(text: lead),
                TextItem(text: em, attrs: {'bold': true}),
              ])),
        ]);

    test(
        'LOAD-BEARING: caret for offsets inside the inline-wrapped trailing run stays ≤ the content edge (RED before #340)',
        () {
      final s = doc();
      final l = layoutPages(s, inlineSize: 72);
      expect(getPagesLineIndex(l).linesOf(bid('p')), hasLength(1));
      final edge = contentEdgeOf(l);
      for (var off = lead.length + 4; off <= total; off++) {
        expect(px(s, l, 'p', off)!.x, lessThanOrEqualTo(edge + eps));
      }
    });

    test(
        'the END offset (after all inline trailing spaces) resolves to the content edge',
        () {
      final s = doc();
      final l = layoutPages(s, inlineSize: 72);
      expect(px(s, l, 'p', total)!.x, closeTo(contentEdgeOf(l), 1e-6));
    });
  });

  // ───────────────────────── soft-hyphen-caret.test.ts ─────────────────────
  group('soft-hyphen-caret.test.ts: soft-hyphen caret/offset (HYPH.S4)', () {
    State word() => singleParagraph('hy­phen');

    test(
        'maps every offset to x on a single line — the soft hyphen is zero-width so offsets 2 and 3 share an x',
        () {
      final s = word();
      final l = layoutPages(s);
      expect([for (var o = 0; o <= 7; o++) px(s, l, 'p', o)!.x],
          [0, 8, 16, 16, 24, 32, 40, 48]);
    });

    test(
        'selection rects measure the word with the soft hyphen contributing zero width',
        () {
      final s = word();
      final l = layoutPages(s);
      final whole = selRects(l, 'p', 0, 7);
      expect(whole.length, 1);
      expect(whole[0].x, 0);
      expect(whole[0].width, 48);
      final straddle = selRects(l, 'p', 2, 4);
      expect(straddle.length, 1);
      expect(straddle[0].x, 16);
      expect(straddle[0].width, 8);
    });

    test('click-to-offset maps unambiguous x positions across the word', () {
      final s = word();
      final l = layoutPages(s);
      int at(double x) =>
          resolvePositionFromPixel(s, l, x, 4, shaper: mockShaper)!
              .position
              .offset;
      expect(at(0), 0);
      expect(at(8), 1);
      expect(at(24), 4);
      expect(at(48), 7);
    });

    test(
        'across a soft-hyphen wrap: prefix offsets land on line 1, suffix offsets on line 2 — all resolve',
        () {
      final s = word();
      final l = layoutPages(s, inlineSize: 40);
      final p1 = px(s, l, 'p', 1)!;
      expect(p1.y, 0);
      expect(p1.x, 8);
      final p5 = px(s, l, 'p', 5)!;
      expect(p5.y, 16);
      expect(p5.x, 16);
      for (var off = 0; off <= 7; off++) {
        final r = px(s, l, 'p', off)!;
        expect(r.x.isFinite && r.y.isFinite, isTrue);
      }
    });
  });

  // ────────────────────────── tab-stops-caret.test.ts ──────────────────────
  group(
      'tab-stops-caret.test.ts: tab-stops S4 — caret/click/selection over a tab (inline-block leaf path)',
      () {
    State tabDoc() => buildDoc([
          const B('doc', 'document'),
          const B('p', 'paragraph',
              parent: 'doc',
              attrs: {
                'tabStops': [
                  {'position': 100, 'alignment': 'left', 'leader': 'none'},
                ],
              },
              inline: InlineContent([
                TextItem(text: 'a'),
                EmbedItem(embedType: 'tab'),
                TextItem(text: 'b'),
              ])),
        ]);
    int offsetAt(State s, List<PageBox> l, double x, double y) =>
        resolvePositionFromPixel(s, l, x, y, shaper: mockShaper)
            ?.position
            .offset ??
        -1;

    test('caret before the tab sits at the tab box inline-start (x=8)', () {
      final s = tabDoc();
      expect(px(s, layoutPages(s), 'p', 1)!.x, 8);
    });

    test(
        "caret after the tab sits at the tab box inline-end / 'b' start (x=100)",
        () {
      final s = tabDoc();
      expect(px(s, layoutPages(s), 'p', 2)!.x, 100);
    });

    test(
        'click in the first half of the tab advance resolves to before (offset 1)',
        () {
      final s = tabDoc();
      expect(offsetAt(s, layoutPages(s), 30, 8), 1);
    });

    test(
        'click in the second half of the tab advance resolves to after (offset 2)',
        () {
      final s = tabDoc();
      expect(offsetAt(s, layoutPages(s), 80, 8), 2);
    });

    test(
        'selection over just the tab [1,2) yields one rect spanning the advance (width 92, x=8)',
        () {
      final s = tabDoc();
      final rects = selRects(layoutPages(s), 'p', 1, 2);
      expect(rects.length, 1);
      expect(rects[0].width, 92);
      expect(rects[0].x, 8);
    });

    test(
        'the tab is selectable as part of a larger range: [0,3) covers x=0..108 on one line',
        () {
      final s = tabDoc();
      final rects = selRects(layoutPages(s), 'p', 0, 3);
      expect(rects.length, 1);
      expect({for (final r in rects) r.y}.length, 1);
      expect(rects[0].x, 0);
      expect(rects[0].x + rects[0].width, 108);
    });
  });

  // ──────────────────────── overflow-wrap-caret.test.ts ────────────────────
  group(
      'overflow-wrap-caret.test.ts: overflow-wrap emergency-break caret/offset (OW.S4)',
      () {
    State longWord() => singleParagraph('aaaaaaaaaa');

    test(
        'single line (fits): contiguous offset→x map (no emergency break when it fits)',
        () {
      final s = longWord();
      final l = layoutPages(s);
      expect(px(s, l, 'p', 0)!.x, 0);
      expect(px(s, l, 'p', 1)!.x, 8);
      expect(px(s, l, 'p', 5)!.x, 40);
      expect(px(s, l, 'p', 10)!.x, 80);
    });

    test(
        'across an emergency break: prefix offsets on line 1, suffix on line 2 — every offset resolves',
        () {
      final s = longWord();
      final l = layoutPages(s, inlineSize: 40);
      final p1 = px(s, l, 'p', 1)!;
      expect(p1.y, 0);
      expect(p1.x, 8);
      final p7 = px(s, l, 'p', 7)!;
      expect(p7.y, 16);
      expect(p7.x, 16);
      for (var off = 0; off <= 10; off++) {
        final r = px(s, l, 'p', off)!;
        expect(r.x.isFinite && r.y.isFinite, isTrue);
      }
    });

    test(
        'click-to-offset resolves the correct fragment on each emergency-broken line',
        () {
      final s = longWord();
      final l = layoutPages(s, inlineSize: 40);
      int at(double x, double y) =>
          resolvePositionFromPixel(s, l, x, y, shaper: mockShaper)!
              .position
              .offset;
      expect(at(8, 4), 1);
      expect(at(16, 20), 7);
    });

    test('selection spanning the emergency break covers both lines', () {
      final s = longWord();
      final l = layoutPages(s, inlineSize: 40);
      final rects = selRects(l, 'p', 0, 10);
      expect(rects.length, greaterThanOrEqualTo(2));
      final ys = {for (final r in rects) r.y};
      expect(ys.contains(0), isTrue);
      expect(ys.contains(16), isTrue);
      for (final r in rects) {
        expect(r.width, lessThanOrEqualTo(40));
      }
    });
  });

  // ─────────────────────── vertical-cursor-position.test.ts ────────────────
  State verticalDoc(String wm, String text) => buildDoc([
        B('doc', 'document', attrs: {'writingMode': wm}),
        B('p', 'paragraph',
            parent: 'doc', attrs: {'writingMode': wm}, inline: txt(text)),
      ]);
  final verticalCfg = pageConfigWith(width: 20, height: 1000, pageGap: 20);
  List<AbsoluteLineBox> pLines(List<PageBox> l) =>
      getPagesLineIndex(l).linesOf(bid('p'));

  group(
      'vertical-cursor-position.test.ts: P3.5a vertical caret coordinate — vertical-rl',
      () {
    late State s;
    late List<PageBox> l;
    late List<AbsoluteLineBox> lines;
    setUp(() {
      s = verticalDoc('vertical-rl', 'aa bb cc');
      l = layoutPages(s, config: verticalCfg);
      lines = pLines(l);
    });

    test('layout sanity: three lines stacking right→left along physical X', () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, greaterThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, greaterThan(lines[2].absoluteX));
      expect(lines[0].absoluteY, 0);
    });

    test(
        'offset 1 (mid first word): x=inline coord (physical Y), y/lineY=block coord (physical X)',
        () {
      final r = px(s, l, 'p', 1)!;
      expect(r.x, 8);
      expect(r.y, lines[0].absoluteX);
      expect(r.lineY, lines[0].absoluteX);
      expect(r.height, 16);
      expect(r.lineHeight, 16);
    });

    test("offset 0 (start): x=0 (inline start), y=first line's physical x", () {
      final r = px(s, l, 'p', 0)!;
      expect(r.x, 0);
      expect(r.y, lines[0].absoluteX);
    });

    test(
        "offset 3 (soft-wrap to line 1): x back to inline start, y=line 1's physical x",
        () {
      final r = px(s, l, 'p', 3)!;
      expect(r.x, 0);
      expect(r.y, lines[1].absoluteX);
    });
  });

  group(
      'vertical-cursor-position.test.ts: P3.5a vertical caret coordinate — vertical-lr',
      () {
    late State s;
    late List<PageBox> l;
    late List<AbsoluteLineBox> lines;
    setUp(() {
      s = verticalDoc('vertical-lr', 'aa bb cc');
      l = layoutPages(s, config: verticalCfg);
      lines = pLines(l);
    });

    test(
        'layout sanity: three lines stacking left→right along physical X (no mirror)',
        () {
      expect(lines.length, 3);
      expect(lines[0].absoluteX, lessThan(lines[1].absoluteX));
      expect(lines[1].absoluteX, lessThan(lines[2].absoluteX));
    });

    test(
        'offset 1: x=inline coord (physical Y), y/lineY=block coord (physical X), height=blockSize',
        () {
      final r = px(s, l, 'p', 1)!;
      expect(r.x, 8);
      expect(r.y, lines[0].absoluteX);
      expect(r.lineY, lines[0].absoluteX);
      expect(r.height, 16);
      expect(r.lineHeight, 16);
    });

    test("offset 4 (mid second word on line 1): x=8, y=line 1's physical x",
        () {
      final r = px(s, l, 'p', 4)!;
      expect(r.x, 8);
      expect(r.y, lines[1].absoluteX);
    });
  });

  group(
      'vertical-cursor-position.test.ts: P3.5a empty/strut-only vertical line — inline content edge (I1)',
      () {
    test(
        "vertical-lr LTR empty paragraph: caret at the line's inline start (x = physical Y), not physical X",
        () {
      final s = verticalDoc('vertical-lr', '');
      final l = layoutPages(s, config: verticalCfg);
      final lines = pLines(l);
      expect(lines.length, 1);
      final r = px(s, l, 'p', 0)!;
      expect(r.x, lines[0].absoluteY);
      expect(r.y, lines[0].absoluteX);
    });

    test(
        'vertical-rl + RTL empty line: caret hangs at the FAR inline edge (inlineReversed branch)',
        () {
      // Hand-built like the TS test: an empty vertical-rl RTL line, inline
      // size 20 along physical Y, inline start at physical y=5.
      const inlineSize = 20.0;
      const blockSize = 16.0;
      const lineAbsY = 5.0;
      const line = LineBox(
          key: 'line',
          inlineOffset: lineAbsY,
          blockOffset: 0,
          inlineSize: inlineSize,
          blockSize: blockSize,
          x: 0,
          y: lineAbsY,
          width: blockSize,
          height: inlineSize,
          writingMode: WritingMode.verticalRl,
          direction: Direction.rtl,
          ownerBlockId: BlockId('p'));
      const block = BlockBox(
          key: 'p',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: inlineSize,
          blockSize: blockSize,
          x: 0,
          y: 0,
          width: blockSize,
          height: inlineSize,
          writingMode: WritingMode.verticalRl,
          direction: Direction.rtl,
          children: [line],
          ownerBlockId: BlockId('p'));
      final al = getLineIndex(block).linesOf(bid('p'));
      expect(al.length, 1);
      final s = singleParagraph('');
      final r = px(s, block, 'p', 0)!;
      expect(r.x, al[0].absoluteY + inlineSize);
    });
  });

  group(
      'vertical-cursor-position.test.ts: P3.7 vertical bidi caret — RTL run on the inline (physical-Y) axis',
      () {
    for (final wm in ['vertical-lr', 'vertical-rl']) {
      test(
          '$wm: caret coords across the LTR↔RTL boundary run down the inline (physical-Y) axis',
          () {
        final s = verticalDoc(wm, 'abאב');
        final l = layoutPages(s,
            config: pageConfigWith(width: 800, height: 1000, pageGap: 20));
        final lines = pLines(l);
        expect(lines.length, 1);
        final blockCoord = lines[0].absoluteX;
        double xAt(int o) {
          final r = px(s, l, 'p', o)!;
          expect(r.y, blockCoord);
          return r.x;
        }

        expect(xAt(0), 0);
        expect(xAt(1), 8);
        expect(xAt(2), 32);
        expect(xAt(3), 24);
        expect(xAt(4), 16);
      });
    }
  });

  group(
      'vertical-cursor-position.test.ts: P3.5a #338 trailing-space clamp — vertical (I2)',
      () {
    test(
        "vertical-rl: caret at a trailing space clamps to the leaf's inline-axis edge",
        () {
      final s = verticalDoc('vertical-rl', 'ab   ');
      final l = layoutPages(s, config: verticalCfg);
      final lines = pLines(l);
      expect(lines.length, 1);
      final r = px(s, l, 'p', lines[0].inlineOffsetEnd)!;
      expect(r.x, greaterThanOrEqualTo(lines[0].absoluteY));
      expect(r.x,
          lessThanOrEqualTo(lines[0].absoluteY + lines[0].line.inlineSize));
    });
  });

  pagedSuites();
}

/// Page materializations [body] drives on [tree] (TS
/// `__getGetPageDriverCountForTest` around the call).
int drivenPages(VirtualLayoutTree tree, void Function() body) {
  final before = tree.materializationCount;
  body();
  return tree.materializationCount - before;
}

/// Field-wise view of a [PixelPosition] (TS `toEqual` on the plain object).
Map<String, num>? pxFields(PixelPosition? p) => p == null
    ? null
    : {
        'x': p.x,
        'y': p.y,
        'height': p.height,
        'lineY': p.lineY,
        'lineHeight': p.lineHeight,
        'lineMarginTop': p.lineMarginTop,
        'lineMarginBottom': p.lineMarginBottom,
        'pageIndex': p.pageIndex,
      };

/// The same page with no content and no slots: every plan resolver misses
/// (TS `withUnmappedPlan`).
class _UnmappedSource implements CursorPageSource {
  final CursorPageSource inner;
  const _UnmappedSource(this.inner);

  @override
  int get pageCount => inner.pageCount;

  @override
  PageBox getPage(int index) {
    final p = inner.getPage(index);
    return PageBox(
        key: p.key,
        inlineOffset: p.inlineOffset,
        blockOffset: p.blockOffset,
        inlineSize: p.inlineSize,
        blockSize: p.blockSize,
        x: p.x,
        y: p.y,
        width: p.width,
        height: p.height,
        writingMode: p.writingMode,
        direction: p.direction,
        pageIndex: p.pageIndex,
        effectiveTopInset: p.effectiveTopInset,
        effectiveBottomInset: p.effectiveBottomInset);
  }
}

void pagedSuites() {
  // ---------------------------------------------------------------------
  // cursor-position-virtual.test.ts
  // ---------------------------------------------------------------------
  final vCfg = pageConfigWith(width: 320, height: 96, pageGap: 24);
  ({State s, VirtualLayoutTree v}) vBuild(List<String> texts) {
    final s = paragraphs(texts);
    return (s: s, v: VirtualLayoutTree(state: s, driver: driverFor(vCfg)));
  }

  ({State s, VirtualLayoutTree v}) spanning(int numChars) {
    final words = <String>[];
    var len = 0;
    while (len < numChars) {
      words.add('xxxx');
      len += 5;
    }
    return vBuild([words.join(' ')]);
  }

  group(
      'cursor-position-virtual.test.ts: resolvePixelPosition (virtual tree) — oracle equivalence',
      () {
    test(
        "flat multi-page doc: every paragraph's caret matches the materialized path",
        () {
      final texts = [for (var i = 0; i < 20; i++) 'para $i hello'];
      final b = vBuild(texts);
      final positioned = b.v.allPages();
      expect(b.v.pageCount, greaterThan(1));
      for (var i = 0; i < texts.length; i++) {
        for (final offset in [0, 3, texts[i].length]) {
          final got = px(b.s, b.v, 'p$i', offset);
          final oracle = px(b.s, positioned, 'p$i', offset);
          expect(pxFields(got), pxFields(oracle), reason: 'p$i offset $offset');
        }
      }
    });

    test(
        'spanning paragraph: caret at offsets across all pages matches the oracle',
        () {
      final b = spanning(600);
      final positioned = b.v.allPages();
      expect(b.v.pageCount, greaterThan(2));
      final total =
          inlineContentLength(getBlock(b.s, bid('p0'))!.inlineContent!);
      for (final offset in [0, 1, 40, 41, 200, total ~/ 2, total - 1, total]) {
        final got = px(b.s, b.v, 'p0', offset);
        final oracle = px(b.s, positioned, 'p0', offset);
        expect(pxFields(got), pxFields(oracle), reason: 'offset $offset');
      }
    });
  });

  group(
      'cursor-position-virtual.test.ts: resolvePixelPosition (virtual tree) — cross-page soft-wrap edge',
      () {
    test(
        "offset at the soft-wrap end of a page's last line snaps to the next page's first line",
        () {
      final b = spanning(600);
      final positioned = b.v.allPages();
      final p0Lines = getLineIndex(b.v.getPage(0)).linesOf(bid('p0'));
      final p1Lines = getLineIndex(b.v.getPage(1)).linesOf(bid('p0'));
      expect(p0Lines, isNotEmpty);
      expect(p1Lines, isNotEmpty);
      final boundary = p0Lines.last.inlineOffsetEnd;
      expect(p1Lines.first.inlineOffsetStart, boundary);
      final got = px(b.s, b.v, 'p0', boundary);
      final oracle = px(b.s, positioned, 'p0', boundary);
      expect(got, isNotNull);
      expect(got!.pageIndex, 1);
      expect(pxFields(got), pxFields(oracle));
    });

    test(
        "caretAffinity 'before' pins the caret to page N's last line (cross-page #474 B2)",
        () {
      final b = spanning(600);
      final p0Lines = getLineIndex(b.v.getPage(0)).linesOf(bid('p0'));
      final p1Lines = getLineIndex(b.v.getPage(1)).linesOf(bid('p0'));
      expect(p0Lines, isNotEmpty);
      expect(p1Lines, isNotEmpty);
      final boundary = p0Lines.last.inlineOffsetEnd;
      expect(p1Lines.first.inlineOffsetStart, boundary);
      final before = px(b.s, b.v, 'p0', boundary, affinity: 'before');
      expect(before, isNotNull);
      expect(before!.pageIndex, 0);
      expect(before.y, p0Lines.last.absoluteY);
    });
  });

  group(
      'cursor-position-virtual.test.ts: resolvePixelPosition (virtual tree) — materializes only the cursor page',
      () {
    test('a caret on a single-page block positions exactly ONE page (not all)',
        () {
      final texts = [for (var i = 0; i < 30; i++) 'para $i'];
      final b = vBuild(texts);
      final totalPages = b.v.pageCount;
      expect(totalPages, greaterThan(3));
      final lastBlock = 'p${texts.length - 1}';
      final targetPage = b.v.pageIndexOfBlock(bid(lastBlock));
      expect(targetPage, greaterThan(0));
      PixelPosition? got;
      final driven = drivenPages(b.v, () => got = px(b.s, b.v, lastBlock, 2));
      expect(got, isNotNull);
      expect(driven, 1);
      expect(driven, lessThan(totalPages));
    });

    test(
        "a caret on a block whose FIRST page is N>0 materializes only the block's own page(s) — never pages 0..N-1",
        () {
      final texts = [for (var i = 0; i < 10; i++) 'para $i'];
      final lastBlock = 'p${texts.length - 1}';
      final lastOffset = texts.last.length;
      final b = vBuild(texts);
      final positioned = b.v.allPages();
      expect(b.v.pageCount, greaterThan(1));
      final plan = CursorPagePlan(VirtualTreePageSource(b.v));
      final span = plan.pageSpanOfBlock(bid(lastBlock));
      expect(span, isNotNull);
      expect(span!.first, greaterThan(0));
      expect(span.last, span.first);
      expect(plan.pageIndexOfBlock(bid(lastBlock)), span.last);
      for (final offset in [0, lastOffset]) {
        final got = px(b.s, b.v, lastBlock, offset);
        final oracle = px(b.s, positioned, lastBlock, offset);
        expect(pxFields(got), pxFields(oracle), reason: 'offset $offset');
      }

      // (2) Driver count on a FRESH tree: exactly the block's own page(s),
      // never pages 0..N-1.
      for (final offset in [0, lastOffset]) {
        final fresh = vBuild(texts);
        final span = fresh.v.pageSpanOfBlock(bid(lastBlock));
        expect(span, isNotNull);
        final ownPageCount = span!.last - span.first + 1;
        PixelPosition? got;
        final driven = drivenPages(
            fresh.v, () => got = px(fresh.s, fresh.v, lastBlock, offset));
        expect(got, isNotNull);
        expect(driven, ownPageCount, reason: 'offset $offset driver count');
        expect(driven, lessThanOrEqualTo(span.first));
      }
    });

    test(
        'a multi-page-spanning block resolves a near-end caret by materializing few pages (NOT all)',
        () {
      final totalSpan = spanning(600).v.pageCount;
      expect(totalSpan, greaterThan(2));
      final fresh = spanning(600);
      PixelPosition? got;
      final driven =
          drivenPages(fresh.v, () => got = px(fresh.s, fresh.v, 'p0', 595));
      expect(got, isNotNull);
      expect(driven, 1);
      expect(driven, lessThan(totalSpan));
    });
  });

  // ---------------------------------------------------------------------
  // cursor-position-multicolumn.test.ts
  // ---------------------------------------------------------------------
  group(
      'cursor-position-multicolumn.test.ts: cursor-position / selection-geometry — multi-column SPANNING block (same block id in both columns)',
      () {
    const columnGap = 40.0;
    final mcCfg = pageConfigWith(width: 600, height: 64, pageGap: 20);
    final tall = List.filled(40, 'word ').join().trim();

    ({
      State s,
      List<PageBox> layout,
      List<AbsoluteLineBox> col0Lines,
      List<AbsoluteLineBox> col1Lines,
      double col0MaxX,
      double col1MinX,
    }) geometry() {
      final s = paragraphs([tall]);
      final v = VirtualLayoutTree(
          state: s,
          driver: driverFor(mcCfg),
          defaultColumns:
              const ColumnConfig(columnCount: 2, columnGap: columnGap));
      final layout = v.allPages();
      final body = v.getPage(0).children.first;
      expect(body, isA<MultiColumnBox>());
      final cols = (body as MultiColumnBox).columns;
      final col0 = cols[0];
      final col1 = cols[1];
      final all = getPagesLineIndex(layout).all;
      bool inColumn(AbsoluteLineBox l, LayoutBox col) =>
          l.absoluteX >= body.x + col.x &&
          l.absoluteX < body.x + col.x + col.width;
      final c0 = [
        for (final l in all)
          if (inColumn(l, col0)) l
      ];
      final c1 = [
        for (final l in all)
          if (inColumn(l, col1)) l
      ];
      double maxX(List<AbsoluteLineBox> ls) =>
          ls.map((l) => l.absoluteX).fold(double.negativeInfinity, math.max);
      double minX(List<AbsoluteLineBox> ls) =>
          ls.map((l) => l.absoluteX).fold(double.infinity, math.min);
      return (
        s: s,
        layout: layout,
        col0Lines: c0,
        col1Lines: c1,
        col0MaxX: maxX(c0),
        col1MinX: minX(c1),
      );
    }

    test(
        "PRECONDITION: the single block 'p0' has lines in BOTH columns (it spans the boundary)",
        () {
      final g = geometry();
      expect(g.col0Lines, isNotEmpty);
      expect(g.col1Lines, isNotEmpty);
      expect(
          g.col0Lines.any((l) => l.ownerBlockId == bid('p0')) &&
              g.col1Lines.any((l) => l.ownerBlockId == bid('p0')),
          isTrue);
      expect(g.col1MinX, greaterThan(g.col0MaxX));
    });

    test(
        'a caret whose line is in COLUMN 1 resolves to column-1 coords, NOT column 0 (load-bearing)',
        () {
      final g = geometry();
      final target = g.col1Lines.firstWhere((l) => l.ownerBlockId == bid('p0'));
      final pixel = px(g.s, g.layout, 'p0', target.inlineOffsetStart);
      expect(pixel, isNotNull);
      final gapCenter = (g.col0MaxX + g.col1MinX) / 2;
      expect(pixel!.x, greaterThanOrEqualTo(gapCenter));
      expect(pixel.x, greaterThanOrEqualTo(target.absoluteX));
    });

    test(
        'round-trips a column-1 caret AND a column-0 caret through hit-test across the boundary',
        () {
      final g = geometry();
      void roundTrip(AbsoluteLineBox al) {
        final off = math.min(al.inlineOffsetStart + 1, al.inlineOffsetEnd);
        final pixel = px(g.s, g.layout, al.ownerBlockId.value, off);
        expect(pixel, isNotNull);
        final hit = resolvePositionFromPixel(g.s, g.layout, pixel!.x, pixel.y,
            pageIndex: 0, shaper: mockShaper);
        expect(hit, isNotNull);
        expect(hit!.position.blockId, al.ownerBlockId);
        expect((hit.position.offset - off).abs(), lessThanOrEqualTo(1));
      }

      final c1 = g.col1Lines.firstWhere((l) => l.ownerBlockId == bid('p0'));
      final c0 = g.col0Lines.firstWhere((l) => l.ownerBlockId == bid('p0'));
      roundTrip(c1);
      roundTrip(c0);
    });

    test(
        'selection from a column-0 offset to a column-1 offset (SAME block) draws rects in both columns and NONE spanning the gap',
        () {
      final g = geometry();
      final c0 = g.col0Lines.firstWhere((l) => l.ownerBlockId == bid('p0'));
      final c1 = g.col1Lines.firstWhere((l) => l.ownerBlockId == bid('p0'));
      final c0Off = math.min(c0.inlineOffsetStart + 2, c0.inlineOffsetEnd);
      final c1Off = math.min(c1.inlineOffsetStart + 2, c1.inlineOffsetEnd);
      final rects = selRects(g.layout, 'p0', c0Off, c1Off);
      expect(rects.length, greaterThanOrEqualTo(2));
      expect(rects.any((r) => r.x < g.col0MaxX + 8), isTrue);
      expect(rects.any((r) => r.x + r.width > g.col1MinX), isTrue);
      expect(rects.where((r) => r.x < g.col0MaxX && r.x + r.width > g.col1MinX),
          isEmpty);
    });
  });

  // ---------------------------------------------------------------------
  // cursor-table-cell.test.ts
  // ---------------------------------------------------------------------
  ({State s, VirtualLayoutTree v, Position caret, BlockId tableId}) tableDoc(
      int rows, int cols, PrintLayoutConfig cfg) {
    final seed = buildDoc([
      const B('doc', 'document'),
      B('p', 'paragraph', parent: 'doc', inline: txt('body')),
    ]);
    final c =
        createTable(seed, pos('p', 0), rows, cols, createTestAllocator('t'));
    final s = c.result.state;
    return (
      s: s,
      v: VirtualLayoutTree(state: s, driver: driverFor(cfg)),
      caret: c.caretInto,
      tableId: c.newTableId,
    );
  }

  final tableCfg =
      pageConfigWith(width: 320, height: 400, top: 60, bottom: 60, pageGap: 24);
  final smallTableCfg =
      pageConfigWith(width: 320, height: 120, top: 10, bottom: 10, pageGap: 24);

  group('cursor-table-cell.test.ts: table-cell caret resolves per-page (#495)',
      () {
    test(
        'resolvePixelPosition resolves a freshly-inserted table cell caret without throwing',
        () {
      final t = tableDoc(2, 2, tableCfg);
      final pixel = resolvePixelPosition(t.s, t.caret, t.v, shaper: mockShaper);
      expect(pixel, isNotNull);
      expect(pixel!.pageIndex, 0);
    });

    test('moveToLine (Up/Down) resolves a table-cell caret without throwing',
        () {
      final t = tableDoc(2, 2, tableCfg);
      expect(() => moveToLine(t.s, t.caret, t.v, 'up', shaper: mockShaper),
          returnsNormally);
      expect(() => moveToLine(t.s, t.caret, t.v, 'down', shaper: mockShaper),
          returnsNormally);
    });

    test('moveToLineBoundary resolves a table-cell caret without throwing', () {
      final t = tableDoc(2, 2, tableCfg);
      final start = moveToLineBoundary(t.s, t.caret, t.v, 'start');
      final end = moveToLineBoundary(t.s, t.caret, t.v, 'end');
      expect(start, isNotNull);
      expect(end, isNotNull);
      expect(start!.position.blockId, t.caret.blockId);
      expect(start.position.offset, 0);
      expect(end!.position.blockId, t.caret.blockId);
      expect(end.position.offset, 0);
    });
  });

  group(
      'cursor-table-cell.test.ts: table-cell caret on a SPANNING table resolves the carrying page (#496)',
      () {
    test('the table actually spans >1 page (fixture sanity)', () {
      final t = tableDoc(12, 1, smallTableCfg);
      final span =
          CursorPagePlan(VirtualTreePageSource(t.v)).pageSpanOfBlock(t.tableId);
      expect(span, isNotNull);
      expect(span!.last, greaterThan(span.first));
    });

    test(
        "cell (0,0) on the FIRST page resolves to page 0, not the table's last page",
        () {
      final t = tableDoc(12, 1, smallTableCfg);
      final pixel = resolvePixelPosition(t.s, t.caret, t.v, shaper: mockShaper);
      expect(pixel, isNotNull);
      expect(pixel!.pageIndex, 0);
    });
  });

  // ---------------------------------------------------------------------
  // cursor-footnote-page.test.ts
  //
  // Built through the PRODUCTION footnote producer: a [VirtualLayoutTree]
  // reserves the footnote slots (TS `resolveFootnotes`) and the cursor runs
  // its per-page plan path ([VirtualTreePageSource]).
  // ---------------------------------------------------------------------
  final fnCfg =
      pageConfigWith(width: 320, height: 400, top: 60, bottom: 60, pageGap: 24);

  InlineItem fnAnchor(String body) => EmbedItem(
      embedType: footnoteAnchorEmbedType, properties: {'contentBlockId': body});

  ({State s, CursorPageSource source}) fnDoc(String footnoteText) {
    final s = buildDoc([
      const B('doc', 'document'),
      B('bp0', 'paragraph', parent: 'doc', inline: txt('body one')),
      B('bp1', 'paragraph',
          parent: 'doc',
          inline: InlineContent(
              [const TextItem(text: 'body two'), fnAnchor('fn-body')])),
    ], embedContents: [
      const B('fn-body', 'footnote-body'),
      B('fn-body-p', 'paragraph', parent: 'fn-body', inline: txt(footnoteText)),
    ]);
    expect(collectFootnoteAnchors(s).map((a) => a.contentBlockId.value),
        ['fn-body']);
    final tree = VirtualLayoutTree(state: s, driver: driverFor(fnCfg));
    return (s: s, source: VirtualTreePageSource(tree));
  }

  group(
      'cursor-footnote-page.test.ts: footnote-body caret resolves per-page (no whole-tree materialization)',
      () {
    test('the plan maps the footnote body to its carrying page', () {
      final b = fnDoc('note text');
      final plan = CursorPagePlan(b.source);
      expect(plan.pageIndexOfFootnoteBlock(bid('fn-body')), 0);
      expect(plan.pageIndexOfFootnoteBlock(bid('bp0')), -1);
      final noFn = CursorPagePlan(fnDoc('').source);
      expect(noFn.pageIndexOfFootnoteBlock(bid('nonexistent')), -1);
    });

    test('resolvePixelPosition resolves a footnote-body caret per-page', () {
      final b = fnDoc('note text');
      final pixel = px(b.s, b.source, 'fn-body-p', 2);
      expect(pixel, isNotNull);
      expect(pixel!.pageIndex, 0);
    });

    test(
        'moveToLineBoundary (Home/End) resolves a footnote-body caret per-page',
        () {
      final b = fnDoc('note text');
      final start =
          moveToLineBoundary(b.s, pos('fn-body-p', 3), b.source, 'start');
      final end = moveToLineBoundary(b.s, pos('fn-body-p', 3), b.source, 'end');
      expect(start, isNotNull);
      expect(end, isNotNull);
      expect(start!.position.blockId, bid('fn-body-p'));
      expect(start.position.offset, 0);
      expect(end!.position.blockId, bid('fn-body-p'));
      expect(end.position.offset, 'note text'.length);
    });

    test(
        'moveToLine (Up/Down) within the isolated footnote context is a no-op, per-page',
        () {
      final b = fnDoc('note text');
      expect(
          moveToLine(b.s, pos('fn-body-p', 2), b.source, 'up',
              shaper: mockShaper),
          isNull);
      expect(
          moveToLine(b.s, pos('fn-body-p', 2), b.source, 'down',
              shaper: mockShaper),
          isNull);
    });
  });

  group(
      'cursor-footnote-page.test.ts: footnote body that SPLITS across pages resolves on its continuation page (per-page)',
      () {
    test(
        'a caret in a footnote child paragraph rendered on a later page resolves to that page',
        () {
      const fnSplit = 'fn-split-body';
      final fnParas = [
        for (var i = 0; i < 6; i++)
          B('$fnSplit-p$i', 'paragraph',
              parent: fnSplit, inline: txt('fn line $i'))
      ];
      final s = buildDoc([
        const B('doc', 'document'),
        for (var i = 0; i < 4; i++)
          B('bp$i', 'paragraph',
              parent: 'doc',
              inline: i == 0
                  ? InlineContent(
                      [const TextItem(text: 'body'), fnAnchor(fnSplit)])
                  : txt('body $i')),
      ], embedContents: [
        const B(fnSplit, 'footnote-body'),
        ...fnParas,
      ]);
      expect(collectFootnoteAnchors(s).map((a) => a.contentBlockId.value),
          [fnSplit]);
      final splitCfg = pageConfigWith(width: 600, height: 64, pageGap: 20);
      final source = VirtualTreePageSource(
          VirtualLayoutTree(state: s, driver: driverFor(splitCfg)));
      List<int> pagesCarrying(String id) => [
            for (var i = 0; i < source.pageCount; i++)
              if (getLineIndex(source.getPage(i)).linesOf(bid(id)).isNotEmpty) i
          ];

      final startPage =
          CursorPagePlan(source).pageIndexOfFootnoteBlock(bid(fnSplit));
      expect(startPage, greaterThanOrEqualTo(0));
      String? contParaId;
      var contPage = -1;
      for (final p in fnParas) {
        final pages = pagesCarrying(p.id);
        if (pages.isNotEmpty && pages.last > startPage) {
          contParaId = p.id;
          contPage = pages.last;
        }
      }
      expect(contParaId, isNotNull);
      expect(contPage, greaterThan(startPage));
      expect(fnParas.where((p) => pagesCarrying(p.id).contains(startPage)),
          isNotEmpty);
      final pixel = px(s, source, contParaId!, 1);
      expect(pixel, isNotNull);
      expect(pixel!.pageIndex, contPage);
      expect(pixel.pageIndex, greaterThan(startPage));
    });
  });

  group(
      'cursor-footnote-page.test.ts: unmapped (stale) caret: dev-throws, prod degrades safely (per-page)',
      () {
    // TS stubs `NODE_ENV`; Dart flips the `cursorDevMode` switch (default:
    // the production path).
    tearDown(() => cursorDevMode = false);

    test(
        'DEV: resolvePixelPosition throws when no page resolver maps the block',
        () {
      final b = fnDoc('note text');
      cursorDevMode = true;
      final guarded = _UnmappedSource(b.source);
      expect(
          () => px(b.s, guarded, 'fn-body-p', 1),
          throwsA(isA<StateError>().having(
              (e) => e.message, 'message', contains('maps to no page'))));
    });
    test(
        'DEV: moveToLine throws when no page resolver maps the block (stale caret)',
        () {
      final b = fnDoc('note text');
      cursorDevMode = true;
      final guarded = _UnmappedSource(b.source);
      for (final dir in ['up', 'down']) {
        expect(
            () => moveToLine(b.s, pos('fn-body-p', 1), guarded, dir,
                shaper: mockShaper),
            throwsA(isA<StateError>().having(
                (e) => e.message, 'message', contains('maps to no page'))));
      }
    });
    test(
        'DEV: moveToLineBoundary throws when no page resolver maps the block (stale caret)',
        () {
      final b = fnDoc('note text');
      cursorDevMode = true;
      final guarded = _UnmappedSource(b.source);
      for (final boundary in ['start', 'end']) {
        expect(
            () =>
                moveToLineBoundary(b.s, pos('fn-body-p', 1), guarded, boundary),
            throwsA(isA<StateError>().having(
                (e) => e.message, 'message', contains('maps to no page'))));
      }
    });

    test('PROD: resolvePixelPosition returns null (no throw, per-page)', () {
      final b = fnDoc('note text');
      final guarded = _UnmappedSource(b.source);
      expect(px(b.s, guarded, 'fn-body-p', 1), isNull);
    });

    test('PROD: moveToLine returns null (caret stays put, no throw, per-page)',
        () {
      final b = fnDoc('note text');
      final guarded = _UnmappedSource(b.source);
      expect(
          moveToLine(b.s, pos('fn-body-p', 1), guarded, 'up',
              shaper: mockShaper),
          isNull);
      expect(
          moveToLine(b.s, pos('fn-body-p', 1), guarded, 'down',
              shaper: mockShaper),
          isNull);
    });

    test(
        'PROD: moveToLineBoundary returns the input position unchanged (Home/End no-op)',
        () {
      final b = fnDoc('note text');
      final guarded = _UnmappedSource(b.source);
      final p = pos('fn-body-p', 1);
      expect(moveToLineBoundary(b.s, p, guarded, 'start')!.position, p);
      expect(moveToLineBoundary(b.s, p, guarded, 'end')!.position, p);
    });
  });

  // ---------------------------------------------------------------------
  // header-slot-cursor.test.ts
  //
  // Dart's VirtualLayoutTree reads header/footer ids from a `section`
  // block (no plan-entry tagging hook), so the body paragraph lives under
  // a section carrying `headerBlockId` / `footerBlockId`.
  // ---------------------------------------------------------------------
  final hdrCfg =
      pageConfigWith(width: 320, height: 400, top: 40, bottom: 40, pageGap: 24);

  ({State s, VirtualLayoutTree v}) headerDoc(
      {required String bodyText,
      required String headerText,
      String? footerText}) {
    final s = buildDoc([
      const B('doc', 'document'),
      B('sec', 'section', parent: 'doc', attrs: {
        'headerBlockId': 'hdr-root',
        if (footerText != null) 'footerBlockId': 'ftr-root',
      }),
      B('p', 'paragraph', parent: 'sec', inline: txt(bodyText)),
    ], templateContents: [
      const B('hdr-root', 'template-body'),
      B('hdr-p', 'paragraph', parent: 'hdr-root', inline: txt(headerText)),
      if (footerText != null) ...[
        const B('ftr-root', 'template-body'),
        B('ftr-p', 'paragraph', parent: 'ftr-root', inline: txt(footerText)),
      ],
    ]);
    return (s: s, v: VirtualLayoutTree(state: s, driver: driverFor(hdrCfg)));
  }

  group(
      'header-slot-cursor.test.ts: C.2c T6 — header slot is single-page (precondition)',
      () {
    test('the body + header fit on exactly one page', () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      expect(b.v.pageCount, 1);
      expect(b.v.getPage(0).headerSlot, isNotNull);
    });
  });

  group('header-slot-cursor.test.ts: C.2c T6 — hit-test into the header band',
      () {
    test(
        'a click over the header text resolves to the header body block + a sensible offset',
        () {
      final b = headerDoc(bodyText: 'body text here', headerText: 'header');
      final positioned = b.v.allPages();
      final hdrLines = getPagesLineIndex(positioned).linesOf(bid('hdr-p'));
      expect(hdrLines.length, 1);
      final hdrLine = hdrLines.single;
      expect(hdrLine.absoluteY, lessThan(40));
      final yIn = hdrLine.absoluteY + hdrLine.line.blockSize / 2;
      final atStart = resolvePositionFromPixel(b.s, positioned, 0.1, yIn,
          shaper: mockShaper);
      expect(atStart, isNotNull);
      expect(atStart!.position.blockId, bid('hdr-p'));
      expect(atStart.position.offset, 0);
      final atMid = resolvePositionFromPixel(b.s, positioned, 24, yIn,
          shaper: mockShaper);
      expect(atMid, isNotNull);
      expect(atMid!.position.blockId, bid('hdr-p'));
      expect(atMid.position.offset, 3);
    });

    test(
        'body-content hit-test is unaffected (clicks below the header land in the body)',
        () {
      final b = headerDoc(bodyText: 'body text here', headerText: 'header');
      final positioned = b.v.allPages();
      final bodyLines = getPagesLineIndex(positioned).linesOf(bid('p'));
      expect(bodyLines.length, 1);
      final yIn =
          bodyLines.single.absoluteY + bodyLines.single.line.blockSize / 2;
      final got = resolvePositionFromPixel(b.s, positioned, 16, yIn,
          shaper: mockShaper);
      expect(got, isNotNull);
      expect(got!.position.blockId, bid('p'));
      expect(got.position.offset, 2);
    });
  });

  group(
      'header-slot-cursor.test.ts: C.2c T6 — caret (position→pixel) into the header slot',
      () {
    test('a slot caret resolves to a y in the top margin band, x at the offset',
        () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      final got = px(b.s, b.v, 'hdr-p', 3);
      expect(got, isNotNull);
      expect(got!.y, lessThan(40));
      expect(got.pageIndex, 0);
      expect(got.x, closeTo(24, 1e-5));
    });

    test('oracle-equivalence: slot caret equals the materialized-tree path',
        () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      final positioned = b.v.allPages();
      for (final offset in [0, 2, 6]) {
        expect(pxFields(px(b.s, b.v, 'hdr-p', offset)),
            pxFields(px(b.s, positioned, 'hdr-p', offset)),
            reason: 'offset $offset');
      }
    });

    test(
        'drives exactly one page for a slot-root caret (fast path, never the whole doc)',
        () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      PixelPosition? got;
      final driven = drivenPages(b.v, () => got = px(b.s, b.v, 'hdr-p', 2));
      expect(got, isNotNull);
      expect(driven, 1);
    });
  });

  group(
      'header-slot-cursor.test.ts: C.2c T6 — selection-geometry into the header slot',
      () {
    test(
        'a span anchored+focused inside the header produces rects in the top band',
        () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      final rects = selRects(b.v.allPages(), 'hdr-p', 0, 4);
      expect(rects, isNotEmpty);
      final rect = rects.first;
      expect(rect.y, lessThan(40));
      expect(rect.width, closeTo(32, 0.05));
      expect(rect.pageIndex, 0);
    });
  });

  group('header-slot-cursor.test.ts: C.2c T6 — pageIndexOfTemplateBlock', () {
    test('maps the header slot ROOT id to its first page', () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      expect(
          CursorPagePlan(VirtualTreePageSource(b.v))
              .pageIndexOfTemplateBlock(bid('hdr-root')),
          0);
    });

    test('returns -1 for a normal main-tree block id', () {
      final b = headerDoc(bodyText: 'body', headerText: 'header');
      expect(
          CursorPagePlan(VirtualTreePageSource(b.v))
              .pageIndexOfTemplateBlock(bid('p')),
          -1);
    });

    test('maps footer slot root id too', () {
      final b = headerDoc(
          bodyText: 'body', headerText: 'header', footerText: 'footer');
      expect(
          CursorPagePlan(VirtualTreePageSource(b.v))
              .pageIndexOfTemplateBlock(bid('ftr-root')),
          0);
    });
  });

  // ---------------------------------------------------------------------
  // footer-caret-page-hint.test.ts
  //
  // The footer is tagged through `section` attrs (see header-slot note).
  // `footerCarriesFromPage: 1` is modelled with a leading footer-less
  // section exactly filling page 0. Driver counts read
  // [VirtualLayoutTree.materializationCount] ([drivenPages]).
  // ---------------------------------------------------------------------
  final ftrCfg =
      pageConfigWith(width: 320, height: 160, top: 24, bottom: 24, pageGap: 24);

  ({State s, VirtualLayoutTree v}) footerDoc(
      {required int bodyParagraphs,
      required String footerText,
      int footerCarriesFromPage = 0}) {
    // A short leading footer-less section; the section break starts the
    // footer section on the next page.
    final leading = footerCarriesFromPage * 3;
    final s = buildDoc([
      const B('doc', 'document'),
      if (leading > 0) const B('s0', 'section', parent: 'doc'),
      B('s1', 'section',
          parent: 'doc', attrs: const {'footerBlockId': 'ftr-root'}),
      for (var i = 0; i < bodyParagraphs; i++)
        B('p$i', 'paragraph',
            parent: i < leading ? 's0' : 's1',
            inline: txt('body paragraph $i')),
    ], templateContents: [
      const B('ftr-root', 'template-body'),
      B('ftr-para', 'paragraph', parent: 'ftr-root', inline: txt(footerText)),
    ]);
    return (s: s, v: VirtualLayoutTree(state: s, driver: driverFor(ftrCfg)));
  }

  group(
      'footer-caret-page-hint.test.ts: #323 Cycle A — multi-page footer precondition',
      () {
    test('the doc spans multiple pages and every page carries the footer', () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      expect(b.v.pageCount, greaterThanOrEqualTo(3));
      for (final p in b.v.allPages()) {
        expect(p.footerSlot, isNotNull);
      }
      final plan = CursorPagePlan(VirtualTreePageSource(b.v));
      expect(plan.pageIndexOfTemplateBlock(bid('ftr-para')), -1);
      expect(plan.pageIndexOfTemplateBlock(bid('ftr-root')), 0);
    });
  });

  group(
      'footer-caret-page-hint.test.ts: #323 Cycle A — caretPageHint resolves the footer caret on the hinted page',
      () {
    test('hint=1 resolves the footer-ROOT caret on page 1', () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      final got = px(b.s, b.v, 'ftr-root', 0, hint: 1);
      expect(got, isNotNull);
      expect(got!.pageIndex, 1);
    });

    test('hint=2 resolves the footer-ROOT caret on page 2', () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      final got = px(b.s, b.v, 'ftr-root', 0, hint: 2);
      expect(got, isNotNull);
      expect(got!.pageIndex, 2);
    });

    test('no hint resolves to the FIRST carrying page (0)', () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      final got = px(b.s, b.v, 'ftr-root', 0);
      expect(got, isNotNull);
      expect(got!.pageIndex, 0);
    });

    test('uses getPage (NOT the whole document): the driver count stays small',
        () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      PixelPosition? got;
      final driven =
          drivenPages(b.v, () => got = px(b.s, b.v, 'ftr-root', 2, hint: 1));
      expect(got, isNotNull);
      expect(driven, lessThanOrEqualTo(2));
      expect(driven, lessThan(b.v.pageCount));
    });
  });

  group(
      'footer-caret-page-hint.test.ts: #323 Cycle A — DESCENDANT footer-paragraph caret + hint',
      () {
    test(
        'caret on the footer PARAGRAPH child + hint=1 resolves on page 1 via the parent-walk',
        () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      PixelPosition? got;
      final driven =
          drivenPages(b.v, () => got = px(b.s, b.v, 'ftr-para', 3, hint: 1));
      expect(got, isNotNull);
      expect(got!.pageIndex, 1);
      expect(got!.x, closeTo(24, 1e-5));
      expect(driven, lessThan(b.v.pageCount));
    });

    test(
        'descendant caret with NO hint resolves on the first carrying page (0)',
        () {
      final b = footerDoc(bodyParagraphs: 20, footerText: 'Page footer');
      final got = px(b.s, b.v, 'ftr-para', 0);
      expect(got, isNotNull);
      expect(got!.pageIndex, 0);
    });
  });

  group(
      'footer-caret-page-hint.test.ts: #323 Cycle A — C1 line-navigation honors caretPageHint',
      () {
    test(
        'moveToLine (Down) on a page-2 footer stays on page 2 (single-line footer no-op, resolved on the hinted page)',
        () {
      final b = footerDoc(bodyParagraphs: 10, footerText: 'Page footer');
      final driven = drivenPages(
          b.v,
          () => expect(
              moveToLine(b.s, pos('ftr-para', 0), b.v, 'down',
                  caretPageHint: 2, shaper: mockShaper),
              isNull));
      expect(driven, lessThan(b.v.pageCount));
    });

    test(
        'moveToLine (Up) on a page-2 footer stays put (no-op) without positioning the whole doc',
        () {
      final b = footerDoc(bodyParagraphs: 10, footerText: 'Page footer');
      final driven = drivenPages(
          b.v,
          () => expect(
              moveToLine(b.s, pos('ftr-para', 0), b.v, 'up',
                  caretPageHint: 2, shaper: mockShaper),
              isNull));
      expect(driven, lessThan(b.v.pageCount));
    });

    test(
        "moveToLineBoundary (End) on a page-2 footer resolves the footer paragraph's end on page 2",
        () {
      final b = footerDoc(bodyParagraphs: 10, footerText: 'Page footer');
      LineMoveResult? got;
      final driven = drivenPages(
          b.v,
          () => got = moveToLineBoundary(b.s, pos('ftr-para', 0), b.v, 'end',
              caretPageHint: 2));
      expect(driven, lessThan(b.v.pageCount));
      expect(got, isNotNull);
      expect(got!.position.blockId, bid('ftr-para'));
      expect(got!.position.offset, 'Page footer'.length);
    });
  });

  group('footer-caret-page-hint.test.ts: #323 Cycle A — I1 stale-fallback', () {
    test(
        'a hint pointing at a page whose slot lacks the body falls back to the default carrying page',
        () {
      final b = footerDoc(
          bodyParagraphs: 20,
          footerText: 'Page footer',
          footerCarriesFromPage: 1);
      expect(
          CursorPagePlan(VirtualTreePageSource(b.v))
              .pageIndexOfTemplateBlock(bid('ftr-root')),
          1);
      final got = px(b.s, b.v, 'ftr-root', 0, hint: 0);
      expect(got, isNotNull);
      expect(got!.pageIndex, 1);
    });
  });
}

/// Page config with per-side margins (TS `PageConfig`).
PrintLayoutConfig pageConfigWith(
        {required double width,
        required double height,
        double top = 0,
        double bottom = 0,
        double left = 0,
        double right = 0,
        double pageGap = 0}) =>
    PrintLayoutConfig(
        pageSize: PrintPageSize(width, height),
        margins: PrintPageMargins(
            top: top, right: right, bottom: bottom, left: left),
        pageGap: pageGap);

/// One TS `SelectionRect` (physical, page-relative).
typedef SelRect = ({
  double x,
  double y,
  double width,
  double height,
  int pageIndex
});

/// Text selection rects of `[from, to)` within block [id] — the per-line
/// visual intervals of TS `computeSelectionRects` for a same-block span
/// (`selectionRectsForLineRange` over each own line's bidi view).
List<SelRect> selRects(Object layout, String id, int from, int to) {
  final index = layout is List<PageBox>
      ? getPagesLineIndex(layout)
      : getLineIndex(layout as LayoutBox);
  final out = <SelRect>[];
  for (final line in index.linesOf(bid(id))) {
    final view = buildLineBidiView(line);
    for (final iv
        in selectionRectsForLineRange(view, from, to, shaper: mockShaper)) {
      out.add((
        x: iv.xLo,
        y: line.absoluteY,
        width: iv.xHi - iv.xLo,
        height: line.line.blockSize,
        pageIndex: line.pageIndex,
      ));
    }
  }
  return out;
}
