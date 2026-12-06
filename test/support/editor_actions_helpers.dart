/// Port of `packages/core/src/editor/actions/test-helpers.ts` — shared by the
/// `test/parity_editor_actions_*_test.dart` suites.
///
/// Divergence: the Dart document has no implicit final section, so the
/// "body root" of an empty document is the document root itself
/// ([bodyRootOf]).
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

final componentRegistry = createDefaultComponentRegistry();
final testAttrRegistry = createDefaultAttrRegistry();

final EditorConfig config = EditorConfig(
  componentRegistry: componentRegistry,
  attrRegistry: testAttrRegistry,
  containerWidth: 200,
);

/// [config] with suggesting mode on (`suggestingAuthor`).
EditorConfig suggestingConfig([String author = 'alice']) => EditorConfig(
      componentRegistry: componentRegistry,
      attrRegistry: testAttrRegistry,
      containerWidth: 200,
      suggestingAuthor: author,
    );

/// Plain text of a block (concatenation of its text-item runs).
String getTextOf(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return '';
  return block.inlineContent!.items
      .whereType<TextItem>()
      .map((t) => t.text)
      .join();
}

Editor newEditor([EditorConfig? c, State? document]) =>
    createEditor(c ?? config, document: document);

/// An editor with [text] typed in, caret at end.
Editor stateWithText(String text, [EditorConfig? c]) {
  final editor = newEditor(c);
  editor.dispatch(InsertTextAction(text));
  return editor;
}

/// Two paragraphs: "abc" and "def".
Editor stateWithTwoParagraphs([EditorConfig? c]) {
  final editor = newEditor(c);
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

List<BlockId> bodyBlockIds(State document) => topLevelBlockIds(document);

int blockEnd(State document, BlockId blockId) {
  final block = getBlock(document, blockId);
  if (block == null || block.inlineContent == null) return 0;
  return inlineContentLength(block.inlineContent!);
}

/// The container that holds the body blocks of an unsectioned document
/// (upstream: `finalSectionOf(document)`; Dart: the root).
BlockId bodyRootOf(State document) => document.rootId;

/// A collapsed caret.
Selection caret(BlockId id, int offset) =>
    createSpan(createPosition(id, offset), createPosition(id, offset));

Selection span(BlockId a, int ao, BlockId f, int fo) =>
    createSpan(createPosition(a, ao), createPosition(f, fo));

/// Children of [parent] in sibling order.
List<BlockId> childIds(State document, BlockId parent) {
  final out = <BlockId>[];
  var id = getBlock(document, parent)?.firstChildId;
  while (id != null) {
    out.add(id);
    id = getBlock(document, id)?.nextSiblingId;
  }
  return out;
}

List<String> childTypes(State document, BlockId parent) => [
      for (final id in childIds(document, parent))
        getBlock(document, id)?.type ?? '?'
    ];
