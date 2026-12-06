/// DOCX mapping of Word table-cell formatting and core document properties.
///
/// * `w:tcPr` ↔ the `table-cell` attrs of `state/ops/table_formatting.dart`
///   (`w:tcBorders`, `w:shd`, `w:vAlign`); `w:trPr/w:trHeight` ↔ `rowHeight`.
/// * `docProps/core.xml` (OPC core properties, Dublin Core) ↔ the root's
///   `documentProperties` (`state/document_properties.dart`).
library;

import '../../attrs.dart';
import '../../document_properties.dart';
import 'docx_common.dart';
import 'docx_xml.dart';

const String corePropertiesPart = 'docProps/core.xml';
const String corePropertiesRelType =
    'http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties';
const String corePropertiesContentType =
    'application/vnd.openxmlformats-package.core-properties+xml';

final RegExp _hex = RegExp(r'^#?([0-9a-fA-F]{6})$');

String? _docxColor(Object? css) {
  if (css is! String) return null;
  final m = _hex.firstMatch(css);
  return m?.group(1)!.toUpperCase();
}

/// `<w:tcBorders>`, `<w:shd>` and `<w:vAlign>` for a cell's attrs (already in
/// CT_TcPr child order, to follow `w:vMerge`).
String docxCellFormattingXml(ReadonlyAttrs attrs) {
  final out = StringBuffer();
  final borders = attrs['borders'];
  if (borders is Map && borders.isNotEmpty) {
    final sides = StringBuffer();
    for (final (side, tag) in const [
      ('top', 'top'),
      ('left', 'left'),
      ('bottom', 'bottom'),
      ('right', 'right'),
    ]) {
      final value = borders[side];
      if (value is! Map) continue;
      if (value['style'] == 'none') {
        sides.write('<w:$tag w:val="nil"/>');
        continue;
      }
      final width = value['width'];
      // w:sz is in eighths of a point (2–96).
      final sz = width is num && width.isFinite && width > 0
          ? (width * 8).round().clamp(2, 96)
          : 4;
      final color = _docxColor(value['color']) ?? 'auto';
      sides.write(
          '<w:$tag w:val="single" w:sz="$sz" w:space="0" w:color="$color"/>');
    }
    if (sides.isNotEmpty) out.write('<w:tcBorders>$sides</w:tcBorders>');
  }
  final fill = _docxColor(attrs['shading']);
  if (fill != null) {
    out.write('<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>');
  }
  final align = attrs['verticalAlign'];
  if (align == 'middle') out.write('<w:vAlign w:val="center"/>');
  if (align == 'bottom') out.write('<w:vAlign w:val="bottom"/>');
  return out.toString();
}

/// `<w:trHeight>` for a row's attrs, or '' (goes inside `w:trPr`).
String docxRowFormattingXml(ReadonlyAttrs attrs) {
  final height = attrs['rowHeight'];
  if (height is! num || !height.isFinite || height <= 0) return '';
  return '<w:trHeight w:val="${ptToTwips(height.toDouble())}" '
      'w:hRule="atLeast"/>';
}

/// Cell attrs read back from `w:tcPr`.
Map<String, dynamic> docxCellAttrsFromTcPr(XmlElement? tcPr) {
  final out = <String, dynamic>{};
  if (tcPr == null) return out;
  final fill = tcPr.wc('shd')?.w('fill');
  if (fill != null && _hex.hasMatch(fill)) {
    out['shading'] = '#${fill.toLowerCase()}';
  }
  final borders = tcPr.wc('tcBorders');
  if (borders != null) {
    final map = <String, dynamic>{};
    for (final (tag, side) in const [
      ('top', 'top'),
      ('bottom', 'bottom'),
      ('left', 'left'),
      ('start', 'left'),
      ('right', 'right'),
      ('end', 'right'),
    ]) {
      final element = borders.wc(tag);
      if (element == null) continue;
      final val = element.val;
      if (val == null || val == 'nil' || val == 'none') {
        map[side] = {'width': 0, 'color': '#000000', 'style': 'none'};
        continue;
      }
      final sz = int.tryParse(element.w('sz') ?? '');
      final color = element.w('color');
      map[side] = {
        'width': sz == null ? 0.5 : sz / 8,
        'color': color != null && _hex.hasMatch(color)
            ? '#${color.toLowerCase()}'
            : '#000000',
        'style': 'solid',
      };
    }
    if (map.isNotEmpty) out['borders'] = map;
  }
  switch (tcPr.wc('vAlign')?.val) {
    case 'center':
      out['verticalAlign'] = 'middle';
    case 'bottom':
      out['verticalAlign'] = 'bottom';
  }
  return out;
}

/// Row attrs read back from `w:trPr`.
Map<String, dynamic> docxRowAttrsFromTrPr(XmlElement? trPr) {
  final height = trPr?.wc('trHeight');
  final twips = int.tryParse(height?.val ?? '');
  if (twips == null || twips <= 0) return const {};
  return {'rowHeight': (twips / 20 * 100).roundToDouble() / 100};
}

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// `docProps/core.xml` for [properties]; [now] stamps `dcterms:modified`.
String docxCorePropertiesXml(DocumentProperties properties, DateTime now) {
  final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<cp:coreProperties '
      'xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:dcterms="http://purl.org/dc/terms/" '
      'xmlns:dcmitype="http://purl.org/dc/dcmitype/" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">');
  void element(String tag, String value) {
    if (value.isNotEmpty) out.write('<$tag>${_escape(value)}</$tag>');
  }

  element('dc:title', properties.title);
  element('dc:subject', properties.subject);
  element('dc:creator', properties.author);
  element('cp:keywords', properties.keywords);
  element('dc:description', properties.description);
  element('cp:lastModifiedBy', properties.lastModifiedBy);
  final stamp = '${now.toUtc().toIso8601String().split('.').first}Z';
  if (properties.created.isNotEmpty) {
    out.write('<dcterms:created xsi:type="dcterms:W3CDTF">'
        '${_escape(properties.created)}</dcterms:created>');
  }
  out.write('<dcterms:modified xsi:type="dcterms:W3CDTF">$stamp'
      '</dcterms:modified>');
  out.write('</cp:coreProperties>');
  return out.toString();
}

/// Properties read from a `docProps/core.xml` [root].
DocumentProperties docxCorePropertiesFrom(XmlElement root) {
  String read(String local) {
    for (final element in root.elements) {
      if (element.local == local) return element.text.trim();
    }
    return '';
  }

  return DocumentProperties(
    title: read('title'),
    subject: read('subject'),
    author: read('creator'),
    keywords: read('keywords'),
    description: read('description'),
    lastModifiedBy: read('lastModifiedBy'),
    created: read('created'),
    // `modified` is re-stamped on every save; it is not document content.
  );
}
