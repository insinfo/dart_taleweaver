// Port of `packages/print/src/layout/section-page-config.test.ts` and
// `section-column-config.test.ts`, exercised through the attrs-based
// resolvers (the Dart section blocks carry their overrides as open-schema
// attrs; the TS metadata keys map 1:1: pageInlineSize → width, blockStart →
// top, inlineStart → left, …).
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/section_column_config.dart';
import 'package:taleweaver/src/core/print/layout/section_page_config.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

const _docWide = PrintLayoutConfig(
  pageSize: PrintPageSize(600, 800),
  margins: PrintPageMargins(top: 60, bottom: 60, left: 72, right: 72),
  pageGap: 20,
);

PrintLayoutConfig _page(Map<String, dynamic> attrs,
        [PrintLayoutConfig base = _docWide]) =>
    resolveSectionPageConfigFromAttrs(base, attrs);

Matcher _samePage(PrintLayoutConfig expected) => predicate<PrintLayoutConfig>(
    (c) => pageConfigsEqual(c, expected), 'deep-equals the page config');

List<double> _margins(PrintLayoutConfig c) =>
    [c.margins.top, c.margins.bottom, c.margins.left, c.margins.right];

const _docDefault =
    ColumnConfig(columnCount: 2, columnGap: 48, columnRule: null);
const _rule1 = ColumnRule(width: 1, style: BorderStyle.solid, color: '#000000');
const _docWithRule =
    ColumnConfig(columnCount: 2, columnGap: 48, columnRule: _rule1);

ColumnConfig _cols(ColumnConfig base, Map<String, dynamic> attrs) =>
    resolveColumnConfigFromAttrs(base, attrs);

