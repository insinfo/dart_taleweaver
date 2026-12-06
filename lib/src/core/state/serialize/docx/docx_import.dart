/// DOCX (WordprocessingML) → editor model importer.
///
/// The importer maps every construct the model can represent and records the
/// rest in a [DocxImportReport]. See `docx_serializer.dart` for the public
/// entry points.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../../url_safety.dart';
import '../../block.dart';
import '../../block_id.dart';
import '../../bookmarks.dart';
import '../../break_tags.dart';
import '../../build_state_from_blocks.dart';
import '../../comments.dart';
import '../../inline_content.dart';
import '../../list_defs.dart';
import '../../named_styles.dart';
import '../../ops/insert_cross_reference.dart' show crossReferenceEmbedType;
import '../../ops/insert_footnote.dart' show footnoteAnchorEmbedType;
import '../../ops/insert_tab.dart' show tabEmbedType;
import '../../page_field.dart';
import '../../section_layout.dart'
    show
        allTemplateAttrKeys,
        templateAttrKey,
        templateVariantDefault,
        templateVariantEven,
        templateVariantFirst;
import '../../../footnotes/endnotes.dart'
    show endnoteNoteKind, endnotePlacementSection;
import '../../state.dart';
import '../../suggestions.dart';
import '../../document_properties.dart' show documentPropertiesAttr;
import 'docx_common.dart';
import 'docx_paragraph_format.dart';
import 'docx_report.dart';
import 'docx_table_format.dart';
import 'docx_xml.dart';
import 'docx_zip.dart';

/// Imports a DOCX package.
DocxImportResultData importDocxPackage(
    Uint8List source, IdAllocator allocator) {
  final files = readZip(source);
  return _DocxImporter(files, allocator).run();
}

/// Raw import result (wrapped by the public API).
class DocxImportResultData {
  final State state;
  final DocxImportReport report;
  const DocxImportResultData(this.state, this.report);
}

// ---------------------------------------------------------------------------
// Intermediate tree
// ---------------------------------------------------------------------------

class _Node {
  final BlockId id;
  String type;
  Map<String, dynamic> attrs;

  /// Inline items of an inline-bearing leaf; null for atomic leaves and
  /// containers.
  List<InlineItem>? items;

  /// Children of a container; null for leaves.
  List<_Node>? children;
  BreakSuggestion? brk;
  Map<String, dynamic>? markAttrs;

  /// Value Word's numbering gives this list item (reconciled later).
  int? wordValue;

  _Node.leaf(this.id, this.type, this.attrs, List<InlineItem> this.items);
  _Node.atomic(this.id, this.type, this.attrs);
  _Node.container(this.id, this.type, this.attrs, List<_Node> this.children);
}

class _Rel {
  final String type;
  final String target;
  final bool external;
  const _Rel(this.type, this.target, this.external);
}

/// One XML story (body, header, footnote, comment): its part, relationships
/// and the open state that crosses paragraph boundaries.
class _Story {
  final String part;
  final Map<String, _Rel> rels;
  final List<InlineItem> pendingMarkers = [];
  _Node? lastParagraph;
  final List<_Field> fields = [];

  _Story(this.part, this.rels);
}

class _Field {
  String instr = '';
  bool result = false;

  /// `embed` (replaced by an embed), `toc`, `link`, `pass` (keep result).
  String kind = '';
  String? link;
  Map<String, dynamic> attrs;

  _Field(this.attrs);
}

class _Ctx {
  final String? link;
  final String? ins;
  final String? del;
  const _Ctx({this.link, this.ins, this.del});

  _Ctx withLink(String? value) => _Ctx(link: value, ins: ins, del: del);
  _Ctx withIns(String value) => _Ctx(link: link, ins: value, del: del);
  _Ctx withDel(String value) => _Ctx(link: link, ins: ins, del: value);
}

class _Drawing {
  final bool anchored;
  final _Node? block;
  final Map<String, dynamic>? inlineImage;
  final bool forceInline;
  const _Drawing({
    required this.anchored,
    this.block,
    this.inlineImage,
    this.forceInline = false,
  });
}

const String _drawingPlaceholder = '\u0000drawing';
const String _pageBreakPlaceholder = '\u0000page-break';

class _Para {
  final List<InlineItem> items = [];
  final List<_Node> before = [];
  final List<_Node> after = [];
  final List<_Drawing> drawings = [];
  bool horizontalRule = false;
}

class _Style {
  final String id;
  final String type;
  final String name;
  final String? basedOn;
  final XmlElement? pPr;
  final XmlElement? rPr;
  const _Style(this.id, this.type, this.name, this.basedOn, this.pPr, this.rPr);
}

class _Level {
  final String style;
  final int start;
  final String restart;
  const _Level(this.style, this.start, this.restart);

  bool sameAs(_Level other) =>
      style == other.style && start == other.start && restart == other.restart;
}

class _Num {
  final String abstractId;
  final Map<int, int> startOverrides;
  const _Num(this.abstractId, this.startOverrides);
}

const Set<String> _supportedMcNamespaces = {
  nsWps,
  nsW14,
  nsW15,
  'http://schemas.microsoft.com/office/word/2010/wordprocessingGroup',
  'http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing',
};

/// Child elements with markup-compatibility branches resolved.
Iterable<XmlElement> _kids(XmlElement element) sync* {
  for (final child in element.elements) {
    if (child.isA(nsMc, 'AlternateContent')) {
      final branch = _mcBranch(child);
      if (branch != null) yield* _kids(branch);
    } else {
      yield child;
    }
  }
}

XmlElement? _mcBranch(XmlElement alternate) {
  for (final choice in alternate.childrenNamed(nsMc, 'Choice')) {
    final requires = choice.attributes['\u0000requires'] ?? '';
    final uris = requires.split(' ').where((u) => u.isNotEmpty);
    if (uris.every(_supportedMcNamespaces.contains)) return choice;
  }
  return alternate.child(nsMc, 'Fallback');
}

bool _on(XmlElement? toggle) {
  if (toggle == null) return false;
  final v = toggle.val;
  return v == null || !(v == '0' || v == 'false' || v == 'off');
}

int? _int(String? raw) => raw == null ? null : int.tryParse(raw.trim());

// ---------------------------------------------------------------------------
// Importer
// ---------------------------------------------------------------------------

class _DocxImporter {
  final Map<String, Uint8List> files;
  final IdAllocator allocator;

  final Set<String> unsupportedParts = {};
  final Set<String> features = {};
  int paragraphs = 0;
  int tables = 0;
  int images = 0;
  int headersFooters = 0;

  final Map<String, Map<String, _Rel>> _relsCache = {};
  final Map<String, _Style> _styles = {};
  XmlElement? _defaultRPr;
  XmlElement? _defaultPPr;
  String? _defaultParagraphStyle;
  // Named styles kept as styles (`state/named_styles.dart`), and the ids
  // that stay flattened into direct formatting.
  final Map<String, NamedStyle> namedStyles = {};
  final Set<String> _flattenedStyles = {};
  String? _minorFont;
  String? _majorFont;

  // Numbering.
  final Map<String, List<_Level?>> _abstractLevels = {};
  final Map<String, String> _abstractLinks = {};
  final Map<String, _Num> _nums = {};
  final Map<String, String> _listIds = {};
  final Map<String, ListDef> listDefs = {};
  final Map<String, List<int?>> _wordCounters = {};
  final Map<String, Map<int, int>> _pendingOverrides = {};

  // Notes, comments, suggestions.
  final Map<String, XmlElement> _footnotes = {};
  String? _footnotesPart;
  final Map<String, XmlElement> _endnotes = {};
  String? _endnotesPart;
  final List<_Node> embedRoots = [];
  final List<_Node> templateRoots = [];
  final Map<String, String> _templateByPart = {};

  final Map<String, XmlElement> _wordComments = {};
  final Map<String, String> _commentParent = {}; // word id → parent word id
  final Set<String> _commentDone = {};
  final Map<String, CommentId> _commentIds = {};
  final Set<String> _commentStarted = {};
  final List<String> _commentOrder = [];

  final Map<String, SuggestionRecord> _suggestions = {};
  final Map<String, ({String key, String id})> _lastTrack = {};

  final Map<String, String> _bookmarkNames = {}; // word id → model id

  _DocxImporter(this.files, this.allocator);

  // -- package --------------------------------------------------------------

