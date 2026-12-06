/// Geometry-free accessibility projection of the document model.
library;

import '../numbering/compute_counters.dart';
import '../numbering/list_collector.dart';
import '../numbering/types.dart';
import '../render/resolve_cross_reference.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_traversal.dart';
import '../state/bookmarks.dart';
import '../state/comments.dart';
import '../state/inline_content.dart';
import '../state/list_defs.dart';
import '../state/ops/insert_cross_reference.dart' hide brokenCrossReferenceText;
import '../state/ops/insert_footnote.dart';
import '../state/page_field.dart';
import '../state/state.dart';
import '../state/suggestions.dart';

/// Bookmark ranges per [State] snapshot, collected lazily (once) the first
/// time a cross-reference is projected, instead of once per field.
final Expando<Map<String, BookmarkRange>> _bookmarkCache = Expando();

Map<String, BookmarkRange> _bookmarksOf(State state) =>
    _bookmarkCache[state] ??= collectBookmarks(state);

enum AccessibilityRole {
  document,
  paragraph,
  heading,
  list,
  listitem,
  table,
  row,
  cell,
  columnheader,
  image,
  separator,
  navigation,
  banner,
  contentinfo,
  footnote,
}

class AccessibilityTextRun {
  final String text;
  final int sourceOffsetStart;
  final int sourceOffsetEnd;
  final List<String>? emphasis;
  final String? link;
  final BlockId? noteref;
  final String? imageAlt;
  final String? fieldKind;
  final String? fieldKey;
  final String? suggestion;
  final String? suggestionId;
  final String? commentId;
  final bool inComment;

  const AccessibilityTextRun({
    required this.text,
    required this.sourceOffsetStart,
    required this.sourceOffsetEnd,
    this.emphasis,
    this.link,
    this.noteref,
    this.imageAlt,
    this.fieldKind,
    this.fieldKey,
    this.suggestion,
    this.suggestionId,
    this.commentId,
    this.inComment = false,
  });
}

class AccessibilityNode {
  final AccessibilityRole role;
  final BlockId? sourceBlockId;
  final String? name;
  final int? level;
  final bool? listOrdered;
  final int? listOrdinal;
  final List<AccessibilityTextRun>? text;
  final List<AccessibilityNode> children;

  const AccessibilityNode({
    required this.role,
    required this.sourceBlockId,
    required this.children,
    this.name,
    this.level,
    this.listOrdered,
    this.listOrdinal,
    this.text,
  });
}

typedef _BlockResolver = Block? Function(State state, BlockId id);

Block? _mainResolve(State state, BlockId id) => getBlock(state, id);
Block? _anyResolve(State state, BlockId id) => resolveBlock(state, id)?.block;

AccessibilityNode buildAccessibilityTree(State state,
    {SuggestionView suggestionView = SuggestionView.suggesting}) {
  final root = getBlock(state, state.rootId);
  if (root == null) {
    throw StateError('Accessibility root ${state.rootId} does not exist');
  }
  final listDefs = getListDefsForState(state);
  final counters = computeCounters(collectListEvents(state), listDefs);
  final main =
      _build(state, root, _mainResolve, counters, listDefs, suggestionView);

  final bodyNodes = <AccessibilityNode>[];
  for (final id in getEmbedContentIds(state)) {
    final body = _anyResolve(state, id);
    if (body != null && body.type != 'section') {
      bodyNodes.add(
          _build(state, body, _anyResolve, counters, listDefs, suggestionView));
    }
  }
  for (final id in getTemplateContentIds(state)) {
    final body = _anyResolve(state, id);
    if (body != null && body.type != 'section') {
      bodyNodes.add(
          _build(state, body, _anyResolve, counters, listDefs, suggestionView));
    }
  }
  if (bodyNodes.isEmpty) return main;
  return AccessibilityNode(
    role: main.role,
    sourceBlockId: main.sourceBlockId,
    name: main.name,
    level: main.level,
    listOrdered: main.listOrdered,
    listOrdinal: main.listOrdinal,
    text: main.text,
    children: [...main.children, ...bodyNodes],
  );
}

