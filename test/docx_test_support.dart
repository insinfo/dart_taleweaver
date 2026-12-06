/// Helpers shared by the DOCX tests: a tiny document-building DSL, a
/// canonical (id-independent) model dump for equivalence assertions and a
/// minimal OOXML package builder for import fixtures.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/serialize/docx/docx_zip.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

/// A 1×1 transparent PNG.
const String pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
const String pngDataUrl = 'data:image/png;base64,$pngBase64';

/// Test node of the building DSL.
class N {
  final String type;
  final Map<String, dynamic> attrs;
  final List<InlineItem>? items;
  final List<N>? children;
  final BreakSuggestion? brk;
  final Map<String, dynamic>? mark;
  final String? id;

  const N(this.type,
      {this.attrs = const {},
      this.items,
      this.children,
      this.brk,
      this.mark,
      this.id});
}

N p(List<InlineItem> items,
        {String type = 'paragraph',
        Map<String, dynamic> attrs = const {},
        BreakSuggestion? brk,
        Map<String, dynamic>? mark,
        String? id}) =>
    N(type, attrs: attrs, items: items, brk: brk, mark: mark, id: id);

N t(String text, [Map<String, dynamic> attrs = const {}]) =>
    p([TextItem(text: text, attrs: attrs)]);

N box(String type, List<N> children,
        {Map<String, dynamic> attrs = const {}, String? id}) =>
    N(type, attrs: attrs, children: children, id: id);

N atom(String type, Map<String, dynamic> attrs) => N(type, attrs: attrs);

TextItem tx(String text, [Map<String, dynamic> attrs = const {}]) =>
    TextItem(text: text, attrs: attrs);

EmbedItem em(String type,
        [Map<String, dynamic> props = const {},
        Map<String, dynamic> attrs = const {}]) =>
    EmbedItem(embedType: type, properties: props, attrs: attrs);

/// Builds a [State] from DSL trees.
State build(
  N root, {
  List<N> embeds = const [],
  List<N> templates = const [],
  Map<String, ListDef> listDefs = const {},
  List<CommentRecord> comments = const [],
  List<SuggestionRecord> suggestions = const [],
}) {
  final allocator = createTestAllocator('src');
  List<Block> flatten(N node, BlockId? parent, List<Block> out) {
    final id = node.id == null ? allocator.allocate() : BlockId(node.id!);
    final index = out.length;
    out.add(Block(
      id: id,
      type: node.type,
      attrs: node.attrs,
      parentId: parent,
      inlineContent: node.items == null ? null : InlineContent(node.items!),
      breakSuggestion: node.brk,
      markAttrs: node.mark,
    ));
    final ids = <BlockId>[];
    final indexes = <int>[];
    for (final child in node.children ?? const <N>[]) {
      indexes.add(out.length);
      flatten(child, id, out);
      ids.add(out[indexes.last].id);
    }
    for (var k = 0; k < ids.length; k++) {
      out[indexes[k]] = out[indexes[k]].copyWith(
        prevSiblingId: () => k > 0 ? ids[k - 1] : null,
        nextSiblingId: () => k < ids.length - 1 ? ids[k + 1] : null,
      );
    }
    if (ids.isNotEmpty) {
      out[index] = out[index]
          .copyWith(firstChildId: () => ids.first, lastChildId: () => ids.last);
    }
    return out;
  }

  final main = flatten(root, null, []);
  final embedBlocks = <Block>[];
  for (final e in embeds) {
    flatten(e, null, embedBlocks);
  }
  final templateBlocks = <Block>[];
  for (final e in templates) {
    flatten(e, null, templateBlocks);
  }
  return buildStateFromBlocks(BuildStateFromBlocksArgs(
    rootId: main.first.id,
    blocks: main,
    embedContents: embedBlocks,
    templateContents: templateBlocks,
    listDefs: listDefs,
    comments: comments,
    suggestions: suggestions,
  ));
}

