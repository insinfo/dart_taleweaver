// Parity port of `editor/undo-collab.test.ts`.
//
// Divergence (accepted): the TS suite drives two Y.Docs synced through Yjs
// updates; undo is CRDT-selective (Y.UndoManager reverts only the local
// client's items) and undo selections are RelativePosition-anchored. The Dart
// port has one TwDoc with snapshot-based undo (tw_undo_manager.dart), so peers
// are simulated as two editors over the SAME TwDoc, each reconciling the
// other's change through APPLY_FOREIGN_CHANGE. Cases that depend on CRDT
// selective undo / RelativePosition anchoring are skipped.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

const _crdt = 'Yjs-only: needs CRDT-selective undo (Y.UndoManager) / '
    'RelativePosition-anchored undo selections; tw_doc undo is '
    'snapshot-based';

class _Peers {
  final Editor a;
  final Editor b;
  final BlockId id;
  _Peers(this.a, this.b, this.id);

  void _run(Editor self, Editor other, List<EditorAction> actions) {
    for (final action in actions) {
      self.dispatch(action);
      final dirty = self.lastDirtyIds;
      if (dirty != null && dirty.isNotEmpty) {
        other.dispatch(ApplyForeignChangeAction(dirty));
      }
    }
  }

  void runA(List<EditorAction> actions) => _run(a, b, actions);
  void runB(List<EditorAction> actions) => _run(b, a, actions);
}

_Peers _peers(String text) {
  final cfg = configWith(containerWidth: 800);
  final a = createEditor(cfg);
  if (text.isNotEmpty) a.dispatch(InsertTextAction(text));
  final b = createEditor(cfg, document: a.document);
  return _Peers(a, b, a.selection.focus.blockId);
}

EditorAction _caret(BlockId id, int offset) =>
    SetSelectionAction(caret(id, offset));

void main() {
  group("undo survives a peer's formatting (T6)", () {
    test(
        "B types 'hello'; A bolds 'ell'; B's UNDO removes the typing and "
        'leaves no bold', () {
      final p = _peers('');
      p.runB([_caret(p.id, 0), const InsertTextAction('hello')]);
      p.runA([
        SetSelectionAction(span(p.id, 1, p.id, 4)),
        const ToggleStyleAction('bold'),
      ]);
      expect(
          getBlock(p.b.document, p.id)!
              .inlineContent!
              .items
              .any((i) => i.attrs['bold'] == true),
          isTrue);
      p.runB([const UndoAction()]);
      expect(getTextOf(p.b.document, p.id), '');
    });
  });

  group("undo after a peer's change elsewhere", () {
    test(
        "B's UNDO keeps a peer's edit in another paragraph (history follows "
        "the peer's change)", () {
      final p = _peers('one');
      p.runA([
        _caret(p.id, 3),
        const SplitNodeAction(),
        const InsertTextAction('two'),
      ]);
      final first = getBlock(p.a.document, p.id)!.prevSiblingId!;
      p.runB([_caret(p.id, 1), _caret(first, 3), const InsertTextAction('X')]);
      p.runA([_caret(p.id, 3), const InsertTextAction('Y')]);
      expect(getTextOf(p.b.document, p.id), 'twoY');
      p.runB([const UndoAction()]);
      expect(getTextOf(p.b.document, first), 'one');
      expect(getTextOf(p.b.document, p.id), 'twoY');
    }, skip: _crdt);
  });

  group('undo selections are CRDT-anchored (T6)', () {
    test(
        "a peer's insert BEFORE the stored caret: undo restores the caret at "
        'its character, not a stale offset', () {
      final p = _peers('world');
      p.runB([_caret(p.id, 2), const InsertTextAction('Z')]);
      p.runA([_caret(p.id, 0), const InsertTextAction('XX')]);
      p.runB([const UndoAction()]);
      expect(getTextOf(p.b.document, p.id), 'XXworld');
      expect(p.b.selection.focus, pos(p.id, 4));
    }, skip: _crdt);

    test(
        'a caret at the END of the block anchors to its left char: a peer '
        'append after it does not move the restored caret', () {
      final p = _peers('world');
      p.runB([_caret(p.id, 5), const InsertTextAction('Z')]);
      p.runA([_caret(p.id, 6), const InsertTextAction('XX')]);
      p.runB([const UndoAction()]);
      expect(getTextOf(p.b.document, p.id), 'worldXX');
      expect(p.b.selection.focus, pos(p.id, 5));
      p.runB([const RedoAction()]);
      expect(getTextOf(p.b.document, p.id), 'worldZXX');
      expect(p.b.selection.focus, pos(p.id, 6));
    }, skip: _crdt);

    test(
        "a peer split AFTER the caret's character keeps the restored caret on "
        'it', () {
      final q = _peers('abcdef');
      q.runB([_caret(q.id, 2), const InsertTextAction('Z')]);
      q.runA([_caret(q.id, 5), const SplitNodeAction()]);
      final head = getBlock(q.b.document, q.id)!.prevSiblingId!;
      q.runB([const UndoAction()]);
      expect(getTextOf(q.b.document, head), 'abcd');
      expect(q.b.selection.focus, pos(head, 2));
    }, skip: _crdt);

    test(
        "a peer deleting the caret's anchor character: undo falls back to its "
        'own caret', () {
      final p = _peers('abcdef');
      p.runB([_caret(p.id, 4), const InsertTextAction('Z')]);
      p.runA([
        SetSelectionAction(span(p.id, 3, p.id, 4)),
        const DeleteBackwardAction(),
        _caret(p.id, 0),
        const InsertTextAction('XX'),
      ]);
      p.runB([const UndoAction()]);
      expect(getTextOf(p.b.document, p.id), 'XXabcef');
      expect(p.b.selection.focus, pos(p.id, 5));
    }, skip: _crdt);

    test(
        "a stored selection whose block is gone falls back to the undo's own "
        'rebased caret', () {
      final p = _peers('first');
      p.runA([const SplitNodeAction(), const InsertTextAction('second')]);
      final first = getBlock(p.b.document, p.id)!.prevSiblingId!;
      p.runB([_caret(first, 3), const InsertTextAction('Q')]);
      p.runA([
        SetSelectionAction(span(first, 6, p.id, 6)),
        const DeleteBackwardAction(),
      ]);
      expect(getBlock(p.b.document, first), isNull);
      p.runB([const UndoAction()]);
      final focus = p.b.selection.focus;
      expect(getBlock(p.b.document, focus.blockId), isNotNull);
      expect(focus.blockId, p.id);
    }, skip: _crdt);
  });

  group('foreign-change rebasing snaps to grapheme boundaries (T6)', () {
    test(
        "a peer combining mark inserted right after B's caret: the caret "
        'snaps to the cluster start', () {
      final p = _peers('ex');
      p.runB([_caret(p.id, 1)]);
      p.runA([_caret(p.id, 1), const InsertTextAction('́')]);
      expect(p.b.selection.focus, pos(p.id, 0));
    });
  });

  group('bookmarks: a selective undo of a cut after the paste', () {
    test(
        'A cuts the bookmarked text, B pastes it, A undoes only the cut: both '
        'pairs live, the EARLIER one pairs',
        () {},
        skip: _crdt);
  });
}
