// Port of `packages/core/src/state/ops/insert-template-body.test.ts`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/insert_template_body.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _doc = BlockId('doc');

State _fixture() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([])),
    ]);

InsertTemplateBodyResult _insert(State s, String region,
        [BlockId section = _doc]) =>
    insertTemplateBody(
      s,
      InsertTemplateBodyArgs(region: region, sectionBlockId: section),
      createTestAllocator('tpl'),
    );

void main() {
  group('insertTemplateBody', () {
    test(
        'creates a CONTAINER body root + one empty paragraph child and links '
        'the container on the doc root', () {
      final r = _insert(_fixture(), 'header');
      final body = getTemplateContent(r.state, r.bodyRootId)!;
      expect(body.type, 'template-body');
      expect(body.parentId, isNull);
      expect(body.inlineContent, isNull);
      expect(body.firstChildId, r.firstParagraphId);
      expect(body.lastChildId, r.firstParagraphId);

      final para = getTemplateContent(r.state, r.firstParagraphId)!;
      expect(para.type, 'paragraph');
      expect(para.parentId, r.bodyRootId);
      expect(para.prevSiblingId, isNull);
      expect(para.nextSiblingId, isNull);
      expect(para.firstChildId, isNull);
      expect(para.lastChildId, isNull);
      expect(para.inlineContent!.items, isEmpty);

      final rootIds = getTemplateContentIds(r.state);
      expect(rootIds, contains(r.bodyRootId));
      expect(rootIds, isNot(contains(r.firstParagraphId)));
      expect(rootIds, hasLength(1));

      final docRoot = getBlock(r.state, _doc)!;
      expect(docRoot.attrs['headerBlockId'], r.bodyRootId);
      expect(docRoot.attrs.containsKey('footerBlockId'), isFalse);
    });

    test('creates + links a footer body (container) on footerBlockId', () {
      final r = _insert(_fixture(), 'footer');
      final body = getTemplateContent(r.state, r.bodyRootId)!;
      expect(body.type, 'template-body');
      expect(body.parentId, isNull);
      expect(body.firstChildId, r.firstParagraphId);
      expect(
          getTemplateContent(r.state, r.firstParagraphId)!.type, 'paragraph');
      final docRoot = getBlock(r.state, _doc)!;
      expect(docRoot.attrs['footerBlockId'], r.bodyRootId);
      expect(docRoot.attrs.containsKey('headerBlockId'), isFalse);
    });

    test('merges the link attr only (preserves other section attrs)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            attrs: {'pageInlineSize': 480},
            firstChildId: 'p',
            lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      final r = _insert(document, 'header');
      final docRoot = getBlock(r.state, _doc)!;
      expect(docRoot.attrs['pageInlineSize'], 480);
      expect(docRoot.attrs['headerBlockId'], r.bodyRootId);
    });

    test(
        'dirtyIds covers the container root, the paragraph child, AND the doc '
        'root (the attr change)', () {
      final r = _insert(_fixture(), 'header');
      expect(r.dirtyIds.contains(r.bodyRootId), isTrue);
      expect(r.dirtyIds.contains(r.firstParagraphId), isTrue);
      expect(r.dirtyIds.contains(_doc), isTrue);
    });

    test('throws when the section block does not exist', () {
      expect(() => _insert(_fixture(), 'header', const BlockId('missing')),
          throwsA(anything));
    });
  });
}
