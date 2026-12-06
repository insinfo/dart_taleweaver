/// Reducer of the paragraph-formatting, named-style and multilevel-list
/// actions (DART extension; see the actions in `editor_action.dart`).
///
/// [reduceParagraphStyleAction] is consulted by `reduceEditor` before its
/// built-in actions and returns `null` for any other action. Every command
/// is one coalesced `command` undo step, like the reducer's own paragraph
/// commands.
library;

import 'dart:math' as math;

import '../components/component_registry.dart';
import '../components/paragraph_format_attrs.dart';
import '../state/attrs.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_compare.dart' show spanStart;
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/list_defs.dart';
import '../state/named_styles.dart';
import '../state/ops/merge_block_attrs.dart';
import '../state/ops/set_block_attrs.dart';
import '../state/ops/set_block_type.dart';
import '../state/ops/set_list_type.dart' show orderedDef;
import '../state/span_iteration.dart';
import '../state/state.dart';
import 'editor_action.dart';
import 'editor_state.dart';
import 'inline_format_keys.dart';
import 'typing_attrs.dart';

/// Word's default tab stop (the hanging-indent step), in model units.
const double hangingIndentStep = 36;

/// Paragraph keys a paragraph style application resets (direct paragraph
/// formatting yields to the style; tab stops are kept, as in Word).
final List<String> _styleResetKeys = [
  for (final k in paragraphFormatKeys)
    if (k != 'tabStops') k,
];

const List<String> _listKeys = [
  'listId',
  'listLevel',
  'listCounterOverride',
  'listContinue',
];

/// Reduces the actions of this module; `null` for every other action.
EditorState? reduceParagraphStyleAction(
  EditorState editor,
  EditorAction action,
  EditorConfig config,
  int now,
) {
  return switch (action) {
    SetParagraphAttrsAction() => _setParagraphAttrs(editor, action, now),
    AdjustHangingIndentAction() => _hangingIndent(editor, action, now),
    ApplyNamedStyleAction() => _applyStyle(editor, action.styleId, config, now),
    DefineNamedStyleAction() => _defineStyle(editor, action, config, now),
    UpdateNamedStyleFromSelectionAction() =>
      _updateFromSelection(editor, action.styleId, now),
    ApplyMultilevelListAction() =>
      _applyMultilevel(editor, action, config, now),
    SetListLevelFormatAction() => _setLevelFormat(editor, action, now),
    ContinueNumberingAction() => _continueNumbering(editor, now),
    RestartNumberingAction() => _restartNumbering(editor, action.start, now),
    _ => null,
  };
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// The text blocks the selection formats: the focus block at a caret, every
/// inline-bearing block of an expanded selection.
List<Block> paragraphTargets(State state, Selection span) {
  if (span.anchor == span.focus) {
    final block = resolveBlock(state, span.focus.blockId)?.block;
    return block != null && block.inlineContent != null ? [block] : const [];
  }
  try {
    return [
      for (final b in iterateBlocksInSpan(state, span))
        if (b.inlineContent != null) b,
    ];
  } on StateError {
    final block = resolveBlock(state, span.focus.blockId)?.block;
    return block != null && block.inlineContent != null ? [block] : const [];
  }
}

/// Runs [body] as one coalesced command over [editor]; [body] returns the
/// final document and its dirty ids (the same document = no-op).
EditorState _command(
  EditorState editor,
  int now,
  ({State state, Set<BlockId> dirty}) Function(State state) body, {
  Selection? selectionAfter,
}) {
  final span = editor.selection;
  editor.history.beginCoalescedCapture(
      selectionBefore: span, coalesceKey: 'command', timestampMs: now);
  final result = body(editor.state);
  final after = selectionAfter ?? span;
  editor.history.commit(selectionAfter: after);
  if (identical(result.state, editor.state)) return editor;
  return EditorState(
    state: result.state,
    selection: after,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirty,
  );
}

class _Ops {
  State state;
  final Set<BlockId> dirty = {};
  _Ops(this.state);

  void apply(OperationResult r) {
    state = r.state;
    dirty.addAll(r.dirtyIds);
  }

  ({State state, Set<BlockId> dirty}) get result =>
      (state: state, dirty: dirty);
}

// ---------------------------------------------------------------------------
// Paragraph attrs
// ---------------------------------------------------------------------------

EditorState _setParagraphAttrs(
    EditorState editor, SetParagraphAttrsAction action, int now) {
  final targets = paragraphTargets(editor.state, editor.selection);
  if (targets.isEmpty || action.attrs.isEmpty) return editor;
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    for (final t in targets) {
      if (resolveBlock(ops.state, t.id) == null) continue;
      ops.apply(mergeBlockAttrs(ops.state, t.id, action.attrs));
    }
    return ops.result;
  });
}

