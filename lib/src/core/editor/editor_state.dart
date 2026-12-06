library;

import 'dart:math' as math;

import '../cascade/attr_registry.dart';
import '../cascade/builtin_attrs.dart';
import '../cursor/cursor_ops.dart';
import '../cursor/object_range.dart';
import '../cursor/object_selection.dart';
import '../cursor/selection.dart' show CaretAffinity;
import '../state/block_position.dart';
import '../state/block_id.dart';
import '../state/block.dart';
import '../state/block_schema.dart';
import '../state/attrs.dart';
import '../state/inline_content.dart';
import '../state/history.dart';
import '../state/mark_attrs.dart';
import 'character_format.dart';
import '../state/mark_ranges.dart';
import '../state/ops/delete_range.dart';
import '../state/ops/insert_fragment.dart';
import '../state/ops/insert_line_break.dart';
import '../state/ops/insert_text.dart';
import '../state/ops/insert_blocks_after.dart';
import '../state/ops/apply_attrs.dart';
import '../state/ops/split_block.dart';
import '../state/ops/set_block_type.dart';
import '../state/ops/set_block_attrs.dart';
import '../state/ops/set_list_type.dart';
import '../state/ops/set_list_restart.dart';
import '../state/ops/comment_ops.dart';
import '../state/comments.dart';
import '../state/ops/suggestion_ops/resolve.dart';
import '../state/ops/suggestion_ops/fragment.dart';
import '../state/ops/suggestion_ops/insert.dart';
import '../state/ops/suggestion_ops/mark.dart';
import '../state/ops/suggestion_ops/split.dart';
import '../state/serialize/fragment_clip.dart';
import '../state/serialize/html_decode.dart';
import '../state/serialize/html_node.dart';
import '../state/suggestions.dart';
import '../state/ops/insert_footnote.dart';
import '../state/ops/insert_cross_reference.dart';
import '../state/ops/insert_page_field.dart';
import '../state/ops/insert_tab.dart';
import '../state/ops/create_table.dart';
import '../state/table_context.dart';
import '../state/ops/insert_table_row.dart';
import '../state/ops/insert_table_row_span_aware.dart';
import '../state/ops/insert_table_column.dart';
import '../state/ops/insert_table_column_span_aware.dart';
import '../state/ops/delete_table_row.dart';
import '../state/ops/delete_table_row_span_aware.dart';
import '../state/ops/delete_table_column.dart';
import '../state/ops/delete_table_column_span_aware.dart';
import '../state/ops/delete_table.dart';
import '../state/ops/replace_block_with_text.dart';
import '../state/ops/split_cell.dart';
import '../state/ops/merge_cells.dart';
import '../state/table_cell_range.dart';
import '../state/ops/insert_block.dart';
import '../state/ops/remove_block.dart';
import '../state/ops/section_break.dart';
import 'page_layout_actions.dart' show reducePageLayoutAction;
import '../state/ops/merge_section.dart';
import '../state/ops/merge_blocks.dart';
import '../state/paragraph_neighbour.dart';
import '../state/document_order.dart' show iterateAllBlocksInDocumentOrder;
import '../state/ops/insert_template_body.dart';
import '../state/ops/set_table_header_rows.dart';
import '../state/ops/insert_inline_image.dart';
import '../styles/tab_stops.dart';
import '../state/ops/merge_block_attrs.dart';
import '../state/ops/replace_matches.dart';
import '../state/ops/replace_range.dart';
import '../components/component_registry.dart';
import '../components/component_definition.dart';
import '../state/block_traversal.dart';
import '../state/block_compare.dart';
import '../state/list_defs.dart';
import '../state/block_kinds.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import '../state/page_config.dart';
import '../state/drawing.dart';
import 'atomic_marks.dart';
import 'document_change.dart';
import 'edit.dart';
import 'editor.dart';
import 'editor_action.dart';
import 'extensions.dart';
import 'foreign_change.dart';
import 'inline_format_keys.dart';
import 'selection_guards.dart';
import 'proposals.dart';
import 'editor_dev_mode.dart';
import 'typing_attrs.dart';
import 'paragraph_style_reducer.dart';

class EditorConfig {
  final double containerWidth;
  final int Function()? now;
  final String? suggestingAuthor;
  final ComponentRegistry? componentRegistry;
  final PageConfig? pageConfig;
  final AttrRegistry? attrRegistry;
  final HtmlParser? htmlParser;
  final EditorExtensions? extensions;

  const EditorConfig({
    this.containerWidth = 800,
    this.now,
    this.suggestingAuthor,
    this.componentRegistry,
    this.pageConfig,
    this.attrRegistry,
    this.htmlParser,
    this.extensions,
  });

  /// This configuration with [suggestingAuthor] replaced (null turns
  /// suggesting mode off). Keep in step when adding a field above.
  EditorConfig withSuggestingAuthor(String? author) => EditorConfig(
        containerWidth: containerWidth,
        now: now,
        suggestingAuthor: author,
        componentRegistry: componentRegistry,
        pageConfig: pageConfig,
        attrRegistry: attrRegistry,
        htmlParser: htmlParser,
        extensions: extensions,
      );
}

class EditorState {
  final State state;
  final Selection selection;
  final History history;
  final Set<BlockId>? lastDirtyIds;
  final double containerWidth;
  final DocumentChange? lastChange;
  final ReadonlyAttrs? storedAttrs;
  final ActiveTrigger? activeTrigger;
  final ProposalOutcome? lastProposal;
  final int? caretPageHint;
  final CaretAffinity? caretAffinity;
  final CaretAffinity? anchorAffinity;
  final double? targetX;

  const EditorState({
    required this.state,
    required this.selection,
    required this.history,
    required this.containerWidth,
    this.lastDirtyIds,
    this.lastChange,
    this.storedAttrs,
    this.activeTrigger,
    this.lastProposal,
    this.caretPageHint,
    this.caretAffinity,
    this.anchorAffinity,
    this.targetX,
  });
}

EditorState createInitialEditorState(
    {EditorConfig config = const EditorConfig()}) {
  final state = createEmptyDocument();
  final paragraph = iterateLeafBlocksInDocumentOrder(state)
      .firstWhere((block) => block.inlineContent != null)
      .id;
  final selection = Selection(
    anchor: Position(blockId: paragraph, offset: 0),
    focus: Position(blockId: paragraph, offset: 0),
  );
  return EditorState(
      state: state,
      selection: selection,
      history: createHistory(state),
      containerWidth: config.containerWidth);
}

State _insertNodeRecursive(State state, BlockId parentId, BlockInit init,
    ComponentRegistry registry, Set<BlockId> dirty) {
  final kind = registry.getBlockKind(init.type);
  if (kind == null) {
    throw StateError('INSERT_NODE: type "${init.type}" is not registered');
  }
  final hasInline =
      init.inlineContent != null && init.inlineContent!.items.isNotEmpty;
  if (kind == Kind.inlineBearingLeaf && init.children.isNotEmpty) {
    throw StateError('INSERT_NODE: inline leaf cannot have children');
  }
  if (kind == Kind.atomicLeaf && (hasInline || init.children.isNotEmpty)) {
    throw StateError('INSERT_NODE: atomic leaf cannot have content');
  }
  if (kind == Kind.container && hasInline) {
    throw StateError('INSERT_NODE: container cannot have inline content');
  }
  final inserted = insertBlock(
    state,
    parentId,
    null,
    InsertBlockArgs(
      type: init.type,
      attrs: init.attrs,
      inlineContent: kind == Kind.inlineBearingLeaf
          ? (init.inlineContent ?? InlineContent.empty)
          : null,
    ),
    productionAllocator,
    registry,
  );
  dirty.addAll(inserted.dirtyIds);
  var current = inserted.state;
  final parent = getBlock(current, parentId);
  final newId = parent?.lastChildId;
  if (newId == null || kind != Kind.container) return current;
  for (final child in init.children) {
    current = _insertNodeRecursive(current, newId, child, registry, dirty);
  }
  return current;
}

EditorState _reducePasteText(
    EditorState editor, String text, EditorConfig config, int now) {
  final selection = editor.selection;
  final Position target;
  if (isCollapsed(selection)) {
    target = selection.anchor;
  } else if (config.suggestingAuthor != null) {
    // TS: the paste lands in the span's TEXT (past a leading object).
    target = clipSpanToText(editor.state, selection).anchor;
  } else {
    // The seam the direct delete leaves (document order, surviving block).
    final seam = _expandedSpanCollapsePoint(editor.state, selection);
    if (seam == null) return editor;
    target = seam;
  }
  // Plain text takes the typing attrs at the caret / selection start, like
  // typing (TS paste.ts `getTypingAttrs(editor)`).
  final typingAttrs =
      getTypingAttrsFor(editor.state, selection, editor.storedAttrs);

  if (config.suggestingAuthor != null) {
    // resolveBlock: the caret may sit in a footnote body / header tree.
    final source = resolveBlock(editor.state, target.blockId)?.block;
    if (source == null || source.inlineContent == null) return editor;
    final fragment = text
        .split('\n')
        .map((line) => SiblingBlockInit(
              type: source.type,
              attrs: source.attrs,
              inlineContent: line.isEmpty
                  ? InlineContent.empty
                  : InlineContent([TextItem(text: line, attrs: typingAttrs)]),
            ))
        .toList();
    final id =
        SuggestionId('paste-$now-${editor.state.doc.suggestions.length}');
    editor.history.beginCoalescedCapture(
        selectionBefore: selection, coalesceKey: 'command', timestampMs: now);
    final result = replaceWithSuggestedFragment(
      editor.state,
      selection,
      fragment,
      ReplaceSuggestionInput(
        deletionId: SuggestionId(
            'paste-del-$now-${editor.state.doc.suggestions.length}'),
        insertionId: id,
        author: config.suggestingAuthor!,
        createdAt: now,
      ),
      productionAllocator,
    );
    if (identical(result.result.state, editor.state)) return editor;
    final nextSelection =
        Selection(anchor: result.endPosition, focus: result.endPosition);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.result.dirtyIds,
    );
  }

  editor.history.beginCoalescedCapture(
      selectionBefore: selection, coalesceKey: 'command', timestampMs: now);
  var state = editor.state;
  final dirty = <BlockId>{};

  if (!isCollapsed(selection)) {
    final deleted = deleteRange(state, selection);
    state = deleted.state;
    dirty.addAll(deleted.dirtyIds);
  }

  final firstLine = text.split('\n');
  final first = firstLine.first;
  var position = target;
  if (first.isNotEmpty) {
    final inserted = insertText(state, position, first, typingAttrs);
    state = inserted.state;
    dirty.addAll(inserted.dirtyIds);
    position = Position(
        blockId: position.blockId, offset: position.offset + first.length);
  }

  final pasteTree = resolveBlock(state, position.blockId)?.kind;
  if (firstLine.length > 1 &&
      pasteTree != null &&
      pasteTree != ResolvedBlockKind.main) {
    // A footnote body / header tree: `insertBlocksAfter` writes only the
    // main tree, so split line by line (the split keeps the caret block's id
    // on the tail).
    for (final line in firstLine.skip(1)) {
      final split = splitBlockAtPosition(state, position, productionAllocator);
      state = split.state;
      dirty.addAll(split.dirtyIds);
      position = Position(blockId: position.blockId, offset: 0);
      if (line.isEmpty) continue;
      final inserted = insertText(state, position, line, typingAttrs);
      state = inserted.state;
      dirty.addAll(inserted.dirtyIds);
      position = Position(blockId: position.blockId, offset: line.length);
    }
  } else if (firstLine.length > 1) {
    final source = getBlock(state, position.blockId);
    if (source != null &&
        source.inlineContent != null &&
        source.parentId != null) {
      final split = splitBlockAtPosition(state, position, productionAllocator);
      state = split.state;
      dirty.addAll(split.dirtyIds);
      // The source keeps its id on the TAIL (the suffix); the head — the
      // text before the caret plus the first line — is the new block before.
      final suffix = source.id;
      final head = getBlock(state, source.id)?.prevSiblingId;
      if (head != null) {
        final last = firstLine.last;
        if (last.isNotEmpty) {
          final inserted = insertText(
              state, Position(blockId: suffix, offset: 0), last, typingAttrs);
          state = inserted.state;
          dirty.addAll(inserted.dirtyIds);
        }
        if (firstLine.length > 2) {
          final middle = <SiblingBlockInit>[];
          for (final line in firstLine.sublist(1, firstLine.length - 1)) {
            middle.add(SiblingBlockInit(
              type: source.type,
              attrs: source.attrs,
              inlineContent: line.isEmpty
                  ? InlineContent.empty
                  : InlineContent([
                      TextItem(text: line, attrs: typingAttrs),
                    ]),
            ));
          }
          final inserted =
              insertBlocksAfter(state, head, middle, productionAllocator);
          state = inserted.result.state;
          dirty.addAll(inserted.result.dirtyIds);
        }
        position = Position(blockId: suffix, offset: last.length);
      }
    }
  }

  if (identical(state, editor.state)) return editor;
  final nextSelection = Selection(anchor: position, focus: position);
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: dirty,
  );
}

Selection _rebasedSelection(
  Selection span,
  _ResolveRebase rebase,
  State next,
) {
  final a = rebase.map(next, span.anchor);
  final f = rebase.map(next, span.focus);
  return a == span.anchor && f == span.focus
      ? span
      : Selection(anchor: a, focus: f);
}

/// Suggesting-mode Backspace / Delete across a paragraph boundary (port of
/// the ¶ branches of `delete-backward.ts` / `delete-forward.ts`): the ¶ the
/// key would delete is keyed as a tracked deletion
/// ([markParagraphMarkDeletion]) — across a section boundary the section-end
/// ¶. Returns null when the caret is not at a boundary of a text block (the
/// caller's mid-block path applies).
EditorState? _reduceSuggestedMarkDeletion(
  EditorState editor,
  Selection span,
  bool backward,
  Position target,
  EditorConfig config,
  int now,
) {
  final state = editor.state;
  final pos = span.focus;
  final current = getBlock(state, pos.blockId);
  if (current == null || current.inlineContent == null) return null;
  if (selectionContextOf(state, current.id) == null) return null;
  final len = inlineContentLength(current.inlineContent!);
  final atBoundary = backward
      ? pos.offset == 0 || target.blockId != pos.blockId
      : pos.offset >= len || target.blockId != pos.blockId;
  if (!atBoundary) return null;

  int textLength(Block b) =>
      b.inlineContent == null ? 0 : inlineContentLength(b.inlineContent!);

  if (backward) {
    final before = blockBefore(state, current);
    if (before == null) return editor; // a flow's first caret position
    final prev = before.block;
    if (before.sectionBreak == null && prev.inlineContent == null) {
      // A table / container before: text never merges into it; an EMPTY
      // paragraph's own ¶ is the tracked deletion.
      if (len > 0) return editor;
      return _suggestMarkDeletion(editor, span, current, pos, config, now);
    }
    return _suggestMarkDeletion(editor, span, prev,
        Position(blockId: prev.id, offset: textLength(prev)), config, now);
  }

  final after = blockAfter(state, current);
  if (after == null) return editor; // a flow's final ¶
  final next = after.block;
  if (after.sectionBreak == null && next.inlineContent == null) {
    if (len > 0) return editor;
    return _suggestMarkDeletion(editor, span, current, pos, config, now);
  }
  return _suggestMarkDeletion(editor, span, current,
      Position(blockId: next.id, offset: 0), config, now);
}

/// Suggesting-mode Backspace / Delete over ¶[owner] (port of
/// `suggestMarkDeletion`): keyed → the caret stays; the author's own pending ¶
/// removed for real → the caret goes to the seam; nothing written (already
/// deletion-keyed, or a ¶ accepting would keep) → the caret moves to [across]
/// (no history entry).
EditorState _suggestMarkDeletion(
  EditorState editor,
  Selection span,
  Block owner,
  Position across,
  EditorConfig config,
  int now,
) {
  final input = SuggestionMintInput(
    id: SuggestionId('join-$now-${editor.state.doc.suggestions.length}'),
    author: config.suggestingAuthor!,
    createdAt: now,
    order: nextSuggestionOrder(),
  );
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
  final result = markParagraphMarkDeletion(editor.state, owner.id, input);
  if (identical(result.state, editor.state)) {
    final moved = Selection(anchor: across, focus: across);
    return EditorState(
      state: editor.state,
      selection: moved,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  final removed = result.removedBoundary;
  final caret = removed == null
      ? span.focus
      : Position(blockId: removed.survivorId, offset: removed.offset);
  final nextSelection = Selection(anchor: caret, focus: caret);
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: result.state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirtyIds,
  );
}

/// Deletable-span guard for an expanded selection about to be deleted /
/// replaced (port of `isCrossContextSelection` + `expandedSpanCollapsePoint`):
/// the seam a direct [deleteRange] of [span] leaves, or null when the caller
/// must refuse (no-op) — an endpoint that does not resolve, a span across two
/// editing contexts, or a cross-parent span ([deleteRange] throws on it).
Position? _expandedSpanCollapsePoint(State state, Span span) =>
    isCrossContextSelection(state, span)
        ? null
        : expandedSpanCollapsePoint(state, span);

/// The nesting level of a `list-item` (0–8; a missing / non-positive level is
/// 0). Port of `listLevelOf`.
int _listLevelOf(Block block) {
  final raw = block.attrs['listLevel'];
  return raw is num && raw.isFinite && raw > 0 ? raw.toInt() : 0;
}

/// Leave the list at [item] (Google Docs Enter on an empty item / Backspace
/// at an item's start), in BOTH editing modes (a structural edit, never a
/// suggestion — as upstream): a nested item outdents one level
/// (`shiftListLevel(-1)`), a top-level item becomes a plain paragraph with
/// `listId` / `listLevel` / `listCounterOverride` cleared (`unlistBlock`).
/// The block keeps its id and content, so the caret stays put.
EditorState _listExit(
  EditorState editor,
  Selection span,
  Block item,
  EditorConfig config,
  int now,
) {
  final level = _listLevelOf(item);
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'command', timestampMs: now);
  final OperationResult result;
  final dirty = <BlockId>{};
  if (level > 0) {
    final next = (level - 1).clamp(0, 8);
    result = mergeBlockAttrs(
        editor.state, item.id, {'listLevel': next > 0 ? next : null});
  } else {
    final typed = setBlockType(editor.state, item.id, 'paragraph',
        config.componentRegistry ?? createDefaultComponentRegistry());
    dirty.addAll(typed.dirtyIds);
    result = mergeBlockAttrs(typed.state, item.id, const {
      'listId': null,
      'listLevel': null,
      'listCounterOverride': null,
    });
  }
  dirty.addAll(result.dirtyIds);
  if (identical(result.state, editor.state)) return editor;
  editor.history.commit(selectionAfter: span);
  return EditorState(
    state: result.state,
    selection: span,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: dirty,
  );
}

