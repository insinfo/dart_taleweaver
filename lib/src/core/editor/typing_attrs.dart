/// Word-processor typing attributes (inherited attrs & stored marks).
///
/// Port of `editor/typing-attrs.ts`.
library;

import '../cascade/attr_registry.dart';
import '../cascade/builtin_attrs.dart';
import '../state/attrs.dart';
import '../state/block_compare.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/mark_attrs.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'edit.dart';
import 'editor.dart';

AttrRegistry? _fallbackRegistry;

AttrRegistry _defaultAttrRegistry() {
  if (_fallbackRegistry != null) return _fallbackRegistry!;
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  _fallbackRegistry = reg;
  return reg;
}

AttrRegistry _registryOf(Document document) =>
    attrRegistryOf(document.doc) ?? _defaultAttrRegistry();

const Set<String> _provenanceKeys = {
  insertionSuggestionAttr,
  deletionSuggestionAttr,
};

bool _neverInherited(String key) =>
    _provenanceKeys.contains(key) || isFormattingSuggestionKey(key);

const ReadonlyAttrs _emptyAttrs = <String, dynamic>{};

/// The TEXT runs either side of [offset]. Embeds are skipped.
({TextItem? before, TextItem? after}) _neighbours(
  List<InlineItem> items,
  int offset,
) {
  TextItem? before;
  var pos = 0;
  for (final item in items) {
    if (item is! TextItem) {
      pos += 1;
      continue;
    }
    final end = pos + item.text.length;
    if (end <= offset) {
      before = item;
    } else if (pos >= offset) {
      return (before: before, after: item);
    } else {
      return (before: item, after: item); // offset strictly inside this run
    }
    pos = end;
  }
  return (before: before, after: null);
}

List<InlineItem> _itemsAt(Document document, BlockId blockId) =>
    resolveBlock(document, blockId)?.block.inlineContent?.items ?? const [];

ReadonlyAttrs _emptyParagraphAttrs(Document document, BlockId blockId) =>
    resolveBlock(document, blockId)?.block.markAttrs ?? _emptyAttrs;

/// The attrs text typed at a collapsed caret [pos] inherits.
ReadonlyAttrs inheritedAttrsAt(Document document, Position pos) =>
    _inheritedWith(document, pos, _registryOf(document));

ReadonlyAttrs _inheritedWith(
  Document document,
  Position pos,
  AttrRegistry registry,
) {
  final (:before, :after) =
      _neighbours(_itemsAt(document, pos.blockId), pos.offset);
  final base = before ?? after;
  if (base == null) return _emptyParagraphAttrs(document, pos.blockId);
  final out = <String, dynamic>{};
  for (final key in base.attrs.keys) {
    if (_neverInherited(key)) continue;
    if (!registry.isInclusive(key)) {
      if (registry.isAtomic(key) || before == null || after == null) continue;
      if (!identical(before, after)) {
        final eq = registry.get(key)?.equals ?? deepValueEqual;
        if (!after.attrs.containsKey(key) ||
            !eq(before.attrs[key], after.attrs[key])) {
          continue;
        }
      }
    }
    out[key] = base.attrs[key];
  }
  return Map<String, dynamic>.unmodifiable(out);
}

/// The attrs text typed OVER a selection takes: those of the first selected
/// character, minus atomic marks and provenance.
ReadonlyAttrs _typeOverAttrs(
  Document document,
  Position start,
  AttrRegistry registry,
) {
  final (:before, :after) =
      _neighbours(_itemsAt(document, start.blockId), start.offset);
  if (after == null) return _inheritedWith(document, start, registry);
  final out = <String, dynamic>{};
  for (final key in after.attrs.keys) {
    if (_neverInherited(key) || registry.isAtomic(key)) continue;
    out[key] = after.attrs[key];
  }
  return Map<String, dynamic>.unmodifiable(out);
}

/// The attrs the next typed text gets: the pending `storedAttrs` if any, else
/// the attrs inherited at the caret (or, over a selection, those of its first
/// character).
ReadonlyAttrs getTypingAttrs(Editor editor) =>
    getTypingAttrsFor(editor.document, editor.selection, editor.storedAttrs);

/// Same as [getTypingAttrs], taking explicit document, selection, and storedAttrs.
ReadonlyAttrs getTypingAttrsFor(
  Document document,
  Selection selection,
  ReadonlyAttrs? storedAttrs,
) {
  if (storedAttrs != null) return storedAttrs;
  return isCollapsed(selection)
      ? inheritedAttrsAt(document, selection.focus)
      : _typeOverAttrs(
          document, spanStart(document, selection), _registryOf(document));
}

/// A format command at a collapsed caret: record [delta] (merged over the current
/// typing attrs; `null` values remove) as the pending typing attrs.
Edit storeTypingAttrs(Editor editor, ReadonlyAttrs delta) =>
    Edit(storedAttrs: mergeAttrs(getTypingAttrs(editor), delta));

/// The attrs text written over `[from, to]` takes, as if typed there.
ReadonlyAttrs replacementAttrs(Document document, Position from, Position to) {
  return from.blockId == to.blockId && from.offset == to.offset
      ? inheritedAttrsAt(document, from)
      : _typeOverAttrs(document, from, _registryOf(document));
}