AccessibilityNode _build(
  State state,
  Block block,
  _BlockResolver resolve,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  switch (block.type) {
    case 'document':
      return AccessibilityNode(
        role: AccessibilityRole.document,
        sourceBlockId: block.id,
        children: _children(
            state, block, resolve, counters, listDefs, suggestionView),
      );
    case 'section':
      throw StateError(
          'buildAccessibilityTree: section "${block.id}" must be flattened by its parent');
    case 'paragraph':
      return AccessibilityNode(
        role: AccessibilityRole.paragraph,
        sourceBlockId: block.id,
        text: _runs(state, block, counters, suggestionView),
        children: const [],
      );
    case 'heading':
      final raw = block.attrs['level'];
      final level = raw is int && raw >= 1 && raw <= 6 ? raw : 1;
      return AccessibilityNode(
        role: AccessibilityRole.heading,
        sourceBlockId: block.id,
        level: level,
        text: _runs(state, block, counters, suggestionView),
        children: const [],
      );
    case 'list-item':
      return _buildBareListItem(state, block, counters, suggestionView);
    case 'table':
      return _buildTable(
          state, block, resolve, counters, listDefs, suggestionView);
    case 'table-row':
      return _buildTableRow(
          state, block, false, resolve, counters, listDefs, suggestionView);
    case 'table-cell':
      return _buildTableCell(
          state, block, false, resolve, counters, listDefs, suggestionView);
    case 'image':
      return AccessibilityNode(
        role: AccessibilityRole.image,
        sourceBlockId: block.id,
        name: block.attrs['alt'] is String ? block.attrs['alt'] as String : '',
        children: const [],
      );
    case 'horizontal-line':
      return AccessibilityNode(
        role: AccessibilityRole.separator,
        sourceBlockId: block.id,
        children: const [],
      );
    case 'table-of-contents':
      return AccessibilityNode(
        role: AccessibilityRole.navigation,
        sourceBlockId: block.id,
        name: 'Table of contents',
        children: const [],
      );
    case 'footnote-body':
      return AccessibilityNode(
        role: AccessibilityRole.footnote,
        sourceBlockId: block.id,
        children: _children(
            state, block, resolve, counters, listDefs, suggestionView),
      );
    case 'template-body':
      return AccessibilityNode(
        role: _templateRole(state, block.id),
        sourceBlockId: block.id,
        children: _children(
            state, block, resolve, counters, listDefs, suggestionView),
      );
    case 'text-box':
      final label = block.attrs['alt'] is String
          ? block.attrs['alt'] as String
          : block.attrs['label'] is String
              ? block.attrs['label'] as String
              : null;
      return AccessibilityNode(
        role: AccessibilityRole.paragraph,
        sourceBlockId: block.id,
        name: label,
        text: _runs(state, block, counters, suggestionView),
        children: _children(
            state, block, resolve, counters, listDefs, suggestionView),
      );
    case 'shape':
      final name = block.attrs['alt'] is String
          ? block.attrs['alt'] as String
          : block.attrs['label'] is String
              ? block.attrs['label'] as String
              : block.attrs['shapeKind'] is String
                  ? block.attrs['shapeKind'] as String
                  : 'shape';
      final runs = _runs(state, block, counters, suggestionView);
      return AccessibilityNode(
        role: AccessibilityRole.image,
        sourceBlockId: block.id,
        name: name,
        text: runs.isEmpty ? null : runs,
        children: const [],
      );
    default:
      throw StateError(
          'buildAccessibilityTree: no accessibility role mapped for block type "${block.type}"');
  }
}

int _headerRowCountOf(Map<String, dynamic> attrs) {
  final raw = attrs['headerRowCount'];
  return raw is int && raw >= 0 ? raw : 0;
}

AccessibilityNode _buildTable(
  State state,
  Block tableBlock,
  _BlockResolver resolve,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  final headerRowCount = _headerRowCountOf(tableBlock.attrs);
  final rows = <AccessibilityNode>[];
  var rowId = tableBlock.firstChildId;
  var rowIndex = 0;
  while (rowId != null) {
    final row = resolve(state, rowId);
    if (row == null) {
      throw StateError(
          'buildAccessibilityTree: row "${rowId.value}" of table "${tableBlock.id.value}" not found');
    }
    rows.add(_buildTableRow(state, row, rowIndex < headerRowCount, resolve,
        counters, listDefs, suggestionView));
    rowId = row.nextSiblingId;
    rowIndex++;
  }
  return AccessibilityNode(
    role: AccessibilityRole.table,
    sourceBlockId: tableBlock.id,
    children: rows,
  );
}

