/// Word-style character effects: superscript / subscript, small caps and
/// hidden text.
///
/// Each effect is a plain, inclusive run attr (it extends while typing at
/// its edge and is written to a paragraph mark's `markAttrs` like bold):
///
///  - `verticalAlign`: `'super'` | `'sub'` — ONE key, so superscript and
///    subscript are mutually exclusive by construction (DOCX `w:vertAlign`).
///    The run is raised / lowered (`vertical-align`) AND drawn at
///    [scriptFontScale] of its own font size (Word's reduced script size).
///  - `smallCaps`: `true` — lowercase letters display as reduced capitals
///    (DOCX `w:smallCaps`). Carried in the cascade as the `smcp` font
///    feature; the digital DOM asks the browser for `font-variant-caps`, the
///    print IFC synthesizes the reduced capitals itself.
///  - `hidden`: `true` — the text keeps its offsets (caret, selection,
///    comments and suggestions stay addressable) but takes no space and is
///    neither painted nor exported to PDF (DOCX `w:vanish`). Cascaded as
///    `display: none` on the run.
///
/// TODAS MAIÚSCULAS is the existing `textTransform: 'uppercase'` attr (DOCX
/// `w:caps`): display-only, the stored text keeps its case.
library;

import '../render/render_node.dart';
import '../state/attrs.dart';
import '../styles/computed_style.dart';
import '../styles/length.dart';
import '../styles/style.dart';
import 'attr_registry.dart';

/// Attr key of superscript / subscript (`'super'` | `'sub'`).
const String verticalAlignAttr = 'verticalAlign';

/// Attr key of small caps (`true`).
const String smallCapsAttr = 'smallCaps';

/// Attr key of hidden text (`true`).
const String hiddenAttr = 'hidden';

/// Superscript value of [verticalAlignAttr].
const String superscriptValue = 'super';

/// Subscript value of [verticalAlignAttr].
const String subscriptValue = 'sub';

/// Size of superscript / subscript text relative to the run's own font size
/// (Word renders `w:vertAlign` runs at roughly two thirds of their size).
const double scriptFontScale = 0.65;

/// Size of the synthesized small capitals relative to the run's font size.
const double smallCapsFontScale = 0.8;

/// The OpenType feature tag the cascade uses to carry small caps.
const String smallCapsFeature = 'smcp';

/// `verticalAlign` attr → `vertical-align: super | sub`.
class VerticalAlignInterpreter extends AttrInterpreter {
  @override
  String get attrKey => verticalAlignAttr;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => switch (value) {
        superscriptValue =>
          const Style(verticalAlign: VerticalAlign.superAlign),
        subscriptValue => const Style(verticalAlign: VerticalAlign.sub),
        _ => const Style(),
      };
}

/// `smallCaps` attr → the `smcp` font feature.
class SmallCapsInterpreter extends AttrInterpreter {
  @override
  String get attrKey => smallCapsAttr;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => value == true
      ? const Style(fontFeatureSettings: [smallCapsFeature])
      : const Style();
}

/// `hidden` attr → `display: none` on the run.
class HiddenInterpreter extends AttrInterpreter {
  @override
  String get attrKey => hiddenAttr;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) =>
      value == true ? const Style(display: Display.none) : const Style();
}

/// Registers the character-effect interpreters on [registry].
void registerCharacterEffectAttrs(AttrRegistry registry) {
  registry.register(VerticalAlignInterpreter());
  registry.register(SmallCapsInterpreter());
  registry.register(HiddenInterpreter());
}

/// Whether [value] is a valid `verticalAlign` attr value.
bool isScriptValue(Object? value) =>
    value == superscriptValue || value == subscriptValue;

