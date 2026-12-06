import 'dart:convert';

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

({
  State state,
  Set<String> exportFeatures,
  Set<String> importFeatures,
  String documentXml,
  String settingsXml
}) _roundTrip(State state) {
  final exported = encodeDocxWithReport(state);
  expect(validateDocxPackage(exported.bytes), isEmpty);
  final result = decodeDocxWithReport(exported.bytes,
      allocator: createTestAllocator('rt'));
  final entries = readZip(exported.bytes);
  return (
    state: result.state,
    exportFeatures: exported.unsupportedFeatures,
    importFeatures: result.report.unsupportedFeatures,
    documentXml: utf8.decode(entries['word/document.xml']!),
    settingsXml: utf8.decode(entries['word/settings.xml']!),
  );
}

void _expectSame(State before, State after) {
  const encoder = JsonEncoder.withIndent(' ');
  expect(encoder.convert(canonical(after)), encoder.convert(canonical(before)));
}

void main() {
  group('DOCX page/section features', () {
    test('first/even header variants, page numbering and section types', () {
      final state = build(
        box('document', [
          box('section', [
            t('front matter'),
          ], attrs: {
            'titlePage': true,
            'headerBlockId': 'h',
            'firstHeaderBlockId': 'hf',
            'evenFooterBlockId': 'fe',
            'pageNumberFormat': 'lower-roman',
            'pageNumberStart': 1,
            'headerDistance': 28.0,
            'footerDistance': 30.0,
            'pageMargins': {
              'blockStart': 72.0,
              'inlineEnd': 72.0,
              'blockEnd': 72.0,
              'inlineStart': 72.0,
            },
          }),
          box('section', [
            t('body'),
          ], attrs: {
            'sectionBreakType': 'odd-page',
            'pageNumberStart': 1,
            // Unlinked: no first-page header here.
            'firstHeaderBlockId': '',
          }),
          box('section', [
            t('continuous'),
          ], attrs: {
            'sectionBreakType': 'continuous',
            'columnCount': 2,
            'columnGap': 18.0,
            'columnWidths': [300.0, 150.0],
            'columnSpacings': [18.0],
            'lineNumbering': {
              'mode': 'restart-section',
              'countBy': 5,
              'start': 3,
              'distance': 20.0,
            },
          }),
          box('section', [t('even start')],
              attrs: {'sectionBreakType': 'even-page'}),
        ], attrs: {
          'evenAndOddHeaders': true,
          'pageColor': '#fff8dc',
        }),
        templates: [
          box('template-body', [t('Default header')], id: 'h'),
          box('template-body', [t('First header')], id: 'hf'),
          box('template-body', [t('Even footer')], id: 'fe'),
        ],
      );
      final r = _roundTrip(state);
      _expectSame(state, r.state);
      expect(r.exportFeatures, isEmpty);
      expect(r.importFeatures, isEmpty);
      expect(r.documentXml, contains('<w:titlePg/>'));
      expect(r.documentXml, contains('w:type="first"'));
      expect(r.documentXml, contains('w:type="even"'));
      expect(r.documentXml, contains('<w:pgNumType w:fmt="lowerRoman"'));
      expect(r.documentXml, contains('<w:type w:val="oddPage"/>'));
      expect(r.documentXml, contains('<w:type w:val="continuous"/>'));
      expect(r.documentXml, contains('w:equalWidth="0"'));
      expect(r.documentXml, contains('<w:lnNumType w:countBy="5" w:start="2"'));
      expect(r.documentXml, contains('<w:background w:color="FFF8DC"/>'));
      expect(r.settingsXml, contains('<w:evenAndOddHeaders/>'));
    });

    test('single-section settings stay on the root', () {
      final state = build(
        box('document', [
          t('only'),
        ], attrs: {
          'titlePage': true,
          'headerBlockId': 'h',
          'firstFooterBlockId': 'ff',
          'pageNumberFormat': 'upper-alpha',
          'pageNumberStart': 3,
          'lineNumbering': {
            'mode': 'continuous',
            'countBy': 1,
            'start': 1,
            'distance': 18.0,
          },
        }),
        templates: [
          box('template-body', [t('Header')], id: 'h'),
          box('template-body', [t('First footer')], id: 'ff'),
        ],
      );
      final r = _roundTrip(state);
      _expectSame(state, r.state);
      expect(r.importFeatures, isEmpty);
    });

    test('column breaks become w:br type=column and come back', () {
      final state = build(box('document', [
        t('left column'),
        p([tx('right column')], attrs: {'breakBefore': 'column'}),
      ], attrs: {
        'columnCount': 2,
        'columnGap': 36.0,
      }));
      final r = _roundTrip(state);
      _expectSame(state, r.state);
      expect(r.documentXml, contains('<w:br w:type="column"/>'));
      expect(r.importFeatures, isEmpty);
    });

    test('endnotes keep their kind, format and placement', () {
      final state = build(
        box('document', [
          p([
            tx('Claim'),
            em('footnote-anchor', {'contentBlockId': 'fn'}),
            tx(' and end'),
            em('footnote-anchor', {
              'contentBlockId': 'en',
              'noteKind': 'endnote',
            }),
          ]),
        ], attrs: {
          'endnoteNumberingFormat': 'decimal',
          'endnotePlacement': 'section-end',
        }),
        embeds: [
          box('footnote-body', [t('A footnote')], id: 'fn'),
          box('footnote-body', [t('An endnote')], id: 'en'),
        ],
      );
      final r = _roundTrip(state);
      _expectSame(state, r.state);
      expect(r.documentXml, contains('<w:endnoteReference w:id="1"/>'));
      expect(r.settingsXml, contains('<w:pos w:val="sectEnd"/>'));
      expect(r.settingsXml, contains('<w:numFmt w:val="decimal"/>'));
      expect(r.importFeatures, isEmpty);
    });
  });
}