  String? _text(String part) {
    final bytes = files[part];
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  XmlElement? _xml(String part) {
    final text = _text(part);
    return text == null ? null : parseXml(text);
  }

  Map<String, _Rel> _rels(String part) => _relsCache.putIfAbsent(part, () {
        final out = <String, _Rel>{};
        final root = _xml(relsPartOf(part));
        if (root == null) return out;
        for (final rel in root.elements) {
          if (rel.local != 'Relationship') continue;
          final id = rel.attr('Id');
          final target = rel.attr('Target');
          final type = rel.attr('Type') ?? '';
          if (id == null || target == null) continue;
          final external = rel.attr('TargetMode') == 'External';
          out[id] = _Rel(
            type.substring(type.lastIndexOf('/') + 1),
            external ? target : resolvePartTarget(part, target),
            external,
          );
        }
        return out;
      });

  String? _partOfType(String part, String type) {
    for (final rel in _rels(part).values) {
      if (rel.type == type && !rel.external) return rel.target;
    }
    return null;
  }

  BlockId _id() => allocator.allocate();

  // -- run ------------------------------------------------------------------

  DocxImportResultData run() {
    final main = _partOfType('', 'officeDocument') ??
        (files.containsKey('word/document.xml') ? 'word/document.xml' : null);
    if (main == null || !files.containsKey(main)) {
      throw UnsupportedDocxError('word/document.xml is missing.');
    }
    final document = _xml(main)!;
    final body = document.wc('body');
    if (body == null) throw UnsupportedDocxError('DOCX body is missing.');

    _loadTheme(main);
    _loadStyles(main);
    _loadNumbering(main);
    _loadFootnotes(main);
    _loadEndnotes(main);
    _loadComments(main);
    for (final rel in _rels(main).values) {
      if (rel.external) continue;
      switch (rel.type) {
        case 'glossaryDocument':
          unsupportedParts.add(rel.target);
      }
    }

    final story = _Story(main, _rels(main));
    final sections = <({List<_Node> blocks, XmlElement? sectPr})>[];
    var current = <_Node>[];
    void onSectPr(XmlElement sectPr) {
      sections.add((blocks: current, sectPr: sectPr));
      current = <_Node>[];
    }

    _blocks(body, story, (node) => current.add(node), onSectPr, true);
    _flushPending(story, (node) => current.add(node));
    sections.add((blocks: current, sectPr: body.wc('sectPr')));

    final rootAttrs = <String, dynamic>{};
    try {
      final coreXml = _xml(corePropertiesPart);
      if (coreXml != null) {
        final properties = docxCorePropertiesFrom(coreXml).toJson();
        if (properties.isNotEmpty) {
          rootAttrs[documentPropertiesAttr] = properties;
        }
      }
    } on FormatException {
      // Metadata only: a malformed core part never blocks the document.
    }
    final finalSectPr = sections.last.sectPr;
    rootAttrs.addAll(_footnotePolicy(main, finalSectPr));
    rootAttrs.addAll(_endnotePolicy(main, finalSectPr));
    final settingsPart = _partOfType(main, 'settings');
    final settings = settingsPart == null ? null : _xml(settingsPart);
    if (settings != null && _on(settings.wc('evenAndOddHeaders'))) {
      rootAttrs['evenAndOddHeaders'] = true;
    }
    final background = document.wc('background')?.w('color');
    if (background != null &&
        RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(background)) {
      rootAttrs['pageColor'] = '#${background.toLowerCase()}';
    }

    final sectionAttrs = <Map<String, dynamic>>[];
    final inherited = <String, String?>{};
    for (final section in sections) {
      final attrs = _sectionAttrs(section.sectPr, story);
      // Word inherits a missing reference from the previous section, like
      // the model's "linked to previous" (attribute absent); an empty part
      // ('' here) stops that inheritance and is kept as '' when there is
      // something to stop.
      for (final key in allTemplateAttrKeys) {
        final own = attrs.remove(key) as String?;
        if (own == null) continue;
        final previous = inherited[key];
        inherited[key] = own;
        if (own.isNotEmpty) {
          attrs[key] = own;
        } else if (previous != null && previous.isNotEmpty) {
          attrs[key] = '';
        }
      }
      sectionAttrs.add(attrs);
    }

    final List<_Node> rootChildren;
    if (sections.length == 1) {
      rootAttrs.addAll(sectionAttrs.single);
      rootChildren = sections.single.blocks;
    } else {
      rootChildren = [
        for (var k = 0; k < sections.length; k++)
          _Node.container(
              _id(), 'section', sectionAttrs[k], _nonEmpty(sections[k].blocks)),
      ];
    }
    final root =
        _Node.container(_id(), 'document', rootAttrs, _nonEmpty(rootChildren));

    _reconcileListCounters(root);
    final comments = _commentRecords();

    // Bookmark index → cross-reference targets.
    final bookmarkBlocks = <String, BlockId>{};
    void indexBookmarks(_Node node) {
      for (final item in node.items ?? const <InlineItem>[]) {
        if (item is EmbedItem && item.embedType == bookmarkStartEmbedType) {
          final id = item.properties['bookmarkId'];
          if (id is String) bookmarkBlocks.putIfAbsent(id, () => node.id);
        }
      }
      for (final child in node.children ?? const <_Node>[]) {
        indexBookmarks(child);
      }
    }

    indexBookmarks(root);
    for (final r in embedRoots) {
      indexBookmarks(r);
    }
    for (final r in templateRoots) {
      indexBookmarks(r);
    }

    final mainBlocks = <Block>[];
    final embedBlocks = <Block>[];
    final templateBlocks = <Block>[];
    _flatten(root, null, mainBlocks, bookmarkBlocks);
    for (final r in embedRoots) {
      _flatten(r, null, embedBlocks, bookmarkBlocks);
    }
    for (final r in templateRoots) {
      _flatten(r, null, templateBlocks, bookmarkBlocks);
    }

    final state = buildStateFromBlocks(BuildStateFromBlocksArgs(
      rootId: root.id,
      blocks: mainBlocks,
      embedContents: embedBlocks.isEmpty ? null : embedBlocks,
      templateContents: templateBlocks.isEmpty ? null : templateBlocks,
      listDefs: listDefs,
      comments: comments,
      suggestions: _suggestions.values.toList(),
    ));
    if (namedStyles.isNotEmpty) replaceNamedStylesInTx(state.doc, namedStyles);
    return DocxImportResultData(
      state,
      DocxImportReport(
        unsupportedParts: unsupportedParts,
        unsupportedFeatures: features,
        importedParagraphs: paragraphs,
        importedTables: tables,
        importedImages: images,
        importedFootnotes: embedRoots.length,
        importedComments: comments.length,
        importedSuggestions: _suggestions.length,
        importedHeadersFooters: headersFooters,
      ),
    );
  }

  List<_Node> _nonEmpty(List<_Node> nodes) =>
      nodes.isEmpty ? [_emptyParagraph()] : nodes;

  _Node _emptyParagraph() => _Node.leaf(_id(), 'paragraph', {}, []);

  // -- flatten --------------------------------------------------------------

  BlockId _flatten(_Node node, BlockId? parent, List<Block> out,
      Map<String, BlockId> bookmarks) {
    final index = out.length;
    InlineContent? content;
    if (node.items != null) {
      final items = <InlineItem>[];
      for (final item in node.items!) {
        if (item is EmbedItem && item.embedType == crossReferenceEmbedType) {
          final bookmark = item.properties['bookmarkId'];
          final target = bookmark is String ? bookmarks[bookmark] : null;
          items.add(EmbedItem(
            embedType: item.embedType,
            attrs: item.attrs,
            properties: {
              if (target != null) 'targetId': target.value,
              ...item.properties,
            },
          ));
        } else {
          items.add(item);
        }
      }
      content = InlineContent(mergeAdjacentTextItems(items));
    }
    out.add(Block(
      id: node.id,
      type: node.type,
      attrs: Map<String, dynamic>.of(node.attrs),
      parentId: parent,
      inlineContent: content,
      breakSuggestion: node.brk,
      markAttrs: node.markAttrs == null || node.markAttrs!.isEmpty
          ? null
          : node.markAttrs,
    ));
    final children = node.children;
    if (children != null && children.isNotEmpty) {
      final ids = <BlockId>[];
      final indexes = <int>[];
      for (final child in children) {
        indexes.add(out.length);
        ids.add(_flatten(child, node.id, out, bookmarks));
      }
      for (var k = 0; k < ids.length; k++) {
        out[indexes[k]] = out[indexes[k]].copyWith(
          prevSiblingId: () => k > 0 ? ids[k - 1] : null,
          nextSiblingId: () => k < ids.length - 1 ? ids[k + 1] : null,
        );
      }
      out[index] = out[index].copyWith(
        firstChildId: () => ids.first,
        lastChildId: () => ids.last,
      );
    }
    return node.id;
  }

  // -- theme / styles -------------------------------------------------------

  void _loadTheme(String main) {
    final part = _partOfType(main, 'theme');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    _minorFont = root.descendant(nsA, 'minorFont')?.child(nsA, 'latin')?.attr(
          'typeface',
        );
    _majorFont = root.descendant(nsA, 'majorFont')?.child(nsA, 'latin')?.attr(
          'typeface',
        );
  }

  void _loadStyles(String main) {
    final part = _partOfType(main, 'styles');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    final defaults = root.wc('docDefaults');
    _defaultRPr = defaults?.wc('rPrDefault')?.wc('rPr');
    _defaultPPr = defaults?.wc('pPrDefault')?.wc('pPr');
    for (final style in root.childrenNamed(nsW, 'style')) {
      final id = style.w('styleId');
      if (id == null) continue;
      final type = style.w('type') ?? 'paragraph';
      _styles[id] = _Style(
        id,
        type,
        style.wc('name')?.val ?? id,
        style.wc('basedOn')?.val,
        style.wc('pPr'),
        style.wc('rPr'),
      );
      if (type == 'paragraph' && _on(_attrToggle(style.w('default')))) {
        _defaultParagraphStyle = id;
      }
    }
  }

  XmlElement? _attrToggle(String? value) =>
      value == null ? null : (XmlElement(nsW, 'x', {'{$nsW}val': value}));

  /// Style chain, root first.
  List<_Style> _chain(String? id) {
    final out = <_Style>[];
    final seen = <String>{};
    var current = id;
    while (current != null && seen.add(current)) {
      final style = _styles[current];
      if (style == null) break;
      out.insert(0, style);
      current = style.basedOn;
    }
    return out;
  }

  /// The part of [chain] (root first) up to and including the default
  /// paragraph style — what stays flattened under a named style.
  List<_Style> _baseChain(List<_Style> chain) {
    final i = chain.indexWhere((s) => s.id == _defaultParagraphStyle);
    return i < 0 ? const [] : chain.sublist(0, i + 1);
  }

  static const Set<String> _internalCharacterStyles = {
    'DefaultParagraphFont',
    'FootnoteReference',
    'EndnoteReference',
    'CommentReference',
    'Hyperlink',
    'FollowedHyperlink',
    'PageNumber',
    'LineNumber',
  };

  bool _modelableStyle(_Style style) {
    if (style.id == docxHelperStyleId) return false;
    if (style.type == 'character') {
      return !_internalCharacterStyles.contains(style.id);
    }
    if (style.type != 'paragraph' || style.id == _defaultParagraphStyle) {
      return false;
    }
    final chain = _chain(style.id);
    if (_headingLevelOf(chain) != null) return false;
    return !chain.any((s) => s.pPr?.wc('numPr') != null);
  }

  static const List<String> _styleParagraphKeys = [
    'textAlign',
    'marginInlineStart',
    'marginInlineEnd',
    'textIndent',
    'marginBlockStart',
    'marginBlockEnd',
    'lineHeight',
    'breakBefore',
    'keepWithNext',
    'keepLinesTogether',
    'widowControl',
    'paragraphBorders',
    'paragraphShading',
  ];

  /// Registers style [id] in [namedStyles] (with its `basedOn` ancestors that
  /// qualify) and returns it, or `null` when the style stays flattened into
  /// direct formatting (the default paragraph style, headings, list styles,
  /// Word-internal character styles, unknown ids).
  String? _namedStyle(String? id) {
    if (id == null) return null;
    if (namedStyles.containsKey(id)) return id;
    if (_flattenedStyles.contains(id)) return null;
    final style = _styles[id];
    if (style == null || !_modelableStyle(style)) {
      _flattenedStyles.add(id);
      return null;
    }
    _flattenedStyles.add(id); // cycle guard while the parent resolves
    final parentStyle = _styles[style.basedOn];
    final parent = parentStyle != null && parentStyle.type == style.type
        ? _namedStyle(style.basedOn)
        : null;
    _flattenedStyles.remove(id);
    // The chain segment this style owns: itself and the ancestors that are
    // neither a registered parent nor the flattened default style.
    final segment = <_Style>[];
    for (final s in _chain(id).reversed) {
      if (s.id == parent ||
          s.id == _defaultParagraphStyle ||
          s.id == 'DefaultParagraphFont') {
        break;
      }
      segment.insert(0, s);
    }
    final paragraph = <String, dynamic>{};
    final run = <String, dynamic>{};
    for (final s in segment) {
      if (style.type == 'paragraph') {
        final props = _paraProps(s.pPr);
        for (final key in _styleParagraphKeys) {
          if (props.containsKey(key)) paragraph[key] = props[key];
        }
      }
      run.addAll(_runProps(s.rPr, <String>{}));
    }
    paragraph.removeWhere((_, v) => v == null);
    run.removeWhere((k, v) => v == null || k == 'lang');
    final builtin = builtinNamedStyle(id);
    namedStyles[id] = NamedStyle(
      id: id,
      name: builtin?.name ?? style.name,
      type: style.type == 'character'
          ? NamedStyleType.character
          : NamedStyleType.paragraph,
      basedOn: parent,
      next: builtin?.next,
      paragraphAttrs: paragraph,
      runAttrs: run,
      builtin: builtin != null,
      quickStyle: builtin?.quickStyle ?? true,
    );
    return id;
  }

  int? _headingLevelOf(List<_Style> chain) {
    for (final style in chain.reversed) {
      final name = style.name.toLowerCase().trim();
      final byName = RegExp(r'^heading\s*([1-9])$').firstMatch(name);
      if (byName != null) return int.parse(byName.group(1)!).clamp(1, 6);
      final byId = RegExp(r'^heading([1-9])$', caseSensitive: false)
          .firstMatch(style.id);
      if (byId != null) return int.parse(byId.group(1)!).clamp(1, 6);
      final outline = _int(style.pPr?.wc('outlineLvl')?.val);
      if (outline != null && outline >= 0 && outline < 9) {
        return (outline + 1).clamp(1, 6);
      }
    }
    return null;
  }

  // -- numbering ------------------------------------------------------------

  void _loadNumbering(String main) {
    final part = _partOfType(main, 'numbering');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    for (final abstract in root.childrenNamed(nsW, 'abstractNum')) {
      final id = abstract.w('abstractNumId');
      if (id == null) continue;
      final link = abstract.wc('numStyleLink')?.val;
      if (link != null) _abstractLinks[id] = link;
      final levels = List<_Level?>.filled(9, null);
      for (final lvl in abstract.childrenNamed(nsW, 'lvl')) {
        final index = _int(lvl.w('ilvl')) ?? 0;
        if (index < 0 || index > 8) continue;
        levels[index] = _level(lvl);
      }
      _abstractLevels[id] = levels;
    }
    for (final num in root.childrenNamed(nsW, 'num')) {
      final id = num.w('numId');
      final abstract = num.wc('abstractNumId')?.val;
      if (id == null || abstract == null) continue;
      final overrides = <int, int>{};
      for (final override in num.childrenNamed(nsW, 'lvlOverride')) {
        final lvl = _int(override.w('ilvl')) ?? 0;
        final start = _int(override.wc('startOverride')?.val);
        if (start != null) overrides[lvl] = start;
      }
      _nums[id] = _Num(abstract, overrides);
    }
  }

  _Level _level(XmlElement lvl) {
    final fmt = lvl.wc('numFmt')?.val ?? 'decimal';
    final start = _int(lvl.wc('start')?.val) ?? 1;
    final restart =
        _int(lvl.wc('lvlRestart')?.val) == 0 ? 'never' : 'after-break';
    String style;
    if (fmt == 'bullet') {
      final text = lvl.wc('lvlText')?.val ?? '';
      final code = text.isEmpty ? 0 : text.runes.first;
      style = switch (code) {
        0x6F || 0x25E6 || 0x25CB || 0xF06F => 'circle',
        0x25AA || 0x25A0 || 0xA7 || 0xF0A7 || 0xF06E || 0x25FE => 'square',
        _ => 'disc',
      };
    } else if (fmt == 'none') {
      style = 'disc';
    } else {
      final mapped = numFmtToCounterStyle(fmt);
      if (mapped == null) features.add('list-format');
      style = mapped ?? 'decimal';
    }
    return _Level(style, start, restart);
  }

  /// Resolves `numStyleLink` indirection to the defining abstract.
  String _definingAbstract(String abstractId) {
    var current = abstractId;
    final seen = <String>{};
    while (seen.add(current)) {
      final link = _abstractLinks[current];
      if (link == null) break;
      final numId = _styles[link]?.pPr?.wc('numPr')?.wc('numId')?.val;
      final next = numId == null ? null : _nums[numId]?.abstractId;
      if (next == null) break;
      current = next;
    }
    return current;
  }

  /// Registers a list item for [numId]/[ilvl]; returns (listId, wordValue).
  ({String listId, int value})? _listItem(String numId, int ilvl) {
    final num = _nums[numId];
    if (num == null) return null;
    final abstractId = _definingAbstract(num.abstractId);
    final levels = _abstractLevels[abstractId] ?? List<_Level?>.filled(9, null);
    final listId = _listIds.putIfAbsent(abstractId, () {
      final id = allocator.allocate().value;
      final defined = <_Level>[];
      _Level last = const _Level('decimal', 1, 'after-break');
      for (final level in levels) {
        last = level ?? last;
        defined.add(last);
      }
      while (defined.length > 1 &&
          defined[defined.length - 1].sameAs(defined[defined.length - 2])) {
        defined.removeLast();
      }
      listDefs[id] = ListDef(levels: [
        for (final level in defined)
          ListLevelConfig(
              style: level.style, start: level.start, restart: level.restart),
      ]);
      return id;
    });
    final counters =
        _wordCounters.putIfAbsent(abstractId, () => List<int?>.filled(9, null));
    final pending = _pendingOverrides.putIfAbsent(
        numId, () => Map<int, int>.of(num.startOverrides));
    final level = ilvl.clamp(0, 8);
    int start = 1;
    for (var k = level; k >= 0; k--) {
      if (levels[k] != null) {
        start = levels[k]!.start;
        break;
      }
    }
    final override = pending.remove(level);
    final previous = counters[level];
    final value = override ?? (previous == null ? start : previous + 1);
    counters[level] = value;
    for (var k = level + 1; k < 9; k++) {
      counters[k] = null;
    }
    return (listId: listId, value: value);
  }

  /// Makes the model's counters (which restart whenever another block
  /// interrupts a list) agree with Word's (which continue per list).
  void _reconcileListCounters(_Node root) {
    String? previousList;
    final scopes = <String, List<int?>>{};
    void visit(_Node node) {
      if (node.type != 'list-item') {
        previousList = null;
      } else {
        final listId = node.attrs['listId'] as String? ?? '';
        final level = (node.attrs['listLevel'] as int?) ?? 0;
        var counters = scopes[listId];
        if (counters == null || previousList != listId) {
          counters = <int?>[];
          scopes[listId] = counters;
        }
        while (counters.length <= level) {
          counters.add(null);
        }
        final def = listDefs[listId];
        final cfg = def == null || def.levels.isEmpty
            ? null
            : def.levels[level.clamp(0, def.levels.length - 1)];
        final prev = counters[level];
        var value = prev == null ? (cfg?.start ?? 1) : prev + 1;
        final word = node.wordValue;
        if (word != null && word != value) {
          node.attrs['listCounterOverride'] = word;
          value = word;
        }
        counters[level] = value;
        counters.length = level + 1;
        previousList = listId;
      }
      for (final child in node.children ?? const <_Node>[]) {
        visit(child);
      }
    }

    visit(root);
  }

  // -- notes & comments -----------------------------------------------------

  void _loadFootnotes(String main) {
    final part = _partOfType(main, 'footnotes');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    _footnotesPart = part;
    for (final note in root.childrenNamed(nsW, 'footnote')) {
      final type = note.w('type');
      if (type != null && type != 'normal') continue;
      final id = note.w('id');
      if (id != null) _footnotes[id] = note;
    }
  }

  void _loadEndnotes(String main) {
    final part = _partOfType(main, 'endnotes');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    _endnotesPart = part;
    for (final note in root.childrenNamed(nsW, 'endnote')) {
      final type = note.w('type');
      if (type != null && type != 'normal') continue;
      final id = note.w('id');
      if (id != null) _endnotes[id] = note;
    }
  }

  /// Root attrs from `w:endnotePr` (section, then settings).
  Map<String, dynamic> _endnotePolicy(String main, XmlElement? sectPr) {
    final settingsPart = _partOfType(main, 'settings');
    final settingsPr =
        settingsPart == null ? null : _xml(settingsPart)?.wc('endnotePr');
    final pr = sectPr?.wc('endnotePr') ?? settingsPr;
    final out = <String, dynamic>{};
    final fmt = (pr?.wc('numFmt') ?? settingsPr?.wc('numFmt'))?.val;
    final format = numFmtToCounterStyle(fmt);
    if (format != null && format != 'lower-roman') {
      out['endnoteNumberingFormat'] = format;
    }
    final pos = (pr?.wc('pos') ?? settingsPr?.wc('pos'))?.val;
    if (pos == 'sectEnd') out['endnotePlacement'] = endnotePlacementSection;
    return out;
  }

  EmbedItem? _footnoteAnchor(XmlElement reference, Map<String, dynamic> attrs,
      {bool endnote = false}) {
    final id = reference.w('id');
    final note =
        id == null ? null : (endnote ? _endnotes : _footnotes).remove(id);
    if (note == null) return null;
    if (_on(_attrToggle(reference.w('customMarkFollows')))) {
      features.add('custom-footnote-mark');
    }
    final notesPart = endnote ? _endnotesPart! : _footnotesPart!;
    final story = _Story(notesPart, _rels(notesPart));
    final children = <_Node>[];
    _blocks(note, story, children.add, null, false);
    _flushPending(story, children.add);
    // Word starts a note with its reference mark followed by one space.
    for (final child in children) {
      final items = child.items;
      if (items == null) continue;
      if (items.isNotEmpty) {
        final first = items.first;
        if (first is TextItem && first.text.startsWith(' ')) {
          items[0] =
              TextItem(text: first.text.substring(1), attrs: first.attrs);
        }
      }
      break;
    }
    final body =
        _Node.container(_id(), 'footnote-body', {}, _nonEmpty(children));
    embedRoots.add(body);
    return EmbedItem(
      embedType: footnoteAnchorEmbedType,
      // The reference style's superscript is the anchor's own look.
      attrs: attrs['verticalAlign'] == 'super'
          ? ({...attrs}..remove('verticalAlign'))
          : attrs,
      properties: {
        'contentBlockId': body.id.value,
        if (endnote) 'noteKind': endnoteNoteKind,
      },
    );
  }

  void _loadComments(String main) {
    final part = _partOfType(main, 'comments');
    if (part == null) return;
    final root = _xml(part);
    if (root == null) return;
    final byParaId = <String, String>{};
    for (final comment in root.childrenNamed(nsW, 'comment')) {
      final id = comment.w('id');
      if (id == null) continue;
      _wordComments[id] = comment;
      _commentOrder.add(id);
      final paragraphs = comment.childrenNamed(nsW, 'p').toList();
      if (paragraphs.isNotEmpty) {
        final paraId = paragraphs.last.attr('paraId', nsW14);
        if (paraId != null) byParaId[paraId.toUpperCase()] = id;
      }
    }
    final extendedPart = _partOfType(main, 'commentsExtended');
    final extended = extendedPart == null ? null : _xml(extendedPart);
    if (extended == null) return;
    for (final ex in extended.childrenNamed(nsW15, 'commentEx')) {
      final paraId = ex.attr('paraId', nsW15)?.toUpperCase();
      final id = paraId == null ? null : byParaId[paraId];
      if (id == null) continue;
      final parent = ex.attr('paraIdParent', nsW15)?.toUpperCase();
      final parentId = parent == null ? null : byParaId[parent];
      if (parentId != null && parentId != id) _commentParent[id] = parentId;
      final done = ex.attr('done', nsW15);
      if (done == '1' || done == 'true') _commentDone.add(id);
    }
  }

  String _rootComment(String id) {
    var current = id;
    final seen = <String>{};
    while (seen.add(current)) {
      final parent = _commentParent[current];
      if (parent == null) break;
      current = parent;
    }
    return current;
  }

  CommentId? _commentId(String? wordId) {
    if (wordId == null || !_wordComments.containsKey(wordId)) return null;
    if (_commentParent.containsKey(wordId)) return null;
    return _commentIds.putIfAbsent(
        wordId, () => CommentId(allocator.allocate().value));
  }

  String _plainText(XmlElement container) {
    final lines = <String>[];
    for (final p in container.descendants(nsW, 'p')) {
      final out = StringBuffer();
      for (final node in p.descendants(nsW, 'r')) {
        for (final child in _kids(node)) {
          if (child.ns != nsW) continue;
          switch (child.local) {
            case 't':
              out.write(child.text);
            case 'tab':
              out.write('\t');
            case 'br' || 'cr':
              out.write('\n');
          }
        }
      }
      lines.add(out.toString());
    }
    return lines.join('\n');
  }

  List<CommentRecord> _commentRecords() {
    final out = <CommentRecord>[];
    for (final wordId in _commentOrder) {
      if (_commentParent.containsKey(wordId)) continue;
      final comment = _wordComments[wordId]!;
      final id = _commentId(wordId)!;
      final replies = <CommentReply>[];
      for (final replyId in _commentOrder) {
        if (replyId == wordId || !_commentParent.containsKey(replyId)) continue;
        if (_rootComment(replyId) != wordId) continue;
        final reply = _wordComments[replyId]!;
        replies.add(CommentReply(
          id: allocator.allocate().value,
          author: reply.w('author') ?? '',
          body: _plainText(reply),
          createdAt: parseDocxDate(reply.w('date')),
        ));
      }
      out.add(CommentRecord(
        id: id,
        author: comment.w('author') ?? '',
        body: _plainText(comment),
        createdAt: parseDocxDate(comment.w('date')),
        replies: replies,
        resolved: _commentDone.contains(wordId),
      ));
    }
    return out;
  }

  // -- suggestions ----------------------------------------------------------

  String _suggestion(String kind, XmlElement change,
      {Map<String, dynamic>? proposed}) {
    final author = change.w('author') ?? '';
    final date = change.w('date') ?? '';
    final key = '$kind\u0000$author\u0000$date\u0000'
        '${proposed == null ? '' : jsonEncode(proposed)}';
    final last = _lastTrack[kind];
    if (last != null && last.key == key) return last.id;
    final id = allocator.allocate().value;
    _suggestions[id] = SuggestionRecord(
      id: SuggestionId(id),
      kind: kind,
      author: author,
      createdAt: parseDocxDate(change.w('date')),
      proposedAttrs: proposed,
    );
    _lastTrack[kind] = (key: key, id: id);
    return id;
  }

  // -- sections -------------------------------------------------------------

  Map<String, dynamic> _footnotePolicy(String main, XmlElement? sectPr) {
    var pr = sectPr?.wc('footnotePr');
    if (pr == null) {
      final settingsPart = _partOfType(main, 'settings');
      pr = settingsPart == null ? null : _xml(settingsPart)?.wc('footnotePr');
    }
    if (pr == null) return {};
    final out = <String, dynamic>{};
    final fmt = pr.wc('numFmt')?.val;
    final format = fmt == 'chicago' ? 'symbol' : numFmtToCounterStyle(fmt);
    if (format != null && format != 'decimal') {
      out['footnoteNumberingFormat'] = format;
    }
    final restart = pr.wc('numRestart')?.val;
    if (restart == 'eachSect') {
      out['footnoteNumberingReset'] = 'restart-per-section';
    } else if (restart == 'eachPage') {
      out['footnoteNumberingReset'] = 'restart-per-page';
    }
    return out;
  }

  Map<String, dynamic> _sectionAttrs(XmlElement? sectPr, _Story story) {
    final attrs = <String, dynamic>{};
    if (sectPr == null) return attrs;
    final size = sectPr.wc('pgSz');
    final width = measureToPt(size?.w('w'));
    final height = measureToPt(size?.w('h'));
    if (width != null && width > 0) attrs['pageInlineSize'] = width;
    if (height != null && height > 0) attrs['pageBlockSize'] = height;
    final margin = sectPr.wc('pgMar');
    final top = measureToPt(margin?.w('top'));
    final right = measureToPt(margin?.w('right'));
    final bottom = measureToPt(margin?.w('bottom'));
    final left = measureToPt(margin?.w('left'));
    if (top != null && right != null && bottom != null && left != null) {
      attrs['pageMargins'] = {
        'blockStart': top.abs(),
        'inlineEnd': right,
        'blockEnd': bottom.abs(),
        'inlineStart': left,
      };
    }
    // Header/footer distances; Word's default 0.5in (720) stays implicit.
    final headerTwips = _int(margin?.w('header'));
    final footerTwips = _int(margin?.w('footer'));
    if (headerTwips != null && headerTwips >= 0 && headerTwips != 720) {
      attrs['headerDistance'] = measureToPt(margin!.w('header'));
    }
    if (footerTwips != null && footerTwips >= 0 && footerTwips != 720) {
      attrs['footerDistance'] = measureToPt(margin!.w('footer'));
    }
    final cols = sectPr.wc('cols');
    final count = _int(cols?.w('num'));
    if (count != null && count > 1) {
      attrs['columnCount'] = count;
      final space = measureToPt(cols!.w('space'));
      attrs['columnGap'] = space ?? 36.0;
      if (_on(_attrToggle(cols.w('sep')))) {
        attrs['columnRule'] = {
          'width': 1.0,
          'style': 'solid',
          'color': '#000000'
        };
      }
      if (cols.w('equalWidth') == '0' || cols.w('equalWidth') == 'false') {
        final widths = <double>[];
        final spacings = <double>[];
        final colEls = cols.childrenNamed(nsW, 'col').toList();
        for (var k = 0; k < colEls.length; k++) {
          final w = measureToPt(colEls[k].w('w'));
          if (w == null || w <= 0) break;
          widths.add(w);
          if (k < colEls.length - 1) {
            spacings.add(measureToPt(colEls[k].w('space')) ?? 0);
          }
        }
        if (widths.length == count) {
          attrs['columnWidths'] = widths;
          attrs['columnSpacings'] = spacings;
        } else {
          features.add('unequal-columns');
        }
      }
    }
    final type = sectPr.wc('type')?.val;
    final breakType = switch (type) {
      'continuous' => 'continuous',
      'evenPage' => 'even-page',
      'oddPage' => 'odd-page',
      _ => null,
    };
    if (breakType != null) attrs['sectionBreakType'] = breakType;
    if (type == 'nextColumn') features.add('section-break-type');
    final lnNum = sectPr.wc('lnNumType');
    if (lnNum != null) {
      final countBy = _int(lnNum.w('countBy')) ?? 1;
      if (countBy > 0) {
        attrs['lineNumbering'] = {
          'mode': switch (lnNum.w('restart')) {
            'continuous' => 'continuous',
            'newSection' => 'restart-section',
            _ => 'restart-page',
          },
          'countBy': countBy,
          'start': (_int(lnNum.w('start')) ?? 0) + 1,
          'distance': measureToPt(lnNum.w('distance')) ?? 18.0,
        };
      }
    }
    final pgNum = sectPr.wc('pgNumType');
    if (pgNum != null) {
      final fmt = pgNum.w('fmt');
      final mapped = numFmtToCounterStyle(fmt);
      if (mapped != null && mapped != 'decimal') {
        attrs['pageNumberFormat'] = mapped;
      } else if (fmt != null && mapped == null) {
        features.add('page-number-format');
      }
      final start = _int(pgNum.w('start'));
      if (start != null && start >= 0) attrs['pageNumberStart'] = start;
    }
    if (sectPr.wc('sectPrChange') != null) {
      features.add('tracked-section-change');
    }
    final titlePage = _on(sectPr.wc('titlePg'));
    if (titlePage) attrs['titlePage'] = true;
    for (final kind in const ['header', 'footer']) {
      for (final ref in sectPr.childrenNamed(nsW, '${kind}Reference')) {
        final refType = ref.w('type') ?? 'default';
        final rId = ref.attr('id', nsR);
        if (rId == null) continue;
        final rel = story.rels[rId];
        if (rel == null || rel.external) continue;
        final template =
            _template(rel.target, kind == 'header' ? 'hdr' : 'ftr');
        if (template == null) continue;
        final variant = switch (refType) {
          'first' => templateVariantFirst,
          'even' => templateVariantEven,
          _ => templateVariantDefault,
        };
        attrs[templateAttrKey(kind, variant)] = template;
      }
    }
    return attrs;
  }

  /// Template id for a header/footer part; '' for a part without content
  /// (Word's way of switching an inherited header off).
  String? _template(String part, String rootName) {
    final cached = _templateByPart[part];
    if (cached != null) return cached;
    final root = _xml(part);
    if (root == null) return null;
    final story = _Story(part, _rels(part));
    final children = <_Node>[];
    _blocks(root, story, children.add, null, false);
    _flushPending(story, children.add);
    final empty = children.every((n) =>
        n.type == 'paragraph' &&
        n.attrs.isEmpty &&
        n.brk == null &&
        (n.items?.isEmpty ?? false));
    if (empty) return _templateByPart[part] = '';
    final node =
        _Node.container(_id(), 'template-body', {}, _nonEmpty(children));
    templateRoots.add(node);
    headersFooters++;
    return _templateByPart[part] = node.id.value;
  }

  // -- block level ----------------------------------------------------------

  void _flushPending(_Story story, void Function(_Node) sink) {
    if (story.pendingMarkers.isEmpty) return;
    final target = story.lastParagraph;
    if (target != null) {
      target.items!.addAll(story.pendingMarkers);
    } else {
      sink(_Node.leaf(_id(), 'paragraph', {}, [...story.pendingMarkers]));
    }
    story.pendingMarkers.clear();
  }

  void _blocks(
    XmlElement container,
    _Story story,
    void Function(_Node) sink,
    void Function(XmlElement sectPr)? onSectPr,
    bool main,
  ) {
    for (final child in _kids(container)) {
      if (child.ns != nsW) continue;
      switch (child.local) {
        case 'p':
          for (final node in _paragraph(child, story, main)) {
            sink(node);
          }
          final sectPr = child.wc('pPr')?.wc('sectPr');
          if (sectPr != null && onSectPr != null) onSectPr(sectPr);
        case 'tbl':
          sink(_table(child, story, main));
        case 'sdt':
          final content = child.wc('sdtContent');
          if (content != null) _blocks(content, story, sink, onSectPr, main);
        case 'customXml' || 'smartTag':
          _blocks(child, story, sink, onSectPr, main);
        case 'ins' || 'del' || 'moveFrom' || 'moveTo':
          _blocks(child, story, sink, onSectPr, main);
        case 'bookmarkStart' ||
              'bookmarkEnd' ||
              'commentRangeStart' ||
              'commentRangeEnd':
          final marker = _marker(child);
          if (marker == null) break;
          if (child.local.endsWith('End') && story.lastParagraph != null) {
            story.lastParagraph!.items!.add(marker);
          } else {
            story.pendingMarkers.add(marker);
          }
        case 'altChunk':
          features.add('alt-chunk');
        case 'subDoc':
          features.add('subdocument');
      }
    }
  }

  EmbedItem? _marker(XmlElement element) {
    switch (element.local) {
      case 'bookmarkStart':
        final name = element.w('name');
        final id = element.w('id');
        if (name == null || id == null || name == '_GoBack') return null;
        final modelId = bookmarkNameToId(name);
        _bookmarkNames[id] = modelId;
        return EmbedItem(
          embedType: bookmarkStartEmbedType,
          properties: {'bookmarkId': modelId},
        );
      case 'bookmarkEnd':
        final id = element.w('id');
        final modelId = id == null ? null : _bookmarkNames[id];
        if (modelId == null) return null;
        return EmbedItem(
          embedType: bookmarkEndEmbedType,
          properties: {'bookmarkId': modelId},
        );
      case 'commentRangeStart':
        final wordId = element.w('id');
        final id = _commentId(wordId);
        if (id == null) return null;
        _commentStarted.add(wordId!);
        return EmbedItem(
          embedType: commentStartEmbedType,
          properties: {'commentId': id.value},
        );
      case 'commentRangeEnd':
        final id = _commentId(element.w('id'));
        if (id == null) return null;
        return EmbedItem(
          embedType: commentEndEmbedType,
          properties: {'commentId': id.value},
        );
    }
    return null;
  }

  // -- tables ---------------------------------------------------------------

  Iterable<XmlElement> _unwrapped(XmlElement container, String name) sync* {
    for (final child in _kids(container)) {
      if (child.ns != nsW) continue;
      if (child.local == name) {
        yield child;
      } else if (child.local == 'sdt') {
        final content = child.wc('sdtContent');
        if (content != null) yield* _unwrapped(content, name);
      } else if (child.local == 'customXml') {
        yield* _unwrapped(child, name);
      }
    }
  }

  _Node _table(XmlElement table, _Story story, bool main) {
    if (main) tables++;
    final grid = [
      for (final col in table.wc('tblGrid')?.childrenNamed(nsW, 'gridCol') ??
          const <XmlElement>[])
        measureToPt(col.w('w')) ?? 0,
    ];
    final rows = <_Node>[];
    final open = <int, _Node>{};
    var headerRows = 0;
    var countingHeader = true;
    var maxColumns = 0;
    for (final tr in _unwrapped(table, 'tr')) {
      final trPr = tr.wc('trPr');
      if (countingHeader && _on(trPr?.wc('tblHeader'))) {
        headerRows++;
      } else {
        countingHeader = false;
      }
      if (trPr?.wc('ins') != null || trPr?.wc('del') != null) {
        features.add('tracked-table-change');
      }
      final before = _int(trPr?.wc('gridBefore')?.val) ?? 0;
      if (before > 0 || (_int(trPr?.wc('gridAfter')?.val) ?? 0) > 0) {
        features.add('table-row-offset');
      }
      var column = before;
      final cells = <_Node>[];
      _Node? previous;
      for (final tc in _unwrapped(tr, 'tc')) {
        final tcPr = tc.wc('tcPr');
        final span = (_int(tcPr?.wc('gridSpan')?.val) ?? 1).clamp(1, 1000);
        if (tcPr?.wc('cellIns') != null || tcPr?.wc('cellDel') != null) {
          features.add('tracked-table-change');
        }
        final hMerge = tcPr?.wc('hMerge');
        if (hMerge != null && hMerge.val != 'restart' && previous != null) {
          previous.attrs['colSpan'] =
              ((previous.attrs['colSpan'] as int?) ?? 1) + span;
          column += span;
          continue;
        }
        final vMerge = tcPr?.wc('vMerge');
        final continues = vMerge != null && vMerge.val != 'restart';
        if (continues && open[column] != null) {
          final anchor = open[column]!;
          anchor.attrs['rowSpan'] =
              ((anchor.attrs['rowSpan'] as int?) ?? 1) + 1;
          column += span;
          previous = null;
          continue;
        }
        final children = <_Node>[];
        final cellStory = _Story(story.part, story.rels);
        _blocks(tc, cellStory, children.add, null, main);
        _flushPending(cellStory, children.add);
        final attrs = <String, dynamic>{...docxCellAttrsFromTcPr(tcPr)};
        if (span > 1) attrs['colSpan'] = span;
        final cell =
            _Node.container(_id(), 'table-cell', attrs, _nonEmpty(children));
        for (var k = 0; k < span; k++) {
          open.remove(column + k);
        }
        if (vMerge != null && vMerge.val == 'restart') open[column] = cell;
        cells.add(cell);
        previous = cell;
        column += span;
      }
      if (column > maxColumns) maxColumns = column;
      rows.add(_Node.container(
          _id(), 'table-row', {...docxRowAttrsFromTrPr(trPr)}, cells));
    }
    final columns = grid.isNotEmpty ? grid.length : maxColumns;
    final attrs = <String, dynamic>{};
    if (columns > 0) {
      final widths = grid.length == columns && grid.every((w) => w > 0)
          ? grid
          : List<double>.filled(columns, 1);
      final total = widths.fold<double>(0, (a, b) => a + b);
      attrs['columnWidths'] = [
        for (final w in widths) (w / total * 1e6).roundToDouble() / 1e6,
      ];
    }
    if (headerRows > 0) attrs['headerRowCount'] = headerRows;
    return _Node.container(_id(), 'table', attrs, rows);
  }

  // -- paragraph properties -------------------------------------------------

  Map<String, Object?> _paraProps(XmlElement? pPr) {
    final out = <String, Object?>{};
    if (pPr == null) return out;
    final jc = pPr.wc('jc')?.val;
    if (jc != null) {
      out['textAlign'] = switch (jc) {
        'left' || 'start' => 'start',
        'right' || 'end' => 'end',
        'center' => 'center',
        'both' ||
        'distribute' ||
        'mediumKashida' ||
        'highKashida' ||
        'lowKashida' ||
        'thaiDistribute' =>
          'justify',
        _ => 'start',
      };
    }
    final ind = pPr.wc('ind');
    if (ind != null) {
      final start = measureToPt(ind.w('start') ?? ind.w('left'));
      final end = measureToPt(ind.w('end') ?? ind.w('right'));
      final first = measureToPt(ind.w('firstLine'));
      final hanging = measureToPt(ind.w('hanging'));
      if (start != null) out['marginInlineStart'] = start;
      if (end != null) out['marginInlineEnd'] = end;
      if (hanging != null) {
        out['textIndent'] = -hanging;
      } else if (first != null) {
        out['textIndent'] = first;
      }
    }
    final spacing = pPr.wc('spacing');
    if (spacing != null) {
      final before = measureToPt(spacing.w('before'));
      final after = measureToPt(spacing.w('after'));
      if (before != null) out['marginBlockStart'] = before;
      if (after != null) out['marginBlockEnd'] = after;
      final line = _int(spacing.w('line'));
      final rule = spacing.w('lineRule') ?? 'auto';
      if (line != null && line > 0) {
        if (rule == 'auto') {
          out['lineHeight'] = (line / 240 * 1000).roundToDouble() / 1000;
        } else {
          out['lineHeight'] = docxLineHeightRuleFrom(line, rule);
        }
      }
    }
    final pageBreak = pPr.wc('pageBreakBefore');
    if (pageBreak != null) out['breakBefore'] = _on(pageBreak) ? 'page' : null;
    out.addAll(docxKeepPropsFrom(pPr));
    final numPr = pPr.wc('numPr');
    if (numPr != null) {
      final numId = numPr.wc('numId')?.val;
      if (numId != null) out['\$numId'] = numId;
      final ilvl = _int(numPr.wc('ilvl')?.val);
      if (ilvl != null) out['\$ilvl'] = ilvl;
    }
    final border = pPr.wc('pBdr');
    if (border != null) {
      final bottom = border.wc('bottom');
      final others = border.elements.where((e) => e.local != 'bottom');
      if (bottom != null && bottom.val != 'none' && bottom.val != 'nil') {
        out['\$bottomBorder'] = true;
      }
      if (others.any((e) => e.val != 'none' && e.val != 'nil')) {
        out['\$border'] = true;
      }
      out['paragraphBorders'] = docxParagraphBordersFrom(border);
    }
    final shd = pPr.wc('shd');
    if (shd != null) out['paragraphShading'] = docxParagraphShadingFrom(shd);
    if (pPr.wc('framePr') != null) out['\$frame'] = true;
    return out;
  }

  /// Tab stops through the style chain (`clear` removes inherited stops).
  void _mergeTabs(Map<double, Map<String, dynamic>> tabs, XmlElement? pPr) {
    final list = pPr?.wc('tabs');
    if (list == null) return;
    for (final tab in list.childrenNamed(nsW, 'tab')) {
      final pos = measureToPt(tab.w('pos'));
      if (pos == null) continue;
      final val = tab.val ?? 'left';
      if (val == 'clear') {
        tabs.remove(pos);
        continue;
      }
      if (val == 'bar' || val == 'num') continue;
      tabs[pos] = {
        'position': pos,
        'alignment': switch (val) {
          'center' => 'center',
          'right' || 'end' => 'right',
          'decimal' => 'decimal',
          _ => 'left',
        },
        'leader': switch (tab.w('leader')) {
          'dot' || 'middleDot' => 'dot',
          'hyphen' => 'dash',
          'underscore' || 'heavy' => 'line',
          _ => 'none',
        },
      };
    }
  }

  // -- run properties -------------------------------------------------------

  Map<String, Object?> _runProps(XmlElement? rPr, Set<String> notes) {
    final out = <String, Object?>{};
    if (rPr == null) return out;
    for (final child in rPr.elements) {
      if (child.ns != nsW) continue;
      switch (child.local) {
        case 'b':
          out['bold'] = _on(child) ? true : null;
        case 'i':
          out['italic'] = _on(child) ? true : null;
        case 'u':
          final v = child.val;
          out['underline'] = v == null || v != 'none' ? true : null;
        case 'strike' || 'dstrike':
          out['strikethrough'] = _on(child) ? true : null;
        case 'caps':
          out['textTransform'] = _on(child) ? 'uppercase' : null;
        case 'smallCaps':
          out['smallCaps'] = _on(child) ? true : null;
        case 'vanish':
          out['hidden'] = _on(child) ? true : null;
        case 'outline' || 'emboss' || 'imprint' || 'shadow':
          if (_on(child)) notes.add('text-effects');
        case 'vertAlign':
          out['verticalAlign'] = switch (child.val) {
            'superscript' => 'super',
            'subscript' => 'sub',
            _ => null,
          };
        case 'color':
          final color = hexToCss(child.val);
          out['color'] = color;
        case 'highlight':
          final v = child.val;
          final hex = v == null ? null : wordHighlightColors[v];
          out['highlight'] = hex == null ? null : '#$hex';
        case 'shd':
          final fill = child.w('fill');
          final color = child.w('color');
          if (child.val == 'solid' && color != null && color != 'auto') {
            out['highlight'] = hexToCss(color);
          } else {
            out['backgroundColor'] = hexToCss(fill);
          }
        case 'sz':
          final size = double.tryParse(child.val ?? '');
          if (size != null && size > 0) {
            // Half-points → the model's px (font_size_units.dart).
            out['fontSize'] = docxFontSizeFromHalfPoints(size);
          }
        case 'rFonts':
          final font = child.w('ascii') ??
              child.w('hAnsi') ??
              _themeFont(child.w('asciiTheme') ?? child.w('hAnsiTheme')) ??
              child.w('eastAsia') ??
              child.w('cs');
          if (font != null && font.isNotEmpty) out['fontFamily'] = font;
        case 'lang':
          final lang = child.val;
          if (lang != null && lang.isNotEmpty) out['lang'] = lang;
        case 'spacing':
          final spacing = measureToPt(child.val);
          out['letterSpacing'] =
              spacing == null || spacing == 0 ? null : spacing;
      }
    }
    return out;
  }

  String? _themeFont(String? theme) {
    if (theme == null) return null;
    if (theme.startsWith('minor')) return _minorFont;
    if (theme.startsWith('major')) return _majorFont;
    return null;
  }

  // -- paragraph ------------------------------------------------------------

  List<_Node> _paragraph(XmlElement p, _Story story, bool main) {
    if (main) paragraphs++;
    final pPr = p.wc('pPr');
    final styleId = pPr?.wc('pStyle')?.val ?? _defaultParagraphStyle;
    final chain = _chain(styleId);
    final helper = styleId == docxHelperStyleId;
    // A plain paragraph style kept as a named style: its own formatting is
    // resolved at render time, so only the chain up to the default paragraph
    // style is flattened into direct attrs.
    final named = pPr?.wc('numPr') == null ? _namedStyle(styleId) : null;
    final flatChain = named == null ? chain : _baseChain(chain);

    // Paragraph properties: defaults → style chain → direct.
    final styled = <String, Object?>{};
    styled.addAll(_paraProps(_defaultPPr));
    final tabs = <double, Map<String, dynamic>>{};
    _mergeTabs(tabs, _defaultPPr);
    for (final style in chain) {
      if (identical(flatChain, chain) || flatChain.contains(style)) {
        styled.addAll(_paraProps(style.pPr));
      }
      _mergeTabs(tabs, style.pPr);
    }
    final direct = _paraProps(pPr);
    _mergeTabs(tabs, pPr);

    final heading = _headingLevelOf(chain);
    final numId = (direct['\$numId'] ?? styled['\$numId']) as String?;
    final ilvl = (direct['\$ilvl'] ?? styled['\$ilvl'] ?? 0) as int;
    if (pPr?.wc('pPrChange') != null) features.add('paragraph-format-change');
    if (direct['\$frame'] == true) features.add('frames');

    String type = 'paragraph';
    final attrs = <String, dynamic>{};
    ({String listId, int value})? list;
    if (heading != null) {
      type = 'heading';
      attrs['level'] = heading;
      if (numId != null && numId != '0' && _nums.containsKey(numId)) {
        features.add('numbered-headings');
      }
    } else if (numId != null && numId != '0') {
      list = _listItem(numId, ilvl);
      if (list != null) {
        type = 'list-item';
        attrs['listId'] = list.listId;
        if (ilvl > 0) attrs['listLevel'] = ilvl.clamp(0, 8);
      }
    }
    if (named != null && heading == null && type == 'paragraph') {
      attrs[paragraphStyleAttr] = named;
    }

    const blockKeys = [
      'textAlign',
      'marginInlineStart',
      'marginInlineEnd',
      'textIndent',
      'marginBlockStart',
      'marginBlockEnd',
      'lineHeight',
      'breakBefore',
      'keepWithNext',
      'keepLinesTogether',
      'widowControl',
      'paragraphBorders',
      'paragraphShading',
    ];
    for (final key in blockKeys) {
      Object? value;
      if (direct.containsKey(key)) {
        value = direct[key];
      } else if (styled.containsKey(key)) {
        value = styled[key];
        // A heading keeps its paragraph by the heading look, not an attr.
        if (heading != null &&
            (key == 'keepWithNext' || key == 'keepLinesTogether')) {
          value = null;
        }
        if (type == 'list-item' &&
            (key == 'marginInlineStart' || key == 'textIndent')) {
          value = null;
        }
        if (value == 0 || value == 0.0 || value == 'start') value = null;
        if (key == 'marginBlockEnd' && value == docxBaselineSpaceAfter) {
          value = null;
        }
        if (key == 'lineHeight' && value == docxBaselineLineHeight) {
          value = null;
        }
      }
      if (value != null) attrs[key] = value;
    }
    if (tabs.isNotEmpty) {
      final sorted = tabs.keys.toList()..sort();
      attrs['tabStops'] = [for (final k in sorted) tabs[k]];
    }

    // Run-level base: docDefaults → paragraph style chain.
    final notes = <String>{};
    final runBase = <String, Object?>{};
    runBase.addAll(_runProps(_defaultRPr, notes));
    for (final style in flatChain) {
      runBase.addAll(_runProps(style.rPr, notes));
    }
    final styledNotes = Set<String>.of(notes);

    // Paragraph mark.
    final markRPr = pPr?.wc('rPr');
    BreakSuggestion? brk;
    Map<String, dynamic>? markAttrs;
    if (markRPr != null) {
      final ins = markRPr.wc('ins') ?? markRPr.wc('moveTo');
      final del = markRPr.wc('del') ?? markRPr.wc('moveFrom');
      // Resolve the mark's suggestions after the content (document order).
      final markProps = _runProps(markRPr, <String>{});
      final cleaned = <String, dynamic>{};
      for (final e in markProps.entries) {
        if (e.value != null && e.value != false) cleaned[e.key] = e.value;
      }
      if (cleaned.isNotEmpty) markAttrs = cleaned;
      if (ins != null || del != null) {
        brk = BreakSuggestion(
          insertionId: ins == null ? null : SuggestionId('\u0000pending-ins'),
          deletionId: del == null ? null : SuggestionId('\u0000pending-del'),
        );
      }
    }

    final para = _Para();
    if (story.pendingMarkers.isNotEmpty) {
      para.items.addAll(story.pendingMarkers);
      story.pendingMarkers.clear();
    }
    final context = _RunScope(
      story: story,
      para: para,
      runBase: runBase,
      styledNotes: styledNotes,
      headingLevel: heading,
    );
    final hiddenAtStart = _hidden(story);
    _inline(p, context, const _Ctx());
    final dropIfEmpty = hiddenAtStart ||
        _hidden(story) ||
        para.after.any((n) => n.type == 'table-of-contents');

    // Paragraph-mark suggestions, now in document order after the content.
    if (brk != null) {
      final ins = markRPr!.wc('ins') ?? markRPr.wc('moveTo');
      final del = markRPr.wc('del') ?? markRPr.wc('moveFrom');
      brk = BreakSuggestion(
        insertionId:
            ins == null ? null : SuggestionId(_suggestion('insertion', ins)),
        deletionId:
            del == null ? null : SuggestionId(_suggestion('deletion', del)),
      );
    }
    if (brk?.insertionId == null) _lastTrack.remove('insertion');
    if (brk?.deletionId == null) _lastTrack.remove('deletion');

    return _finishParagraph(
      story: story,
      para: para,
      type: type,
      attrs: attrs,
      brk: brk,
      markAttrs: markAttrs,
      helper: helper,
      bottomBorder: direct['\$bottomBorder'] == true,
      otherBorder: direct['\$border'] == true,
      wordValue: list?.value,
      // A paragraph that only anchors floating objects is replaced by them.
      dropIfEmpty: dropIfEmpty || (para.before.isNotEmpty && brk == null),
    );
  }

  List<_Node> _finishParagraph({
    required _Story story,
    required _Para para,
    required String type,
    required Map<String, dynamic> attrs,
    required BreakSuggestion? brk,
    required Map<String, dynamic>? markAttrs,
    required bool helper,
    required bool bottomBorder,
    required bool otherBorder,
    required int? wordValue,
    required bool dropIfEmpty,
  }) {
    final out = <_Node>[...para.before];
    // Split at manual page breaks.
    final segments = <List<InlineItem>>[[]];
    final segmentBreaks = <String>['page'];
    for (final item in para.items) {
      if (item is EmbedItem && item.embedType == _pageBreakPlaceholder) {
        segments.add([]);
        segmentBreaks
            .add(item.properties['column'] == true ? 'column' : 'page');
      } else {
        segments.last.add(item);
      }
    }
    bool hasContent(List<InlineItem> items) => items.any(
        (i) => i is TextItem || (i is EmbedItem && !isStructural(i.embedType)));
    // A column break opening the paragraph moves the whole paragraph to the
    // next column (how the exporter writes `breakBefore: column`).
    if (segments.length > 1 &&
        segmentBreaks[1] == 'column' &&
        !hasContent(segments[0])) {
      segments[1].insertAll(0, segments.removeAt(0));
      segmentBreaks.removeAt(0);
      segmentBreaks[0] = 'column';
    }

    final allEmpty = segments.every((s) => !hasContent(s));
    if ((helper || dropIfEmpty) && allEmpty && segments.length == 1) {
      // A synthetic carrier paragraph (section break after a table, floating
      // image anchor, cell closer) or one wholly inside a replaced field:
      // keep its markers for the next block.
      final markers = segments.single;
      if (markers.isNotEmpty) story.pendingMarkers.addAll(markers);
      out.addAll(para.after);
      return out;
    }
    if ((bottomBorder || para.horizontalRule) &&
        allEmpty &&
        segments.length == 1 &&
        segments.single.isEmpty) {
      out.add(_Node.atomic(_id(), 'horizontal-line', {}));
      out.addAll(para.after);
      return out;
    }

    // A paragraph holding exactly one block-capable drawing becomes it.
    if (segments.length == 1 && segments.single.length == 1) {
      final only = segments.single.single;
      if (only is EmbedItem && only.embedType == _drawingPlaceholder) {
        final drawing = para.drawings[only.properties['index'] as int];
        final block = drawing.block;
        if (block != null && !drawing.forceInline) {
          if (block.type == 'text-box' || block.type == 'shape') {
            block.attrs['alignment'] = switch (attrs['textAlign']) {
              'center' => 'center',
              'end' => 'inline-end',
              _ => 'inline-start',
            };
          }
          out.add(block);
          out.addAll(para.after);
          return out;
        }
      }
    }

    final nodes = <_Node>[];
    for (var k = 0; k < segments.length; k++) {
      final items = <InlineItem>[];
      for (final item in segments[k]) {
        if (item is EmbedItem && item.embedType == _drawingPlaceholder) {
          final drawing = para.drawings[item.properties['index'] as int];
          if (drawing.inlineImage != null) {
            items.add(EmbedItem(
              embedType: inlineImageEmbedType,
              attrs: item.attrs,
              properties: drawing.inlineImage!,
            ));
          } else if (drawing.block != null) {
            features.add('inline-shape');
            para.after.add(drawing.block!);
          }
          continue;
        }
        items.add(item);
      }
      final nodeAttrs = Map<String, dynamic>.of(attrs);
      if (k > 0 || segmentBreaks[0] == 'column') {
        nodeAttrs['breakBefore'] = segmentBreaks[k];
      }
      final node = _Node.leaf(_id(), type, nodeAttrs, items);
      if (k == 0) node.wordValue = wordValue;
      nodes.add(node);
    }
    nodes.last.brk = brk;
    nodes.last.markAttrs = markAttrs;
    story.lastParagraph = nodes.last;
    out.addAll(nodes);
    out.addAll(para.after);
    return out;
  }

  static bool isStructural(String type) =>
      type == bookmarkStartEmbedType ||
      type == bookmarkEndEmbedType ||
      type == commentStartEmbedType ||
      type == commentEndEmbedType;

  // -- inline content -------------------------------------------------------

  void _inline(XmlElement container, _RunScope scope, _Ctx ctx) {
    for (final child in _kids(container)) {
      if (child.ns != nsW) {
        if (child.ns.contains('officeDocument/2006/math')) {
          features.add('equations');
          final text = [
            for (final t in child.descendants(child.ns, 't')) t.text,
          ].join();
          if (text.isNotEmpty) {
            _emit(scope,
                TextItem(text: text, attrs: _attrsFor(scope, null, ctx)));
          }
        }
        continue;
      }
      switch (child.local) {
        case 'r':
          _run(child, scope, ctx);
        case 'hyperlink':
          final rId = child.attr('id', nsR);
          final anchor = child.w('anchor');
          String? link;
          if (rId != null) {
            final rel = scope.story.rels[rId];
            if (rel != null) link = rel.target;
          }
          if (anchor != null && anchor.isNotEmpty) {
            link = '${link ?? ''}#${bookmarkNameToId(anchor)}';
          }
          if (link != null && !isExportSafeLinkUrl(link)) link = null;
          _inline(child, scope, ctx.withLink(link ?? ctx.link));
        case 'ins' || 'moveTo':
          _inline(child, scope, ctx.withIns(_suggestion('insertion', child)));
        case 'del' || 'moveFrom':
          _inline(child, scope, ctx.withDel(_suggestion('deletion', child)));
        case 'smartTag' || 'customXml' || 'dir' || 'bdo':
          _inline(child, scope, ctx);
        case 'sdt':
          final content = child.wc('sdtContent');
          if (content != null) _inline(content, scope, ctx);
        case 'fldSimple':
          _simpleField(child, scope, ctx);
        case 'bookmarkStart' ||
              'bookmarkEnd' ||
              'commentRangeStart' ||
              'commentRangeEnd':
          final marker = _marker(child);
          if (marker != null) scope.para.items.add(marker);
        case 'subDoc':
          features.add('subdocument');
      }
    }
  }

  Map<String, dynamic> _attrsFor(
    _RunScope scope,
    XmlElement? rPr,
    _Ctx ctx, {
    Set<String>? notes,
  }) {
    final collected = notes ?? <String>{};
    final merged = <String, Object?>{};
    // Paragraph-style and character-style contributions, filtered so that
    // values merely restating the editor baseline are not materialised.
    final styled = Map<String, Object?>.of(scope.runBase);
    final charStyle = rPr?.wc('rStyle')?.val;
    final namedChar = _namedStyle(charStyle);
    if (namedChar == null) {
      for (final style in _chain(charStyle)) {
        styled.addAll(_runProps(style.rPr, collected));
      }
    }
    styled.remove('lang');
    if (styled['fontFamily'] == docxBaselineFont) styled.remove('fontFamily');
    if (styled['fontSize'] == docxBaselineFontSizePx) {
      styled.remove('fontSize');
    }
    final level = scope.headingLevel;
    if (level != null) {
      if (styled['bold'] == true) styled.remove('bold');
      if (styled['fontSize'] == docxHeadingSizes[level]) {
        styled.remove('fontSize');
      }
    }
    if (ctx.link != null) {
      styled.remove('color');
      styled.remove('underline');
    }
    merged.addAll(styled);
    final own = _runProps(rPr, collected);
    merged.addAll(own);
    final out = <String, dynamic>{};
    for (final e in merged.entries) {
      if (e.value != null && e.value != false) out[e.key] = e.value;
    }
    if (namedChar != null) {
      out[characterStyleAttr] = namedChar;
      // A direct "off" (`<w:i w:val="0"/>`) still beats the style.
      final fromStyle = resolvedNamedStyleAttrs(namedStyles, namedChar).run;
      for (final e in own.entries) {
        if (e.value == null && fromStyle[e.key] == true) out[e.key] = false;
      }
    }
    if (ctx.link != null) out['link'] = ctx.link;
    if (ctx.ins != null) out[insertionSuggestionAttr] = ctx.ins;
    if (ctx.del != null) out[deletionSuggestionAttr] = ctx.del;
    return out;
  }

  void _run(XmlElement run, _RunScope scope, _Ctx ctx) {
    final rPr = run.wc('rPr');
    final notes = <String>{};
    var attrs = _attrsFor(scope, rPr, ctx, notes: notes);
    final isReference = run.wc('footnoteReference') != null ||
        run.wc('endnoteReference') != null;
    if (!isReference) {
      features
        ..addAll(notes)
        ..addAll(scope.styledNotes);
    }

    // Tracked run formatting: live attrs are the OLD formatting; the
    // suggestion proposes the current ones.
    final change = rPr?.wc('rPrChange');
    if (change != null) {
      final old = _attrsFor(scope, change.wc('rPr'), ctx);
      final proposed = <String, dynamic>{};
      for (final e in attrs.entries) {
        if (old[e.key] != e.value) proposed[e.key] = e.value;
      }
      for (final k in old.keys) {
        if (!attrs.containsKey(k)) proposed[k] = null;
      }
      if (proposed.isNotEmpty) {
        final id = _suggestion('formatting', change, proposed: proposed);
        attrs = {...old, formattingSuggestionKey(SuggestionId(id)): true};
      }
    }

    for (final child in _kids(run)) {
      if (child.ns != nsW) continue;
      switch (child.local) {
        case 't' || 'delText':
          final text = child.text;
          if (text.isNotEmpty) _emit(scope, TextItem(text: text, attrs: attrs));
        case 'instrText' || 'delInstrText':
          if (scope.story.fields.isNotEmpty &&
              !scope.story.fields.last.result) {
            scope.story.fields.last.instr += child.text;
          }
        case 'fldChar':
          _fieldChar(child, scope, attrs);
        case 'tab' || 'ptab':
          _emit(scope, EmbedItem(embedType: tabEmbedType, attrs: attrs));
        case 'br':
          final type = child.w('type');
          if (type == 'page') {
            _emit(scope, const EmbedItem(embedType: _pageBreakPlaceholder));
          } else if (type == 'column') {
            // Split like a page break; the next part starts a new column.
            _emit(
                scope,
                const EmbedItem(
                    embedType: _pageBreakPlaceholder,
                    properties: {'column': true}));
          } else {
            _emit(
                scope, EmbedItem(embedType: hardBreakEmbedType, attrs: attrs));
          }
        case 'cr':
          _emit(scope, EmbedItem(embedType: hardBreakEmbedType, attrs: attrs));
        case 'noBreakHyphen':
          _emit(scope, TextItem(text: '‑', attrs: attrs));
        case 'softHyphen':
          _emit(scope, TextItem(text: '­', attrs: attrs));
        case 'sym':
          final code = int.tryParse(child.w('char') ?? '', radix: 16);
          if (code != null) {
            final mapped =
                code >= 0xF000 && code <= 0xF0FF ? code - 0xF000 : code;
            _emit(scope,
                TextItem(text: String.fromCharCode(mapped), attrs: attrs));
          }
        case 'drawing':
          _drawingItem(child, scope, attrs);
        case 'pict':
          _pict(child, scope, attrs);
        case 'object':
          features.add('ole-objects');
        case 'footnoteReference':
          final anchor = _footnoteAnchor(child, attrs);
          if (anchor != null) _emit(scope, anchor);
        case 'endnoteReference':
          final anchor = _footnoteAnchor(child, attrs, endnote: true);
          if (anchor != null) _emit(scope, anchor);
        case 'commentReference':
          final wordId = child.w('id');
          final id = _commentId(wordId);
          if (id != null && !_commentStarted.contains(wordId)) {
            _commentStarted.add(wordId!);
            scope.para.items
              ..add(EmbedItem(
                embedType: commentStartEmbedType,
                properties: {'commentId': id.value},
              ))
              ..add(EmbedItem(
                embedType: commentEndEmbedType,
                properties: {'commentId': id.value},
              ));
          }
        case 'ruby':
          features.add('ruby');
          final base = child.wc('rubyBase');
          if (base != null) _inline(base, scope, ctx);
      }
    }
  }

  /// Adds an item unless an open field hides it.
  bool _hidden(_Story story) => story.fields
      .any((f) => !f.result || f.kind == 'embed' || f.kind == 'toc');

  void _emit(_RunScope scope, InlineItem item) {
    final fields = scope.story.fields;
    if (_hidden(scope.story)) return;
    String? link;
    for (final field in fields) {
      if (field.kind == 'link') link = field.link;
    }
    var out = item;
    if (link != null && item.attrs['link'] == null) {
      final attrs = {...item.attrs, 'link': link};
      out = item is TextItem
          ? TextItem(text: item.text, attrs: attrs)
          : EmbedItem(
              embedType: (item as EmbedItem).embedType,
              attrs: attrs,
              properties: item.properties,
            );
    }
    if (out is EmbedItem && out.embedType == _pageBreakPlaceholder) {
      scope.para.items.add(out);
      return;
    }
    final attrs = out.attrs;
    if (attrs[insertionSuggestionAttr] == null) _lastTrack.remove('insertion');
    if (attrs[deletionSuggestionAttr] == null) _lastTrack.remove('deletion');
    if (!attrs.keys.any(isFormattingSuggestionKey)) {
      _lastTrack.remove('formatting');
    }
    scope.para.items.add(out);
  }

  // -- fields ---------------------------------------------------------------

  void _fieldChar(
      XmlElement fldChar, _RunScope scope, Map<String, dynamic> attrs) {
    final fields = scope.story.fields;
    switch (fldChar.w('fldCharType')) {
      case 'begin':
        fields.add(_Field(attrs));
      case 'separate':
        if (fields.isEmpty) return;
        final field = fields.last;
        _classifyField(field, scope);
        field.result = true;
      case 'end':
        if (fields.isEmpty) return;
        final field = fields.last;
        if (!field.result) _classifyField(field, scope);
        fields.removeLast();
    }
  }

  List<String> _fieldTokens(String instr) {
    final tokens = <String>[];
    final re = RegExp(r'"([^"]*)"|(\S+)');
    for (final m in re.allMatches(instr)) {
      tokens.add(m.group(1) ?? m.group(2)!);
    }
    return tokens;
  }

  /// Decides what a field becomes once its instruction is known, emitting
  /// the replacement embed / block where it stands.
  void _classifyField(_Field field, _RunScope scope) {
    if (field.kind.isNotEmpty) return;
    final tokens = _fieldTokens(field.instr);
    final name = tokens.isEmpty ? '' : tokens.first.toUpperCase();
    String? formatSwitch;
    for (var k = 0; k < tokens.length - 1; k++) {
      if (tokens[k] == r'\*') formatSwitch ??= tokens[k + 1];
    }
    // Temporarily mark the field as a result-less embed so nothing it
    // contains is emitted; the embed itself is emitted outside of it.
    final fields = scope.story.fields;
    void emitOutside(InlineItem item) {
      final saved = fields.removeLast();
      _emit(scope, item);
      fields.add(saved);
    }

    switch (name) {
      case 'PAGE' || 'NUMPAGES' || 'SECTIONPAGES':
        field.kind = 'embed';
        emitOutside(EmbedItem(
          embedType: pageFieldEmbedType,
          attrs: field.attrs,
          properties: {
            'fieldKind': name == 'PAGE' ? 'page-number' : 'page-count',
            'numberStyle': fieldSwitchToCounterStyle(formatSwitch) ?? 'decimal',
          },
        ));
      case 'REF' || 'PAGEREF':
        if (tokens.length < 2) {
          field.kind = 'pass';
          return;
        }
        field.kind = 'embed';
        final page = name == 'PAGEREF';
        final number = tokens.contains(r'\r') ||
            tokens.contains(r'\n') ||
            tokens.contains(r'\w');
        final mode = page ? 'page' : (number ? 'number' : 'text');
        emitOutside(EmbedItem(
          embedType: crossReferenceEmbedType,
          attrs: field.attrs,
          properties: {
            'bookmarkId': bookmarkNameToId(tokens[1]),
            'refMode': mode,
            if (page)
              'numberStyle':
                  fieldSwitchToCounterStyle(formatSwitch) ?? 'decimal',
          },
        ));
      case 'TOC':
        field.kind = 'toc';
        scope.para.after.add(_tocBlock(tokens));
      case 'HYPERLINK':
        String? target;
        String? anchor;
        for (var k = 1; k < tokens.length; k++) {
          if (tokens[k] == r'\l' && k + 1 < tokens.length) {
            anchor = tokens[++k];
          } else if (!tokens[k].startsWith(r'\')) {
            target ??= tokens[k];
          } else if (tokens[k] == r'\o' || tokens[k] == r'\t') {
            k++;
          }
        }
        var link = target;
        if (anchor != null) link = '${link ?? ''}#${bookmarkNameToId(anchor)}';
        field.kind =
            link != null && isExportSafeLinkUrl(link) ? 'link' : 'pass';
        field.link = field.kind == 'link' ? link : null;
      default:
        field.kind = 'pass';
        if (name.isNotEmpty) features.add('fields');
    }
  }

  _Node _tocBlock(List<String> tokens) {
    final attrs = <String, dynamic>{};
    for (var k = 1; k < tokens.length; k++) {
      if (tokens[k] == r'\o' && k + 1 < tokens.length) {
        final range = RegExp(r'^(\d)-(\d)$').firstMatch(tokens[k + 1]);
        if (range != null) {
          final from = int.parse(range.group(1)!).clamp(1, 6);
          final to = int.parse(range.group(2)!).clamp(1, 6);
          final levels = [for (var l = from; l <= to; l++) l];
          if (levels.isNotEmpty && levels.length != 6) attrs['levels'] = levels;
        }
      }
      if (tokens[k] == r'\n') attrs['showPageNumbers'] = false;
    }
    return _Node.atomic(_id(), 'table-of-contents', attrs);
  }

  void _simpleField(XmlElement field, _RunScope scope, _Ctx ctx) {
    final runs = field.childrenNamed(nsW, 'r').toList();
    final attrs =
        _attrsFor(scope, runs.isEmpty ? null : runs.first.wc('rPr'), ctx);
    final open = _Field(attrs)..instr = field.w('instr') ?? '';
    scope.story.fields.add(open);
    _classifyField(open, scope);
    open.result = true;
    _inline(field, scope, ctx);
    scope.story.fields.removeLast();
  }

  // -- drawings -------------------------------------------------------------

  void _drawingItem(
      XmlElement drawing, _RunScope scope, Map<String, dynamic> attrs) {
    final anchor = drawing.child(nsWp, 'anchor');
    final inline = drawing.child(nsWp, 'inline');
    final frame = anchor ?? inline;
    if (frame == null) return;
    final result = _drawingFrame(frame, anchor != null, scope.story);
    if (result == null) return;
    if (_hidden(scope.story)) return;
    if (result.anchored && result.block != null) {
      scope.para.before.add(result.block!);
      return;
    }
    scope.para.drawings.add(result);
    _emit(
      scope,
      EmbedItem(
        embedType: _drawingPlaceholder,
        attrs: attrs,
        properties: {'index': scope.para.drawings.length - 1},
      ),
    );
  }

  _Drawing? _drawingFrame(XmlElement frame, bool anchored, _Story story) {
    final extent = frame.child(nsWp, 'extent');
    final width = roundPt((_int(extent?.attr('cx')) ?? 0) / emuPerPoint);
    final height = roundPt((_int(extent?.attr('cy')) ?? 0) / emuPerPoint);
    final docPr = frame.child(nsWp, 'docPr');
    final name = docPr?.attr('name') ?? '';
    final alt = docPr?.attr('descr') ?? docPr?.attr('title') ?? '';
    final data = frame.child(nsA, 'graphic')?.child(nsA, 'graphicData');
    if (data == null) return null;
    final uri = data.attr('uri') ?? '';
    String? wrap;
    if (anchored) {
      final wraps = frame.elements
          .where((e) => e.ns == nsWp && e.local.startsWith('wrap'))
          .map((e) => e.local);
      final square = wraps.any(
          (w) => w == 'wrapSquare' || w == 'wrapTight' || w == 'wrapThrough');
      if (square) {
        final h = frame.child(nsWp, 'positionH');
        final align = h?.child(nsWp, 'align')?.text.trim();
        if (align == 'left' || align == 'inside') {
          wrap = 'left';
        } else if (align == 'right' || align == 'outside') {
          wrap = 'right';
        } else if (align == null) {
          final offset = (_int(h?.child(nsWp, 'posOffset')?.text.trim()) ?? 0) /
              emuPerPoint;
          wrap = offset + width / 2 > 234 ? 'right' : 'left';
          features.add('floating-position');
        }
      } else {
        features.add('floating-position');
      }
    }

    if (uri.endsWith('/picture')) {
      final pic = data.child(nsPic, 'pic');
      final blip = pic?.child(nsPic, 'blipFill')?.child(nsA, 'blip');
      final src = _imageSource(
          blip?.attr('embed', nsR), blip?.attr('link', nsR), story);
      if (src == null) return null;
      images++;
      final blockAttrs = <String, dynamic>{
        'src': src,
        if (width > 0) 'width': width,
        if (height > 0) 'height': height,
        if (alt.isNotEmpty) 'alt': alt,
        if (wrap != null) 'wrap': wrap,
      };
      return _Drawing(
        anchored: anchored,
        block: _Node.atomic(_id(), 'image', blockAttrs),
        inlineImage: anchored
            ? null
            : {'src': src, 'width': width, 'height': height, 'alt': alt},
        forceInline: name.startsWith('Inline Image'),
      );
    }
    if (uri.endsWith('/wordprocessingShape')) {
      final shape = data.child(nsWps, 'wsp');
      if (shape == null) return null;
      final node = _shape(shape, width, height, story);
      if (node == null) return null;
      if (anchored) {
        final align =
            frame.child(nsWp, 'positionH')?.child(nsWp, 'align')?.text.trim();
        node.attrs['alignment'] = switch (align) {
          'center' => 'center',
          'right' || 'outside' => 'inline-end',
          _ => 'inline-start',
        };
        if (align == null) features.add('floating-position');
      }
      return _Drawing(anchored: anchored, block: node);
    }
    if (uri.contains('/chart')) {
      features.add('charts');
    } else if (uri.contains('/diagram')) {
      features.add('smartart');
    } else if (uri.contains('wordprocessingGroup')) {
      features.add('group-shapes');
    } else {
      features.add('ole-objects');
    }
    return null;
  }

  String? _imageSource(String? embed, String? link, _Story story) {
    final rel = story.rels[embed ?? link ?? ''];
    if (rel == null) return null;
    if (rel.external) {
      if (isSafeImageUrl(rel.target)) {
        features.add('external-image');
        return rel.target;
      }
      return null;
    }
    final bytes = files[rel.target];
    if (bytes == null) return null;
    final ext = rel.target.split('.').last.toLowerCase();
    final type = sniffImageType(bytes) ?? docxRasterMediaTypes[ext];
    if (type == null) {
      features.add('image-format');
      return null;
    }
    return 'data:$type;base64,${base64Encode(bytes)}';
  }

  _Node? _shape(XmlElement wsp, double width, double height, _Story story) {
    final spPr = wsp.child(nsWps, 'spPr');
    final geometry = spPr?.child(nsA, 'prstGeom')?.attr('prst') ?? 'rect';
    final textBox = wsp.child(nsWps, 'txbx')?.child(nsW, 'txbxContent');
    final isTextBox = wsp.child(nsWps, 'cNvSpPr')?.attr('txBox') == '1' ||
        (textBox != null && geometry == 'rect');
    String? fill;
    final solid = spPr?.child(nsA, 'solidFill')?.child(nsA, 'srgbClr')?.attr(
          'val',
        );
    if (spPr?.child(nsA, 'noFill') != null) {
      fill = 'transparent';
    } else if (solid != null) {
      fill = hexToCss(solid);
    }
    final ln = spPr?.child(nsA, 'ln');
    String? outline;
    double? outlineWidth;
    if (ln != null) {
      if (ln.child(nsA, 'noFill') != null) {
        outline = 'transparent';
        outlineWidth = 0;
      } else {
        outline = hexToCss(
            ln.child(nsA, 'solidFill')?.child(nsA, 'srgbClr')?.attr('val'));
      }
      final w = _int(ln.attr('w'));
      if (w != null) outlineWidth = roundPt(w / emuPerPoint);
    }
    final kind = isTextBox
        ? null
        : switch (geometry) {
            'ellipse' => 'ellipse',
            'line' || 'straightConnector1' => 'line',
            _ => 'rectangle',
          };
    final defaults = switch (kind) {
      null => const (180.0, 72.0, '#ffffff', '#1f4e79', 1.0),
      'ellipse' => const (144.0, 96.0, '#e7def7', '#5d3f8c', 1.0),
      'line' => const (180.0, 18.0, 'transparent', '#1f4e79', 2.0),
      _ => const (160.0, 96.0, '#d9eaf7', '#1f4e79', 1.0),
    };
    final attrs = <String, dynamic>{
      'width': width > 0 ? width : defaults.$1,
      'height': height > 0 ? height : defaults.$2,
      'alignment': 'inline-start',
      'fill': fill ?? defaults.$3,
      'outline': outline ?? defaults.$4,
      'outlineWidth': outlineWidth ?? defaults.$5,
      if (kind != null) 'shapeKind': kind,
    };
    final items = <InlineItem>[];
    if (textBox != null) {
      final inner = _Story(story.part, story.rels);
      final nodes = <_Node>[];
      _blocks(textBox, inner, nodes.add, null, false);
      _flushPending(inner, nodes.add);
      for (final node in nodes) {
        if (node.items == null) continue;
        if (items.isNotEmpty) {
          items.add(const EmbedItem(embedType: hardBreakEmbedType));
        }
        items.addAll(node.items!);
      }
    }
    return _Node.leaf(_id(), isTextBox ? 'text-box' : 'shape', attrs, items);
  }

  void _pict(XmlElement pict, _RunScope scope, Map<String, dynamic> attrs) {
    for (final node in pict.elements) {
      if (node.ns != nsV) continue;
      if (node.local == 'rect' && node.attr('hr', nsO) == 't') {
        scope.para.horizontalRule = true;
        continue;
      }
      final imageData = node.child(nsV, 'imagedata');
      if (imageData != null) {
        final src = _imageSource(imageData.attr('id', nsR), null, scope.story);
        if (src == null) continue;
        images++;
        final style = node.attr('style') ?? '';
        double dim(String key) {
          final m = RegExp('$key:\\s*([0-9.]+)(pt|px|in)?').firstMatch(style);
          if (m == null) return 0;
          final v = double.tryParse(m.group(1)!) ?? 0;
          return roundPt(switch (m.group(2)) {
            'px' => v * 0.75,
            'in' => v * 72,
            _ => v,
          });
        }

        final width = dim('width');
        final height = dim('height');
        final alt = node.attr('alt') ?? '';
        scope.para.drawings.add(_Drawing(
          anchored: false,
          block: _Node.atomic(_id(), 'image', {
            'src': src,
            if (width > 0) 'width': width,
            if (height > 0) 'height': height,
            if (alt.isNotEmpty) 'alt': alt,
          }),
          inlineImage: {
            'src': src,
            'width': width,
            'height': height,
            'alt': alt
          },
        ));
        _emit(
          scope,
          EmbedItem(
            embedType: _drawingPlaceholder,
            attrs: attrs,
            properties: {'index': scope.para.drawings.length - 1},
          ),
        );
        continue;
      }
      features.add('vml-shapes');
    }
  }
}

/// Per-paragraph run resolution context.
class _RunScope {
  final _Story story;
  final _Para para;
  final Map<String, Object?> runBase;
  final Set<String> styledNotes;
  final int? headingLevel;

  _RunScope({
    required this.story,
    required this.para,
    required this.runBase,
    required this.styledNotes,
    required this.headingLevel,
  });
}