EditorState _hangingIndent(
    EditorState editor, AdjustHangingIndentAction action, int now) {
  final targets = paragraphTargets(editor.state, editor.selection);
  if (targets.isEmpty) return editor;
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    for (final t in targets) {
      final start = _num(t.attrs['marginInlineStart']);
      final indent = _num(t.attrs['textIndent']);
      final firstLine = start + indent;
      double nextStart;
      if (action.increase) {
        // The left indent moves to the next default tab stop past both the
        // current left indent and the first line (Word Ctrl+T).
        final from = math.max(start, firstLine);
        nextStart =
            ((from / hangingIndentStep).floor() + 1) * hangingIndentStep;
      } else {
        if (indent >= 0) continue;
        nextStart = math.max(firstLine, start - hangingIndentStep);
      }
      final nextIndent = firstLine - nextStart;
      ops.apply(mergeBlockAttrs(ops.state, t.id, {
        'marginInlineStart': nextStart <= 0 ? null : nextStart,
        'textIndent': nextIndent == 0 ? null : nextIndent,
      }));
    }
    return ops.result;
  });
}

double _num(dynamic v) => v is num && v.isFinite ? v.toDouble() : 0.0;

// ---------------------------------------------------------------------------
// Named styles
// ---------------------------------------------------------------------------

EditorState _applyStyle(
    EditorState editor, String styleId, EditorConfig config, int now) {
  final style = getNamedStyle(editor.state, styleId);
  if (style == null) return editor;
  if (style.isCharacter) {
    return _applyCharacterStyle(editor, style, config);
  }
  final targets = paragraphTargets(editor.state, editor.selection);
  if (targets.isEmpty) return editor;
  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    for (final t in targets) {
      _restyleBlock(ops, t.id, style, registry);
    }
    return ops.result;
  });
}

/// Applies paragraph [style] to block [id] (see [ApplyNamedStyleAction]).
void _restyleBlock(
    _Ops ops, BlockId id, NamedStyle style, ComponentRegistry registry) {
  final block = resolveBlock(ops.state, id)?.block;
  if (block == null || block.inlineContent == null) return;
  if (!const {'paragraph', 'heading', 'list-item'}.contains(block.type)) {
    return;
  }
  final attrs = Map<String, dynamic>.of(block.attrs);
  for (final key in _styleResetKeys) {
    attrs.remove(key);
  }
  final level = style.headingLevel;
  String type;
  if (level != null) {
    type = 'heading';
    for (final key in _listKeys) {
      attrs.remove(key);
    }
    attrs['level'] = level;
    attrs.remove(paragraphStyleAttr);
  } else {
    type = block.type == 'list-item' ? 'list-item' : 'paragraph';
    attrs.remove('level');
    if (style.id == normalStyleId) {
      attrs.remove(paragraphStyleAttr);
    } else {
      attrs[paragraphStyleAttr] = style.id;
    }
  }
  if (block.type != type &&
      registry.getBlockKind(type) == registry.getBlockKind(block.type)) {
    ops.apply(setBlockType(ops.state, id, type, registry));
  } else if (block.type != type) {
    return;
  }
  ops.apply(setBlockAttrs(ops.state, id, attrs));
}

EditorState _applyCharacterStyle(
    EditorState editor, NamedStyle style, EditorConfig config) {
  final span = editor.selection;
  final delta = <String, dynamic>{characterStyleAttr: style.id};
  if (isCollapsed(span)) {
    return EditorState(
      state: editor.state,
      selection: span,
      history: editor.history,
      containerWidth: editor.containerWidth,
      lastChange: editor.lastChange,
      storedAttrs: mergeAttrs(
          getTypingAttrsFor(editor.state, span, editor.storedAttrs), delta),
      activeTrigger: editor.activeTrigger,
      lastProposal: editor.lastProposal,
      caretPageHint: editor.caretPageHint,
    );
  }
  return reduceEditor(editor, ApplyFormattingAction(span, delta), config);
}

