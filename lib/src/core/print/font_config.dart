/// Default font configuration and CSS `font` shorthand builder used by the
/// Canvas print backend.
///
/// Port of `packages/print/src/font-config.ts`. Pure Dart: no browser
/// dependency, so it can be unit-tested on the VM and shared by every canvas
/// consumer (shaper, renderer, measurer) as the single canonical source of the
/// `ctx.font` string.
library;

import '../styles/computed_style.dart';
import '../styles/style.dart';

/// Default font values applied when a style leaves them unspecified.
///
/// Mirrors the TypeScript `FONT_CONFIG` constant.
final class FontConfigDefaults {
  final String fontFamily;
  final double fontSize;
  final double lineHeight;

  const FontConfigDefaults({
    required this.fontFamily,
    required this.fontSize,
    required this.lineHeight,
  });
}

/// The canonical font defaults (TS `FONT_CONFIG`).
const fontConfig = FontConfigDefaults(
  fontFamily: '"Inter", sans-serif',
  fontSize: 16,
  lineHeight: 1.2,
);

/// The font-related subset of a [ComputedStyle], every field optional
/// (TS `Partial<Pick<ComputedStyle, ...>>`).
final class PartialFontStyles {
  final String? fontFamily;
  final num? fontSize;
  final FontWeight? fontWeight;
  final FontStyle? fontStyle;
  final num? lineHeight;

  const PartialFontStyles({
    this.fontFamily,
    this.fontSize,
    this.fontWeight,
    this.fontStyle,
    this.lineHeight,
  });

  /// Projects the font fields of a full [ComputedStyle].
  ///
  /// `fontSize`/`lineHeight` are typed `dynamic` on [ComputedStyle] (they can
  /// briefly hold unresolved length values); anything that is not a plain
  /// number falls back to the [fontConfig] default.
  factory PartialFontStyles.fromComputedStyle(ComputedStyle style) =>
      PartialFontStyles(
        fontFamily: style.fontFamily,
        fontSize: style.fontSize is num ? style.fontSize as num : null,
        fontWeight: style.fontWeight,
        fontStyle: style.fontStyle,
        lineHeight: style.lineHeight is num ? style.lineHeight as num : null,
      );
}

/// [PartialFontStyles] with the [fontConfig] defaults filled in.
final class EffectiveFontStyles {
  final String fontFamily;
  final num fontSize;
  final num lineHeight;
  final FontWeight? fontWeight;
  final FontStyle? fontStyle;

  const EffectiveFontStyles({
    required this.fontFamily,
    required this.fontSize,
    required this.lineHeight,
    this.fontWeight,
    this.fontStyle,
  });
}

/// Fill in [fontConfig] defaults for any missing font-related properties.
EffectiveFontStyles getEffectiveStyles(PartialFontStyles styles) =>
    EffectiveFontStyles(
      fontFamily: styles.fontFamily ?? fontConfig.fontFamily,
      fontSize: styles.fontSize ?? fontConfig.fontSize,
      lineHeight: styles.lineHeight ?? fontConfig.lineHeight,
      fontWeight: styles.fontWeight,
      fontStyle: styles.fontStyle,
    );

/// Build a CSS font shorthand string (`[style] [weight] <size>px <family>`).
String buildCssFontString(PartialFontStyles styles) {
  final effective = getEffectiveStyles(styles);
  final parts = <String>[];
  final fontStyle = effective.fontStyle;
  if (fontStyle != null && fontStyle != FontStyle.normal) {
    parts.add(fontStyle.value);
  }
  final weight = effective.fontWeight?.value;
  if (weight != null && weight != 'normal') parts.add('$weight');
  parts.add('${_cssNumber(effective.fontSize)}px ${effective.fontFamily}');
  return parts.join(' ');
}

/// [buildCssFontString] for a full [ComputedStyle].
String buildCssFontStringFromComputed(ComputedStyle style) =>
    buildCssFontString(PartialFontStyles.fromComputedStyle(style));

/// Formats a number the way JavaScript's `String(n)` does for the common
/// cases: integral values print without a trailing `.0`.
String _cssNumber(num value) {
  if (value is int) return '$value';
  if (value.isFinite && value == value.truncateToDouble()) {
    return '${value.toInt()}';
  }
  return '$value';
}
