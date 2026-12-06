/// DOCX mapping of the Word paragraph formatting attrs
/// (`components/paragraph_format_attrs.dart`) and of the named style table
/// (`state/named_styles.dart`): keep rules, widow control, paragraph borders
/// and shading, exact / at-least line spacing, and `styles.xml` entries.
library;

import '../../../components/paragraph_format_attrs.dart';
import '../../../styles/line_height_rule.dart';
import '../../attrs.dart';
import '../../named_styles.dart';
import 'docx_common.dart';
import 'docx_xml.dart';

// ---------------------------------------------------------------------------
// Import
// ---------------------------------------------------------------------------

bool _onToggle(XmlElement toggle) {
  final v = toggle.val;
  return v == null || !(v == '0' || v == 'false' || v == 'off');
}

/// `w:keepNext` / `w:keepLines` / `w:widowControl` of [pPr] as model attrs
/// (`true` / `null` for the keeps, `false` / `null` for widow control — the
/// model's default is on).
Map<String, Object?> docxKeepPropsFrom(XmlElement pPr) {
  final out = <String, Object?>{};
  final keepNext = pPr.wc('keepNext');
  if (keepNext != null) out['keepWithNext'] = _onToggle(keepNext) ? true : null;
  final keepLines = pPr.wc('keepLines');
  if (keepLines != null) {
    out['keepLinesTogether'] = _onToggle(keepLines) ? true : null;
  }
  final widow = pPr.wc('widowControl');
  if (widow != null) out['widowControl'] = _onToggle(widow) ? null : false;
  return out;
}

String _borderStyleFromVal(String val) => switch (val) {
      'dotted' => 'dotted',
      'dashed' ||
      'dashSmallGap' ||
      'dotDash' ||
      'dotDotDash' ||
      'dashDotStroked' =>
        'dashed',
      'double' ||
      'triple' ||
      'thinThickSmallGap' ||
      'thickThinSmallGap' ||
      'thinThickMediumGap' ||
      'thickThinMediumGap' ||
      'thinThickLargeGap' ||
      'thickThinLargeGap' =>
        'double',
      _ => 'solid',
    };

/// The `paragraphBorders` attr of a `w:pBdr` (`null` when every side is
/// `none` / `nil`).
Map<String, dynamic>? docxParagraphBordersFrom(XmlElement pBdr) {
  final sides = <String, ParagraphBorderSide>{};
  for (final side in paragraphBorderSides) {
    final el = pBdr.wc(side) ??
        pBdr.wc(switch (side) {
          'left' => 'start',
          'right' => 'end',
          _ => side,
        });
    final val = el?.val;
    if (el == null || val == null || val == 'none' || val == 'nil') continue;
    final sz = double.tryParse(el.w('sz') ?? '');
    final space = double.tryParse(el.w('space') ?? '');
    sides[side] = ParagraphBorderSide(
      style: _borderStyleFromVal(val),
      width: sz == null || sz <= 0 ? 0.5 : roundPt(sz / 8),
      color: hexToCss(el.w('color')) ?? '#000000',
      space: space == null || space < 0 ? 0 : space,
    );
  }
  return paragraphBordersToAttr(sides);
}

/// The `paragraphShading` attr of a paragraph `w:shd` (`null` for none).
String? docxParagraphShadingFrom(XmlElement shd) {
  final val = shd.val;
  final color = shd.w('color');
  if (val == 'solid' && color != null && color != 'auto') {
    return hexToCss(color);
  }
  final fill = shd.w('fill');
  // White on a white page is Word's "no shading" spelling for many producers.
  if (fill == null || fill == 'auto' || fill.toUpperCase() == 'FFFFFF') {
    return null;
  }
  return hexToCss(fill);
}

/// The `lineHeight` attr of a non-`auto` `w:spacing/@w:line` (twips).
Map<String, dynamic> docxLineHeightRuleFrom(int line, String rule) =>
    LineHeightRule(roundPt(line / twipsPerPoint), atLeast: rule == 'atLeast')
        .toAttr();

// ---------------------------------------------------------------------------
// Export
// ---------------------------------------------------------------------------

/// `<w:keepNext/>` / `<w:keepLines/>` (they precede `w:pageBreakBefore`).
String docxKeepXml(ReadonlyAttrs attrs) =>
    '${attrs['keepWithNext'] == true ? '<w:keepNext/>' : ''}'
    '${attrs['keepLinesTogether'] == true ? '<w:keepLines/>' : ''}';

/// `<w:widowControl w:val="0"/>` when widow control is off (it follows
/// `w:pageBreakBefore`).
String docxWidowControlXml(ReadonlyAttrs attrs) =>
    attrs['widowControl'] == false ? '<w:widowControl w:val="0"/>' : '';

String _borderVal(String style) => switch (style) {
      'dashed' => 'dashed',
      'dotted' => 'dotted',
      'double' => 'double',
      _ => 'single',
    };

