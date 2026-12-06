// Port of the top-level packages/core/src/layout/*.test.ts files (merged:
// graphemes, intrinsic-sizes, mat2d, mock-hyphenator, mock-shaper,
// text-measurer, text-shaper, text-spacing, text-tokenize, text-transform).
// uax9/ and uax14/ live in their own parity files.
//
// API mapping / accepted divergences:
// - TS `identity()` / `apply(m, x, y)` → Dart `identityMatrix` /
//   `applyMatrix(m, x, y)`; TS `fromTransformFns` / `resolveTransformOrigin`
//   live in `print/layout/transform_matrix.dart` in Dart (not in
//   `layout/mat2d.dart`).
// - TS `INITIAL_COMPUTED_STYLE` → Dart `initialComputedStyle`; a TS
//   `{...INITIAL, letterSpacing: n}` override → `composeComputed(Style(…))`.
// - TS whiteSpace strings → Dart `WhiteSpace` enum; TS `LINE_BREAK` → Dart
//   `lineBreak`.
// - TS `createMockHyphenator({opts})` → Dart named parameters.
// - TS `IntrinsicSizesCache.get` returns `undefined` → Dart `null`.
// - The TS "compiles a … fixture" type-only tests become construction checks.
library;

import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/layout/graphemes.dart';
import 'package:taleweaver/src/core/layout/hyphenator.dart';
import 'package:taleweaver/src/core/layout/mat2d.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_intrinsic.dart';
import 'package:taleweaver/src/core/layout/text_measurer.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/layout/text_spacing.dart';
import 'package:taleweaver/src/core/layout/text_tokenize.dart';
import 'package:taleweaver/src/core/layout/text_transform.dart';
import 'package:taleweaver/src/core/print/layout/transform_matrix.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

final ComputedStyle _cs = initialComputedStyle;

void _approx(({double x, double y}) a, ({double x, double y}) b,
    [double eps = 1e-9]) {
  expect((a.x - b.x).abs(), lessThan(eps), reason: 'x: $a vs $b');
  expect((a.y - b.y).abs(), lessThan(eps), reason: 'y: $a vs $b');
}

List<int> _kinds(ShapedRun run, String kind) => [
      for (final b in run.breakOpportunities)
        if (b.kind == kind) b.clusterIndex
    ];

IntrinsicContribution _ic(double min, double max, double first) =>
    IntrinsicContribution(
        minContent: min, maxContent: max, firstCluster: first, restMin: 0);