EditorState _defineStyle(EditorState editor, DefineNamedStyleAction action,
    EditorConfig config, int now) {
  final style = action.style;
  if (style.id.isEmpty) return editor;
  final current = getNamedStyle(editor.state, style.id);
  final unchanged = current != null && current == style;
  final targets = action.applyToSelection
      ? paragraphTargets(editor.state, editor.selection)
      : const <Block>[];
  if (unchanged && targets.isEmpty) return editor;
  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  final defined = _command(editor, now, (state) {
    final ops = _Ops(state);
    if (!unchanged) {
      ops.apply(defineNamedStyle(ops.state, style));
      ops.dirty.addAll(blocksUsingNamedStyle(ops.state, style.id));
    }
    if (style.isParagraph) {
      for (final t in targets) {
        _restyleBlock(ops, t.id, style, registry);
      }
    }
    return ops.result;
  });
  if (action.applyToSelection && style.isCharacter) {
    return _applyCharacterStyle(defined, style, config);
  }
  return defined;
}

/// The formatting at the selection start: its block's direct paragraph
/// attrs and the character attrs of the run there.
({Map<String, dynamic> paragraph, Map<String, dynamic> run})
    selectionFormatting(State state, Selection span) {
  final start = isCollapsed(span) ? span.focus : _safeSpanStart(state, span);
  final block = resolveBlock(state, start.blockId)?.block;
  final paragraph = <String, dynamic>{};
  final run = <String, dynamic>{};
  if (block == null) return (paragraph: paragraph, run: run);
  for (final key in paragraphFormatKeys) {
    final v = block.attrs[key];
    if (v != null) paragraph[key] = v;
  }
  final content = block.inlineContent;
  if (content != null && content.items.isNotEmpty) {
    final item = _itemAt(content, start.offset);
    if (item != null) {
      for (final key in inlineFormatAttrKeys) {
        if (key == characterStyleAttr || key == 'link') continue;
        final v = item.attrs[key];
        if (v != null) run[key] = v;
      }
      final highlight = item.attrs['highlight'];
      if (highlight != null) run['highlight'] = highlight;
    }
  }
  return (paragraph: paragraph, run: run);
}

Position _safeSpanStart(State state, Selection span) {
  try {
    return spanStart(state, span);
  } on StateError {
    return span.anchor;
  }
}

InlineItem? _itemAt(InlineContent content, int offset) {
  var pos = 0;
  InlineItem? last;
  for (final item in content.items) {
    final len = item is TextItem ? item.text.length : 1;
    if (item is TextItem) last = item;
    if (offset < pos + len && item is TextItem) return item;
    pos += len;
  }
  return last;
}

EditorState _updateFromSelection(EditorState editor, String styleId, int now) {
  final style = getNamedStyle(editor.state, styleId);
  if (style == null) return editor;
  final format = selectionFormatting(editor.state, editor.selection);
  final updated = style.isCharacter
      ? style.copyWith(runAttrs: {...style.runAttrs, ...format.run})
      : style.copyWith(
          paragraphAttrs: {...style.paragraphAttrs, ...format.paragraph},
          runAttrs: {...style.runAttrs, ...format.run},
        );
  final targets = style.isParagraph
      ? paragraphTargets(editor.state, editor.selection)
      : const <Block>[];
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    if (updated != style) {
      ops.apply(defineNamedStyle(ops.state, updated));
      ops.dirty.addAll(blocksUsingNamedStyle(ops.state, styleId));
    }
    // The absorbed direct paragraph formatting now comes from the style.
    for (final t in targets) {
      final block = resolveBlock(ops.state, t.id)?.block;
      if (block == null || paragraphStyleIdOf(block) != styleId) continue;
      final clear = <String, dynamic>{
        for (final key in format.paragraph.keys)
          if (block.attrs.containsKey(key)) key: null,
      };
      if (clear.isNotEmpty) ops.apply(mergeBlockAttrs(ops.state, t.id, clear));
    }
    return ops.result;
  });
}

// ---------------------------------------------------------------------------
// Multilevel lists
// ---------------------------------------------------------------------------

/// Every list-item of [listId] in document order.
List<Block> _listItems(State state, String listId) => [
      for (final b in iterateBlocksInDocumentOrder(state))
        if (b.type == 'list-item' && b.attrs['listId'] == listId) b,
    ];

