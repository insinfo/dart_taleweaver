/// Editor model → DOCX (WordprocessingML) exporter.
///
/// Produces a self-contained package: document, styles, numbering,
/// settings, headers/footers, footnotes, comments (+ replies/resolution via
/// `commentsExtended`), media parts, relationships and content types. See
/// `docx_serializer.dart` for the public entry points.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../../numbering/compute_counters.dart';
import '../../../numbering/list_collector.dart';
import '../../../numbering/types.dart';
import '../../../render/resolve_cross_reference.dart';
import '../../attrs.dart';
import '../../block.dart';
import '../../block_id.dart';
import '../../block_position.dart';
import '../../bookmarks.dart';
import '../../comments.dart';
import '../../extract_text.dart';
import '../../inline_content.dart';
import '../../list_defs.dart';
import '../../named_styles.dart';
import '../../ops/insert_cross_reference.dart' show crossReferenceEmbedType;
import '../../ops/insert_footnote.dart' show footnoteAnchorEmbedType;
import '../../section_layout.dart'
    show
        LineNumbering,
        allTemplateAttrKeys,
        isPageNumberFormat,
        lineNumberingContinuous,
        lineNumberingRestartSection,
        sectionColumnWidths,
        templateAttrKey,
        templateVariantDefault,
        templateVariants;
import '../../../footnotes/endnotes.dart'
    show
        endnoteNoteKind,
        endnoteNumberingFormat,
        endnotePlacement,
        endnotePlacementSection;
import '../../ops/insert_tab.dart' show tabEmbedType;
import '../../page_field.dart';
import '../../state.dart';
import '../../suggestions.dart';
import '../../document_properties.dart';
import 'docx_common.dart';
import 'docx_paragraph_format.dart';
import 'docx_report.dart';
import 'docx_xml.dart';
import 'docx_table_format.dart';
import 'docx_zip.dart';

/// Exports [state] as a DOCX package.
DocxExportResult exportDocxPackage(State state) => _DocxExporter(state).run();

const String _relBase =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/';
const String _relCommentsExtended =
    'http://schemas.microsoft.com/office/2011/relationships/commentsExtended';
const String _ctBase = 'application/vnd.openxmlformats-officedocument.';

const String _nsDecl = 'xmlns:w="$nsW" xmlns:r="$nsR" xmlns:wp="$nsWp" '
    'xmlns:a="$nsA" xmlns:pic="$nsPic" xmlns:wps="$nsWps" xmlns:mc="$nsMc" '
    'xmlns:w14="$nsW14" xmlns:w15="$nsW15" xmlns:v="$nsV" xmlns:o="$nsO" '
    'mc:Ignorable="w14 w15"';

const String _xmlHeader =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

const Set<String> _textBlocks = {'paragraph', 'heading', 'list-item'};

const Set<String> _sectionKeys = {
  'pageInlineSize',
  'pageBlockSize',
  'pageMargins',
  'pageGap',
  'headerBlockId',
  'footerBlockId',
  'firstHeaderBlockId',
  'firstFooterBlockId',
  'evenHeaderBlockId',
  'evenFooterBlockId',
  'headerDistance',
  'footerDistance',
  'columnCount',
  'columnGap',
  'columnRule',
  'columnWidths',
  'columnSpacings',
  'landscape',
  'pageWidth',
  'pageHeight',
  'margins',
};

/// Per-section settings a section-less document keeps on its root (they
/// are not inherited by explicit sections).
const Set<String> _implicitSectionKeys = {
  'titlePage',
  'pageNumberFormat',
  'pageNumberStart',
  'sectionBreakType',
  'lineNumbering',
};

class _Part {
  final String name;
  final List<String> rels = [];
  int _next = 1;
  _Part(this.name);

  String add(String type, String target, {bool external = false}) {
    final id = 'rId${_next++}';
    final fullType = type.startsWith('http') ? type : '$_relBase$type';
    rels.add('<Relationship Id="$id" Type="$fullType" '
        'Target="${xmlEscape(target)}"'
        '${external ? ' TargetMode="External"' : ''}/>');
    return id;
  }

  String relsXml() => '$_xmlHeader<Relationships xmlns="$nsPkgRels">'
      '${rels.join()}</Relationships>';
}

class _Piece {
  final String xml;
  String? link;
  String? ins;
  String? del;
  final bool marker;
  _Piece(this.xml, {this.link, this.ins, this.del, this.marker = false});
}

class _NumState {
  final int abstractId;
  int numId;
  _NumState(this.abstractId, this.numId);
}

class _DocxExporter {
  final State state;
  final Set<String> features = {};

  final Map<String, Uint8List> _parts = {};
  final Map<String, String> _overrides = {};
  final Set<String> _mediaExtensions = {};
  final Map<String, String> _mediaBySource = {};
  int _mediaCount = 0;

  final _Part _document = _Part('word/document.xml');
  late final _Part _footnotesPart = _Part('word/footnotes.xml');
  final List<String> _footnotes = [];
  late final _Part _endnotesPart = _Part('word/endnotes.xml');
  final List<String> _endnotes = [];
  final Map<String, String> _templateRels = {};
  int _headerCount = 0;
  int _footerCount = 0;

  int _docPr = 1;
  int _revision = 1;
  int _bookmarkNumber = 0;
  final Map<String, int> _bookmarkNumbers = {};
  final Map<String, String> _bookmarkNames = {};
  final Set<String> _usedNames = {};
  final Map<BlockId, String> _legacyTargets = {};

  final Map<String, int> _commentNumbers = {};
  final Map<String, ResolvedComment> _comments = {};
  final Map<String, List<int>> _replyNumbers = {};
  int _commentNumber = 0;

  // Numbering.
  final Map<String, _NumState> _lists = {};
  final List<String> _abstractXml = [];
  final List<String> _numXml = [];
  int _nextNumId = 1;
  final Map<int, List<int?>> _wordCounters = {};
  final Map<int, Map<int, int>> _pendingOverrides = {};
  Map<BlockId, CounterValue> _modelCounters = const {};
  Map<String, ListDef> _listDefs = const {};
  Map<String, BookmarkRange>? _bookmarkRanges;

  bool _needsFieldUpdate = false;
  bool _linkStyle = false;
  bool _inMainStory = false;
  // Named styles referenced by `w:pStyle` / `w:rStyle` (see `_stylesXml`).
  final Set<String> _usedStyles = {};

  _DocxExporter(this.state);

  // -- driver ---------------------------------------------------------------

  DocxExportResult run() {
    final root = getBlock(state, state.rootId);
    if (root == null || root.type != 'document') {
      throw UnsupportedDocxError('DOCX requires a document root.');
    }
    _listDefs = getListDefsForState(state);
    _modelCounters = computeCounters(collectListEvents(state), _listDefs);
    for (final comment in getComments(state)) {
      _comments[comment.id.value] = comment;
    }
    _collectLegacyTargets();

    final rootAttrs = root.attrs;
    final children = _childrenOf(root, getBlock);
    final sections = <({List<Block> blocks, Map<String, dynamic> attrs})>[];
    var implicit = <Block>[];
    for (final child in children) {
      if (child.type == 'section') {
        if (implicit.isNotEmpty) {
          sections.add((blocks: implicit, attrs: _rootSectionAttrs(rootAttrs)));
          implicit = <Block>[];
        }
        sections.add((
          blocks: _childrenOf(child, getBlock),
          attrs: {..._rootSectionAttrs(rootAttrs), ...child.attrs},
        ));
      } else {
        implicit.add(child);
      }
    }
    if (implicit.isNotEmpty || sections.isEmpty) {
      sections.add((
        blocks: implicit,
        attrs: {
          ..._rootSectionAttrs(rootAttrs),
          // Per-section settings a section-less document keeps on its root.
          for (final key in _implicitSectionKeys)
            if (rootAttrs.containsKey(key)) key: rootAttrs[key],
        },
      ));
    }

    final body = StringBuffer();
    _inMainStory = true;
    final previousTemplates = <String, String?>{};
    for (var k = 0; k < sections.length; k++) {
      final section = sections[k];
      final sectPr = _sectPr(
        section.attrs,
        rootAttrs,
        previousTemplates: previousTemplates,
      );
      // A section without its own reference is linked to the previous one.
      for (final key in allTemplateAttrKeys) {
        final id = section.attrs[key];
        if (id is String) previousTemplates[key] = id;
      }
      final last = k == sections.length - 1;
      final width = _contentWidthTwips(section.attrs);
      body.write(_blocks(section.blocks, _document, width,
          sectPr: last ? null : sectPr));
      if (last) body.write(sectPr);
    }
    _inMainStory = false;

    final pageColor = cssToHex(rootAttrs['pageColor']);
    final background =
        pageColor == null ? '' : '<w:background w:color="$pageColor"/>';
    final documentXml = '$_xmlHeader<w:document $_nsDecl>$background<w:body>'
        '$body</w:body></w:document>';
    _put('word/document.xml', documentXml,
        '${_ctBase}wordprocessingml.document.main+xml');

    _document.add('styles', 'styles.xml');
    _put('word/styles.xml', _stylesXml(),
        '${_ctBase}wordprocessingml.styles+xml');
    _document.add('settings', 'settings.xml');
    _put('word/settings.xml', _settingsXml(),
        '${_ctBase}wordprocessingml.settings+xml');
    _document.add('numbering', 'numbering.xml');
    _put('word/numbering.xml', _numberingXml(),
        '${_ctBase}wordprocessingml.numbering+xml');
    if (_footnotes.isNotEmpty) {
      _document.add('footnotes', 'footnotes.xml');
      _put(
        'word/footnotes.xml',
        '$_xmlHeader<w:footnotes $_nsDecl>'
            '<w:footnote w:type="separator" w:id="-1"><w:p><w:pPr>'
            '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>'
            '<w:r><w:separator/></w:r></w:p></w:footnote>'
            '<w:footnote w:type="continuationSeparator" w:id="0"><w:p><w:pPr>'
            '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>'
            '<w:r><w:continuationSeparator/></w:r></w:p></w:footnote>'
            '${_footnotes.join()}</w:footnotes>',
        '${_ctBase}wordprocessingml.footnotes+xml',
      );
      _parts[relsPartOf('word/footnotes.xml')] =
          utf8.encode(_footnotesPart.relsXml());
    }
    if (_endnotes.isNotEmpty) {
      _document.add('endnotes', 'endnotes.xml');
      _put(
        'word/endnotes.xml',
        '$_xmlHeader<w:endnotes $_nsDecl>'
            '<w:endnote w:type="separator" w:id="-1"><w:p><w:pPr>'
            '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>'
            '<w:r><w:separator/></w:r></w:p></w:endnote>'
            '<w:endnote w:type="continuationSeparator" w:id="0"><w:p><w:pPr>'
            '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>'
            '<w:r><w:continuationSeparator/></w:r></w:p></w:endnote>'
            '${_endnotes.join()}</w:endnotes>',
        '${_ctBase}wordprocessingml.endnotes+xml',
      );
      _parts[relsPartOf('word/endnotes.xml')] =
          utf8.encode(_endnotesPart.relsXml());
    }
    _writeComments();
    _parts[relsPartOf('word/document.xml')] = utf8.encode(_document.relsXml());
    final coreProperties = documentPropertiesOf(state);
    _put(
        corePropertiesPart,
        docxCorePropertiesXml(coreProperties, DateTime.now()),
        corePropertiesContentType);

    final entries = <ZipEntry>[
      ZipEntry('[Content_Types].xml', utf8.encode(_contentTypesXml())),
      ZipEntry(
        '_rels/.rels',
        utf8.encode('$_xmlHeader<Relationships xmlns="$nsPkgRels">'
            '<Relationship Id="rId1" Type="${_relBase}officeDocument" '
            'Target="word/document.xml"/>'
            '<Relationship Id="rId2" Type="$corePropertiesRelType" '
            'Target="$corePropertiesPart"/></Relationships>'),
      ),
      for (final entry in _parts.entries)
        ZipEntry(entry.key, entry.value,
            compress: !entry.key.startsWith('word/media/')),
    ];
    return DocxExportResult(writeZip(entries), features);
  }