/// Canonical, id-independent dump of a document for equivalence checks.
Map<String, Object?> canonical(State state) {
  final blockIds = <String, String>{};
  final bookmarks = <String, String>{};
  final comments = <String, String>{};
  final suggestions = <String, String>{};
  final lists = <String, String>{};

  String canon(Map<String, String> map, String prefix, String id) =>
      map.putIfAbsent(id, () => '$prefix#${map.length}');

  Block? read(String id) => resolveBlock(state, BlockId(id))?.block;

  // Pass 1: block ids in dump order (templates/footnotes inline).
  void assign(String id) {
    final block = read(id);
    if (block == null) return;
    canon(blockIds, 'block', id);
    for (final key in _templateKeys) {
      final ref = block.attrs[key];
      if (ref is String && ref.isNotEmpty) assign(ref);
    }
    for (final item in block.inlineContent?.items ?? const <InlineItem>[]) {
      if (item is EmbedItem && item.properties['contentBlockId'] is String) {
        assign(item.properties['contentBlockId'] as String);
      }
    }
    var child = block.firstChildId;
    while (child != null) {
      assign(child.value);
      child = read(child.value)?.nextSiblingId;
    }
  }

  assign(state.rootId.value);

  Object? value(Object? v) {
    if (v is double) return (v * 1000).roundToDouble() / 1000;
    if (v is List) return [for (final e in v) value(e)];
    if (v is Map) {
      final keys = [...v.keys]..sort((a, b) => '$a'.compareTo('$b'));
      return {for (final k in keys) k: value(v[k])};
    }
    return v;
  }

  late Map<String, Object?> Function(String id) node;

  Map<String, Object?> attrs(Map<String, dynamic> raw) {
    final out = <String, Object?>{};
    for (final e in raw.entries) {
      final key = e.key;
      final v = e.value;
      if (_templateKeys.contains(key) && v is String && v.isNotEmpty) {
        out[key] = node(v);
      } else if (key == 'listId' && v is String) {
        out[key] = canon(lists, 'list', v);
      } else if ((key == insertionSuggestionAttr ||
              key == deletionSuggestionAttr) &&
          v is String) {
        out[key] = canon(suggestions, 'sug', v);
      } else if (isFormattingSuggestionKey(key)) {
        final id = key.substring(formattingSuggestionKeyPrefix.length);
        out['formatting:${canon(suggestions, 'sug', id)}'] = v;
      } else {
        out[key] = value(v);
      }
    }
    return _sorted(out);
  }

  Map<String, Object?> props(Map<String, dynamic> raw) {
    final out = <String, Object?>{};
    for (final e in raw.entries) {
      final v = e.value;
      switch (e.key) {
        case 'contentBlockId':
          out['content'] = v is String ? node(v) : v;
        case 'targetId':
          out['target'] = v is String ? blockIds[v] : v;
        case 'bookmarkId':
          out['bookmark'] = v is String ? canon(bookmarks, 'bm', v) : v;
        case 'commentId':
          out['comment'] = v is String ? canon(comments, 'c', v) : v;
        default:
          out[e.key] = value(v);
      }
    }
    return _sorted(out);
  }

  node = (String id) {
    final block = read(id)!;
    final out = <String, Object?>{
      'type': block.type,
      if (block.attrs.isNotEmpty) 'attrs': attrs(block.attrs),
    };
    final items = block.inlineContent?.items;
    if (items != null) {
      out['items'] = [
        for (final item in mergeAdjacentTextItems(items))
          if (item is TextItem)
            {
              'text': item.text,
              if (item.attrs.isNotEmpty) 'attrs': attrs(item.attrs),
            }
          else if (item is EmbedItem)
            {
              'embed': item.embedType,
              if (item.attrs.isNotEmpty) 'attrs': attrs(item.attrs),
              if (item.properties.isNotEmpty) 'props': props(item.properties),
            },
      ];
    }
    final brk = block.breakSuggestion;
    if (brk != null && !brk.isEmpty) {
      out['brk'] = {
        if (brk.insertionId != null)
          'ins': canon(suggestions, 'sug', brk.insertionId!.value),
        if (brk.deletionId != null)
          'del': canon(suggestions, 'sug', brk.deletionId!.value),
      };
    }
    if (block.markAttrs != null && block.markAttrs!.isNotEmpty) {
      out['mark'] = attrs(block.markAttrs!);
    }
    final children = <Object?>[];
    var child = block.firstChildId;
    while (child != null) {
      children.add(node(child.value));
      child = read(child.value)?.nextSiblingId;
    }
    if (children.isNotEmpty) out['children'] = children;
    return out;
  };

  final tree = node(state.rootId.value);
  final defs = getListDefsForState(state);
  int seconds(int ms) => ms ~/ 1000;
  final records = {
    for (final r in getComments(state))
      if (comments.containsKey(r.id.value))
        comments[r.id.value]!: {
          'author': r.author,
          'body': r.body,
          'createdAt': seconds(r.createdAt),
          'resolved': r.resolved,
          'replies': [
            for (final reply in r.replies)
              {
                'author': reply.author,
                'body': reply.body,
                'createdAt': seconds(reply.createdAt),
              },
          ],
        },
  };
  final suggestionRecords = {
    for (final r in getSuggestions(state))
      if (suggestions.containsKey(r.id.value))
        suggestions[r.id.value]!: {
          'kind': r.kind,
          'author': r.author,
          'createdAt': seconds(r.createdAt),
          if (r.proposedAttrs != null) 'proposed': value(r.proposedAttrs),
        },
  };
  return {
    'tree': tree,
    'lists': {
      for (final e in lists.entries)
        e.value: [
          for (final l in defs[e.key]?.levels ?? const <ListLevelConfig>[])
            {'style': l.style, 'start': l.start, 'restart': l.restart},
        ],
    },
    'comments': records,
    'suggestions': suggestionRecords,
  };
}