AccessibilityNode _buildTableRow(
  State state,
  Block rowBlock,
  bool isHeaderRow,
  _BlockResolver resolve,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  final cells = <AccessibilityNode>[];
  var cellId = rowBlock.firstChildId;
  while (cellId != null) {
    final cell = resolve(state, cellId);
    if (cell == null) {
      throw StateError(
          'buildAccessibilityTree: cell "${cellId.value}" of row "${rowBlock.id.value}" not found');
    }
    cells.add(_buildTableCell(
        state, cell, isHeaderRow, resolve, counters, listDefs, suggestionView));
    cellId = cell.nextSiblingId;
  }
  return AccessibilityNode(
    role: AccessibilityRole.row,
    sourceBlockId: rowBlock.id,
    children: cells,
  );
}

AccessibilityNode _buildTableCell(
  State state,
  Block cellBlock,
  bool isHeaderRow,
  _BlockResolver resolve,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  final header = isHeaderRow ||
      cellBlock.attrs['header'] == true ||
      cellBlock.attrs['isHeader'] == true;
  return AccessibilityNode(
    role: header ? AccessibilityRole.columnheader : AccessibilityRole.cell,
    sourceBlockId: cellBlock.id,
    text: cellBlock.inlineContent != null
        ? _runs(state, cellBlock, counters, suggestionView)
        : null,
    children: _children(
        state, cellBlock, resolve, counters, listDefs, suggestionView),
  );
}

AccessibilityRole _templateRole(State state, BlockId bodyId) {
  for (final block in iterateBlocksInDocumentOrder(state)) {
    if (block.attrs['headerBlockId'] == bodyId.value) {
      return AccessibilityRole.banner;
    }
    if (block.attrs['footerBlockId'] == bodyId.value) {
      return AccessibilityRole.contentinfo;
    }
  }
  return AccessibilityRole.banner;
}

int _listLevelOf(Map<String, dynamic> attrs) {
  final raw = attrs['listLevel'];
  return raw is int && raw >= 0 ? raw : 0;
}

String? _listIdOf(Map<String, dynamic> attrs) {
  final raw = attrs['listId'];
  return raw is String ? raw : null;
}

AccessibilityNode _buildBareListItem(
  State state,
  Block block,
  Map<BlockId, CounterValue> counters,
  SuggestionView suggestionView, {
  int? listOrdinal,
}) {
  return AccessibilityNode(
    role: AccessibilityRole.listitem,
    sourceBlockId: block.id,
    level: _listLevelOf(block.attrs),
    listOrdinal: listOrdinal,
    text: _runs(state, block, counters, suggestionView),
    children: const [],
  );
}

class _ListStackFrame {
  final int level;
  final List<AccessibilityNode> items;
  _ListStackFrame(this.level, this.items);
}

List<AccessibilityNode> _groupListItems(
  State state,
  List<Block> items,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  if (items.isEmpty) return const [];

  bool isOrdered(String? listId, Block firstBlock) {
    if (listId != null) {
      final def = listDefs[listId];
      if (def != null) return classifyListDef(def) == 'ordered';
    }
    final listType = firstBlock.attrs['listType'];
    return listType == 'ordered' || listType == 'numbered';
  }

  AccessibilityNode buildOneList(List<Block> sameIdItems, String? listId) {
    final ordered = isOrdered(listId, sameIdItems.first);
    final stack = <_ListStackFrame>[_ListStackFrame(0, <AccessibilityNode>[])];

    void popTo(int targetLevel) {
      while (stack.length > 1) {
        final top = stack.last;
        if (top.level <= targetLevel) break;
        final nestedList = AccessibilityNode(
          role: AccessibilityRole.list,
          sourceBlockId: null,
          listOrdered: ordered,
          children: top.items,
        );
        stack.removeLast();
        final parent = stack.last;
        if (parent.items.isNotEmpty) {
          final lastItem = parent.items.last;
          parent.items[parent.items.length - 1] = AccessibilityNode(
            role: lastItem.role,
            sourceBlockId: lastItem.sourceBlockId,
            name: lastItem.name,
            level: lastItem.level,
            listOrdered: lastItem.listOrdered,
            listOrdinal: lastItem.listOrdinal,
            text: lastItem.text,
            children: [...lastItem.children, nestedList],
          );
        } else {
          parent.items.add(nestedList);
        }
      }
    }

    for (final block in sameIdItems) {
      final itemLevel = _listLevelOf(block.attrs);
      final ordinal = ordered ? counters[block.id]?.value : null;
      final bareItem = _buildBareListItem(
        state,
        block,
        counters,
        suggestionView,
        listOrdinal: ordinal,
      );

      final currentLevel = stack.last.level;
      if (itemLevel > currentLevel) {
        stack.add(_ListStackFrame(itemLevel, [bareItem]));
      } else if (itemLevel < currentLevel) {
        popTo(itemLevel);
        stack.last.items.add(bareItem);
      } else {
        stack.last.items.add(bareItem);
      }
    }

    popTo(0);

    return AccessibilityNode(
      role: AccessibilityRole.list,
      sourceBlockId: null,
      listOrdered: ordered,
      children: stack.first.items,
    );
  }

  final result = <AccessibilityNode>[];
  var runStart = 0;
  for (var i = 1; i <= items.length; i++) {
    final atEnd = i == items.length;
    final listIdChanged =
        !atEnd && _listIdOf(items[i].attrs) != _listIdOf(items[i - 1].attrs);
    if (atEnd || listIdChanged) {
      final subRun = items.sublist(runStart, i);
      final runListId = _listIdOf(subRun.first.attrs);
      result.add(buildOneList(subRun, runListId));
      runStart = i;
    }
  }
  return result;
}