/// Direct-mode Backspace / Delete across a paragraph boundary (port of the ¶
/// branches of `delete-backward.ts` / `delete-forward.ts`). Returns null when
/// the caret is not at a boundary of a text block, or for a plain
/// same-parent merge (the caller's range delete performs it).
///
/// - a flow's first / final ¶ (a table-cell or body start / end): no-op;
/// - a doc-root section boundary: the section-end ¶ is deleted in ONE step
///   ([deleteSectionBreak], as accepting a suggested section-break
///   deletion) — the paragraphs join (the right one survives) and the
///   content joins the FOLLOWING section; the caret sits at the seam;
/// - a table / container next to the paragraph: text never merges into it; a
///   NON-empty paragraph stays (no-op), an EMPTY one is removed and the caret
///   goes to the end of the object before (Backspace) / the start of the
///   object after (Delete).
EditorState? _reduceDirectBoundaryDelete(
  EditorState editor,
  Selection span,
  bool backward,
  Position target,
  EditorConfig config,
  int now,
) {
  final state = editor.state;
  final pos = span.focus;
  final current = resolveBlock(state, pos.blockId)?.block;
  if (current == null || current.inlineContent == null) return null;
  final len = inlineContentLength(current.inlineContent!);
  final atBoundary = backward
      ? pos.offset == 0 || target.blockId != pos.blockId
      : pos.offset >= len || target.blockId != pos.blockId;
  if (!atBoundary) return null;

  final neighbour =
      backward ? blockBefore(state, current) : blockAfter(state, current);
  if (neighbour == null) return editor; // a flow's first / final ¶
  final other = neighbour.block;

  if (neighbour.sectionBreak != null) {
    return _deleteSectionBreak(
        editor, span, neighbour.sectionBreak!, current, other, backward, now);
  }

  if (other.inlineContent != null) return null; // a plain merge

  // An object next to the paragraph: an atomic leaf the caller's adjacency
  // path did not take stays (no-op); text never merges into a table.
  if (len > 0) return editor;
  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  final atomic = registry.getBlockKind(other.type) == Kind.atomicLeaf;
  final Position caret;
  if (backward) {
    final last = lastLeafBlock(state, other);
    if (last.inlineContent == null) return editor;
    caret = Position(
        blockId: last.id, offset: inlineContentLength(last.inlineContent!));
  } else {
    final first = atomic ? other : firstLeafBlock(state, other);
    caret = Position(blockId: first.id, offset: 0);
  }
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
  final removed = removeBlock(state, current.id);
  if (identical(removed.state, state) ||
      resolveBlock(removed.state, current.id) != null) {
    return editor;
  }
  final nextSelection = Selection(anchor: caret, focus: caret);
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: removed.state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: removed.dirtyIds,
  );
}

/// Delete a section break for real (Word; port of the section branches of
/// `delete-backward.ts` / `delete-forward.ts`): [deleteSectionBreak] removes
/// the section-end ¶ of section [sectionId] in ONE step — the paragraphs
/// merge (survivor = the next section's first paragraph) and the content
/// joins the FOLLOWING section. [current] is the caret's paragraph, [other]
/// the block across the break. Backspace leaves the caret at
/// `(current, len(other))`; Delete at the seam in the next paragraph, or at
/// `(other, 0)` before an object, or where it was when ¶current stayed. A
/// break invariant I keeps is a no-op.
EditorState _deleteSectionBreak(
  EditorState editor,
  Selection span,
  BlockId sectionId,
  Block current,
  Block other,
  bool backward,
  int now,
) {
  final state = editor.state;
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
  final result = deleteSectionBreak(state, sectionId);
  if (identical(result.state, state)) return editor;
  int textLength(Block b) =>
      b.inlineContent == null ? 0 : inlineContentLength(b.inlineContent!);
  final Position caret;
  if (backward) {
    caret = Position(blockId: current.id, offset: textLength(other));
  } else if (getBlock(result.state, current.id) != null) {
    caret = span.focus;
  } else {
    caret = Position(
        blockId: other.id,
        offset: other.inlineContent == null ? 0 : textLength(current));
  }
  final nextSelection = Selection(anchor: caret, focus: caret);
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: result.state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirtyIds,
  );
}

/// The text blocks of a document in document order with their lengths, read
/// BEFORE a suggestion resolve mutates the shared document, to rebase the
/// selection through the paragraphs the resolve merges away.
class _ResolveRebase {
  final List<(BlockId, int)> _order = [];
  final Map<BlockId, int> _index = {};

  _ResolveRebase(State prev) {
    for (final b in iterateAllBlocksInDocumentOrder(prev)) {
      if (b.inlineContent == null) continue;
      _index[b.id] = _order.length;
      _order.add((b.id, inlineContentLength(b.inlineContent!)));
    }
  }

  /// [p] in [next]. A merge joins a paragraph into the FOLLOWING one, which
  /// holds its content first (`joinWithNext`), so [p] moves by the length of
  /// the run of text blocks merged away right before it: kept in its block
  /// when that survives (clamped), else mapped into the nearest following
  /// surviving text block, else to the end of the nearest preceding one.
  Position map(State next, Position p) {
    final i = _index[p.blockId];
    var head = p.offset;
    if (i != null) {
      for (var j = i - 1; j >= 0; j--) {
        final (id, len) = _order[j];
        if (getBlock(next, id) != null) break;
        head += len;
      }
    }
    final live = getBlock(next, p.blockId);
    if (live != null) {
      final len = live.inlineContent == null
          ? 0
          : inlineContentLength(live.inlineContent!);
      final offset = head.clamp(0, len);
      return offset == p.offset
          ? p
          : Position(blockId: p.blockId, offset: offset);
    }
    if (i == null) return p;
    for (var j = i + 1; j < _order.length; j++) {
      final id = _order[j].$1;
      final survivor = getBlock(next, id);
      if (survivor != null && survivor.inlineContent != null) {
        final now = inlineContentLength(survivor.inlineContent!);
        return Position(blockId: id, offset: head.clamp(0, now));
      }
    }
    for (var j = i - 1; j >= 0; j--) {
      final id = _order[j].$1;
      final survivor = getBlock(next, id);
      if (survivor != null && survivor.inlineContent != null) {
        return Position(
            blockId: id, offset: inlineContentLength(survivor.inlineContent!));
      }
    }
    return p;
  }
}

/// Where an insert replacing [span] goes after the direct [deleteRange] of
/// it: [fallback] (the caret) for a collapsed span, else the delete's seam
/// ([deleteRangeSeam] on the PRE-delete [state] — a cross-block delete keeps
/// the END block).
Position _deleteSeamOr(State state, Span span, Position fallback) {
  if (isCollapsed(span)) return fallback;
  return deleteRangeSeam(state, span) ?? fallback;
}

/// Whether [_deleteRangeOrSuggest] soft-deletes [range] (a suggesting author
/// and an editing context at the span's document-order START block) rather
/// than deleting it for real.
bool _isSuggestingDelete(State state, Span range, EditorConfig config) =>
    config.suggestingAuthor != null &&
    selectionContextOf(state, spanStart(state, range).blockId) != null;

/// [caret] (a position in [prev]) in [next]: itself while its block lives,
/// else rebased through the paragraphs the edit merged away (a suggesting
/// delete removing the author's own pending ¶ joins its paragraph into the
/// next one).
Position _liveCaret(State prev, State next, Position caret) {
  if (resolveBlock(next, caret.blockId) != null) return caret;
  return _ResolveRebase(prev).map(next, caret);
}

OperationResult _deleteRangeOrSuggest(
    State state, Span range, EditorConfig config, int now) {
  final author = config.suggestingAuthor;
  // Gate on the span's document-order START block (`deleteRangeOrSuggest`).
  final context = author == null
      ? null
      : selectionContextOf(state, spanStart(state, range).blockId);
  if (author == null || context == null) return deleteRange(state, range);
  final id = SuggestionId('delete-$now-${state.doc.suggestions.length}');
  return markDeletion(
    state,
    range,
    SuggestionMintInput(id: id, author: author, createdAt: now),
  );
}

OperationResult _applyAttrsOrSuggest(
    State state, Span span, ReadonlyAttrs attrs, EditorConfig config, int now) {
  final author = config.suggestingAuthor;
  final context = selectionContextOf(state, span.anchor.blockId);
  if (author == null || context == null)
    return applyAttrsToRange(state, span, attrs);
  final id = SuggestionId('format-$now-${state.doc.suggestions.length}');
  return markFormatting(
    state,
    span,
    attrs,
    SuggestionMintInput(id: id, author: author, createdAt: now),
  );
}

/// Remove [tableId] and place the caret on a surviving main-tree block.
///
/// Last-row and last-column deletion must collapse the whole table: leaving an
/// empty table is not an editable document state. A table that is the body's
/// only child gets a replacement paragraph; otherwise its next sibling (or its
/// previous sibling when it was last) receives the caret.
EditorState _deleteWholeTable(EditorState editor, BlockId tableId, int now) {
  final table = getBlock(editor.state, tableId);
  if (table == null) return editor;

  final fallback = table.nextSiblingId ?? table.prevSiblingId;
  editor.history.beginCoalescedCapture(
    selectionBefore: editor.selection,
    coalesceKey: 'command',
    timestampMs: now,
  );
  final deleted =
      deleteTableWithReplacement(editor.state, tableId, productionAllocator);
  if (identical(deleted.result.state, editor.state)) {
    editor.history.commit(selectionAfter: editor.selection);
    return editor;
  }

  // A valid table always supplies one of these: a sole child gets a fresh
  // paragraph, while a non-sole child has an adjacent sibling. Keep a
  // defensive fallback rather than exposing a selection into a deleted cell.
  final caretId = deleted.newParagraphId ?? fallback;
  if (caretId == null) {
    editor.history.commit(selectionAfter: editor.selection);
    return EditorState(
      state: deleted.result.state,
      selection: editor.selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: deleted.result.dirtyIds,
    );
  }
  final nextSelection = Selection(
    anchor: Position(blockId: caretId, offset: 0),
    focus: Position(blockId: caretId, offset: 0),
  );
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: deleted.result.state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: deleted.result.dirtyIds,
  );
}

/// Validates and canonicalizes the document representation of page margins.
///
/// Section attributes intentionally store a JSON-compatible map rather than a
/// [PageMargins] instance: section setup belongs to document data and must
/// survive serializers and collaboration transports unchanged.
Map<String, double>? _normalizePageMargins(Map<String, dynamic> raw) {
  const keys = <String>{'blockStart', 'blockEnd', 'inlineStart', 'inlineEnd'};
  if (raw.length != keys.length || raw.keys.any((key) => !keys.contains(key))) {
    return null;
  }

  final normalized = <String, double>{};
  for (final key in keys) {
    final value = raw[key];
    if (value is! num || !value.isFinite || value < 0) return null;
    normalized[key] = value.toDouble();
  }
  return Map<String, double>.unmodifiable(normalized);
}

/// Ensures an override leaves a positive content rectangle when a page setup
/// is known.  Without [pageConfig], core can still persist a valid logical
/// margin map; an unpaginated host has no dimensions against which to check it.
bool _pageMarginsFitPage(
  Map<String, double> margins,
  PageConfig? pageConfig,
  Block target,
) {
  if (pageConfig == null) return true;

  var inlineSize = pageConfig.width;
  var blockSize = pageConfig.height;
  final inlineOverride = target.attrs['pageInlineSize'];
  final blockOverride = target.attrs['pageBlockSize'];
  if (inlineOverride is num && inlineOverride.isFinite && inlineOverride > 0) {
    inlineSize = inlineOverride.toDouble();
  }
  if (blockOverride is num && blockOverride.isFinite && blockOverride > 0) {
    blockSize = blockOverride.toDouble();
  }

  if (!inlineSize.isFinite ||
      !blockSize.isFinite ||
      inlineSize <= 0 ||
      blockSize <= 0) {
    return false;
  }
  return margins['inlineStart']! + margins['inlineEnd']! < inlineSize &&
      margins['blockStart']! + margins['blockEnd']! < blockSize;
}

/// Resolves persisted root/section margins for a page-size update.
///
/// A root setup is inherited by explicit sections, while a direct section
/// setup takes precedence. Imported malformed values cause the update to be
/// rejected instead of turning a previously recoverable document into one
/// whose active paper has no content rectangle.
Map<String, double>? _effectivePageMarginsForSize(
  State state,
  Block target,
  PageConfig? pageConfig,
) {
  final defaults = pageConfig?.margins;
  var margins = <String, double>{
    'blockStart': defaults?.top ?? 0,
    'blockEnd': defaults?.bottom ?? 0,
    'inlineStart': defaults?.left ?? 0,
    'inlineEnd': defaults?.right ?? 0,
  };

  final root = getBlock(state, state.rootId);
  final owners = <Block>[
    if (root != null) root,
    if (target.id != root?.id) target,
  ];
  for (final owner in owners) {
    if (!owner.attrs.containsKey('pageMargins')) continue;
    final raw = owner.attrs['pageMargins'];
    if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
    final normalized = _normalizePageMargins(
      Map<String, dynamic>.from(raw),
    );
    if (normalized == null) return null;
    margins = Map<String, double>.of(normalized);
  }
  return margins;
}

/// A page-size override must retain a positive content rectangle after its
/// effective root/section margins have been applied.
bool _pageSizeFitsMargins(
  State state,
  Block target,
  double inlineSize,
  double blockSize,
  PageConfig? pageConfig,
) {
  final margins = _effectivePageMarginsForSize(state, target, pageConfig);
  if (margins == null) return false;
  return margins['inlineStart']! + margins['inlineEnd']! < inlineSize &&
      margins['blockStart']! + margins['blockEnd']! < blockSize;
}

/// The selection an undo / redo restores (TS `handleUndo` / `handleRedo`):
/// the entry's own, anchored in the reverted document; when that is
/// unresolvable (its anchor character was deleted and not restored, or its
/// block is gone), the current selection rebased through the revert. A
/// restored span crossing selection contexts collapses to its focus.
Selection _undoSelection(
  EditorState editor,
  State prev,
  State next,
  UndoRedoResult result,
) {
  final restored = result.selection;
  if (restored == null) {
    return rebaseSelectionForState(
      prev,
      editor.selection,
      next,
      recordChange(editor.lastChange, prev, result.dirtyIds),
    );
  }
  if (restored.anchor.blockId != restored.focus.blockId) {
    final a = selectionContextOf(next, restored.anchor.blockId);
    final f = selectionContextOf(next, restored.focus.blockId);
    if (a != null && f != null && a != f) {
      return Selection(anchor: restored.focus, focus: restored.focus);
    }
  }
  return restored;
}

