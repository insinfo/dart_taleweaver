// Parity port of `editor/set-selection-cross-context.test.ts` (#424).
//
// Divergences: TS dev-throws by default (`isDevMode()`); Dart defaults to
// the production no-op, so the throw cases opt into `editorDevMode` (and
// the production no-op is pinned too). No implicit final section: a
// top-level block's parent is the root.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_dev_mode.dart';
import 'package:taleweaver/src/core/state/active_formatting.dart';
import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

(Editor, BlockId, BlockId) _withFootnote() {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('abc'));
  final hostId = editor.selection.focus.blockId;
  editor.dispatch(const InsertFootnoteAction());
  return (editor, hostId, editor.selection.focus.blockId);
}

(Editor, BlockId, int) _withFootnoteBodyText(String text) {
  final (editor, _, _) = _withFootnote();
  editor.dispatch(InsertTextAction(text));
  final bodyBlockId = editor.selection.focus.blockId;
  final bodyRoot = selectionContextOf(editor.document, bodyBlockId)!;
  final block = resolveBlock(editor.document, bodyBlockId)!.block;
  return (editor, bodyRoot, inlineContentLength(block.inlineContent!));
}

void main() {
  group('#424 — SET_SELECTION rejects cross-context spans', () {
    setUp(() => editorDevMode = true);
    tearDown(() => editorDevMode = false);

    test('throws in dev mode when anchor and focus are in different contexts',
        () {
      final (editor, hostId, bodyId) = _withFootnote();
      expect(selectionContextOf(editor.document, hostId), isNotNull);
      expect(selectionContextOf(editor.document, bodyId), isNotNull);
      expect(selectionContextOf(editor.document, hostId),
          isNot(selectionContextOf(editor.document, bodyId)));
      expect(
          () => editor.dispatch(SetSelectionAction(span(hostId, 0, bodyId, 0))),
          throwsA(predicate((e) => '$e'.contains('cross-context'))));
    });

    test('throws when a block id is unknown (null context)', () {
      final (editor, hostId, _) = _withFootnote();
      expect(
          () => editor.dispatch(SetSelectionAction(
              span(hostId, 0, const BlockId('no-such-block'), 0))),
          throwsA(predicate((e) => '$e'.contains('cross-context'))));
    });

    test('production (non-dev) refuses the span and keeps the prior selection',
        () {
      editorDevMode = false;
      final (editor, hostId, bodyId) = _withFootnote();
      final before = editor.selection;
      editor.dispatch(SetSelectionAction(span(hostId, 0, bodyId, 0)));
      expect(editor.selection, before);
    });

    test('accepts an in-context span and updates the selection normally', () {
      final (editor, hostId, _) = _withFootnote();
      editor.dispatch(SetSelectionAction(span(hostId, 0, hostId, 3)));
      expect(editor.selection.anchor, pos(hostId, 0));
      expect(editor.selection.focus, pos(hostId, 3));
    });

    test('accepts an in-context span entirely inside a footnote body', () {
      final (editor, _, bodyId) = _withFootnote();
      editor.dispatch(SetSelectionAction(caret(bodyId, 0)));
      expect(editor.selection.focus.blockId, bodyId);
    });
  });

  group("document-boundary handlers stay in the caret's selection context", () {
    test(
        'EXPAND_DOCUMENT_BOUNDARY end from a footnote keeps both endpoints in '
        'the footnote', () {
      final (editor, bodyRoot, bodyLength) = _withFootnoteBodyText('note text');
      editor.dispatch(const ExpandDocumentBoundaryAction('end'));
      final anchorCtx =
          selectionContextOf(editor.document, editor.selection.anchor.blockId);
      final focusCtx =
          selectionContextOf(editor.document, editor.selection.focus.blockId);
      expect(anchorCtx, bodyRoot);
      expect(focusCtx, bodyRoot);
      expect(editor.selection.focus.offset, bodyLength);
      expect(() => getActiveFormatting(editor.document, editor.selection),
          returnsNormally);
    });

    test(
        'EXPAND_DOCUMENT_BOUNDARY start from a footnote keeps both endpoints '
        'in the footnote', () {
      final (editor, bodyRoot, _) = _withFootnoteBodyText('note text');
      editor.dispatch(const ExpandDocumentBoundaryAction('start'));
      expect(
          selectionContextOf(editor.document, editor.selection.anchor.blockId),
          bodyRoot);
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          bodyRoot);
      expect(editor.selection.focus.offset, 0);
      expect(() => getActiveFormatting(editor.document, editor.selection),
          returnsNormally);
    });

    test(
        "MOVE_DOCUMENT_BOUNDARY end from a footnote collapses at the "
        "footnote's last position", () {
      final (editor, bodyRoot, bodyLength) = _withFootnoteBodyText('note text');
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          bodyRoot);
      expect(editor.selection.anchor, editor.selection.focus);
      expect(editor.selection.focus.offset, bodyLength);
    });

    test(
        "MOVE_DOCUMENT_BOUNDARY start from a footnote collapses at the "
        "footnote's first position", () {
      final (editor, bodyRoot, _) = _withFootnoteBodyText('note text');
      editor.dispatch(const MoveDocumentBoundaryAction('start'));
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          bodyRoot);
      expect(editor.selection.anchor, editor.selection.focus);
      expect(editor.selection.focus.offset, 0);
    });

    test(
        'EXPAND_DOCUMENT_BOUNDARY from a MAIN-tree caret still spans the '
        'whole main document', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('first'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('second'));
      final mainRoot = editor.document.rootId;
      editor.dispatch(const ExpandDocumentBoundaryAction('start'));
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          mainRoot);
      expect(editor.selection.focus.offset, 0);
      final firstBlock =
          resolveBlock(editor.document, editor.selection.focus.blockId)!.block;
      // No implicit final section: the parent is the root.
      expect(firstBlock.parentId, mainRoot);
      expect(firstBlock.prevSiblingId, isNull);
    });

    test(
        'MOVE_DOCUMENT_BOUNDARY from a MAIN-tree caret still moves to the '
        'main document end', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('first'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('second'));
      final mainRoot = editor.document.rootId;
      editor.dispatch(const MoveDocumentBoundaryAction('start'));
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      expect(
          selectionContextOf(editor.document, editor.selection.focus.blockId),
          mainRoot);
      expect(editor.selection.anchor, editor.selection.focus);
      final lastBlock =
          resolveBlock(editor.document, editor.selection.focus.blockId)!.block;
      expect(editor.selection.focus.offset,
          inlineContentLength(lastBlock.inlineContent!));
    });
  });
}
