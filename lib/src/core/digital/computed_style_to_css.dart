library;

import '../styles/computed_style.dart';
import '../styles/length.dart';
import '../styles/line_height_rule.dart';
import '../styles/physical_sides.dart';
import '../styles/property_meta.dart';
import '../styles/style.dart';
import '../styles/writing_mode.dart';

/// Formats a CSS number the way JS `String(n)` does: integral values carry no
/// fractional part (`20`, not the Dart VM's `20.0`), so the emitted
/// declarations are identical on the VM and in the browser.
String _num(num value) {
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}

String _length(dynamic value) {
  if (value is num) return '${_num(value)}px';
  return switch (value) {
    PxLength(:final value) => '${_num(value)}px',
    PercentLength(:final value) => '${_num(value)}%',
    ComputedPxLength(:final value) => '${_num(value)}px',
    ComputedPercentLength(:final value) => '${_num(value)}%',
    _ => 'auto',
  };
}

String _lengthOrAuto(dynamic value) {
  if (value is AutoLength || value is ComputedAutoLength || value == 'auto') {
    return 'auto';
  }
  if (value is LengthValue) return _length(value.value);
  if (value is ComputedLengthValue) return _length(value.value);
  return _length(value);
}

/// Keeps style-model keywords intact while serializing computed lengths to
/// browser CSS. The model deliberately carries a few dynamic values (`auto`,
/// `none`, `normal`, intrinsic sizing keywords) for parity with the source.
String _cssValue(dynamic value) {
  if (value is String) return value;
  if (value is LineHeightRule) return value.toCss();
  if (value is num) return _num(value);
  if (value is LengthOrAuto || value is ComputedLengthOrAuto) {
    return _lengthOrAuto(value);
  }
  return _length(value);
}

/// `ListStyleType` has no value equality (the custom `{content}` form wraps a
/// fresh map), so compare by keyword / marker content as the TS
/// `listStyleTypeEquals` does.
bool _listStyleTypeEquals(ListStyleType a, ListStyleType b) {
  final av = a.value;
  final bv = b.value;
  if (av is String || bv is String) return av == bv;
  return (av as Map)['content'] == (bv as Map)['content'];
}

/// Renders a `ListStyleType` as a CSS `list-style-type` value. The keyword
/// forms are already valid CSS keywords. The custom `{content}` form maps to a
/// CSS `<string>` (CSS Lists 3), escaped for a CSS string token so a `"`, `\`
/// or newline in the marker cannot break out of the quoted value. All three
/// CSS newline characters (LF/CR/FF) are escaped: CSS Syntax §3.3
/// input-preprocessing folds CR and FF to LF.
String _listStyleTypeToCss(ListStyleType type) {
  final value = type.value;
  if (value is String) return value;
  final content = (value as Map)['content'] as String;
  final escaped = content
      .replaceAll('\\', '\\\\')
      .replaceAll('"', '\\"')
      .replaceAll(RegExp('[\n\r\f]'), '\\A ');
  return '"$escaped"';
}

class _SideContext implements LogicalSideContext {
  @override
  final WritingMode writingMode;
  @override
  final Direction direction;
  const _SideContext(this.writingMode, this.direction);
}

