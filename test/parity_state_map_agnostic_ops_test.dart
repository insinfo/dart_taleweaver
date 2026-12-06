// Port of `packages/core/src/state/map-agnostic-ops.test.ts`.
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/apply_attrs.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/set_block_type.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/map_agnostic_helpers.dart';

void main() {
  group('C.2c T7b — insertText into a templateContents header body', () {
    test(
        'inserts into the header paragraph (observable via getTemplateContent, NOT getBlock)',
        () {
      final d = buildWithHeaderBody();
      final r = insertText(d, createPosition(hdrC1, 5), 'X', const {});
      expect(joinText(getTemplateContent(r.state, hdrC1)?.inlineContent?.items),
          'alphaX');
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test('inserts mid-run (full-replace path) into the header paragraph', () {
      final d = buildWithHeaderBody();
      final r = insertText(d, createPosition(hdrC1, 2), 'Z', {'bold': true});
      expect(joinText(getTemplateContent(r.state, hdrC1)?.inlineContent?.items),
          'alZpha');
      expect(getBlock(r.state, hdrC1), isNull);
    });
  });

  group('C.2c T7b — setBlockAttrs on a templateContents header block', () {
    test('sets attrs on the header child (observable via getTemplateContent)',
        () {
      final d = buildWithHeaderBody();
      final r = setBlockAttrs(d, hdrC1, {'textAlign': 'center'});
      expect(
          getTemplateContent(r.state, hdrC1)?.attrs, {'textAlign': 'center'});
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test('equal-value setBlockAttrs is an identity no-op', () {
      final d = buildWithHeaderBody();
      final r = setBlockAttrs(d, hdrC1, const {});
      expect(identical(r.state, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('C.2c T7b — mergeBlockAttrs on a templateContents header block', () {
    test('merges attrs on the header child (observable via getTemplateContent)',
        () {
      final d = buildWithHeaderBody();
      final r = mergeBlockAttrs(d, hdrC1, {'textAlign': 'right'});
      expect(getTemplateContent(r.state, hdrC1)?.attrs, {'textAlign': 'right'});
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test('equal-value mergeBlockAttrs is an identity no-op', () {
      final d = buildWithHeaderBody();
      final r = mergeBlockAttrs(d, hdrC1, const {});
      expect(identical(r.state, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('C.2c T7b — setBlockType on a templateContents header block', () {
    final BlockKindResolver resolver = testResolver;

    test("changes the header child's type (observable via getTemplateContent)",
        () {
      final d = buildWithHeaderBody();
      final r = setBlockType(d, hdrC1, 'heading', resolver);
      expect(getTemplateContent(r.state, hdrC1)?.type, 'heading');
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test('same-type setBlockType is an identity no-op', () {
      final d = buildWithHeaderBody();
      final r = setBlockType(d, hdrC1, 'paragraph', resolver);
      expect(identical(r.state, d), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('C.2c T7b — applyAttrsToRange over a templateContents header range',
      () {
    test('applies an inline attr over a range in the header paragraph', () {
      final d = buildWithHeaderBody();
      final r = applyAttrsToRange(
          d,
          createSpan(createPosition(hdrC1, 1), createPosition(hdrC1, 4)),
          {'bold': true});
      final items = getTemplateContent(r.state, hdrC1)?.inlineContent?.items;
      expect(runTexts(items), ['a', 'lph', 'a']);
      expect((items![1] as TextItem).attrs, {'bold': true});
      expect(getBlock(r.state, hdrC1), isNull);
      expect(r.dirtyIds.contains(hdrC1), isTrue);
    });

    test('applies an inline attr across the two header paragraphs', () {
      final d = buildWithHeaderBody();
      final r = applyAttrsToRange(
          d,
          createSpan(createPosition(hdrC1, 1), createPosition(hdrC2, 2)),
          {'italic': true});
      expect(r.dirtyIds.containsAll([hdrC1, hdrC2]), isTrue);
      expect(runTexts(getTemplateContent(r.state, hdrC1)?.inlineContent?.items),
          ['a', 'lpha']);
      expect(runTexts(getTemplateContent(r.state, hdrC2)?.inlineContent?.items),
          ['be', 'ta']);
    });
  });

  group('C.2c T7b — main-tree no-regression smoke (byte-identical path)', () {
    test(
        'insertText into a main-tree block still works and is observable via getBlock',
        () {
      final d = buildWithHeaderBody();
      final r = insertText(d, createPosition(bodyP, 4), '!', const {});
      expect(joinText(getBlock(r.state, bodyP)?.inlineContent?.items), 'body!');
    });
  });
}