  void _put(String name, String xml, String contentType) {
    _parts[name] = utf8.encode(xml);
    _overrides['/$name'] = contentType;
  }

  Map<String, dynamic> _rootSectionAttrs(ReadonlyAttrs root) => {
        for (final e in root.entries)
          if (_sectionKeys.contains(e.key)) e.key: e.value,
      };

  List<Block> _childrenOf(Block parent, Block? Function(State, BlockId) read) {
    final out = <Block>[];
    var id = parent.firstChildId;
    final guard = blockCount(state) + 1;
    while (id != null && out.length <= guard) {
      final child = read(state, id);
      if (child == null) throw UnsupportedDocxError('Broken document links.');
      out.add(child);
      id = child.nextSiblingId;
    }
    return out;
  }

  // -- sections -------------------------------------------------------------

  ({double width, double height}) _pageSize(Map<String, dynamic> attrs) {
    num? read(List<String> keys) {
      for (final key in keys) {
        final v = attrs[key];
        if (v is num && v.isFinite && v > 0) return v;
      }
      return null;
    }

    var width = (read(['pageInlineSize', 'pageWidth']) ?? 595.3).toDouble();
    var height = (read(['pageBlockSize', 'pageHeight']) ?? 841.9).toDouble();
    final landscape = attrs['landscape'];
    if (landscape is bool && (landscape == width < height)) {
      final t = width;
      width = height;
      height = t;
    }
    return (width: width, height: height);
  }

  double _margin(Map<String, dynamic> attrs, String key) {
    final margins = attrs['pageMargins'] ?? attrs['margins'];
    final v = margins is Map ? margins[key] : null;
    return v is num && v.isFinite && v >= 0 ? v.toDouble() : 72;
  }

  int _contentWidthTwips(Map<String, dynamic> attrs) {
    final size = _pageSize(attrs);
    final width = size.width -
        _margin(attrs, 'inlineStart') -
        _margin(attrs, 'inlineEnd');
    return ptToTwips(width > 36 ? width : 451);
  }

  String _sectPr(
    Map<String, dynamic> attrs,
    ReadonlyAttrs rootAttrs, {
    required Map<String, String?> previousTemplates,
  }) {
    final out = StringBuffer('<w:sectPr>');
    for (final kind in const ['header', 'footer']) {
      for (final variant in templateVariants) {
        final key = templateAttrKey(kind, variant);
        final id = attrs[key];
        final previous = previousTemplates[key];
        final type = variant == templateVariantDefault ? 'default' : variant;
        if (id is String && id.isNotEmpty) {
          final rel = _templateRel(id, kind);
          if (rel != null) {
            out.write('<w:${kind}Reference w:type="$type" r:id="$rel"/>');
          }
        } else if (id == '' && previous != null && previous.isNotEmpty) {
          // Word inherits a missing reference from the previous section; an
          // empty part stops that inheritance.
          out.write('<w:${kind}Reference w:type="$type" '
              'r:id="${_templateRel('', kind)}"/>');
        }
      }
    }
    final format = rootAttrs['footnoteNumberingFormat'];
    final reset = rootAttrs['footnoteNumberingReset'];
    final numFmt = format == 'symbol'
        ? 'chicago'
        : format is String && format != 'decimal'
            ? counterStyleToNumFmt(format)
            : null;
    final restart = switch (reset) {
      'restart-per-section' => 'eachSect',
      'restart-per-page' => 'eachPage',
      _ => null,
    };
    if (numFmt != null || restart != null) {
      out.write('<w:footnotePr>');
      if (numFmt != null) out.write('<w:numFmt w:val="$numFmt"/>');
      if (restart != null) out.write('<w:numRestart w:val="$restart"/>');
      out.write('</w:footnotePr>');
    }
    final breakType = switch (attrs['sectionBreakType']) {
      'continuous' => 'continuous',
      'even-page' => 'evenPage',
      'odd-page' => 'oddPage',
      _ => null,
    };
    if (breakType != null) out.write('<w:type w:val="$breakType"/>');
    // A document without page setup leaves the page to the consumer's
    // defaults, exactly like the editor does; only explicit values are
    // written so they round-trip unchanged.
    if (const [
      'pageInlineSize',
      'pageBlockSize',
      'pageWidth',
      'pageHeight',
      'landscape'
    ].any(attrs.containsKey)) {
      final size = _pageSize(attrs);
      out.write('<w:pgSz w:w="${ptToTwips(size.width)}" '
          'w:h="${ptToTwips(size.height)}"'
          '${size.width > size.height ? ' w:orient="landscape"' : ''}/>');
    }
    final headerDistance = attrs['headerDistance'];
    final footerDistance = attrs['footerDistance'];
    if (attrs['pageMargins'] is Map ||
        attrs['margins'] is Map ||
        headerDistance is num ||
        footerDistance is num) {
      final header = headerDistance is num && headerDistance >= 0
          ? ptToTwips(headerDistance)
          : 720;
      final footer = footerDistance is num && footerDistance >= 0
          ? ptToTwips(footerDistance)
          : 720;
      out.write('<w:pgMar w:top="${ptToTwips(_margin(attrs, 'blockStart'))}" '
          'w:right="${ptToTwips(_margin(attrs, 'inlineEnd'))}" '
          'w:bottom="${ptToTwips(_margin(attrs, 'blockEnd'))}" '
          'w:left="${ptToTwips(_margin(attrs, 'inlineStart'))}" '
          'w:header="$header" w:footer="$footer" w:gutter="0"/>');
    }
    final lineNumbering = LineNumbering.fromAttr(attrs['lineNumbering']);
    if (lineNumbering != null) {
      final restart = switch (lineNumbering.mode) {
        lineNumberingContinuous => 'continuous',
        lineNumberingRestartSection => 'newSection',
        _ => 'newPage',
      };
      out.write('<w:lnNumType w:countBy="${lineNumbering.countBy}"'
          '${lineNumbering.start > 1 ? ' w:start="${lineNumbering.start - 1}"' : ''}'
          ' w:distance="${ptToTwips(lineNumbering.distance)}"'
          ' w:restart="$restart"/>');
    }
    final pageFormat = attrs['pageNumberFormat'];
    final pageStart = attrs['pageNumberStart'];
    final pageNumFmt = isPageNumberFormat(pageFormat) && pageFormat != 'decimal'
        ? counterStyleToNumFmt(pageFormat as String)
        : null;
    if (pageNumFmt != null || pageStart is num) {
      out.write('<w:pgNumType'
          '${pageNumFmt == null ? '' : ' w:fmt="$pageNumFmt"'}'
          '${pageStart is num ? ' w:start="${pageStart.toInt()}"' : ''}/>');
    }
    final count = attrs['columnCount'];
    final gap = attrs['columnGap'];
    final gapTwips = gap is num && gap >= 0 ? ptToTwips(gap) : 720;
    if (count is num && count.floor() > 1) {
      final rule = attrs['columnRule'];
      final separator =
          rule is Map && rule['style'] != 'none' && (rule['width'] ?? 1) != 0;
      if (separator &&
          (rule['style'] != 'solid' ||
              rule['width'] != 1.0 ||
              rule['color'] != '#000000')) {
        features.add('column-rule-style');
      }
      final unequal = sectionColumnWidths(attrs);
      if (unequal != null && unequal.widths.length == count.floor()) {
        out.write('<w:cols w:num="${count.floor()}" w:space="$gapTwips"'
            '${separator ? ' w:sep="1"' : ''} w:equalWidth="0">');
        for (var k = 0; k < unequal.widths.length; k++) {
          final space = k < unequal.spacings.length
              ? ' w:space="${ptToTwips(unequal.spacings[k])}"'
              : '';
          out.write('<w:col w:w="${ptToTwips(unequal.widths[k])}"$space/>');
        }
        out.write('</w:cols>');
      } else {
        out.write('<w:cols w:num="${count.floor()}" w:space="$gapTwips"'
            '${separator ? ' w:sep="1"' : ''}/>');
      }
    } else {
      out.write('<w:cols w:space="$gapTwips"/>');
    }
    if (attrs['titlePage'] == true) out.write('<w:titlePg/>');
    out.write('</w:sectPr>');
    return out.toString();
  }