EditorState reduceEditor(
  EditorState editor,
  EditorAction action, [
  EditorConfig config = const EditorConfig(),
]) {
  final now = config.now?.call() ?? DateTime.now().millisecondsSinceEpoch;
  // DART: bind the config's attr registry to the document (the [Editor]
  // shell does this on adoption) so ¶ `markAttrs` writers judge inclusive
  // keys on the bare reducer path too.
  final configRegistry = config.attrRegistry;
  if (configRegistry != null && attrRegistryOf(editor.state.doc) == null) {
    bindAttrRegistry(editor.state.doc, configRegistry);
  }
  if (action is ChangeCaseAction) {
    return reduceChangeCase(editor, action, config, now);
  }
  // Selection-only actions (and container resizes) keep the SAME document
  // version, as in TS (an `Edit` without `change` leaves `editor.document`
  // untouched): identity of `state` means "no document change" to every
  // consumer (decoration layers, mapping logs, incremental renderers).
  if (action is SetSelectionAction) {
    editor.history.breakCoalescing();
    if (rejectsCrossContextSelection(editor.state, action.selection)) {
      return editor;
    }
    return EditorState(
      state: editor.state,
      selection: action.selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
      storedAttrs:
          editor.selection == action.selection ? editor.storedAttrs : null,
      activeTrigger: editor.activeTrigger,
      lastProposal: editor.lastProposal,
      caretPageHint: action.caretPageHint,
      caretAffinity: action.caretAffinity,
      anchorAffinity: action.anchorAffinity,
      targetX: action.targetX ?? editor.targetX,
    );
  }
  if (action is ApplyForeignChangeAction) {
    final nextDoc = freshDocument(editor.state, action.dirtyIds);
    final nextChange =
        recordChange(editor.lastChange, editor.state, action.dirtyIds);
    editor.history.advanceDocument(nextDoc);
    final rebased = rebaseSelectionForState(
      editor.state,
      editor.selection,
      nextDoc,
      nextChange,
    );
    return EditorState(
      state: nextDoc,
      selection: rebased,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: Set<BlockId>.of(action.dirtyIds),
      lastChange: nextChange,
      storedAttrs: editor.storedAttrs,
      activeTrigger: editor.activeTrigger,
      lastProposal: editor.lastProposal,
      caretPageHint: editor.caretPageHint,
    );
  }
  if (action is TransactionAction || action is ProposeAction) {
    final shell = Editor.fromState(editor, config);
    reduceEditorInPlace(shell, action);
    return shell.toEditorState();
  }
  if (action is PageLayoutAction) {
    return reducePageLayoutAction(editor, action, config, now);
  }
  if (action is InsertNodeAction) {
    final registry =
        config.componentRegistry ?? createDefaultComponentRegistry();
    final dirty = <BlockId>{};
    editor.history.beginCoalescedCapture(
        selectionBefore: editor.selection,
        coalesceKey: 'command',
        timestampMs: now);
    // TS appends at the END of the document body (the final section when
    // the root holds sections; the root itself otherwise).
    final rootLast = getBlock(editor.state, editor.state.rootId)?.lastChildId;
    final body =
        rootLast != null && getBlock(editor.state, rootLast)?.type == 'section'
            ? rootLast
            : editor.state.rootId;
    var result =
        _insertNodeRecursive(editor.state, body, action.node, registry, dirty);
    // Invariant I (TS flow storage): a paragraph always follows an object at
    // a flow's end — append the fresh trailing paragraph explicitly.
    if (registry.getBlockKind(action.node.type) != Kind.inlineBearingLeaf &&
        action.node.type != 'section') {
      final inserted = insertBlock(
        result,
        body,
        null,
        const InsertBlockArgs(
            type: 'paragraph', inlineContent: InlineContent.empty),
        productionAllocator,
        registry,
      );
      dirty.addAll(inserted.dirtyIds);
      result = inserted.state;
    }
    editor.history.commit(selectionAfter: editor.selection);
    return EditorState(
      state: result,
      selection: editor.selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: dirty,
    );
  }
  if (action is EscapeAction) {
    final objectId = objectSelection(editor.state, editor.selection,
        config.componentRegistry ?? createDefaultComponentRegistry());
    if (objectId == null) return editor;
    final moved = moveOffObjectSelection(editor.state, objectId, 'forward');
    if (moved == null) return editor;
    editor.history.breakCoalescing();
    return EditorState(
      state: editor.state,
      selection: moved,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  final objectEdit = _reduceObjectSelection(editor, action, config, now);
  if (objectEdit != null) return objectEdit;
  if (action is MoveWordAction) {
    editor.history.breakCoalescing();
    return EditorState(
        state: editor.state,
        selection: Selection(
            anchor: moveByWord(
                editor.state, editor.selection.anchor, action.direction),
            focus: moveByWord(
                editor.state, editor.selection.focus, action.direction)),
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastChange: editor.lastChange);
  }
  if (action is ExpandWordAction) {
    editor.history.breakCoalescing();
    final expanded = selectWord(editor.state, editor.selection.focus);
    return EditorState(
        state: editor.state,
        selection: action.direction == 'backward'
            ? Selection(anchor: expanded.focus, focus: expanded.anchor)
            : expanded,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastChange: editor.lastChange);
  }
  if (action is SelectAllAction) {
    // Context-aware (port of `select-all.ts`): the caret's own tree — the
    // main body, or the header/footer/footnote body it sits in.
    final ctxRoot =
        selectionContextOf(editor.state, editor.selection.focus.blockId);
    if (ctxRoot == null) return editor;
    Block? first;
    Block? last;
    if (ctxRoot == editor.state.rootId) {
      for (final block in iterateLeafBlocksInDocumentOrder(editor.state)) {
        if (block.inlineContent == null) continue;
        first ??= block;
        last = block;
      }
    } else {
      final root = resolveBlock(editor.state, ctxRoot)?.block;
      if (root != null) {
        first = firstLeafBlock(editor.state, root);
        last = lastLeafBlock(editor.state, root);
      }
    }
    if (first == null || last == null) return editor;
    editor.history.breakCoalescing();
    final start = Position(blockId: first.id, offset: 0);
    final end = Position(
      blockId: last.id,
      offset: last.inlineContent == null
          ? 0
          : inlineContentLength(last.inlineContent!),
    );
    return EditorState(
      state: editor.state,
      selection: Selection(anchor: start, focus: end),
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  if (action is MoveDocumentBoundaryAction) {
    editor.history.breakCoalescing();
    // CONTEXT-AWARE (TS `handleMoveDocumentBoundary`): Ctrl+Home / Ctrl+End
    // stays in the caret's selection context (a footnote / header body).
    final context =
        selectionContextOf(editor.state, editor.selection.focus.blockId);
    if (context == null) return editor;
    final leaves = iterateLeafBlocksInDocumentOrder(editor.state, context)
        .where((block) => block.inlineContent != null)
        .toList();
    if (leaves.isEmpty) return editor;
    final block = action.boundary == 'start' ? leaves.first : leaves.last;
    final position = Position(
      blockId: block.id,
      offset: action.boundary == 'start'
          ? 0
          : inlineContentLength(block.inlineContent!),
    );
    return EditorState(
      state: editor.state,
      selection: Selection(anchor: position, focus: position),
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  if (action is ExpandDocumentBoundaryAction) {
    editor.history.breakCoalescing();
    final context =
        selectionContextOf(editor.state, editor.selection.focus.blockId);
    final leaves = iterateLeafBlocksInDocumentOrder(editor.state, context)
        .where((block) => block.inlineContent != null)
        .toList();
    if (leaves.isEmpty) return editor;
    final target = action.boundary == 'start' ? leaves.first : leaves.last;
    final position = Position(
      blockId: target.id,
      offset: action.boundary == 'start'
          ? 0
          : inlineContentLength(target.inlineContent!),
    );
    return EditorState(
      state: editor.state,
      selection: Selection(anchor: editor.selection.anchor, focus: position),
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  if (action is SetContainerWidthAction) {
    if (!action.width.isFinite ||
        action.width <= 0 ||
        action.width == editor.containerWidth) return editor;
    return EditorState(
      state: editor.state,
      selection: editor.selection,
      history: editor.history,
      containerWidth: action.width,
      lastChange: editor.lastChange,
    );
  }
  if (action is UndoAction || action is RedoAction) {
    editor.history.breakCoalescing();
    final prev = editor.state;
    // The fallback rebase below maps the selection out of `prev`: keep its
    // blocks readable after the revert mutates the shared store.
    resolveBlock(prev, editor.selection.anchor.blockId);
    resolveBlock(prev, editor.selection.focus.blockId);
    final result =
        action is UndoAction ? editor.history.undo() : editor.history.redo();
    if (result == null) return editor;
    final next = freshState(prev);
    return EditorState(
        state: next,
        selection: _undoSelection(editor, prev, next, result),
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: result.dirtyIds);
  }
  final span = editor.selection;
  // DART: paragraph formatting, named styles, multilevel lists.
  final paragraphStyled =
      reduceParagraphStyleAction(editor, action, config, now);
  if (paragraphStyled != null) return paragraphStyled;
  if (action is AddCommentAction ||
      action is ResolveCommentAction ||
      action is ReopenCommentAction ||
      action is DeleteCommentAction ||
      action is AddReplyAction) {
    // Comments are anchored only in an expanded range of the main document
    // tree.  Do these guards before opening history so an invalid command is a
    // true identity no-op (and cannot disturb an active capture).
    if (action is AddCommentAction) {
      final anchorContext =
          selectionContextOf(editor.state, span.anchor.blockId);
      final focusContext = selectionContextOf(editor.state, span.focus.blockId);
      if (isCollapsed(span) ||
          anchorContext == null ||
          anchorContext != focusContext ||
          focusContext != editor.state.rootId) {
        return editor;
      }
    }
    final start =
        action is AddCommentAction ? spanStart(editor.state, span) : null;
    final end = action is AddCommentAction ? spanEnd(editor.state, span) : null;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = switch (action) {
      AddCommentAction(
        :final id,
        :final author,
        :final body,
        :final createdAt
      ) =>
        addComment(
            editor.state,
            span,
            AddCommentInput(
                id: CommentId(id),
                author: author,
                body: body,
                createdAt: createdAt)),
      ResolveCommentAction(:final id) =>
        resolveComment(editor.state, CommentId(id)),
      ReopenCommentAction(:final id) =>
        reopenComment(editor.state, CommentId(id)),
      DeleteCommentAction(:final id) =>
        deleteComment(editor.state, CommentId(id)),
      AddReplyAction(
        :final commentId,
        :final replyId,
        :final author,
        :final body,
        :final createdAt
      ) =>
        addReply(
            editor.state,
            CommentId(commentId),
            AddReplyInput(
                replyId: replyId,
                author: author,
                body: body,
                createdAt: createdAt)),
      _ => OperationResult(state: editor.state, dirtyIds: const {}),
    };
    if (identical(result.state, editor.state)) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }
    var selectionAfter = span;
    if (action is AddCommentAction) {
      // The paired zero-width markers sit outside the selected text. Preserve
      // both the visible range and its direction after their insertion.
      final sameBlock = start!.blockId == end!.blockId;
      final visibleStart =
          Position(blockId: start.blockId, offset: start.offset + 1);
      final visibleEnd = Position(
          blockId: end.blockId, offset: end.offset + (sameBlock ? 1 : 0));
      final anchorAtStart =
          comparePositions(editor.state, span.anchor, start) == 0;
      selectionAfter = anchorAtStart
          ? Selection(anchor: visibleStart, focus: visibleEnd)
          : Selection(anchor: visibleEnd, focus: visibleStart);
    } else if (action is DeleteCommentAction) {
      Position remap(Position position) {
        final block = getBlock(editor.state, position.blockId);
        if (block?.inlineContent == null) return position;
        var offset = 0;
        var stripped = 0;
        for (final item in block!.inlineContent!.items) {
          if (item is EmbedItem &&
              (item.embedType == commentStartEmbedType ||
                  item.embedType == commentEndEmbedType) &&
              item.properties['commentId'] == action.id &&
              offset < position.offset) {
            stripped++;
          }
          offset += item is TextItem ? item.text.length : 1;
        }
        return stripped == 0
            ? position
            : Position(
                blockId: position.blockId, offset: position.offset - stripped);
      }

      selectionAfter =
          Selection(anchor: remap(span.anchor), focus: remap(span.focus));
    }
    editor.history.commit(selectionAfter: selectionAfter);
    return EditorState(
      state: result.state,
      selection: selectionAfter,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is AcceptSuggestionAction ||
      action is RejectSuggestionAction ||
      action is AcceptSuggestionGroupAction ||
      action is RejectSuggestionGroupAction ||
      action is AcceptAllSuggestionsAction ||
      action is RejectAllSuggestionsAction) {
    final rebase = _ResolveRebase(editor.state);
    // Suggestion resolution is undoable, each its own entry (TS
    // `reduce-editor.ts`: `coalesce: "command"`): undo restores the resolved
    // suggestions exactly — record, tagged runs / attrs and ¶ keys.
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    // A member of a group (a host proposal) resolves its whole group: groups
    // are reviewed as one unit (`resolve-one.ts`).
    String? groupOfMember(String id) {
      final record = readSuggestionRecord(editor.state.doc, SuggestionId(id));
      return record?.groupId == null ? null : suggestionGroupOf(record!);
    }

    final result = switch (action) {
      AcceptSuggestionAction(:final id) => groupOfMember(id) != null
          ? acceptSuggestionGroup(editor.state, groupOfMember(id)!)
          : acceptSuggestion(editor.state, SuggestionId(id)),
      RejectSuggestionAction(:final id) => groupOfMember(id) != null
          ? rejectSuggestionGroup(editor.state, groupOfMember(id)!)
          : rejectSuggestion(editor.state, SuggestionId(id)),
      AcceptSuggestionGroupAction(:final groupId) =>
        acceptSuggestionGroup(editor.state, groupId),
      RejectSuggestionGroupAction(:final groupId) =>
        rejectSuggestionGroup(editor.state, groupId),
      AcceptAllSuggestionsAction() => acceptAll(editor.state),
      RejectAllSuggestionsAction() => rejectAll(editor.state),
      _ => OperationResult(state: editor.state, dirtyIds: const {}),
    };
    if (identical(result.state, editor.state)) {
      // An absent id records no entry; like any no-op committing action it
      // still advances the undo boundary (TS `reduceInPlace`).
      editor.history.commit(selectionAfter: span);
      editor.history.breakCoalescing();
      return editor;
    }
    // A resolved ¶ may merge the caret's paragraph away: rebase the caret.
    final selectionAfter = _rebasedSelection(span, rebase, result.state);
    editor.history.commit(selectionAfter: selectionAfter);
    return EditorState(
      state: result.state,
      selection: selectionAfter,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertLineBreakAction) {
    return _reduceInsertLineBreak(editor, config, now);
  }
  if (action is SetMarkAction) {
    return _reduceSetMark(editor, action, config, now);
  }
  if (action is RemoveMarkAction) {
    return _reduceRemoveMark(editor, action, config, now);
  }
  if (action is InsertFootnoteAction ||
      action is InsertCrossReferenceAction ||
      action is InsertPageFieldAction ||
      action is InsertTabAction ||
      action is InsertTableAction ||
      action is InsertInlineImageAction ||
      action is InsertPageNumberAction ||
      action is InsertPageCountAction) {
    if (action is InsertTableAction && (action.rows < 1 || action.cols < 1)) {
      return editor;
    }
    if (action is InsertInlineImageAction) {
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final anchor =
            resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final focus =
            resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (anchor == null ||
            focus == null ||
            anchor.parentId != focus.parentId ||
            anchor.inlineContent == null ||
            focus.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset >
                inlineContentLength(anchor.inlineContent!) ||
            normalized.focus.offset >
                inlineContentLength(focus.inlineContent!)) {
          return editor;
        }
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      // ignore: avoid_print
      var preparedState = editor.state;
      final dirtyIds = <BlockId>{};
      var insertionPoint = _deleteSeamOr(editor.state, span, normalized.anchor);
      if (!isCollapsed(span)) {
        OperationResult deleted;
        try {
          deleted = deleteRange(preparedState, span);
        } on StateError {
          // Cross-context/cross-parent selections are not replaceable by an
          // inline embed and must remain a reducer no-op.
          return editor;
        }
        preparedState = deleted.state;
        dirtyIds.addAll(deleted.dirtyIds);
      }
      final inserted = insertInlineImage(
          preparedState,
          insertionPoint,
          InlineImageProperties(
              src: action.src,
              width: action.width,
              height: action.height,
              alt: action.alt));
      // ignore: avoid_print
      if (identical(inserted.state, editor.state) && dirtyIds.isEmpty) {
        return editor;
      }
      dirtyIds.addAll(inserted.dirtyIds);
      final nextOffset = insertionPoint.offset + 1;
      final nextSelection = Selection(
        anchor: Position(blockId: insertionPoint.blockId, offset: nextOffset),
        focus: Position(blockId: insertionPoint.blockId, offset: nextOffset),
      );
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
        state: inserted.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: dirtyIds,
      );
    }
    if (action is InsertTabAction) {
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final anchor =
            resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final focus =
            resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (anchor == null ||
            focus == null ||
            anchor.parentId != focus.parentId ||
            anchor.inlineContent == null ||
            focus.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset >
                inlineContentLength(anchor.inlineContent!) ||
            normalized.focus.offset >
                inlineContentLength(focus.inlineContent!)) {
          return editor;
        }
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      var preparedState = editor.state;
      final dirtyIds = <BlockId>{};
      var insertionPoint = _deleteSeamOr(editor.state, span, normalized.anchor);
      if (!isCollapsed(span)) {
        final deleted = deleteRange(preparedState, span);
        preparedState = deleted.state;
        dirtyIds.addAll(deleted.dirtyIds);
      }
      final inserted = insertTab(preparedState, insertionPoint);
      if (identical(inserted.state, editor.state) && dirtyIds.isEmpty) {
        return editor;
      }
      dirtyIds.addAll(inserted.dirtyIds);
      final nextOffset = insertionPoint.offset + 1;
      final nextSelection = Selection(
        anchor: Position(blockId: insertionPoint.blockId, offset: nextOffset),
        focus: Position(blockId: insertionPoint.blockId, offset: nextOffset),
      );
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
        state: inserted.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: dirtyIds,
      );
    }
    if (action is InsertFootnoteAction) {
      if (selectionContextOf(editor.state, span.focus.blockId) !=
          editor.state.rootId) return editor;
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final a = resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final f = resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (a == null ||
            f == null ||
            a.parentId != f.parentId ||
            a.inlineContent == null ||
            f.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset > inlineContentLength(a.inlineContent!) ||
            normalized.focus.offset > inlineContentLength(f.inlineContent!))
          return editor;
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      var prepared = editor.state;
      final dirty = <BlockId>{};
      if (!isCollapsed(span)) {
        try {
          final deleted = deleteRange(prepared, span);
          prepared = deleted.state;
          dirty.addAll(deleted.dirtyIds);
        } on StateError {
          return editor;
        }
      }
      final inserted = insertFootnote(
          prepared,
          _deleteSeamOr(editor.state, span, normalized.anchor),
          productionAllocator);
      dirty.addAll(inserted.dirtyIds.map(BlockId.new));
      final next = Position(blockId: inserted.firstParagraphId, offset: 0);
      final nextSelection = Selection(anchor: next, focus: next);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
          state: freshState(prepared),
          selection: nextSelection,
          history: editor.history,
          containerWidth: editor.containerWidth,
          lastDirtyIds: dirty);
    }
    if (action is InsertTableAction) {
      if (action.rows < 1 || action.cols < 1) return editor;
      // TS `handleInsertTable`: only main-body text may host a table (a
      // header / footer / footnote body is refused).
      if (resolveBlock(editor.state, span.focus.blockId)?.kind !=
          ResolvedBlockKind.main) {
        return editor;
      }
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final a = resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final f = resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (a == null ||
            f == null ||
            a.parentId != f.parentId ||
            a.inlineContent == null ||
            f.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset > inlineContentLength(a.inlineContent!) ||
            normalized.focus.offset > inlineContentLength(f.inlineContent!))
          return editor;
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      var prepared = editor.state;
      final dirty = <BlockId>{};
      if (!isCollapsed(span)) {
        try {
          final deleted = deleteRange(prepared, span);
          prepared = deleted.state;
          dirty.addAll(deleted.dirtyIds);
        } on StateError {
          return editor;
        }
      }
      final created = createTable(
          prepared,
          _deleteSeamOr(editor.state, span, normalized.anchor),
          action.rows,
          action.cols,
          productionAllocator);
      dirty.addAll(created.result.dirtyIds);
      final next = created.caretInto;
      final nextSelection = Selection(anchor: next, focus: next);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
          state: created.result.state,
          selection: nextSelection,
          history: editor.history,
          containerWidth: editor.containerWidth,
          lastDirtyIds: dirty);
    }
    if (action is InsertCrossReferenceAction) {
      // Cross-references are body-only and validate their target before any
      // selection deletion, matching the TypeScript handler's no-op gates.
      if (selectionContextOf(editor.state, span.focus.blockId) !=
          editor.state.rootId) return editor;
      final target = getBlock(editor.state, BlockId(action.targetId));
      if (target == null) return editor;
      if (action.refMode == 'number') {
        if (target.type != 'list-item') return editor;
        final raw = target.attrs['listId'];
        final def =
            raw is String ? getListDefsForState(editor.state)[raw] : null;
        if (def == null || classifyListDef(def) != 'ordered') return editor;
      }
      if ((action.refMode == 'text' || action.refMode == 'page') &&
          target.inlineContent == null) return editor;
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final a = resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final f = resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (a == null ||
            f == null ||
            a.parentId != f.parentId ||
            a.inlineContent == null ||
            f.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset > inlineContentLength(a.inlineContent!) ||
            normalized.focus.offset > inlineContentLength(f.inlineContent!)) {
          return editor;
        }
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      var prepared = editor.state;
      final dirty = <BlockId>{};
      final point = _deleteSeamOr(editor.state, span, normalized.anchor);
      if (!isCollapsed(span)) {
        try {
          final deleted = deleteRange(prepared, span);
          prepared = deleted.state;
          dirty.addAll(deleted.dirtyIds);
        } on StateError {
          return editor;
        }
      }
      final inserted = insertCrossReference(prepared, point,
          BlockId(action.targetId), action.refMode, action.numberStyle);
      if (identical(inserted.state, editor.state) && dirty.isEmpty)
        return editor;
      dirty.addAll(inserted.dirtyIds);
      final next = Position(blockId: point.blockId, offset: point.offset + 1);
      final nextSelection = Selection(anchor: next, focus: next);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
          state: inserted.state,
          selection: nextSelection,
          history: editor.history,
          containerWidth: editor.containerWidth,
          lastDirtyIds: dirty);
    }
    if (action is InsertPageFieldAction ||
        action is InsertPageNumberAction ||
        action is InsertPageCountAction) {
      final context = selectionContextOf(editor.state, span.focus.blockId);
      // TS `insertPageFieldAtCaret`: header/footer only — the caret's
      // context root must resolve into the template-content tree.
      final contextKind =
          context == null ? null : resolveBlock(editor.state, context)?.kind;
      if (contextKind != ResolvedBlockKind.template) return editor;
      final normalized = Span(
        anchor: spanStart(editor.state, span),
        focus: spanEnd(editor.state, span),
      );
      if (!isCollapsed(span)) {
        final a = resolveBlock(editor.state, normalized.anchor.blockId)?.block;
        final f = resolveBlock(editor.state, normalized.focus.blockId)?.block;
        if (a == null ||
            f == null ||
            a.parentId != f.parentId ||
            a.inlineContent == null ||
            f.inlineContent == null ||
            normalized.anchor.offset < 0 ||
            normalized.focus.offset < 0 ||
            normalized.anchor.offset > inlineContentLength(a.inlineContent!) ||
            normalized.focus.offset > inlineContentLength(f.inlineContent!))
          return editor;
      }
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      var prepared = editor.state;
      final dirty = <BlockId>{};
      final point = _deleteSeamOr(editor.state, span, normalized.anchor);
      if (!isCollapsed(span)) {
        try {
          final deleted = deleteRange(prepared, span);
          prepared = deleted.state;
          dirty.addAll(deleted.dirtyIds);
        } on StateError {
          return editor;
        }
      }
      final kind = action is InsertPageFieldAction
          ? action.fieldKind
          : action is InsertPageNumberAction
              ? 'page-number'
              : 'page-count';
      final style = switch (action) {
        InsertPageFieldAction(:final numberStyle) => numberStyle,
        InsertPageNumberAction(:final numberStyle) => numberStyle,
        InsertPageCountAction(:final numberStyle) => numberStyle,
        _ => 'decimal',
      };
      final inserted = insertPageField(prepared, point, kind, style);
      if (identical(inserted.state, editor.state) && dirty.isEmpty)
        return editor;
      dirty.addAll(inserted.dirtyIds);
      final next = Position(blockId: point.blockId, offset: point.offset + 1);
      final nextSelection = Selection(anchor: next, focus: next);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
          state: inserted.state,
          selection: nextSelection,
          history: editor.history,
          containerWidth: editor.containerWidth,
          lastDirtyIds: dirty);
    }
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final caret = span.focus;
    if (action is InsertTableAction) {
      final created = createTable(
          editor.state, caret, action.rows, action.cols, productionAllocator);
      final nextSelection =
          Selection(anchor: created.caretInto, focus: created.caretInto);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
        state: created.result.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: created.result.dirtyIds,
      );
    }
    final result = switch (action) {
      InsertFootnoteAction() => OperationResult(
          state: freshState(editor.state), dirtyIds: const <BlockId>{}),
      InsertCrossReferenceAction(
        :final targetId,
        :final refMode,
        :final numberStyle
      ) =>
        insertCrossReference(
            editor.state, caret, BlockId(targetId), refMode, numberStyle),
      InsertPageFieldAction(:final fieldKind, :final numberStyle) =>
        insertPageField(editor.state, caret, fieldKind, numberStyle),
      InsertTabAction() => insertTab(editor.state, caret),
      InsertInlineImageAction(
        :final src,
        :final width,
        :final height,
        :final alt
      ) =>
        insertInlineImage(
            editor.state,
            caret,
            InlineImageProperties(
                src: src, width: width, height: height, alt: alt)),
      InsertPageNumberAction(:final numberStyle) =>
        insertPageField(editor.state, caret, 'page-number', numberStyle),
      InsertPageCountAction(:final numberStyle) =>
        insertPageField(editor.state, caret, 'page-count', numberStyle),
      _ => OperationResult(state: editor.state, dirtyIds: const {}),
    };
    // Footnote has a result object rather than OperationResult; keep this
    // branch explicit until its editor-facing caret mapping is finalized.
    if (action is InsertFootnoteAction) {
      final footnote = insertFootnote(editor.state, caret, productionAllocator);
      editor.history.commit(selectionAfter: span);
      return EditorState(
        state: freshState(editor.state),
        selection: span,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: footnote.dirtyIds.map(BlockId.new).toSet(),
      );
    }
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertTableRowAction ||
      action is InsertTableColumnAction ||
      action is DeleteTableRowAction ||
      action is DeleteTableColumnAction ||
      action is DeleteTableAction ||
      action is SplitCellAction ||
      action is MergeCellsAction) {
    final context = resolveTableContext(editor.state, span.focus.blockId);
    if (context == null) return editor;
    if (action is DeleteTableAction) {
      return _deleteWholeTable(editor, context.tableId, now);
    }
    if (context.ragged) return editor;

    // Deleting the last row/column cannot leave an empty table. Collapse it
    // through the same path as DELETE_TABLE so the post-delete caret always
    // targets a surviving sibling (or a replacement paragraph).
    if (action is DeleteTableRowAction && context.rowIds.length <= 1) {
      return _deleteWholeTable(editor, context.tableId, now);
    }

    BlockId? deleteCaretCellId;
    if (action is DeleteTableRowAction) {
      if (context.spanned) {
        final grid = context.grid;
        final caretCell = grid?.cells
            .where((cell) => cell.cellId == context.cellId)
            .firstOrNull;
        if (grid == null || caretCell == null) return editor;
        final targetGridRow = caretCell.gridRow < grid.occupancy.length - 1
            ? caretCell.gridRow + 1
            : caretCell.gridRow - 1;
        if (targetGridRow < 0 || targetGridRow >= grid.occupancy.length) {
          return editor;
        }
        final row = grid.occupancy[targetGridRow];
        if (caretCell.gridCol < 0 || caretCell.gridCol >= row.length) {
          return editor;
        }
        deleteCaretCellId = row[caretCell.gridCol];
      } else {
        final targetRow = context.rowIndex + 1 < context.cellIdsByRow.length
            ? context.cellIdsByRow[context.rowIndex + 1]
            : context.rowIndex > 0
                ? context.cellIdsByRow[context.rowIndex - 1]
                : null;
        if (targetRow == null || context.colIndex >= targetRow.length) {
          return editor;
        }
        deleteCaretCellId = targetRow[context.colIndex];
      }
      if (deleteCaretCellId == null) return editor;
    }

    if (action is DeleteTableColumnAction) {
      final grid = context.grid;
      if (grid == null) return editor;
      if (grid.columnCount <= 1) {
        return _deleteWholeTable(editor, context.tableId, now);
      }

      if (context.spanned) {
        final caretCell = grid.cells
            .where((cell) => cell.cellId == context.cellId)
            .firstOrNull;
        if (caretCell == null) return editor;
        final targetGridCol = caretCell.gridCol < grid.columnCount - 1
            ? caretCell.gridCol + 1
            : caretCell.gridCol - 1;
        if (targetGridCol < 0 ||
            caretCell.gridRow < 0 ||
            caretCell.gridRow >= grid.occupancy.length) {
          return editor;
        }
        final row = grid.occupancy[caretCell.gridRow];
        if (targetGridCol >= row.length) return editor;
        deleteCaretCellId = row[targetGridCol];
      } else {
        final row = context.cellIdsByRow[context.rowIndex];
        if (context.colIndex < 0 || context.colIndex >= row.length) {
          return editor;
        }
        deleteCaretCellId = context.colIndex + 1 < row.length
            ? row[context.colIndex + 1]
            : context.colIndex > 0
                ? row[context.colIndex - 1]
                : null;
      }
      if (deleteCaretCellId == null) return editor;
    }

    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    // TS `handleMergeCells`: the selection's cell rectangle unless the action
    // names one explicitly.
    final mergeRange = action is! MergeCellsAction
        ? null
        : action.tableId == null
            ? resolveCellRange(editor.state, span)
            : CellRange(
                tableId: BlockId(action.tableId!),
                minRow: action.minRow,
                maxRow: action.maxRow,
                minCol: action.minCol,
                maxCol: action.maxCol,
              );
    final result = switch (action) {
      InsertTableRowAction(:final position) => context.spanned
          ? insertTableRowSpanAware(
              editor.state,
              context,
              position == 'above' ? RowPosition.above : RowPosition.below,
              productionAllocator)
          : insertTableRow(
                  editor.state,
                  context,
                  position == 'above' ? RowPosition.above : RowPosition.below,
                  productionAllocator)
              .result,
      InsertTableColumnAction(:final position) => context.spanned
          ? insertTableColumnSpanAware(
              editor.state,
              context,
              position == 'left' ? ColumnPosition.left : ColumnPosition.right,
              productionAllocator)
          : insertTableColumn(
              editor.state,
              context,
              position == 'left' ? ColumnPosition.left : ColumnPosition.right,
              productionAllocator),
      DeleteTableRowAction() => context.spanned
          ? deleteTableRowSpanAware(editor.state, context)
          : deleteTableRow(editor.state, context),
      DeleteTableColumnAction() => context.spanned
          ? deleteTableColumnSpanAware(editor.state, context)
          : deleteTableColumn(editor.state, context),
      DeleteTableAction() => deleteTableWithReplacement(
              editor.state, context.tableId, productionAllocator)
          .result,
      SplitCellAction() =>
        splitCell(editor.state, context, productionAllocator),
      MergeCellsAction() => mergeRange == null
          ? OperationResult(state: editor.state, dirtyIds: const {})
          : mergeCells(editor.state, mergeRange),
      _ => OperationResult(state: editor.state, dirtyIds: const {}),
    };
    if (identical(result.state, editor.state)) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }

    var selectionAfter = span;
    if (mergeRange != null) {
      // The caret collapses into the survivor's first paragraph.
      final survivor = buildTableGrid(editor.state, mergeRange.tableId)
          ?.cells
          .where((c) =>
              c.gridRow == mergeRange.minRow && c.gridCol == mergeRange.minCol)
          .firstOrNull;
      final caretId = survivor == null
          ? null
          : getBlock(result.state, survivor.cellId)?.firstChildId;
      if (caretId != null) {
        final cursor = Position(blockId: caretId, offset: 0);
        selectionAfter = Selection(anchor: cursor, focus: cursor);
      }
    }
    if (deleteCaretCellId != null) {
      final caretId = getBlock(result.state, deleteCaretCellId)?.firstChildId;
      if (caretId == null) {
        // Well-formed table operations always retain the computed target cell.
        // Keep the mutation/history coherent even if a malformed foreign tree
        // violates that invariant, instead of pointing into a deleted cell.
        final fallback = iterateLeafBlocksInDocumentOrder(result.state)
            .where((block) => block.inlineContent != null)
            .firstOrNull;
        if (fallback != null) {
          selectionAfter = Selection(
            anchor: Position(blockId: fallback.id, offset: 0),
            focus: Position(blockId: fallback.id, offset: 0),
          );
        }
      } else {
        selectionAfter = Selection(
          anchor: Position(blockId: caretId, offset: 0),
          focus: Position(blockId: caretId, offset: 0),
        );
      }
    }
    editor.history.commit(selectionAfter: selectionAfter);
    return EditorState(
      state: result.state,
      selection: selectionAfter,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is ApplyOperationAction) {
    editor.history.beginCapture(selectionBefore: span);
    final result = action.operation(editor.state);
    if (identical(result.state, editor.state)) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }
    var after = action.selectionAfter?.call(result.state) ?? span;
    if (resolveBlock(result.state, after.anchor.blockId) == null ||
        resolveBlock(result.state, after.focus.blockId) == null) {
      final root = getBlock(result.state, result.state.rootId);
      final first = root == null ? null : firstLeafBlock(result.state, root);
      if (first != null) {
        final caret = Position(blockId: first.id, offset: 0);
        after = Selection(anchor: caret, focus: caret);
      }
    }
    editor.history.commit(selectionAfter: after);
    return EditorState(
      state: result.state,
      selection: after,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is SetTableHeaderRowsAction) {
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result =
        setTableHeaderRows(editor.state, BlockId(action.tableId), action.count);
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is ReplaceMatchAction) {
    final match = action.match;
    final resolved = resolveBlock(editor.state, match.blockId);
    final inline = resolved?.block.inlineContent;
    if (inline == null ||
        match.start < 0 ||
        match.end < match.start ||
        match.end > inlineContentLength(inline)) return editor;
    final matchSpan = Span(
      anchor: Position(blockId: match.blockId, offset: match.start),
      focus: Position(blockId: match.blockId, offset: match.end),
    );
    final attrs = attrsAtOffset(inline, match.start);
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result =
        replaceRange(editor.state, matchSpan, action.replacement, attrs);
    if (identical(result.state, editor.state)) return editor;
    final cursor = Position(
        blockId: match.blockId,
        offset: match.start + action.replacement.length);
    final nextSelection = Selection(anchor: cursor, focus: cursor);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
        state: result.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: result.dirtyIds);
  }
  if (action is ReplaceAllAction) {
    if (action.matches.isEmpty) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final plan =
        planReplaceMatches(editor.state, action.matches, action.replacement);
    final result = applyReplaceAllPlan(editor.state, plan);
    if (identical(result.state, editor.state)) return editor;
    // TS `handleReplaceAll`: the start of the FIRST affected block's first
    // replacement — replacements are descending, so its LAST start — the
    // seam (where a removed bookmark's start marker was).
    final firstWrite = plan.blockWrites.firstOrNull;
    final first = action.matches.first;
    final cursor = firstWrite == null || firstWrite.starts.isEmpty
        ? Position(blockId: first.blockId, offset: first.start)
        : Position(blockId: firstWrite.blockId, offset: firstWrite.starts.last);
    final nextSelection = Selection(anchor: cursor, focus: cursor);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is SetTabStopsAction) {
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final normalized = [
      for (final stop in action.tabStops)
        TabStop(
          position:
              stop.position.isFinite && stop.position > 0 ? stop.position : 0,
          alignment: stop.alignment,
          leader: stop.leader,
        ),
    ]..sort((a, b) => a.position.compareTo(b.position));
    final result = mergeBlockAttrs(
        editor.state, BlockId(action.blockId), {'tabStops': normalized});
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertImageAction) {
    final block = getBlock(editor.state, span.focus.blockId);
    final parentId = block?.parentId;
    if (block == null || parentId == null) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final attrs = <String, dynamic>{'src': action.src};
    if (action.width != null) attrs['width'] = action.width;
    if (action.height != null) attrs['height'] = action.height;
    final result = insertBlock(
      editor.state,
      parentId,
      block.nextSiblingId,
      InsertBlockArgs(type: 'image', attrs: attrs),
      productionAllocator,
    );
    final imageId = getBlock(result.state, block.id)!.nextSiblingId;
    if (imageId == null) return editor;
    final image = getBlock(result.state, imageId)!;
    final paragraphResult = insertBlock(
      result.state,
      parentId,
      image.nextSiblingId,
      const InsertBlockArgs(
          type: 'paragraph', inlineContent: InlineContent.empty),
      productionAllocator,
    );
    final paragraphId = getBlock(paragraphResult.state, imageId)!.nextSiblingId;
    if (paragraphId == null) return editor;
    final nextSelection = Selection(
      anchor: Position(blockId: paragraphId, offset: 0),
      focus: Position(blockId: paragraphId, offset: 0),
    );
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: paragraphResult.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: {...result.dirtyIds, ...paragraphResult.dirtyIds},
    );
  }
  if (action is SetImageSizeAction ||
      action is SetImageWrapAction ||
      action is SetImageAltAction) {
    final blockId = switch (action) {
      SetImageSizeAction(:final blockId) => BlockId(blockId),
      SetImageWrapAction(:final blockId) => BlockId(blockId),
      SetImageAltAction(:final blockId) => BlockId(blockId),
      _ => span.focus.blockId,
    };
    final image = getBlock(editor.state, blockId);
    if (image == null || image.type != 'image') return editor;
    if (action is SetImageSizeAction &&
        (!action.width.isFinite ||
            !action.height.isFinite ||
            action.width <= 0 ||
            action.height <= 0)) {
      return editor;
    }
    if (action is SetImageWrapAction &&
        action.wrap != 'left' &&
        action.wrap != 'right' &&
        action.wrap != 'break') {
      return editor;
    }
    final attrs = switch (action) {
      SetImageSizeAction(:final width, :final height) => <String, dynamic>{
          'width': width,
          'height': height
        },
      SetImageWrapAction(:final wrap) => <String, dynamic>{
          'wrap': wrap == 'break' ? null : wrap
        },
      SetImageAltAction(:final alt) => <String, dynamic>{'alt': alt},
      _ => const <String, dynamic>{},
    };
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = mergeBlockAttrs(editor.state, blockId, attrs);
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertTextBoxAction || action is InsertShapeAction) {
    final block = getBlock(editor.state, span.focus.blockId);
    final parentId = block?.parentId;
    if (block == null || parentId == null) return editor;

    final shapeKind = action is InsertShapeAction ? action.shapeKind : null;
    final defaults = shapeKind == null
        ? DrawingProperties.textBoxDefaults
        : DrawingProperties.defaultsFor(shapeKind);
    final properties = _drawingPropertiesFromInsertAction(action, defaults);
    if (properties == null) return editor;
    final acceptsText = shapeKind != DrawingShapeKind.line;
    final requestedText = switch (action) {
      InsertTextBoxAction(:final text) => text,
      InsertShapeAction(:final text) => text,
      _ => '',
    };
    final text = acceptsText ? requestedText : '';
    final attrs = <String, dynamic>{
      ...properties.toJson(),
      if (shapeKind != null) 'shapeKind': shapeKind.value,
    };

    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = insertBlock(
      editor.state,
      parentId,
      block.nextSiblingId,
      InsertBlockArgs(
        type: shapeKind == null ? 'text-box' : 'shape',
        attrs: attrs,
        inlineContent: text.isEmpty
            ? InlineContent.empty
            : InlineContent(<InlineItem>[TextItem(text: text)]),
      ),
      productionAllocator,
    );
    final drawingId = getBlock(result.state, block.id)!.nextSiblingId;
    if (drawingId == null) return editor;
    final drawing = getBlock(result.state, drawingId)!;
    // Preserve a normal text insertion point after a drawing. Text-bearing
    // drawings are still selected internally so their label can be edited
    // immediately; lines select this following paragraph instead.
    final paragraphResult = insertBlock(
      result.state,
      parentId,
      drawing.nextSiblingId,
      const InsertBlockArgs(
        type: 'paragraph',
        inlineContent: InlineContent.empty,
      ),
      productionAllocator,
    );
    final paragraphId =
        getBlock(paragraphResult.state, drawingId)!.nextSiblingId;
    if (paragraphId == null) return editor;
    final next = acceptsText
        ? Position(blockId: drawingId, offset: text.length)
        : Position(blockId: paragraphId, offset: 0);
    final nextSelection = Selection(anchor: next, focus: next);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: paragraphResult.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: {...result.dirtyIds, ...paragraphResult.dirtyIds},
    );
  }
  if (action is UpdateDrawingAction) {
    final blockId = BlockId(action.blockId);
    final drawing = getBlock(editor.state, blockId);
    if (drawing == null ||
        (drawing.type != 'text-box' && drawing.type != 'shape')) {
      return editor;
    }
    final shapeKind = drawing.type == 'shape'
        ? DrawingShapeKind.fromValue(drawing.attrs['shapeKind']) ??
            DrawingShapeKind.rectangle
        : null;
    final acceptsText = shapeKind != DrawingShapeKind.line;
    if (!acceptsText && action.text != null) return editor;
    final defaults = shapeKind == null
        ? DrawingProperties.textBoxDefaults
        : DrawingProperties.defaultsFor(shapeKind);
    final existing = DrawingProperties.fromAttrs(
      drawing.attrs,
      fallback: defaults,
    );
    final properties = _drawingPropertiesFromUpdateAction(action, existing);
    if (properties == null) return editor;
    final nextAttrs = <String, dynamic>{
      ...drawing.attrs,
      ...properties.toJson(),
    };
    final replacementText = action.text;
    final textChanges = replacementText != null &&
        !_isPlainDrawingText(drawing.inlineContent!, replacementText);
    final attrsChange = !attrsEqual(drawing.attrs, nextAttrs);
    if (!attrsChange && !textChanges) return editor;

    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = applyOperation(editor.state, (doc) {
      final map = doc.getBlockMap(blockId.value);
      if (map == null) return;
      if (attrsChange) map[BlockFields.attrs] = nextAttrs;
      if (textChanges) {
        map[BlockFields.inlineContent] = replacementText.isEmpty
            ? InlineContent.empty
            : InlineContent(<InlineItem>[TextItem(text: replacementText)]);
      }
      doc.markDirty(blockId.value);
    });
    final selection = textChanges && span.focus.blockId == blockId
        ? Selection(
            anchor: Position(blockId: blockId, offset: replacementText.length),
            focus: Position(blockId: blockId, offset: replacementText.length),
          )
        : span;
    editor.history.commit(selectionAfter: selection);
    return EditorState(
      state: result.state,
      selection: selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertHorizontalLineAction ||
      action is InsertTableOfContentsAction) {
    final block = getBlock(editor.state, span.focus.blockId);
    final parentId = block?.parentId;
    if (block == null || parentId == null) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final type = action is InsertHorizontalLineAction
        ? 'horizontal-line'
        : 'table-of-contents';
    final attrs = action is InsertTableOfContentsAction
        ? <String, dynamic>{
            'levels': [1, 2, 3, 4, 5, 6],
            'leader': 'dot',
            'showPageNumbers': true,
            'indentStep': 18.0,
          }
        : const <String, dynamic>{};
    final result = insertBlock(
      editor.state,
      parentId,
      block.nextSiblingId,
      InsertBlockArgs(type: type, attrs: attrs),
      productionAllocator,
    );
    final atomicId = getBlock(result.state, block.id)!.nextSiblingId;
    if (atomicId == null) return editor;
    final atomic = getBlock(result.state, atomicId)!;
    final paragraphResult = insertBlock(
      result.state,
      parentId,
      atomic.nextSiblingId,
      const InsertBlockArgs(
          type: 'paragraph', inlineContent: InlineContent.empty),
      productionAllocator,
    );
    final paragraphId =
        getBlock(paragraphResult.state, atomicId)!.nextSiblingId;
    if (paragraphId == null) return editor;
    final nextSelection = Selection(
      anchor: Position(blockId: paragraphId, offset: 0),
      focus: Position(blockId: paragraphId, offset: 0),
    );
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: paragraphResult.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: {...result.dirtyIds, ...paragraphResult.dirtyIds},
    );
  }
  if (action is SectionBreakAction || action is MergeSectionAction) {
    if (action is SectionBreakAction) {
      // A caret outside the main tree (a header / footnote body): no-op.
      final focusBlock = getBlock(editor.state, span.focus.blockId);
      if (focusBlock == null ||
          !ancestorChain(editor.state, focusBlock)
              .any((b) => b.id == editor.state.rootId)) {
        return editor;
      }
    }
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    if (action is SectionBreakAction) {
      // Suggesting mode: a tracked section-break insertion (the key on the
      // new section-end ¶).
      final suggesting = config.suggestingAuthor != null &&
          selectionContextOf(editor.state, span.focus.blockId) != null;
      final split = suggesting
          ? applySectionBreakAsSuggestion(
              editor.state,
              span.focus,
              productionAllocator,
              SuggestionMintInput(
                id: SuggestionId(
                    'section-$now-${editor.state.doc.suggestions.length}'),
                author: config.suggestingAuthor!,
                createdAt: now,
                order: nextSuggestionOrder(),
              ),
            )
          : applySectionBreak(editor.state, span.focus, productionAllocator);
      if (identical(split.result.state, editor.state)) return editor;
      final next = Position(blockId: split.newCursorBlockId, offset: 0);
      editor.history
          .commit(selectionAfter: Selection(anchor: next, focus: next));
      return EditorState(
        state: split.result.state,
        selection: Selection(anchor: next, focus: next),
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: split.result.dirtyIds,
      );
    }
    // Merge the section with the previous one: delete the break that ends
    // the previous section (the content joins [sectionId], which keeps its
    // id and attrs).
    final target = getBlock(
        editor.state, BlockId((action as MergeSectionAction).sectionId));
    final previousId = target == null ||
            target.type != 'section' ||
            target.parentId != editor.state.rootId
        ? null
        : target.prevSiblingId;
    if (previousId == null) return editor;
    // Read BEFORE the op mutates the shared document: a caret in the
    // paragraph merged away goes to the seam in its survivor.
    final rebase = _ResolveRebase(editor.state);
    final result = deleteSectionBreak(editor.state, previousId);
    if (identical(result.state, editor.state)) return editor;
    final rebased = _rebasedSelection(span, rebase, result.state);
    editor.history.commit(selectionAfter: rebased);
    return EditorState(
      state: result.state,
      selection: rebased,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is ToggleSectionLandscapeAction ||
      action is SetSectionColumnsAction ||
      action is SetActivePageMarginsAction ||
      action is SetActivePageSizeAction) {
    if (action is SetSectionColumnsAction &&
        (action.columnCount < 1 ||
            (action.columnGap != null &&
                (!action.columnGap!.isFinite || action.columnGap! < 0)))) {
      return editor;
    }
    final normalizedMargins = action is SetActivePageMarginsAction
        ? _normalizePageMargins(action.pageMargins)
        : null;
    if (action is SetActivePageMarginsAction && normalizedMargins == null) {
      return editor;
    }
    final inlineSize =
        action is SetActivePageSizeAction ? action.inlineSize.toDouble() : null;
    final blockSize =
        action is SetActivePageSizeAction ? action.blockSize.toDouble() : null;
    if (action is SetActivePageSizeAction &&
        (!inlineSize!.isFinite ||
            !blockSize!.isFinite ||
            inlineSize <= 0 ||
            blockSize <= 0)) {
      return editor;
    }
    final current = getBlock(editor.state, span.focus.blockId);
    if (current == null) return editor;
    final sections = ancestorChain(editor.state, current)
        .where((block) => block.type == 'section')
        .toList();
    final section = sections.isEmpty ? null : sections.first;
    if (action is ToggleSectionLandscapeAction &&
        (config.pageConfig == null || section == null)) return editor;
    final target = section ?? getBlock(editor.state, editor.state.rootId);
    if (target == null) return editor;
    if (action is SetActivePageMarginsAction &&
        !_pageMarginsFitPage(normalizedMargins!, config.pageConfig, target)) {
      return editor;
    }
    if (action is SetActivePageSizeAction &&
        !_pageSizeFitsMargins(
          editor.state,
          target,
          inlineSize!,
          blockSize!,
          config.pageConfig,
        )) {
      return editor;
    }
    final attrs = <String, dynamic>{};
    if (action is SetSectionColumnsAction) {
      attrs['columnCount'] = action.columnCount;
      if (action.columnGap != null) attrs['columnGap'] = action.columnGap;
      if (action.columnRule != null) attrs['columnRule'] = action.columnRule;
    } else if (action is SetActivePageMarginsAction) {
      attrs['pageMargins'] = normalizedMargins;
    } else if (action is SetActivePageSizeAction) {
      attrs['pageInlineSize'] = inlineSize;
      attrs['pageBlockSize'] = blockSize;
    } else {
      final landscape = target.attrs['pageInlineSize'];
      if (landscape is num) {
        attrs['pageInlineSize'] = null;
        attrs['pageBlockSize'] = null;
      } else {
        final page = config.pageConfig!;
        attrs['pageInlineSize'] = page.height;
        attrs['pageBlockSize'] = page.width;
      }
    }
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = mergeBlockAttrs(editor.state, target.id, attrs);
    if (identical(result.state, editor.state)) return editor;
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is SetFootnotePolicyAction) {
    final attrs = <String, dynamic>{};
    const resets = {'continuous', 'restart-per-section', 'restart-per-page'};
    const formats = {
      'decimal',
      'lower-roman',
      'upper-roman',
      'lower-alpha',
      'upper-alpha',
      'symbol'
    };
    if (resets.contains(action.reset)) {
      attrs['footnoteNumberingReset'] = action.reset;
    }
    if (formats.contains(action.format)) {
      attrs['footnoteNumberingFormat'] = action.format;
    }
    if (attrs.isEmpty) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = mergeBlockAttrs(editor.state, editor.state.rootId, attrs);
    if (identical(result.state, editor.state)) return editor;
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is InsertHeaderAction || action is InsertFooterAction) {
    final current = resolveBlock(editor.state, span.focus.blockId)?.block;
    if (current == null) return editor;
    final mainCurrent = getBlock(editor.state, current.id);
    // TS `insertHeaderFooter`: a caret outside the main body (a header /
    // footnote body) has no active section — no-op.
    if (mainCurrent == null) return editor;
    final section = ancestorChain(editor.state, mainCurrent).firstWhere(
        (block) => block.type == 'section',
        orElse: () => getBlock(editor.state, editor.state.rootId)!);
    final region = action is InsertHeaderAction ? 'header' : 'footer';
    final attrKey = region == 'header' ? 'headerBlockId' : 'footerBlockId';
    final existingId = section.attrs[attrKey];
    if (existingId is String) {
      final existing = getTemplateContent(editor.state, BlockId(existingId));
      if (existing != null) {
        final caretId = existing.firstChildId ?? BlockId(existingId);
        final cursor = Position(blockId: caretId, offset: 0);
        return EditorState(
          state: editor.state,
          selection: Selection(anchor: cursor, focus: cursor),
          history: editor.history,
          containerWidth: editor.containerWidth,
          lastDirtyIds: editor.lastDirtyIds,
        );
      }
    }
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = insertTemplateBody(
      editor.state,
      InsertTemplateBodyArgs(region: region, sectionBlockId: section.id),
      productionAllocator,
    );
    final nextSelection = Selection(
      anchor: Position(blockId: result.firstParagraphId, offset: 0),
      focus: Position(blockId: result.firstParagraphId, offset: 0),
    );
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds.map(BlockId.new).toSet(),
    );
  }
  if (action is SetTextAlignAction ||
      action is SetLineSpacingAction ||
      action is SetParagraphSpacingAction ||
      action is SetParagraphIndentsAction ||
      action is IndentAction ||
      action is OutdentAction ||
      action is ListIndentAction ||
      action is ListOutdentAction) {
    if (action is SetTextAlignAction &&
        !{
          'start',
          'end',
          'left',
          'right',
          'center',
          'justify',
        }.contains(action.align)) {
      return editor;
    }
    if (action is SetLineSpacingAction &&
        (!action.spacing.isFinite || action.spacing <= 0)) {
      return editor;
    }
    if (action is SetParagraphSpacingAction &&
        (action.edge != 'before' && action.edge != 'after')) {
      return editor;
    }
    if (action is SetParagraphIndentsAction &&
        ((action.inlineStart != null &&
                (!action.inlineStart!.isFinite || action.inlineStart! < 0)) ||
            (action.inlineEnd != null &&
                (!action.inlineEnd!.isFinite || action.inlineEnd! < 0)) ||
            (action.firstLine != null && !action.firstLine!.isFinite))) {
      return editor;
    }
    final targets = <Block>[];
    if (span.anchor == span.focus) {
      final block = getBlock(editor.state, span.focus.blockId);
      if (block != null && block.inlineContent != null) targets.add(block);
    } else {
      targets.addAll(iterateBlocksInSpan(editor.state, span)
          .where((block) => block.inlineContent != null));
    }
    if (targets.isEmpty) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    var nextState = editor.state;
    final dirtyIds = <BlockId>{};
    for (final target in targets) {
      final block = getBlock(nextState, target.id);
      if (block == null) continue;
      final attrs = Map<String, dynamic>.of(block.attrs);
      if (action is SetTextAlignAction) {
        const allowed = {
          'start',
          'end',
          'left',
          'right',
          'center',
          'justify',
        };
        if (!allowed.contains(action.align)) continue;
        attrs['textAlign'] = action.align;
      } else if (action is SetLineSpacingAction) {
        if (action.spacing.isFinite && action.spacing > 0) {
          attrs['lineHeight'] = action.spacing;
        }
      } else if (action is SetParagraphSpacingAction) {
        if (action.edge != 'before' && action.edge != 'after') continue;
        final key =
            action.edge == 'before' ? 'marginBlockStart' : 'marginBlockEnd';
        if (action.value == null ||
            !action.value!.isFinite ||
            action.value! < 0) {
          attrs.remove(key);
        } else {
          attrs[key] = action.value;
        }
      } else if (action is SetParagraphIndentsAction) {
        _setParagraphIndentAttr(attrs, 'marginInlineStart', action.inlineStart);
        _setParagraphIndentAttr(attrs, 'marginInlineEnd', action.inlineEnd);
        _setParagraphIndentAttr(attrs, 'textIndent', action.firstLine,
            allowNegative: true);
      } else if (action is IndentAction || action is OutdentAction) {
        if (block.type == 'list-item') continue;
        final current = (attrs['marginInlineStart'] as num?)?.toDouble() ?? 0;
        final delta = action is IndentAction ? 48.0 : -48.0;
        // TS `shiftIndent`: INDENT caps at containerWidth -
        // MIN_INDENT_CONTENT_WIDTH but never reduces a block already past
        // the cap; OUTDENT clamps at 0. An unknown width means no cap.
        final width = editor.containerWidth;
        final maxIndent =
            width > 0 ? math.max(0.0, width - 96) : double.infinity;
        final next = delta > 0
            ? math.min(current + delta, math.max(current, maxIndent))
            : math.max(0.0, current + delta);
        if (next == 0) {
          attrs.remove('marginInlineStart');
        } else {
          attrs['marginInlineStart'] = next;
        }
      } else {
        if (block.type != 'list-item') continue;
        final current = (attrs['listLevel'] as num?)?.toInt() ?? 0;
        final delta = action is ListIndentAction ? 1 : -1;
        final next = (current + delta).clamp(0, 8);
        if (next == 0) {
          attrs.remove('listLevel');
        } else {
          attrs['listLevel'] = next;
        }
      }
      final result = setBlockAttrs(nextState, block.id, attrs);
      nextState = result.state;
      dirtyIds.addAll(result.dirtyIds);
    }
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: nextState,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: dirtyIds,
    );
  }
  if (action is ToggleStyleAction ||
      action is ClearFormattingAction ||
      action is SetLinkAction ||
      action is SetTextColorAction ||
      action is SetHighlightAction ||
      action is SetFontSizeAction ||
      action is SetFontFamilyAction ||
      action is SetTextTransformAction ||
      action is ToggleVerticalAlignAction ||
      action is SetCharacterFormatAction) {
    final attrs = switch (action) {
      // Toggle ON writes `true`; toggle OFF REMOVES the attr (`null` in a
      // merge), never `false` (port of `toggle-style.ts`).
      ToggleStyleAction(:final style) => <String, dynamic>{
          style: (isCollapsed(span)
                  ? getTypingAttrsFor(
                          editor.state, span, editor.storedAttrs)[style] ==
                      true
                  : _selectionHasStyle(editor.state, span, style))
              ? null
              : true,
        },
      ClearFormattingAction() => <String, dynamic>{
          for (final key in _formattingKeys) key: null,
        },
      // Empty strings / non-positive sizes / `none` normalize to a REMOVAL
      // (port of `set-text-color.ts` & co.: not meaningful values).
      SetLinkAction(:final url) => <String, dynamic>{
          'link': url == null || url.isEmpty ? null : url
        },
      SetTextColorAction(:final color) => <String, dynamic>{
          'color': color == null || color.isEmpty ? null : color
        },
      SetHighlightAction(:final color) => <String, dynamic>{
          'highlight': color == null || color.isEmpty ? null : color
        },
      SetFontSizeAction(:final size) => <String, dynamic>{
          'fontSize': size == null || size <= 0 ? null : size
        },
      SetFontFamilyAction(:final family) => <String, dynamic>{
          'fontFamily': family == null || family.isEmpty ? null : family
        },
      SetTextTransformAction(:final value) => <String, dynamic>{
          'textTransform': value == 'none' ? null : value
        },
      ToggleVerticalAlignAction(:final value) =>
        toggleVerticalAlignAttrs(editor, value),
      SetCharacterFormatAction(:final attrs) => attrs,
      _ => const <String, dynamic>{},
    };
    if (isCollapsed(span)) {
      // A URL needs text to target: setting a link on a caret is a no-op
      // (only REMOVING it reaches the typing attrs — `set-link.ts`).
      if (action is SetLinkAction && attrs['link'] != null) return editor;
      final nextStored = mergeAttrs(
        getTypingAttrsFor(editor.state, span, editor.storedAttrs),
        attrs,
      );
      // DART (Word): in an EMPTY paragraph the command also formats its ¶
      // mark (`markAttrs`), so the empty line, its list marker and the next
      // typed text all take it (one undoable edit; not while suggesting).
      final markTarget = config.suggestingAuthor == null
          ? emptyParagraphMarkTarget(editor.state, span.focus, attrs)
          : null;
      OperationResult? markWrite;
      if (markTarget != null) {
        editor.history.beginCoalescedCapture(
            selectionBefore: span, coalesceKey: 'command', timestampMs: now);
        markWrite = writeParagraphMarkAttrs(editor.state, markTarget, attrs);
        editor.history.commit(selectionAfter: span);
      }
      return EditorState(
        state: markWrite?.state ?? editor.state,
        selection: editor.selection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: markWrite?.dirtyIds,
        lastChange: markWrite == null ? editor.lastChange : null,
        storedAttrs: nextStored,
        activeTrigger: editor.activeTrigger,
        lastProposal: editor.lastProposal,
        caretPageHint: editor.caretPageHint,
      );
    }
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = _applyAttrsOrSuggest(editor.state, span, attrs, config, now);
    editor.history.commit(selectionAfter: editor.selection);
    return EditorState(
      state: result.state,
      selection: editor.selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is ApplyFormattingAction) {
    editor.history.beginCoalescedCapture(
        selectionBefore: action.span, coalesceKey: 'command', timestampMs: now);
    final result = _applyAttrsOrSuggest(
        editor.state, action.span, action.attrs, config, now);
    editor.history.commit(selectionAfter: editor.selection);
    return EditorState(
      state: result.state,
      selection: editor.selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is SetBlockTypeAction) {
    // TS `handleSetBlockType`: retype the focus LEAF; re-applying its own
    // type toggles it back to a paragraph. The attrs are REPLACED with the
    // action's properties ({} on the toggle back).
    final targetId = span.focus.blockId;
    final target = getBlock(editor.state, targetId);
    if (target == null) return editor;
    final same = target.type == action.blockType;
    final newType = same ? 'paragraph' : action.blockType;
    final newAttrs = same ? const <String, dynamic>{} : action.properties;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final typed = setBlockType(
      editor.state,
      targetId,
      newType,
      config.componentRegistry ?? createDefaultComponentRegistry(),
    );
    final attrsResult = setBlockAttrs(typed.state, targetId, newAttrs);
    if (identical(attrsResult.state, editor.state)) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: attrsResult.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: {...typed.dirtyIds, ...attrsResult.dirtyIds},
    );
  }
  if (action is SetHeadingLevelAction) {
    // Headings are semantic block styles, not arbitrary type casts. Keep the
    // command safe for object/table selections, malformed documents and hosts
    // that deliberately omit the heading component from their schema.
    if (action.level < 1 || action.level > 6) return editor;
    final resolved = resolveBlock(editor.state, span.focus.blockId);
    final current = resolved?.block;
    if (current == null ||
        current.inlineContent == null ||
        !{'paragraph', 'list-item', 'heading'}.contains(current.type)) {
      return editor;
    }
    final registry =
        config.componentRegistry ?? createDefaultComponentRegistry();
    if (registry.getBlockKind(current.type) != Kind.inlineBearingLeaf ||
        registry.getBlockKind('heading') != Kind.inlineBearingLeaf) {
      return editor;
    }

    // Retain direct paragraph/layout formatting (alignment, spacing, indents,
    // tabs, language and page breaks), but never carry list bookkeeping into
    // a semantic heading. Keeping a dangling listId would also make DOM and
    // accessibility list grouping ambiguous after the type conversion.
    final attrs = Map<String, dynamic>.of(current.attrs);
    if (current.type == 'list-item') {
      attrs
        ..remove('listId')
        ..remove('listLevel')
        ..remove('listCounterOverride')
        ..remove('listType');
    }
    attrs['level'] = action.level;
    if (current.type == 'heading' && attrsEqual(current.attrs, attrs)) {
      return editor;
    }

    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final typed = current.type == 'heading'
        ? OperationResult(state: editor.state, dirtyIds: const {})
        : setBlockType(editor.state, current.id, 'heading', registry);
    final result = setBlockAttrs(typed.state, current.id, attrs);
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: {...typed.dirtyIds, ...result.dirtyIds},
    );
  }
  if (action is ToggleListAction) {
    return _reduceToggleList(editor, action, span, config, now);
  }
  if (action is SetListTypeAction) {
    // TS `handleSetListType`: rewrite the def of every list the selection
    // touches, skipping lists already of the requested type.
    final ids = <String>{};
    void addFrom(Block? b) {
      if (b != null && b.type == 'list-item') {
        final v = b.attrs['listId'];
        if (v is String) ids.add(v);
      }
    }

    if (span.anchor == span.focus) {
      addFrom(getBlock(editor.state, span.focus.blockId));
    } else {
      for (final b in iterateBlocksInSpan(editor.state, span)) {
        addFrom(b);
      }
    }
    if (ids.isEmpty) return editor;
    final defs = getListDefsForDocument(editor.state);
    final todo = [
      for (final id in ids)
        if (defs[id] == null || classifyListDef(defs[id]!) != action.listType)
          id
    ];
    if (todo.isEmpty) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    var next = editor.state;
    final dirty = <BlockId>{};
    for (final id in todo) {
      final r = setListType(next, id,
          action.listType == 'ordered' ? ListType.ordered : ListType.unordered);
      next = r.state;
      dirty.addAll(r.dirtyIds);
    }
    editor.history.commit(selectionAfter: span);
    return EditorState(
      state: next,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: dirty,
    );
  }
  if (action is SetListRestartAction) {
    // TS `handleSetListRestart`: the focus list-item's override (null clears).
    final block = getBlock(editor.state, span.focus.blockId);
    if (block == null || block.type != 'list-item') return editor;
    if (block.attrs['listCounterOverride'] == action.value) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = setListRestart(editor.state, block.id, action.value);
    editor.history.commit(selectionAfter: span);
    if (identical(result.state, editor.state)) return editor;
    return EditorState(
      state: result.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is DeleteRangeAction) {
    // Port of `delete-range.ts`: DELETE_RANGE is public (any caller may pass
    // an arbitrary span), so the span is NORMALIZED (and grown over any atomic
    // mark it only partly covers) and the caret collapses to its
    // document-order start whatever the anchor/focus direction. Suggesting
    // mode SOFT-deletes (struck text stays; caret at the clipped start);
    // direct mode lands in the seam the delete leaves.
    final state = editor.state;
    final norm = expandSpanOverAtomicMarks(state, action.span);
    if (isCollapsed(norm)) return editor;
    final suggesting = config.suggestingAuthor != null &&
        selectionContextOf(state, spanStart(state, norm).blockId) != null;
    final planned = suggesting
        ? clipSpanToText(state, norm).anchor
        : _expandedSpanCollapsePoint(state, norm) ?? spanStart(state, norm);
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result = _deleteRangeOrSuggest(state, norm, config, now);
    if (identical(result.state, state)) return editor;
    final collapsed = _liveCaret(state, result.state, planned);
    editor.history
        .commit(selectionAfter: Selection(anchor: collapsed, focus: collapsed));
    return EditorState(
        state: result.state,
        selection: Selection(anchor: collapsed, focus: collapsed),
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: result.dirtyIds);
  }
  if (action is PasteAction) {
    return _reducePasteAction(editor, action, config, now);
  }
  if (action is InsertTextAction) {
    final text = action.text;
    // Where the text goes: the caret; over an expanded span the document-order
    // START (suggesting: the struck text follows the insert) or the seam the
    // direct delete leaves in the surviving block — a backward (anchor after
    // focus) or cross-block span inserts at the same place as a forward one.
    // An undeletable (cross-context / cross-parent) span is refused.
    final Position target;
    if (isCollapsed(span)) {
      target = span.anchor;
    } else {
      final seam = _expandedSpanCollapsePoint(editor.state, span);
      if (seam == null) return editor;
      // Suggesting: the strike's seam — the span's text start, or where a
      // removed bookmark's start marker just before it was.
      target = config.suggestingAuthor == null
          ? seam
          : suggestedReplacementSeam(
              editor.state, span, config.suggestingAuthor!);
    }
    final typingAttrs =
        getTypingAttrsFor(editor.state, span, editor.storedAttrs);
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'insert', timestampMs: now);
    var nextState = editor.state;
    var dirty = <BlockId>{};
    final suggestionId = config.suggestingAuthor == null
        ? null
        : SuggestionId('text-$now-${editor.state.doc.suggestions.length}');
    if (suggestionId != null) {
      final input = SuggestionMintInput(
        id: suggestionId,
        author: config.suggestingAuthor!,
        createdAt: now,
      );
      final suggested = isCollapsed(span)
          ? mintInsertion(editor.state, span.focus, text, typingAttrs, input)
          : replaceWithSuggestion(
              editor.state,
              span,
              text,
              typingAttrs,
              ReplaceSuggestionInput(
                deletionId: SuggestionId(
                    'text-del-$now-${editor.state.doc.suggestions.length}'),
                insertionId: suggestionId,
                author: input.author,
                createdAt: input.createdAt,
              ));
      nextState = suggested.state;
      dirty.addAll(suggested.dirtyIds);
    } else if (!isCollapsed(span)) {
      final deleted = deleteRange(nextState, span);
      nextState = deleted.state;
      dirty.addAll(deleted.dirtyIds);
    }
    final inserted = suggestionId == null
        ? insertText(nextState, target, text, typingAttrs)
        : OperationResult(state: nextState, dirtyIds: const {});
    dirty.addAll(inserted.dirtyIds);
    final caret =
        Position(blockId: target.blockId, offset: target.offset + text.length);
    final nextSelection = Selection(anchor: caret, focus: caret);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
        state: inserted.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: dirty);
  }
  if (action is DeleteBackwardAction || action is DeleteForwardAction) {
    final backward = action is DeleteBackwardAction;
    final caret = span.focus;
    // Deletable-span guard (cross-context / cross-parent spans are refused).
    if (!isCollapsed(span) &&
        _expandedSpanCollapsePoint(editor.state, span) == null) {
      return editor;
    }
    // Backspace at the START of a list-item (Google Docs), in BOTH modes: a
    // nested item outdents one level, a top-level item drops its list
    // formatting — rather than merging into the previous block.
    if (backward && isCollapsed(span)) {
      final item = resolveBlock(editor.state, caret.blockId)?.block;
      if (item != null &&
          item.type == 'list-item' &&
          item.inlineContent != null &&
          (caret.offset == 0 ||
              moveByCharacter(editor.state, caret, 'backward').blockId !=
                  caret.blockId)) {
        return _listExit(editor, span, item, config, now);
      }
    }
    final current = getBlock(editor.state, caret.blockId);
    final atomicTypes = {'image', 'horizontal-line', 'table-of-contents'};
    if (current != null && current.inlineContent != null) {
      final atStart = caret.offset == 0;
      final currentLen = inlineContentLength(current.inlineContent!);
      final atEnd = caret.offset == currentLen;
      // Delete in an EMPTY paragraph before an object removes the paragraph
      // and selects the object instead (`delete-forward.ts`), so the atomic
      // unit delete only runs for a NON-empty one.
      final adjacentId = action is DeleteBackwardAction && atStart
          ? current.prevSiblingId
          : action is DeleteForwardAction && atEnd && currentLen > 0
              ? current.nextSiblingId
              : null;
      final adjacent =
          adjacentId == null ? null : getBlock(editor.state, adjacentId);
      if (adjacent != null && atomicTypes.contains(adjacent.type)) {
        editor.history.beginCoalescedCapture(
            selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
        final removed = removeBlock(editor.state, adjacent.id);
        if (identical(removed.state, editor.state)) return editor;
        final nextSelection = Selection(anchor: caret, focus: caret);
        editor.history.commit(selectionAfter: nextSelection);
        return EditorState(
            state: removed.state,
            selection: nextSelection,
            history: editor.history,
            containerWidth: editor.containerWidth,
            lastDirtyIds: removed.dirtyIds);
      }
    }
    final target = action is DeleteBackwardAction
        ? moveByCharacter(editor.state, caret, 'backward')
        : moveByCharacter(editor.state, caret, 'forward');
    // At a paragraph boundary: in suggesting mode a tracked deletion of the ¶
    // (Word's tracked ¶ deletion) instead of really merging; in direct mode
    // the section-break / object rules (a plain same-parent merge falls
    // through to the range delete below).
    if (isCollapsed(span)) {
      final boundary = config.suggestingAuthor != null
          ? _reduceSuggestedMarkDeletion(
              editor, span, backward, target, config, now)
          : _reduceDirectBoundaryDelete(
              editor, span, backward, target, config, now);
      if (boundary != null) return boundary;
    }
    final adjacentRange = action is DeleteBackwardAction
        ? Span(anchor: target, focus: caret)
        : Span(anchor: caret, focus: target);
    // Mid-block: a character of an atomic mark deletes the whole mark
    // (`delete-backward.ts` / `delete-forward.ts` expandSpanOverAtomicMarks).
    final range = !isCollapsed(span)
        ? span
        : target.blockId == caret.blockId
            ? expandSpanOverAtomicMarks(editor.state, adjacentRange)
            : adjacentRange;
    if (range.anchor.blockId == range.focus.blockId &&
        range.anchor.offset == range.focus.offset) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
    // A direct delete collapses to the seam (a cross-block delete keeps the
    // END block: Backspace at (N, 0) / Delete at (P, len) leave the caret at
    // (N, len(P)) — port of `mergeAdjacentBlocks`' survivor R).
    final suggesting = _isSuggestingDelete(editor.state, range, config);
    final seam = suggesting ? null : deleteRangeSeam(editor.state, range);
    final result = _deleteRangeOrSuggest(editor.state, range, config, now);
    // A soft-delete leaves the struck text in place: Backspace lands at its
    // start, Delete PAST it (so a repeated Delete strikes the next char); an
    // expanded span collapses to the edge of its text (a covered object stays
    // — `clipSpanToText`).
    final Position softCaret;
    if (isCollapsed(span)) {
      softCaret = suggesting && action is DeleteForwardAction
          ? range.focus
          : range.anchor;
    } else if (suggesting) {
      final text = clipSpanToText(editor.state, range);
      softCaret = action is DeleteBackwardAction ? text.anchor : text.focus;
    } else {
      softCaret = action is DeleteBackwardAction ? range.anchor : range.focus;
    }
    if (identical(result.state, editor.state)) {
      // Suggesting mode over an already-struck character / selection (any
      // author): nothing is written; the caret moves across it, no history
      // entry (`delete-backward.ts` / `delete-forward.ts`).
      if (!suggesting) return editor;
      final moved = softCaret;
      return EditorState(
        state: editor.state,
        selection: Selection(anchor: moved, focus: moved),
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastChange: editor.lastChange,
      );
    }
    final collapse = _liveCaret(editor.state, result.state, seam ?? softCaret);
    final nextSelection = Selection(anchor: collapse, focus: collapse);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is DeleteWordAction) {
    final caret = span.focus;
    if (!isCollapsed(span) &&
        _expandedSpanCollapsePoint(editor.state, span) == null) {
      return editor;
    }
    final target = moveByWord(editor.state, caret, action.direction);
    // A cross-block word step is a no-op (upstream: the ¶ is deleted by
    // Backspace / Delete, never by a word delete).
    if (isCollapsed(span) && target.blockId != caret.blockId) return editor;
    // A word step that ends inside an atomic mark deletes the whole mark
    // (`delete-word.ts` expandSpanOverAtomicMarks).
    final range = isCollapsed(span)
        ? expandSpanOverAtomicMarks(
            editor.state,
            action.direction == 'backward'
                ? Span(anchor: target, focus: caret)
                : Span(anchor: caret, focus: target))
        : span;
    if (range.anchor.blockId == range.focus.blockId &&
        range.anchor.offset == range.focus.offset) return editor;
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'delete', timestampMs: now);
    final suggesting = _isSuggestingDelete(editor.state, range, config);
    final seam = suggesting ? null : deleteRangeSeam(editor.state, range);
    final result = _deleteRangeOrSuggest(editor.state, range, config, now);
    if (identical(result.state, editor.state)) return editor;
    final collapse = _liveCaret(
      editor.state,
      result.state,
      seam ??
          (suggesting && action.direction == 'forward'
              ? range.focus
              : range.anchor),
    );
    final nextSelection = Selection(anchor: collapse, focus: collapse);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  if (action is SplitNodeAction || action is PageBreakAction) {
    return _reduceSplitNode(
        editor, span, action is PageBreakAction, config, now);
  }
  return editor;
}

