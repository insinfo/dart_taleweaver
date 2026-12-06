// Parity port of `editor/anchors.test.ts`.
//
// Divergences (accepted): no implicit final section (top-level paragraphs sit
// directly under the root); the "two synced Y.Docs" collaboration cases run
// two editors over ONE shared TwDoc, each reconciling the other's change via
// APPLY_FOREIGN_CHANGE (the tw_doc stand-in for a Yjs provider).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/anchors.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/editor/mapping_log.dart';
import 'package:taleweaver/src/core/perf/perf_trace.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_core_helpers.dart';

class _Harness {
  final Editor editor;
  final MappingLog log = createMappingLog(8);
  final AnchorSet anchors = createAnchorSet();

  _Harness([Editor? e])
      : editor = e ?? createEditor(configWith(containerWidth: 800)) {
    log.reset(editor.document);
  }

  void _advance(EditorSnapshot prev) {
    if (identical(prev.document, editor.document)) return;
    final mapping = transitionMapping(prev, editor);
    log.record(prev.document, editor.document, mapping);
    anchors.advance(prev.document, editor.document, mapping);
  }

  void run(List<EditorAction> actions) {
    for (final a in actions) {
      final prev = editor.snapshot();
      editor.dispatch(a);
      _advance(prev);
    }
  }
}

EditorAction _caret(BlockId id, int o) => SetSelectionAction(caret(id, o));
String _textOf(Editor e, BlockId id) => getTextOf(e.document, id);
List<int> _range(Anchor a) => [a.from.offset, a.to.offset];

List<BlockId> _rootChildren(State s) {
  final ids = <BlockId>[];
  for (var id = getBlock(s, s.rootId)?.firstChildId;
      id != null;
      id = getBlock(s, id)?.nextSiblingId) {
    ids.add(id);
  }
  return ids;
}

/// Peers A and B over one shared TwDoc (see the library comment).
class _Peers {
  final Editor a;
  final _Harness b;
  final BlockId id;
  _Peers(this.a, this.b, this.id);

  void runA(List<EditorAction> actions) {
    for (final action in actions) {
      a.dispatch(action);
      final dirty = a.lastDirtyIds;
      if (dirty != null && dirty.isNotEmpty) {
        b.run([ApplyForeignChangeAction(dirty)]);
      }
    }
  }

  void runB(List<EditorAction> actions) {
    for (final action in actions) {
      b.run([action]);
      final dirty = b.editor.lastDirtyIds;
      if (dirty != null && dirty.isNotEmpty) {
        a.dispatch(ApplyForeignChangeAction(dirty));
      }
    }
  }
}

_Peers _peers(String text) {
  final cfg = configWith(containerWidth: 800);
  final a = createEditor(cfg);
  a.dispatch(InsertTextAction(text));
  final b = _Harness(createEditor(cfg, document: a.document));
  return _Peers(a, b, a.selection.focus.blockId);
}

int _count(String label) {
  for (final e in report().entries) {
    if (e.label == label) return e.count;
  }
  return 0;
}

