// Port of packages/print/src/layout/resolve-page-fields.test.ts.
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/collect_page_fields.dart';
import 'package:taleweaver/src/core/print/layout/page_of_field_target.dart';
import 'package:taleweaver/src/core/print/layout/resolve_page_fields.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:test/test.dart';

// charWidth 8 -> "ab" = 16px.
final _measure = fieldMeasurerFromShaper(createMockShaper(8, 16));
final _cs = initialComputedStyle;

FieldSpec _spec(String fieldType,
        [String embedKey = 'h/inline/0', String numberStyle = 'decimal']) =>
    FieldSpec(
      fieldType: fieldType,
      embedKey: embedKey,
      host: 'template',
      hostBlockId: const BlockId('h'),
      numberStyle: numberStyle,
      computedStyle: _cs,
    );

FieldSpec _crossRef(
        {String target = 'tgt',
        String numberStyle = 'decimal',
        String key = 'blk/inline/0'}) =>
    FieldSpec(
      fieldType: crossRefPageFieldType,
      embedKey: key,
      host: 'main',
      hostBlockId: const BlockId('blk'),
      targetId: BlockId(target),
      numberStyle: numberStyle,
      computedStyle: _cs,
    );

ResolvedPageFields _resolve(int pages, List<FieldSpec> specs,
        {Map<String, ({int first, int last})> spans = const {},
        BlockParentLookup? parentOf}) =>
    resolvePageFields(
      plan: MapPageSpanIndex(spans),
      totalPages: pages,
      fieldSpecs: specs,
      measureWidth: _measure,
      parentOf: parentOf,
    );

void main() {
  group('resolvePageFields (F-1 resolution)', () {
    test('resolves page-count to the total page count, keyed by embedKey', () {
      expect(_resolve(3, [_spec('page-count')]).globalFieldValues['h/inline/0'],
          '3');
    });

    test('page-number specs get no global value', () {
      expect(
          _resolve(5, [_spec('page-number')])
              .globalFieldValues
              .containsKey('h/inline/0'),
          isFalse);
    });

    test('reports the max value width per field', () {
      expect(
          _resolve(42, [_spec('page-count')]).maxValueWidthByKey['h/inline/0'],
          16);
    });

    test("page-number's widest decimal value is the last page", () {
      expect(
          _resolve(12, [_spec('page-number')]).maxValueWidthByKey['h/inline/0'],
          _measure('12', _cs));
    });

    test("page-number's widest roman value can be mid-sequence", () {
      expect(
          _resolve(10, [_spec('page-number', 'h/inline/0', 'lower-roman')])
              .maxValueWidthByKey['h/inline/0'],
          _measure('viii', _cs));
    });

    test('honors a non-decimal numberStyle for page-count', () {
      expect(
          _resolve(4, [_spec('page-count', 'h/inline/0', 'lower-roman')])
              .globalFieldValues['h/inline/0'],
          'iv');
    });

    test('two distinct fields get distinct entries', () {
      final r = _resolve(7, [
        _spec('page-count', 'a/inline/0'),
        _spec('page-count', 'b/inline/0')
      ]);
      expect(r.globalFieldValues['a/inline/0'], '7');
      expect(r.globalFieldValues['b/inline/0'], '7');
      expect(r.maxValueWidthByKey, hasLength(2));
    });

    test("cross-ref-page resolves to the target's 1-based first page", () {
      final r =
          _resolve(10, [_crossRef()], spans: {'tgt': (first: 4, last: 6)});
      expect(r.globalFieldValues['blk/inline/0'], '5');
      expect(r.maxValueWidthByKey['blk/inline/0'], _measure('5', _cs));
    });

    test('cross-ref-page honors a non-decimal numberStyle', () {
      final r = _resolve(10, [_crossRef(numberStyle: 'lower-roman')],
          spans: {'tgt': (first: 4, last: 4)});
      expect(r.globalFieldValues['blk/inline/0'], 'v');
    });

    test('a target not in the plan resolves to the broken-ref sentinel', () {
      final r = _resolve(10, [_crossRef()]);
      expect(r.globalFieldValues['blk/inline/0'], '');
      expect(r.maxValueWidthByKey['blk/inline/0'],
          _measure(brokenCrossReferenceText, _cs));
    });

    test('a self-reference resolves to the host page', () {
      final r = _resolve(10, [_crossRef(target: 'blk')],
          spans: {'blk': (first: 3, last: 3)});
      expect(r.globalFieldValues['blk/inline/0'], '4');
    });

    test('a nested target resolves via parentOf to its indexed ancestor', () {
      final r = _resolve(10, [_crossRef()],
          spans: {'tbl': (first: 5, last: 5)},
          parentOf: (id) => id == 'tgt' ? const BlockId('tbl') : null);
      expect(r.globalFieldValues['blk/inline/0'], '6');
    });

    test('a nested target without parentOf stays broken-ref', () {
      final r =
          _resolve(10, [_crossRef()], spans: {'tbl': (first: 5, last: 5)});
      expect(r.globalFieldValues['blk/inline/0'], '');
    });

    test('empty field set -> empty maps', () {
      final r = _resolve(3, const []);
      expect(r.globalFieldValues, isEmpty);
      expect(r.maxValueWidthByKey, isEmpty);
    });
  });
}
