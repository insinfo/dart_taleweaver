/// Editor fixtures — port of `packages/core/src/editor/actions/test-helpers.ts`
/// for the `editor/*.test.ts` parity suites.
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

final ComponentRegistry componentRegistry = createDefaultComponentRegistry();
final AttrRegistry attrRegistry = createDefaultAttrRegistry();

/// `config` — the shared reducer config.
final EditorConfig config = EditorConfig(
  componentRegistry: componentRegistry,
  attrRegistry: attrRegistry,
  containerWidth: 200,
);

/// A copy of [config] with the given overrides.
EditorConfig configWith({
  double? containerWidth,
  int Function()? now,
  String? suggestingAuthor,
}) =>
    EditorConfig(
      componentRegistry: componentRegistry,
      attrRegistry: attrRegistry,
      containerWidth: containerWidth ?? config.containerWidth,
      now: now ?? config.now,
      suggestingAuthor: suggestingAuthor,
    );

/// Plain text of a block (concatenation of its text-item runs).
String getTextOf(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return '';
  return block.inlineContent!.items
      .map((it) => it is TextItem ? it.text : '')
      .join();
}

/// An editor with [text] typed in, cursor at end.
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

Editor withSelection(Editor editor, Selection sel) {
  editor.dispatch(SetSelectionAction(sel));
  return editor;
}

Editor typeChars(Editor editor, String chars) {
  for (final ch in chars.runes) {
    editor.dispatch(InsertTextAction(String.fromCharCode(ch)));
  }
  return editor;
}

/// The first top-level body block.
BlockId? firstChildId(State document) {
  final ids = topLevelBlockIds(document);
  return ids.isEmpty ? null : ids.first;
}

List<BlockId> bodyBlockIds(State document) => topLevelBlockIds(document);

int blockEnd(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return 0;
  return inlineContentLength(block.inlineContent!);
}

Position pos(BlockId id, int offset) => Position(blockId: id, offset: offset);

Selection caret(BlockId id, int offset) =>
    createSpan(pos(id, offset), pos(id, offset));

Selection span(BlockId a, int ao, BlockId f, int fo) =>
    createSpan(pos(a, ao), pos(f, fo));
