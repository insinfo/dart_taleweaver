// Port of TS `packages/print/src/layout/intrinsic-sizes-pass.test.ts`:
// min-content / max-content of render subtrees (CSS Sizing 3, text-indent per
// CSS Text §8) feeding the table formatting context's auto layout.
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/layout/graphemes.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_intrinsic.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/layout/intrinsic_sizes_pass.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

/// TS `createVariableMockShaper`: per-grapheme advances from [widths]
/// (unlisted graphemes are 10px wide).
class _VariableShaper implements TextShaper {
  final Map<String, double> widths;
  final TextShaper _base = createMockShaper(10, 16);
  _VariableShaper(this.widths);

  @override
  FontMetrics measureFontMetrics(ComputedStyle style) =>
      _base.measureFontMetrics(style);

  @override
  ShapedRun shape(String text, ComputedStyle style, Direction baseDirection) {
    final clusters = <Cluster>[];
    var offset = 0;
    var total = 0.0;
    var widest = 0.0;
    for (final g in graphemeClusters(text)) {
      final advance = widths[g] ?? 10.0;
      clusters.add(Cluster(
          start: offset,
          end: offset + g.length,
          inlineAdvance: advance,
          isLigature: false,
          glyphs: [g.codeUnitAt(0)]));
      offset += g.length;
      total += advance;
      if (advance > widest) widest = advance;
    }
    final base = _base.shape(text, style, baseDirection);
    return ShapedRun(
        text: text,
        computedStyle: style,
        clusters: clusters,
        ascent: base.ascent,
        descent: base.descent,
        lineGap: base.lineGap,
        minClusterInlineSize: widest,
        unbreakableRunInlineSize: total,
        breakOpportunities: base.breakOpportunities,
        bidiLevel: base.bidiLevel);
  }
}

class _CountingShaper implements TextShaper {
  final TextShaper base;
  int calls = 0;
  _CountingShaper(this.base);

  @override
  FontMetrics measureFontMetrics(ComputedStyle style) =>
      base.measureFontMetrics(style);

  @override
  ShapedRun shape(String text, ComputedStyle style, Direction baseDirection) {
    calls++;
    return base.shape(text, style, baseDirection);
  }
}

const _inline = Style(display: Display.inline);
const _block = Style(display: Display.block);

TextBox _t(String key, String text, [Style style = _inline]) =>
    createTextBox(key, style, text);

ElementBox _el(String key, Style style, List<RenderNode> children,
        [LayoutBoxMetadata? metadata]) =>
    createElementBox(key, style, children, metadata);

IntrinsicTextSize _sizes(RenderNode node, [TextShaper? shaper]) =>
    computeIntrinsicSizes(cascadePass(node), shaper ?? createMockShaper(10, 16),
        createIntrinsicSizesCache());

Style _indent(double px, [Style base = _block]) => Style(
    display: base.display,
    textIndent: Length.px(px),
    textTransform: base.textTransform);