/// Enter (SPLIT_NODE) / PAGE_BREAK (port of `split-node.ts`).
///
/// A structural split is only defined for a text-bearing leaf. An expanded
/// selection is first deleted — really (direct mode: the split then happens
/// at the seam) or as a tracked suggestion (suggesting mode: the selection is
/// struck, its inner ¶s keyed, and a suggested ¶ is inserted at the selection
/// END, so accepting gives exactly the direct delete-then-split result).
/// Enter at the end of a block whose component declares a
/// `splitFollowOnType` (a heading) makes the new block that type; a plain
/// Enter on an EMPTY list-item exits the list instead of splitting.
EditorState _reduceSplitNode(
  EditorState editor,
  Selection span,
  bool insertsManualPageBreak,
  EditorConfig config,
  int now,
) {
  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  final suggestionsLength = editor.state.doc.suggestions.length;

  /// The new block's init: the follow-on type at the end of [block] and the
  /// manual page break.
  Map<String, dynamic>? splitInit(Block block, bool atEnd) {
    final definition = registry.get(block.type);
    final followOn = atEnd && definition is LeafComponentDefinition
        ? definition.splitFollowOnType
        : null;
    final newBlockAttrs = insertsManualPageBreak
        ? <String, dynamic>{
            ...?(followOn == null ? block.attrs : null),
            'breakBefore': 'page',
          }
        : followOn == null
            ? null
            : const <String, dynamic>{};
    // The init lands on the TAIL (the caret's block after the split): the
    // follow-on type only at the end of the block, the manual page break at
    // any offset (the tail starts the new page).
    return newBlockAttrs == null
        ? null
        : <String, dynamic>{
            'type': followOn ?? block.type,
            'attrs': newBlockAttrs,
            if (insertsManualPageBreak) 'initAtAnyOffset': true,
          };
  }

  EditorState done(OperationResult result, BlockId splitBlockId) {
    // The caret goes to the start of the block AFTER the new ¶: the caret's
    // own block, which keeps the tail + its ¶ (the head is the new block).
    if (resolveBlock(result.state, splitBlockId) == null) return editor;
    final caret = Position(blockId: splitBlockId, offset: 0);
    final nextSelection = Selection(anchor: caret, focus: caret);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: result.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }

  final expanded = !isCollapsed(span);
  var state = editor.state;
  final dirty = <BlockId>{};
  var at = span.focus;

  if (expanded) {
    // Cross-context / cross-parent selections are refused in both modes.
    final seam = _expandedSpanCollapsePoint(state, span);
    if (seam == null) return editor;
    final author = config.suggestingAuthor;
    if (author != null &&
        selectionContextOf(state, spanStart(state, span).blockId) != null) {
      // The split lands in the span's TEXT (a covered object stays).
      final clip = clipSpanToText(state, span);
      final sStart = clip.anchor;
      final sEnd = clip.focus;
      final splitBlock = resolveBlock(state, sStart.blockId)?.block;
      final endBlock = resolveBlock(state, sEnd.blockId)?.block;
      if (splitBlock == null ||
          splitBlock.inlineContent == null ||
          splitBlock.parentId == null ||
          endBlock == null ||
          endBlock.inlineContent == null) {
        return editor;
      }
      // "Style for the following paragraph": the split lands at the selection
      // END, so the follow-on gate is END-only (E's length).
      final endLen = inlineContentLength(endBlock.inlineContent!);
      final init = splitInit(splitBlock, sEnd.offset == endLen);
      editor.history.beginCoalescedCapture(
          selectionBefore: span, coalesceKey: 'command', timestampMs: now);
      final deletionId = SuggestionId('split-delete-$now-$suggestionsLength');
      final insertionId = SuggestionId('split-insert-$now-$suggestionsLength');
      if (sStart.blockId == sEnd.blockId) {
        // SINGLE-BLOCK: the soft-delete-then-split composite.
        final result = splitWithSuggestionOverSelection(
          state,
          span,
          productionAllocator,
          ReplaceSuggestionInput(
            deletionId: deletionId,
            insertionId: insertionId,
            author: author,
            createdAt: now,
          ),
          init,
        );
        if (identical(result.state, state)) return editor;
        return done(result, sStart.blockId);
      }
      // CROSS-BLOCK: the selection is soft-deleted (struck, its ¶s keyed),
      // then a suggested ¶ is inserted at the selection END. The strike never
      // touches E's tail, so the post-strike split offset is the length of the
      // block holding E's tail minus that tail (E itself, or — its preceding
      // own pending ¶ removed for real — the paragraph it merged into).
      final rebase = _ResolveRebase(state);
      final del = markDeletion(
        state,
        span,
        SuggestionMintInput(id: deletionId, author: author, createdAt: now),
      );
      final tailLen = endLen - sEnd.offset;
      final mapped = rebase.map(del.state, sEnd);
      final postEnd = resolveBlock(del.state, mapped.blockId)?.block;
      if (postEnd == null || postEnd.inlineContent == null) return editor;
      final postLen = inlineContentLength(postEnd.inlineContent!);
      final splitPos = Position(
          blockId: postEnd.id, offset: (postLen - tailLen).clamp(0, postLen));
      final split = splitWithSuggestion(
        del.state,
        splitPos,
        productionAllocator,
        SuggestionMintInput(id: insertionId, author: author, createdAt: now),
        init,
      );
      return done(
        OperationResult(
          state: split.state,
          dirtyIds: {...del.dirtyIds, ...split.dirtyIds},
        ),
        postEnd.id,
      );
    }
    // Direct mode: delete the span, then the shared collapsed split at the
    // seam (the range delete is committed even when the split cannot happen).
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final deleted = deleteRange(state, span);
    state = deleted.state;
    dirty.addAll(deleted.dirtyIds);
    at = seam;
  }

  EditorState deleteOnly() {
    if (identical(state, editor.state)) return editor;
    final nextSelection = Selection(anchor: at, focus: at);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: dirty,
    );
  }

  final block = resolveBlock(state, at.blockId)?.block;
  if (block == null || block.inlineContent == null || block.parentId == null) {
    return deleteOnly();
  }
  final len = inlineContentLength(block.inlineContent!);

  // Enter on an EMPTY list-item exits the list (Google Docs) rather than
  // creating another empty item — a plain collapsed Enter only.
  if (!expanded && !insertsManualPageBreak && block.type == 'list-item') {
    if (len == 0) return _listExit(editor, span, block, config, now);
  }

  final init = splitInit(block, at.offset == len);
  if (!expanded) {
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
  }
  final author = config.suggestingAuthor;
  final result = author != null && selectionContextOf(state, block.id) != null
      ? splitWithSuggestion(
          state,
          at,
          productionAllocator,
          SuggestionMintInput(
            id: SuggestionId('split-$now-$suggestionsLength'),
            author: author,
            createdAt: now,
          ),
          init,
        )
      : splitBlockAtPosition(state, at, productionAllocator,
          newType: init?['type'] as String?,
          newAttrs: init?['attrs'] as Map<String, dynamic>?,
          initAtAnyOffset: init?['initAtAnyOffset'] == true);
  if (identical(result.state, editor.state)) return editor;
  return done(
    OperationResult(
        state: result.state, dirtyIds: {...dirty, ...result.dirtyIds}),
    block.id,
  );
}

