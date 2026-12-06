// Randomized checks of the selective TwUndoManager (tw_doc counterpart of
// Y.UndoManager):
// - a single editor's undo-all / redo-all is exact;
// - with two editors over one shared TwDoc, undoing one editor's own typing
//   removes exactly its characters and keeps every character the peer typed,
//   and the block tree stays consistent through undo and redo.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';

import 'support/editor_core_helpers.dart';

String _json(TwDoc doc) => jsonEncode(_canon(doc.toJson()));

Object? _canon(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: _canon(v[k])};
  }
  if (v is List) return v.map(_canon).toList();
  return v;
}

/// Leaf paragraphs in document order with their text.
List<(BlockId, String)> _leaves(State s) {
  final out = <(BlockId, String)>[];
  void walk(BlockId? id) {
    final seen = <BlockId>{};
    for (var cur = id; cur != null && seen.add(cur);) {
      final b = getBlock(s, cur);
      if (b == null) return;
      if (b.inlineContent != null) {
        out.add((
          b.id,
          b.inlineContent!.items.map((i) => i is TextItem ? i.text : '￼').join()
        ));
      } else {
        walk(b.firstChildId);
      }
      cur = b.nextSiblingId;
    }
  }

  walk(getBlock(s, s.rootId)?.firstChildId);
  return out;
}

/// Every block reachable from the root, links mutually consistent, and no
/// stray entry in the table.
void _expectConsistentTree(TwDoc doc, String rootId) {
  final blocks = doc.blocks;
  final reached = <String>{};
  void walk(String parent) {
    expect(reached.add(parent), isTrue, reason: 'cycle at $parent');
    final p = blocks[parent]!;
    String? prev;
    var cur = p[BlockFields.firstChildId] as String?;
    while (cur != null) {
      final c = blocks[cur];
      expect(c, isNotNull, reason: 'dangling child $cur of $parent');
      expect(c![BlockFields.parentId], parent, reason: 'parent of $cur');
      expect(c[BlockFields.prevSiblingId], prev, reason: 'prev of $cur');
      walk(cur);
      prev = cur;
      cur = c[BlockFields.nextSiblingId] as String?;
    }
    expect(p[BlockFields.lastChildId], prev, reason: 'last child of $parent');
  }

  walk(rootId);
  expect(reached, blocks.keys.toSet(), reason: 'unreachable blocks');
}

Position _randomPos(math.Random r, State s) {
  final leaves = _leaves(s);
  final (id, text) = leaves[r.nextInt(leaves.length)];
  return Position(blockId: id, offset: r.nextInt(text.length + 1));
}

List<EditorAction> _randomEdit(math.Random r, State s, String alphabet) {
  final a = _randomPos(r, s);
  switch (r.nextInt(7)) {
    case 0:
    case 1:
    case 2:
      return [
        SetSelectionAction(Selection(anchor: a, focus: a)),
        InsertTextAction(String.fromCharCodes(List.generate(1 + r.nextInt(3),
            (_) => alphabet.codeUnitAt(r.nextInt(alphabet.length))))),
      ];
    case 3:
      return [
        SetSelectionAction(Selection(anchor: a, focus: a)),
        const SplitNodeAction(),
      ];
    case 4:
      return [
        SetSelectionAction(Selection(anchor: a, focus: a)),
        const DeleteBackwardAction(),
      ];
    case 5:
      final b = _randomPos(r, s);
      return [
        SetSelectionAction(Selection(anchor: a, focus: b)),
        const DeleteBackwardAction(),
      ];
    default:
      final b = Position(
          blockId: a.blockId,
          offset: math.min(a.offset + 1 + r.nextInt(3),
              _leaves(s).firstWhere((l) => l.$1 == a.blockId).$2.length));
      return [
        SetSelectionAction(Selection(anchor: a, focus: b)),
        const ToggleStyleAction('bold'),
      ];
  }
}

void _run(Editor self, Editor? other, List<EditorAction> actions) {
  for (final a in actions) {
    self.dispatch(a);
    final dirty = self.lastDirtyIds;
    if (other != null && dirty != null && dirty.isNotEmpty) {
      other.dispatch(ApplyForeignChangeAction(dirty));
    }
  }
}

void main() {
  final cfg = configWith(containerWidth: 800);

  group('single editor: undo-all / redo-all is exact', () {
    for (var seed = 0; seed < 25; seed++) {
      test('seed $seed', () {
        final r = math.Random(seed);
        final e = createEditor(cfg);
        _run(e, null, const [InsertTextAction('hello world')]);
        e.dispatch(const SetSelectionAction(Selection(
            anchor: Position(blockId: BlockId('x'), offset: 0),
            focus: Position(blockId: BlockId('x'), offset: 0))));
        final start = _json(e.document.doc);
        for (var i = 0; i < 25; i++) {
          _run(e, null, _randomEdit(r, e.document, 'abcxyz'));
        }
        final end = _json(e.document.doc);
        var undos = 0;
        while (e.history.canUndo) {
          e.dispatch(const UndoAction());
          _expectConsistentTree(e.document.doc, e.document.rootId.value);
          undos++;
        }
        // The very first entry (the seed text) is undone too.
        expect(undos, greaterThan(0));
        e.dispatch(const RedoAction());
        expect(_json(e.document.doc), start);
        while (e.history.canRedo) {
          e.dispatch(const RedoAction());
          _expectConsistentTree(e.document.doc, e.document.rootId.value);
        }
        expect(_json(e.document.doc), end);
      });
    }
  });

  group("two editors: B's undo removes only B's typing", () {
    for (var seed = 0; seed < 40; seed++) {
      test('seed $seed', () {
        final r = math.Random(1000 + seed);
        final a = createEditor(cfg);
        _run(a, null, const [InsertTextAction('hello world')]);
        _run(a, null, const [SplitNodeAction()]);
        _run(a, null, const [InsertTextAction('second line')]);
        final b = createEditor(cfg, document: a.document);
        for (var i = 0; i < 20; i++) {
          if (r.nextBool()) {
            // A: anything (lowercase letters).
            _run(a, b, _randomEdit(r, a.document, 'abcdefgh'));
          } else {
            // B: typing only (digits).
            final p = _randomPos(r, b.document);
            _run(b, a, [
              SetSelectionAction(Selection(anchor: p, focus: p)),
              InsertTextAction('${r.nextInt(10)}'),
            ]);
          }
        }
        final root = a.document.rootId.value;
        _expectConsistentTree(a.document.doc, root);
        String all(State s) => _leaves(s).map((l) => l.$2).join('\n');
        final before = all(b.document);
        final lettersBefore = before.replaceAll(RegExp(r'[0-9]'), '');
        while (b.history.canUndo) {
          _run(b, a, const [UndoAction()]);
          _expectConsistentTree(b.document.doc, root);
        }
        final after = all(b.document);
        expect(after.contains(RegExp(r'[0-9]')), isFalse, reason: after);
        expect(after, lettersBefore);
        expect(all(a.document), after);
        while (b.history.canRedo) {
          _run(b, a, const [RedoAction()]);
          _expectConsistentTree(b.document.doc, root);
        }
        expect(all(b.document).replaceAll(RegExp(r'[0-9]'), ''), lettersBefore);
        // Undo after a foreign edit, then A's own history still works.
        while (a.history.canUndo) {
          _run(a, b, const [UndoAction()]);
          _expectConsistentTree(a.document.doc, root);
        }
      });
    }
  });
}