/// The run font size once a superscript / subscript in [attrs] is applied:
/// an explicit [fontSize] (the size the other attrs contributed) scaled by
/// [scriptFontScale]. `null` (an inherited size) stays null: the cascade
/// pass scales the PARENT's size then ([scriptRunSpecifiedStyle]), as an
/// `em` font-size would resolve against the initial size instead. Unchanged
/// when [attrs] carries no script or [registry] does not interpret
/// `verticalAlign` with the built-in rule.
dynamic scriptAdjustedFontSize(
  ReadonlyAttrs attrs,
  dynamic fontSize,
  AttrRegistry registry,
) {
  if (fontSize == null || !isScriptValue(attrs[verticalAlignAttr])) {
    return fontSize;
  }
  if (registry.get(verticalAlignAttr) is! VerticalAlignInterpreter) {
    return fontSize;
  }
  return switch (fontSize) {
    PxLength(:final value) => Length.px(value * scriptFontScale),
    EmLength(:final value) => Length.em(value * scriptFontScale),
    PercentLength(:final value) => Length.percent(value * scriptFontScale),
    num value => Length.px(value * scriptFontScale),
    _ => fontSize,
  };
}

/// The specified style the cascade composes for [node]: a superscript /
/// subscript TEXT run without its own font size takes [scriptFontScale] of
/// its parent's (used) font size.
Style scriptRunSpecifiedStyle(RenderNode node, ComputedStyle? parent) {
  final style = node.style;
  if (node is! TextBox || style.fontSize != null) return style;
  final align = style.verticalAlign;
  if (align != VerticalAlign.superAlign && align != VerticalAlign.sub) {
    return style;
  }
  return style.overlay(Style(
      fontSize: Length.px(_fontSizePx(parent?.fontSize) * scriptFontScale)));
}

double _fontSizePx(Object? fontSize) => switch (fontSize) {
      num value => value.toDouble(),
      PxLength(:final value) => value,
      EmLength(:final value) => value * 16,
      _ => 16,
    };

/// Whether [style] is a hidden (`display: none`) text run.
bool isHiddenTextStyle(ComputedStyle style) => style.display == Display.none;

/// Whether [style] asks for small capitals.
bool isSmallCapsStyle(ComputedStyle style) =>
    style.fontFeatureSettings.contains(smallCapsFeature);

final Expando<ComputedStyle> _smallCapsVariants =
    Expando<ComputedStyle>('smallCapsVariant');
final Expando<double> _smallCapsBaseSizes = Expando<double>('smallCapsBase');

/// The (cached, identity-stable) style the synthesized small capitals of a
/// small-caps run are drawn in: [style] at [smallCapsFontScale] of its font
/// size. Identity-stable so the IFC groups consecutive small capitals into
/// one run.
ComputedStyle smallCapsVariantOf(ComputedStyle style) {
  final cached = _smallCapsVariants[style];
  if (cached != null) return cached;
  final size = _fontSizePx(style.fontSize);
  final variant = _copyWithFontSize(style, size * smallCapsFontScale);
  _smallCapsVariants[style] = variant;
  _smallCapsBaseSizes[variant] = size;
  return variant;
}

/// The font size of the full-size run a synthesized small-capitals style
/// was derived from (so painters keep one baseline), or null.
double? smallCapsBaseFontSize(ComputedStyle style) =>
    _smallCapsBaseSizes[style];

/// Whether [text] has a lowercase letter that small caps would raise.
bool hasSmallCapsCandidates(String text) => text != text.toUpperCase();

/// [text] in capitals, keeping every UTF-16 unit in place: a unit whose
/// uppercase form changes length (e.g. `ß`) is kept as is.
String sameLengthUpperCase(String text) {
  final upper = text.toUpperCase();
  if (upper.length == text.length) return upper;
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    final up = ch.toUpperCase();
    out.write(up.length == 1 ? up : ch);
  }
  return out.toString();
}

ComputedStyle _copyWithFontSize(ComputedStyle s, double fontSize) =>
    ComputedStyle(
      display: s.display,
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
      fontSize: fontSize,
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
      float: s.float,
      clear: s.clear,
      breakBefore: s.breakBefore,
      breakAfter: s.breakAfter,
      breakInside: s.breakInside,
      widows: s.widows,
      orphans: s.orphans,
      listStyleType: s.listStyleType,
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