/// What CLEAR_FORMATTING removes: [inlineFormatAttrKeys] (TS
/// `INLINE_FORMAT_ATTR_KEYS`, incl. `backgroundColor`) plus the Dart
/// SET_HIGHLIGHT key `highlight`.
const _formattingKeys = <String>[...inlineFormatAttrKeys, 'highlight'];

/// Stores a direct paragraph-indent value using the document's canonical
/// attribute representation. Zero and `null` both mean that no direct
/// override is needed; negative values are only valid for a first-line
/// (hanging) indent.
void _setParagraphIndentAttr(
  Map<String, dynamic> attrs,
  String key,
  double? value, {
  bool allowNegative = false,
}) {
  if (value == null || value == 0) {
    attrs.remove(key);
    return;
  }
  if (!allowNegative && value < 0) return;
  attrs[key] = value;
}

DrawingProperties? _drawingPropertiesFromInsertAction(
  EditorAction action,
  DrawingProperties fallback,
) {
  return switch (action) {
    InsertTextBoxAction(
      :final width,
      :final height,
      :final alignment,
      :final fill,
      :final outline,
      :final outlineWidth,
    ) =>
      _mergeDrawingProperties(
        fallback,
        width: width,
        height: height,
        alignment: alignment,
        fill: fill,
        outline: outline,
        outlineWidth: outlineWidth,
      ),
    InsertShapeAction(
      :final width,
      :final height,
      :final alignment,
      :final fill,
      :final outline,
      :final outlineWidth,
    ) =>
      _mergeDrawingProperties(
        fallback,
        width: width,
        height: height,
        alignment: alignment,
        fill: fill,
        outline: outline,
        outlineWidth: outlineWidth,
      ),
    _ => null,
  };
}