EditorState _applyMultilevel(EditorState editor,
    ApplyMultilevelListAction action, EditorConfig config, int now) {
  if (action.levels.isEmpty) return editor;
  final targets = [
    for (final b in paragraphTargets(editor.state, editor.selection))
      if (b.type == 'paragraph' || b.type == 'list-item') b,
  ];
  if (targets.isEmpty) return editor;
  final registry = config.componentRegistry ?? createDefaultComponentRegistry();
  final def = ListDef(levels: List.unmodifiable(action.levels));
  final existing = {
    for (final t in targets)
      if (t.type == 'list-item' && t.attrs['listId'] is String)
        t.attrs['listId'] as String,
  };
  final allInOneList =
      existing.length == 1 && targets.every((t) => t.type == 'list-item');
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    final listId = allInOneList ? existing.single : newListId();
    final affected = <BlockId>{
      if (allInOneList) ...{
        for (final b in _listItems(ops.state, listId)) b.id,
      },
    };
    ops.apply(applyOperation(ops.state, (doc) {
      writeListDefInTx(doc, listId, def);
      for (final id in affected) {
        doc.markDirty(id.value);
      }
    }));
    if (!allInOneList) {
      for (final t in targets) {
        if (t.type != 'list-item') {
          ops.apply(setBlockType(ops.state, t.id, 'list-item', registry));
        }
        ops.apply(mergeBlockAttrs(
            ops.state, t.id, {'listId': listId, 'listContinue': null}));
      }
    }
    ops.dirty.addAll(affected);
    return ops.result;
  });
}

EditorState _setLevelFormat(
    EditorState editor, SetListLevelFormatAction action, int now) {
  if (action.level < 0 || action.level > 8) return editor;
  final focus =
      resolveBlock(editor.state, editor.selection.focus.blockId)?.block;
  final listId = focus?.attrs['listId'];
  if (focus == null || focus.type != 'list-item' || listId is! String) {
    return editor;
  }
  final current = getListDef(editor.state.doc, listId) ?? orderedDef;
  final levels = [...current.levels];
  while (levels.length < 9) {
    levels.add(orderedDef.levels[levels.length]);
  }
  levels[action.level] = action.config;
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    final items = _listItems(ops.state, listId);
    ops.apply(applyOperation(ops.state, (doc) {
      writeListDefInTx(doc, listId, ListDef(levels: levels));
      for (final b in items) {
        doc.markDirty(b.id.value);
      }
    }));
    ops.dirty.addAll([for (final b in items) b.id]);
    return ops.result;
  });
}

/// The first item of the contiguous run (no interruption) containing
/// [item].
Block _runStart(State state, Block item) {
  var first = item;
  Block? prev = prevLeafBlock(state, item);
  while (prev != null &&
      prev.type == 'list-item' &&
      prev.attrs['listId'] == item.attrs['listId']) {
    first = prev;
    prev = prevLeafBlock(state, prev);
  }
  return first;
}

EditorState _continueNumbering(EditorState editor, int now) {
  final focus =
      resolveBlock(editor.state, editor.selection.focus.blockId)?.block;
  final listId = focus?.attrs['listId'];
  if (focus == null || focus.type != 'list-item' || listId is! String) {
    return editor;
  }
  final state = editor.state;
  final start = _runStart(state, focus);
  // The closest earlier list item outside this run.
  Block? previous;
  var cursor = prevLeafBlock(state, start);
  while (cursor != null) {
    if (cursor.type == 'list-item' && cursor.attrs['listId'] is String) {
      previous = cursor;
      break;
    }
    cursor = prevLeafBlock(state, cursor);
  }
  if (previous == null) return editor;
  final target = previous.attrs['listId'] as String;
  // This run and every later item of its list join the previous list.
  final joining = <Block>[];
  var reached = false;
  for (final b in iterateBlocksInDocumentOrder(state)) {
    if (b.id == start.id) reached = true;
    if (reached && b.type == 'list-item' && b.attrs['listId'] == listId) {
      joining.add(b);
    }
  }
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    for (final b in joining) {
      ops.apply(mergeBlockAttrs(ops.state, b.id, {
        'listId': target,
        if (b.id == start.id) 'listContinue': true,
        if (b.id == start.id) 'listCounterOverride': null,
      }));
    }
    return ops.result;
  });
}

EditorState _restartNumbering(EditorState editor, int start, int now) {
  final focus =
      resolveBlock(editor.state, editor.selection.focus.blockId)?.block;
  if (focus == null || focus.type != 'list-item' || start < 0) return editor;
  final first = _runStart(editor.state, focus);
  return _command(editor, now, (state) {
    final ops = _Ops(state);
    ops.apply(mergeBlockAttrs(ops.state, first.id,
        {'listCounterOverride': start, 'listContinue': null}));
    return ops.result;
  });
}
