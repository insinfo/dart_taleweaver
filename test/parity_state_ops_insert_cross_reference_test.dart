// Port of `packages/core/src/state/ops/insert-cross-reference.test.ts`.
//
// Divergence (kept): the Dart field embed also stores `targetId` next to
// `bookmarkId` (read as a fallback by render / accessibility / HTML encode),
// so property-map equalities include it.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

const _p = BlockId('p');
const _h = BlockId('h');

State _docWithTarget() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'h'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'h',
          inlineContent: inlineContent([text('Hello')])),
      buildBlock(
          id: 'h',
          type: 'heading',
          parentId: 'doc',
          prevSiblingId: 'p',
          attrs: {'level': 1},
          inlineContent: inlineContent([text('Title')])),
    ]);

List<InlineItem> _itemsOf(State s, BlockId id) =>
    getBlock(s, id)?.inlineContent?.items ?? const [];

EmbedItem _marked(String embedType, [String id = 'X']) =>
    embed(embedType, {'bookmarkId': id});

void main() {
  group('insertCrossReference', () {
    test(
        'splices a cross-reference embed at the caret offset, carrying '
        "{bookmarkId, refMode}, and bookmarks the target (Word's _Ref)", () {
      final document = _docWithTarget();
      final r =
          insertCrossReference(document, createPosition(_p, 5), _h, 'text');
      expect(identical(r.state, document), isFalse);
      expect(r.dirtyIds, {_h, _p});
      final bid =
          (_itemsOf(r.state, _p)[1] as EmbedItem).properties['bookmarkId'];
      expect(bid, isA<String>());
      final hItems = _itemsOf(r.state, _h);
      expect(hItems, hasLength(3));
      expect((hItems[0] as EmbedItem).embedType, bookmarkStartEmbedType);
      expect((hItems[0] as EmbedItem).properties, {'bookmarkId': bid});
      expect((hItems[1] as TextItem).text, 'Title');
      expect((hItems[2] as EmbedItem).embedType, bookmarkEndEmbedType);
      expect((hItems[2] as EmbedItem).properties, {'bookmarkId': bid});

      // A second field to the same paragraph REUSES the exact bookmark.
      final again =
          insertCrossReference(r.state, createPosition(_p, 0), _h, 'number');
      expect(again.dirtyIds, {_p});
      expect((_itemsOf(again.state, _p)[0] as EmbedItem).properties,
          {'bookmarkId': bid, 'refMode': 'number', 'targetId': 'h'});

      final items = _itemsOf(r.state, _p);
      expect(items, hasLength(2));
      expect((items[0] as TextItem).text, 'Hello');
      final e = items[1] as EmbedItem;
      expect(e.embedType, crossReferenceEmbedType);
      expect(e.properties,
          {'bookmarkId': bid, 'refMode': 'text', 'targetId': 'h'});
      expect(e.properties.containsKey('contentBlockId'), isFalse);
    });

    test(
        "reuses an exact bookmark over the target only when it is its id's "
        'LIVE pair', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'h'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'h',
            inlineContent: inlineContent(
                [_marked(bookmarkStartEmbedType), text('Hello')])),
        buildBlock(
            id: 'h',
            type: 'heading',
            parentId: 'doc',
            prevSiblingId: 'p',
            attrs: {'level': 1},
            inlineContent: inlineContent([
              _marked(bookmarkStartEmbedType),
              text('Title'),
              _marked(bookmarkEndEmbedType),
            ])),
      ]);
      final r =
          insertCrossReference(document, createPosition(_p, 6), _h, 'text');
      final bid =
          (_itemsOf(r.state, _p)[2] as EmbedItem).properties['bookmarkId'];
      expect(bid, isNot('X'));
      expect(
          _itemsOf(r.state, _h)
              .map((i) => i is EmbedItem
                  ? i.properties['bookmarkId']
                  : (i as TextItem).text)
              .toList(),
          [bid, 'X', 'Title', 'X', bid]);

      final short = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'h'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'h',
            inlineContent: inlineContent([text('Hello')])),
        buildBlock(
            id: 'h',
            type: 'heading',
            parentId: 'doc',
            prevSiblingId: 'p',
            attrs: {'level': 1},
            inlineContent: inlineContent([
              _marked(bookmarkStartEmbedType),
              text('Ti'),
              _marked(bookmarkEndEmbedType),
              text('tle'),
              _marked(bookmarkEndEmbedType),
            ])),
      ]);
      final again =
          insertCrossReference(short, createPosition(_p, 5), _h, 'text');
      expect(
          (_itemsOf(again.state, _p)[1] as EmbedItem).properties['bookmarkId'],
          isNot('X'));
    });

    test('inserts at offset 0 (before the text run)', () {
      final r = insertCrossReference(
          _docWithTarget(), createPosition(_p, 0), _h, 'number');
      final items = _itemsOf(r.state, _p);
      final e = items[0] as EmbedItem;
      expect(e.embedType, crossReferenceEmbedType);
      expect(e.properties['bookmarkId'], isA<String>());
      expect(e.properties['refMode'], 'number');
      expect(e.properties.containsKey('numberStyle'), isFalse);
      expect((items[1] as TextItem).text, 'Hello');
    });

    test('splices mid-text (offset 2 splits the run into He | ref | llo)', () {
      final r = insertCrossReference(
          _docWithTarget(), createPosition(_p, 2), _h, 'text');
      final items = _itemsOf(r.state, _p);
      expect(items, hasLength(3));
      expect((items[0] as TextItem).text, 'He');
      expect((items[1] as EmbedItem).embedType, crossReferenceEmbedType);
      expect((items[2] as TextItem).text, 'llo');
    });

    test(
        'creates NO embed-content body (a reference is a pointer, not an '
        'owner)', () {
      final r = insertCrossReference(
          _docWithTarget(), createPosition(_p, 5), _h, 'text');
      expect(getEmbedContent(r.state, _h), isNull);
      expect(getEmbedContent(r.state, _p), isNull);
    });

    test("throws when the position's block does not resolve", () {
      expect(
          () => insertCrossReference(_docWithTarget(),
              createPosition(const BlockId('nope'), 0), _h, 'text'),
          throwsA(anything));
    });

    test('throws when the host is not a leaf (no inlineContent)', () {
      expect(
          () => insertCrossReference(_docWithTarget(),
              createPosition(const BlockId('doc'), 0), _h, 'text'),
          throwsA(anything));
    });

    test('throws when the offset is out of range', () {
      expect(
          () => insertCrossReference(
              _docWithTarget(), createPosition(_p, 99), _h, 'text'),
          throwsA(anything));
    });

    test(
        'stores numberStyle for "page" mode (layout-dependent page-number '
        'reference)', () {
      final r = insertCrossReference(
          _docWithTarget(), createPosition(_p, 5), _h, 'page', 'lower-roman');
      final e = _itemsOf(r.state, _p)[1] as EmbedItem;
      expect(e.embedType, crossReferenceEmbedType);
      expect(e.properties['refMode'], 'page');
      expect(e.properties['numberStyle'], 'lower-roman');
      expect(e.properties['bookmarkId'], isA<String>());
    });

    test('defaults numberStyle to "decimal" for "page" mode when omitted', () {
      final r = insertCrossReference(
          _docWithTarget(), createPosition(_p, 5), _h, 'page');
      final e = _itemsOf(r.state, _p)[1] as EmbedItem;
      expect(e.properties['refMode'], 'page');
      expect(e.properties['numberStyle'], 'decimal');
    });

    test(
        'does NOT add numberStyle for "number" / "text" modes (properties '
        'byte-identical to before)', () {
      final document = _docWithTarget();
      for (final mode in ['number', 'text']) {
        final e = _itemsOf(
            insertCrossReference(document, createPosition(_p, 5), _h, mode)
                .state,
            _p)[1] as EmbedItem;
        expect(
            e.properties.keys.toSet(), {'bookmarkId', 'refMode', 'targetId'});
        expect(e.properties['refMode'], mode);
      }
    });
  });
}