DrawingProperties? _drawingPropertiesFromUpdateAction(
  UpdateDrawingAction action,
  DrawingProperties existing,
) =>
    _mergeDrawingProperties(
      existing,
      width: action.width,
      height: action.height,
      alignment: action.alignment,
      fill: action.fill,
      outline: action.outline,
      outlineWidth: action.outlineWidth,
    );

DrawingProperties? _mergeDrawingProperties(
  DrawingProperties current, {
  double? width,
  double? height,
  DrawingAlignment? alignment,
  String? fill,
  String? outline,
  double? outlineWidth,
}) {
  if (width != null && !isDrawingDimension(width)) return null;
  if (height != null && !isDrawingDimension(height)) return null;
  if (outlineWidth != null && !isDrawingOutlineWidth(outlineWidth)) {
    return null;
  }
  if (fill != null && !isSafeDrawingColor(fill)) return null;
  if (outline != null && !isSafeDrawingColor(outline)) return null;
  return DrawingProperties(
    width: width ?? current.width,
    height: height ?? current.height,
    alignment: alignment ?? current.alignment,
    fill: fill?.trim() ?? current.fill,
    outline: outline?.trim() ?? current.outline,
    outlineWidth: outlineWidth ?? current.outlineWidth,
  );
}

bool _isPlainDrawingText(InlineContent content, String text) =>
    content.items.length == 1 &&
    content.items.single is TextItem &&
    (content.items.single as TextItem).text == text &&
    (content.items.single as TextItem).attrs.isEmpty;

