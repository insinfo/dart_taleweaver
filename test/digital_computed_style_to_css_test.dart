// Port of `packages/digital/src/dom-view/computed-style-to-css.test.ts`.
import 'package:taleweaver/src/core/digital/computed_style_to_css.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

/// `{...INITIAL_COMPUTED_STYLE, ...overrides}` equivalent (ComputedStyle has
/// no copyWith).
ComputedStyle _style({
  WritingMode? writingMode,
  Direction? direction,
  String? color,
  num? fontSize,
  FontWeight? fontWeight,
  ComputedLengthOrAuto? marginBlockStart,
  ComputedLengthOrAuto? marginInlineStart,
  ComputedLength? textIndent,
  Object? lineHeight,
  bool? underline,
  bool? lineThrough,
  ListStyleType? listStyleType,
}) {
  final s = initialComputedStyle;
  return ComputedStyle(
    display: s.display,
    writingMode: writingMode ?? s.writingMode,
    direction: direction ?? s.direction,
    inlineSize: s.inlineSize,
    blockSize: s.blockSize,
    minInlineSize: s.minInlineSize,
    minBlockSize: s.minBlockSize,
    maxInlineSize: s.maxInlineSize,
    maxBlockSize: s.maxBlockSize,
    boxSizing: s.boxSizing,
    marginBlockStart: marginBlockStart ?? s.marginBlockStart,
    marginBlockEnd: s.marginBlockEnd,
    marginInlineStart: marginInlineStart ?? s.marginInlineStart,
    marginInlineEnd: s.marginInlineEnd,
    paddingBlockStart: s.paddingBlockStart,
    paddingBlockEnd: s.paddingBlockEnd,
    paddingInlineStart: s.paddingInlineStart,
    paddingInlineEnd: s.paddingInlineEnd,
    borderBlockStartWidth: s.borderBlockStartWidth,
    borderBlockEndWidth: s.borderBlockEndWidth,
    borderInlineStartWidth: s.borderInlineStartWidth,
    borderInlineEndWidth: s.borderInlineEndWidth,
    borderBlockStartStyle: s.borderBlockStartStyle,
    borderBlockEndStyle: s.borderBlockEndStyle,
    borderInlineStartStyle: s.borderInlineStartStyle,
    borderInlineEndStyle: s.borderInlineEndStyle,
    borderBlockStartColor: s.borderBlockStartColor,
    borderBlockEndColor: s.borderBlockEndColor,
    borderInlineStartColor: s.borderInlineStartColor,
    borderInlineEndColor: s.borderInlineEndColor,
    backgroundColor: s.backgroundColor,
    fontFamily: s.fontFamily,
    fontSize: fontSize ?? s.fontSize,
    fontWeight: fontWeight ?? s.fontWeight,
    fontStyle: s.fontStyle,
    underline: underline ?? s.underline,
    lineThrough: lineThrough ?? s.lineThrough,
    lineHeight: lineHeight ?? s.lineHeight,
    color: color ?? s.color,
    whiteSpace: s.whiteSpace,
    verticalAlign: s.verticalAlign,
    textAlign: s.textAlign,
    textIndent: textIndent ?? s.textIndent,
    textWrap: s.textWrap,
    hyphens: s.hyphens,
    language: s.language,
    hyphenateLimitChars: s.hyphenateLimitChars,
    overflowWrap: s.overflowWrap,
    letterSpacing: s.letterSpacing,
    wordSpacing: s.wordSpacing,
    textTransform: s.textTransform,
    fontFeatureSettings: s.fontFeatureSettings,
    tabStops: s.tabStops,
    defaultTabStop: s.defaultTabStop,
    float: s.float,
    clear: s.clear,
    breakBefore: s.breakBefore,
    breakAfter: s.breakAfter,
    breakInside: s.breakInside,
    widows: s.widows,
    orphans: s.orphans,
    listStyleType: listStyleType ?? s.listStyleType,
    listStylePosition: s.listStylePosition,
    markerText: s.markerText,
    position: s.position,
    insetBlockStart: s.insetBlockStart,
    insetBlockEnd: s.insetBlockEnd,
    insetInlineStart: s.insetInlineStart,
    insetInlineEnd: s.insetInlineEnd,
    zIndex: s.zIndex,
    transform: s.transform,
    transformOrigin: s.transformOrigin,
    opacity: s.opacity,
  );
}

ComputedLengthOrAuto _px(double v) => ComputedLengthValue(ComputedPxLength(v));

void main() {
  group('computedStyleToInlineStyle', () {
    test('emits nothing for the initial computed style', () {
      expect(computedStyleToInlineStyle(initialComputedStyle), '');
    });

    test('emits non-default typography', () {
      final css = computedStyleToInlineStyle(
          _style(color: 'red', fontSize: 24, fontWeight: FontWeight.bold));
      expect(css, contains('color: red'));
      expect(css, contains('font-size: 24px'));
      expect(css, contains('font-weight: bold'));
    });

    test('maps logical inline-start margin to physical left under LTR', () {
      final css =
          computedStyleToInlineStyle(_style(marginInlineStart: _px(20)));
      expect(css, contains('margin-left: 20px'));
    });

    test('maps logical inline-start margin to physical right under RTL', () {
      final css = computedStyleToInlineStyle(
          _style(direction: Direction.rtl, marginInlineStart: _px(20)));
      expect(css, contains('margin-right: 20px'));
      expect(css, contains('direction: rtl'));
    });

    test('maps block-axis sides to the horizontal axis under vertical-rl', () {
      final css = computedStyleToInlineStyle(_style(
          writingMode: WritingMode.verticalRl, marginBlockStart: _px(8)));
      expect(css, contains('writing-mode: vertical-rl'));
      expect(css, contains('margin-right: 8px'));
    });

    test('emits a percent length verbatim', () {
      final css = computedStyleToInlineStyle(
          _style(textIndent: const ComputedPercentLength(10)));
      expect(css, contains('text-indent: 10%'));
    });

    test('emits unitless line-height for a multiplier number', () {
      final css = computedStyleToInlineStyle(_style(lineHeight: 1.5));
      expect(css, contains('line-height: 1.5'));
      expect(css, isNot(contains('1.5px')));
    });

    test('combines underline + line-through into one text-decoration-line', () {
      final css = computedStyleToInlineStyle(
          _style(underline: true, lineThrough: true));
      expect(css, contains('text-decoration-line: underline line-through'));
    });

    test(
        'emits a non-default list-style-type keyword (so lists keep their '
        'numbering format)', () {
      final css = computedStyleToInlineStyle(
          _style(listStyleType: ListStyleType.lowerAlpha));
      expect(css, contains('list-style-type: lower-alpha'));
    });

    test('does NOT emit list-style-type for the initial value (disc)', () {
      expect(
          computedStyleToInlineStyle(_style(listStyleType: ListStyleType.disc)),
          '');
    });

    test('emits a custom literal marker as a quoted, escaped CSS string', () {
      final css = computedStyleToInlineStyle(
          _style(listStyleType: ListStyleType.content('a"b')));
      expect(css, contains(r'list-style-type: "a\"b"'));
    });

    test('escapes all CSS newline characters (LF/CR/FF) in a custom marker',
        () {
      // CSS input-preprocessing folds CR and FF to LF, so each must be escaped
      // or it would break the quoted string token exactly as a raw LF would.
      final css = computedStyleToInlineStyle(
          _style(listStyleType: ListStyleType.content('a\nb\rc\fd')));
      expect(css, contains(r'list-style-type: "a\A b\A c\A d"'));
    });
  });
}
