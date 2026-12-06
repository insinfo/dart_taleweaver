// Port of `packages/core/src/state/end-marks.test.ts` — the cases observable
// through the op / read API.
//
// Not ported (accepted divergence — TwDoc has no Yjs flow storage): the
// "storage — expected shapes" matrix (¶ / section-end mark items driven
// through `deleteUnits` / `insertChildren` / `splitAt`, invariant I, the
// implicit final section, CRDT concurrent removal, Yjs content-id identity
// across Enter, and the schema-2 legacy upgrade).
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _id = BlockId.new;
Position pos(String b, int o) => createPosition(_id(b), o);

/// `id:"text"` per leaf, in document order (the flow shape, minus storage
/// marks).
String shape(State s) => [
      for (final Block b in iterateLeafBlocksInDocumentOrder(s))
        '${b.id}:"${(b.inlineContent?.items ?? const <InlineItem>[]).map((i) => i is TextItem ? i.text : '￼').join()}"'
    ].join(' ');

void main() {
  group('storage: Enter keeps content identity', () {
    test('Enter at (B, k): the head gets the new id, the tail keeps B', () {
      final s = splitBlockAtPosition(buildFlowDoc([const P('B', 'abcdef')]),
              pos('B', 3), createTestAllocator('n'))
          .state;
      expect(shape(s), 'n-0:"abc" B:"def"');
    });

    test(
        "Enter at (B, 0) keeps B's id on the content (the new empty paragraph "
        'is above)', () {
      final s = splitBlockAtPosition(buildFlowDoc([const P('B', 'abc')]),
              pos('B', 0), createTestAllocator('n'))
          .state;
      expect(shape(s), 'n-0:"" B:"abc"');
    });

    test(
        "merge: the survivor is R; L's type + attrs + markAttrs win, an empty "
        'DEFAULT L loses', () {
      var s = buildFlowDoc([
        const P('L', 'ab', 'heading', {'level': 1}, {'bold': true}),
        const P('R', 'cd', null, {'align': 'center'}),
      ]);
      s = mergeAdjacentBlocks(s, _id('L'), _id('R')).state;
      expect(shape(s), 'R:"abcd"');
      expect(getBlock(s, _id('R'))?.type, 'heading');
      expect(getBlock(s, _id('R'))?.attrs, {'level': 1});
      expect(getBlock(s, _id('R'))?.markAttrs, {'bold': true});

      final h = mergeAdjacentBlocks(
              buildFlowDoc([
                const P('L', '', 'heading', {'level': 1}),
                const P('R', 'cd', null, {'align': 'center'}),
              ]),
              _id('L'),
              _id('R'))
          .state;
      expect(shape(h), 'R:"cd"');
      expect(getBlock(h, _id('R'))?.type, 'heading');
      expect(getBlock(h, _id('R'))?.attrs, {'level': 1});

      final e = mergeAdjacentBlocks(
              buildFlowDoc([
                const P('L', ''),
                const P('R', 'cd', null, {'align': 'center'}),
              ]),
              _id('L'),
              _id('R'))
          .state;
      expect(shape(e), 'R:"cd"');
      expect(getBlock(e, _id('R'))?.type, 'paragraph');
      expect(getBlock(e, _id('R'))?.attrs, {'align': 'center'});
    });
  });

  group('positions — the ¶ is one unit of the index model', () {
    test(
        'tx-mapping: Enter inserts one unit — (B, k) maps to (H, k) with '
        'assoc −1 and (B, 0) with assoc 1', () {
      final prev = buildFlowDoc([const P('B', 'abcdef')]);
      final r =
          splitBlockAtPosition(prev, pos('B', 3), createTestAllocator('n'));
      final m = createPositionMapping(prev, r.state, r.dirtyIds);
      expect(m.map(pos('B', 3), Assoc.before).position, pos('n-0', 3));
      expect(m.map(pos('B', 3), Assoc.after).position, pos('B', 0));
      expect(m.map(pos('B', 5), Assoc.after).position, pos('B', 2));
      expect(m.map(pos('B', 1), Assoc.after).position, pos('n-0', 1));
    });

    test(
        'an anchor at (P, len) across a split at (P, len) lands at (H, len) '
        'with assoc −1 and (P, 0) with assoc 1', () {
      final prev = buildFlowDoc([const P('P', 'abc')]);
      final r =
          splitBlockAtPosition(prev, pos('P', 3), createTestAllocator('n'));
      final m = createPositionMapping(prev, r.state, r.dirtyIds);
      expect(m.map(pos('P', 3), Assoc.before).position, pos('n-0', 3));
      expect(m.map(pos('P', 3), Assoc.after).position, pos('P', 0));
    });

    test(
        'tx-mapping: Backspace-merge deletes one unit — (L, len) and (R, 0) '
        'meet at (R, len(L))', () {
      final prev = buildFlowDoc([const P('L', 'abc'), const P('R', 'def')]);
      final r = mergeAdjacentBlocks(prev, _id('L'), _id('R'));
      final m = createPositionMapping(prev, r.state, r.dirtyIds);
      expect(m.map(pos('L', 3), Assoc.after).position, pos('R', 3));
      expect(m.map(pos('R', 0), Assoc.before).position, pos('R', 3));
      expect(m.map(pos('L', 1), Assoc.after).position, pos('R', 1));
      expect(m.map(pos('R', 2), Assoc.after).position, pos('R', 5));
    });

    test("no Position after a flow's final ¶ validates", () {
      final s = buildFlowDoc([const P('P', 'abc')]);
      expect(() => insertText(s, pos('P', 4), 'x', {}), throwsA(anything));
    });
  });
}
