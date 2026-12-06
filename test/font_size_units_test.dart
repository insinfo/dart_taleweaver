// Font-size units end to end on the VM: the model stores CSS px (TS parity),
// Word's UI and DOCX speak points. Covers the conversions, the ladder, DOCX
// `w:sz` (half-points), Quill / HTML paste, the digital CSS and the print
// font string (a 12pt run is 16px at 96 dpi).
import 'dart:convert';

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/digital/computed_style_to_css.dart';
import 'package:taleweaver/src/core/digital/html_parser.dart';
import 'package:taleweaver/src/core/print/font_config.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/named_styles.dart';
import 'package:taleweaver/src/core/state/serialize/docx/docx_common.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/html_decode.dart';
import 'package:taleweaver/src/core/state/serialize/quill_delta_codec.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/font_size_units.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';

final _registry = createDefaultAttrRegistry();

/// Attrs of every text item in [state], in document order (raw values).
List<Map<String, dynamic>> _runAttrs(State state) {
  final out = <Map<String, dynamic>>[];
  void walk(Object? node) {
    if (node is Map) {
      final items = node['items'];
      if (items is List) {
        for (final item in items) {
          if (item is Map && item['text'] is String) {
            out.add(
                Map<String, dynamic>.from((item['attrs'] as Map?) ?? const {}));
          }
        }
      }
      for (final child in node['children'] as List? ?? const []) {
        walk(child);
      }
    }
  }

  walk(canonical(state)['tree']);
  return out;
}

