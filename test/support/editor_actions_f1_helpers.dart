/// Port of `packages/core/src/editor/actions/test-helpers.ts` — shared by the
/// `parity_editor_actions_*` suites.
///
/// Divergence: the Dart port has no implicit final section, so "the root's
/// section's first child" is simply the root's first top-level block.
library;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

// Re-exports the editor/state core surface the parity suites need (the
// package barrel also pulls browser/digital code, which other ports edit).
export 'package:taleweaver/src/core/cascade/attr_registry.dart';
export 'package:taleweaver/src/core/components/component_registry.dart';
export 'package:taleweaver/src/core/editor/editor.dart';
export 'package:taleweaver/src/core/editor/editor_action.dart';
export 'package:taleweaver/src/core/editor/editor_state.dart';
export 'package:taleweaver/src/core/editor/inline_format_keys.dart';
export 'package:taleweaver/src/core/state/attrs.dart';
export 'package:taleweaver/src/core/state/block.dart';
export 'package:taleweaver/src/core/state/block_id.dart';
export 'package:taleweaver/src/core/state/block_position.dart';
export 'package:taleweaver/src/core/state/block_traversal.dart';
export 'package:taleweaver/src/core/state/history.dart';
export 'package:taleweaver/src/core/state/inline_content.dart';
export 'package:taleweaver/src/core/state/state.dart';
export 'package:taleweaver/src/core/state/suggestions.dart';
export 'package:taleweaver/src/core/state/comments.dart';

final ComponentRegistry componentRegistry = createDefaultComponentRegistry();
final AttrRegistry testAttrRegistry = createDefaultAttrRegistry();

/// The shared reducer config (`config`).
final EditorConfig config = EditorConfig(
  componentRegistry: componentRegistry,
  attrRegistry: testAttrRegistry,
  containerWidth: 200,
);

/// A fresh config with fresh registries (`makeConfig()` in several suites).
EditorConfig makeConfig({
  double containerWidth = 800,
  String? suggestingAuthor,
  int Function()? now,
}) =>
    EditorConfig(
      componentRegistry: createDefaultComponentRegistry(),
      attrRegistry: createDefaultAttrRegistry(),
      containerWidth: containerWidth,
      suggestingAuthor: suggestingAuthor,
      now: now,
    );

/// Plain text of a block (concatenation of its text-item runs).
String getTextOf(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return '';
  return block.inlineContent!.items
      .map((it) => it is TextItem ? it.text : '')
      .join();
}

/// An editor with [text] typed in, caret at end.
Editor stateWithText(String text, [EditorConfig? cfg]) {
  final editor = createEditor(cfg ?? config);
  editor.dispatch(InsertTextAction(text));
  return editor;
}

/// An editor with two paragraphs: "abc" and "def".
Editor stateWithTwoParagraphs([EditorConfig? cfg]) {
  final editor = createEditor(cfg ?? config);
  editor.dispatch(const InsertTextAction('abc'));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('def'));
  return editor;
}

/// Set a specific selection on [editor] (in place; returns it).
Editor withSelection(Editor editor, Selection sel) {
  editor.dispatch(SetSelectionAction(sel));
  return editor;
}

/// Type individual characters one at a time.
Editor typeChars(Editor editor, String chars) {
  for (final ch in chars.split('')) {
    editor.dispatch(InsertTextAction(ch));
  }
  return editor;
}

/// The first top-level body block.
BlockId? firstChildId(State document) {
  final ids = topLevelBlockIds(document);
  return ids.isEmpty ? null : ids.first;
}

/// The top-level body blocks in document order.
List<BlockId> bodyBlockIds(State document) => topLevelBlockIds(document);

/// Block content length (cursor-end positions).
int blockEnd(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return 0;
  return inlineContentLength(block.inlineContent!);
}

/// A collapsed selection at ([id], [offset]).
Selection caret(BlockId id, int offset) =>
    createSpan(createPosition(id, offset), createPosition(id, offset));

/// A selection from ([a], [ao]) to ([f], [fo]).
Selection span(BlockId a, int ao, BlockId f, int fo) =>
    createSpan(createPosition(a, ao), createPosition(f, fo));

/// Text items of [id]'s inline content.
List<TextItem> textItemsOf(State document, BlockId id) => [
      ...?getBlock(document, id)?.inlineContent?.items.whereType<TextItem>(),
    ];

/// `{ ...cfg, suggestingAuthor: author }`.
EditorConfig suggestingConfig(EditorConfig cfg, [String author = 'alice']) =>
    EditorConfig(
      containerWidth: cfg.containerWidth,
      now: cfg.now,
      suggestingAuthor: author,
      componentRegistry: cfg.componentRegistry,
      pageConfig: cfg.pageConfig,
      attrRegistry: cfg.attrRegistry,
      htmlParser: cfg.htmlParser,
      extensions: cfg.extensions,
    );

/// Inline items rendered as text runs / embed types.
List<String> itemKinds(State document, BlockId id) => [
      for (final i in getBlock(document, id)?.inlineContent?.items ??
          const <InlineItem>[])
        i is TextItem ? i.text : (i as EmbedItem).embedType,
    ];

/// The `deletionSuggestionId` carried by the text run covering character
/// [idx] of [paraId], or null.
Object? deletionIdAt(State document, BlockId paraId, int idx) {
  var offset = 0;
  for (final it in getBlock(document, paraId)?.inlineContent?.items ??
      const <InlineItem>[]) {
    if (it is! TextItem) continue;
    if (idx >= offset && idx < offset + it.text.length) {
      return it.attrs['deletionSuggestionId'];
    }
    offset += it.text.length;
  }
  return null;
}

/// The `insertionSuggestionId` carried by the text run covering [idx].
Object? insertionIdAt(State document, BlockId paraId, int idx) {
  var offset = 0;
  for (final it in getBlock(document, paraId)?.inlineContent?.items ??
      const <InlineItem>[]) {
    if (it is! TextItem) continue;
    if (idx >= offset && idx < offset + it.text.length) {
      return it.attrs['insertionSuggestionId'];
    }
    offset += it.text.length;
  }
  return null;
}

/// Whether [blockId]'s ¶ carries a deletion (paragraph-join) tag.
bool joinTagged(State document, BlockId blockId) =>
    getBlock(document, blockId)?.breakSuggestion?.deletionId != null;

/// Two plain paragraphs "abc" / "def" typed in direct mode.
({Editor editor, BlockId firstId, BlockId secondId}) twoParagraphs(
    [EditorConfig? cfg]) {
  final s = stateWithTwoParagraphs(cfg);
  final ids = topLevelBlockIds(s.document);
  return (editor: s, firstId: ids.first, secondId: ids.last);
}
