// Port of `packages/core/src/state/structural-identity.test.ts`.
//
// Only the single-peer cases port: concurrent convergence across Yjs peers,
// CRDT relative positions and remote replays have no tw_doc counterpart
// (accepted divergence); an untracked transaction is applied directly to the
// shared store. The
// undo cases assert the local document (the Dart undo result carries no
// document; the store is re-read).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

BlockId _id(String s) => BlockId(s);
Position _pos(String b, int o) => createPosition(BlockId(b), o);
Selection _caret(String b, int o) => createSpan(_pos(b, o), _pos(b, o));

/// A document `doc` with one paragraph per `(id, text)`.
State _docOf(List<(String, String)> paras,
    [Map<String, Map<String, dynamic>> attrs = const {}]) {
  final ids = [for (final p in paras) p.$1];
  return buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc',
        type: 'document',
        firstChildId: ids.isEmpty ? null : ids.first,
        lastChildId: ids.isEmpty ? null : ids.last),
    for (var k = 0; k < paras.length; k++)
      buildBlock(
        id: paras[k].$1,
        type: 'paragraph',
        attrs: attrs[paras[k].$1],
        parentId: 'doc',
        prevSiblingId: k > 0 ? ids[k - 1] : null,
        nextSiblingId: k + 1 < ids.length ? ids[k + 1] : null,
        inlineContent:
            inlineContent(paras[k].$2.isEmpty ? const [] : [text(paras[k].$2)]),
      ),
  ]);
}

State _live(State s) => createState(rootId: s.rootId, doc: s.doc);

String _textOf(Block? b) => (b?.inlineContent?.items ?? const <InlineItem>[])
    .map((i) => i is TextItem ? i.text : '￼')
    .join();

/// The document's leaf blocks in order as `id:text`, joined by ` | `.
String _read(State s) {
  final out = <String>[];
  void walk(BlockId? bid) {
    for (var cur = bid; cur != null;) {
      final b = getBlock(s, cur);
      if (b == null) throw StateError('dangling $cur');
      if (b.inlineContent != null) {
        out.add('${b.id.value}:${_textOf(b)}');
      } else {
        walk(b.firstChildId);
      }
      cur = b.nextSiblingId;
    }
  }

  walk(getBlock(s, s.rootId)?.firstChildId);
  return out.join(' | ');
}

/// A JSON round trip (the Dart "reload").
State _reload(State s) {
  final ser = createJsonDocumentSerializer(
      allocator: createTestAllocator('rl'),
      blockBlockKindResolver: testResolver);
  return ser.decode(ser.encode(s));
}