void main() {
  group('anchors', () {
    test('follow typing in the same block before, inside and after the range',
        () {
      final h = _Harness();
      h.run([const InsertTextAction('hello world')]);
      final id = h.editor.selection.focus.blockId;
      final a = h.anchors.create(h.editor.document, pos(id, 6), pos(id, 11));
      h.run([_caret(id, 0), const InsertTextAction('>> ')]);
      expect(_range(a), [9, 14]);
      h.run([_caret(id, 14), const InsertTextAction('!')]);
      expect(_range(a), [9, 14]);
      expect(a.changed, isFalse);
      h.run([_caret(id, 11), const InsertTextAction('X')]);
      expect(_range(a), [9, 15]);
      expect(a.changed, isTrue);
      expect(a.deleted, isFalse);
    });

    test(
        "an inclusive range takes edge insertions; formatting and "
        "type-then-delete are not 'changed'", () {
      final h = _Harness();
      h.run([const InsertTextAction('abc')]);
      final id = h.editor.selection.focus.blockId;
      final a = h.anchors.create(h.editor.document, pos(id, 1), pos(id, 2),
          const AnchorOptions(inclusive: true));
      h.run([
        SetSelectionAction(span(id, 0, id, 3)),
        const ToggleStyleAction('bold'),
      ]);
      expect(a.changed, isFalse);
      h.run([
        _caret(id, 2),
        const InsertTextAction('Z'),
        const DeleteBackwardAction(),
      ]);
      expect(_range(a), [1, 2]);
      expect(a.changed, isFalse);
      h.run([_caret(id, 2), const InsertTextAction('Q')]);
      expect(_range(a), [1, 3]);
    });

    test(
        'follow block split / merge and paste; deleting the content reports '
        'deleted', () {
      final h = _Harness();
      h.run([const InsertTextAction('one two')]);
      final id = h.editor.selection.focus.blockId;
      final a = h.anchors.create(h.editor.document, pos(id, 4), pos(id, 7));
      h.run([_caret(id, 3), const SplitNodeAction()]);
      final second = h.editor.selection.focus.blockId;
      expect(a.from, pos(second, 1));
      expect(a.to, pos(second, 4));
      h.run([const DeleteBackwardAction()]);
      expect([a.from.blockId, ..._range(a)], [id, 4, 7]);
      h.run([_caret(id, 0), const PasteAction(text: 'x\ny ')]);
      final last = h.editor.selection.focus.blockId;
      expect([a.from.blockId, ..._range(a)], [last, 6, 9]);
      expect(_textOf(h.editor, last).substring(6, 9), 'two');
      h.run([
        SetSelectionAction(span(last, 5, last, 9)),
        const DeleteBackwardAction(),
      ]);
      expect(a.deleted, isTrue);
      expect(a.changed, isTrue);
    });

    test('follow undo / redo and replace-all', () {
      final h = _Harness();
      h.run([const InsertTextAction('cat and cat')]);
      final id = h.editor.selection.focus.blockId;
      final a = h.anchors.create(h.editor.document, pos(id, 4), pos(id, 7));
      h.run([_caret(id, 0), const InsertTextAction('a ')]);
      expect(_range(a), [6, 9]);
      h.run([const UndoAction()]);
      expect(_range(a), [4, 7]);
      h.run([const RedoAction()]);
      expect(_range(a), [6, 9]);
      h.run([
        ReplaceAllAction(findMatches(h.editor.document, 'cat'), 'tiger'),
      ]);
      expect(_textOf(h.editor, id), 'a tiger and tiger');
      expect(_range(a), [8, 11]);
      expect(a.changed, isFalse);
    });

    test('a point anchor follows its assoc; disposed anchors stop', () {
      final h = _Harness();
      h.run([const InsertTextAction('ab')]);
      final id = h.editor.selection.focus.blockId;
      final after = h.anchors.create(h.editor.document, pos(id, 1));
      final before = h.anchors.create(h.editor.document, pos(id, 1), null,
          const AnchorOptions(assoc: Assoc.before));
      final gone = h.anchors.create(h.editor.document, pos(id, 1));
      gone.dispose();
      expect(h.anchors.size, 2);
      h.run([_caret(id, 1), const InsertTextAction('X')]);
      expect(
          [after.from.offset, before.from.offset, gone.from.offset], [2, 1, 1]);
    });

    test(
        'mapPositionFrom maps across many versions; an aged-out version maps '
        'to null', () {
      final h = _Harness();
      h.run([const InsertTextAction('abc')]);
      final id = h.editor.selection.focus.blockId;
      final v0 = h.editor.document;
      for (var i = 0; i < 5; i++) {
        h.run([_caret(id, 0), const InsertTextAction('x')]);
      }
      expect(mapPositionFrom(h.log, h.editor.document, v0, pos(id, 2)),
          MappedPosition(position: pos(id, 7), deleted: false));
      for (var i = 0; i < 10; i++) {
        h.run([const InsertTextAction('y')]);
      }
      expect(mapPositionFrom(h.log, h.editor.document, v0, pos(id, 2)), isNull);
      final v1 = h.editor.document;
      h.run([_caret(id, 1), const InsertTextAction('Z')]);
      final a = h.anchors
          .createAt(h.log, h.editor.document, v1, pos(id, 0), pos(id, 3));
      expect(a == null ? null : [_range(a), a.changed], [
        [0, 4],
        true
      ]);
      expect(
          h.anchors
              .createAt(h.log, h.editor.document, v0, pos(id, 0), pos(id, 1)),
          isNull);
    });
  });

  group('collaboration: APPLY_FOREIGN_CHANGE over a shared document', () {
    test(
        "rebases B's caret for A's edits before / after / at it in the same "
        "block, and moves B's anchors", () {
      final p = _peers('hello world');
      final b = p.b;
      final id = p.id;
      p.runB([_caret(id, 5)]);
      _textOf(b.editor, id);
      final anchor =
          b.anchors.create(b.editor.document, pos(id, 6), pos(id, 11));
      p.runA([_caret(id, 0), const InsertTextAction('Oh, ')]);
      expect(_textOf(b.editor, id), 'Oh, hello world');
      expect(b.editor.selection.focus, pos(id, 9));
      expect(_range(anchor), [10, 15]);
      p.runA([_caret(id, 15), const InsertTextAction('!')]);
      expect(b.editor.selection.focus, pos(id, 9));
      p.runA([_caret(id, 9), const InsertTextAction('XY')]);
      expect(b.editor.selection.focus, pos(id, 9));
      expect(_textOf(b.editor, id), 'Oh, helloXY world!');
      p.runB([const InsertTextAction('_')]);
      expect(_textOf(b.editor, id), 'Oh, hello_XY world!');
    });

    test(
        "when B's caret block is merged away by A, B's caret keeps its "
        'character in the survivor', () {
      final p = _peers('first');
      final b = p.b;
      final id = p.id;
      p.runA([const SplitNodeAction(), const InsertTextAction('second')]);
      final first = getBlock(b.editor.document, id)!.prevSiblingId!;
      p.runB([_caret(first, 3)]);
      _textOf(b.editor, first);
      p.runA([
        SetSelectionAction(span(first, 5, id, 6)),
        const DeleteBackwardAction(),
      ]);
      expect(_textOf(b.editor, id), 'first');
      expect(getBlock(b.editor.document, first), isNull);
      expect(b.editor.selection.focus, pos(id, 3));
    });

    test(
        'a BACKWARD cross-block selection keeps its direction and content '
        'through a peer edit', () {
      final p = _peers('first');
      final b = p.b;
      final id = p.id;
      p.runA([const SplitNodeAction(), const InsertTextAction('second')]);
      final first = getBlock(b.editor.document, id)!.prevSiblingId!;
      p.runB([SetSelectionAction(span(id, 3, first, 2))]);
      _textOf(b.editor, first);
      _textOf(b.editor, id);
      p.runA([_caret(first, 0), const InsertTextAction('>')]);
      expect(b.editor.selection.anchor, pos(id, 3));
      expect(b.editor.selection.focus, pos(first, 3));
    });

    test("a foreign change does not join B's undo history", () {
      final p = _peers('ab');
      final b = p.b;
      final id = p.id;
      p.runB([_caret(id, 2), const InsertTextAction('B')]);
      p.runA([_caret(id, 0), const InsertTextAction('A')]);
      expect(_textOf(b.editor, id), 'AabB');
      p.runB([const UndoAction()]);
      expect(_textOf(b.editor, id), 'Aab');
    },
        skip: 'Yjs-only: needs CRDT-selective undo (a peer edit in the SAME '
            'block); tw_doc undo restores whole-block snapshots');
  });

  group('anchors — review round 1', () {
    (_Harness, BlockId, BlockId, BlockId) threeParagraphs() {
      final h = _Harness();
      h.run([
        const InsertTextAction('Anna'),
        const SplitNodeAction(),
        const InsertTextAction('went'),
        const SplitNodeAction(),
        const InsertTextAction('home'),
      ]);
      // No implicit final section: the paragraphs are the root's children.
      final ids = _rootChildren(h.editor.document);
      return (h, ids[0], ids[1], ids[2]);
    }

    test('a multi-block range sees an edit in a middle block', () {
      final (h, a, b, c) = threeParagraphs();
      final anchor = h.anchors.create(h.editor.document, pos(a, 0), pos(c, 4));
      h.run([_caret(b, 2), const InsertTextAction('XX')]);
      expect(anchor.changed, isTrue);
      expect(anchor.deleted, isFalse);
      expect([anchor.from, anchor.to], [pos(a, 0), pos(c, 4)]);
    });

    test('a multi-block range sees a middle paragraph deleted', () {
      final (h, a, b, c) = threeParagraphs();
      final anchor = h.anchors.create(h.editor.document, pos(a, 0), pos(c, 4));
      h.run([
        SetSelectionAction(span(a, 4, b, 4)),
        const DeleteBackwardAction(),
      ]);
      expect(anchor.changed, isTrue);
      expect(anchor.deleted, isFalse);
    });

    test(
        'a point anchor survives deleting only the character after it '
        '(deleted only when both sides go)', () {
      final h = _Harness();
      h.run([const InsertTextAction('Anna')]);
      final id = h.editor.selection.focus.blockId;
      final v = h.editor.document;
      final p = h.anchors.create(h.editor.document, pos(id, 2));
      h.run([_caret(id, 2), const DeleteForwardAction()]);
      expect([p.deleted, p.from.offset], [false, 2]);
      final late = h.anchors.createAt(h.log, h.editor.document, v, pos(id, 2));
      expect(
          late == null ? null : [late.deleted, late.from.offset], [false, 2]);
      h.run([
        SetSelectionAction(span(id, 1, id, 3)),
        const DeleteBackwardAction(),
      ]);
      expect(p.deleted, isTrue);
    });
  });

  group('anchors — indexing cost', () {
    test(
        'a keystroke outside every multi-paragraph anchor remaps none; inside '
        'one remaps exactly that one', () {
      final h = _Harness();
      h.run([const InsertTextAction('p0')]);
      for (var i = 1; i < 6; i++) {
        h.run([const SplitNodeAction(), InsertTextAction('p$i')]);
      }
      final ids = _rootChildren(h.editor.document);
      final [p0, p1, p2, p3, p4, p5] = ids;
      final a = h.anchors.create(h.editor.document, pos(p0, 0), pos(p2, 2));
      final b = h.anchors.create(h.editor.document, pos(p3, 0), pos(p4, 1));
      int remaps(List<EditorAction> actions) {
        resetPerfTrace();
        setPerfTraceEnabled(true);
        try {
          h.run(actions);
        } finally {
          setPerfTraceEnabled(false);
        }
        return _count('anchors.remapped');
      }

      expect(remaps([_caret(p5, 2), const InsertTextAction('x')]), 0);
      expect(remaps([_caret(p1, 1), const InsertTextAction('y')]), 1);
      expect(a.changed, isTrue);
      expect(b.changed, isFalse);
      expect(remaps([_caret(p4, 0), const InsertTextAction('z')]), 1);
      expect(b.changed, isTrue);
    });

    test(
        'typing inside a long multi-paragraph anchor never re-indexes it '
        '(O(1) per keystroke, not O(span))', () {
      final h = _Harness();
      h.run([const InsertTextAction('p0')]);
      for (var i = 1; i < 300; i++) {
        h.run([const SplitNodeAction(), InsertTextAction('p$i')]);
      }
      final root = getBlock(h.editor.document, h.editor.document.rootId)!;
      final first = root.firstChildId!;
      final last = root.lastChildId!;
      h.anchors.create(h.editor.document, pos(first, 0), pos(last, 2));
      final mid = getBlock(h.editor.document, first)!.nextSiblingId!;
      h.run([_caret(mid, 1)]);
      resetPerfTrace();
      setPerfTraceEnabled(true);
      try {
        for (var i = 0; i < 20; i++) {
          h.run([const InsertTextAction('x')]);
        }
      } finally {
        setPerfTraceEnabled(false);
      }
      expect(_count('anchors.remapped'), 20);
      expect(_count('anchors.reindexed'), 0);
    });
  });
}
