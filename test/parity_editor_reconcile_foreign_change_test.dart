// Parity port of `editor/reconcile-foreign-change.test.ts` (live-collab P1).
//
// TS `reconcileForeignChange(editor, dirtyIds)` mutates the `Editor` in
// place; the Dart counterpart is `reconcileEditorForeignChange` (the
// immutable `reconcileForeignChange(EditorState, …)` is covered too). A peer
// write is an `applyOperation` on the shared TwDoc under a foreign origin.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/reconcile_foreign_change.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/collab.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_core_helpers.dart';

const _p1 = BlockId('p1');
const _p2 = BlockId('p2');

State _makeDocument() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
        id: 'p1',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: 'p2',
        inlineContent: inlineContent([text('one')]),
      ),
      buildBlock(
        id: 'p2',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'p1',
        inlineContent: inlineContent([text('two')]),
      ),
    ]);

Editor _editor() =>
    createEditor(config, document: _makeDocument(), selection: caret(_p1, 0));

void _peerRetype(State document) => applyOperation(document, (doc) {
      doc.setBlockField('p1', 'type', 'heading');
    }, origin: 'peerA');

void main() {
  group('reconcileForeignChange (live-collab P1)', () {
    test(
        'applies a foreign block edit so the new state reads the live '
        'document mutation', () {
      final editor = _editor();
      expect(getBlock(editor.document, _p1)?.type, 'paragraph');
      final dirty = <BlockId>[];
      final unsub =
          subscribeForeignChanges(editor.document, 'self', dirty.addAll);
      _peerRetype(editor.document);
      unsub();
      final dirtyIds = dirty.toSet();
      expect(dirtyIds.contains(_p1), isTrue);

      final stale = editor.document;
      reconcileEditorForeignChange(editor, dirtyIds);
      expect(getBlock(stale, _p1)?.type, 'paragraph');
      expect(getBlock(editor.document, _p1)?.type, 'heading');
    });

    test(
        'keeps an untouched sibling block reference-equal (structural sharing)',
        () {
      final editor = _editor();
      final p2Before = getBlock(editor.document, _p2);
      expect(p2Before?.type, 'paragraph');
      _peerRetype(editor.document);
      reconcileEditorForeignChange(editor, {_p1});
      expect(identical(getBlock(editor.document, _p2), p2Before), isTrue);
    });

    test(
        'sets lastDirtyIds to the foreign set and passes selection + history '
        'through', () {
      final editor = _editor();
      final dirtyIds = {_p1};
      final before = editor.internalFields.copy();
      reconcileEditorForeignChange(editor, dirtyIds);
      expect(editor.lastDirtyIds, dirtyIds);
      expect(identical(editor.selection, before.selection), isTrue);
      expect(identical(editor.history, before.history), isTrue);
      expect(editor.containerWidth, before.containerWidth);
    });

    test(
        'clears the stale line-nav goal column + bidi affinities like any '
        'document mutation', () {
      final editor = _editor();
      editor.dispatch(SetSelectionAction(editor.selection,
          targetX: 42, caretAffinity: 'after', anchorAffinity: 'before'));
      expect([editor.targetX, editor.caretAffinity, editor.anchorAffinity],
          [42, 'after', 'before']);
      reconcileEditorForeignChange(editor, {_p1});
      expect(editor.targetX, isNull);
      expect(editor.caretAffinity, isNull);
      expect(editor.anchorAffinity, isNull);
    });

    test('the immutable EditorState seam reads live and clears the view hints',
        () {
      final editor = _editor();
      editor.dispatch(SetSelectionAction(editor.selection,
          targetX: 42, caretAffinity: 'after', anchorAffinity: 'before'));
      final state = editor.toEditorState();
      _peerRetype(state.state);
      final next = reconcileForeignChange(state, {_p1});
      expect(getBlock(next.state, _p1)?.type, 'heading');
      expect(getBlock(state.state, _p1)?.type, 'paragraph');
      expect(next.lastDirtyIds, {_p1});
      expect(identical(next.selection, state.selection), isTrue);
      expect([next.targetX, next.caretAffinity, next.anchorAffinity],
          [null, null, null]);
    });
  });

  group('clearTransientViewState (shared stale-on-mutation home)', () {
    test('clears targetX + bidi affinities, leaving other fields intact', () {
      final base = _editor();
      base.dispatch(SetSelectionAction(base.selection,
          targetX: 42, caretAffinity: 'after', anchorAffinity: 'before'));
      expect([base.targetX, base.caretAffinity, base.anchorAffinity],
          [42, 'after', 'before']);
      final before = base.internalFields.copy();
      clearTransientViewState(base);
      expect(base.targetX, isNull);
      expect(base.caretAffinity, isNull);
      expect(base.anchorAffinity, isNull);
      expect(identical(base.selection, before.selection), isTrue);
      expect(identical(base.document, before.document), isTrue);
    });

    test('changes nothing when nothing is stale', () {
      final base = _editor();
      final before = base.internalFields.copy();
      clearTransientViewState(base);
      expect(base.targetX, before.targetX);
      expect(base.caretAffinity, before.caretAffinity);
      expect(base.anchorAffinity, before.anchorAffinity);
      expect(identical(base.selection, before.selection), isTrue);
      expect(identical(base.document, before.document), isTrue);
      expect(base.caretPageHint, before.caretPageHint);
      expect(base.storedAttrs, before.storedAttrs);
    });
  });
}
