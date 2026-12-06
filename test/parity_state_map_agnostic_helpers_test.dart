// Port of `packages/core/src/state/map-agnostic-helpers.test.ts`.
//
// Dart traversal helpers take/return `Block`s (upstream: ids); the
// assertions compare ids.
import 'package:taleweaver/src/core/cursor/cursor_ops.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/span_iteration.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/map_agnostic_helpers.dart';

Block _b(State s, BlockId id) => resolveBlock(s, id)!.block;

void main() {
  group('C.2c T7a — ancestorChain is map-agnostic', () {
    test(
        "walks WITHIN a templateContents header body (does not throw 'not found')",
        () {
      final d = buildWithHeaderBody();
      List<BlockId> chain(BlockId id) =>
          [for (final b in ancestorChain(d, _b(d, id))) b.id];
      expect(chain(hdrC1), [hdrC1, hdrRoot]);
      expect(chain(hdrC2), [hdrC2, hdrRoot]);
      expect(chain(hdrRoot), [hdrRoot]);
    });

    test('main-tree ancestorChain: paragraph -> the root (no implicit section)',
        () {
      final d = buildWithHeaderBody();
      expect([for (final b in ancestorChain(d, _b(d, bodyP))) b.id],
          [bodyP, docId]);
    });
  });

  group('C.2c T7a — compareBlocksInDocOrder is map-agnostic', () {
    test(
        'orders two header paragraphs within the body correctly (does not throw)',
        () {
      final d = buildWithHeaderBody();
      expect(compareBlocksInDocOrder(d, hdrC1, hdrC2), lessThan(0));
      expect(compareBlocksInDocOrder(d, hdrC2, hdrC1), greaterThan(0));
      expect(compareBlocksInDocOrder(d, hdrC1, hdrC1), 0);
    });
  });

  group('C.2c T7a — selectionContextOf returns the BODY root, not state.rootId',
      () {
    test('a header-body block resolves to the header body ROOT', () {
      final d = buildWithHeaderBody();
      expect(selectionContextOf(d, hdrC1), hdrRoot);
      expect(selectionContextOf(d, hdrC2), hdrRoot);
      expect(selectionContextOf(d, hdrRoot), hdrRoot);
      expect(selectionContextOf(d, hdrC1), isNot(docId));
    });

    test('a main-tree block still resolves to the main context root', () {
      final d = buildWithHeaderBody();
      expect(selectionContextOf(d, bodyP), docId);
    });
  });

  group('C.2c T7a — next/prevBlockInDocOrder are map-agnostic', () {
    test('walks forward between the two header paragraphs', () {
      final d = buildWithHeaderBody();
      expect(nextBlockInDocOrder(d, _b(d, hdrRoot))?.id, hdrC1);
      expect(nextBlockInDocOrder(d, _b(d, hdrC1))?.id, hdrC2);
      expect(nextBlockInDocOrder(d, _b(d, hdrC2)), isNull);
    });

    test('walks backward between the two header paragraphs', () {
      final d = buildWithHeaderBody();
      expect(prevBlockInDocOrder(d, _b(d, hdrC2))?.id, hdrC1);
      expect(prevBlockInDocOrder(d, _b(d, hdrC1))?.id, hdrRoot);
      expect(prevBlockInDocOrder(d, _b(d, hdrRoot)), isNull);
    });
  });

  group('C.2c T7a — first/lastLeafBlock are map-agnostic', () {
    test('descends into the header body subtree', () {
      final d = buildWithHeaderBody();
      expect(firstLeafBlock(d, _b(d, hdrRoot)).id, hdrC1);
      expect(lastLeafBlock(d, _b(d, hdrRoot)).id, hdrC2);
    });
  });

  group('C.2c T7a — iterateSpan / iterateBlocksInSpan are map-agnostic', () {
    test(
        'iterateSpan over a span WITHIN the header body yields the header leaf range(s)',
        () {
      final d = buildWithHeaderBody();
      final ranges = iterateSpan(
              d, createSpan(createPosition(hdrC1, 1), createPosition(hdrC2, 2)))
          .toList();
      expect([for (final r in ranges) r.block.id], [hdrC1, hdrC2]);
      expect((ranges[0].rangeStart, ranges[0].rangeEnd), (1, 5));
      expect((ranges[1].rangeStart, ranges[1].rangeEnd), (0, 2));
    });

    test('iterateSpan single-block span within the header body', () {
      final d = buildWithHeaderBody();
      final ranges = iterateSpan(
              d, createSpan(createPosition(hdrC1, 1), createPosition(hdrC1, 4)))
          .toList();
      expect(ranges, hasLength(1));
      expect((ranges[0].rangeStart, ranges[0].rangeEnd), (1, 4));
      expect(ranges[0].block.id, hdrC1);
    });

    test('iterateBlocksInSpan walks the header body leaves in order', () {
      final d = buildWithHeaderBody();
      final blocks = iterateBlocksInSpan(
          d, createSpan(createPosition(hdrC1, 0), createPosition(hdrC2, 0)));
      expect([for (final b in blocks) b.id], [hdrC1, hdrC2]);
    });
  });

  group('C.2c T7a — moveByCharacter is map-agnostic (cursor-ops)', () {
    test(
        'advances forward within a header paragraph (returns a valid Position)',
        () {
      final d = buildWithHeaderBody();
      expect(moveByCharacter(d, createPosition(hdrC1, 0), 'forward'),
          createPosition(hdrC1, 1));
    });

    test('retreats backward within a header paragraph', () {
      final d = buildWithHeaderBody();
      expect(moveByCharacter(d, createPosition(hdrC1, 3), 'backward'),
          createPosition(hdrC1, 2));
    });

    test('advances across the block boundary to the next header paragraph', () {
      final d = buildWithHeaderBody();
      expect(moveByCharacter(d, createPosition(hdrC1, 5), 'forward'),
          createPosition(hdrC2, 0));
    });
  });
}
