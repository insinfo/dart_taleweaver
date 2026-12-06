// Port of `packages/core/src/state/structural-concurrency.test.ts`.
//
// Only the single-peer dirty-tier case ports. Every other upstream case
// drives two Yjs peers (implicit `${obj}#i` paragraphs, concurrent moves,
// grid convergence, tombstone revival, schema-1 upgrade gate, foreign-change
// subscriptions, duplicate bookmarks under concurrency) and has no tw_doc
// counterpart (accepted divergence).
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

void main() {
  group('dirty tiers', () {
    test('typing dirties only the owning block (siblings are never dirtied)',
        () {
      final s = buildFlowDoc(const [P('A', 'a'), P('B', 'b'), P('C', 'c')]);
      final r =
          insertText(s, createPosition(const BlockId('B'), 1), 'x', const {});
      expect(r.dirtyIds, {const BlockId('B')});
    });

    test('a remote keystroke dirties only its block', () {},
        skip: 'Yjs peer update + subscribeForeignChanges (accepted '
            'divergence)');
  });
}
