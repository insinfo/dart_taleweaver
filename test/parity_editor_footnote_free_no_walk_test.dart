// Parity port of `editor/footnote-free-no-walk.test.ts` (FN-8).
//
// Drives the render pipeline the way the layout driver's incremental cycle
// does (`renderStateIncremental(prev: …, dirtyIds: editor.lastDirtyIds)`):
// a skipped anchor walk reuses the previous cycle's anchor array BY
// REFERENCE; a re-walk produces a fresh one.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

RenderOutput _renderFull(State document) =>
    renderState(document, componentRegistry, attrs: attrRegistry);

RenderOutput _renderIncrementalCycle(
        State document, RenderOutput prev, Set<BlockId> dirtyIds) =>
    renderStateIncremental(document, componentRegistry,
        prev: prev, dirtyIds: dirtyIds, attrs: attrRegistry);

void main() {
  group('FN-8 — editor rebuild skips the anchor walk for footnote-free docs',
      () {
    test(
        'REUSES the cached anchor array during a footnote-free incremental '
        'update', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('abc'));
      final prev = _renderFull(editor.document);
      editor.dispatch(const InsertTextAction('d'));
      final rendered = _renderIncrementalCycle(
          editor.document, prev, editor.lastDirtyIds ?? <BlockId>{});
      expect(identical(rendered.footnoteAnchors, prev.footnoteAnchors), isTrue);
    });

    test('RE-WALKS (fresh anchor array) when an edit changes the anchor set',
        () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('abc'));
      final hostId = editor.selection.focus.blockId;
      editor.dispatch(const InsertFootnoteAction());
      withSelection(editor, caret(hostId, 4));
      final prev = _renderFull(editor.document);
      editor.dispatch(const InsertFootnoteAction());
      final rendered = _renderIncrementalCycle(
          editor.document, prev, editor.lastDirtyIds ?? <BlockId>{});
      expect(
          identical(rendered.footnoteAnchors, prev.footnoteAnchors), isFalse);
    });

    test(
        'REUSES the cached anchors when typing in a footnote body (anchors '
        'unchanged)', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('abc'));
      editor.dispatch(const InsertFootnoteAction());
      final prev = _renderFull(editor.document);
      editor.dispatch(const InsertTextAction('d'));
      final rendered = _renderIncrementalCycle(
          editor.document, prev, editor.lastDirtyIds ?? <BlockId>{});
      expect(identical(rendered.footnoteAnchors, prev.footnoteAnchors), isTrue);
    });
  });
}
