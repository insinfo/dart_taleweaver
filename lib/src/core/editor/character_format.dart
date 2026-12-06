/// Reducer helpers for Word-style character formatting: superscript /
/// subscript toggles, a caret's paragraph-mark formatting in an empty
/// paragraph, and the "Maiúsculas e minúsculas" (change case) edit.
library;

import '../cascade/character_attrs.dart';
import '../state/attrs.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_schema.dart';
import '../state/inline_content.dart';
import '../state/mark_attrs.dart';
import '../state/span_iteration.dart';
import '../state/state.dart';
import 'editor_action.dart';
import 'editor_state.dart';
import 'typing_attrs.dart';

/// Whether every text run [span] touches has `attrs[key] == value` (false
/// when it touches no text). Embeds neither count nor block the result.
bool selectionAllHaveAttrValue(
    State state, Span span, String key, Object? value) {
  var saw = false;
  for (final segment in iterateSpan(state, span)) {
    final content = segment.block.inlineContent;
    if (content == null) continue;
    var cursor = 0;
    for (final item in content.items) {
      final length = item is TextItem ? item.text.length : 1;
      if (cursor >= segment.rangeEnd) break;
      final overlaps =
          cursor < segment.rangeEnd && cursor + length > segment.rangeStart;
      if (overlaps && item is TextItem) {
        saw = true;
        if (item.attrs[key] != value) return false;
      }
      cursor += length;
    }
  }
  return saw;
}

/// The attrs a [ToggleVerticalAlignAction] merges: `verticalAlign: value`,
/// or its removal when the selection (the typing attrs at a caret) already
/// has [value].
ReadonlyAttrs toggleVerticalAlignAttrs(EditorState editor, String value) {
  final span = editor.selection;
  final on = isCollapsed(span)
      ? getTypingAttrsFor(
              editor.state, span, editor.storedAttrs)[verticalAlignAttr] ==
          value
      : selectionAllHaveAttrValue(editor.state, span, verticalAlignAttr, value);
  return {verticalAlignAttr: on || !isScriptValue(value) ? null : value};
}

/// A character-format command at a collapsed caret in an EMPTY paragraph:
/// the paragraph mark (`markAttrs`) takes [attrs] too (Word formats the ¶,
/// so the empty line's height, the list marker and the next typed text all
/// follow). Returns the paragraph to write, or null when the caret is not in
/// an empty paragraph or its mark already has those values.
BlockId? emptyParagraphMarkTarget(
    State state, Position caret, ReadonlyAttrs attrs) {
  final block = resolveBlock(state, caret.blockId)?.block;
  final content = block?.inlineContent;
  if (block == null || content == null || content.items.isNotEmpty) {
    return null;
  }
  final isInclusive = inclusiveKeysOf(state.doc);
  if (isInclusive == null) return null;
  final current = block.markAttrs ?? const <String, dynamic>{};
  for (final entry in attrs.entries) {
    if (!isInclusive(entry.key)) continue;
    final value = entry.value;
    if (value == null
        ? current.containsKey(entry.key)
        : current[entry.key] != value) {
      return block.id;
    }
  }
  return null;
}

/// Merges [attrs] into [blockId]'s paragraph mark (`markAttrs`; inclusive
/// keys only, `null` removes).
OperationResult writeParagraphMarkAttrs(
        State state, BlockId blockId, ReadonlyAttrs attrs) =>
    applyOperation(state, (doc) => mergeMarkAttrsInTx(doc, blockId, attrs));

// ---------------------------------------------------------------------------
// Change case
// ---------------------------------------------------------------------------

final RegExp _wordChar = RegExp(r"[\p{L}\p{M}\p{N}'’]", unicode: true);
final RegExp _letter = RegExp(r'\p{L}', unicode: true);

bool _isWordChar(String ch) => _wordChar.hasMatch(ch);

/// The case mode Shift+F3 moves [text] to: UPPER → lower → Title → UPPER.
String nextCycleCaseMode(String text) {
  final hasLower = text != text.toUpperCase();
  final hasUpper = text != text.toLowerCase();
  if (!hasLower && hasUpper) return 'lower';
  if (hasLower && !hasUpper) return 'title';
  return 'upper';
}

