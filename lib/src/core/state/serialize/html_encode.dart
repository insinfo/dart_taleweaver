/// `taleweaver-html` ENCODE: a pure `State` → HTML-string serialization (no parser).
///
/// Port of `serialize/html-encode.ts`.
library;

import '../../url_safety.dart';
import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../block_traversal.dart';
import '../bookmarks.dart';
import '../document_order.dart';
import '../extract_text.dart';
import '../inline_content.dart';
import '../list_defs.dart';
import '../../numbering/numbering.dart';
import '../ops/insert_cross_reference.dart';
import '../ops/insert_footnote.dart';
import '../state.dart';

/// HTML-escape text content (& < > ") — upstream `escapeHtml`.
String _escapeHtml(String s) {
  return s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

String? _strAttr(dynamic value) {
  return value is String ? value : null;
}

num? _numAttr(dynamic value) {
  return value is num ? value : null;
}

final _warnDropEmbedTypes = {
  footnoteAnchorEmbedType,
  crossReferenceEmbedType,
};

int _headingLevel(ReadonlyAttrs attrs) {
  final level = _numAttr(attrs['level']);
  if (level != null && level >= 1 && level <= 6) return level.toInt();
  return 1;
}

class _MarkSpec {
  final String attrKey;
  final String Function(String inner, dynamic attrValue) wrap;

  const _MarkSpec({required this.attrKey, required this.wrap});
}

final _markSpecs = <_MarkSpec>[
  // DART: superscript / subscript (the `verticalAlign` character attr).
  _MarkSpec(
    attrKey: 'verticalAlign',
    wrap: (inner, value) => switch (value) {
      'super' => '<sup>$inner</sup>',
      'sub' => '<sub>$inner</sub>',
      _ => inner,
    },
  ),
  _MarkSpec(attrKey: 'strikethrough', wrap: (inner, _) => '<s>$inner</s>'),
  _MarkSpec(attrKey: 'underline', wrap: (inner, _) => '<u>$inner</u>'),
  _MarkSpec(attrKey: 'italic', wrap: (inner, _) => '<em>$inner</em>'),
  _MarkSpec(attrKey: 'bold', wrap: (inner, _) => '<strong>$inner</strong>'),
  _MarkSpec(
    attrKey: 'link',
    wrap: (inner, value) {
      final url = _strAttr(value);
      return url != null && isExportSafeLinkUrl(url)
          ? '<a href="${_escapeHtml(url)}">$inner</a>'
          : inner;
    },
  ),
];

bool _isMarkActive(dynamic value) {
  return value != null && value != false;
}

String _wrapMarks(String escapedText, ReadonlyAttrs attrs) {
  var out = escapedText;
  for (final spec in _markSpecs) {
    final value = attrs[spec.attrKey];
    if (_isMarkActive(value)) {
      out = spec.wrap(out, value);
    }
  }
  return out;
}

void Function(String) _makeDropWarner() {
  final warned = <String>{};
  return (String embedType) {
    if (!_warnDropEmbedTypes.contains(embedType)) return;
    if (!warned.add(embedType)) return;
    // Dev mode only (upstream `isDevMode()`): asserts are enabled.
    assert(() {
      print('[@taleweaver/core] taleweaver-html encode dropped a '
          'content-bearing "$embedType" embed — the HTML format does not '
          'support it, so this content is LOST on export. Use the '
          '"taleweaver-binary" format for lossless, id-preserving '
          'interchange.');
      return true;
    }());
  };
}

String _emitImgTag(String? src, num? width, num? height, String? alt) {
  final safeSrc = src != null && isExportSafeLinkUrl(src) ? src : "";
  var attrsStr = ' src="${_escapeHtml(safeSrc)}"';
  if (width != null) attrsStr += ' width="$width"';
  if (height != null) attrsStr += ' height="$height"';
  if (alt != null) attrsStr += ' alt="${_escapeHtml(alt)}"';
  return '<img$attrsStr>';
}

class _EncodeCtx {
  final void Function(String) warnDrop;
  final String Function(EmbedItem item) encodeCrossReference;

  /// True iff the bookmark-start marker of `id` at unit `offset` of `blockId`
  /// is its id's live (paired) start.
  final bool Function(String id, BlockId blockId, int offset) isLiveStart;

  const _EncodeCtx({
    required this.warnDrop,
    required this.encodeCrossReference,
    required this.isLiveStart,
  });
}

String _encodeInline(Block block, _EncodeCtx ctx) {
  final content = block.inlineContent;
  if (content == null) return '';
  var out = '';
  var offset = 0;
  for (final item in content.items) {
    final at = offset;
    offset += item is TextItem ? item.text.length : 1;
    if (item is TextItem) {
      out += _wrapMarks(_escapeHtml(item.text), item.attrs);
    } else if (item is EmbedItem) {
      if (item.embedType == hardBreakEmbedType) {
        out += '<br>';
      } else if (item.embedType == inlineImageEmbedType) {
        out += _emitImgTag(
          _strAttr(item.properties['src']),
          _numAttr(item.properties['width']),
          _numAttr(item.properties['height']),
          _strAttr(item.properties['alt']),
        );
      } else if (item.embedType == bookmarkStartEmbedType) {
        // Word's HTML output: a bookmark is a point anchor at its (live)
        // start; its end marker emits nothing.
        final bmId = _strAttr(item.properties['bookmarkId']);
        if (bmId != null && ctx.isLiveStart(bmId, block.id, at)) {
          out += '<a id="${_escapeHtml(bmId)}"></a>';
        }
      } else if (item.embedType == bookmarkEndEmbedType) {
        // Nothing: the anchor is a point.
      } else if (item.embedType == crossReferenceEmbedType) {
        out += ctx.encodeCrossReference(item);
      } else {
        ctx.warnDrop(item.embedType);
      }
    }
  }
  return out;
}

String _encodeLeaf(Block block, _EncodeCtx ctx) {
  final inner = _encodeInline(block, ctx);
  switch (block.type) {
    case 'heading':
      final level = _headingLevel(block.attrs);
      return '<h$level>$inner</h$level>';
    case 'paragraph':
      return '<p>$inner</p>';
    case 'horizontal-line':
      return '<hr>';
    case 'image':
      return _emitImgTag(
        _strAttr(block.attrs['src']),
        _numAttr(block.attrs['width']),
        _numAttr(block.attrs['height']),
        _strAttr(block.attrs['alt']),
      );
    default:
      return '';
  }
}

class _RunItem {
  final int level;
  final String inner;
  final int? value;
  const _RunItem({required this.level, required this.inner, this.value});
}

String _encodeListRun(List<_RunItem> items, String tag) {
  final ordered = tag == 'ol';
  var out = '';
  var openLevels = 0;
  var liOpenAtLevel = -1;
  final expectedAtLevel = <int?>[];

  void openList(int? startValue) {
    out += (ordered && startValue != null && startValue != 1)
        ? '<ol start="$startValue">'
        : '<$tag>';
    openLevels++;
  }

  void closeList() {
    out += '</$tag>';
    openLevels--;
  }

  void closeLiIfOpen() {
    if (liOpenAtLevel >= 0) {
      out += '</li>';
      liOpenAtLevel = -1;
    }
  }

  String emitLiTag(_RunItem item, bool ordered, List<int?> expectedAtLevel) {
    if (!ordered || item.value == null) return '<li>';
    final expected = expectedAtLevel.length > item.level
        ? expectedAtLevel[item.level]
        : null;
    final tag = (expected != null && item.value != expected)
        ? '<li value="${item.value}">'
        : '<li>';

    while (expectedAtLevel.length <= item.level) {
      expectedAtLevel.add(null);
    }
    expectedAtLevel[item.level] = item.value! + 1;
    return tag;
  }

  for (final item in items) {
    final target = item.level + 1;
    if (target > openLevels) {
      while (openLevels < target) {
        final isFinal = openLevels == target - 1;
        openList(isFinal ? item.value : null);
      }
    } else if (target < openLevels) {
      closeLiIfOpen();
      while (openLevels > target) {
        closeList();
        out += '</li>';
        liOpenAtLevel = -1;
      }
      expectedAtLevel.length = target;
    } else {
      closeLiIfOpen();
    }

    out += emitLiTag(item, ordered, expectedAtLevel);
    out += item.inner;
    liOpenAtLevel = item.level;
  }

  closeLiIfOpen();
  while (openLevels > 0) {
    closeList();
    if (openLevels > 0) out += '</li>';
  }
  return out;
}

String _encodeTable(
  State state,
  Block table,
  Map<String, ListDef> listDefs,
  Map<BlockId, CounterValue> counters,
  _EncodeCtx ctx,
) {
  var out = '<table>';

  final widths = table.attrs['columnWidths'];
  if (widths is List && widths.isNotEmpty) {
    out += '<colgroup>';
    for (final w in widths) {
      if (w is num) {
        final pct =
            (w * 100).toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
        out += '<col style="width:$pct%">';
      } else {
        out += '<col>';
      }
    }
    out += '</colgroup>';
  }

  var rowId = table.firstChildId;
  while (rowId != null) {
    final row = getBlock(state, rowId);
    if (row == null) break;
    if (row.type == 'table-row') {
      out += '<tr>';
      var cellId = row.firstChildId;
      while (cellId != null) {
        final cellBlock = getBlock(state, cellId);
        if (cellBlock == null) break;
        if (cellBlock.type == 'table-cell') {
          out += _encodeCell(state, cellBlock, listDefs, counters, ctx);
        }
        cellId = cellBlock.nextSiblingId;
      }
      out += '</tr>';
    }
    rowId = row.nextSiblingId;
  }

  return out + '</table>';
}

String _encodeCell(
  State state,
  Block cell,
  Map<String, ListDef> listDefs,
  Map<BlockId, CounterValue> counters,
  _EncodeCtx ctx,
) {
  final rowSpan = _numAttr(cell.attrs['rowSpan']);
  final colSpan = _numAttr(cell.attrs['colSpan']);
  var attrsStr = '';
  if (rowSpan != null && rowSpan > 1) attrsStr += ' rowspan="$rowSpan"';
  if (colSpan != null && colSpan > 1) attrsStr += ' colspan="$colSpan"';
  final inner =
      _encodeBlockSequence(state, cell.firstChildId, listDefs, counters, ctx);
  return '<td$attrsStr>$inner</td>';
}

String _encodeBlockList(
  State state,
  List<Block> blocks,
  Map<String, ListDef> listDefs,
  Map<BlockId, CounterValue> counters,
  _EncodeCtx ctx,
) {
  var out = '';
  var i = 0;
  while (i < blocks.length) {
    final block = blocks[i];
    if (block.type == 'list-item') {
      final listIdRaw = _strAttr(block.attrs['listId']);
      final listId = listIdRaw ?? '';
      final runItems = <_RunItem>[];
      var j = i;
      while (j < blocks.length && blocks[j].type == 'list-item') {
        final itemBlock = blocks[j];
        final itemListId = _strAttr(itemBlock.attrs['listId']) ?? '';
        if (itemListId != listId) break;
        final levelRaw = _numAttr(itemBlock.attrs['listLevel']);
        final level = levelRaw != null && levelRaw >= 0 ? levelRaw.toInt() : 0;
        runItems.add(_RunItem(
          level: level,
          inner: _encodeInline(itemBlock, ctx),
          value: counters[itemBlock.id]?.value,
        ));
        j++;
      }
      final def = listDefs[listId];
      final tag =
          (def != null && classifyListDef(def) == 'unordered') ? 'ul' : 'ol';
      out += _encodeListRun(runItems, tag);
      i = j;
    } else if (block.type == 'table') {
      out += _encodeTable(state, block, listDefs, counters, ctx);
      i++;
    } else {
      out += _encodeLeaf(block, ctx);
      i++;
    }
  }
  return out;
}

String _encodeBlockSequence(
  State state,
  BlockId? firstChildId,
  Map<String, ListDef> listDefs,
  Map<BlockId, CounterValue> counters,
  _EncodeCtx ctx,
) {
  final blocks = <Block>[];
  var childId = firstChildId;
  while (childId != null) {
    final block = getBlock(state, childId);
    if (block == null) break;
    blocks.add(block);
    childId = block.nextSiblingId;
  }
  return _encodeBlockList(state, blocks, listDefs, counters, ctx);
}

/// Encode the document State to an HTML string.
String encodeHtml(State state) {
  final root = getBlock(state, state.rootId);
  if (root == null) return '<body></body>';
  final listDefs = getListDefsForState(state);
  final counters = docHasLists(state)
      ? computeCounters(collectListEvents(state), listDefs)
      : <BlockId, CounterValue>{};

  Map<String, BookmarkRange>? bookmarks;
  Map<String, BookmarkRange> pairs() => bookmarks ??= collectBookmarks(state);

  final ctx = _EncodeCtx(
    warnDrop: _makeDropWarner(),
    isLiveStart: (id, blockId, offset) {
      final start = pairs()[id]?.start;
      return start != null &&
          start.blockId == blockId &&
          start.offset == offset + 1;
    },
    encodeCrossReference: (item) {
      final bmId = _strAttr(item.properties['bookmarkId']);
      final targetId = _strAttr(item.properties['targetId']);
      final refMode = _strAttr(item.properties['refMode']) ?? 'text';

      if (bmId != null && bmId.isNotEmpty) {
        final range = pairs()[bmId];
        final String resolved;
        if (range == null) {
          resolved = brokenCrossReferenceText;
        } else if (refMode == 'number') {
          resolved = counters[range.start.blockId]?.formatted ??
              brokenCrossReferenceText;
        } else if (refMode == 'text') {
          resolved = extractText(
            state,
            createSpan(range.start, range.end),
            captionEmbedSerializer,
          );
        } else {
          resolved = '';
        }
        return '<a href="#${_escapeHtml(bmId)}">${_escapeHtml(resolved)}</a>';
      }

      if (targetId != null && targetId.isNotEmpty) {
        final target = getBlock(state, BlockId(targetId));
        final String resolved;
        if (target == null || target.inlineContent == null) {
          resolved = brokenCrossReferenceText;
        } else if (refMode == 'number') {
          resolved = counters[target.id]?.formatted ?? brokenCrossReferenceText;
        } else if (refMode == 'text') {
          final len = inlineContentLength(target.inlineContent!);
          resolved = extractText(
            state,
            createSpan(
              Position(blockId: target.id, offset: 0),
              Position(blockId: target.id, offset: len),
            ),
            captionEmbedSerializer,
          );
        } else {
          resolved = '';
        }
        return '<a href="#${_escapeHtml(targetId)}">${_escapeHtml(resolved)}</a>';
      }

      return _escapeHtml(brokenCrossReferenceText);
    },
  );

  final topBlocks = <Block>[
    for (final id in topLevelBlockIds(state))
      if (getBlock(state, id) != null) getBlock(state, id)!,
  ];
  final body = _encodeBlockList(state, topBlocks, listDefs, counters, ctx);
  return '<body>$body</body>';
}
