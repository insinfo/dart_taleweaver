import 'package:taleweaver/src/core/decorations/index.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

void main() {
  group('position mapping', () {
    test('maps insertions, deletions, Assoc before/after, and touches', () {
      var prev = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'hello world')]),
          ),
        ]),
        const {},
        createTestAllocator('pm'),
      );
      final pId = topLevelBlockIds(prev).single;
      // Warm cache on prev so peekBlock has the pre-mutation snapshot.
      expect(getBlock(prev, pId), isNotNull);

      // Insert 'big ' at offset 6 -> 'hello big world'.
      final insRes =
          insertText(prev, Position(blockId: pId, offset: 6), 'big ', const {});
      final m1 = createPositionMapping(prev, insRes.document, insRes.dirtyIds);
      expect(m1.identity, isFalse);
      expect(
          m1.map(Position(blockId: pId, offset: 3)),
          MappedPosition(
              position: Position(blockId: pId, offset: 3), deleted: false));
      expect(
          m1.map(Position(blockId: pId, offset: 6), Assoc.before),
          MappedPosition(
              position: Position(blockId: pId, offset: 6), deleted: false));
      expect(
          m1.map(Position(blockId: pId, offset: 6), Assoc.after),
          MappedPosition(
              position: Position(blockId: pId, offset: 10), deleted: false));
      expect(
          m1.map(Position(blockId: pId, offset: 11)),
          MappedPosition(
              position: Position(blockId: pId, offset: 15), deleted: false));
      expect(
          m1.touches(Position(blockId: pId, offset: 0),
              Position(blockId: pId, offset: 5)),
          isFalse);
      expect(
          m1.touches(Position(blockId: pId, offset: 5),
              Position(blockId: pId, offset: 8)),
          isTrue);

      // Now delete 'big ' (6..10) -> 'hello world' and compose m1 + m2.
      final mid = insRes.document;
      expect(getBlock(mid, pId), isNotNull);
      final delRes = deleteRange(
        mid,
        Span(
          anchor: Position(blockId: pId, offset: 6),
          focus: Position(blockId: pId, offset: 10),
        ),
      );
      final m2 = createPositionMapping(mid, delRes.document, delRes.dirtyIds);
      expect(m2.map(Position(blockId: pId, offset: 8)).deleted, isTrue);
      final composed = composeMappings([m1, m2]);
      expect(composed.map(Position(blockId: pId, offset: 11)).position,
          Position(blockId: pId, offset: 11));
    });

    test('maps positions across paragraph split', () {
      final prev = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'abcdef')]),
          ),
        ]),
        const {},
        createTestAllocator('sp'),
      );
      final pId = topLevelBlockIds(prev).single;
      expect(getBlock(prev, pId), isNotNull);

      final splitRes = splitBlockAtPosition(
        prev,
        Position(blockId: pId, offset: 3),
        createTestAllocator('sp2'),
      );
      final next = splitRes.document;
      // Upstream split: the text before the cut moves into the NEW head; the
      // block keeps its id and the tail.
      final headId = getBlock(next, pId)!.prevSiblingId!;
      final m = createPositionMapping(prev, next, splitRes.dirtyIds);

      expect(m.restructured(pId), isTrue);
      expect(m.map(Position(blockId: pId, offset: 1)).position,
          Position(blockId: headId, offset: 1));
      expect(m.map(Position(blockId: pId, offset: 5)).position,
          Position(blockId: pId, offset: 2));
      expect(m.map(Position(blockId: pId, offset: 3)).position,
          Position(blockId: pId, offset: 0));
      expect(m.map(Position(blockId: pId, offset: 3), Assoc.before).position,
          Position(blockId: headId, offset: 3));
    });
  });

  group('decorations, built-in highlights & layers', () {
    test(
        'DecorationSet maps inline, widget, and block decorations through edits',
        () {
      final prev = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'hello world')]),
          ),
        ]),
        const {},
        createTestAllocator('dec'),
      );
      final pId = topLevelBlockIds(prev).single;
      expect(getBlock(prev, pId), isNotNull);

      final set = createDecorationSet(prev, [
        InlineDecoration(
          id: 'hl-1',
          from: Position(blockId: pId, offset: 6),
          to: Position(blockId: pId, offset: 11),
          style: const DecorationStyle(backgroundColor: '#ff0'),
        ),
        WidgetDecoration(
          id: 'w-1',
          at: Position(blockId: pId, offset: 6),
          side: Assoc.after,
          text: 'ghost',
        ),
        BlockDecoration(id: 'b-1', blockId: pId, cssClass: 'selected'),
      ]);

      expect(set.forBlock(pId).inline.single.start, 6);
      expect(set.forBlock(pId).widgets.single.text, 'ghost');
      expect(set.forBlock(pId).block.single.cssClass, 'selected');

      // Insert 'XX' at offset 0: inline shifts to [8, 13), widget shifts to 8, block stays.
      final res =
          insertText(prev, Position(blockId: pId, offset: 0), 'XX', const {});
      final m = createPositionMapping(prev, res.document, res.dirtyIds);
      final mapped = mapDecorationSet(set, res.document, m);

      expect(mapped.forBlock(pId).inline.single.start, 8);
      expect(mapped.forBlock(pId).inline.single.end, 13);
      expect(mapped.forBlock(pId).widgets.single.at.offset, 8);
      expect(mapped.forBlock(pId).block, hasLength(1));
      expect(changedDecorationBlocks(set, mapped), {pId});
    });

    test(
        'DecorationLayers merges find, comments, suggestions, group styles & host',
        () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              EmbedItem(
                embedType: commentStartEmbedType,
                properties: {'commentId': 'c1'},
              ),
              TextItem(text: 'hello world'),
              EmbedItem(
                embedType: commentEndEmbedType,
                properties: {'commentId': 'c1'},
              ),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('dl'),
      );
      final pId = topLevelBlockIds(doc).single;
      doc = mintInsertion(
        doc,
        Position(blockId: pId, offset: 6),
        '!',
        const {},
        const SuggestionMintInput(
          id: SuggestionId('s1'),
          author: 'alice',
          createdAt: 1,
          groupId: 'g1',
        ),
      ).document;

      final layers = createDecorationLayers();
      final matches = findMatches(doc, 'world');
      layers.setFind(doc, matches, 0);
      layers.setComments(doc,
          const [CommentHighlight(commentId: CommentId('c1'), active: true)]);
      layers.setSuggestions(
          doc, const [SuggestionHighlight(suggestionId: SuggestionId('s1'))]);
      layers.setSuggestionStyles(
        doc,
        (g) => const DecorationAttrs(cssClass: 'custom-group'),
      );
      layers.setHost(doc, [
        BlockDecoration(id: 'host-b', blockId: pId, cssClass: 'host'),
      ]);

      final bd = layers.merged.forBlock(pId);
      // 4 inline layers: suggestion highlight + group style + comment + find.
      expect(bd.inline, hasLength(4));
      expect(bd.block.single.id, 'host-b');
      expect(suggestionIdsOf(bd.inline.first.decoration.data), ['s1']);

      // Advance through a text edit at offset 1 -> layers shift cleanly.
      final before = doc;
      expect(getBlock(before, pId), isNotNull);
      final edit =
          insertText(before, Position(blockId: pId, offset: 1), 'A', const {});
      layers.advance(before, edit.document, edit.dirtyIds);
      expect(layers.merged.forBlock(pId).inline, hasLength(4));
    });
  });
}