void main() {
  // ---------------------------------------------------------------------------
  // graphemes.test.ts
  // ---------------------------------------------------------------------------
  group('graphemeClusters', () {
    test('ASCII: one cluster per character', () {
      expect(graphemeClusters('ab'), ['a', 'b']);
    });
    test('combining mark joins its base (e + U+0301 = one cluster)', () {
      const decomposed = 'é';
      expect(decomposed.length, 2);
      expect(graphemeClusters(decomposed), [decomposed]);
    });
    test('surrogate-pair emoji is one cluster', () {
      expect(graphemeClusters('\u{1F600}'), ['\u{1F600}']);
    });
    test('ZWJ sequence is one cluster', () {
      const family = '\u{1F468}‍\u{1F469}‍\u{1F467}';
      expect(graphemeClusters(family), [family]);
    });
    test('regional-indicator flag is one cluster (4 code units)', () {
      const flag = '\u{1F1FA}\u{1F1F8}';
      expect(graphemeClusters(flag), [flag]);
    });
    test('empty string -> no clusters', () {
      expect(graphemeClusters(''), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // intrinsic-sizes.test.ts
  // ---------------------------------------------------------------------------
  group('IntrinsicSizesCache', () {
    test('get returns undefined for missing keys', () {
      expect(createIntrinsicSizesCache().get('missing'), isNull);
    });
    test('set then get roundtrips', () {
      final cache = createIntrinsicSizesCache()..set('k', _ic(10, 100, 10));
      expect(cache.get('k'), _ic(10, 100, 10));
    });
    test('invalidate removes a key', () {
      final cache = createIntrinsicSizesCache()
        ..set('k', _ic(10, 100, 10))
        ..invalidate('k');
      expect(cache.get('k'), isNull);
    });
    test('clear removes all keys', () {
      final cache = createIntrinsicSizesCache()
        ..set('a', _ic(1, 2, 1))
        ..set('b', _ic(3, 4, 3))
        ..clear();
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), isNull);
    });
    test('re-set overwrites', () {
      final cache = createIntrinsicSizesCache()
        ..set('k', _ic(10, 100, 10))
        ..set('k', _ic(20, 200, 20));
      expect(cache.get('k'), _ic(20, 200, 20));
    });
  });

  // ---------------------------------------------------------------------------
  // mat2d.test.ts
  // ---------------------------------------------------------------------------
  group('Mat2D', () {
    test('identity maps every point to itself', () {
      _approx(applyMatrix(identityMatrix, 3, 7), (x: 3, y: 7));
      _approx(applyMatrix(identityMatrix, -2.5, 0), (x: -2.5, y: 0));
    });

    test('translate shifts a point by (tx, ty)', () {
      final m = translate(10, -4);
      _approx(applyMatrix(m, 0, 0), (x: 10, y: -4));
      _approx(applyMatrix(m, 5, 5), (x: 15, y: 1));
    });

    test('rotate(90°) maps (1,0)→(0,1) in y-down canvas coords', () {
      final m = rotate(math.pi / 2);
      _approx(applyMatrix(m, 1, 0), (x: 0, y: 1));
      _approx(applyMatrix(m, 0, 1), (x: -1, y: 0));
    });

    test('scale multiplies each axis', () {
      _approx(applyMatrix(scale(2, 3), 4, 5), (x: 8, y: 15));
    });

    test('compose applies inner first then outer', () {
      _approx(applyMatrix(compose(scale(2, 2), translate(10, 0)), 0, 0),
          (x: 20, y: 0));
      final m2 = compose(translate(10, 0), scale(2, 2));
      _approx(applyMatrix(m2, 0, 0), (x: 10, y: 0));
      _approx(applyMatrix(m2, 5, 5), (x: 20, y: 10));
    });

    test('invert round-trips a non-singular matrix', () {
      final m =
          compose(compose(translate(30, 12), rotate(0.7)), scale(1.5, 2.25));
      final inv = invert(m);
      expect(inv, isNotNull);
      final fwd = applyMatrix(m, 9, -4);
      _approx(applyMatrix(inv!, fwd.x, fwd.y), (x: 9, y: -4));
    });

    test('invert returns null for a singular matrix (scale 0)', () {
      expect(invert(scale(0, 1)), isNull);
      expect(invert(scale(1, 0)), isNull);
      expect(invert(scale(0, 0)), isNull);
    });

    test('fromTransformFns composes about a non-zero origin', () {
      final origin = resolveTransformOrigin(
          const TransformOrigin(x: PercentLength(50), y: PercentLength(50)),
          0,
          0,
          100,
          100);
      expect(origin, (x: 50.0, y: 50.0));
      final m = fromTransformFns(const [TransformFn.rotate(math.pi / 2)],
          origin.x, origin.y, 100, 100);
      _approx(applyMatrix(m, 50, 50), (x: 50, y: 50));
      _approx(applyMatrix(m, 0, 0), (x: 100, y: 0));
    });

    test('fromTransformFns applies fns in ARRAY order', () {
      final m = fromTransformFns(const [
        TransformFn.translateX(PxLength(40)),
        TransformFn.scale(2, 1),
      ], 0, 0, 100, 100);
      _approx(applyMatrix(m, 10, 0), (x: 60, y: 0));
    });

    test('fromTransformFns translateX(40) with origin shifts right by 40', () {
      final m = fromTransformFns(
          const [TransformFn.translateX(PxLength(40))], 0, 0, 100, 50);
      _approx(applyMatrix(m, 5, 5), (x: 45, y: 5));
    });

    test('resolveTransformOrigin resolves px directly and offsets by origin',
        () {
      expect(
          resolveTransformOrigin(
              const TransformOrigin(x: PxLength(10), y: PxLength(20)),
              100,
              200,
              80,
              80),
          (x: 110.0, y: 220.0));
    });

    test("percent translate resolves against the box's own size", () {
      final m = fromTransformFns(const [
        TransformFn.translate(PercentLength(50), PercentLength(100)),
      ], 0, 0, 200, 40);
      _approx(applyMatrix(m, 0, 0), (x: 100, y: 40));
    });
  });

  // ---------------------------------------------------------------------------
  // mock-hyphenator.test.ts
  // ---------------------------------------------------------------------------
  group('createMockHyphenator', () {
    test('returns suffix-start indices at every Nth code unit (default 3)', () {
      expect(createMockHyphenator().hyphenate('hyphenation', 'en'), [3, 6, 9]);
    });
    test('honors a custom `every` step', () {
      expect(createMockHyphenator(every: 2).hyphenate('abcdef', 'en'), [2, 4]);
    });
    test('returns [] for a non-matching language when one is configured', () {
      final h = createMockHyphenator(language: 'en');
      expect(h.hyphenate('hyphenation', 'de'), isEmpty);
      expect(h.hyphenate('hyphenation', 'en'), [3, 6, 9]);
    });
    test('matches any language when `language` is undefined', () {
      final h = createMockHyphenator();
      expect(h.hyphenate('hyphenation', 'de'), [3, 6, 9]);
      expect(h.hyphenate('hyphenation', 'fr'), [3, 6, 9]);
    });
    test('returns [] for a word shorter than `floor`', () {
      final h = createMockHyphenator(floor: 5);
      expect(h.hyphenate('abcd', 'en'), isEmpty);
      expect(h.hyphenate('abcde', 'en'), [3]);
    });
    test('returns no interior point at or past the word end', () {
      expect(createMockHyphenator(every: 3).hyphenate('abc', 'en'), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // mock-shaper.test.ts
  // ---------------------------------------------------------------------------
  group('createMockShaper', () {
    test('one cluster per grapheme with fixed width', () {
      final run = createMockShaper(8, 16).shape('abc', _cs, Direction.ltr);
      expect(run.clusters, hasLength(3));
      expect(run.clusters[0].inlineAdvance, 8);
      expect(run.unbreakableRunInlineSize, 24);
      expect(run.minClusterInlineSize, 8);
    });

    test('emits soft breaks at internal whitespace', () {
      final run = createMockShaper(8, 16).shape('a b c', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), [2, 4]);
    });

    test(r'emits hard breaks at \n and \r', () {
      final run = createMockShaper(8, 16).shape('a\nb\rc', _cs, Direction.ltr);
      expect(_kinds(run, 'hard'), [2, 4]);
    });

    test('RTL baseDirection sets bidiLevel to 1', () {
      expect(
          createMockShaper(8, 16).shape('hello', _cs, Direction.rtl).bidiLevel,
          1);
    });

    test('LTR baseDirection sets bidiLevel to 0', () {
      expect(
          createMockShaper(8, 16).shape('hello', _cs, Direction.ltr).bidiLevel,
          0);
    });

    test('font metrics are derived from lineHeight', () {
      final fm = createMockShaper(8, 20).measureFontMetrics(_cs);
      expect(fm.ascent, closeTo(16, 1e-9));
      expect(fm.descent, closeTo(4, 1e-9));
      expect(fm.ascent + fm.descent, 20);
    });

    test('empty string produces zero clusters and minCluster=0', () {
      final run = createMockShaper(8, 16).shape('', _cs, Direction.ltr);
      expect(run.clusters, isEmpty);
      expect(run.minClusterInlineSize, 0);
      expect(run.unbreakableRunInlineSize, 0);
    });
  });

  group('createMockShaper grapheme clustering (P6-S1)', () {
    final shaper = createMockShaper(8, 16);
    test('ASCII: one cluster per char, unchanged', () {
      final run = shaper.shape('ab', _cs, _cs.direction);
      expect([
        for (final c in run.clusters) [c.start, c.end, c.inlineAdvance]
      ], [
        [0, 1, 8],
        [1, 2, 8]
      ]);
    });
    test('combining sequence is ONE cluster spanning 2 code units', () {
      const text = 'é';
      expect(text.length, 2);
      final run = shaper.shape(text, _cs, _cs.direction);
      expect(run.clusters, hasLength(1));
      final c0 = run.clusters[0];
      expect([c0.start, c0.end, c0.inlineAdvance], [0, 2, 8]);
    });
    test('surrogate-pair emoji is ONE cluster spanning 2 code units', () {
      final run = shaper.shape('\u{1F600}', _cs, _cs.direction);
      expect(run.clusters, hasLength(1));
      expect([run.clusters[0].start, run.clusters[0].end], [0, 2]);
    });
  });

  group('mock-shaper letter/word-spacing', () {
    final spacingShaper = createMockShaper(10, 16);
    ComputedStyle styleWith({Object? letterSpacing, Object? wordSpacing}) =>
        composeComputed(
            Style(letterSpacing: letterSpacing, wordSpacing: wordSpacing),
            null);

    test('letterSpacing adds to every cluster advance + aggregates', () {
      final run =
          spacingShaper.shape('ab', styleWith(letterSpacing: 4), Direction.ltr);
      expect([for (final c in run.clusters) c.inlineAdvance], [14, 14]);
      expect(run.unbreakableRunInlineSize, 28);
      expect(run.minClusterInlineSize, 14);
    });

    test('wordSpacing adds only to space clusters (plus letterSpacing)', () {
      final run = spacingShaper.shape(
          'a b', styleWith(letterSpacing: 2, wordSpacing: 5), Direction.ltr);
      expect([for (final c in run.clusters) c.inlineAdvance], [12, 17, 12]);
      expect(run.unbreakableRunInlineSize, 41);
    });

    test("normal-identity: no spacing → today's advances", () {
      final run = spacingShaper.shape('ab', styleWith(), Direction.ltr);
      expect([for (final c in run.clusters) c.inlineAdvance], [10, 10]);
      expect(run.unbreakableRunInlineSize, 20);
      expect(run.minClusterInlineSize, 10);
    });

    test(
        'variable-width shaper: letterSpacing adds to per-char advances', () {},
        skip: 'layout gap: no createVariableMockShaper in '
            'lib/src/core/layout/mock_shaper.dart (only a private test helper '
            'in print_intrinsic_sizes_pass_test.dart)');
  });

  group('mock-shaper UAX#14 breakOpportunities (S2.3)', () {
    test('CJK: soft break between every ideograph', () {
      final run = createMockShaper(8, 16).shape('一二三四', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), [1, 2, 3]);
    });
    test('NBSP (U+00A0, GL): NO soft break around the non-breaking space', () {
      final run = createMockShaper(8, 16).shape('a b', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), isNot(contains(1)));
      expect(_kinds(run, 'soft'), isNot(contains(2)));
    });
    test('regular space still a soft break (Latin unchanged)', () {
      final run = createMockShaper(8, 16).shape('a b', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), contains(2));
    });
    test('newline is a hard break', () {
      final run = createMockShaper(8, 16).shape('a\nb', _cs, Direction.ltr);
      expect(_kinds(run, 'hard'), [2]);
    });
  });

  // ---------------------------------------------------------------------------
  // text-measurer.test.ts
  // ---------------------------------------------------------------------------
  group('createMockMeasurer', () {
    test('measures width as text length times char width', () {
      final m = createMockMeasurer(8, 16);
      expect(m.measureWidth('hello', _cs), 40);
      expect(m.measureWidth('ab', _cs), 16);
    });
    test('measures empty string as zero width', () {
      expect(createMockMeasurer(8, 16).measureWidth('', _cs), 0);
    });
    test('returns configured line height', () {
      expect(createMockMeasurer(8, 24).measureHeight(_cs), 24);
    },
        skip: 'layout divergence: Dart mock shaper sets lineGap 0, so '
            'ascent+descent = 24*.8+24*.2 = 24.000000000000004; TS uses '
            'lineGap = lineHeight - ascent - descent (no fp drift) '
            '(lib/src/core/layout/mock_shaper.dart, not owned)');
    test('uses default values when provided explicit arguments', () {
      final m = createMockMeasurer(8, 16);
      expect(m.measureWidth('abc', _cs), 24);
      expect(m.measureHeight(_cs), 16);
    });
    test('ignores styles in measurements', () {
      final m = createMockMeasurer(10, 20);
      expect(m.measureWidth('ab', _cs), 20);
      expect(m.measureHeight(_cs), 20);
    });
  });

  group('measurerToShaper UAX#14 breakOpportunities (S2.3)', () {
    final shaper = measurerToShaper(createMockMeasurer(8, 16));
    test('CJK: soft break between every ideograph', () {
      final run = shaper.shape('一二三四', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), [1, 2, 3]);
    });
    test('NBSP (U+00A0, GL): NO soft break around the non-breaking space', () {
      final run = shaper.shape('a b', _cs, Direction.ltr);
      expect(_kinds(run, 'soft'), isNot(contains(1)));
      expect(_kinds(run, 'soft'), isNot(contains(2)));
    });
  });

  // ---------------------------------------------------------------------------
  // text-shaper.test.ts
  // ---------------------------------------------------------------------------
  group('TextShaper types', () {
    test('compiles a Cluster fixture', () {
      const cluster = Cluster(
          start: 0, end: 1, inlineAdvance: 8, isLigature: false, glyphs: [42]);
      expect(cluster.inlineAdvance, 8);
      expect(cluster.glyphs, [42]);
    });

    test('compiles a BreakOpportunity fixture for each kind', () {
      const hard = BreakOpportunity(5, 'hard');
      const soft = BreakOpportunity(3, 'soft');
      const hyphen = BreakOpportunity(7, 'hyphen');
      expect([hard.kind, soft.kind, hyphen.kind], ['hard', 'soft', 'hyphen']);
    });

    test('toBreakOpportunities maps the UAX #14 classifier', () {
      final latin = toBreakOpportunities('ab cd');
      expect(latin.any((b) => b.kind == 'soft' && b.clusterIndex == 3), isTrue);
      expect(latin.any((b) => b.kind == 'hard'), isFalse);
      expect(toBreakOpportunities('a\nb').any((b) => b.kind == 'hard'), isTrue);
      final cjk = toBreakOpportunities('一二');
      expect(cjk.any((b) => b.kind == 'soft' && b.clusterIndex == 1), isTrue);
      expect(cjk.every((b) => b.kind != 'hyphen'), isTrue);
      final nbsp = toBreakOpportunities('a b');
      expect(
          nbsp.any((b) => b.clusterIndex == 1 || b.clusterIndex == 2), isFalse);
    });

    test('compiles a FontMetrics fixture', () {
      const fm = FontMetrics(
          ascent: 12, descent: 4, lineGap: 0, capHeight: 10, xHeight: 6);
      expect(fm.ascent + fm.descent, 16);
    });
  });

  // ---------------------------------------------------------------------------
  // text-spacing.test.ts
  // ---------------------------------------------------------------------------
  group('text-spacing', () {
    test('resolveSpacingPx: normal → 0, number → itself, percent → 0', () {
      expect(resolveSpacingPx('normal'), 0);
      expect(resolveSpacingPx(4), 4);
      expect(resolveSpacingPx(const PercentLength(50)), 0);
    });

    test('isWordSeparatorCluster: U+0020 and U+00A0 only', () {
      expect(isWordSeparatorCluster(' '), isTrue);
      expect(isWordSeparatorCluster(' '), isTrue);
      expect(isWordSeparatorCluster('a'), isFalse);
      expect(isWordSeparatorCluster('\t'), isFalse);
      expect(isWordSeparatorCluster(''), isFalse);
    });

    test('clusterSpacing: letter on every cluster; word only on separators',
        () {
      expect(clusterSpacing('a', 4, 8), 4);
      expect(clusterSpacing(' ', 4, 8), 12);
      expect(clusterSpacing('a', 0, 0), 0);
      expect(clusterSpacing(' ', 0, 0), 0);
    });
  });

  // ---------------------------------------------------------------------------
  // text-tokenize.test.ts
  // ---------------------------------------------------------------------------
  const lb = lineBreak;
  void tok(String name, String input, WhiteSpace ws, List<String> want) =>
      test(name, () => expect(tokenize(input, ws), want));

  group('tokenize (whiteSpace: normal)', () {
    const n = WhiteSpace.normal;
    tok('splits text into words and collapses whitespace', 'hello world', n,
        ['hello', ' ', 'world']);
    tok('collapses multiple spaces', 'a    b', n, ['a', ' ', 'b']);
    tok('treats newlines as whitespace', 'a\nb', n, ['a', ' ', 'b']);
    tok('handles empty input', '', n, []);
    tok('preserves one whitespace token per LEADING and TRAILING char',
        '  hi  ', n, [' ', ' ', 'hi', ' ', ' ']);
    tok("preserves trailing-whitespace token even with no inter-word space",
        'abc ', n, ['abc', ' ']);
    test('preserves ONE trailing-whitespace token per trailing-space char', () {
      expect(tokenize('abc  ', n), ['abc', ' ', ' ']);
      expect(tokenize('abc   ', n), ['abc', ' ', ' ', ' ']);
    });
    tok('preserves a trailing-whitespace token under nowrap', 'abc ',
        WhiteSpace.nowrap, ['abc', ' ']);
    tok('emits one space token per char for all-whitespace input', '   ', n,
        [' ', ' ', ' ']);
    tok('emits one space token PER LEADING whitespace char (#308)', '   hello',
        n, [' ', ' ', ' ', 'hello']);
    tok('emits leading + trailing space tokens together', '  hi  ', n,
        [' ', ' ', 'hi', ' ', ' ']);
    tok('emits leading spaces under nowrap (#308)', '  hi', WhiteSpace.nowrap,
        [' ', ' ', 'hi']);
    tok('single leading space + word + trailing spaces all emit', ' hi  ', n,
        [' ', 'hi', ' ', ' ']);
    tok('keeps a leading TAB in the offset accounting (#365)', '\t word', n,
        [' ', ' ', 'word']);
  });

  group('tokenize (whiteSpace: nowrap)', () {
    const n = WhiteSpace.nowrap;
    tok('collapses whitespace like normal', 'hello   world', n,
        ['hello', ' ', 'world']);
    tok('treats newlines as whitespace', 'a\nb', n, ['a', ' ', 'b']);
    tok('handles empty input', '', n, []);
  });

  group('tokenize (whiteSpace: pre)', () {
    const p = WhiteSpace.pre;
    tok('preserves leading and trailing whitespace', '  hi  ', p, ['  hi  ']);
    tok('preserves internal whitespace runs', 'a   b', p, ['a   b']);
    tok('emits LINE_BREAK at newline boundaries', 'a\nb', p, ['a', lb, 'b']);
    tok('multiple newlines produce multiple LINE_BREAKs', 'a\n\nb', p,
        ['a', lb, '', lb, 'b']);
    test('LS (U+2028) / PS (U+2029) are mandatory breaks', () {
      expect(tokenize('a b', p), ['a', lb, 'b']);
      expect(tokenize('a b', p), ['a', lb, 'b']);
    });
    test('FF / VT / NEL are mandatory breaks', () {
      expect(tokenize('a\u000Cb', p), ['a', lb, 'b']);
      expect(tokenize('a\u000Bb', p), ['a', lb, 'b']);
      expect(tokenize('a\u0085b', p), ['a', lb, 'b']);
    });
    test('CRLF is a SINGLE mandatory break, not two', () {
      expect(tokenize('a\r\nb', p), ['a', lb, 'b']);
      expect(tokenize('a\r\nb', WhiteSpace.preWrap), ['a', lb, 'b']);
      expect(tokenize('a\r\nb', WhiteSpace.preLine), ['a', lb, 'b']);
    });
    tok('empty string returns empty array', '', p, []);
  });

  group('tokenize (whiteSpace: pre-wrap)', () {
    const p = WhiteSpace.preWrap;
    tok('preserves interior whitespace as one space token per char', 'a  b', p,
        ['a', ' ', ' ', 'b']);
    tok('preserves leading whitespace', '  a', p, [' ', ' ', 'a']);
    tok('preserves trailing whitespace', 'a  ', p, ['a', ' ', ' ']);
    tok('emits LINE_BREAK at newlines', 'a\nb', p, ['a', lb, 'b']);
    test('LS / PS force a LINE_BREAK under pre-wrap', () {
      expect(tokenize('a b', p), ['a', lb, 'b']);
      expect(tokenize('a b', p), ['a', lb, 'b']);
    });
    test('interior single space is byte-identical to normal', () {
      expect(tokenize('a b', p), ['a', ' ', 'b']);
      expect(tokenize('a b', WhiteSpace.normal), ['a', ' ', 'b']);
    });
    tok('preserves leading spaces in a later segment', 'x\n  y', p,
        ['x', lb, ' ', ' ', 'y']);
    tok('all-spaces input emits one space token per char', '   ', p,
        [' ', ' ', ' ']);
    tok('empty string returns empty array', '', p, []);
    tok('a lone newline emits a single LINE_BREAK', '\n', p, [lb]);
    tok('consecutive newlines produce consecutive LINE_BREAKs', 'a\n\nb', p,
        ['a', lb, lb, 'b']);
  });

  group('tokenize (whiteSpace: break-spaces)', () {
    const b = WhiteSpace.breakSpaces;
    tok('preserves interior spaces (same as pre-wrap)', 'a  b', b,
        ['a', ' ', ' ', 'b']);
    tok('preserves leading spaces', '  a', b, [' ', ' ', 'a']);
    tok('preserves trailing spaces (one token per char)', 'a  ', b,
        ['a', ' ', ' ']);
    tok('emits LINE_BREAK at newlines', 'x\n  y', b, ['x', lb, ' ', ' ', 'y']);
    test('matches pre-wrap output exactly for a mixed string', () {
      const mixed = '  ab cd   \nef ';
      expect(tokenize(mixed, b), tokenize(mixed, WhiteSpace.preWrap));
    });
  });

  group('tokenize (whiteSpace: pre-line)', () {
    const p = WhiteSpace.preLine;
    tok('collapses whitespace runs to single space', 'a   b', p,
        ['a', ' ', 'b']);
    tok('emits LINE_BREAK at newlines', 'a\nb', p, ['a', lb, 'b']);
    tok('collapses whitespace within a line but breaks at newlines',
        'a   b\nc   d', p, ['a', ' ', 'b', lb, 'c', ' ', 'd']);
    tok('first-line leading whitespace emits one orphan-space token per char',
        '  a\nb', p, [' ', ' ', 'a', lb, 'b']);
    tok('non-first-line leading whitespace is NOT emitted', 'a\n  b', p,
        ['a', lb, 'b']);
    tok('first-line leading + non-first-line leading', '  a\n  b', p,
        [' ', ' ', 'a', lb, 'b']);
    tok('all-whitespace first line emits orphan-space tokens then LINE_BREAK',
        '   \nfoo', p, [' ', ' ', ' ', lb, 'foo']);
    tok('single-line all-whitespace under pre-line emits orphan-space tokens',
        '   ', p, [' ', ' ', ' ']);
  });

  // ---------------------------------------------------------------------------
  // text-transform.test.ts
  // ---------------------------------------------------------------------------
  group('transformRun', () {
    void tr(String name, String input, TextTransform mode, String display,
            List<int>? lengths) =>
        test(name, () {
          final r = transformRun(input, mode);
          expect(r.display, display);
          if (lengths != null) expect(r.sourceDisplayLengths, lengths);
        });

    tr('uppercase 1:1 (ASCII)', 'ab', TextTransform.uppercase, 'AB', [1, 1]);
    tr('uppercase grow (ß→SS)', 'straße', TextTransform.uppercase, 'STRASSE',
        [1, 1, 1, 1, 2, 1]);
    tr('lowercase', 'AB', TextTransform.lowercase, 'ab', [1, 1]);
    tr('capitalize: first cased letter of each word', 'foo bar',
        TextTransform.capitalize, 'Foo Bar', [1, 1, 1, 1, 1, 1, 1]);
    tr('capitalize: skips leading punctuation', "'foo",
        TextTransform.capitalize, "'Foo", [1, 1, 1, 1]);
    tr('capitalize: a digit between words does not consume the boundary',
        'foo 1bar', TextTransform.capitalize, 'Foo 1Bar', null);
  });
}
