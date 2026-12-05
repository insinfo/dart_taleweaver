import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_line_break.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/mark.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

void main() {
  group('stacked formatting suggestions & Lamport order', () {
    test(
        'newer formatting suggestion shadows older on accept regardless of resolve order',
        () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'hello')]),
          ),
        ]),
        const {},
        createTestAllocator('sf'),
      );
      final pId = topLevelBlockIds(doc).single;
      final span = Span(
        anchor: Position(blockId: pId, offset: 0),
        focus: Position(blockId: pId, offset: 5),
      );

      final s1 = const SuggestionId('fmt-1');
      final s2 = const SuggestionId('fmt-2');

      doc = markFormatting(
        doc,
        span,
        const {'color': '#111', 'bold': true},
        SuggestionMintInput(id: s1, author: 'alice', createdAt: 100),
      ).document;
      doc = markFormatting(
        doc,
        span,
        const {'color': '#222'},
        SuggestionMintInput(
            id: s2,
            author: 'bob',
            createdAt: 50), // earlier clock, higher Lamport order!
      ).document;

      final rec1 = readSuggestionRecord(doc.doc, s1)!;
      final rec2 = readSuggestionRecord(doc.doc, s2)!;
      expect(rec2.order!, greaterThan(rec1.order!));

      // Accept s2 FIRST: sets color=#222 and shadows 'color' on s1.
      doc = acceptSuggestion(doc, s2).document;
      var item = getBlock(doc, pId)!.inlineContent!.items.single as TextItem;
      expect(item.attrs['color'], '#222');
      expect(item.attrs['bold'], isNull);

      // Now accept s1: applies bold=true, does NOT overwrite color=#222!
      doc = acceptSuggestion(doc, s1).document;
      item = getBlock(doc, pId)!.inlineContent!.items.single as TextItem;
      expect(item.attrs['color'], '#222');
      expect(item.attrs['bold'], isTrue);
      expect(formattingSuggestionIds(item.attrs), isEmpty);
    });
  });

  group('suggestion groups & range index', () {
    test(
        'getSuggestionGroups groups by groupId and acceptSuggestionGroup resolves all members',
        () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'hello world')]),
          ),
        ]),
        const {},
        createTestAllocator('sg'),
      );
      final pId = topLevelBlockIds(doc).single;

      doc = markDeletion(
        doc,
        Span(
          anchor: Position(blockId: pId, offset: 0),
          focus: Position(blockId: pId, offset: 5),
        ),
        const SuggestionMintInput(
          id: SuggestionId('g-del'),
          author: 'bot',
          createdAt: 1,
          groupId: 'proposal-1',
          metadata: {'reason': 'tone'},
        ),
      ).document;
      doc = mintInsertion(
        doc,
        Position(blockId: pId, offset: 5),
        'hi',
        const {},
        const SuggestionMintInput(
          id: SuggestionId('g-ins'),
          author: 'bot',
          createdAt: 1,
          groupId: 'proposal-1',
          metadata: {'reason': 'tone'},
        ),
      ).document;

      final resolved = getResolvedSuggestions(doc);
      expect(resolved, hasLength(2));
      final groups = getSuggestionGroups(doc);
      expect(groups, hasLength(1));
      expect(groups.single.id, 'proposal-1');
      expect(groups.single.suggestions, hasLength(2));
      expect(groups.single.metadata, {'reason': 'tone'});

      doc = acceptSuggestionGroup(doc, 'proposal-1').document;
      expect(getResolvedSuggestions(doc), isEmpty);
      expect(
        (getBlock(doc, pId)!.inlineContent!.items.single as TextItem).text,
        'hi world',
      );
    });
  });

  group('break suggestions & line breaks', () {
    test('endMarkOf, boundaryMergesInView, and boundaryRangeParts', () {
      var doc = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'first')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'second')]),
          ),
        ]),
        const {},
        createTestAllocator('bs'),
      );
      final ids = topLevelBlockIds(doc);
      final p1 = ids[0];
      final p2 = ids[1];
      const sid = SuggestionId('join-1');

      doc = applyOperation(doc, (d) {
        writeSuggestionRecordInTx(
          d,
          const SuggestionRecord(
            id: sid,
            kind: 'deletion',
            author: 'alice',
            createdAt: 10,
          ),
        );
        setBreakSuggestionTagInTx(d, p1, deletionId: sid);
      }).document;

      final mark = endMarkOf(doc, p1);
      expect(mark, isNotNull);
      expect(mark!.kind, BoundaryMarkKind.join);
      expect(mark.suggestionIds, [sid]);

      final b1 = getBlock(doc, p1)!;
      final b2 = getBlock(doc, p2)!;
      expect(boundaryMergesInView(doc, b1, b2, SuggestionView.suggesting),
          isFalse);
      expect(
          boundaryMergesInView(doc, b1, b2, SuggestionView.finalView), isTrue);
      expect(boundaryMergesInView(doc, b1, b2, SuggestionView.originalView),
          isFalse);

      final range = resolveSuggestionRange(doc, sid);
      expect(range, isNotNull);
      expect(range!.start, Position(blockId: p1, offset: 5));
      expect(range.end, Position(blockId: p2, offset: 0));
    });

    test('insertLineBreak and mintLineBreak with EmbedItem visibility', () {
      var doc = createEmptyDocument(allocator: createTestAllocator('lb'));
      final pId = topLevelBlockIds(doc).single;
      doc = insertLineBreak(doc, Position(blockId: pId, offset: 0)).document;
      expect(
        (getBlock(doc, pId)!.inlineContent!.items.single as EmbedItem)
            .embedType,
        hardBreakEmbedType,
      );

      doc = mintLineBreak(
        doc,
        Position(blockId: pId, offset: 1),
        const SuggestionMintInput(
          id: SuggestionId('lb-1'),
          author: 'alice',
          createdAt: 1,
        ),
      ).document;
      final items = getBlock(doc, pId)!.inlineContent!.items;
      expect(items, hasLength(2));
      expect(itemVisibleInView(items[1], SuggestionView.finalView), isTrue);
      expect(itemVisibleInView(items[1], SuggestionView.originalView), isFalse);

      doc = rejectSuggestion(doc, const SuggestionId('lb-1')).document;
      expect(getBlock(doc, pId)!.inlineContent!.items, hasLength(1));
    });
  });

  group('History batching & advanceDocument', () {
    test(
        'beginBatch/endBatch merges commits into one undo step; abortBatch rolls back',
        () {
      var doc = createEmptyDocument(allocator: createTestAllocator('hb'));
      final pId = topLevelBlockIds(doc).single;
      final history = createHistory(doc);

      expect(history.batching, isFalse);
      history.beginBatch();
      expect(history.batching, isTrue);

      history.beginCapture();
      doc = insertText(doc, Position(blockId: pId, offset: 0), 'A', const {})
          .document;
      history.commit();

      history.beginCapture();
      doc = insertText(doc, Position(blockId: pId, offset: 1), 'B', const {})
          .document;
      history.commit();

      history.endBatch();
      expect(history.batching, isFalse);
      history.advanceDocument(doc);
      expect(history.currentDocument, same(doc));

      // One undo reverts BOTH 'A' and 'B'.
      final undone = history.undo();
      expect(undone, isNotNull);
      doc = freshDocumentFromDoc(doc);
      expect(getBlock(doc, pId)!.inlineContent!.items, isEmpty);
      expect(history.canUndo, isFalse);

      // abortBatch rolls back mutations.
      history.beginBatch();
      history.beginCapture();
      doc = insertText(doc, Position(blockId: pId, offset: 0), 'X', const {})
          .document;
      history.commit();
      history.abortBatch();
      doc = freshDocumentFromDoc(doc);
      expect(getBlock(doc, pId)!.inlineContent!.items, isEmpty);
      expect(history.canUndo, isFalse);
    });
  });
}