Map<String, Object?> _sorted(Map<String, Object?> map) {
  final keys = [...map.keys]..sort();
  return {for (final k in keys) k: map[k]};
}

const String wNs =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
    'xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" '
    'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
    'xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" '
    'xmlns:w15="http://schemas.microsoft.com/office/word/2012/wordml" '
    'xmlns:v="urn:schemas-microsoft-com:vml" '
    'xmlns:o="urn:schemas-microsoft-com:office:office" '
    'xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"';

const String _rel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/';

/// Builds a minimal OOXML package. [body] is the inside of `w:body`;
/// [parts] are extra `word/...` parts keyed by file name, with relationship
/// types in [rels] (file name → type suffix or full URI).
Uint8List fixture(
  String body, {
  Map<String, String> parts = const {},
  Map<String, String> rels = const {},
  Map<String, String> extraRels = const {},
  Map<String, Uint8List> media = const {},
  Map<String, String> partRels = const {},
}) {
  final relXml = StringBuffer();
  var n = 1;
  for (final e in rels.entries) {
    final type = e.value.startsWith('http') ? e.value : '$_rel${e.value}';
    relXml.write('<Relationship Id="rId${n++}" Type="$type" '
        'Target="${e.key}"/>');
  }
  for (final e in extraRels.entries) {
    relXml.write(e.value.replaceAll('{id}', e.key));
  }
  final files = <ZipEntry>[
    ZipEntry(
      '[Content_Types].xml',
      utf8.encode('<?xml version="1.0"?><Types xmlns="http://schemas.'
          'openxmlformats.org/package/2006/content-types"><Default '
          'Extension="rels" ContentType="application/vnd.openxmlformats-'
          'package.relationships+xml"/><Default Extension="xml" '
          'ContentType="application/xml"/><Default Extension="png" '
          'ContentType="image/png"/><Default Extension="emf" '
          'ContentType="image/x-emf"/></Types>'),
    ),
    ZipEntry(
      '_rels/.rels',
      utf8.encode('<?xml version="1.0"?><Relationships xmlns="http://schemas.'
          'openxmlformats.org/package/2006/relationships"><Relationship '
          'Id="rId1" Type="${_rel}officeDocument" Target="word/document.xml"/>'
          '</Relationships>'),
    ),
    ZipEntry(
      'word/document.xml',
      utf8.encode('<?xml version="1.0" encoding="UTF-8"?>'
          '<w:document $wNs><w:body>$body</w:body></w:document>'),
    ),
    ZipEntry(
      'word/_rels/document.xml.rels',
      utf8.encode('<?xml version="1.0"?><Relationships xmlns="http://schemas.'
          'openxmlformats.org/package/2006/relationships">$relXml'
          '</Relationships>'),
    ),
    for (final e in parts.entries)
      ZipEntry('word/${e.key}', utf8.encode(e.value)),
    for (final e in partRels.entries)
      ZipEntry('word/_rels/${e.key}.rels', utf8.encode(e.value)),
    for (final e in media.entries)
      ZipEntry('word/${e.key}', e.value, compress: false),
  ];
  return writeZip(files);
}

String part(String root, String inner) =>
    '<?xml version="1.0" encoding="UTF-8"?><w:$root $wNs>$inner</w:$root>';

const List<String> _templateKeys = [
  'headerBlockId',
  'footerBlockId',
  'firstHeaderBlockId',
  'firstFooterBlockId',
  'evenHeaderBlockId',
  'evenFooterBlockId',
];
