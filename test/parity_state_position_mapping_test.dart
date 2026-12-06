// Port of `packages/core/src/state/position-mapping.test.ts`.
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _config = EditorConfig();

/// Read every leaf (what a backend render does), so the Document's cache is warm.
void _warm(Editor editor) {
  for (final _ in iterateBlocksInDocumentOrder(editor.document)) {}
}

({Editor next, PositionMapping mapping}) _step(
    Editor editor, EditorAction action) {
  _warm(editor);
  final before = editor.snapshot();
  editor.dispatch(action);
  final dirty = editor.lastDirtyIds;
  final mapping = dirty == null
      ? identityMapping
      : createPositionMapping(before.document, editor.document, dirty,
          before.selection.focus, editor.selection.focus);
  return (next: editor, mapping: mapping);
}

BlockId _firstBlock(Editor editor) =>
    iterateLeafBlocksInDocumentOrder(editor.document).first.id;

Position _pos(BlockId id, int o) => createPosition(id, o);

Editor _at(Editor editor, BlockId id, int offset) {
  final p = _pos(id, offset);
  editor.dispatch(SetSelectionAction(createSpan(p, p)));
  return editor;
}

String _textAt(Editor editor, Position? pos, int length) {
  if (pos == null) throw StateError('unmapped');
  return extractText(
      editor.document, createSpan(pos, _pos(pos.blockId, pos.offset + length)));
}

({Editor editor, BlockId p}) _seeded(String t) {
  final editor = createEditor(_config);
  editor.dispatch(InsertTextAction(t));
  return (editor: editor, p: _firstBlock(editor));
}

