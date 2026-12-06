// Port of `packages/core/src/state/ops/insert-page-field.test.ts` and
// `insert-inline-image.test.ts` (two tiny pointer/data-embed op suites).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_inline_image.dart'
    hide inlineImageEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_page_field.dart';
import 'package:taleweaver/src/core/state/page_field.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _p = BlockId('p');

State _docWithParagraph(String content) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text(content)])),
    ]);

List<InlineItem> _itemsOf(State s, BlockId id) =>
    getBlock(s, id)?.inlineContent?.items ?? const [];

const _img = InlineImageProperties(
  src: 'data:image/png;base64,AAAA',
  width: 120,
  height: 80,
  alt: 'a cat',
);

void main() {
  group('insertPageField', () {
    test('splices a page-number field as one embed item occupying one offset',
        () {
      final document = _docWithParagraph('abcdef');
      final lenBefore =
          inlineContentLength(getBlock(document, _p)!.inlineContent!);
      final r = insertPageField(document, createPosition(_p, 3), 'page-number');
      expect(identical(r.state, document), isFalse);
      expect(r.dirtyIds, {_p});
      expect(inlineContentLength(getBlock(r.state, _p)!.inlineContent!),
          lenBefore + 1);
      final embed = _itemsOf(r.state, _p)
          .whereType<EmbedItem>()
          .firstWhere((e) => e.embedType == pageFieldEmbedType);
      expect(embed.properties,
          {'fieldKind': 'page-number', 'numberStyle': 'decimal'});
      expect(embed.properties.containsKey('contentBlockId'), isFalse);
    });

    test('inserts at offset 0 (before the text run)', () {
      final r = insertPageField(
          _docWithParagraph('abc'), createPosition(_p, 0), 'page-count');
      final items = _itemsOf(r.state, _p);
      expect((items[0] as EmbedItem).embedType, pageFieldEmbedType);
      expect((items[1] as TextItem).text, 'abc');
    });

    test('defaults numberStyle to decimal and accepts an explicit style', () {
      final r = insertPageField(_docWithParagraph('x'), createPosition(_p, 0),
          'page-count', 'lower-roman');
      final embed = _itemsOf(r.state, _p)
          .whereType<EmbedItem>()
          .firstWhere((e) => e.embedType == pageFieldEmbedType);
      expect(embed.properties,
          {'fieldKind': 'page-count', 'numberStyle': 'lower-roman'});
    });

    test('throws when the offset is out of range', () {
      expect(
          () => insertPageField(
              _docWithParagraph('abc'), createPosition(_p, 99), 'page-number'),
          throwsA(anything));
    });

    test('throws when the block is not found', () {
      expect(
          () => insertPageField(_docWithParagraph('abc'),
              createPosition(const BlockId('nope'), 0), 'page-number'),
          throwsA(anything));
    });

    test('throws when the host is not a leaf (no inlineContent)', () {
      expect(
          () => insertPageField(_docWithParagraph('abc'),
              createPosition(const BlockId('doc'), 0), 'page-number'),
          throwsA(anything));
    });
  });

  group('insertInlineImage', () {
    test(
        'splices the image as one embed item mid-paragraph, text intact on '
        'both sides, owns nothing', () {
      final document = _docWithParagraph('abcdef');
      final lenBefore =
          inlineContentLength(getBlock(document, _p)!.inlineContent!);
      final r = insertInlineImage(document, createPosition(_p, 3), _img);
      expect(identical(r.state, document), isFalse);
      expect(r.dirtyIds, {_p});
      expect(inlineContentLength(getBlock(r.state, _p)!.inlineContent!),
          lenBefore + 1);
      final items = _itemsOf(r.state, _p);
      expect(items, hasLength(3));
      expect((items[0] as TextItem).text, 'abc');
      expect((items[2] as TextItem).text, 'def');
      final embed = items[1] as EmbedItem;
      expect(embed.embedType, inlineImageEmbedType);
      expect(embed.properties, {
        'src': 'data:image/png;base64,AAAA',
        'width': 120,
        'height': 80,
        'alt': 'a cat',
      });
      expect(embed.properties.containsKey('contentBlockId'), isFalse);
    });

    test('inserts at offset 0 (before the text run)', () {
      final r = insertInlineImage(
          _docWithParagraph('abc'), createPosition(_p, 0), _img);
      final items = _itemsOf(r.state, _p);
      expect((items[0] as EmbedItem).embedType, inlineImageEmbedType);
      expect((items[1] as TextItem).text, 'abc');
    });

    test('throws when the offset is negative', () {
      expect(
          () => insertInlineImage(
              _docWithParagraph('abc'), createPosition(_p, -1), _img),
          throwsA(anything));
    });

    test('throws when the offset is greater than the content length', () {
      expect(
          () => insertInlineImage(
              _docWithParagraph('abc'), createPosition(_p, 99), _img),
          throwsA(anything));
    });

    test('throws when the block is not found', () {
      expect(
          () => insertInlineImage(_docWithParagraph('abc'),
              createPosition(const BlockId('nope'), 0), _img),
          throwsA(anything));
    });

    test('throws when the host is not a leaf (no inlineContent)', () {
      expect(
          () => insertInlineImage(_docWithParagraph('abc'),
              createPosition(const BlockId('doc'), 0), _img),
          throwsA(anything));
    });
  });
}