/// [text] with units `[start, end)` rewritten in case [mode] (`sentence`,
/// `lower`, `upper`, `title`, `toggle`). Units outside the range give the
/// word / sentence context. Every UTF-16 unit keeps its index: a letter
/// whose case mapping changes length (e.g. `ß` → `SS`) is left as is.
String changeCaseInRange(String text, int start, int end, String mode) {
  final out = StringBuffer(text.substring(0, start));
  // Sentence context: the range starts a sentence when only whitespace (or
  // nothing) separates it from the block start / a sentence terminator.
  var sentenceStart = true;
  for (var i = start - 1; i >= 0; i--) {
    final ch = text[i];
    if (ch.trim().isEmpty) continue;
    sentenceStart = '.!?…'.contains(ch);
    break;
  }
  var pendingTerminator = false;
  for (var i = start; i < end; i++) {
    final ch = text[i];
    final prev = i > 0 ? text[i - 1] : '';
    String next;
    switch (mode) {
      case 'upper':
        next = ch.toUpperCase();
      case 'lower':
        next = ch.toLowerCase();
      case 'toggle':
        final up = ch.toUpperCase();
        next = up != ch ? up : ch.toLowerCase();
      case 'title':
        next = _isWordChar(prev) ? ch.toLowerCase() : ch.toUpperCase();
      case 'sentence':
        if (_letter.hasMatch(ch)) {
          next = sentenceStart ? ch.toUpperCase() : ch.toLowerCase();
          sentenceStart = false;
          pendingTerminator = false;
        } else {
          next = ch;
          if ('.!?…'.contains(ch)) {
            pendingTerminator = true;
          } else if (ch.trim().isEmpty && pendingTerminator) {
            sentenceStart = true;
            pendingTerminator = false;
          }
        }
      default:
        next = ch;
    }
    out.write(next.length == 1 ? next : ch);
  }
  out.write(text.substring(end));
  return out.toString();
}

/// The units of a block's inline content as one string (an embed is one
/// U+FFFC unit), so offsets index it directly.
String _blockText(List<InlineItem> items) {
  final buffer = StringBuffer();
  for (final item in items) {
    buffer.write(item is TextItem ? item.text : '￼');
  }
  return buffer.toString();
}

/// The word around [offset] in [text], or null when the caret touches none.
({int start, int end})? _wordAround(String text, int offset) {
  var start = offset;
  var end = offset;
  while (start > 0 && _isWordChar(text[start - 1])) {
    start--;
  }
  while (end < text.length && _isWordChar(text[end])) {
    end++;
  }
  return start == end ? null : (start: start, end: end);
}

const Set<String> _caseModes = {
  'sentence',
  'lower',
  'upper',
  'title',
  'toggle',
  'cycle',
};

/// Reduces a [ChangeCaseAction]: the selected text (or the word at a
/// caret) changes case in place, keeping every run's formatting and the
/// selection. A no-op while suggesting (a case change is not tracked) or
/// when no letter changes.
EditorState reduceChangeCase(
  EditorState editor,
  ChangeCaseAction action,
  EditorConfig config,
  int now,
) {
  if (!_caseModes.contains(action.mode) || config.suggestingAuthor != null) {
    return editor;
  }
  final state = editor.state;
  final selection = editor.selection;
  final ranges = <({BlockId id, List<InlineItem> items, int start, int end})>[];
  if (isCollapsed(selection)) {
    final block = resolveBlock(state, selection.focus.blockId)?.block;
    final items = block?.inlineContent?.items;
    if (block == null || items == null) return editor;
    final word = _wordAround(_blockText(items), selection.focus.offset);
    if (word == null) return editor;
    ranges.add((id: block.id, items: items, start: word.start, end: word.end));
  } else {
    for (final segment in iterateSpan(state, selection)) {
      final items = segment.block.inlineContent?.items;
      if (items == null || segment.rangeStart >= segment.rangeEnd) continue;
      ranges.add((
        id: segment.block.id,
        items: items,
        start: segment.rangeStart,
        end: segment.rangeEnd,
      ));
    }
  }
  if (ranges.isEmpty) return editor;

  var mode = action.mode;
  if (mode == 'cycle') {
    final selected = StringBuffer();
    for (final r in ranges) {
      selected.write(_blockText(r.items).substring(r.start, r.end));
    }
    mode = nextCycleCaseMode(selected.toString());
  }

  final writes = <BlockId, List<InlineItem>>{};
  for (final r in ranges) {
    final text = _blockText(r.items);
    final changed = changeCaseInRange(text, r.start, r.end, mode);
    if (changed == text) continue;
    final items = <InlineItem>[];
    var cursor = 0;
    for (final item in r.items) {
      if (item is TextItem) {
        final end = cursor + item.text.length;
        final replacement = changed.substring(cursor, end);
        items.add(replacement == item.text
            ? item
            : TextItem(text: replacement, attrs: item.attrs));
        cursor = end;
      } else {
        items.add(item);
        cursor += 1;
      }
    }
    writes[r.id] = items;
  }
  if (writes.isEmpty) return editor;

  editor.history.beginCoalescedCapture(
      selectionBefore: selection, coalesceKey: 'command', timestampMs: now);
  final result = applyOperation(state, (doc) {
    for (final entry in writes.entries) {
      final id = entry.key.value;
      final map = doc.getBlockMap(id) ??
          doc.getEmbedContentMap(id) ??
          doc.getTemplateContentMap(id);
      if (map == null) continue;
      map[BlockFields.inlineContent] = InlineContent(entry.value);
      doc.markDirty(id);
    }
  });
  editor.history.commit(selectionAfter: selection);
  return EditorState(
    state: result.state,
    selection: selection,
    history: editor.history,
    containerWidth: editor.containerWidth,
    lastDirtyIds: result.dirtyIds,
  );
}
