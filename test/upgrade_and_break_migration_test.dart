import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/legacy_break_embeds.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/upgrade.dart';

void main() {
  group('legacy_break_embeds', () {
    test('identifies legacy split and join embed types', () {
      expect(isLegacyBreakEmbedType(legacyBreakSplitEmbedType), isTrue);
      expect(isLegacyBreakEmbedType(legacyBreakJoinEmbedType), isTrue);
      expect(isLegacyBreakEmbedType('hard-break'), isFalse);
    });
  });

  group('normalizeLegacyAttrs', () {
    test('drops null entries and converts legacy formattingSuggestionId', () {
      final normalized = normalizeLegacyAttrs(const {
        'bold': true,
        'italic': null,
        formattingSuggestionAttr: 'sug-1',
        'color': '#ff0000',
      });
      expect(normalized.containsKey('italic'), isFalse);
      expect(normalized.containsKey(formattingSuggestionAttr), isFalse);
      expect(normalized['bold'], isTrue);
      expect(normalized['color'], '#ff0000');
      expect(normalized[formattingSuggestionKey(const SuggestionId('sug-1'))],
          isTrue);
    });
  });

  group('inspectDocument & assertNoLegacyStorage', () {
    test('reports schema 3 for clean document and passes guard', () {
      final state = createEmptyDocument(allocator: createTestAllocator('u'));
      final inspection = inspectDocument(state);
      expect(inspection.schemaVersion, currentSchemaVersion);
      expect(inspection.legacyBlocks, isEmpty);
      expect(() => assertNoLegacyStorage(state), returnsNormally);
    });

    test('infers schema 2 when legacy break embed or formatting key is present',
        () {
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(
                text: 'Hello',
                attrs: {formattingSuggestionAttr: 'fmt-1'},
              ),
            ]),
          ),
        ]),
        const {},
        createTestAllocator('inf'),
      );

      final inspection = inspectDocument(state);
      expect(inspection.schemaVersion, 2);
      expect(inspection.legacyBlocks, isNotEmpty);
      expect(
        () => assertNoLegacyStorage(state),
        throwsA(isA<LegacyDocumentError>()),
      );
    });

    test('throws IncompatibleDocumentError for newer schemaVersion', () {
      final state = createEmptyDocument(allocator: createTestAllocator('new'));
      state.doc.meta[schemaVersionKey] = currentSchemaVersion + 1;

      final inspection = inspectDocument(state);
      expect(inspection.schemaVersion, currentSchemaVersion + 1);
      expect(
        () => assertNoLegacyStorage(state),
        throwsA(isA<IncompatibleDocumentError>()),
      );
      expect(
        () => upgradeDocument(state),
        throwsA(isA<IncompatibleDocumentError>()),
      );
    });
  });

  group('convertBreakSuggestions', () {
    test(
        'migrates split and join embeds to Block.breakSuggestion and orphans invalid ones',
        () {
      final alloc = createTestAllocator('brk');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'First'),
              EmbedItem(
                embedType: legacyBreakSplitEmbedType,
                properties: {'suggestionId': 's-split'},
              ),
              EmbedItem(
                embedType: legacyBreakSplitEmbedType,
                properties: {'suggestionId': 's-dup-split'},
              ),
              EmbedItem(
                embedType: legacyBreakJoinEmbedType,
                properties: {'suggestionId': 's-join'},
              ),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'Last'),
              EmbedItem(
                embedType: legacyBreakJoinEmbedType,
                properties: {'suggestionId': 's-orphan-end'},
              ),
            ]),
          ),
        ]),
        const {},
        alloc,
      );

      final root = getBlock(state, state.rootId)!;
      final firstId = root.firstChildId!;
      final lastId = root.lastChildId!;

      final migrated = convertBreakSuggestions(state);
      final first = getBlock(migrated.state, firstId)!;
      final last = getBlock(migrated.state, lastId)!;

      // Embeds stripped from both blocks.
      expect(first.inlineContent!.items.length, 1);
      expect(last.inlineContent!.items.length, 1);

      // First block gets both insertionId and deletionId end-marks.
      expect(
        first.breakSuggestion,
        const BreakSuggestion(
          insertionId: SuggestionId('s-split'),
          deletionId: SuggestionId('s-join'),
        ),
      );

      // Last block has no next text sibling -> no breakSuggestion; orphaned!
      expect(last.breakSuggestion, isNull);
      expect(
        migrated.orphaned,
        [const SuggestionId('s-dup-split'), const SuggestionId('s-orphan-end')],
      );
    });
  });

  group('upgradeDocument', () {
    test(
        'normalizes attrs, converts break embeds, rewrites cross-refs, stamps schemaVersion = 3',
        () {
      final alloc = createTestAllocator('upg');
      final state = buildDocumentFromTree(
        ContainerBlockNode(type: 'document', children: [
          LeafBlockNode(
            type: 'heading',
            attrs: const {'level': 1},
            inlineContent: const InlineContent([
              TextItem(
                text: 'Chapter 1',
                attrs: {
                  'bold': true,
                  'staleNull': null,
                  formattingSuggestionAttr: 'fmt-1',
                },
              ),
              EmbedItem(
                embedType: legacyBreakSplitEmbedType,
                properties: {'suggestionId': 'brk-1'},
              ),
            ]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: const InlineContent([
              TextItem(text: 'See '),
              EmbedItem(
                embedType: crossReferenceEmbedType,
                properties: {'targetId': 'upg-1', 'refMode': 'text'},
              ),
              TextItem(text: ' and '),
              EmbedItem(
                embedType: crossReferenceEmbedType,
                properties: {'targetId': 'missing-id', 'refMode': 'text'},
              ),
            ]),
          ),
          LeafBlockNode(
            type: 'custom-legacy-widget',
            inlineContent: const InlineContent([TextItem(text: 'x')]),
          ),
        ]),
        const {},
        alloc,
      );

      // Add live suggestion record for brk-1 so endMarkOf can see it.
      state.doc.suggestions['brk-1'] = const SuggestionRecord(
        id: SuggestionId('brk-1'),
        kind: 'insertion',
        author: 'alice',
        createdAt: 100,
      ).toJson();

      final origins = <String?>[];
      void listener(Set<String> _, String? origin) => origins.add(origin);
      state.doc.onAfterTransaction(listener);

      final report = upgradeDocument(
        state,
        resolver: createDefaultComponentRegistry(),
        allocator: createTestAllocator('bm'),
      );
      state.doc.offAfterTransaction(listener);

      expect(origins, [upgradeOrigin]);
      expect(report.fromVersion, 2);
      expect(report.toVersion, currentSchemaVersion);
      expect(report.state.doc.meta[schemaVersionKey], currentSchemaVersion);
      expect(report.unregisteredTypes, ['custom-legacy-widget']);
      expect(report.orphanedBreakSuggestions, isEmpty);

      // Check heading block: attrs normalized, break embed converted, bookmark markers wrapped.
      final headingId =
          getBlock(report.state, report.state.rootId)!.firstChildId!;
      final heading = getBlock(report.state, headingId)!;
      expect(
        heading.breakSuggestion,
        const BreakSuggestion(insertionId: SuggestionId('brk-1')),
      );
      expect(endMarkOf(report.state, headingId)?.kind, BoundaryMarkKind.split);

      final textItem =
          heading.inlineContent!.items.whereType<TextItem>().single;
      expect(textItem.attrs.containsKey('staleNull'), isFalse);
      expect(textItem.attrs.containsKey(formattingSuggestionAttr), isFalse);
      expect(
        textItem.attrs[formattingSuggestionKey(const SuggestionId('fmt-1'))],
        isTrue,
      );

      // Check cross-references: first rewritten to bookmarkId, second marked broken.
      final paraId = heading.nextSiblingId!;
      final para = getBlock(report.state, paraId)!;
      final xrefs = para.inlineContent!.items
          .whereType<EmbedItem>()
          .where((e) => e.embedType == crossReferenceEmbedType)
          .toList();
      expect(xrefs.length, 2);
      expect(xrefs[0].properties.containsKey('targetId'), isFalse);
      expect(xrefs[0].properties['bookmarkId'], isA<String>());
      expect(xrefs[1].properties.containsKey('targetId'), isFalse);
      expect(xrefs[1].properties.containsKey('bookmarkId'), isFalse);

      expect(report.crossReferences.rewritten, [paraId]);
      expect(report.crossReferences.broken, [paraId]);

      final bookmarks = collectBookmarks(report.state);
      expect(bookmarks.containsKey(xrefs[0].properties['bookmarkId']), isTrue);

      // Idempotent second run.
      final second = upgradeDocument(report.state);
      expect(second.fromVersion, currentSchemaVersion);
      expect(second.toVersion, currentSchemaVersion);
      expect(second.upgradedBlocks, isEmpty);
      expect(() => assertNoLegacyStorage(second.state), returnsNormally);
    });

    test('raw List inlineContent is detected as schema 1', () {
      final state = createEmptyDocument(allocator: createTestAllocator('v1'));
      final paraId = getBlock(state, state.rootId)!.firstChildId!;
      state.doc.blocks[paraId.value]![BlockFields.inlineContent] = [
        {'kind': 'text', 'text': 'legacy v1'}
      ];
      final inspection = inspectDocument(state);
      expect(inspection.schemaVersion, 1);
      expect(
        () => assertNoLegacyStorage(state),
        throwsA(isA<LegacyDocumentError>()),
      );
    });
  });
}
