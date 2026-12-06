// Port of `packages/core/src/state/index.test.ts`.
//
// The Dart public surface is the `taleweaver_core.dart` library (there is no
// `state/index` barrel); a tear-off proves each symbol is exported. The
// encapsulation cases assert Yjs-specific non-exports (DOCUMENT_INTERNAL,
// Y.Doc construction) with no Dart counterpart.
import 'package:taleweaver/taleweaver_core.dart' as core;
import 'package:test/test.dart';

void main() {
  group('state barrel — layer surface', () {
    test('surfaces Layer 1 types & access primitives', () {
      expect(core.createState, isA<Function>());
      expect(core.getBlock, isA<Function>());
      expect(core.createPosition, isA<Function>());
      expect(core.createSpan, isA<Function>());
      expect(core.mergeAdjacentTextItems, isA<Function>());
      expect(core.attrsEqual, isA<Function>());
      expect(core.createTestAllocator, isA<Function>());
    });

    test('surfaces Layer 2 pure utilities', () {
      expect(core.nextBlockInDocOrder, isA<Function>());
      expect(core.compareBlocksInDocOrder, isA<Function>());
      expect(core.extractText, isA<Function>());
    });

    test('surfaces Layer 3 ops', () {
      expect(core.insertText, isA<Function>());
      expect(core.deleteRange, isA<Function>());
      expect(core.splitBlockAtPosition, isA<Function>());
      expect(core.setBlockType, isA<Function>());
    });

    test('surfaces iterateSpan, reparentChildren and applySectionBreak', () {},
        skip: 'not exported by lib/taleweaver_core.dart (span_iteration.dart, '
            'ops/reparent_children.dart, ops/section_break.dart missing); the '
            'barrel is outside this slice\'s editable dirs');

    test('surfaces History', () {
      expect(core.createHistory, isA<Function>());
      expect(core.History, isA<Type>());
    });

    test('surfaces the boot helper', () {
      expect(core.createEmptyDocument, isA<Function>());
    });

    test("end-to-end: the barrel's symbols compose into a usable pipeline", () {
      final document =
          core.createEmptyDocument(allocator: core.createTestAllocator());
      final root = core.getBlock(document, document.rootId);
      expect(root, isNotNull);
      // Divergence: no implicit final section — the root holds the paragraph.
      final paragraphId = root!.firstChildId;
      expect(paragraphId, isNotNull);
      final next = core.insertText(
          document, core.createPosition(paragraphId!, 0), 'hi', const {}).state;
      final first =
          core.getBlock(next, paragraphId)?.inlineContent?.items.first;
      expect(first, isA<core.TextItem>());
      expect((first! as core.TextItem).text, 'hi');
    });
  });

  group('state barrel — encapsulation', () {
    const reason = 'Yjs encapsulation (DOCUMENT_INTERNAL / Y.Doc infra / '
        'write-list machinery) has no Dart counterpart';
    test(
        'does NOT re-export DOCUMENT_INTERNAL (Yjs encapsulation stays closed)',
        () {},
        skip: reason);
    test('does NOT re-export Y.Doc construction / read-write infra', () {},
        skip: reason);
    test(
        'does NOT re-export the internal write-list / clone machinery or the blockKindOf wrapper',
        () {},
        skip: reason);
  });
}
