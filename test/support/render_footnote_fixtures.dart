// Footnote fixtures for the render parity suites (F8 slice): the TS
// `createEditor` + `INSERT_TEXT` / `INSERT_FOOTNOTE` / `SECTION_BREAK`
// dispatch sequences, built directly with state ops.
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'document_builders.dart';

/// A one-paragraph doc "a" + a footnote anchor after it.
({State document, BlockId contentBlockId, BlockId hostBlockId})
    docWithOneFootnote() {
  final base = buildFlowDoc([const P('p', 'a')]);
  final fn = insertFootnote(
      base, createPosition(const BlockId('p'), 1), createTestAllocator('fn'));
  return (
    document: fn.state,
    contentBlockId: fn.bodyRootId,
    hostBlockId: const BlockId('p'),
  );
}

/// Two sections, each holding one paragraph that carries a footnote.
State twoSectionDocWithFootnotes() {
  var state = buildFlowDoc([
    const Sec('s1', [P('a', 'a')]),
    const Sec('s2', [P('b', 'b')]),
  ]);
  final alloc = createTestAllocator('fn');
  state =
      insertFootnote(state, createPosition(const BlockId('a'), 1), alloc).state;
  state =
      insertFootnote(state, createPosition(const BlockId('b'), 1), alloc).state;
  return state;
}

/// The call-marker text of the footnote anchor for [contentBlockId].
String? callMarkerText(RenderNode root, BlockId contentBlockId) {
  String? found;
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.metadata?.embedType == footnoteAnchorEmbedType &&
        node.metadata?.contentBlockId == contentBlockId.value) {
      for (final c in node.children) {
        if (c is TextBox) found = c.text;
      }
    }
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(root);
  return found;
}

/// The body-root `markerText` of the footnote body [contentBlockId].
String? bodyMarkerText(RenderOutput out, BlockId contentBlockId) {
  final body = out.embedContents[contentBlockId];
  if (body is! ElementBox) return null;
  return body.style.markerText;
}
