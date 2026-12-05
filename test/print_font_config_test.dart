import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/print/font_config.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

void main() {
  group('buildCssFontString', () {
    test('builds font string from defaults', () {
      expect(buildCssFontString(const PartialFontStyles()),
          '16px "Inter", sans-serif');
    });

    test('uses provided fontSize and fontFamily', () {
      expect(
          buildCssFontString(
              const PartialFontStyles(fontSize: 20, fontFamily: 'serif')),
          '20px serif');
    });

    test('includes fontWeight when specified', () {
      expect(
          buildCssFontString(
              const PartialFontStyles(fontWeight: FontWeight.bold)),
          'bold 16px "Inter", sans-serif');
    });

    test('includes fontStyle when specified', () {
      expect(
          buildCssFontString(
              const PartialFontStyles(fontStyle: FontStyle.italic)),
          'italic 16px "Inter", sans-serif');
    });

    test('includes both fontStyle and fontWeight', () {
      expect(
          buildCssFontString(const PartialFontStyles(
              fontStyle: FontStyle.italic, fontWeight: FontWeight.bold)),
          'italic bold 16px "Inter", sans-serif');
    });

    test('omits normal style/weight and formats numbers like JS', () {
      expect(
          buildCssFontString(const PartialFontStyles(
              fontStyle: FontStyle.normal,
              fontWeight: FontWeight.normal,
              fontSize: 12.0,
              fontFamily: 'serif')),
          '12px serif');
      expect(
          buildCssFontString(PartialFontStyles(
              fontWeight: FontWeight.number(700),
              fontSize: 10.5,
              fontFamily: 'serif')),
          '700 10.5px serif');
      expect(
          buildCssFontString(
              const PartialFontStyles(fontStyle: FontStyle.oblique)),
          'oblique 16px "Inter", sans-serif');
    });

    test('builds from a full ComputedStyle', () {
      final computed = flattenLengths(composeComputed(
          const Style(
              fontWeight: FontWeight.bold,
              fontStyle: FontStyle.italic,
              fontFamily: 'Georgia',
              fontSize: Length.px(14)),
          null));
      expect(
          buildCssFontStringFromComputed(computed), 'italic bold 14px Georgia');
    });
  });

  group('getEffectiveStyles', () {
    test('fills defaults for empty styles', () {
      final result = getEffectiveStyles(const PartialFontStyles());
      expect(result.fontFamily, '"Inter", sans-serif');
      expect(result.fontSize, 16);
      expect(result.lineHeight, 1.2);
    });

    test('preserves provided values', () {
      final result = getEffectiveStyles(const PartialFontStyles(
          fontFamily: 'serif', fontSize: 20, lineHeight: 2));
      expect(result.fontFamily, 'serif');
      expect(result.fontSize, 20);
      expect(result.lineHeight, 2);
    });

    test('passes through other style properties', () {
      final result = getEffectiveStyles(const PartialFontStyles(
          fontWeight: FontWeight.bold, fontStyle: FontStyle.italic));
      expect(result.fontWeight, FontWeight.bold);
      expect(result.fontStyle, FontStyle.italic);
    });
  });

  test('fontConfig exposes the TS FONT_CONFIG defaults', () {
    expect(fontConfig.fontFamily, '"Inter", sans-serif');
    expect(fontConfig.fontSize, 16);
    expect(fontConfig.lineHeight, 1.2);
  });
}