  String? _templateRel(String templateId, String kind) {
    final key = '$kind:$templateId';
    final cached = _templateRels[key];
    if (cached != null) return cached;
    final root = templateId.isEmpty
        ? null
        : getTemplateContent(state, BlockId(templateId));
    if (templateId.isNotEmpty && root == null) return null;
    final number = kind == 'header' ? ++_headerCount : ++_footerCount;
    final name = '$kind$number.xml';
    final part = _Part('word/$name');
    final content = root == null
        ? '<w:p/>'
        : _blocks(_childrenOf(root, getTemplateContent), part, 9026);
    final tag = kind == 'header' ? 'hdr' : 'ftr';
    _put('word/$name', '$_xmlHeader<w:$tag $_nsDecl>$content</w:$tag>',
        '${_ctBase}wordprocessingml.$kind+xml');
    _parts[relsPartOf('word/$name')] = utf8.encode(part.relsXml());
    final rel = _document.add(kind, name);
    _templateRels[key] = rel;
    return rel;
  }

  // -- block level ----------------------------------------------------------

  String _helperParagraph({String inner = '', String? sectPr}) =>
      '<w:p><w:pPr><w:pStyle w:val="$docxHelperStyleId"/>${sectPr ?? ''}'
      '</w:pPr>$inner</w:p>';

  String _blocks(List<Block> blocks, _Part part, int widthTwips,
      {String? sectPr, bool cell = false}) {
    final out = StringBuffer();
    for (var k = 0; k < blocks.length; k++) {
      final block = blocks[k];
      final last = k == blocks.length - 1;
      final carrier =
          last && sectPr != null && _textBlocks.contains(block.type);
      out.write(
          _block(block, part, widthTwips, sectPr: carrier ? sectPr : null));
    }
    final lastType = blocks.isEmpty ? null : blocks.last.type;
    final closed = lastType != null && _textBlocks.contains(lastType);
    if (sectPr != null && !closed) {
      out.write(_helperParagraph(sectPr: sectPr));
    } else if (cell && lastType == 'table') {
      // A table cell must end with a paragraph.
      out.write(_helperParagraph());
    }
    if (out.isEmpty) out.write('<w:p/>');
    return out.toString();
  }

  String _block(Block block, _Part part, int widthTwips, {String? sectPr}) {
    switch (block.type) {
      case 'paragraph' || 'heading' || 'list-item':
        return _paragraph(block, part, sectPr: sectPr);
      case 'table':
        return _table(block, part, widthTwips);
      case 'image':
        return _imageBlock(block, part);
      case 'horizontal-line':
        return '<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" '
            'w:space="1" w:color="auto"/></w:pBdr></w:pPr></w:p>';
      case 'table-of-contents':
        return _toc(block);
      case 'text-box' || 'shape':
        return _drawingBlock(block, part);
      case 'section':
        return _blocks(_childrenOf(block, getBlock), part, widthTwips);
      default:
        final children = _childrenOf(block, getBlock);
        if (children.isNotEmpty) return _blocks(children, part, widthTwips);
        return '';
    }
  }

  // -- paragraph ------------------------------------------------------------

  String _paragraph(Block block, _Part part, {String? sectPr}) {
    final attrs = block.attrs;
    final pPr = StringBuffer();
    if (block.type == 'heading') {
      final level = attrs['level'];
      final n = level is int && level >= 1 && level <= 6 ? level : 1;
      pPr.write('<w:pStyle w:val="Heading$n"/>');
    } else if (attrs[paragraphStyleAttr] case final String id
        when id.isNotEmpty && id != normalStyleId) {
      _usedStyles.add(id);
      pPr.write('<w:pStyle w:val="${xmlEscape(id)}"/>');
    }
    pPr.write(docxKeepXml(attrs));
    if (attrs['breakBefore'] == 'page') pPr.write('<w:pageBreakBefore/>');
    pPr.write(docxWidowControlXml(attrs));
    if (block.type == 'list-item') {
      final numPr = _numPr(block);
      if (numPr != null) pPr.write(numPr);
    }
    pPr.write(docxBordersShadingXml(attrs));
    final tabs = attrs['tabStops'];
    if (tabs is List && tabs.isNotEmpty) {
      pPr.write('<w:tabs>');
      for (final raw in tabs) {
        final map = raw is Map ? raw : _tabStopToMap(raw);
        if (map == null) continue;
        final pos = map['position'];
        if (pos is! num) continue;
        final align = switch (map['alignment']) {
          'center' => 'center',
          'right' => 'right',
          'decimal' => 'decimal',
          _ => 'left',
        };
        final leader = switch (map['leader']) {
          'dot' => 'dot',
          'dash' => 'hyphen',
          'line' => 'underscore',
          _ => null,
        };
        pPr.write('<w:tab w:val="$align" w:pos="${ptToTwips(pos)}"'
            '${leader == null ? '' : ' w:leader="$leader"'}/>');
      }
      pPr.write('</w:tabs>');
    }
    final spacing = StringBuffer();
    final before = attrs['marginBlockStart'];
    final after = attrs['marginBlockEnd'];
    final line = attrs['lineHeight'];
    if (before is num) spacing.write(' w:before="${ptToTwips(before)}"');
    if (after is num) spacing.write(' w:after="${ptToTwips(after)}"');
    spacing.write(docxLineSpacingAttrs(line));
    if (spacing.isNotEmpty) pPr.write('<w:spacing$spacing/>');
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
    if (ind.isNotEmpty) pPr.write('<w:ind$ind/>');
    final align = switch (attrs['textAlign']) {
      'start' || 'left' => 'left',
      'end' || 'right' => 'right',
      'center' => 'center',
      'justify' => 'both',
      _ => null,
    };
    if (align != null) pPr.write('<w:jc w:val="$align"/>');
    final mark = StringBuffer();
    final brk = block.breakSuggestion;
    if (brk?.insertionId != null) {
      mark.write(_change('ins', brk!.insertionId!.value));
    }
    if (brk?.deletionId != null) {
      mark.write(_change('del', brk!.deletionId!.value));
    }
    mark.write(_runPropsBody(block.markAttrs ?? const {}));
    if (mark.isNotEmpty) pPr.write('<w:rPr>$mark</w:rPr>');
    if (sectPr != null) pPr.write(sectPr);

    final content = StringBuffer();
    final legacy = _legacyTargets[block.id];
    if (legacy != null) content.write(_bookmarkStart(legacy));
    // Word has no paragraph-level column break: a leading break run.
    if (attrs['breakBefore'] == 'column') {
      content.write('<w:r><w:br w:type="column"/></w:r>');
    }
    content.write(_inline(block.inlineContent?.items ?? const [], part));
    if (legacy != null) content.write(_bookmarkEnd(legacy));
    return '<w:p>${pPr.isEmpty ? '' : '<w:pPr>$pPr</w:pPr>'}$content</w:p>';
  }

  Map<String, dynamic>? _tabStopToMap(Object? raw) {
    try {
      final dynamic stop = raw;
      return {
        'position': stop.position,
        'alignment': (stop.alignment.toString().split('.').last),
        'leader': (stop.leader.toString().split('.').last),
      };
    } catch (_) {
      return null;
    }
  }

  String _change(String tag, String suggestionId) {
    final record = readSuggestionRecord(state.doc, SuggestionId(suggestionId));
    final author = xmlEscape(record?.author ?? '');
    final date = docxDate(record?.createdAt ?? 0);
    return '<w:$tag w:id="${_revision++}" w:author="$author" w:date="$date"/>';
  }

  String _changeOpen(String tag, String suggestionId) {
    final record = readSuggestionRecord(state.doc, SuggestionId(suggestionId));
    final author = xmlEscape(record?.author ?? '');
    final date = docxDate(record?.createdAt ?? 0);
    return '<w:$tag w:id="${_revision++}" w:author="$author" w:date="$date">';
  }

  // -- run properties -------------------------------------------------------

