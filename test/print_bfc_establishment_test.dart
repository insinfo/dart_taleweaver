import 'package:taleweaver/src/core/print/layout/bfc_establishment.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

/// `{...INITIAL_COMPUTED_STYLE, ...overrides}` equivalent (ComputedStyle has
/// no copyWith).
ComputedStyle _style({Display? display, Float? float, Position? position}) {
  final s = initialComputedStyle;
  return ComputedStyle(
    display: display ?? s.display,
    writingMode: s.writingMode,
    direction: s.direction,
    inlineSize: s.inlineSize,
    blockSize: s.blockSize,
    minInlineSize: s.minInlineSize,
    minBlockSize: s.minBlockSize,
    maxInlineSize: s.maxInlineSize,
    maxBlockSize: s.maxBlockSize,
    boxSizing: s.boxSizing,
    marginBlockStart: s.marginBlockStart,
    marginBlockEnd: s.marginBlockEnd,
    marginInlineStart: s.marginInlineStart,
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
    fontSize: s.fontSize,
    fontWeight: s.fontWeight,
    fontStyle: s.fontStyle,
    underline: s.underline,
    lineThrough: s.lineThrough,
    lineHeight: s.lineHeight,
    color: s.color,
    whiteSpace: s.whiteSpace,
    verticalAlign: s.verticalAlign,
    textAlign: s.textAlign,
    textIndent: s.textIndent,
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
    float: float ?? s.float,
    clear: s.clear,
    breakBefore: s.breakBefore,
    breakAfter: s.breakAfter,
    breakInside: s.breakInside,
    widows: s.widows,
    orphans: s.orphans,
    listStyleType: s.listStyleType,
    listStylePosition: s.listStylePosition,
    markerText: s.markerText,
    position: position ?? s.position,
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

void main() {
  group('establishesNewBFC', () {
    test('returns false for plain block', () {
      expect(establishesNewBFC(_style(display: Display.block)), isFalse);
    });

    test('returns true for floated box', () {
      expect(establishesNewBFC(_style(float: Float.inlineStart)), isTrue);
      expect(establishesNewBFC(_style(float: Float.inlineEnd)), isTrue);
    });

    test('returns true for inline-block', () {
      expect(establishesNewBFC(_style(display: Display.inlineBlock)), isTrue);
    });

    test('returns true for table-cell', () {
      expect(establishesNewBFC(_style(display: Display.tableCell)), isTrue);
    });

    test('returns true for display: flow-root', () {
      expect(establishesNewBFC(_style(display: Display.flowRoot)), isTrue);
    });

    test('returns true for position: absolute (abs box is its own BFC root)',
        () {
      expect(establishesNewBFC(_style(position: Position.absolute)), isTrue);
    });

    test('returns false for position: relative (in-flow, not a BFC trigger)',
        () {
      expect(establishesNewBFC(_style(position: Position.relative)), isFalse);
    });

    test('returns false for inline', () {
      expect(establishesNewBFC(_style(display: Display.inline)), isFalse);
    });
  });
}
