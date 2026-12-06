import 'package:taleweaver/src/core/cursor/cursor_ops.dart';
import 'package:taleweaver/src/core/cursor/object_range.dart';
import 'package:taleweaver/src/core/cursor/paragraph_mark.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/span_iteration.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

void main() {
  group('bookmarks & cross references', () {
    test('collectBookmarks pairs first start with first end after it', () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'b1'},
              ),
              TextItem(text: 'target'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'b1'},
              ),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('bm'),
      );
      final pId = topLevelBlockIds(doc).single;
      final bookmarks = collectBookmarks(doc);
      expect(bookmarks.keys, ['b1']);
      expect(bookmarks['b1']!.start, Position(blockId: pId, offset: 1));
      expect(bookmarks['b1']!.end, Position(blockId: pId, offset: 7));
      expect(
        extractText(
          doc,
          Span(
            anchor: Position(blockId: pId, offset: 0),
            focus: Position(blockId: pId, offset: 8),
          ),
          builtinEmbedSerializer,
        ),
        'target',
      );
    });

    test('insertCrossReference mints and reuses paired bookmarks', () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'heading',
            attrs: const {'level': 1},
            inlineContent: const InlineContent([TextItem(text: 'Intro')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'See ')]),
          ),
        ]),
        const {},
        createTestAllocator('xr'),
      );
      final ids = topLevelBlockIds(doc);
      final h1 = ids[0];
      final p1 = ids[1];

      doc = insertCrossReference(
        doc,
        Position(blockId: p1, offset: 4),
        h1,
        'text',
        'decimal',
        createTestAllocator('bm-id'),
      ).document;
      final bms = collectBookmarks(doc);
      expect(bms, hasLength(1));
      final bmId = bms.keys.single;

      // Second cross-reference to same heading reuses the exact bookmark.
      doc = insertCrossReference(
        doc,
        Position(blockId: p1, offset: 5),
        h1,
        'page',
        'decimal',
        createTestAllocator('bm-id-2'),
      ).document;
      expect(collectBookmarks(doc).keys, [bmId]);
      final refs = getBlock(doc, p1)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .toList();
      expect(refs, hasLength(2));
      expect(refs[0].properties['bookmarkId'], bmId);
      expect(refs[1].properties['bookmarkId'], bmId);
    });

    test(
        'deleteRange preserves partially covered bookmark and removes fully covered one',
        () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              EmbedItem(
                  embedType: bookmarkStartEmbedType,
                  properties: {'bookmarkId': 'keep'}),
              TextItem(text: 'ab'),
              EmbedItem(
                  embedType: bookmarkEndEmbedType,
                  properties: {'bookmarkId': 'keep'}),
              EmbedItem(
                  embedType: bookmarkStartEmbedType,
                  properties: {'bookmarkId': 'drop'}),
              TextItem(text: 'cd'),
              EmbedItem(
                  embedType: bookmarkEndEmbedType,
                  properties: {'bookmarkId': 'drop'}),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('dbm'),
      );
      final pId = topLevelBlockIds(doc).single;
      // Delete 'b' (offset 2..3) — partial delete of 'keep' preserves it.
      doc = deleteRange(
        doc,
        Span(
          anchor: Position(blockId: pId, offset: 2),
          focus: Position(blockId: pId, offset: 3),
        ),
      ).document;
      expect(collectBookmarks(doc).containsKey('keep'), isTrue);

      // Delete 'cd' (now at offset 4..6) — full delete of 'drop' removes its markers.
      doc = deleteRange(
        doc,
        Span(
          anchor: Position(blockId: pId, offset: 4),
          focus: Position(blockId: pId, offset: 6),
        ),
      ).document;
      expect(collectBookmarks(doc).containsKey('drop'), isFalse);
      expect(collectBookmarks(doc).containsKey('keep'), isTrue);
    });
  });

  group('object spans, deleteRange, and cursor', () {
    test(
        'object block span iteration, normalization, stepOffObject, and deleteRange',
        () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'before')]),
          ),
          ContainerBlockNode(type: 'table', children: [
            ContainerBlockNode(type: 'table-row', children: [
              ContainerBlockNode(type: 'table-cell', children: [
                LeafBlockNode(
                  type: 'paragraph',
                  inlineContent: const InlineContent([TextItem(text: 'cell')]),
                ),
              ]),
            ]),
          ]),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'after')]),
          ),
        ]),
        const {},
        createTestAllocator('obj'),
      );
      final tops = topLevelBlockIds(doc);
      final pBefore = tops[0];
      final tableId = tops[1];
      final pAfter = tops[2];
      final cellPara = firstLeafBlock(doc, getBlock(doc, tableId)!).id;

      expect(isObjectBlock(getBlock(doc, tableId)!), isTrue);
      expect(isObjectBlock(getBlock(doc, pBefore)!), isFalse);

      // normalizeSelectionForObjects lifts partial table endpoint to tableId.
      final lifted = normalizeSelectionForObjects(
        doc,
        Span(
          anchor: Position(blockId: pBefore, offset: 2),
          focus: Position(blockId: cellPara, offset: 2),
        ),
      );
      expect(lifted.focus, Position(blockId: tableId, offset: 0));

      // iterateSpan yields anchor tail + table cell paragraph.
      final segs = iterateSpan(doc, lifted).toList();
      expect(segs.map((s) => s.block.id), [pBefore, cellPara]);

      // stepOffObject moves forward to pAfter(0) and backward to pBefore(6).
      final fwd =
          stepOffObject(doc, Position(blockId: tableId, offset: 0), 'forward');
      expect(fwd.isObject, isTrue);
      expect(fwd.position, Position(blockId: pAfter, offset: 0));
      final bwd =
          stepOffObject(doc, Position(blockId: tableId, offset: 0), 'backward');
      expect(bwd.position, Position(blockId: pBefore, offset: 6));

      // selectParagraph includes ¶ via next block.
      final pSel = selectParagraph(doc, Position(blockId: pBefore, offset: 1));
      expect(pSel.anchor, Position(blockId: pBefore, offset: 0));
      expect(pSel.focus, Position(blockId: tableId, offset: 0));

      // deleteRange spanning across table deletes table whole and merges
      // text into the FOCUS block (TS: the end block survives).
      doc = deleteRange(
        doc,
        Span(
          anchor: Position(blockId: pBefore, offset: 3),
          focus: Position(blockId: pAfter, offset: 2),
        ),
      ).document;
      expect(getBlock(doc, tableId), isNull);
      expect(getBlock(doc, cellPara), isNull);
      expect(getBlock(doc, pBefore), isNull);
      expect(
        (getBlock(doc, pAfter)!.inlineContent!.items.single as TextItem).text,
        'befter',
      );
    });

    test(
        'cursor skips structural markers with caretAfterMarkers/caretBeforeMarkers',
        () {
      final doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              EmbedItem(
                  embedType: bookmarkStartEmbedType,
                  properties: {'bookmarkId': 'b1'}),
              TextItem(text: 'hi'),
              EmbedItem(
                  embedType: bookmarkEndEmbedType,
                  properties: {'bookmarkId': 'b1'}),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('cm'),
      );
      final pId = topLevelBlockIds(doc).single;
      expect(caretAfterMarkers(doc, Position(blockId: pId, offset: 0)),
          Position(blockId: pId, offset: 1));
      expect(caretBeforeMarkers(doc, Position(blockId: pId, offset: 4)),
          Position(blockId: pId, offset: 3));
      // Moving forward from 0 skips start marker and crosses 'h' to offset 2.
      expect(moveByCharacter(doc, Position(blockId: pId, offset: 0), 'forward'),
          Position(blockId: pId, offset: 2));
      // Moving backward from 4 skips end marker and crosses 'i' to offset 2.
      expect(
          moveByCharacter(doc, Position(blockId: pId, offset: 4), 'backward'),
          Position(blockId: pId, offset: 2));
    });
  });
}