void main() {
  group('conversions', () {
    test('pt ↔ px at 96 dpi', () {
      expect(pxPerPt, 4 / 3);
      expect(fontSizePtToPx(12), 16);
      expect(fontSizePtToPx(24), 32);
      expect(fontSizePtToPx(10.5), 14);
      expect(fontSizePtToPx(11), closeTo(14.6667, 1e-4));
      expect(fontSizePxToPt(16), 12);
      expect(fontSizePxToPt(32), 24);
      expect(fontSizePxToPt(15), 11.25);
      for (final pt in [...wordFontSizesPt, 7.5, 13, 100, 1638]) {
        expect(fontSizePxToPt(fontSizePtToPx(pt)), pt, reason: '$pt');
      }
    });

    test('model attr → pt', () {
      expect(fontSizeAttrToPt(16), 12);
      expect(fontSizeAttrToPt(16.0), 12);
      expect(fontSizeAttrToPt(null), isNull);
      expect(fontSizeAttrToPt('mixed'), isNull);
      expect(fontSizeAttrToPt(0), isNull);
      expect(fontSizeAttrToPt(const {'unit': 'em', 'value': 1.5}), isNull);
    });

    test('formatting and parsing point sizes', () {
      expect(formatFontSizePt(12), '12');
      expect(formatFontSizePt(10.5), '10.5');
      expect(formatFontSizePt(11.25), '11.25');
      expect(formatFontSizePt(fontSizePxToPt(fontSizePtToPx(11))), '11');
      expect(formatFontSizePtLabel(10.5), '10,5');
      expect(parseFontSizePt('10,5'), 10.5);
      expect(parseFontSizePt(' 11 pt '), 11);
      expect(parseFontSizePt('24'), 24);
      expect(parseFontSizePt('abc'), isNull);
      expect(parseFontSizePt('0'), isNull);
      expect(parseFontSizePt('-3'), isNull);
    });

    test("Word's size list and grow / shrink ladder (points)", () {
      expect(wordFontSizesPt, [
        8, 9, 10, 10.5, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72 //
      ]);
      expect(nextLadderFontSizePt(10, grow: true), 10.5);
      expect(nextLadderFontSizePt(10.5, grow: true), 11);
      expect(nextLadderFontSizePt(12, grow: true), 14);
      expect(nextLadderFontSizePt(28, grow: true), 36);
      expect(nextLadderFontSizePt(72, grow: true), 80);
      expect(nextLadderFontSizePt(12, grow: false), 11);
      expect(nextLadderFontSizePt(13, grow: false), 12);
      expect(nextLadderFontSizePt(8, grow: false), 7);
      expect(nextLadderFontSizePt(1, grow: false), 1);
    });

    test('the default size is 12pt = the cascade initial 16px', () {
      expect(defaultFontSizePt, 12);
      expect(fontSizePtToPx(defaultFontSizePt), initialComputedStyle.fontSize);
      expect(fontSizePtToPx(defaultFontSizePt), fontConfig.fontSize);
    });
  });

  group('built-in styles', () {
    test("Título / Subtítulo carry Word's point sizes as px", () {
      NamedStyle style(String id) =>
          builtinNamedStyles.firstWhere((s) => s.id == id);
      expect(fontSizeAttrToPt(style('Title').runAttrs['fontSize']), 28);
      expect(fontSizeAttrToPt(style('Subtitle').runAttrs['fontSize']), 11);
      // Headings mirror the heading component (px): Título 1 = 24pt.
      expect(fontSizeAttrToPt(style('Heading1').runAttrs['fontSize']), 24);
    });
  });

  group('DOCX w:sz (half-points)', () {
    test('helpers', () {
      expect(docxFontSizeFromHalfPoints(22), fontSizePtToPx(11));
      expect(docxFontSizeFromHalfPoints(24), 16);
      expect(docxHalfPointsFromFontSize(fontSizePtToPx(11)), 22);
      expect(docxHalfPointsFromFontSize(16), 24);
      expect(docxHalfPointsFromFontSize(32), 48);
      expect(docxBaselineFontSizePx, 16);
    });

    test(
        'import: w:sz="22" is 11pt (14.67px); the 12pt baseline is not '
        'materialised', () {
      final state = decodeDocx(
          fixture('<w:p><w:r><w:rPr><w:sz w:val="22"/></w:rPr>'
              '<w:t>eleven</w:t></w:r>'
              '<w:r><w:rPr><w:sz w:val="48"/></w:rPr><w:t>big</w:t></w:r></w:p>'),
          allocator: createTestAllocator('sz'));
      final runs = _runAttrs(state);
      expect(fontSizeAttrToPt(runs[0]['fontSize']), 11);
      expect(runs[1]['fontSize'], 32);
    });

    test('export: 11pt → w:sz="22", 24pt → 48, 12pt baseline in docDefaults',
        () {
      final state = build(box('document', [
        p([
          tx('eleven ', {'fontSize': fontSizePtToPx(11)}),
          tx('big', {'fontSize': fontSizePtToPx(24)}),
        ]),
      ]));
      final parts = readZip(encodeDocx(state));
      final document = utf8.decode(parts['word/document.xml']!);
      expect(document, contains('<w:sz w:val="22"/><w:szCs w:val="22"/>'));
      expect(document, contains('<w:sz w:val="48"/><w:szCs w:val="48"/>'));
      final styles = utf8.decode(parts['word/styles.xml']!);
      expect(styles, contains('<w:sz w:val="24"/>'));
      // Título 1 (32px) is exported as Word's 24pt.
      final heading1 = RegExp(r'w:styleId="Heading1".*?</w:style>')
          .firstMatch(styles)!
          .group(0)!;
      expect(heading1, contains('<w:sz w:val="48"/>'));
    });

    test('round trip keeps point sizes', () {
      final state = build(box('document', [
        p([
          for (final pt in [8.0, 10.5, 11.0, 12.5, 24.0, 72.0])
            tx('$pt ', {'fontSize': fontSizePtToPx(pt)}),
        ]),
      ]));
      final again =
          decodeDocx(encodeDocx(state), allocator: createTestAllocator('rt'));
      expect(_runAttrs(again).map((a) => fontSizeAttrToPt(a['fontSize'])),
          [8, 10.5, 11, 12.5, 24, 72]);
    });
  });

  group('paste', () {
    test('Quill: numbers are px, CSS strings in px or pt are converted', () {
      List<Object?> sizes(List<Map<String, dynamic>> ops) {
        final state = decodeQuillDelta({'ops': ops});
        return _runAttrs(state).map((a) => a['fontSize']).toList();
      }

      expect(
          sizes([
            {
              'insert': 'a',
              'attributes': {'size': 20}
            },
            {
              'insert': 'b',
              'attributes': {'size': '24px'}
            },
            {
              'insert': 'c',
              'attributes': {'size': '18pt'}
            },
            {'insert': '\n'},
          ]),
          // '24px' and '18pt' are the same size, so the runs merge.
          [20, 24]);
    });

    test('HTML: inline font-size in pt (Word) or px', () {
      expect(htmlFontSizeToPx('14.0pt'), fontSizePtToPx(14));
      expect(htmlFontSizeToPx('18px'), 18);
      expect(htmlFontSizeToPx('12pt !important'), 16);
      expect(htmlFontSizeToPx('larger'), isNull);
      expect(htmlFontSizeToPx('1.5em'), isNull);
      expect(htmlFontSizeToPx(null), isNull);
      final state = decodeHtml(
          '<p><span style="font-size:24.0pt">big</span> '
          '<span style="font-size: 10px">small</span> plain</p>',
          createTestAllocator('h'),
          dartHtmlParser);
      final runs = _runAttrs(state);
      expect(runs.first['fontSize'], 32);
      expect(runs.firstWhere((a) => a['fontSize'] == 10, orElse: () => {}),
          isNotEmpty);
      expect(runs.last['fontSize'], isNull);
    });
  });

  group('rendering', () {
    ComputedStyle cascaded(Map<String, dynamic> attrs) {
      final tree = cascadePass(createElementBox(
          'p',
          const Style(display: Display.block),
          [createTextBox('p/inline/0', _registry.applyAll(attrs), 'x')]));
      return ((tree as ElementBox).children.single as TextBox).computedStyle!;
    }

    test('24pt in the model renders as 32px (= 24pt) in the digital CSS', () {
      final style = cascaded({'fontSize': fontSizePtToPx(24)});
      expect(style.fontSize, 32);
      expect(computedStyleToInlineStyle(style, initialComputedStyle),
          contains('font-size: 32px'));
    });

    test('print / PDF measure a 12pt run as 16px at 96 dpi', () {
      final twelve = cascaded({'fontSize': fontSizePtToPx(12)});
      expect(twelve.fontSize, 16);
      expect(buildCssFontStringFromComputed(twelve), contains('16px'));
      // An unformatted run uses the same 16px default.
      expect(
          buildCssFontStringFromComputed(cascaded(const {})), contains('16px'));
      expect(
          buildCssFontStringFromComputed(
              cascaded({'fontSize': fontSizePtToPx(11)})),
          contains('${44 / 3}px'));
    });

    test('Length.px is the cascade unit of the fontSize attr', () {
      expect(
          _registry.applyAll({'fontSize': 16}).fontSize, const Length.px(16));
    });
  });
}