List<AccessibilityNode> _children(
  State state,
  Block block,
  _BlockResolver resolve,
  Map<BlockId, CounterValue> counters,
  Map<String, ListDef> listDefs,
  SuggestionView suggestionView,
) {
  final result = <AccessibilityNode>[];
  var id = block.firstChildId;
  while (id != null) {
    final child = resolve(state, id);
    if (child == null) {
      throw StateError(
          'buildAccessibilityTree: child "${id.value}" of "${block.id.value}" not found');
    }
    if (child.type == 'section') {
      // Sections are display:contents/accessibility-transparent. Build their
      // children independently so list grouping does not merge across a section
      // boundary, then splice the resulting nodes into the parent output.
      result.addAll(
          _children(state, child, resolve, counters, listDefs, suggestionView));
      id = child.nextSiblingId;
      continue;
    }
    if (child.type == 'list-item') {
      final run = <Block>[];
      var cursor = child;
      while (true) {
        run.add(cursor);
        final nextId = cursor.nextSiblingId;
        if (nextId == null) break;
        final nextBlock = resolve(state, nextId);
        if (nextBlock == null) {
          throw StateError(
              'buildAccessibilityTree: child "${nextId.value}" of "${block.id.value}" not found');
        }
        if (nextBlock.type != 'list-item') break;
        cursor = nextBlock;
      }
      result.addAll(
          _groupListItems(state, run, counters, listDefs, suggestionView));
      id = cursor.nextSiblingId;
      continue;
    }
    result
        .add(_build(state, child, resolve, counters, listDefs, suggestionView));
    id = child.nextSiblingId;
  }
  return result;
}

class _OpenRun {
  String text;
  final int start;
  int end;
  final List<String>? emphasis;
  final String? link;
  final String? suggestion;
  final String? suggestionId;
  final String? commentId;
  final bool inComment;

  _OpenRun({
    required this.text,
    required this.start,
    required this.end,
    this.emphasis,
    this.link,
    this.suggestion,
    this.suggestionId,
    this.commentId,
    this.inComment = false,
  });
}

