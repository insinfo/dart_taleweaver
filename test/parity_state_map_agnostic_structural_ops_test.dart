// Port of `packages/core/src/state/map-agnostic-structural-ops.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/replace_range.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/map_agnostic_helpers.dart';

void main() {
  group('C.2c T7c — splitBlockAtPosition inside a templateContents header body',
      () {
    test(
        'creates the NEW header paragraph (the head) IN templateContents (NOT the main map) with correct rewiring',
        () {
      final d = buildWithHeaderBody('body text');
      final r = splitBlockAtPosition(
          d, createPosition(hdrC1, 3), createTestAllocator('hp'));
      const newId = BlockId('hp-0');
      final head = getTemplateContent(r.state, newId);
      expect(head, isNotNull);
      expect(getBlock(r.state, newId), isNull);
      expect(joinText(head?.inlineContent?.items), 'alp');
      expect(head?.type, 'paragraph');
      expect(head?.parentId, hdrRoot);
      expect(head?.prevSiblingId, isNull);
      expect(head?.nextSiblingId, hdrC1);
      final tail = getTemplateContent(r.state, hdrC1);
      expect(joinText(tail?.inlineContent?.items), 'ha');
      expect(tail?.nextSiblingId, hdrC2);
      expect(getTemplateContent(r.state, hdrRoot)?.firstChildId, newId);
      expect(r.dirtyIds.containsAll([hdrC1, newId, hdrRoot]), isTrue);
    });

    test(
        "splitting the LAST header child: the tail keeps its id and stays the header root's last child",
        () {
      final d = buildWithHeaderBody('body text');
      final r = splitBlockAtPosition(
          d, createPosition(hdrC2, 2), createTestAllocator('hp'));
      const newId = BlockId('hp-0');
      expect(joinText(getTemplateContent(r.state, newId)?.inlineContent?.items),
          'be');
      expect(joinText(getTemplateContent(r.state, hdrC2)?.inlineContent?.items),
          'ta');
      final root = getTemplateContent(r.state, hdrRoot);
      expect(root?.firstChildId, hdrC1);
      expect(root?.lastChildId, hdrC2);
      expect(getTemplateContent(r.state, hdrC1)?.nextSiblingId, newId);
    });
  });

  group('C.2c T7c — mergeAdjacentBlocks inside a templateContents header body',
      () {
    test(
        'merges hdr-c1 into hdr-c2 (the survivor) in templateContents, removing hdr-c1',
        () {
      final d = buildWithHeaderBody('body text');
      final r = mergeAdjacentBlocks(d, hdrC1, hdrC2);
      final survivor = getTemplateContent(r.state, hdrC2);
      expect(joinText(survivor?.inlineContent?.items), 'alphabeta');
      expect(survivor?.prevSiblingId, isNull);
      expect(getTemplateContent(r.state, hdrC1), isNull);
      expect(getBlock(r.state, hdrC1), isNull);
      final root = getTemplateContent(r.state, hdrRoot);
      expect(root?.firstChildId, hdrC2);
      expect(root?.lastChildId, hdrC2);
      expect(r.dirtyIds.containsAll([hdrC1, hdrC2, hdrRoot]), isTrue);
    });
  });

  group('C.2c T7c — deleteRange inside a templateContents header body', () {
    test(
        'cross-block delete (mid-c1 to mid-c2) merges in-tree, all writes in templateContents',
        () {
      final d = buildWithHeaderBody('body text');
      final r = deleteRange(
          d, createSpan(createPosition(hdrC1, 3), createPosition(hdrC2, 2)));
      final focus = getTemplateContent(r.state, hdrC2);
      expect(joinText(focus?.inlineContent?.items), 'alpta');
      expect(focus?.prevSiblingId, isNull);
      expect(getTemplateContent(r.state, hdrC1), isNull);
      expect(getBlock(r.state, hdrC1), isNull);
      expect(getTemplateContent(r.state, hdrRoot)?.firstChildId, hdrC2);
      expect(r.dirtyIds.containsAll([hdrC1, hdrC2]), isTrue);
    });

    test(
        'same-block delete inside one header paragraph deletes the range in templateContents',
        () {
      final d = buildWithHeaderBody('body text');
      final r = deleteRange(
          d, createSpan(createPosition(hdrC1, 1), createPosition(hdrC1, 4)));
      expect(joinText(getTemplateContent(r.state, hdrC1)?.inlineContent?.items),
          'aa');
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
      expect(joinText(getTemplateContent(r.state, hdrC2)?.inlineContent?.items),
          'beta');
    });
  });

  group('C.2c T7c — replaceRange inside a templateContents header body', () {
    test(
        'replaces a same-block range in a header paragraph with text (reflected in templateContents)',
        () {
      final d = buildWithHeaderBody('body text');
      final r = replaceRange(
          d,
          createSpan(createPosition(hdrC1, 1), createPosition(hdrC1, 4)),
          'XYZ', const {});
      expect(joinText(getTemplateContent(r.state, hdrC1)?.inlineContent?.items),
          'aXYZa');
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test(
        'replaces a cross-block range across the two header paragraphs (reflected in templateContents)',
        () {
      final d = buildWithHeaderBody('body text');
      final r = replaceRange(
          d,
          createSpan(createPosition(hdrC1, 3), createPosition(hdrC2, 2)),
          'MID', const {});
      expect(joinText(getTemplateContent(r.state, hdrC2)?.inlineContent?.items),
          'alpMIDta');
      expect(getTemplateContent(r.state, hdrC1), isNull);
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC2), isTrue);
    });
  });

  group(
      'C.2c T7c — main-tree no-regression smoke (byte-identical structural path)',
      () {
    test(
        'split on a main-tree block still creates the new block in the main map',
        () {
      final d = buildWithHeaderBody('body text');
      final r = splitBlockAtPosition(
          d, createPosition(bodyP, 4), createTestAllocator('bp'));
      const newId = BlockId('bp-0');
      expect(getBlock(r.state, newId), isNotNull);
      expect(getTemplateContent(r.state, newId), isNull);
      expect(joinText(getBlock(r.state, newId)?.inlineContent?.items), 'body');
      expect(joinText(getBlock(r.state, bodyP)?.inlineContent?.items), ' text');
    });
  });
}