void main() {
  group('createPositionMapping', () {
    test('typing before a position shifts it; typing after leaves it', () {
      final s = _seeded('Hello Anna here');
      final anna = _pos(s.p, 6);
      final r = _step(_at(s.editor, s.p, 0), const InsertTextAction('>> '));
      final m = r.mapping.map(anna);
      expect(m.deleted, isFalse);
      expect(_textAt(r.next, m.position, 4), 'Anna');

      final fresh = _seeded('Hello Anna here');
      final after =
          _step(_at(fresh.editor, fresh.p, 15), const InsertTextAction('!'));
      expect(after.mapping.map(_pos(fresh.p, 6)).position, _pos(fresh.p, 6));
    });

    test(
        'assoc decides which side an insertion exactly at the position lands on',
        () {
      final s = _seeded('abcd');
      final r = _step(_at(s.editor, s.p, 2), const InsertTextAction('XY'));
      expect(r.mapping.map(_pos(s.p, 2), Assoc.before).position?.offset, 2);
      expect(r.mapping.map(_pos(s.p, 2), Assoc.after).position?.offset, 4);
    });

    test('the edit hint disambiguates insertion inside repeated text', () {
      final s = _seeded('aaa');
      final r = _step(_at(s.editor, s.p, 1), const InsertTextAction('a'));
      expect(r.mapping.map(_pos(s.p, 2), Assoc.after).position?.offset, 3);
    });

    test(
        'Backspace inside repeated text deletes the char before the caret, not a later twin',
        () {
      final s = _seeded('xoo');
      final r = _step(_at(s.editor, s.p, 2), const DeleteBackwardAction());
      expect(r.mapping.map(_pos(s.p, 2), Assoc.after),
          MappedPosition(position: _pos(s.p, 1), deleted: false));
      expect(r.mapping.map(_pos(s.p, 3), Assoc.before),
          MappedPosition(position: _pos(s.p, 2), deleted: false));
    });

    test(
        'an edit away from the prev caret resolves by the caret it leaves (programmatic delete)',
        () {
      final s = _seeded('in Berlin');
      final atStart = _at(s.editor, s.p, 0);
      final r = _step(
          atStart, DeleteRangeAction(createSpan(_pos(s.p, 2), _pos(s.p, 9))));
      expect(r.mapping.map(_pos(s.p, 3), Assoc.after).position?.offset, 2);
      expect(r.mapping.map(_pos(s.p, 9), Assoc.before).position?.offset, 2);
      expect(r.mapping.map(_pos(s.p, 1), Assoc.after),
          MappedPosition(position: _pos(s.p, 1), deleted: false));
    });

    test(
        'a position inside deleted text is reported deleted; touches() sees the change',
        () {
      final s = _seeded('one two three');
      final r = _step(
          s.editor, DeleteRangeAction(createSpan(_pos(s.p, 4), _pos(s.p, 8))));
      expect(r.mapping.map(_pos(s.p, 5)).deleted, isTrue);
      expect(r.mapping.map(_pos(s.p, 9)).position?.offset, 5);
      expect(r.mapping.touches(_pos(s.p, 3), _pos(s.p, 6)), isTrue);
      expect(r.mapping.touches(_pos(s.p, 0), _pos(s.p, 3)), isFalse);
    });

    test(
        'Enter (split) moves positions before the split point into the new head; the tail keeps the id',
        () {
      final s = _seeded('first Anna second');
      final r = _step(_at(s.editor, s.p, 5), const SplitNodeAction());
      final m = r.mapping.map(_pos(s.p, 6));
      expect(m.deleted, isFalse);
      expect(m.position, _pos(s.p, 1));
      expect(_textAt(r.next, m.position, 4), 'Anna');
      final head = r.mapping.map(_pos(s.p, 2)).position;
      expect(head?.blockId, isNot(s.p));
      expect(head?.offset, 2);
    });

    test(
        'Backspace at a block start (merge) moves positions into the previous block',
        () {
      final s = _seeded('first second');
      final split = _step(_at(s.editor, s.p, 5), const SplitNodeAction()).next;
      final second = split.selection.focus.blockId;
      final r = _step(split, const DeleteBackwardAction());
      final m = r.mapping.map(_pos(second, 1));
      expect(m.position?.blockId, s.p);
      expect(_textAt(r.next, m.position, 5), 'secon');
    });

    test('formatting changes are identity; undo maps back', () {
      final s = _seeded('bold me');
      s.editor
          .dispatch(SetSelectionAction(createSpan(_pos(s.p, 0), _pos(s.p, 4))));
      final bold = _step(s.editor, const ToggleStyleAction('bold'));
      expect(bold.mapping.identity, isTrue);

      final typed =
          _step(_at(bold.next, s.p, 0), const InsertTextAction('xx')).next;
      final undo = _step(typed, const UndoAction());
      expect(undo.mapping.map(_pos(s.p, 7)).position?.offset, 5);
    });
  });

  group('diffRegions', () {
    test('emits separate hunks for disjoint edits (replace-all shape)', () {
      expect(
          diffRegions('cat and cat and cat', 'dog and dog and dog').length, 3);
    });
    test('falls back to one hunk past the distance bound', () {
      final a = 'x' * 2000;
      final b = 'y' * 2000;
      expect(diffRegions(a, b), [(a0: 0, a1: 2000, b0: 0, b1: 2000)]);
    });
  });

  group('createPositionMapping — cold blocks (foreign changes)', () {
    test(
        'a cold block that existed is never mistaken for new when a deleted block preceded it',
        () {
      final prev = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'K', lastChildId: 'Y'),
        buildBlock(
            id: 'K',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'Z',
            inlineContent: inlineContent([text('keep')])),
        buildBlock(
            id: 'Z',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'K',
            nextSiblingId: 'Y',
            inlineContent: inlineContent([text('gone')])),
        buildBlock(
            id: 'Y',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'Z',
            inlineContent: inlineContent([text('tail text')])),
      ]);
      // Warm everything but Y.
      for (final id in ['doc', 'K', 'Z']) {
        getBlock(prev, BlockId(id));
      }
      // The peer's edits, applied through an unrelated State over the same doc.
      final peer = createState(rootId: prev.rootId, doc: prev.doc);
      final r1 = removeBlock(peer, const BlockId('Z'));
      final r2 =
          insertText(r1.state, _pos(const BlockId('Y'), 0), '>> ', const {});
      final dirty = {...r1.dirtyIds, ...r2.dirtyIds};
      final m = createPositionMapping(prev, r2.state, dirty);
      expect(m.map(_pos(const BlockId('Y'), 5)),
          const MappedPosition(position: null, deleted: true));
      expect(m.map(_pos(const BlockId('K'), 2)).position,
          _pos(const BlockId('K'), 2));
    });
  });
}