  String _runPropsBody(ReadonlyAttrs attrs, {String? style}) {
    final out = StringBuffer();
    final charStyle = attrs[characterStyleAttr];
    if (style == null && charStyle is String && charStyle.isNotEmpty) {
      _usedStyles.add(charStyle);
      style = xmlEscape(charStyle);
    }
    if (style != null) out.write('<w:rStyle w:val="$style"/>');
    final family = attrs['fontFamily'];
    if (family is String && family.trim().isNotEmpty) {
      final f = xmlEscape(family.trim());
      out.write('<w:rFonts w:ascii="$f" w:hAnsi="$f" w:eastAsia="$f" '
          'w:cs="$f"/>');
    }
    if (attrs['bold'] == true) out.write('<w:b/>');
    if (attrs['bold'] == false) out.write('<w:b w:val="0"/>');
    if (attrs['italic'] == true) out.write('<w:i/>');
    if (attrs['italic'] == false) out.write('<w:i w:val="0"/>');
    if (attrs['textTransform'] == 'uppercase') out.write('<w:caps/>');
    if (attrs['smallCaps'] == true) out.write('<w:smallCaps/>');
    if (attrs['strikethrough'] == true) out.write('<w:strike/>');
    if (attrs['hidden'] == true) out.write('<w:vanish/>');
    final color = cssToHex(attrs['color']);
    if (color != null) out.write('<w:color w:val="$color"/>');
    final spacing = attrs['letterSpacing'];
    if (spacing is num && spacing != 0) {
      out.write('<w:spacing w:val="${ptToTwips(spacing)}"/>');
    }
    final size = attrs['fontSize'];
    if (size is num && size > 0) {
      // The model stores px; w:sz is half-points.
      final halfPoints = docxHalfPointsFromFontSize(size);
      out.write('<w:sz w:val="$halfPoints"/><w:szCs w:val="$halfPoints"/>');
    }
    final highlight = attrs['highlight'];
    String? shd;
    if (highlight is String) {
      final hex = cssToHex(highlight)?.toLowerCase();
      final named = hex == null
          ? null
          : wordHighlightColors.entries
              .where((e) => e.value == hex)
              .map((e) => e.key)
              .firstOrNull;
      if (named != null) {
        out.write('<w:highlight w:val="$named"/>');
      } else if (hex != null) {
        shd = '<w:shd w:val="solid" w:color="${hex.toUpperCase()}" '
            'w:fill="auto"/>';
      }
    }
    if (attrs['underline'] == true) {
      out.write('<w:u w:val="single"/>');
    }
    final background = cssToHex(attrs['backgroundColor']);
    if (shd == null && background != null) {
      shd = '<w:shd w:val="clear" w:color="auto" w:fill="$background"/>';
    }
    if (shd != null) out.write(shd);
    final script = switch (attrs['verticalAlign']) {
      'super' => 'superscript',
      'sub' => 'subscript',
      _ => null,
    };
    if (script != null) out.write('<w:vertAlign w:val="$script"/>');
    final lang = attrs['lang'];
    if (lang is String && lang.isNotEmpty) {
      out.write('<w:lang w:val="${xmlEscape(lang)}"/>');
    }
    return out.toString();
  }

  /// `<w:rPr>` for a run (including a tracked formatting change).
  String _rPr(ReadonlyAttrs attrs, {String? style}) {
    final pending = pendingFormattingSuggestions(
        attrs, (id) => readSuggestionRecord(state.doc, id));
    final clean = <String, dynamic>{
      for (final e in attrs.entries)
        if (!isFormattingSuggestionKey(e.key)) e.key: e.value,
    };
    style ??= _linkStyle ? 'Hyperlink' : null;
    if (pending.isEmpty) {
      final body = _runPropsBody(clean, style: style);
      return body.isEmpty ? '' : '<w:rPr>$body</w:rPr>';
    }
    final proposed = resolveFormattingSuggestionTags(
      attrs,
      (_) => 'accept',
      (id) => readSuggestionRecord(state.doc, id),
    );
    final newest = pending.last.record;
    final body = _runPropsBody(proposed, style: style);
    final old = _runPropsBody(clean, style: style);
    return '<w:rPr>$body<w:rPrChange w:id="${_revision++}" '
        'w:author="${xmlEscape(newest.author)}" '
        'w:date="${docxDate(newest.createdAt)}"><w:rPr>$old</w:rPr>'
        '</w:rPrChange></w:rPr>';
  }

  // -- inline content -------------------------------------------------------

  String _inline(List<InlineItem> items, _Part part) {
    final pieces = <_Piece>[];
    for (final item in items) {
      final attrs = item.attrs;
      final link = attrs['link'] is String ? attrs['link'] as String : null;
      final ins = attrs[insertionSuggestionAttr] is String &&
              state.doc.suggestions
                  .containsKey(attrs[insertionSuggestionAttr] as String)
          ? attrs[insertionSuggestionAttr] as String
          : null;
      final del = attrs[deletionSuggestionAttr] is String &&
              state.doc.suggestions
                  .containsKey(attrs[deletionSuggestionAttr] as String)
          ? attrs[deletionSuggestionAttr] as String
          : null;
      final runAttrs = <String, dynamic>{
        for (final e in attrs.entries)
          if (e.key != insertionSuggestionAttr &&
              e.key != deletionSuggestionAttr &&
              e.key != 'link')
            e.key: e.value,
      };
      final deleted = del != null;
      _linkStyle = link != null;
      final xml = _itemXml(item, runAttrs, deleted, part);
      _linkStyle = false;
      if (xml == null) continue;
      pieces.add(_Piece(
        xml.xml,
        link: link,
        ins: ins,
        del: del,
        marker: xml.marker,
      ));
    }
    // Markers adopt the wrappers of their neighbours when both agree, so a
    // bookmark inside a link does not split the hyperlink.
    for (var k = 0; k < pieces.length; k++) {
      if (!pieces[k].marker) continue;
      _Piece? prev;
      _Piece? next;
      for (var j = k - 1; j >= 0; j--) {
        if (!pieces[j].marker) {
          prev = pieces[j];
          break;
        }
      }
      for (var j = k + 1; j < pieces.length; j++) {
        if (!pieces[j].marker) {
          next = pieces[j];
          break;
        }
      }
      if (prev != null && next != null) {
        pieces[k].link = prev.link == next.link ? prev.link : null;
        pieces[k].ins = prev.ins == next.ins ? prev.ins : null;
        pieces[k].del = prev.del == next.del ? prev.del : null;
      }
    }

    final out = StringBuffer();
    var k = 0;
    while (k < pieces.length) {
      final link = pieces[k].link;
      var j = k;
      while (j < pieces.length && pieces[j].link == link) {
        j++;
      }
      final inner = _tracked(pieces.sublist(k, j));
      if (link == null) {
        out.write(inner);
      } else if (link.startsWith('#')) {
        out.write('<w:hyperlink w:anchor="'
            '${xmlEscape(_bookmarkName(link.substring(1)))}" w:history="1">'
            '$inner</w:hyperlink>');
      } else {
        final rel = part.add('hyperlink', link, external: true);
        out.write('<w:hyperlink r:id="$rel" w:history="1">$inner'
            '</w:hyperlink>');
      }
      k = j;
    }
    return out.toString();
  }

  String _tracked(List<_Piece> pieces) {
    final out = StringBuffer();
    var k = 0;
    while (k < pieces.length) {
      final ins = pieces[k].ins;
      var j = k;
      while (j < pieces.length && pieces[j].ins == ins) {
        j++;
      }
      final group = pieces.sublist(k, j);
      final inner = StringBuffer();
      var m = 0;
      while (m < group.length) {
        final del = group[m].del;
        var n = m;
        while (n < group.length && group[n].del == del) {
          n++;
        }
        final xml = group.sublist(m, n).map((p) => p.xml).join();
        inner.write(
            del == null ? xml : '${_changeOpen('del', del)}$xml</w:del>');
        m = n;
      }
      out.write(
          ins == null ? inner : '${_changeOpen('ins', ins)}$inner</w:ins>');
      k = j;
    }
    return out.toString();
  }