void main() {
  group('resolveSectionPageConfig', () {
    test('null metadata → docWide', () {
      expect(resolveSectionPageConfig(_docWide, null), _samePage(_docWide));
    });

    test('empty attrs → docWide', () {
      expect(_page({}), _samePage(_docWide));
    });

    test('a valid pageBlockSize override applies; other fields unchanged', () {
      final c = _page({'pageBlockSize': 1000});
      expect(c.pageSize.height, 1000);
      expect(c.pageSize.width, 600);
      expect(c.pageGap, 20);
      expect(_margins(c), _margins(_docWide));
    });

    test('a valid pageInlineSize override applies', () {
      final c = _page({'pageInlineSize': 720});
      expect(c.pageSize.width, 720);
      expect(c.pageSize.height, 800);
    });

    test('negative / zero / NaN / Infinity / non-number sizes are ignored', () {
      for (final attrs in <Map<String, dynamic>>[
        {'pageBlockSize': -50},
        {'pageInlineSize': -1},
        {'pageBlockSize': 0},
        {'pageInlineSize': 0},
        {'pageBlockSize': double.nan},
        {'pageInlineSize': double.infinity},
        {'pageBlockSize': '1000'},
        {'pageInlineSize': <String, dynamic>{}},
      ]) {
        expect(_page(attrs), _samePage(_docWide), reason: '$attrs');
      }
    });

    test('pageGap 0 is accepted (>= 0)', () {
      expect(_page({'pageGap': 0}).pageGap, 0);
    });

    test('negative / NaN pageGap → docWide', () {
      expect(_page({'pageGap': -5}), _samePage(_docWide));
      expect(_page({'pageGap': double.nan}), _samePage(_docWide));
    });

    test('partial pageMargins merge: only inlineStart overridden', () {
      final c = _page({
        'pageMargins': {'inlineStart': 100}
      });
      expect(_margins(c), [60, 60, 100, 72]);
    });

    test('pageMargins 0 values are accepted (>= 0)', () {
      final c = _page({
        'pageMargins': {'blockStart': 0, 'inlineEnd': 0}
      });
      expect(_margins(c), [0, 60, 72, 0]);
    });

    test('invalid pageMargins entries are ignored individually', () {
      final c = _page({
        'pageMargins': {
          'blockStart': -10,
          'blockEnd': double.nan,
          'inlineStart': 'x',
          'inlineEnd': 99,
        }
      });
      expect(_margins(c), [60, 60, 72, 99]);
    });

    test('non-object pageMargins → docWide margins kept', () {
      expect(_page({'pageMargins': 5}), _samePage(_docWide));
      expect(_page({'pageMargins': 'x'}), _samePage(_docWide));
      expect(_page({'pageMargins': null}), _samePage(_docWide));
    });

    test('content block-size <= 0 (huge margins) → full docWide fallback', () {
      expect(
          _page({
            'pageMargins': {'blockStart': 500, 'blockEnd': 500}
          }),
          _samePage(_docWide));
    });

    test('content block-size <= 0 via a tiny pageBlockSize → fallback', () {
      expect(_page({'pageBlockSize': 50}), _samePage(_docWide));
    });

    test('content block-size exactly 0 → fallback (strictly positive)', () {
      expect(_page({'pageBlockSize': 120}), _samePage(_docWide));
    });

    test('content inline-size <= 0 (huge inline margins) → fallback', () {
      expect(
          _page({
            'pageInlineSize': 100,
            'pageMargins': {'inlineStart': 60, 'inlineEnd': 60},
          }),
          _samePage(_docWide));
    });

    test('does not mutate the input docWide', () {
      const before = PrintLayoutConfig(
        pageSize: PrintPageSize(600, 800),
        margins: PrintPageMargins(top: 60, bottom: 60, left: 72, right: 72),
        pageGap: 20,
      );
      final docWide = PrintLayoutConfig(
        pageSize: PrintPageSize(600, 800),
        margins: PrintPageMargins(top: 60, bottom: 60, left: 72, right: 72),
        pageGap: 20,
      );
      _page({
        'pageBlockSize': 1000,
        'pageMargins': {'inlineStart': 1}
      }, docWide);
      expect(docWide, _samePage(before));
    });

    test('combined valid overrides (size + margins + gap) all apply', () {
      final c = _page({
        'pageBlockSize': 1000,
        'pageInlineSize': 700,
        'pageGap': 40,
        'pageMargins': {'blockStart': 50, 'inlineStart': 80},
      });
      expect(
          c,
          _samePage(const PrintLayoutConfig(
            pageSize: PrintPageSize(700, 1000),
            margins: PrintPageMargins(top: 50, bottom: 60, left: 80, right: 72),
            pageGap: 40,
          )));
    });
  });

  group('resolveColumnConfig', () {
    test('null metadata / empty attrs → docDefault', () {
      expect(
          columnConfigsEqual(
              resolveColumnConfig(_docDefault, null), _docDefault),
          isTrue);
      expect(columnConfigsEqual(_cols(_docDefault, {}), _docDefault), isTrue);
    });

    test('a valid columnCount override applies; other fields from default', () {
      final c = _cols(defaultColumnConfig, {'columnCount': 3});
      expect(c.columnCount, 3);
      expect(c.columnGap, defaultColumnConfig.columnGap);
      expect(c.columnRule, defaultColumnConfig.columnRule);
    });

    test('columnCount 1 is a valid override', () {
      expect(_cols(_docDefault, {'columnCount': 1}).columnCount, 1);
    });

    test('a fractional columnCount is floored (2.9 → 2)', () {
      expect(_cols(defaultColumnConfig, {'columnCount': 2.9}).columnCount, 2);
    });

    test('a fractional columnCount below 1 → docDefault (0.5)', () {
      expect(_cols(_docDefault, {'columnCount': 0.5}).columnCount, 2);
    });

    test('zero / negative / NaN / Infinity / string columnCount → docDefault',
        () {
      for (final v in <Object>[0, -3, double.nan, double.infinity, '2']) {
        expect(_cols(_docDefault, {'columnCount': v}).columnCount, 2,
            reason: '$v');
      }
    });

    test('a valid columnGap override applies; 0 is accepted', () {
      expect(_cols(_docDefault, {'columnGap': 24}).columnGap, 24);
      expect(_cols(_docDefault, {'columnGap': 0}).columnGap, 0);
    });

    test('negative / NaN / Infinity / string columnGap → docDefault', () {
      for (final v in <Object>[-5, double.nan, double.infinity, '24']) {
        expect(_cols(_docDefault, {'columnGap': v}).columnGap, 48,
            reason: '$v');
      }
    });

    test('a valid columnRule override applies (width 0 accepted)', () {
      expect(
          _cols(_docDefault, {
            'columnRule': {'width': 2, 'style': 'solid', 'color': '#ff0000'}
          }).columnRule,
          const ColumnRule(
              width: 2, style: BorderStyle.solid, color: '#ff0000'));
      expect(
          _cols(_docDefault, {
            'columnRule': {'width': 0, 'style': 'solid', 'color': '#000000'}
          }).columnRule,
          const ColumnRule(
              width: 0, style: BorderStyle.solid, color: '#000000'));
    });

    test('explicit null columnRule is accepted (no line)', () {
      expect(_cols(_docWithRule, {'columnRule': null}).columnRule, isNull);
    });

    test("a non-object columnRule → docDefault's rule", () {
      expect(_cols(_docWithRule, {'columnRule': 5}).columnRule, _rule1);
      expect(_cols(_docWithRule, {'columnRule': 'solid'}).columnRule, _rule1);
    });

    test("a columnRule with missing / invalid fields → docDefault's rule", () {
      for (final rule in <Map<String, Object>>[
        {'width': -1, 'style': 'solid', 'color': '#000000'},
        {'width': 1, 'style': 'groovy', 'color': '#000000'},
        {'width': 1, 'style': 'solid', 'color': 42},
      ]) {
        expect(_cols(_docWithRule, {'columnRule': rule}).columnRule, _rule1,
            reason: '$rule');
      }
    });

    test('combined valid overrides all apply together', () {
      final c = _cols(defaultColumnConfig, {
        'columnCount': 3,
        'columnGap': 30,
        'columnRule': {'width': 1, 'style': 'dotted', 'color': '#333333'},
      });
      expect(
          columnConfigsEqual(
              c,
              const ColumnConfig(
                  columnCount: 3,
                  columnGap: 30,
                  columnRule: ColumnRule(
                      width: 1, style: BorderStyle.dotted, color: '#333333'))),
          isTrue);
    });

    test('does not mutate the input docDefault', () {
      final base =
          ColumnConfig(columnCount: 2, columnGap: 48, columnRule: _rule1);
      _cols(base, {'columnCount': 4, 'columnGap': 12});
      expect(base.columnCount, 2);
      expect(base.columnGap, 48);
      expect(base.columnRule, _rule1);
    });
  });
}