bool _selectionHasStyle(State state, Span span, String key) {
  var saw = false;
  var all = true;
  for (final segment in iterateSpan(state, span)) {
    final content = segment.block.inlineContent;
    if (content == null) continue;
    var cursor = 0;
    for (final item in content.items) {
      final length = item is TextItem ? item.text.length : 1;
      final overlaps =
          cursor < segment.rangeEnd && cursor + length > segment.rangeStart;
      if (overlaps && item is TextItem) {
        saw = true;
        all = all && item.attrs[key] == true;
      }
      cursor += length;
    }
  }
  return saw && all;
}

AttrRegistry? _fallbackEditorAttrRegistry;
AttrRegistry _effectiveEditorAttrRegistry(State state, EditorConfig config) {
  final bound = config.attrRegistry ?? attrRegistryOf(state.doc);
  if (bound != null) return bound;
  if (_fallbackEditorAttrRegistry != null) return _fallbackEditorAttrRegistry!;
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  _fallbackEditorAttrRegistry = reg;
  return reg;
}

Span? _usableMarkSpan(State state, Selection selection, Span? explicit) {
  final target = explicit ?? selection;
  if (isCollapsed(target)) return null;
  final ctxA = selectionContextOf(state, target.anchor.blockId);
  final ctxB = selectionContextOf(state, target.focus.blockId);
  if (ctxA == null || ctxA != ctxB) return null;
  return target;
}

EditorState _reduceSetMark(
  EditorState editor,
  SetMarkAction action,
  EditorConfig config,
  int now,
) {
  final target = _usableMarkSpan(editor.state, editor.selection, action.span);
  if (target == null || action.value == null) return editor;
  final registry = _effectiveEditorAttrRegistry(editor.state, config);
  final nonExclusive = registry.get(action.key)?.mark?.exclusive == false;
  final delta = <String, dynamic>{};
  if (!nonExclusive) {
    delta[action.key] = action.value;
  } else {
    if (action.replace != null) {
      delta[markInstanceKey(action.key, action.replace)] = null;
    }
    delta[markInstanceKey(action.key, action.value)] = action.value;
  }
  editor.history.beginCoalescedCapture(
    selectionBefore: editor.selection,
    coalesceKey: 'command',
    timestampMs: now,
  );
  final result = _applyAttrsOrSuggest(editor.state, target, delta, config, now);
  if (identical(result.state, editor.state)) {
    editor.history.commit(selectionAfter: editor.selection);
    return editor;
  }
  editor.history.commit(selectionAfter: editor.selection);
  return EditorState(
    state: result.state,
    selection: editor.selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirtyIds,
  );
}

EditorState _reduceRemoveMark(
  EditorState editor,
  RemoveMarkAction action,
  EditorConfig config,
  int now,
) {
  final target = _usableMarkSpan(editor.state, editor.selection, action.span);
  if (target == null) return editor;
  final registry = _effectiveEditorAttrRegistry(editor.state, config);
  final nonExclusive = registry.get(action.key)?.mark?.exclusive == false;
  final match = nonExclusive
      ? (String k) => k.startsWith('${action.key}#')
      : (String k) => k == action.key;
  final equality = markEqualityOf(registry);
  final equals = registry.get(action.key)?.equals ?? deepValueEqual;
  final deltas = <(Span, ReadonlyAttrs)>[];
  for (final seg in iterateSpan(editor.state, target)) {
    final content = seg.block.inlineContent;
    if (content == null) continue;
    for (final r in blockMarkRanges(content, match, equality)) {
      final start = r.start > seg.rangeStart ? r.start : seg.rangeStart;
      final end = r.end < seg.rangeEnd ? r.end : seg.rangeEnd;
      if (start >= end) continue;
      if (action.value != null && !equals(r.value, action.value)) continue;
      deltas.add((
        Span(
          anchor: Position(blockId: seg.block.id, offset: start),
          focus: Position(blockId: seg.block.id, offset: end),
        ),
        <String, dynamic>{r.attrKey: null},
      ));
    }
  }
  if (deltas.isEmpty) return editor;
  editor.history.beginCoalescedCapture(
    selectionBefore: editor.selection,
    coalesceKey: 'command',
    timestampMs: now,
  );
  var current = editor.state;
  final dirty = <BlockId>{};
  for (final (subSpan, delta) in deltas) {
    final res = _applyAttrsOrSuggest(current, subSpan, delta, config, now);
    current = res.state;
    dirty.addAll(res.dirtyIds);
  }
  editor.history.commit(selectionAfter: editor.selection);
  if (identical(current, editor.state)) return editor;
  return EditorState(
    state: current,
    selection: editor.selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: dirty,
  );
}

EditorState _reduceInsertLineBreak(
  EditorState editor,
  EditorConfig config,
  int now,
) {
  final span = editor.selection;
  final ctxA = selectionContextOf(editor.state, span.anchor.blockId);
  final ctxB = selectionContextOf(editor.state, span.focus.blockId);
  if (ctxA == null || ctxA != ctxB) return editor;

  editor.history.beginCoalescedCapture(
    selectionBefore: span,
    coalesceKey: 'command',
    timestampMs: now,
  );

  if (config.suggestingAuthor != null) {
    final start =
        isCollapsed(span) ? span.anchor : spanStart(editor.state, span);
    final end = spanEnd(editor.state, span);
    final insId =
        SuggestionId('lb-ins-$now-${editor.state.doc.suggestions.length}');
    final ins = mintLineBreak(
      editor.state,
      start,
      SuggestionMintInput(
        id: insId,
        author: config.suggestingAuthor!,
        createdAt: now,
      ),
    );
    var current = ins.state;
    final dirty = <BlockId>{...ins.dirtyIds};
    if (!isCollapsed(span)) {
      final delId =
          SuggestionId('lb-del-$now-${current.doc.suggestions.length}');
      Position shift(Position p) => p.blockId == start.blockId
          ? Position(blockId: p.blockId, offset: p.offset + 1)
          : p;
      final struck = markDeletion(
        current,
        Span(anchor: shift(start), focus: shift(end)),
        SuggestionMintInput(
          id: delId,
          author: config.suggestingAuthor!,
          createdAt: now,
        ),
      );
      current = struck.state;
      dirty.addAll(struck.dirtyIds);
    }
    final caret = Position(blockId: start.blockId, offset: start.offset + 1);
    final nextSelection = Selection(anchor: caret, focus: caret);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: current,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: dirty,
    );
  }

  var current = editor.state;
  var at = span.focus;
  final dirty = <BlockId>{};
  if (!isCollapsed(span)) {
    final seam = deleteRangeSeam(current, span);
    if (seam == null) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }
    final deleted = deleteRange(current, span);
    current = deleted.state;
    dirty.addAll(deleted.dirtyIds);
    at = seam;
  }
  final inserted = insertLineBreak(current, at);
  dirty.addAll(inserted.dirtyIds);
  final caret = Position(blockId: at.blockId, offset: at.offset + 1);
  final nextSelection = Selection(anchor: caret, focus: caret);
  editor.history.commit(selectionAfter: nextSelection);
  return EditorState(
    state: inserted.state,
    selection: nextSelection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: dirty,
  );
}

Document? _resolvePasteFragment(PasteAction action, EditorConfig config) {
  final clip = action.clip;
  if (clip != null && clip.isNotEmpty) {
    final decoded = decodeFragmentClip(clip, attrRegistry: config.attrRegistry);
    if (decoded != null) return decoded;
  }
  final html = action.html;
  if (html != null && html.isNotEmpty && config.htmlParser != null) {
    return decodeHtml(html, productionAllocator, config.htmlParser!);
  }
  return null;
}

List<SiblingBlockInit> _linearizeFragmentForSuggesting(
  Document fragment,
  String sourceType,
  ReadonlyAttrs sourceAttrs,
) {
  final result = <SiblingBlockInit>[];
  for (final block in iterateLeafBlocksInDocumentOrder(fragment)) {
    final content = block.inlineContent;
    if (content == null) continue;
    final cleaned = <InlineItem>[];
    for (final item in content.items) {
      if (item is TextItem) {
        final attrs = <String, dynamic>{};
        for (final entry in item.attrs.entries) {
          if (entry.key == insertionSuggestionAttr ||
              entry.key == deletionSuggestionAttr ||
              isFormattingSuggestionKey(entry.key)) {
            continue;
          }
          attrs[entry.key] = entry.value;
        }
        cleaned.add(TextItem(text: item.text, attrs: attrs));
      } else {
        cleaned.add(item);
      }
    }
    result.add(
      SiblingBlockInit(
        type: block.type,
        attrs: block.attrs,
        inlineContent: InlineContent(cleaned),
      ),
    );
  }
  if (result.isEmpty) {
    result.add(
      SiblingBlockInit(
        type: sourceType,
        attrs: sourceAttrs,
        inlineContent: InlineContent.empty,
      ),
    );
  }
  return result;
}