  ({String xml, bool marker})? _itemXml(
      InlineItem item, Map<String, dynamic> attrs, bool deleted, _Part part) {
    if (item is TextItem) {
      return (xml: _textRuns(item.text, attrs, deleted), marker: false);
    }
    final embed = item as EmbedItem;
    final props = embed.properties;
    String run(String inner, {String? style}) =>
        '<w:r>${_rPr(attrs, style: style)}$inner</w:r>';
    switch (embed.embedType) {
      case hardBreakEmbedType:
        return (xml: run('<w:br/>'), marker: false);
      case tabEmbedType:
        return (xml: run('<w:tab/>'), marker: false);
      case inlineImageEmbedType:
        final drawing = _imageDrawing(
          props['src'],
          props['width'],
          props['height'],
          props['alt'],
          part,
          inlineName: true,
        );
        return drawing == null ? null : (xml: run(drawing), marker: false);
      case footnoteAnchorEmbedType:
        final id = props['contentBlockId'];
        final body = id is String ? getEmbedContent(state, BlockId(id)) : null;
        if (body == null) return null;
        if (props['noteKind'] == endnoteNoteKind) {
          final number = _endnotes.length + 1;
          _endnotes.add(_footnoteXml(number, body, endnote: true));
          return (
            xml: run('<w:endnoteReference w:id="$number"/>',
                style: 'EndnoteReference'),
            marker: false,
          );
        }
        final number = _footnotes.length + 1;
        _footnotes.add(_footnoteXml(number, body));
        return (
          xml: run('<w:footnoteReference w:id="$number"/>',
              style: 'FootnoteReference'),
          marker: false,
        );
      case pageFieldEmbedType:
        final kind = props['fieldKind'] == 'page-count' ? 'NUMPAGES' : 'PAGE';
        final format =
            counterStyleToFieldSwitch(props['numberStyle'] as String?);
        final instr = ' $kind${format == null ? '' : ' \\* $format'} ';
        final value = resolvePageFieldText(
          fieldKind: kind == 'PAGE' ? 'page-number' : 'page-count',
          pageNumber: 1,
          pageCount: 1,
          numberStyle: props['numberStyle'] as String? ?? 'decimal',
        );
        return (xml: _field(instr, value, attrs, deleted), marker: false);
      case crossReferenceEmbedType:
        return (xml: _crossReference(props, attrs, deleted), marker: false);
      case bookmarkStartEmbedType:
        final id = props['bookmarkId'];
        if (id is! String) return null;
        return (xml: _bookmarkStart(id), marker: true);
      case bookmarkEndEmbedType:
        final id = props['bookmarkId'];
        if (id is! String) return null;
        return (xml: _bookmarkEnd(id), marker: true);
      case commentStartEmbedType:
        final id = props['commentId'];
        if (id is! String || !_comments.containsKey(id)) return null;
        final numbers = _commentIdsFor(id);
        return (
          xml: numbers.map((n) => '<w:commentRangeStart w:id="$n"/>').join(),
          marker: true,
        );
      case commentEndEmbedType:
        final id = props['commentId'];
        if (id is! String || !_comments.containsKey(id)) return null;
        final numbers = _commentIdsFor(id);
        return (
          xml: [
            for (final n in numbers)
              '<w:commentRangeEnd w:id="$n"/><w:r><w:rPr><w:rStyle '
                  'w:val="CommentReference"/></w:rPr><w:commentReference '
                  'w:id="$n"/></w:r>',
          ].join(),
          marker: true,
        );
      default:
        return null;
    }
  }