/// `<w:pBdr>` and `<w:shd>` (after `w:numPr`, before `w:tabs`).
String docxBordersShadingXml(ReadonlyAttrs attrs) {
  final out = StringBuffer();
  final borders = paragraphBordersFromAttr(attrs['paragraphBorders']);
  if (borders.isNotEmpty) {
    out.write('<w:pBdr>');
    for (final side in paragraphBorderSides) {
      final b = borders[side];
      if (b == null) continue;
      final sz = (b.width * 8).round().clamp(2, 96);
      out.write('<w:$side w:val="${_borderVal(b.style)}" w:sz="$sz" '
          'w:space="${b.space.round().clamp(0, 31)}" '
          'w:color="${cssToHex(b.color) ?? 'auto'}"/>');
    }
    out.write('</w:pBdr>');
  }
  final shading = cssToHex(paragraphShadingFromAttr(attrs['paragraphShading']));
  if (shading != null) {
    out.write('<w:shd w:val="clear" w:color="auto" w:fill="$shading"/>');
  }
  return out.toString();
}

/// The ` w:line=… w:lineRule=…` attributes of a `lineHeight` attr (empty
/// when unset / malformed).
String docxLineSpacingAttrs(dynamic lineHeight) {
  if (lineHeight is num && lineHeight > 0) {
    return ' w:line="${(lineHeight * 240).round()}" w:lineRule="auto"';
  }
  final rule = LineHeightRule.fromAttr(lineHeight);
  if (rule == null) return '';
  return ' w:line="${ptToTwips(rule.value)}" '
      'w:lineRule="${rule.atLeast ? 'atLeast' : 'exact'}"';
}

/// A style's `<w:pPr>` body for its paragraph attrs, in schema order.
String docxStyleParagraphPropsXml(Map<String, dynamic> attrs) {
  final out = StringBuffer(docxKeepXml(attrs));
  if (attrs['breakBefore'] == 'page') out.write('<w:pageBreakBefore/>');
  out.write(docxWidowControlXml(attrs));
  out.write(docxBordersShadingXml(attrs));
  final spacing = StringBuffer();
  final before = attrs['marginBlockStart'];
  final after = attrs['marginBlockEnd'];
  if (before is num) spacing.write(' w:before="${ptToTwips(before)}"');
  if (after is num) spacing.write(' w:after="${ptToTwips(after)}"');
  spacing.write(docxLineSpacingAttrs(attrs['lineHeight']));
  if (spacing.isNotEmpty) out.write('<w:spacing$spacing/>');
  final ind = StringBuffer();
  final start = attrs['marginInlineStart'];
  final end = attrs['marginInlineEnd'];
  final indent = attrs['textIndent'];
  if (start is num) ind.write(' w:left="${ptToTwips(start)}"');
  if (end is num) ind.write(' w:right="${ptToTwips(end)}"');
  if (indent is num && indent > 0) {
    ind.write(' w:firstLine="${ptToTwips(indent)}"');
  } else if (indent is num && indent < 0) {
    ind.write(' w:hanging="${ptToTwips(-indent)}"');
  }
  if (ind.isNotEmpty) out.write('<w:ind$ind/>');
  final align = switch (attrs['textAlign']) {
    'start' || 'left' => 'left',
    'end' || 'right' => 'right',
    'center' => 'center',
    'justify' => 'both',
    _ => null,
  };
  if (align != null) out.write('<w:jc w:val="$align"/>');
  return out.toString();
}

const Map<String, String> _wordStyleNames = {
  'Normal': 'Normal',
  'NoSpacing': 'No Spacing',
  'Title': 'Title',
  'Subtitle': 'Subtitle',
  'Quote': 'Quote',
  'IntenseQuote': 'Intense Quote',
  'ListParagraph': 'List Paragraph',
  'SubtleEmphasis': 'Subtle Emphasis',
  'Emphasis': 'Emphasis',
  'IntenseEmphasis': 'Intense Emphasis',
  'Strong': 'Strong',
  'SubtleReference': 'Subtle Reference',
  'IntenseReference': 'Intense Reference',
  'BookTitle': 'Book Title',
};

/// One `<w:style>` of the named style table. [runProps] renders a run attr
/// bag as an `<w:rPr>` body (the exporter's own run writer). [outlineLevel]
/// marks a heading style.
String docxNamedStyleXml(
  NamedStyle style,
  String Function(Map<String, dynamic> attrs) runProps, {
  int? outlineLevel,
}) {
  final out = StringBuffer('<w:style w:type="${style.type.name}"');
  if (!style.builtin) out.write(' w:customStyle="1"');
  // Word recognises its built-in styles by their English names.
  final level = headingLevelOfStyleId(style.id);
  final name = style.builtin
      ? (level != null ? 'heading $level' : _wordStyleNames[style.id])
      : null;
  out.write(' w:styleId="${xmlEscape(style.id)}">'
      '<w:name w:val="${xmlEscape(name ?? style.name)}"/>');
  final basedOn = style.basedOn ??
      (style.isParagraph && style.id != normalStyleId ? normalStyleId : null);
  if (basedOn != null) out.write('<w:basedOn w:val="${xmlEscape(basedOn)}"/>');
  if (style.isParagraph && style.next != null) {
    out.write('<w:next w:val="${xmlEscape(style.next!)}"/>');
  }
  if (style.quickStyle) out.write('<w:qFormat/>');
  if (style.isParagraph) {
    var pPr = docxStyleParagraphPropsXml(style.paragraphAttrs);
    if (outlineLevel != null) {
      pPr = '$pPr<w:outlineLvl w:val="$outlineLevel"/>';
    }
    if (pPr.isNotEmpty) out.write('<w:pPr>$pPr</w:pPr>');
  }
  final rPr = runProps(style.runAttrs);
  if (rPr.isNotEmpty) out.write('<w:rPr>$rPr</w:rPr>');
  out.write('</w:style>');
  return out.toString();
}