void main() {
  group(
      'concurrent structural ops converge with no loss (the head of a split gets the new id, a merge keeps R)',
      () {
    const reason = 'concurrent Yjs peers (sync / clientID) have no tw_doc '
        'counterpart (accepted divergence)';
    for (final name in [
      'A: split × split of one paragraph at different offsets',
      'B: split vs typing in the tail — the typed char stays in the tail block',
      'C: merge vs typing in the right block — nothing lost',
      'D: merge B into A vs split of B — converges, nothing lost',
      'stray: removing the first block while a peer types in it keeps the typed text visible',
      'empty flow: each peer deletes a different one of two paragraphs → one empty paragraph remains',
      "split keeps every character's CRDT identity (a peer's relative position survives)",
    ]) {
      test(name, () {}, skip: reason);
    }
  });

  group('undo is exact across structure (marks are separate items)', () {
    test('type, then an UNTRACKED split → Ctrl+Z removes exactly the typing',
        () {
      final s0 = _docOf([('A', 'abcdef')]);
      final h = createHistory(s0);
      h.beginCoalescedCapture(
          selectionBefore: _caret('A', 6),
          coalesceKey: 'insert',
          timestampMs: 0);
      final typed = insertText(s0, _pos('A', 6), 'XY', const {});
      h.commit(selectionAfter: _caret('A', 8));
      // A foreign (untracked) split in the middle of the typed paragraph.
      final split = splitBlockAtPosition(
          typed.state, _pos('A', 3), createTestAllocator('q'));
      h.advanceDocument(split.state);
      expect(_read(_live(s0)), 'q-0:abc | A:defXY');
      final undone = h.undo();
      expect(undone, isNotNull);
      // The typing is gone; the peer's split survives with its own id (Dart
      // split: the head takes the new id). TS replays the split on a peer
      // doc, whose own tracked split makes its expected text differ.
      expect(_read(_live(s0)), 'q-0:abc | A:def');
      expect(undone!.selection, _caret('A', 3));
    });

    test('own Enter → undo → redo is exact on the local peer and after reload',
        () {
      final s0 = _docOf([('A', 'abcdef')]);
      final h = createHistory(s0);
      h.beginCoalescedCapture(
          selectionBefore: _caret('A', 3),
          coalesceKey: 'command',
          timestampMs: 0);
      splitBlockAtPosition(s0, _pos('A', 3), createTestAllocator('n'));
      h.commit(selectionAfter: _caret('n-0', 0));
      expect(h.undo(), isNotNull);
      expect(_read(_live(s0)), 'A:abcdef');
      expect(h.redo(), isNotNull);
      expect(_read(_live(s0)), 'n-0:abc | A:def');
      expect(_read(_reload(_live(s0))), 'n-0:abc | A:def');
    });

    test(
        'own merge → undo restores the right block with its id and attrs (local, reload)',
        () {
      final s0 = _docOf([
        ('A', 'abc'),
        ('B', 'def')
      ], {
        'B': {'align': 'center'}
      });
      final h = createHistory(s0);
      h.beginCoalescedCapture(
          selectionBefore: _caret('B', 0),
          coalesceKey: 'command',
          timestampMs: 0);
      final merged = mergeAdjacentBlocks(s0, _id('A'), _id('B'));
      h.commit(selectionAfter: _caret('A', 3));
      expect(_read(merged.state), 'B:abcdef');
      expect(h.undo(), isNotNull);
      final undone = _live(s0);
      expect(_read(undone), 'A:abc | B:def');
      expect(getBlock(undone, _id('B'))?.attrs, {'align': 'center'});
      expect(_read(_reload(undone)), 'A:abc | B:def');
    });

    test('range delete across blocks → undo restores both blocks exactly', () {
      final s0 = _docOf([('A', 'abc'), ('B', 'def'), ('C', 'ghi')]);
      final h = createHistory(s0);
      h.beginCoalescedCapture(
          selectionBefore: createSpan(_pos('A', 1), _pos('C', 1)),
          coalesceKey: 'delete',
          timestampMs: 0);
      final del = deleteRange(s0, createSpan(_pos('A', 1), _pos('C', 1)));
      h.commit(selectionAfter: _caret('A', 1));
      expect(_read(del.state), 'C:ahi');
      expect(h.undo(), isNotNull);
      expect(_read(_live(s0)), 'A:abc | B:def | C:ghi');
    });

    test(
        'concurrent undos restoring one mark → no visible empty paragraph (consecutive duplicates join)',
        () {},
        skip: 'concurrent Yjs peers (accepted divergence)');
  });

  group('Enter at offset 0, Word-model Backspace, one-shot attrs', () {
    test(
        'Enter at offset 0 of a non-empty block inserts the new block BEFORE and keeps the old id after',
        () {
      final r = splitBlockAtPosition(
          _docOf([('A', 'abc')]), _pos('A', 0), createTestAllocator('n'));
      expect(_read(r.state), 'n-0: | A:abc');
    });

    test(
        'splitting never copies a one-shot attr (listCounterOverride): it follows the content that carried it',
        () {
      final s0 = _docOf([
        ('A', 'abcdef')
      ], {
        'A': {'listCounterOverride': 5, 'align': 'center'}
      });
      final r =
          splitBlockAtPosition(s0, _pos('A', 3), createTestAllocator('n'));
      expect(getBlock(r.state, _id('n-0'))?.attrs,
          {'listCounterOverride': 5, 'align': 'center'});
      expect(getBlock(r.state, _id('A'))?.attrs, {'align': 'center'});
    });

    test(
        "Backspace into an empty paragraph deletes the EMPTY paragraph, keeping the neighbour's id + attrs",
        () {
      final s0 = _docOf([
        ('E', ''),
        ('B', 'def')
      ], {
        'B': {'align': 'center'}
      });
      final r = mergeAdjacentBlocks(s0, _id('E'), _id('B'));
      expect(_read(r.state), 'B:def');
      expect(getBlock(r.state, _id('B'))?.attrs, {'align': 'center'});
    });
  });

  group('sections and implicit entities', () {
    test(
        'concurrent first section breaks converge with no empty section and no loss',
        () {},
        skip: 'concurrent Yjs peers (accepted divergence)');
    test('concurrent attr writes on the same paragraph merge key-wise', () {},
        skip: 'concurrent Yjs peers (accepted divergence)');
  });
}