  String _textRuns(String text, Map<String, dynamic> attrs, bool deleted) {
    final rPr = _rPr(attrs);
    final out = StringBuffer('<w:r>$rPr');
    final tag = deleted ? 'w:delText' : 'w:t';
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isEmpty) return;
      out.write('<$tag xml:space="preserve">${xmlText(buffer.toString())}'
          '</$tag>');
      buffer.clear();
    }

    for (final rune in text.runes) {
      if (rune == 0x09) {
        flush();
        out.write('<w:tab/>');
      } else if (rune == 0x0A) {
        flush();
        out.write('<w:br/>');
      } else if (rune == 0x2011) {
        flush();
        out.write('<w:noBreakHyphen/>');
      } else if (rune == 0xAD) {
        flush();
        out.write('<w:softHyphen/>');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    flush();
    out.write('</w:r>');
    return out.toString();
  }

  String _field(
      String instr, String result, Map<String, dynamic> attrs, bool deleted,
      {bool dirty = false}) {
    final rPr = _rPr(attrs);
    final instrTag = deleted ? 'w:delInstrText' : 'w:instrText';
    final textTag = deleted ? 'w:delText' : 'w:t';
    return '<w:r>$rPr<w:fldChar w:fldCharType="begin"'
        '${dirty ? ' w:dirty="true"' : ''}/></w:r>'
        '<w:r>$rPr<$instrTag xml:space="preserve">${xmlText(instr)}'
        '</$instrTag></w:r>'
        '<w:r>$rPr<w:fldChar w:fldCharType="separate"/></w:r>'
        '${result.isEmpty ? '' : '<w:r>$rPr<$textTag xml:space="preserve">'
            '${xmlText(result)}</$textTag></w:r>'}'
        '<w:r>$rPr<w:fldChar w:fldCharType="end"/></w:r>';
  }

  String _crossReference(
      Map<String, dynamic> props, Map<String, dynamic> attrs, bool deleted) {
    final mode = props['refMode'] as String? ?? 'text';
    var bookmarkId = props['bookmarkId'] as String?;
    final targetId = props['targetId'] as String?;
    if (bookmarkId == null && targetId != null) {
      bookmarkId = _legacyTargets[BlockId(targetId)];
    }
    if (bookmarkId == null) {
      return _textRuns(brokenCrossReferenceText, attrs, deleted);
    }
    _needsFieldUpdate = true;
    final name = _bookmarkName(bookmarkId);
    String instr;
    String result;
    if (mode == 'page') {
      final format = counterStyleToFieldSwitch(props['numberStyle'] as String?);
      instr = ' PAGEREF $name \\h${format == null ? '' : ' \\* $format'} ';
      result = '1';
    } else {
      instr = ' REF $name${mode == 'number' ? ' \\r' : ''} \\h ';
      _bookmarkRanges ??= collectBookmarks(state);
      final legacy = props['bookmarkId'] == null && targetId != null;
      result = resolveCrossReference(
        state,
        _modelCounters,
        CrossReferenceProps(
          bookmarkId: legacy ? null : bookmarkId,
          targetId: legacy ? BlockId(targetId) : null,
          refMode: mode,
        ),
        bookmarks: _bookmarkRanges,
      );
    }
    return _field(instr, result, attrs, deleted);
  }

  void _collectLegacyTargets() {
    void scan(Block block) {
      for (final item in block.inlineContent?.items ?? const <InlineItem>[]) {
        if (item is! EmbedItem || item.embedType != crossReferenceEmbedType) {
          continue;
        }
        if (item.properties['bookmarkId'] is String) continue;
        final target = item.properties['targetId'];
        if (target is String) {
          _legacyTargets.putIfAbsent(
              BlockId(target), () => 'TwRef${_legacyTargets.length + 1}');
        }
      }
    }

    for (final block in state.doc.blocks.keys) {
      final b = getBlock(state, BlockId(block));
      if (b != null) scan(b);
    }
    for (final block in state.doc.embedContents.keys) {
      final b = getEmbedContent(state, BlockId(block));
      if (b != null) scan(b);
    }
    for (final block in state.doc.templateContents.keys) {
      final b = getTemplateContent(state, BlockId(block));
      if (b != null) scan(b);
    }
  }

  String _bookmarkName(String id) => _bookmarkNames.putIfAbsent(id, () {
        var name = bookmarkIdToName(id) ?? '_TwB${_bookmarkNames.length + 1}';
        var n = 1;
        while (!_usedNames.add(name)) {
          name = '_TwB${_bookmarkNames.length + n++}';
        }
        return name;
      });

  String _bookmarkStart(String id) {
    final number = _bookmarkNumbers.putIfAbsent(id, () => _bookmarkNumber++);
    return '<w:bookmarkStart w:id="$number" '
        'w:name="${xmlEscape(_bookmarkName(id))}"/>';
  }

  String _bookmarkEnd(String id) {
    final number = _bookmarkNumbers.putIfAbsent(id, () => _bookmarkNumber++);
    return '<w:bookmarkEnd w:id="$number"/>';
  }

  List<int> _commentIdsFor(String id) {
    final main = _commentNumbers.putIfAbsent(id, () => _commentNumber++);
    final replies = _replyNumbers.putIfAbsent(id, () {
      final count = _comments[id]!.replies.length;
      return [for (var k = 0; k < count; k++) _commentNumber++];
    });
    return [main, ...replies];
  }

  // -- footnotes ------------------------------------------------------------

  String _footnoteXml(int number, Block body, {bool endnote = false}) {
    final children = _childrenOf(body, getEmbedContent);
    final saved = _inMainStory;
    _inMainStory = false;
    final tag = endnote ? 'endnote' : 'footnote';
    final style = endnote ? 'EndnoteReference' : 'FootnoteReference';
    final notesPart = endnote ? _endnotesPart : _footnotesPart;
    final out = StringBuffer('<w:$tag w:id="$number">');
    var first = true;
    for (final child in children) {
      if (first && _textBlocks.contains(child.type)) {
        first = false;
        final xml = _paragraph(child, notesPart);
        // Insert the reference mark and Word's customary space.
        final insertAt = xml.contains('</w:pPr>')
            ? xml.indexOf('</w:pPr>') + 8
            : xml.indexOf('>') + 1;
        out.write(xml.substring(0, insertAt));
        out.write('<w:r><w:rPr><w:rStyle w:val="$style"/></w:rPr>'
            '<w:${tag}Ref/></w:r><w:r><w:t xml:space="preserve"> </w:t>'
            '</w:r>');
        out.write(xml.substring(insertAt));
        continue;
      }
      out.write(_block(child, notesPart, 9026));
    }
    if (first && children.isEmpty) {
      out.write('<w:p><w:r><w:rPr><w:rStyle w:val="$style"/>'
          '</w:rPr><w:${tag}Ref/></w:r><w:r><w:t xml:space="preserve"> '
          '</w:t></w:r></w:p>');
    }
    out.write('</w:$tag>');
    _inMainStory = saved;
    return out.toString();
  }

  // -- comments -------------------------------------------------------------

  void _writeComments() {
    // Orphaned comments (no markers in any tree) are anchored nowhere; Word
    // needs a range, so they are written only when referenced.
    if (_commentNumbers.isEmpty) return;
    final comments = StringBuffer();
    final extended = StringBuffer();
    var para = 0;
    String paragraphs(String body, String paraId) {
      final lines = body.split('\n');
      final out = StringBuffer();
      for (var k = 0; k < lines.length; k++) {
        final last = k == lines.length - 1;
        out.write('<w:p${last ? ' w14:paraId="$paraId" '
                'w14:textId="77777777"' : ''}><w:pPr><w:pStyle '
            'w:val="CommentText"/></w:pPr>');
        if (k == 0) {
          out.write('<w:r><w:rPr><w:rStyle w:val="CommentReference"/>'
              '</w:rPr><w:annotationRef/></w:r>');
        }
        if (lines[k].isNotEmpty) {
          out.write('<w:r><w:t xml:space="preserve">${xmlText(lines[k])}'
              '</w:t></w:r>');
        }
        out.write('</w:p>');
      }
      return out.toString();
    }

    String initials(String author) => author
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .map((p) => p.substring(0, 1).toUpperCase())
        .take(3)
        .join();

    for (final entry in _commentNumbers.entries) {
      final comment = _comments[entry.key]!;
      final paraId = (++para).toRadixString(16).toUpperCase().padLeft(8, '0');
      comments.write('<w:comment w:id="${entry.value}" '
          'w:author="${xmlEscape(comment.author)}" '
          'w:date="${docxDate(comment.createdAt)}" '
          'w:initials="${xmlEscape(initials(comment.author))}">'
          '${paragraphs(comment.body, paraId)}</w:comment>');
      extended.write('<w15:commentEx w15:paraId="$paraId" '
          'w15:done="${comment.resolved ? 1 : 0}"/>');
      final replies = _replyNumbers[entry.key] ?? const [];
      for (var k = 0; k < replies.length && k < comment.replies.length; k++) {
        final reply = comment.replies[k];
        final replyPara =
            (++para).toRadixString(16).toUpperCase().padLeft(8, '0');
        comments.write('<w:comment w:id="${replies[k]}" '
            'w:author="${xmlEscape(reply.author)}" '
            'w:date="${docxDate(reply.createdAt)}" '
            'w:initials="${xmlEscape(initials(reply.author))}">'
            '${paragraphs(reply.body, replyPara)}</w:comment>');
        extended.write('<w15:commentEx w15:paraId="$replyPara" '
            'w15:paraIdParent="$paraId" w15:done="0"/>');
      }
    }
    _document.add('comments', 'comments.xml');
    _put(
        'word/comments.xml',
        '$_xmlHeader<w:comments $_nsDecl>$comments</w:comments>',
        '${_ctBase}wordprocessingml.comments+xml');
    _document.add(_relCommentsExtended, 'commentsExtended.xml');
    _put(
        'word/commentsExtended.xml',
        '$_xmlHeader<w15:commentsEx $_nsDecl>$extended</w15:commentsEx>',
        '${_ctBase}wordprocessingml.commentsExtended+xml');
  }

  // -- tables ---------------------------------------------------------------

  String _table(Block table, _Part part, int widthTwips) {
    final rows = _childrenOf(table, getBlock);
    final rawWidths = table.attrs['columnWidths'];
    var columns = rawWidths is List ? rawWidths.length : 0;
    final rowCells = [
      for (final row in rows) _childrenOf(row, getBlock),
    ];
    // Grid occupancy (HTML-style spans: covered slots have no cell block).
    final freeAtRow = <int>[];
    final layout = <List<({Block? cell, int col, int span, bool covered})>>[];
    for (var r = 0; r < rows.length; r++) {
      final line = <({Block? cell, int col, int span, bool covered})>[];
      var c = 0;
      var index = 0;
      final cells = rowCells[r];
      while (index < cells.length) {
        if (c < freeAtRow.length && freeAtRow[c] > r) {
          final span = _coverSpan(layout, r, c);
          line.add((cell: null, col: c, span: span, covered: true));
          c += span;
          continue;
        }
        final cell = cells[index++];
        final colSpan = _span(cell.attrs['colSpan']);
        final rowSpan = _span(cell.attrs['rowSpan']);
        line.add((cell: cell, col: c, span: colSpan, covered: false));
        for (var k = 0; k < colSpan; k++) {
          while (freeAtRow.length <= c + k) {
            freeAtRow.add(0);
          }
          final until = r + rowSpan;
          if (until > freeAtRow[c + k]) freeAtRow[c + k] = until;
        }
        c += colSpan;
      }
      // Trailing covered slots.
      while (c < freeAtRow.length) {
        if (freeAtRow[c] > r) {
          final span = _coverSpan(layout, r, c);
          line.add((cell: null, col: c, span: span, covered: true));
          c += span;
        } else {
          c++;
        }
      }
      if (c > columns) columns = c;
      layout.add(line);
    }
    final widths = <int>[];
    if (rawWidths is List &&
        rawWidths.length == columns &&
        rawWidths.every((w) => w is num && w > 0)) {
      final total = rawWidths.fold<num>(0, (a, b) => a + (b as num));
      for (final w in rawWidths) {
        widths.add(((w as num) / total * widthTwips).round());
      }
    } else {
      for (var k = 0; k < columns; k++) {
        widths.add(columns == 0 ? widthTwips : (widthTwips / columns).round());
      }
    }
    final header = table.attrs['headerRowCount'];
    final headerRows = header is int ? header : 0;
    const border = 'w:val="single" w:sz="4" w:space="0" w:color="DADCE0"';
    final tblW = table.attrs['autofit'] == 'content'
        ? '<w:tblW w:w="0" w:type="auto"/>'
        : '<w:tblW w:w="5000" w:type="pct"/>';
    final out = StringBuffer('<w:tbl><w:tblPr>$tblW'
        '<w:tblBorders><w:top $border/><w:left $border/><w:bottom $border/>'
        '<w:right $border/><w:insideH $border/><w:insideV $border/>'
        '</w:tblBorders><w:tblLayout w:type="'
        '${table.attrs['autofit'] == 'content' ? 'autofit' : 'fixed'}"/>'
        '<w:tblLook w:val="04A0" '
        'w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" '
        'w:noHBand="0" w:noVBand="1"/></w:tblPr><w:tblGrid>');
    for (final w in widths) {
      out.write('<w:gridCol w:w="$w"/>');
    }
    out.write('</w:tblGrid>');
    for (var r = 0; r < rows.length; r++) {
      out.write('<w:tr>');
      final rowFormat = docxRowFormattingXml(rows[r].attrs);
      if (r < headerRows || rowFormat.isNotEmpty) {
        out.write('<w:trPr>$rowFormat'
            '${r < headerRows ? '<w:tblHeader/>' : ''}</w:trPr>');
      }
      for (final slot in layout[r]) {
        var width = 0;
        for (var k = slot.col;
            k < slot.col + slot.span && k < widths.length;
            k++) {
          width += widths[k];
        }
        final tcPr = StringBuffer('<w:tcW w:w="$width" w:type="dxa"/>');
        if (slot.span > 1) tcPr.write('<w:gridSpan w:val="${slot.span}"/>');
        if (slot.covered) {
          tcPr.write('<w:vMerge/>');
          out.write('<w:tc><w:tcPr>$tcPr</w:tcPr><w:p/></w:tc>');
          continue;
        }
        final cell = slot.cell!;
        if (_span(cell.attrs['rowSpan']) > 1) {
          tcPr.write('<w:vMerge w:val="restart"/>');
        }
        tcPr.write(docxCellFormattingXml(cell.attrs));
        out.write('<w:tc><w:tcPr>$tcPr</w:tcPr>');
        out.write(
            _blocks(_childrenOf(cell, getBlock), part, width, cell: true));
        out.write('</w:tc>');
      }
      out.write('</w:tr>');
    }
    out.write('</w:tbl>');
    return out.toString();
  }

  int _coverSpan(
      List<List<({Block? cell, int col, int span, bool covered})>> layout,
      int row,
      int col) {
    for (var r = row - 1; r >= 0; r--) {
      for (final slot in layout[r]) {
        if (slot.col == col) return slot.span;
      }
    }
    return 1;
  }

  int _span(Object? value) =>
      value is num && value.isFinite && value >= 1 ? value.floor() : 1;

  // -- drawings -------------------------------------------------------------

  String? _imageRel(Object? src, _Part part) {
    if (src is! String || src.trim().isEmpty) return null;
    final decoded = decodeImageDataUrl(src);
    if (decoded != null) {
      final type = sniffImageType(decoded.bytes) ?? decoded.mediaType;
      if (!docxRasterMediaTypes.containsValue(type)) {
        features.add('image-format');
        return null;
      }
      final target = _mediaBySource.putIfAbsent(src, () {
        final ext = extensionForMediaType(type);
        _mediaExtensions.add(ext);
        final name = 'media/image${++_mediaCount}.$ext';
        _parts['word/$name'] = decoded.bytes;
        return name;
      });
      final relative = part.name.startsWith('word/') ? target : 'word/$target';
      return 'embed:${part.add('image', relative)}';
    }
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(src.trim())) {
      features.add('external-image');
      return 'link:${part.add('image', src.trim(), external: true)}';
    }
    features.add('image-format');
    return null;
  }

  String? _imageDrawing(
    Object? src,
    Object? width,
    Object? height,
    Object? alt,
    _Part part, {
    bool inlineName = false,
    String? wrap,
  }) {
    final rel = _imageRel(src, part);
    if (rel == null) return null;
    final w = width is num && width > 0 ? width : 100;
    final h = height is num && height > 0 ? height : 100;
    final cx = ptToEmu(w);
    final cy = ptToEmu(h);
    final id = _docPr++;
    final name = inlineName ? 'Inline Image $id' : 'Image $id';
    final descr =
        alt is String && alt.isNotEmpty ? ' descr="${xmlEscape(alt)}"' : '';
    final blipAttr = rel.startsWith('embed:')
        ? 'r:embed="${rel.substring(6)}"'
        : 'r:link="${rel.substring(5)}"';
    final graphic = '<wp:docPr id="$id" name="$name"$descr/>'
        '<wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/>'
        '</wp:cNvGraphicFramePr><a:graphic><a:graphicData '
        'uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic><pic:nvPicPr><pic:cNvPr id="0" name="$name"/><pic:cNvPicPr/>'
        '</pic:nvPicPr><pic:blipFill><a:blip $blipAttr/><a:stretch>'
        '<a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm>'
        '<a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
        '</a:graphicData></a:graphic>';
    if (wrap == null) {
      return '<w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
          '<wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" t="0" r="0" '
          'b="0"/>$graphic</wp:inline></w:drawing>';
    }
    return '<w:drawing><wp:anchor distT="0" distB="0" distL="114300" '
        'distR="114300" simplePos="0" relativeHeight="${251658240 + id}" '
        'behindDoc="0" locked="0" layoutInCell="1" allowOverlap="1">'
        '<wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="column">'
        '<wp:align>$wrap</wp:align></wp:positionH><wp:positionV '
        'relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset>'
        '</wp:positionV><wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" '
        't="0" r="0" b="0"/><wp:wrapSquare wrapText="bothSides"/>$graphic'
        '</wp:anchor></w:drawing>';
  }

  String _imageBlock(Block block, _Part part) {
    final a = block.attrs;
    final wrap = a['wrap'] == 'left' || a['wrap'] == 'right'
        ? a['wrap'] as String
        : null;
    final drawing = _imageDrawing(
        a['src'], a['width'], a['height'], a['alt'], part,
        wrap: wrap);
    if (drawing == null) return '';
    if (wrap != null) return _helperParagraph(inner: '<w:r>$drawing</w:r>');
    return '<w:p><w:r>$drawing</w:r></w:p>';
  }

  String _drawingBlock(Block block, _Part part) {
    final a = block.attrs;
    num dim(String key, num fallback) {
      final v = a[key];
      return v is num && v > 0 ? v : fallback;
    }

    final isText = block.type == 'text-box';
    final kind = isText ? null : (a['shapeKind'] as String? ?? 'rectangle');
    final cx = ptToEmu(dim('width', isText ? 180 : 160));
    final cy = ptToEmu(dim('height', isText ? 72 : 96));
    final id = _docPr++;
    final geometry = switch (kind) {
      'ellipse' => 'ellipse',
      'line' => 'line',
      _ => 'rect',
    };
    String fill(Object? color) {
      final hex = cssToHex(color);
      return hex == null
          ? '<a:noFill/>'
          : '<a:solidFill><a:srgbClr val="$hex"/></a:solidFill>';
    }

    final outlineWidth = a['outlineWidth'];
    final lineWidth = ptToEmu(outlineWidth is num ? outlineWidth : 1);
    final items = block.inlineContent?.items ?? const <InlineItem>[];
    final text = items.isEmpty && !isText
        ? ''
        : '<wps:txbx><w:txbxContent><w:p>${_inline(items, part)}</w:p>'
            '</w:txbxContent></wps:txbx>';
    final shape = '<wps:wsp><wps:cNvSpPr${isText ? ' txBox="1"' : ''}/>'
        '<wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/>'
        '</a:xfrm><a:prstGeom prst="$geometry"><a:avLst/></a:prstGeom>'
        '${fill(a['fill'])}<a:ln w="$lineWidth">${fill(a['outline'])}</a:ln>'
        '</wps:spPr>$text<wps:bodyPr rot="0" vert="horz" wrap="square" '
        'lIns="91440" tIns="45720" rIns="91440" bIns="45720" anchor="t">'
        '<a:noAutofit/></wps:bodyPr></wps:wsp>';
    final name = isText ? 'Text Box $id' : 'Shape $id';
    final drawing = '<mc:AlternateContent><mc:Choice Requires="wps">'
        '<w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
        '<wp:extent cx="$cx" cy="$cy"/><wp:effectExtent l="0" t="0" r="0" '
        'b="0"/><wp:docPr id="$id" name="$name"/><wp:cNvGraphicFramePr/>'
        '<a:graphic><a:graphicData uri="$nsWps">$shape</a:graphicData>'
        '</a:graphic></wp:inline></w:drawing></mc:Choice></mc:AlternateContent>';
    final jc = switch (a['alignment']) {
      'center' => '<w:pPr><w:jc w:val="center"/></w:pPr>',
      'inline-end' => '<w:pPr><w:jc w:val="right"/></w:pPr>',
      _ => '',
    };
    return '<w:p>$jc<w:r>$drawing</w:r></w:p>';
  }

  // -- table of contents ----------------------------------------------------

  String _toc(Block block) {
    _needsFieldUpdate = true;
    final raw = block.attrs['levels'];
    final levels = raw is List
        ? raw.whereType<int>().where((l) => l >= 1 && l <= 6).toList()
        : <int>[1, 2, 3, 4, 5, 6];
    if (levels.isEmpty) levels.addAll([1, 2, 3, 4, 5, 6]);
    levels.sort();
    final from = levels.first;
    final to = levels.last;
    if (to - from + 1 != levels.length) features.add('toc-options');
    final leader = block.attrs['leader'];
    if (leader != null && leader != 'dot') features.add('toc-options');
    final showNumbers = block.attrs['showPageNumbers'] != false;
    final instr =
        ' TOC \\o "$from-$to" \\h \\z \\u${showNumbers ? '' : ' \\n'} ';
    final step = block.attrs['indentStep'];
    final indent = step is num && step > 0 ? step : 18;

    final entries = <({int level, String text})>[];
    for (final b in _documentOrder()) {
      if (b.type != 'heading') continue;
      final level = b.attrs['level'];
      if (level is! int || !levels.contains(level)) continue;
      final content = b.inlineContent;
      if (content == null) continue;
      final text = extractText(
        state,
        createSpan(createPosition(b.id, 0),
            createPosition(b.id, inlineContentLength(content))),
        (_) => '',
        SuggestionView.finalView,
      ).trim();
      if (text.isNotEmpty) entries.add((level: level, text: text));
    }
    const begin = '<w:r><w:fldChar w:fldCharType="begin" w:dirty="true"/>'
        '</w:r>';
    final instrRun = '<w:r><w:instrText xml:space="preserve">'
        '${xmlText(instr)}</w:instrText></w:r>'
        '<w:r><w:fldChar w:fldCharType="separate"/></w:r>';
    const end = '<w:r><w:fldChar w:fldCharType="end"/></w:r>';
    if (entries.isEmpty) return '<w:p>$begin$instrRun$end</w:p>';
    final out = StringBuffer();
    for (var k = 0; k < entries.length; k++) {
      final e = entries[k];
      final ind = ptToTwips((e.level - from) * indent);
      out.write('<w:p><w:pPr>${ind > 0 ? '<w:ind w:left="$ind"/>' : ''}'
          '</w:pPr>');
      if (k == 0) out.write('$begin$instrRun');
      out.write('<w:r><w:t xml:space="preserve">${xmlText(e.text)}</w:t>'
          '</w:r>');
      if (k == entries.length - 1) out.write(end);
      out.write('</w:p>');
    }
    return out.toString();
  }

  Iterable<Block> _documentOrder() sync* {
    final root = getBlock(state, state.rootId);
    if (root == null) return;
    Iterable<Block> visit(Block block) sync* {
      yield block;
      for (final child in _childrenOf(block, getBlock)) {
        yield* visit(child);
      }
    }

    yield* visit(root);
  }

  // -- numbering ------------------------------------------------------------

  String? _numPr(Block block) {
    final listId = block.attrs['listId'];
    if (listId is! String) return null;
    final levelRaw = block.attrs['listLevel'];
    final level = (levelRaw is num && levelRaw.isFinite ? levelRaw.floor() : 0)
        .clamp(0, 8);
    final list = _lists.putIfAbsent(listId, () {
      final abstractId = _lists.length;
      final def = _listDefs[listId] ??
          const ListDef(levels: [
            ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
          ]);
      _abstractXml.add(_abstractNum(abstractId, def));
      final numId = _nextNumId++;
      _numXml.add('<w:num w:numId="$numId"><w:abstractNumId '
          'w:val="$abstractId"/></w:num>');
      return _NumState(abstractId, numId);
    });
    if (_inMainStory) {
      // Simulate Word's counters; where they would disagree with the
      // editor's, restart through a new w:num with a start override.
      final model = _modelCounters[block.id]?.value;
      final counters = _wordCounters.putIfAbsent(
          list.abstractId, () => List<int?>.filled(9, null));
      final pending =
          _pendingOverrides.putIfAbsent(list.numId, () => <int, int>{});
      final def = _listDefs[listId];
      final start = def == null || def.levels.isEmpty
          ? 1
          : def.levels[level.clamp(0, def.levels.length - 1)].start;
      var value = pending.remove(level) ??
          (counters[level] == null ? start : counters[level]! + 1);
      if (model != null && model != value) {
        final numId = _nextNumId++;
        _numXml.add('<w:num w:numId="$numId"><w:abstractNumId '
            'w:val="${list.abstractId}"/><w:lvlOverride w:ilvl="$level">'
            '<w:startOverride w:val="$model"/></w:lvlOverride></w:num>');
        list.numId = numId;
        _pendingOverrides[numId] = <int, int>{};
        value = model;
      }
      counters[level] = value;
      for (var k = level + 1; k < 9; k++) {
        counters[k] = null;
      }
    }
    return '<w:numPr><w:ilvl w:val="$level"/><w:numId w:val="${list.numId}"/>'
        '</w:numPr>';
  }

  String _abstractNum(int id, ListDef def) {
    final out = StringBuffer('<w:abstractNum w:abstractNumId="$id">'
        '<w:multiLevelType w:val="hybridMultilevel"/>');
    for (var level = 0; level < 9; level++) {
      final cfg = def.levels.isEmpty
          ? const ListLevelConfig(
              style: 'decimal', start: 1, restart: 'after-break')
          : def.levels[level.clamp(0, def.levels.length - 1)];
      final fmt = counterStyleToNumFmt(cfg.style);
      final text = switch (cfg.style) {
        'disc' => '•',
        'circle' => '◦',
        'square' => '▪',
        _ => '%${level + 1}.',
      };
      out.write('<w:lvl w:ilvl="$level"><w:start w:val="${cfg.start}"/>'
          '<w:numFmt w:val="$fmt"/>'
          '${cfg.restart == 'never' ? '<w:lvlRestart w:val="0"/>' : ''}'
          '<w:lvlText w:val="$text"/><w:lvlJc w:val="left"/><w:pPr>'
          '<w:ind w:left="${720 * (level + 1)}" w:hanging="360"/></w:pPr>'
          '</w:lvl>');
    }
    out.write('</w:abstractNum>');
    return out.toString();
  }

  String _numberingXml() => '$_xmlHeader<w:numbering $_nsDecl>'
      '${_abstractXml.join()}${_numXml.join()}</w:numbering>';

  // -- package parts --------------------------------------------------------

  /// The document's named style table (`state/named_styles.dart`) as
  /// `<w:style>` entries: every style it stores or the content references,
  /// with their `basedOn` ancestors. Normal and the headings are written by
  /// [_stylesXml] itself (with a modified definition when stored).
  String _namedStylesXml() {
    final styles = namedStylesOfDoc(state.doc);
    final stored = storedNamedStyles(state.doc);
    const fixed = {
      normalStyleId,
      'DefaultParagraphFont',
      'Hyperlink',
      'FootnoteText',
      'FootnoteReference',
      'EndnoteText',
      'EndnoteReference',
      'CommentText',
      'CommentReference',
      docxHelperStyleId,
    };
    final wanted = <String>{};
    void want(String? id) {
      if (id == null || fixed.contains(id) || !wanted.add(id)) return;
      final style = styles[id];
      if (style == null) {
        wanted.remove(id);
        return;
      }
      want(style.basedOn);
      want(style.next);
    }

    for (final id in [...stored.keys, ..._usedStyles]) {
      if (headingLevelOfStyleId(id) == null) want(id);
    }
    final out = StringBuffer();
    for (final id in wanted) {
      out.write(docxNamedStyleXml(styles[id]!, _runPropsBody));
    }
    return out.toString();
  }

  String _stylesXml() {
    final stored = storedNamedStyles(state.doc);
    final headings = StringBuffer();
    for (var level = 1; level <= 6; level++) {
      final modified = stored[headingStyleId(level)];
      if (modified != null) {
        headings.write(docxNamedStyleXml(modified, _runPropsBody,
            outlineLevel: level - 1));
        continue;
      }
      final size = docxHalfPointsFromFontSize(docxHeadingSizes[level]!);
      headings.write('<w:style w:type="paragraph" w:styleId="Heading$level">'
          '<w:name w:val="heading $level"/><w:basedOn w:val="Normal"/>'
          '<w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/>'
          '<w:pPr><w:keepNext/><w:outlineLvl w:val="${level - 1}"/></w:pPr>'
          '<w:rPr><w:b/><w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr>'
          '</w:style>');
    }
    final font = docxBaselineFont;
    final size = (docxBaselineFontSize * 2).round();
    return '$_xmlHeader<w:styles $_nsDecl><w:docDefaults><w:rPrDefault>'
        '<w:rPr><w:rFonts w:ascii="$font" w:hAnsi="$font" w:eastAsia="$font" '
        'w:cs="$font"/><w:sz w:val="$size"/><w:szCs w:val="$size"/>'
        '<w:lang w:val="pt-BR" w:eastAsia="en-US" w:bidi="ar-SA"/></w:rPr>'
        '</w:rPrDefault><w:pPrDefault><w:pPr><w:spacing '
        'w:after="${ptToTwips(docxBaselineSpaceAfter)}" '
        'w:line="${(docxBaselineLineHeight * 240).round()}" '
        'w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        '${_normalStyleXml(stored[normalStyleId])}'
        '<w:style w:type="character" w:default="1" '
        'w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph '
        'Font"/><w:uiPriority w:val="1"/><w:semiHidden/><w:unhideWhenUsed/>'
        '</w:style>'
        '$headings'
        '<w:style w:type="character" w:styleId="Hyperlink"><w:name '
        'w:val="Hyperlink"/><w:basedOn w:val="DefaultParagraphFont"/>'
        '<w:uiPriority w:val="99"/><w:unhideWhenUsed/><w:rPr><w:color '
        'w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="FootnoteText"><w:name '
        'w:val="footnote text"/><w:basedOn w:val="Normal"/></w:style>'
        '<w:style w:type="character" w:styleId="FootnoteReference"><w:name '
        'w:val="footnote reference"/><w:rPr><w:vertAlign '
        'w:val="superscript"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="EndnoteText"><w:name '
        'w:val="endnote text"/><w:basedOn w:val="Normal"/></w:style>'
        '<w:style w:type="character" w:styleId="EndnoteReference"><w:name '
        'w:val="endnote reference"/><w:rPr><w:vertAlign '
        'w:val="superscript"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="CommentText"><w:name '
        'w:val="annotation text"/><w:basedOn w:val="Normal"/></w:style>'
        '<w:style w:type="character" w:styleId="CommentReference"><w:name '
        'w:val="annotation reference"/></w:style>'
        '<w:style w:type="paragraph" w:customStyle="1" '
        'w:styleId="$docxHelperStyleId"><w:name w:val="Taleweaver Helper"/>'
        '<w:basedOn w:val="Normal"/><w:semiHidden/><w:pPr><w:spacing '
        'w:before="0" w:after="0" w:line="20" w:lineRule="exact"/></w:pPr>'
        '<w:rPr><w:sz w:val="2"/><w:szCs w:val="2"/></w:rPr></w:style>'
        '${_namedStylesXml()}'
        '</w:styles>';
  }

  /// `Normal`, with a modified definition's formatting when stored.
  String _normalStyleXml(NamedStyle? modified) {
    if (modified == null) {
      return '<w:style w:type="paragraph" w:default="1" w:styleId="Normal">'
          '<w:name w:val="Normal"/><w:qFormat/></w:style>';
    }
    return docxNamedStyleXml(modified, _runPropsBody)
        .replaceFirst('<w:style ', '<w:style w:default="1" ');
  }

  Map<String, dynamic> get _rootAttrs => {
        ...?getBlock(state, state.rootId)?.attrs,
      };

  /// `w:endnotePr` for settings: the endnote format and placement.
  String _endnotePrXml() {
    if (_endnotes.isEmpty) return '';
    final format = endnoteNumberingFormat(state);
    final placement = endnotePlacement(state);
    final numFmt =
        format == 'lower-roman' ? null : counterStyleToNumFmt(format);
    if (numFmt == null && placement != endnotePlacementSection) return '';
    return '<w:endnotePr>'
        '${placement == endnotePlacementSection ? '<w:pos w:val="sectEnd"/>' : ''}'
        '${numFmt == null ? '' : '<w:numFmt w:val="$numFmt"/>'}'
        '</w:endnotePr>';
  }

  String _settingsXml() => '$_xmlHeader<w:settings $_nsDecl>'
      '<w:zoom w:percent="100"/>'
      '${cssToHex(_rootAttrs['pageColor']) == null ? '' : '<w:displayBackgroundShape/>'}'
      '<w:defaultTabStop w:val="720"/>'
      '${_rootAttrs['evenAndOddHeaders'] == true ? '<w:evenAndOddHeaders/>' : ''}'
      '<w:characterSpacingControl w:val="doNotCompress"/>'
      '${_needsFieldUpdate ? '<w:updateFields w:val="true"/>' : ''}'
      '${_endnotePrXml()}'
      '<w:compat><w:compatSetting w:name="compatibilityMode" '
      'w:uri="http://schemas.microsoft.com/office/word" w:val="15"/>'
      '</w:compat></w:settings>';

  String _contentTypesXml() {
    final out = StringBuffer('$_xmlHeader<Types xmlns="$nsContentTypes">'
        '<Default Extension="rels" ContentType="application/'
        'vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>');
    for (final ext in _mediaExtensions) {
      final type = switch (ext) {
        'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'avif' => 'image/avif',
        _ => 'application/octet-stream',
      };
      out.write('<Default Extension="$ext" ContentType="$type"/>');
    }
    for (final entry in _overrides.entries) {
      out.write('<Override PartName="${entry.key}" '
          'ContentType="${entry.value}"/>');
    }
    out.write('</Types>');
    return out.toString();
  }
}