EditorState _reducePasteAction(
  EditorState editor,
  PasteAction action,
  EditorConfig config,
  int now,
) {
  final span = editor.selection;
  final ctxA = selectionContextOf(editor.state, span.anchor.blockId);
  final ctxB = selectionContextOf(editor.state, span.focus.blockId);
  if (ctxA == null || ctxA != ctxB) return editor;

  final fragment = _resolvePasteFragment(action, config);
  if (fragment != null) {
    editor.history.beginCoalescedCapture(
      selectionBefore: span,
      coalesceKey: 'command',
      timestampMs: now,
    );
    if (config.suggestingAuthor != null) {
      final startId = spanStart(editor.state, span).blockId;
      final source = resolveBlock(editor.state, startId)?.block;
      final lines = _linearizeFragmentForSuggesting(
        fragment,
        source?.type ?? 'paragraph',
        source?.attrs ?? const {},
      );
      final id =
          SuggestionId('paste-$now-${editor.state.doc.suggestions.length}');
      final res = replaceWithSuggestedFragment(
        editor.state,
        span,
        lines,
        ReplaceSuggestionInput(
          deletionId: SuggestionId(
              'paste-del-$now-${editor.state.doc.suggestions.length}'),
          insertionId: id,
          author: config.suggestingAuthor!,
          createdAt: now,
        ),
        productionAllocator,
      );
      if (identical(res.result.state, editor.state)) {
        editor.history.commit(selectionAfter: span);
        return editor;
      }
      final nextSelection =
          Selection(anchor: res.endPosition, focus: res.endPosition);
      editor.history.commit(selectionAfter: nextSelection);
      return EditorState(
        state: res.result.state,
        selection: nextSelection,
        history: editor.history,
        containerWidth: editor.containerWidth,
        lastDirtyIds: res.result.dirtyIds,
      );
    }

    final inserted = insertFragment(
      editor.state,
      span,
      fragment,
      allocator: productionAllocator,
    );
    if (identical(inserted.state, editor.state)) {
      editor.history.commit(selectionAfter: span);
      return editor;
    }
    final nextSelection =
        Selection(anchor: inserted.endPosition, focus: inserted.endPosition);
    editor.history.commit(selectionAfter: nextSelection);
    return EditorState(
      state: inserted.state,
      selection: nextSelection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: inserted.dirtyIds,
    );
  }

  final rawText = action.text ?? '';
  final normalized = rawText.replaceAll('\r', '');
  if (normalized.isEmpty) return editor;
  return _reducePasteText(editor, normalized, config, now);
}

bool _insertsAtCaret(EditorAction action) =>
    action is InsertTextAction ||
    action is PasteAction ||
    action is InsertFootnoteAction ||
    action is InsertCrossReferenceAction ||
    action is InsertPageNumberAction ||
    action is InsertPageCountAction ||
    action is InsertPageFieldAction ||
    action is InsertTabAction ||
    action is InsertLineBreakAction ||
    action is InsertInlineImageAction;

/// Move a collapsed caret past the markers adjacent on its right.
void _placeCaretAfterMarkers(Editor editor) {
  final sel = editor.selection;
  if (sel.anchor != sel.focus) return;
  final moved = caretAfterMarkers(editor.document, sel.focus);
  if (moved != sel.focus) {
    editor.internalFields.selection = Selection(anchor: moved, focus: moved);
  }
}

/// The `SET_SELECTION` engine backstop (TS `handleSetSelection`): a span must
/// keep BOTH endpoints in the SAME selection context (the main tree, OR one
/// footnote body, OR one header/footer body). A cross-context (or unknown)
/// span throws in [editorDevMode]; in production it is refused (`true`: keep
/// the prior in-context selection).
bool rejectsCrossContextSelection(State state, Selection selection) {
  final anchorCtx = selectionContextOf(state, selection.anchor.blockId);
  final focusCtx = selectionContextOf(state, selection.focus.blockId);
  if (anchorCtx != null && focusCtx != null && anchorCtx == focusCtx) {
    return false;
  }
  if (editorDevMode) {
    throw StateError(
      'reduceEditor SET_SELECTION: cross-context selection rejected — anchor '
      'block "${selection.anchor.blockId}" (context "$anchorCtx") and focus '
      'block "${selection.focus.blockId}" (context "$focusCtx") are in '
      'different selection contexts; a span must stay within one context.',
    );
  }
  return true;
}

bool _isInertAction(EditorAction action) =>
    action is SetContainerWidthAction ||
    action is ApplyForeignChangeAction ||
    action is ProposeAction;

bool _carriesTypingAttrs(EditorAction action) =>
    action is DeleteBackwardAction ||
    action is DeleteForwardAction ||
    action is DeleteWordAction ||
    action is DeleteRangeAction ||
    action is SplitNodeAction;

Edit _handleProposeInPlace(Editor editor, ProposeAction action) {
  final input = action.proposal;
  ProposalOutcome outcomeOf({
    required String groupId,
    required String outcome,
    ProposalProblem? problem,
  }) =>
      ProposalOutcome(
        groupId: groupId,
        outcome: outcome,
        problem: problem,
        proposal: input,
      );

  var proposal = input;
  final basedOn = action.basedOn;
  if (basedOn != null && !identical(basedOn, editor.document)) {
    final mapping = mappingSince(editor, basedOn);
    final mapped = mapping == null ? null : mapProposal(input, mapping);
    if (mapped == null) {
      return Edit(
        proposal: outcomeOf(groupId: input.groupId, outcome: 'stale'),
      );
    }
    proposal = mapped;
  }
  final problem = validateProposal(editor.document, proposal);
  if (problem != null) {
    return Edit(
      proposal: outcomeOf(
        groupId: proposal.groupId,
        outcome: 'rejected',
        problem: problem,
      ),
    );
  }
  return applyProposal(editor, proposal, outcomeOf);
}

/// Apply [action] to a mutable [Editor] in place, rolling back all fields if
/// anything throws.
void reduceEditorInPlace(Editor editor, EditorAction action) {
  final saved = editor.internalFields.copy();
  try {
    _reduceInPlace(editor, action);
  } catch (_) {
    editor.internalFields.restoreFrom(saved);
    rethrow;
  }
}

void _reduceInPlace(Editor editor, EditorAction action) {
  final fields = editor.internalFields;
  fields.lastDirtyIds = null;
  // TS `reduceEditor`: markers are not caret stops — every insertion at a
  // collapsed caret goes after the markers adjacent on its right (inside a
  // bookmark / comment at its start, outside at its end).
  if (_insertsAtCaret(action)) _placeCaretAfterMarkers(editor);

  final before = editor.snapshot();
  final storedBefore = editor.storedAttrs;
  final anchorBeforeLift = fields.anchorBeforeLift;

  ReadonlyAttrs? typingBefore;
  if (_carriesTypingAttrs(action)) {
    final ctxA =
        selectionContextOf(editor.document, editor.selection.anchor.blockId);
    final ctxB =
        selectionContextOf(editor.document, editor.selection.focus.blockId);
    if (ctxA != null && ctxA == ctxB) {
      typingBefore = getTypingAttrs(editor);
    }
  }

  if (action is TransactionAction) {
    runTransaction(editor, action.run, reduceEditorInPlace);
  } else if (action is ProposeAction) {
    applyEdit(editor, _handleProposeInPlace(editor, action));
  } else if (action is ApplyForeignChangeAction) {
    applyEdit(
      editor,
      Edit(
        change: [
          OperationResult(
            state: freshDocument(editor.document, action.dirtyIds),
            dirtyIds: action.dirtyIds,
          ),
        ],
        rebaseSelection: true,
        undoable: false,
      ),
    );
  } else if (action is SetSelectionAction) {
    editor.history.breakCoalescing();
    if (rejectsCrossContextSelection(editor.document, action.selection)) {
      return;
    }
    fields.selection = action.selection;
    fields.caretPageHint = action.caretPageHint;
    fields.caretAffinity = action.caretAffinity;
    fields.anchorAffinity = action.anchorAffinity;
    if (action.targetX != null) fields.targetX = action.targetX;
  } else {
    final prevState = editor.toEditorState();
    final nextState = reduceEditor(prevState, action, editor.config);
    if (!identical(nextState.state, prevState.state)) {
      final dirty = nextState.lastDirtyIds ?? const <BlockId>{};
      fields.lastChange =
          recordChange(fields.lastChange, fields.document, dirty);
      fields.document = nextState.state;
      fields.lastDirtyIds = nextState.lastDirtyIds;
    }
    fields.selection = nextState.selection;
    fields.containerWidth = nextState.containerWidth;
    if (nextState.storedAttrs != null &&
        !identical(nextState.storedAttrs, storedBefore)) {
      fields.storedAttrs = nextState.storedAttrs;
    }
    if (action is UndoAction || action is RedoAction) {
      fields.caretPageHint = null;
    }
  }

  // User-typed text may complete a host input rule (its own undo entry).
  if (action is InsertTextAction &&
      action.userInput &&
      !identical(editor.document, before.document)) {
    applyInputRules(editor, reduceEditorInPlace);
  }

  if (action is! SetSelectionAction) {
    clearTransientViewState(editor);
  }

  if (!identical(editor.document, before.document) ||
      editor.selection != before.selection) {
    var marked = normalizeSelectionForAtomicMarks(
      editor.document,
      editor.selection,
      before.selection,
    );
    final raw =
        identical(editor.document, before.document) ? anchorBeforeLift : null;
    if (raw != null && marked.anchor == before.selection.anchor) {
      marked = Span(anchor: raw, focus: marked.focus);
    }
    final normalized = normalizeSelectionForObjects(editor.document, marked);
    final lifted = normalized.anchor != marked.anchor &&
        normalized.anchor != normalized.focus;
    fields.selection = normalized;
    fields.anchorBeforeLift = lifted ? marked.anchor : null;
  }

  _updateStoredAttrs(
    before,
    storedBefore,
    typingBefore,
    editor,
    isInert: _isInertAction(action),
    placesSelection: action is SetSelectionAction,
  );
  updateActiveTrigger(before, editor, action);

  if (!identical(editor.document, before.document) ||
      editor.selection != before.selection) {
    resolveBlock(editor.document, editor.selection.focus.blockId);
    resolveBlock(editor.document, editor.selection.anchor.blockId);
  }
}

void _updateStoredAttrs(
  EditorSnapshot before,
  ReadonlyAttrs? storedBefore,
  ReadonlyAttrs? typingBefore,
  Editor editor, {
  required bool isInert,
  required bool placesSelection,
}) {
  final fields = editor.internalFields;
  if (editor.storedAttrs != null &&
      identical(editor.storedAttrs, storedBefore)) {
    final keep = isInert ||
        (placesSelection &&
            editor.selection.anchor == before.selection.anchor &&
            editor.selection.focus == before.selection.focus);
    if (!keep) fields.storedAttrs = null;
  }
  if (editor.storedAttrs == null &&
      !identical(editor.document, before.document) &&
      typingBefore != null &&
      editor.selection.anchor == editor.selection.focus) {
    final content =
        resolveBlock(editor.document, editor.selection.focus.blockId)
            ?.block
            .inlineContent;
    if (content != null && content.items.isEmpty) {
      final registry =
          _effectiveEditorAttrRegistry(editor.document, editor.config);
      final carried = <String, dynamic>{};
      for (final entry in typingBefore.entries) {
        if (registry.isInclusive(entry.key)) {
          carried[entry.key] = entry.value;
        }
      }
      if (carried.isNotEmpty) {
        fields.storedAttrs = Map<String, dynamic>.unmodifiable(carried);
      }
    }
  }
}

/// TS `handleToggleList` — the Google Docs numbered/bulleted toggle in the
/// flat list model: OFF only when every eligible target already is a
/// list-item of the requested type; ON joins an adjacent same-type list
/// (the BEFORE one first) or allocates a fresh list with its def.
EditorState _reduceToggleList(EditorState editor, ToggleListAction action,
    Span span, EditorConfig config, int now) {
  final document0 = editor.state;
  bool eligible(Block b) => b.type == 'paragraph' || b.type == 'list-item';
  final targets = <Block>[];
  if (span.anchor == span.focus) {
    final focus = getBlock(document0, span.focus.blockId);
    if (focus != null && eligible(focus)) targets.add(focus);
  } else {
    for (final b in iterateBlocksInSpan(document0, span)) {
      if (eligible(b)) targets.add(b);
    }
  }
  if (targets.isEmpty) return editor;
  final defs = getListDefsForDocument(document0);
  String? typeOfList(String listId) {
    final def = defs[listId];
    return def == null ? null : classifyListDef(def);
  }

  String? listIdOf(Block b) {
    final v = b.attrs['listId'];
    return v is String ? v : null;
  }

  bool isAlreadyThisType(Block b) {
    if (b.type != 'list-item') return false;
    final id = listIdOf(b);
    return id != null && typeOfList(id) == action.listType;
  }

  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  final turningOff = targets.every(isAlreadyThisType);
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'command', timestampMs: now);
  var document = document0;
  final dirty = <BlockId>{};
  void apply(OperationResult r) {
    document = r.state;
    dirty.addAll(r.dirtyIds);
  }

  if (turningOff) {
    for (final t in targets) {
      apply(setBlockType(document, t.id, 'paragraph', registry));
      apply(mergeBlockAttrs(document, t.id, const {
        'listId': null,
        'listLevel': null,
        'listCounterOverride': null,
      }));
    }
  } else {
    String? joinId;
    final first = targets.first;
    final last = targets.last;
    final before = first.prevSiblingId == null
        ? null
        : getBlock(document0, first.prevSiblingId!);
    if (before != null && before.type == 'list-item') {
      final id = listIdOf(before);
      if (id != null && typeOfList(id) == action.listType) joinId = id;
    }
    if (joinId == null) {
      final after = last.nextSiblingId == null
          ? null
          : getBlock(document0, last.nextSiblingId!);
      if (after != null && after.type == 'list-item') {
        final id = listIdOf(after);
        if (id != null && typeOfList(id) == action.listType) joinId = id;
      }
    }
    final listId = joinId ?? newListId();
    for (final t in targets) {
      if (t.type != 'list-item') {
        apply(setBlockType(document, t.id, 'list-item', registry));
      }
      apply(mergeBlockAttrs(document, t.id, {'listId': listId}));
    }
    if (joinId == null) {
      apply(setListType(
          document,
          listId,
          action.listType == 'ordered'
              ? ListType.ordered
              : ListType.unordered));
    }
  }
  editor.history.commit(selectionAfter: span);
  if (identical(document, document0)) return editor;
  return EditorState(
    state: document,
    selection: span,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: dirty,
  );
}

/// TS object-selection routing (`delete-object-selection.ts`,
/// `replace-object-with-text.ts`, `move-off-object.ts`, #525 T6): with a
/// collapsed caret on an atomic-leaf block of the main tree, the text-editing
/// actions act on the object as a unit. Returns `null` when [action] is not
/// routed (no object selection, or an action the guard does not own).
EditorState? _reduceObjectSelection(
    EditorState editor, EditorAction action, EditorConfig config, int now) {
  if (action is! DeleteBackwardAction &&
      action is! DeleteForwardAction &&
      action is! DeleteWordAction &&
      action is! InsertTextAction &&
      action is! SplitNodeAction &&
      action is! MoveWordAction) {
    return null;
  }
  final objId = objectSelection(editor.state, editor.selection,
      config.componentRegistry ?? createDefaultComponentRegistry());
  if (objId == null) return null;
  final obj = getBlock(editor.state, objId);
  // Main-tree objects only (`deleteTable` / `removeBlock` are main-tree ops).
  if (obj == null || obj.parentId == null) return null;
  final span = editor.selection;
  // Enter on a selected object does nothing.
  if (action is SplitNodeAction) return editor;
  if (action is MoveWordAction) {
    final moved = moveOffObjectSelection(editor.state, objId,
        action.direction == 'backward' ? 'backward' : 'forward');
    if (moved == null) return editor;
    editor.history.breakCoalescing();
    return EditorState(
      state: editor.state,
      selection: moved,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
    );
  }
  int lengthOf(BlockId id) {
    final block = getBlock(editor.state, id);
    final content = block?.inlineContent;
    return content == null ? 0 : inlineContentLength(content);
  }

  if (action is InsertTextAction) {
    if (action.text.isEmpty) return editor;
    bool isTextLeaf(BlockId? id) =>
        id != null && getBlock(editor.state, id)?.inlineContent != null;
    final Position target;
    if (isTextLeaf(obj.nextSiblingId)) {
      target = Position(blockId: obj.nextSiblingId!, offset: 0);
    } else if (isTextLeaf(obj.prevSiblingId)) {
      target = Position(
          blockId: obj.prevSiblingId!, offset: lengthOf(obj.prevSiblingId!));
    } else {
      return editor;
    }
    final attrs = editor.storedAttrs ??
        getTypingAttrsFor(
            editor.state, Selection(anchor: target, focus: target), null);
    editor.history.beginCoalescedCapture(
        selectionBefore: span, coalesceKey: 'command', timestampMs: now);
    final result =
        replaceBlockWithText(editor.state, objId, target, action.text, attrs);
    if (identical(result.state, editor.state)) return editor;
    final caret = Position(
        blockId: target.blockId, offset: target.offset + action.text.length);
    final selection = Selection(anchor: caret, focus: caret);
    editor.history.commit(selectionAfter: selection);
    return EditorState(
      state: result.state,
      selection: selection,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastDirtyIds: result.dirtyIds,
    );
  }
  // DELETE_BACKWARD / DELETE_FORWARD / DELETE_WORD: a HARD removal of the
  // object in both direct and suggesting mode (no whole-block deletion
  // suggestion exists for an atomic block).
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'command', timestampMs: now);
  final next = obj.nextSiblingId;
  final prev = obj.prevSiblingId;
  final OperationResult result;
  final Position caret;
  if (next != null) {
    result = deleteTable(editor.state, objId);
    caret = Position(blockId: next, offset: 0);
  } else if (prev != null) {
    result = deleteTable(editor.state, objId);
    caret = Position(blockId: prev, offset: lengthOf(prev));
  } else {
    // A sole object (TS: invariant I's read-model paragraph survives): the
    // flow keeps a fresh empty paragraph for the caret.
    final replaced =
        deleteTableWithReplacement(editor.state, objId, productionAllocator);
    final paragraphId = replaced.newParagraphId;
    if (paragraphId == null) return editor;
    result = replaced.result;
    caret = Position(blockId: paragraphId, offset: 0);
  }
  if (identical(result.state, editor.state)) return editor;
  final selection = Selection(anchor: caret, focus: caret);
  editor.history.commit(selectionAfter: selection);
  return EditorState(
    state: result.state,
    selection: selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirtyIds,
  );
}
