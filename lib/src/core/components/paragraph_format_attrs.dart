/// Word paragraph formatting carried as text-block attrs, and its Style.
///
/// The text-block components (paragraph / heading / list-item) read their
/// long-standing attrs (`textAlign`, `marginBlockStart`, `lineHeight` as a
/// multiplier, …) themselves. The Word-specific paragraph properties below are
/// layered on top of whatever those components produce by
/// [paragraphFormatStyle], so all three block types (and any future one)
/// format identically:
///
/// | attr                | value                                   | Style                      |
/// |---------------------|-----------------------------------------|----------------------------|
/// | `lineHeight`        | `{unit:'px', value, rule?:'atLeast'}`   | `lineHeight: LineHeightRule` |
/// | `keepWithNext`      | `true`                                  | `breakAfter: avoid`        |
/// | `keepLinesTogether` | `true`                                  | `breakInside: avoid`       |
/// | `widowControl`      | `false` (default on)                    | `widows/orphans: 1`        |
/// | `paragraphBorders`  | `{top|bottom|left|right: {style, width, color, space}}` | borders + padding |
/// | `paragraphShading`  | `'#rrggbb'`                             | `backgroundColor`          |
///
/// All values are JSON-safe so they survive every serializer unchanged.
library;

import '../state/attrs.dart';
import '../styles/length.dart';
import '../styles/line_height_rule.dart';
import '../styles/style.dart';

/// Every paragraph-level formatting attr (the Ctrl+Q "reset paragraph
/// formatting" set, also what a paragraph style may define).
const List<String> paragraphFormatKeys = [
  'textAlign',
  'lineHeight',
  'marginBlockStart',
  'marginBlockEnd',
  'marginInlineStart',
  'marginInlineEnd',
  'textIndent',
  'keepWithNext',
  'keepLinesTogether',
  'widowControl',
  'paragraphBorders',
  'paragraphShading',
  'tabStops',
];

/// The border sides of `paragraphBorders`, in Word's order.
const List<String> paragraphBorderSides = ['top', 'left', 'bottom', 'right'];

/// The border line styles the model accepts.
const Set<String> paragraphBorderStyles = {
  'solid',
  'dashed',
  'dotted',
  'double',
};

/// One side of a paragraph border.
class ParagraphBorderSide {
  /// `solid` | `dashed` | `dotted` | `double`.
  final String style;

  /// Line width in the model's length unit (pt-sized px).
  final double width;

  /// CSS colour (`#rrggbb`).
  final String color;

  /// Distance between the text and the line (Word `w:space`).
  final double space;

  const ParagraphBorderSide({
    this.style = 'solid',
    this.width = 1,
    this.color = '#000000',
    this.space = 1,
  });

  Map<String, dynamic> toJson() =>
      {'style': style, 'width': width, 'color': color, 'space': space};

  static ParagraphBorderSide? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final style = raw['style'];
    if (style is! String || !paragraphBorderStyles.contains(style)) {
      return null;
    }
    final width = raw['width'];
    final color = raw['color'];
    final space = raw['space'];
    return ParagraphBorderSide(
      style: style,
      width: width is num && width.isFinite && width > 0 ? width.toDouble() : 1,
      color: color is String && color.isNotEmpty ? color : '#000000',
      space:
          space is num && space.isFinite && space >= 0 ? space.toDouble() : 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ParagraphBorderSide &&
      other.style == style &&
      other.width == width &&
      other.color == color &&
      other.space == space;

  @override
  int get hashCode => Object.hash(style, width, color, space);
}

/// The sides of a `paragraphBorders` attr (missing / malformed sides omitted).
Map<String, ParagraphBorderSide> paragraphBordersFromAttr(dynamic raw) {
  if (raw is! Map) return const {};
  return {
    for (final side in paragraphBorderSides)
      if (ParagraphBorderSide.fromJson(raw[side]) case final s?) side: s,
  };
}

/// The `paragraphBorders` attr for [sides] (`null` = no borders).
Map<String, dynamic>? paragraphBordersToAttr(
    Map<String, ParagraphBorderSide> sides) {
  if (sides.isEmpty) return null;
  return {
    for (final side in paragraphBorderSides)
      if (sides[side] case final s?) side: s.toJson(),
  };
}

/// A `#rrggbb` / named CSS colour of `paragraphShading`, or `null`.
String? paragraphShadingFromAttr(dynamic raw) =>
    raw is String && raw.isNotEmpty && raw != 'transparent' ? raw : null;

BorderStyle _borderStyle(String style) => switch (style) {
      'dashed' => BorderStyle.dashed,
      'dotted' => BorderStyle.dotted,
      // The box model has no `double`; a solid rule of the full width keeps
      // the paragraph's geometry identical (DOCX keeps `double` verbatim).
      _ => BorderStyle.solid,
    };

/// The Style overlay of the Word paragraph attrs in [attrs] (see library
/// doc). Fields the attrs do not set stay `null`, so overlaying it on a
/// component's style changes nothing for an unformatted paragraph.
Style paragraphFormatStyle(ReadonlyAttrs attrs) {
  final rule = LineHeightRule.fromAttr(attrs['lineHeight']);
  final keepNext = attrs['keepWithNext'] == true;
  final keepLines = attrs['keepLinesTogether'] == true;
  final noWidow = attrs['widowControl'] == false;
  final borders = paragraphBordersFromAttr(attrs['paragraphBorders']);
  final shading = paragraphShadingFromAttr(attrs['paragraphShading']);
  if (rule == null &&
      !keepNext &&
      !keepLines &&
      !noWidow &&
      borders.isEmpty &&
      shading == null) {
    return const Style();
  }
  final top = borders['top'];
  final bottom = borders['bottom'];
  final left = borders['left'];
  final right = borders['right'];
  Length? pad(ParagraphBorderSide? side) =>
      side == null ? null : Length.px(side.space);
  return Style(
    lineHeight: rule,
    breakAfter: keepNext ? BreakAfter.avoid : null,
    breakInside: keepLines ? BreakInside.avoid : null,
    widows: noWidow ? 1 : null,
    orphans: noWidow ? 1 : null,
    backgroundColor: shading,
    borderBlockStartWidth: top?.width,
    borderBlockStartStyle: top == null ? null : _borderStyle(top.style),
    borderBlockStartColor: top?.color,
    paddingBlockStart: pad(top),
    borderBlockEndWidth: bottom?.width,
    borderBlockEndStyle: bottom == null ? null : _borderStyle(bottom.style),
    borderBlockEndColor: bottom?.color,
    paddingBlockEnd: pad(bottom),
    borderInlineStartWidth: left?.width,
    borderInlineStartStyle: left == null ? null : _borderStyle(left.style),
    borderInlineStartColor: left?.color,
    paddingInlineStart: pad(left),
    borderInlineEndWidth: right?.width,
    borderInlineEndStyle: right == null ? null : _borderStyle(right.style),
    borderInlineEndColor: right?.color,
    paddingInlineEnd: pad(right),
  );
}