void main() {
  group('computeIntrinsicSizes — hyphens: none (HYPH.S2)', () {
    test(
        'none: min-content of a soft-hyphenated word is the WHOLE word '
        '(no split at the soft hyphen)', () {
      double minOf(Hyphens h) =>
          _sizes(_t('t', 'hy­phen', Style(display: Display.inline, hyphens: h)))
              .minContent;
      // 6 visible letters x 10 (SHY zero-advance). `manual` breaks after the
      // SHY -> widest segment "phen" = 40; `none` keeps the word whole -> 60.
      expect(minOf(Hyphens.manual), 40);
      expect(minOf(Hyphens.none), 60);
    });
  });

  group('computeIntrinsicSizes', () {
    test(
        'text node: minContent = widest unbreakable segment, '
        'maxContent = total run', () {
      final r = _sizes(_t('t', 'hello'));
      expect(r.minContent, 50);
      expect(r.maxContent, 50);
    });

    test(
        'overflow-wrap: anywhere collapses min-content to the widest single '
        'grapheme; break-word does not', () {
      IntrinsicTextSize of(OverflowWrap ow) => _sizes(
          _t('t', 'hello', Style(display: Display.inline, overflowWrap: ow)));
      expect(of(OverflowWrap.normal).minContent, 50);
      expect(of(OverflowWrap.breakWord).minContent, 50);
      expect(of(OverflowWrap.anywhere).minContent, 10);
      expect(of(OverflowWrap.anywhere).maxContent, 50);
    });

    test('paragraph with inline text aggregates as inline (sum max-content)',
        () {
      final r = _sizes(_el('p', _block, [_t('t1', 'abc'), _t('t2', 'de')]));
      expect(r.minContent, 30);
      expect(r.maxContent, 50);
    });

    test('block with block children: max-over-children for both min and max',
        () {
      final r = _sizes(_el('doc', _block, [
        _el('p1', _block, [_t('t1', 'abc')]),
        _el('p2', _block, [_t('t2', 'abcde')]),
      ]));
      expect(r.minContent, 50);
      expect(r.maxContent, 50);
    });

    test('empty text node returns { 0, 0 }', () {
      expect(_sizes(_t('t', '')),
          const IntrinsicTextSize(minContent: 0, maxContent: 0));
    });

    test('caches results — second call with same key uses cache', () {
      final cascaded = cascadePass(_t('t', 'abcdef'));
      final cache = createIntrinsicSizesCache();
      final shaper = createMockShaper(10, 16);
      final r1 = computeIntrinsicSizes(cascaded, shaper, cache);
      final r2 = computeIntrinsicSizes(cascaded, shaper, cache);
      expect(r2, r1);
      expect(cache.get(cascaded.key), isNotNull);
    });

    test('inline element: min=max(child.min), max=sum(child.max)', () {
      final r = _sizes(_el('span', _inline, [_t('t1', 'ab'), _t('t2', 'cde')]));
      expect(r.minContent, 30);
      expect(r.maxContent, 50);
    });

    test('inline-block: treated as block (max-over-children)', () {
      final r = _sizes(_el('w', const Style(display: Display.inlineBlock), [
        _el('p1', _block, [_t('t1', 'ab')]),
        _el('p2', _block, [_t('t2', 'abcd')]),
      ]));
      expect(r.minContent, 40);
      expect(r.maxContent, 40);
    });

    test('display:none returns { 0, 0 }', () {
      expect(
          _sizes(_el('hidden', const Style(display: Display.none),
              [_t('t', 'hello')])),
          const IntrinsicTextSize(minContent: 0, maxContent: 0));
    });

    test(
        'C3: mixed block + inline children uses anonymous-block runs '
        '(max, not sum)', () {
      final r = _sizes(_el('doc', _block, [
        _t('t1', 'abc'),
        _el('b', _block, [_t('tb', 'abcdefghij')]),
        _t('t2', 'de'),
      ]));
      expect(r.maxContent, 100);
      expect(r.minContent, 100);
    });

    test(
        'C3: consecutive inline siblings within one anonymous-block run sum '
        '(no wrap at max-content)', () {
      final r = _sizes(_el('doc', _block, [
        _t('t1', 'abc'),
        _t('t2', 'de'),
        _el('b', _block, [_t('tb', 'x')]),
      ]));
      expect(r.maxContent, 50);
      expect(r.minContent, 30);
    });

    test('a tab embed reserves defaultTabStop', () {
      final tab = _el('tab', const Style(display: Display.inlineBlock),
          const [], const LayoutBoxMetadata(embedType: 'tab'));
      final cascaded = cascadePass(_el('p', _block, [tab])) as ElementBox;
      final r = computeIntrinsicSizes(
          cascaded, createMockShaper(10, 16), createIntrinsicSizesCache());
      final d = cascaded.computedStyle!.defaultTabStop;
      expect(r.minContent, d);
      expect(r.maxContent, d);
    });
  });

  group('computeIntrinsicSizes — display: contents (P1.C.1a)', () {
    test(
        "a contents wrapper contributes its children's intrinsic sizes, "
        'not zero', () {
      List<RenderNode> kids() => [
            _el('a', _block, [_t('at', 'abc')]),
            _el('b', _block, [_t('bt', 'de')]),
          ];
      final w = _sizes(_el('doc', _block,
          [_el('sec', const Style(display: Display.contents), kids())]));
      final h = _sizes(_el('doc', _block, kids()));
      expect(w, h);
      expect(w.maxContent, 30);
    });

    test('a contents element queried as the root delegates to block sizing',
        () {
      final r = _sizes(_el('sec', const Style(display: Display.contents), [
        _el('a', _block, [_t('at', 'abcd')]),
      ]));
      expect(r.maxContent, 40);
    });

    ElementBox cellText(String id, String s, [LayoutBoxMetadata? m]) =>
        _el(id, const Style(display: Display.tableCell), [_t('${id}t', s)], m);

    test('table flattens a `display: contents` wrapper around rows (#266)', () {
      ElementBox row() => _el('r', const Style(display: Display.tableRow),
          [cellText('c1', 'abc'), cellText('c2', 'abcde')]);
      final u = _sizes(_el('t', const Style(display: Display.table), [row()]));
      final w = _sizes(_el('t', const Style(display: Display.table), [
        _el('sec', const Style(display: Display.contents), [row()]),
      ]));
      expect(u.minContent, 80);
      expect(u.maxContent, 80);
      expect(w, u);
    });

    test("a colSpan-2 cell's max distributes across its columns (§17.4)", () {
      final r = _sizes(_el('t', const Style(display: Display.table), [
        _el('r0', const Style(display: Display.tableRow), [
          cellText('c0', 'abcdef', const LayoutBoxMetadata(colSpan: 2)),
        ]),
        _el('r1', const Style(display: Display.tableRow),
            [cellText('c1a', 'abc'), cellText('c1b', 'ab')]),
      ]));
      expect(r.maxContent, 60);
      expect(r.minContent, 60);
    });
  });

  group('computeIntrinsicSizes — text-indent (#392)', () {
    test(
        'pure-inline block, positive indent: max += indent, '
        'min = max(widest, indent + firstCluster)', () {
      final r = _sizes(_el('p', _indent(40), [_t('t', 'hello')]));
      expect(r.maxContent, 90);
      expect(r.minContent, 50);
    });

    test('first cluster narrower than widest: min uses restMin', () {
      final r = _sizes(_el('p', _indent(5), [_t('t', 'iW')]),
          _VariableShaper({'i': 4, 'W': 14}));
      expect(r.minContent, 18);
      expect(r.maxContent, 23);
    });

    test('negative indent (hanging): min and max clamp >= 0', () {
      final r = _sizes(_el('p', _indent(-16), [_t('t', 'a')]));
      expect(r.minContent, 0);
      expect(r.maxContent, 0);
    });

    test('percentage indent contributes 0 (indefinite basis)', () {
      final r = _sizes(_el(
          'p',
          const Style(display: Display.block, textIndent: Length.percent(50)),
          [_t('t', 'hello')]));
      expect(r.minContent, 50);
      expect(r.maxContent, 50);
    });

    test("mixed children: indent applies only to the doc's first inline run",
        () {
      final r = _sizes(_el('doc', _indent(25), [
        _t('t1', 'abc'),
        _el('b', _indent(0), [_t('tb', 'abcdefghij')]),
        _t('t2', 'de'),
      ]));
      expect(r.maxContent, 100);
      expect(r.minContent, 100);
    });

    test('text-indent inherits: a child block indents its own first line', () {
      final r = _sizes(_el('doc', _indent(25), [
        _t('t1', 'abc'),
        _el('b', _block, [_t('tb', 'abcdefghij')]),
      ]));
      expect(r.maxContent, 125);
      expect(r.minContent, 100);
    });

    test('first child is a real block: the doc-level indent affects nothing',
        () {
      ElementBox make(double? indent) =>
          _el('doc', indent == null ? _block : _indent(indent), [
            _el('b', _indent(0), [_t('tb', 'abc')]),
            _t('t2', 'de'),
          ]);
      final indented = _sizes(make(100));
      expect(indented, _sizes(make(null)));
      expect(indented.maxContent, 30);
      expect(indented.minContent, 30);
    });

    test('indent 0 is byte-identical to the no-indent equivalent', () {
      ElementBox make(bool withIndent) => _el('p',
          withIndent ? _indent(0) : _block, [_t('t1', 'abc'), _t('t2', 'de')]);
      final zero = _sizes(make(true));
      expect(zero, _sizes(make(false)));
      expect(zero.minContent, 30);
      expect(zero.maxContent, 50);
    });

    test('text-node consistency: max(firstCluster, restMin) === minContent',
        () {
      final r = _sizes(_el('p', _indent(0), [_t('t', 'hello')]));
      expect(r.minContent, 50);
      final c = computeIntrinsicContribution(cascadePass(_t('t', 'hello')),
          createMockShaper(10, 16), createIntrinsicSizesCache());
      expect(c.firstCluster > c.restMin ? c.firstCluster : c.restMin,
          c.minContent);
    });

    test(
        "restMin is the tail's widest cluster, not the whole-run widest "
        '(negative indent)', () {
      final r = _sizes(_el('p', _indent(-5), [_t('t', 'X a')]),
          _VariableShaper({'X': 30, ' ': 0, 'a': 4}));
      expect(r.minContent, 25);
      expect(r.maxContent, 29);
    });

    test(
        'inline-block first child of an indented run contributes its own '
        'width past the indent', () {
      final shaper = _VariableShaper({'X': 30, 'a': 4, 'b': 4});
      ElementBox make(double? indent) =>
          _el('p', indent == null ? _block : _indent(indent), [
            _el('lib', _indent(0, const Style(display: Display.inlineBlock)),
                [_t('libt', 'X')]),
            _t('tt', 'ab'),
          ]);
      expect(_sizes(make(null), shaper).minContent, 30);
      expect(_sizes(make(10), shaper).minContent, 40);
    });

    test(
        'warm cache short-circuits the subtree: a text node is shaped once '
        'across two calls', () {
      final counting = _CountingShaper(createMockShaper(10, 16));
      final cascaded = cascadePass(_el('p', _block, [_t('t', 'hello')]));
      final cache = createIntrinsicSizesCache();
      computeIntrinsicSizes(cascaded, counting, cache);
      expect(counting.calls, 1);
      computeIntrinsicSizes(cascaded, counting, cache);
      expect(counting.calls, 1);
    });

    test('inline-block consumer: max-content contribution >= indent + first',
        () {
      final r = _sizes(_el('p', _block, [
        _el('w', _indent(30, const Style(display: Display.inlineBlock)),
            [_t('t', 'hi there')]),
      ]));
      expect(r.maxContent, 110);
      expect(r.maxContent, greaterThanOrEqualTo(30 + 10));
    });
  });

  // TS P5-LWS Task 5: letter-/word-spacing reach intrinsic sizing through the
  // shaper's cluster advances / aggregates, with no code in the pass. The
  // Dart cascade + mock shaper do not yet thread spacing lengths, so the
  // flow-through is pinned with a shaper whose advances already include the
  // spacing (letter-spacing 4 -> 14px letters; word-spacing 6 -> 16px space).
  group('computeIntrinsicSizes — letter/word-spacing (P5-LWS Task 5)', () {
    test('min/max-content include letter-spacing (shaper aggregates)', () {
      final plain = _sizes(_el('p', _block, [_t('t', 'ab')]));
      final spaced = _sizes(_el('p', _block, [_t('t', 'ab')]),
          _VariableShaper({'a': 14, 'b': 14}));
      expect(plain.maxContent, 20);
      expect(plain.minContent, 20);
      expect(spaced.maxContent, plain.maxContent + 2 * 4);
      expect(spaced.minContent, plain.minContent + 2 * 4);
    });

    test('max-content includes word-spacing (the one space grows)', () {
      final plain = _sizes(_el('p', _block, [_t('t', 'a b')]));
      final spaced = _sizes(
          _el('p', _block, [_t('t', 'a b')]), _VariableShaper({' ': 16}));
      expect(plain.maxContent, 30);
      expect(spaced.maxContent, plain.maxContent + 6);
    });
  });

  group('computeIntrinsicSizes — text-transform (C1)', () {
    test('intrinsic sizes shape the DISPLAY (transformed) text', () {
      // Uppercase glyphs are twice as wide: the pass must shape "AA", not the
      // source "aa" (TS uses ß→SS; Dart's toUpperCase keeps ß).
      final shaper = _VariableShaper({'a': 10, 'A': 20});
      IntrinsicTextSize make(TextTransform tt) => _sizes(
          _el('p', _block, [
            _t('t', 'aa', Style(display: Display.inline, textTransform: tt)),
          ]),
          shaper);
      expect(make(TextTransform.none).maxContent, 20);
      expect(make(TextTransform.uppercase).maxContent, 40);
      expect(make(TextTransform.uppercase).minContent, 40);
    });

    test('textTransform: none is a no-op', () {
      expect(
          _sizes(_t(
              't',
              'hello',
              const Style(
                  display: Display.inline, textTransform: TextTransform.none))),
          _sizes(_t('t', 'hello')));
    });
  });
  group('computeBlockContainerIntrinsicSizes', () {
    test('measures an element as a block container whatever its display', () {
      // An anonymous table cell carries its ROW's style (display: table-row,
      // which the generic pass would size to zero).
      final cell = _el('anon', const Style(display: Display.tableRow),
          [_t('t1', 'abc'), _t('t2', 'de')]);
      final cascaded = cascadePass(cell) as ElementBox;
      final r = computeBlockContainerIntrinsicSizes(
          cascaded, createMockShaper(10, 16), createIntrinsicSizesCache());
      expect(r.minContent, 30);
      expect(r.maxContent, 50);
    });

    test('a definite px inline size is both min- and max-content', () {
      final r = _sizes(_el(
          'p',
          const Style(display: Display.block, inlineSize: Length.px(77)),
          [_t('t', 'hello world')]));
      expect(r.minContent, 77);
      expect(r.maxContent, 77);
    });
  });
}
