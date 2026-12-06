import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/state/assert_same_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_init.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_attrs.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/serialize/html_encode.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

class _TestAttr extends AttrInterpreter {
  @override
  final String attrKey;
  @override
  final MarkSpec? mark;
  @override
  final bool inheritOnSplit;

  _TestAttr(this.attrKey, {this.mark, this.inheritOnSplit = true});

  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
}

void main() {
  group('split_block parity', () {
    test(
        'one-shot attrs follow the content to the new head; the tail keeps the id',
        () {
      final alloc = createTestAllocator('sp');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'list-item',
            attrs: const {
              'listId': 'l1',
              'listLevel': 0,
              'listCounterOverride': 5,
              'customOneShot': 'keep-only-once',
              'textAlign': 'center',
            },
            inlineContent: const InlineContent([TextItem(text: 'HelloWorld')]),
          ),
        ]),
        const {},
        alloc,
      );

      final registry = AttrRegistry()
        ..register(_TestAttr('customOneShot', inheritOnSplit: false))
        ..register(_TestAttr('bold'))
        ..register(_TestAttr('link', mark: const MarkSpec(inclusive: false)));
      bindAttrRegistry(state.doc, registry);

      final origId = getBlock(state, state.rootId)!.firstChildId!;
      final res = splitBlockAtPosition(
        state,
        Position(blockId: origId, offset: 5),
        alloc,
      );

      // Upstream polarity: the tail keeps the original id, the head is new.
      final tail = getBlock(res.state, origId)!;
      final headId = tail.prevSiblingId!;
      final head = getBlock(res.state, headId)!;
      expect(headId, isNot(origId));
      expect((head.inlineContent!.items.single as TextItem).text, 'Hello');
      expect((tail.inlineContent!.items.single as TextItem).text, 'World');

      // One-shot attrs follow the content before the cut (k > 0): moved to
      // the head, stripped from the tail.
      expect(head.attrs['listCounterOverride'], 5);
      expect(head.attrs['customOneShot'], 'keep-only-once');
      expect(tail.attrs.containsKey('listCounterOverride'), isFalse);
      expect(tail.attrs.containsKey('customOneShot'), isFalse);
      expect(tail.attrs['listId'], 'l1');
      expect(tail.attrs['textAlign'], 'center');
    });

    test(
        'keeps bookmark pairs intact across split via splitOffsetBetweenMarkers',
        () {
      final alloc = createTestAllocator('bmsp');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'bm1'},
              ),
              TextItem(text: 'Hello'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'bm1'},
              ),
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'bm2'},
              ),
              TextItem(text: 'World'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'bm2'},
              ),
            ]),
          ),
        ]),
        const {},
        alloc,
      );

      final paraId = getBlock(state, state.rootId)!.firstChildId!;
      // Offset 6 is right after 'Hello' and before bookmark-end(bm1).
      // splitOffsetBetweenMarkers snaps past bookmark-end(bm1) and before bookmark-start(bm2).
      final res = splitBlockAtPosition(
        state,
        Position(blockId: paraId, offset: 6),
        alloc,
      );

      final bookmarks = collectBookmarks(res.state);
      expect(bookmarks.keys, containsAll(['bm1', 'bm2']));
      final headId = getBlock(res.state, paraId)!.prevSiblingId!;
      expect(bookmarks['bm1']!.start.blockId, headId);
      expect(bookmarks['bm1']!.end.blockId, headId);
      expect(bookmarks['bm2']!.start.blockId, paraId);
      expect(bookmarks['bm2']!.end.blockId, paraId);
    });

    test('propagates headMarkAttrs from inclusive formatting at caret', () {
      final alloc = createTestAllocator('hm');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(
                text: 'BoldLink',
                attrs: {'bold': true, 'link': 'https://example.com'},
              ),
            ]),
          ),
        ]),
        const {},
        alloc,
      );

      bindAttrRegistry(
        state.doc,
        AttrRegistry()
          ..register(_TestAttr('bold'))
          ..register(_TestAttr('link', mark: const MarkSpec(inclusive: false))),
      );

      final paraId = getBlock(state, state.rootId)!.firstChildId!;
      final res = splitBlockAtPosition(
        state,
        Position(blockId: paraId, offset: 4),
        alloc,
      );

      final head =
          getBlock(res.state, getBlock(res.state, paraId)!.prevSiblingId!)!;
      expect(head.markAttrs, const {'bold': true});
    });
  });

  group('merge_blocks parity (markParagraphMarkDeletion)', () {
    test('marks deletion on Block.breakSuggestion without destroying block',
        () {
      final alloc = createTestAllocator('m');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'One')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Two')]),
          ),
        ]),
        const {},
        alloc,
      );

      final root = getBlock(state, state.rootId)!;
      final firstId = root.firstChildId!;
      final secondId = root.lastChildId!;

      final res = markParagraphMarkDeletion(
        state,
        firstId,
        const SuggestionMintInput(
          id: SuggestionId('del-1'),
          author: 'alice',
          createdAt: 1000,
        ),
      );

      expect(res.removedBoundary, isNull);
      // Both blocks still exist.
      expect(getBlock(res.state, firstId), isNotNull);
      expect(getBlock(res.state, secondId), isNotNull);
      expect(
        getBlock(res.state, firstId)!.breakSuggestion,
        const BreakSuggestion(deletionId: SuggestionId('del-1')),
      );
      expect(endMarkOf(res.state, firstId)?.kind, BoundaryMarkKind.join);
      expect(
        readSuggestionRecord(res.state.doc, const SuggestionId('del-1'))?.kind,
        'deletion',
      );

      // Repeat call by another author is an identity no-op (already deletion-keyed).
      final repeat = markParagraphMarkDeletion(
        res.state,
        firstId,
        const SuggestionMintInput(
          id: SuggestionId('del-2'),
          author: 'bob',
          createdAt: 1001,
        ),
      );
      expect(identical(repeat.state, res.state), isTrue);

      // Last paragraph's ¶ is not deletable -> identity no-op.
      final lastNoop = markParagraphMarkDeletion(
        res.state,
        secondId,
        const SuggestionMintInput(
          id: SuggestionId('del-3'),
          author: 'alice',
          createdAt: 1002,
        ),
      );
      expect(identical(lastNoop.state, res.state), isTrue);
    });

    test('removes author own pending insertion mark for real', () {
      final alloc = createTestAllocator('rm');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Hello')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'World')]),
          ),
        ]),
        const {},
        alloc,
      );

      final root = getBlock(state, state.rootId)!;
      final firstId = root.firstChildId!;
      final secondId = root.lastChildId!;

      // Tag first block as Alice's pending insertion.
      final tagged = applyOperation(state, (doc) {
        writeBreakTagInTx(
            doc, firstId, insertionTagKey, const SuggestionId('ins-1'));
        writeSuggestionRecordInTx(
          doc,
          const SuggestionRecord(
            id: SuggestionId('ins-1'),
            kind: 'insertion',
            author: 'alice',
            createdAt: 500,
          ),
        );
      }).state;

      final res = markParagraphMarkDeletion(
        tagged,
        firstId,
        const SuggestionMintInput(
          id: SuggestionId('del-own'),
          author: 'alice',
          createdAt: 600,
        ),
      );

      // TS merge convention: ¶first goes, the paragraph after it survives
      // holding [...first, ...second]; the caret goes to the seam there.
      expect(res.removedBoundary, isNotNull);
      expect(res.removedBoundary!.survivorId, secondId);
      expect(res.removedBoundary!.offset, 5);
      expect(getBlock(res.state, firstId), isNull);
      expect(
        (getBlock(res.state, secondId)!.inlineContent!.items.single as TextItem)
            .text,
        'HelloWorld',
      );
    });
  });

  group('section_break parity (applySectionBreakAsSuggestion)', () {
    test(
        'inserts tracked section break with SuggestionRecord and Block.breakSuggestion',
        () {
      final alloc = createTestAllocator('sb');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Sec 1')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'Sec 2')]),
          ),
        ]),
        const {},
        alloc,
      );

      final root = getBlock(state, state.rootId)!;
      final p1 = root.firstChildId!;
      final p2 = root.lastChildId!;

      final res = applySectionBreakAsSuggestion(
        state,
        Position(blockId: p2, offset: 0),
        alloc,
        const SuggestionMintInput(
          id: SuggestionId('sec-ins-1'),
          author: 'alice',
          createdAt: 2000,
        ),
      );

      final s = res.result.state;
      // TS split convention: the break splits p2 at 0 — the new empty head H
      // carries the section end (and the key); p2 keeps its id and text in
      // the following section.
      final sections = [
        for (var c = getBlock(s, s.rootId)!.firstChildId;
            c != null;
            c = getBlock(s, c)!.nextSiblingId)
          c,
      ];
      expect(sections, hasLength(2));
      final head = getBlock(s, sections[0])!.lastChildId!;
      expect(getBlock(s, sections[0])!.firstChildId, p1);
      expect(getBlock(s, head)!.inlineContent!.items, isEmpty);
      expect(getBlock(s, p1)!.breakSuggestion, isNull);
      expect(
        getBlock(s, head)!.breakSuggestion,
        const BreakSuggestion(insertionId: SuggestionId('sec-ins-1')),
      );
      expect(
        readSuggestionRecord(s.doc, const SuggestionId('sec-ins-1'))?.kind,
        'insertion',
      );
      expect(endMarkOf(s, head)?.kind, BoundaryMarkKind.sectionInsert);
      expect(getBlock(s, p2)!.parentId, sections[1]);
      expect(res.newCursorBlockId, p2);
    });
  });

  group('assertSameTree & BlockInit', () {
    test('assertSameTree passes for same tree and throws across trees', () {
      final alloc = createTestAllocator('tr');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'A')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([TextItem(text: 'B')]),
          ),
        ]),
        const {},
        alloc,
      );

      final root = getBlock(state, state.rootId)!;
      final p1 = root.firstChildId!;
      final p2 = root.lastChildId!;

      expect(() => assertSameTree(state, p1, p2), returnsNormally);

      // Add an embed-content block in another tree.
      const embedId = BlockId('emb-1');
      state.doc.setEmbedContentMap(embedId.value, {
        'type': 'paragraph',
        'attrs': <String, dynamic>{},
        'inlineContent': const InlineContent([TextItem(text: 'Footnote')]),
      });

      expect(
        () => assertSameTree(state, p1, embedId),
        throwsStateError,
      );
      expect(
        () => assertSameTree(state, p1, const BlockId('does-not-exist')),
        throwsStateError,
      );
    });

    test('validateBlockInit checks leaf/atomic/container shapes', () {
      final resolver = createDefaultComponentRegistry();

      expect(
        () => validateBlockInit(
          const BlockInit(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'ok')]),
          ),
          resolver,
        ),
        returnsNormally,
      );
      expect(
        () => validateBlockInit(
          const BlockInit(type: 'horizontal-line'),
          resolver,
        ),
        returnsNormally,
      );
      expect(
        () => validateBlockInit(
          const BlockInit(
            type: 'section',
            children: [BlockInit(type: 'paragraph')],
          ),
          resolver,
        ),
        returnsNormally,
      );

      // Invalid: inline leaf with children.
      expect(
        () => validateBlockInit(
          const BlockInit(
            type: 'paragraph',
            children: [BlockInit(type: 'paragraph')],
          ),
          resolver,
        ),
        throwsStateError,
      );
      // Invalid: atomic leaf with inlineContent.
      expect(
        () => validateBlockInit(
          const BlockInit(
            type: 'horizontal-line',
            inlineContent: InlineContent([]),
          ),
          resolver,
        ),
        throwsStateError,
      );
      // Invalid: container with inlineContent.
      expect(
        () => validateBlockInit(
          const BlockInit(
            type: 'section',
            inlineContent: InlineContent([]),
          ),
          resolver,
        ),
        throwsStateError,
      );
    });
  });

  group('html_encode cross-reference encoding', () {
    test(
        'encodes bookmarkId and legacy targetId cross-references as anchor links',
        () {
      final alloc = createTestAllocator('xr');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'heading',
            attrs: const {'level': 2},
            inlineContent: const InlineContent([
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'bm-intro'},
              ),
              TextItem(text: 'Introduction'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'bm-intro'},
              ),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'See '),
              EmbedItem(
                embedType: crossReferenceEmbedType,
                properties: {'bookmarkId': 'bm-intro', 'refMode': 'text'},
              ),
              TextItem(text: ' / legacy '),
              EmbedItem(
                embedType: crossReferenceEmbedType,
                properties: {'targetId': 'xr-1', 'refMode': 'text'},
              ),
              TextItem(text: ' / broken '),
              EmbedItem(
                embedType: crossReferenceEmbedType,
                properties: {'bookmarkId': 'bm-missing', 'refMode': 'text'},
              ),
            ]),
          ),
        ]),
        const {},
        alloc,
      );

      final html = encodeHtml(state);
      expect(html, contains('<a id="bm-intro"></a>Introduction'));
      expect(html, contains('<a href="#bm-intro">Introduction</a>'));
      expect(html, contains('<a href="#xr-1">Introduction</a>'));
      expect(
        html,
        contains('<a href="#bm-missing">$brokenCrossReferenceText</a>'),
      );
    });
  });
}