/// Maps a node's cascaded [ComputedStyle] to an inline `style=""` declaration
/// string, emitting ONLY non-default props (compared against [base], default
/// [initialComputedStyle] — e.g. a generated child's own character props over
/// its block's). Logical box-model sides map to physical CSS sides via
/// [resolveLogicalSides] so RTL / vertical-writing-mode documents render
/// correctly when the browser flows them.
///
/// Port of `computedStyleToInlineStyle` (`dom-view/computed-style-to-css.ts`).
String computedStyleToInlineStyle(ComputedStyle style, [ComputedStyle? base]) {
  final initial = base ?? initialComputedStyle;
  final output = <String>[];
  void add(String property, String value) => output.add('$property: $value');
  if (style.display != initial.display) add('display', style.display.value);
  if (style.writingMode != initial.writingMode)
    add('writing-mode', style.writingMode.value);
  if (style.direction != initial.direction)
    add('direction', style.direction.value);
  if (style.inlineSize != initial.inlineSize)
    add('inline-size', _cssValue(style.inlineSize));
  if (style.blockSize != initial.blockSize)
    add('block-size', _cssValue(style.blockSize));
  if (style.minInlineSize != initial.minInlineSize)
    add('min-inline-size', _cssValue(style.minInlineSize));
  if (style.minBlockSize != initial.minBlockSize)
    add('min-block-size', _cssValue(style.minBlockSize));
  if (style.maxInlineSize != initial.maxInlineSize)
    add('max-inline-size', _cssValue(style.maxInlineSize));
  if (style.maxBlockSize != initial.maxBlockSize)
    add('max-block-size', _cssValue(style.maxBlockSize));
  if (style.boxSizing != initial.boxSizing)
    add('box-sizing', style.boxSizing.value);
  if (style.color != initial.color) add('color', style.color);
  if (style.backgroundColor != initial.backgroundColor)
    add('background-color', style.backgroundColor);
  if (style.fontFamily != initial.fontFamily)
    add('font-family', style.fontFamily);
  if (style.fontSize != initial.fontSize)
    add('font-size', _length(style.fontSize));
  if (style.fontWeight.value != initial.fontWeight.value) {
    add('font-weight', '${style.fontWeight.value}');
  }
  if (style.fontStyle != initial.fontStyle)
    add('font-style', style.fontStyle.value);
  if (style.lineHeight != initial.lineHeight)
    add('line-height', _cssValue(style.lineHeight));
  if (style.textAlign != initial.textAlign)
    add('text-align', style.textAlign.value);
  if (style.whiteSpace != initial.whiteSpace)
    add('white-space', style.whiteSpace.value);
  if (style.verticalAlign != initial.verticalAlign)
    add('vertical-align', style.verticalAlign.value);
  if (style.textIndent != initial.textIndent)
    add('text-indent', _length(style.textIndent));
  if (style.textWrap != initial.textWrap)
    add('text-wrap', style.textWrap.value);
  if (style.hyphens != initial.hyphens) add('hyphens', style.hyphens.value);
  if (style.overflowWrap != initial.overflowWrap)
    add('overflow-wrap', style.overflowWrap.value);
  if (style.letterSpacing != 'normal') {
    add('letter-spacing', _cssValue(style.letterSpacing));
  }
  if (style.wordSpacing != 'normal') {
    add('word-spacing', _cssValue(style.wordSpacing));
  }
  if (style.textTransform != initial.textTransform)
    add('text-transform', style.textTransform.value);
  if (style.fontFeatureSettings.isNotEmpty &&
      style.fontFeatureSettings != initial.fontFeatureSettings) {
    add('font-feature-settings',
        style.fontFeatureSettings.map((feature) => '"$feature"').join(', '));
    // DART (Word small caps, `smcp`): fonts without the OpenType feature
    // still get browser-synthesized small capitals.
    if (style.fontFeatureSettings.contains('smcp')) {
      add('font-variant-caps', 'small-caps');
    }
  }
  if (style.underline != initial.underline ||
      style.lineThrough != initial.lineThrough) {
    final decorations = <String>[];
    if (style.underline) decorations.add('underline');
    if (style.lineThrough) decorations.add('line-through');
    add('text-decoration-line',
        decorations.isEmpty ? 'none' : decorations.join(' '));
  }
  // List numbering format, emitted on the (cascaded) list-item box so its
  // <li> keeps the document's format instead of the <ol>/<ul> defaults.
  if (!_listStyleTypeEquals(style.listStyleType, initial.listStyleType)) {
    add('list-style-type', _listStyleTypeToCss(style.listStyleType));
  }

  // Logical box-model → physical sides.
  final sides =
      resolveLogicalSides(_SideContext(style.writingMode, style.direction));
  final margins = <(ComputedLengthOrAuto, ComputedLengthOrAuto, PhysicalSide)>[
    (style.marginBlockStart, initial.marginBlockStart, sides.blockStart),
    (style.marginBlockEnd, initial.marginBlockEnd, sides.blockEnd),
    (style.marginInlineStart, initial.marginInlineStart, sides.inlineStart),
    (style.marginInlineEnd, initial.marginInlineEnd, sides.inlineEnd),
  ];
  for (final (value, init, side) in margins) {
    if (value != init) add('margin-${side.name}', _lengthOrAuto(value));
  }
  final paddings = <(ComputedLength, ComputedLength, PhysicalSide)>[
    (style.paddingBlockStart, initial.paddingBlockStart, sides.blockStart),
    (style.paddingBlockEnd, initial.paddingBlockEnd, sides.blockEnd),
    (style.paddingInlineStart, initial.paddingInlineStart, sides.inlineStart),
    (style.paddingInlineEnd, initial.paddingInlineEnd, sides.inlineEnd),
  ];
  for (final (value, init, side) in paddings) {
    if (value != init) add('padding-${side.name}', _length(value));
  }
  final borders = <(
    double,
    BorderStyle,
    String,
    double,
    BorderStyle,
    String,
    PhysicalSide
  )>[
    (
      style.borderBlockStartWidth,
      style.borderBlockStartStyle,
      style.borderBlockStartColor,
      initial.borderBlockStartWidth,
      initial.borderBlockStartStyle,
      initial.borderBlockStartColor,
      sides.blockStart
    ),
    (
      style.borderBlockEndWidth,
      style.borderBlockEndStyle,
      style.borderBlockEndColor,
      initial.borderBlockEndWidth,
      initial.borderBlockEndStyle,
      initial.borderBlockEndColor,
      sides.blockEnd
    ),
    (
      style.borderInlineStartWidth,
      style.borderInlineStartStyle,
      style.borderInlineStartColor,
      initial.borderInlineStartWidth,
      initial.borderInlineStartStyle,
      initial.borderInlineStartColor,
      sides.inlineStart
    ),
    (
      style.borderInlineEndWidth,
      style.borderInlineEndStyle,
      style.borderInlineEndColor,
      initial.borderInlineEndWidth,
      initial.borderInlineEndStyle,
      initial.borderInlineEndColor,
      sides.inlineEnd
    ),
  ];
  for (final (w, st, co, iw, ist, ico, side) in borders) {
    if (w != iw) add('border-${side.name}-width', '${_num(w)}px');
    if (st != ist) add('border-${side.name}-style', st.value);
    if (co != ico) add('border-${side.name}-color', co);
  }
  if (style.float != initial.float) add('float', style.float.value);
  if (style.clear != initial.clear) add('clear', style.clear.value);
  if (style.breakBefore != initial.breakBefore) {
    add('break-before', style.breakBefore.value);
    // Keep paged printing compatible with engines that still consume the
    // legacy property. Screen/continuous flow is unaffected by either
    // declaration until it is fragmented by a print or page context.
    if (style.breakBefore.value == 'page') {
      add('page-break-before', 'always');
    }
  }
  if (style.breakAfter != initial.breakAfter)
    add('break-after', style.breakAfter.value);
  if (style.breakInside != initial.breakInside)
    add('break-inside', style.breakInside.value);
  if (style.widows != initial.widows) add('widows', _num(style.widows));
  if (style.orphans != initial.orphans) add('orphans', _num(style.orphans));
  if (style.position != initial.position) add('position', style.position.value);
  if (style.insetBlockStart != initial.insetBlockStart)
    add('inset-block-start', _cssValue(style.insetBlockStart));
  if (style.insetBlockEnd != initial.insetBlockEnd)
    add('inset-block-end', _cssValue(style.insetBlockEnd));
  if (style.insetInlineStart != initial.insetInlineStart)
    add('inset-inline-start', _cssValue(style.insetInlineStart));
  if (style.insetInlineEnd != initial.insetInlineEnd)
    add('inset-inline-end', _cssValue(style.insetInlineEnd));
  if (style.zIndex != initial.zIndex) add('z-index', _cssValue(style.zIndex));
  if (style.opacity != initial.opacity) add('opacity', _num(style.opacity));
  return output.join('; ');
}