bool _emphasisEqual(List<String>? a, List<String>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _flush(List<AccessibilityTextRun> out, _OpenRun run) {
  out.add(AccessibilityTextRun(
    text: run.text,
    sourceOffsetStart: run.start,
    sourceOffsetEnd: run.end,
    emphasis: run.emphasis,
    link: run.link,
    suggestion: run.suggestion,
    suggestionId: run.suggestionId,
    commentId: run.commentId,
    inComment: run.inComment,
  ));
}

List<AccessibilityTextRun> _runs(State state, Block block,
    Map<BlockId, CounterValue> counters, SuggestionView suggestionView) {
  final content = block.inlineContent;
  if (content == null) return const [];
  final runs = <AccessibilityTextRun>[];
  _OpenRun? open;
  var offset = 0;
  var commentDepth = 0;
  String? activeCommentId;
  final commentStack = <String?>[];

  void flushOpen() {
    if (open != null) {
      _flush(runs, open!);
      open = null;
    }
  }

  for (var index = 0; index < content.items.length; index++) {
    final item = content.items[index];
    final length = item is TextItem ? item.text.length : 1;
    if (!itemVisibleInView(item, suggestionView)) {
      offset += length;
      continue;
    }
    if (item is EmbedItem && item.embedType == commentStartEmbedType) {
      commentStack.add(activeCommentId);
      commentDepth++;
      final raw = item.properties['commentId'];
      if (raw is String) activeCommentId = raw;
      offset++;
      continue;
    }
    if (item is EmbedItem && item.embedType == commentEndEmbedType) {
      commentDepth = commentDepth > 0 ? commentDepth - 1 : 0;
      activeCommentId =
          commentStack.isNotEmpty ? commentStack.removeLast() : null;
      offset++;
      continue;
    }
    if (item is TextItem) {
      final emphasis = <String>[];
      for (final key in const [
        'bold',
        'italic',
        'underline',
        'strikethrough',
      ]) {
        if (item.attrs[key] == true) emphasis.add(key);
      }
      final emphasisList = emphasis.isEmpty ? null : emphasis;
      final link =
          item.attrs['link'] is String ? item.attrs['link'] as String : null;
      final suggestion = item.attrs['insertionSuggestionId'] is String
          ? 'insertion'
          : item.attrs['deletionSuggestionId'] is String
              ? 'deletion'
              : null;
      final suggestionId = item.attrs['insertionSuggestionId'] is String
          ? item.attrs['insertionSuggestionId'] as String
          : item.attrs['deletionSuggestionId'] is String
              ? item.attrs['deletionSuggestionId'] as String
              : null;
      final inComment = commentDepth > 0;

      final current = open;
      if (current != null &&
          current.link == link &&
          _emphasisEqual(current.emphasis, emphasisList) &&
          current.suggestion == suggestion &&
          current.suggestionId == suggestionId &&
          current.commentId == activeCommentId &&
          current.inComment == inComment) {
        current.text += item.text;
        current.end = offset + length;
      } else {
        flushOpen();
        open = _OpenRun(
          text: item.text,
          start: offset,
          end: offset + length,
          emphasis: emphasisList,
          link: link,
          suggestion: suggestion,
          suggestionId: suggestionId,
          commentId: activeCommentId,
          inComment: inComment,
        );
      }
    } else if (item is EmbedItem && item.embedType == footnoteAnchorEmbedType) {
      flushOpen();
      final raw = item.properties['contentBlockId'];
      runs.add(AccessibilityTextRun(
        text: '',
        sourceOffsetStart: offset,
        sourceOffsetEnd: offset + 1,
        noteref: raw is String ? BlockId(raw) : null,
        commentId: activeCommentId,
        inComment: commentDepth > 0,
      ));
    } else if (item is EmbedItem && item.embedType == inlineImageEmbedType) {
      flushOpen();
      final alt = item.properties['alt'];
      runs.add(AccessibilityTextRun(
        text: '',
        sourceOffsetStart: offset,
        sourceOffsetEnd: offset + 1,
        imageAlt: alt is String ? alt : '',
        commentId: activeCommentId,
        inComment: commentDepth > 0,
      ));
    } else if (item is EmbedItem && item.embedType == pageFieldEmbedType) {
      flushOpen();
      final kind = item.properties['fieldKind'];
      runs.add(AccessibilityTextRun(
        text: '',
        sourceOffsetStart: offset,
        sourceOffsetEnd: offset + 1,
        fieldKind: kind is String ? kind : null,
        fieldKey: '${block.id.value}/inline/$index',
        commentId: activeCommentId,
        inComment: commentDepth > 0,
      ));
    } else if (item is EmbedItem && item.embedType == crossReferenceEmbedType) {
      flushOpen();
      final mode = item.properties['refMode'];
      final target = item.properties['targetId'];
      final bookmarkId = item.properties['bookmarkId'];
      // Same resolution as the render atom (`render.dart`
      // `crossReferenceAtom`): the field targets a bookmark, falling back to
      // the legacy `targetId`; page mode stays a geometry-free placeholder.
      final String resolved;
      if (mode is! String || mode == 'page') {
        resolved = '';
      } else if (target is! String && bookmarkId is! String) {
        resolved = brokenCrossReferenceText;
      } else {
        resolved = resolveCrossReference(
          state,
          counters,
          CrossReferenceProps(
            // Legacy `targetId` only for a field with no bookmark.
            targetId: target is String && bookmarkId is! String
                ? BlockId(target)
                : null,
            bookmarkId: bookmarkId is String ? bookmarkId : null,
            refMode: mode,
          ),
          view: suggestionView,
          bookmarks: _bookmarksOf(state),
        );
      }
      runs.add(AccessibilityTextRun(
        text: resolved,
        sourceOffsetStart: offset,
        sourceOffsetEnd: offset + 1,
        fieldKind: mode is String ? 'cross-ref-$mode' : 'cross-ref',
        fieldKey: '${block.id.value}/inline/$index',
        commentId: activeCommentId,
        inComment: commentDepth > 0,
      ));
    }
    offset += length;
  }
  flushOpen();
  return runs;
}
