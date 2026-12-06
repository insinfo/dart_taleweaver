/// Document schema inspection and explicit one-shot upgrade to schema 3.
///
/// Port of `upgrade.ts`.
library;

import 'attrs.dart';
import 'block_id.dart';
import 'block_kinds.dart';
import 'block_schema.dart';
import 'bookmarks.dart';
import 'break_tags.dart';
import 'inline_content.dart';
import 'legacy_break_embeds.dart';
import 'ops/insert_cross_reference.dart';
import 'paragraph_neighbour.dart';
import 'state.dart';
import 'suggestions.dart';
import 'tw_doc.dart';

/// Current document storage schema version.
const int currentSchemaVersion = 3;

/// Metadata key storing the document's schema version in `doc.meta`.
const String schemaVersionKey = 'schemaVersion';

/// Transaction origin for [upgradeDocument] / [convertBreakSuggestions].
const String upgradeOrigin = 'upgrade';

/// Thrown when a document was written by a newer engine schema.
class IncompatibleDocumentError implements Exception {
  final String message;

  const IncompatibleDocumentError(this.message);

  @override
  String toString() => 'IncompatibleDocumentError: $message';
}

/// Thrown when a document uses a legacy schema (< [currentSchemaVersion]).
class LegacyDocumentError implements Exception {
  final List<BlockId> legacyBlocks;
  final String message;

  LegacyDocumentError(this.legacyBlocks, [String? message])
      : message = message ??
            'document uses a legacy schema (${legacyBlocks.length} legacy block(s)); run upgradeDocument first';

  @override
  String toString() => 'LegacyDocumentError: $message';
}

/// Result of [inspectDocument]: effective schema version + legacy block IDs.
class DocumentInspection {
  final int schemaVersion;
  final List<BlockId> legacyBlocks;

  const DocumentInspection({
    required this.schemaVersion,
    required this.legacyBlocks,
  });
}

/// Cross-reference migration summary inside [UpgradeReport].
class CrossReferenceUpgradeReport {
  final List<BlockId> rewritten;
  final List<BlockId> broken;

  const CrossReferenceUpgradeReport({
    required this.rewritten,
    required this.broken,
  });
}

/// Result of [upgradeDocument]: migration report + upgraded [State].
class UpgradeReport {
  final int fromVersion;
  final int toVersion;
  final State state;
  final List<BlockId> upgradedBlocks;
  final List<SuggestionId> orphanedBreakSuggestions;
  final List<String> unregisteredTypes;
  final CrossReferenceUpgradeReport crossReferences;

  const UpgradeReport({
    required this.fromVersion,
    required this.toVersion,
    required this.state,
    required this.upgradedBlocks,
    required this.orphanedBreakSuggestions,
    required this.unregisteredTypes,
    required this.crossReferences,
  });

  /// Upstream alias for [state].
  Document get document => state;
}

/// Normalize one legacy run's attrs:
/// - drops stored `null` values;
/// - converts the legacy single formatting-suggestion attr
///   (`formattingSuggestionId: <id>`) into the stacked tag
///   (`formattingSuggestionId:<id>: true`).
ReadonlyAttrs normalizeLegacyAttrs(ReadonlyAttrs attrs) {
  final out = <String, dynamic>{};
  for (final entry in attrs.entries) {
    final key = entry.key;
    final value = entry.value;
    if (value == null) continue;
    if (key == formattingSuggestionAttr) {
      if (value is String && value.isNotEmpty) {
        out[formattingSuggestionKey(SuggestionId(value))] = true;
      }
      continue;
    }
    out[key] = value;
  }
  return Map<String, dynamic>.unmodifiable(out);
}

bool _attrsNeedNormalization(ReadonlyAttrs attrs) {
  for (final entry in attrs.entries) {
    if (entry.value == null || entry.key == formattingSuggestionAttr) {
      return true;
    }
  }
  return false;
}

List<BlockId> _allBlockIds(TwDoc doc) {
  return [
    for (final k in doc.blocks.keys) BlockId(k),
    for (final k in doc.embedContents.keys) BlockId(k),
    for (final k in doc.templateContents.keys) BlockId(k),
  ];
}

int _inferSchemaVersion(TwDoc doc) {
  var hasLegacyV2 = false;
  final tables = [doc.blocks, doc.embedContents, doc.templateContents];
  for (final table in tables) {
    for (final fields in table.values) {
      final rawIc = fields[BlockFields.inlineContent];
      if (rawIc is List) {
        return 1;
      }
      if (rawIc is InlineContent) {
        for (final item in rawIc.items) {
          if (_attrsNeedNormalization(item.attrs)) {
            hasLegacyV2 = true;
          }
          if (item is EmbedItem) {
            if (isLegacyBreakEmbedType(item.embedType)) {
              hasLegacyV2 = true;
            } else if (item.embedType == crossReferenceEmbedType &&
                item.properties.containsKey('targetId') &&
                !item.properties.containsKey('bookmarkId')) {
              hasLegacyV2 = true;
            }
          }
        }
      }
    }
  }
  return hasLegacyV2 ? 2 : currentSchemaVersion;
}

/// Inspect [state] and return its effective schema version and legacy blocks.
DocumentInspection inspectDocument(State state) {
  final stored = state.doc.meta[schemaVersionKey];
  final schemaVersion = stored is int ? stored : _inferSchemaVersion(state.doc);
  return DocumentInspection(
    schemaVersion: schemaVersion,
    legacyBlocks: schemaVersion < currentSchemaVersion
        ? List.unmodifiable(_allBlockIds(state.doc))
        : const [],
  );
}

/// Load guard: throws [IncompatibleDocumentError] for a newer schema or
/// [LegacyDocumentError] for an older schema.
void assertNoLegacyStorage(State state) {
  final inspection = inspectDocument(state);
  if (inspection.schemaVersion > currentSchemaVersion) {
    throw IncompatibleDocumentError(
      'document schema ${inspection.schemaVersion} is newer than this '
      'engine\'s $currentSchemaVersion',
    );
  }
  if (inspection.schemaVersion < currentSchemaVersion) {
    throw LegacyDocumentError(inspection.legacyBlocks);
  }
}

bool _hasNextTextBlock(State state, TwDoc doc, String blockId,
    Map<String, Map<String, dynamic>> table) {
  final fields = table[blockId];
  if (fields == null) return false;
  final nextRaw = fields[BlockFields.nextSiblingId];
  if (nextRaw is String) {
    final nextMap = table[nextRaw];
    if (nextMap != null && nextMap[BlockFields.inlineContent] != null) {
      return true;
    }
    return false;
  }
  // Across doc-root section boundary (main tree only).
  if (identical(table, doc.blocks)) {
    final b = getBlock(state, BlockId(blockId));
    if (b != null) {
      final after = blockAfter(state, b)?.block;
      return after != null && after.inlineContent != null;
    }
  }
  return false;
}

void _convertBreakSuggestionsInTx(
  State preState,
  TwDoc doc,
  List<SuggestionId> orphaned,
  Set<BlockId> touchedBlocks,
) {
  final tables = [doc.blocks, doc.embedContents, doc.templateContents];
  for (final table in tables) {
    for (final entry in table.entries) {
      final blockId = entry.key;
      final fields = entry.value;
      final rawIc = fields[BlockFields.inlineContent];
      if (rawIc is! InlineContent) continue;

      final found = <({bool isInsertion, SuggestionId id})>[];
      final kept = <InlineItem>[];
      for (final item in rawIc.items) {
        if (item is EmbedItem && isLegacyBreakEmbedType(item.embedType)) {
          final sid = item.properties['suggestionId'];
          if (sid is String && sid.isNotEmpty) {
            found.add((
              isInsertion: item.embedType == legacyBreakSplitEmbedType,
              id: SuggestionId(sid),
            ));
          }
          continue;
        }
        kept.add(item);
      }

      if (kept.length == rawIc.items.length) continue;

      // Dropping a mid-content embed leaves two abutting runs: re-coalesce
      // equal-attr neighbours (upstream Y.Text merges them by construction).
      fields[BlockFields.inlineContent] =
          InlineContent(mergeAdjacentTextItems(kept));
      doc.markDirty(blockId);
      touchedBlocks.add(BlockId(blockId));

      if (!_hasNextTextBlock(preState, doc, blockId, table)) {
        for (final f in found) {
          orphaned.add(f.id);
        }
        continue;
      }

      final existing = breakSuggestionFromMap(fields);
      var insId = existing?.insertionId;
      var delId = existing?.deletionId;

      for (final f in found) {
        if (f.isInsertion) {
          if (insId == null) {
            insId = f.id;
          } else {
            orphaned.add(f.id);
          }
        } else {
          if (delId == null) {
            delId = f.id;
          } else {
            orphaned.add(f.id);
          }
        }
      }

      if (insId != null || delId != null) {
        fields.remove(insertionTagKey);
        fields.remove(deletionTagKey);
        fields[BlockFields.breakSuggestion] = BreakSuggestion(
          insertionId: insId,
          deletionId: delId,
        );
      }
    }
  }
}

/// Migrate legacy `block-split-suggestion` and `block-join-suggestion` inline
/// embeds across all trees into `Block.breakSuggestion` end-marks.
///
/// Embeds on blocks with no next text sibling, or duplicate embeds of the same
/// kind on one block, are dropped and their IDs returned in `orphaned`.
({State state, List<SuggestionId> orphaned}) convertBreakSuggestions(
    State state) {
  final orphaned = <SuggestionId>[];
  final touched = <BlockId>{};
  final result = applyOperation(
    state,
    (doc) {
      _convertBreakSuggestionsInTx(state, doc, orphaned, touched);
    },
    origin: upgradeOrigin,
  );
  return (
    state: result.state,
    orphaned: List<SuggestionId>.unmodifiable(orphaned),
  );
}

/// Upgrade [state] to [currentSchemaVersion] (schema 3) in one transaction
/// with origin [upgradeOrigin]:
/// - normalizes legacy formatting suggestion keys (`formattingSuggestionId` →
///   `formattingSuggestionId:<id>: true`) and drops null attrs;
/// - converts legacy `block-split-suggestion` / `block-join-suggestion` embeds
///   into `Block.breakSuggestion` end-marks;
/// - re-anchors legacy `targetId`-only cross-references to paired bookmarks;
/// - stamps `doc.meta['schemaVersion'] = 3`.
///
/// Idempotent on an already-current document.
UpgradeReport upgradeDocument(
  State state, {
  BlockKindResolver? resolver,
  IdAllocator? allocator,
}) {
  final inspection = inspectDocument(state);
  final fromVersion = inspection.schemaVersion;
  if (fromVersion > currentSchemaVersion) {
    throw IncompatibleDocumentError(
      'document schema $fromVersion is newer than this '
      'engine\'s $currentSchemaVersion',
    );
  }

  final alloc = allocator ?? productionAllocator;
  final upgradedBlocks = <BlockId>{};
  final orphanedBreakSuggestions = <SuggestionId>[];
  final unregisteredTypes = <String>{};
  final rewrittenXrefs = <BlockId>[];
  final brokenXrefs = <BlockId>[];

  final result = applyOperation(
    state,
    (doc) {
      final tables = [doc.blocks, doc.embedContents, doc.templateContents];

      // 0. Check unregistered block types if a resolver is provided.
      if (resolver != null) {
        for (final table in tables) {
          for (final fields in table.values) {
            final type = fields[BlockFields.type];
            if (type is String && resolver.getBlockKind(type) == null) {
              unregisteredTypes.add(type);
            }
          }
        }
      }

      // 1. Normalize legacy attrs on every inline item.
      for (final table in tables) {
        for (final entry in table.entries) {
          final blockId = entry.key;
          final fields = entry.value;
          final rawIc = fields[BlockFields.inlineContent];
          if (rawIc is! InlineContent) continue;

          var changed = false;
          final nextItems = <InlineItem>[];
          for (final item in rawIc.items) {
            if (_attrsNeedNormalization(item.attrs)) {
              changed = true;
              final norm = normalizeLegacyAttrs(item.attrs);
              if (item is TextItem) {
                nextItems.add(TextItem(text: item.text, attrs: norm));
              } else if (item is EmbedItem) {
                nextItems.add(EmbedItem(
                  embedType: item.embedType,
                  attrs: norm,
                  properties: item.properties,
                ));
              }
            } else {
              nextItems.add(item);
            }
          }
          if (changed) {
            fields[BlockFields.inlineContent] = InlineContent(nextItems);
            doc.markDirty(blockId);
            upgradedBlocks.add(BlockId(blockId));
          }
        }
      }

      // 2. Convert legacy break embeds into Block.breakSuggestion end-marks.
      _convertBreakSuggestionsInTx(
        state,
        doc,
        orphanedBreakSuggestions,
        upgradedBlocks,
      );

      // 3. Re-anchor legacy targetId-only cross-reference fields to bookmarks.
      final bookmarkOfTarget = <String, String>{};
      for (final table in tables) {
        for (final entry in table.entries) {
          final blockId = entry.key;
          final fields = entry.value;
          final rawIc = fields[BlockFields.inlineContent];
          if (rawIc is! InlineContent) continue;

          var changed = false;
          final nextItems = <InlineItem>[];
          for (final item in rawIc.items) {
            if (item is EmbedItem &&
                item.embedType == crossReferenceEmbedType &&
                !item.properties.containsKey('bookmarkId') &&
                item.properties.containsKey('targetId')) {
              changed = true;
              final targetRaw = item.properties['targetId'];
              final targetMap =
                  targetRaw is String ? doc.blocks[targetRaw] : null;
              final targetIc = targetMap?[BlockFields.inlineContent];
              final nextProps = Map<String, dynamic>.of(item.properties)
                ..remove('targetId');
              if (targetRaw is String && targetIc is InlineContent) {
                final bmId = bookmarkOfTarget.putIfAbsent(
                  targetRaw,
                  () => alloc.allocate().value,
                );
                nextProps['bookmarkId'] = bmId;
                rewrittenXrefs.add(BlockId(blockId));
              } else {
                brokenXrefs.add(BlockId(blockId));
              }
              nextItems.add(EmbedItem(
                embedType: item.embedType,
                attrs: item.attrs,
                properties: Map<String, dynamic>.unmodifiable(nextProps),
              ));
            } else {
              nextItems.add(item);
            }
          }
          if (changed) {
            fields[BlockFields.inlineContent] = InlineContent(nextItems);
            doc.markDirty(blockId);
            upgradedBlocks.add(BlockId(blockId));
          }
        }
      }

      // Wrap each newly bookmarked main-tree target block with bookmark markers.
      for (final entry in bookmarkOfTarget.entries) {
        final targetId = entry.key;
        final bmId = entry.value;
        final targetMap = doc.blocks[targetId];
        final rawIc = targetMap?[BlockFields.inlineContent];
        if (targetMap != null && rawIc is InlineContent) {
          final props = Map<String, dynamic>.unmodifiable({'bookmarkId': bmId});
          targetMap[BlockFields.inlineContent] = InlineContent([
            EmbedItem(
              embedType: bookmarkStartEmbedType,
              attrs: const {},
              properties: props,
            ),
            ...rawIc.items,
            EmbedItem(
              embedType: bookmarkEndEmbedType,
              attrs: const {},
              properties: props,
            ),
          ]);
          doc.markDirty(targetId);
          upgradedBlocks.add(BlockId(targetId));
        }
      }

      // 4. Stamp schemaVersion = 3 in doc.meta.
      if (doc.meta[schemaVersionKey] != currentSchemaVersion) {
        doc.meta[schemaVersionKey] = currentSchemaVersion;
      }
    },
    origin: upgradeOrigin,
  );

  return UpgradeReport(
    fromVersion: fromVersion,
    toVersion: currentSchemaVersion,
    state: result.state,
    upgradedBlocks: List<BlockId>.unmodifiable(upgradedBlocks),
    orphanedBreakSuggestions:
        List<SuggestionId>.unmodifiable(orphanedBreakSuggestions),
    unregisteredTypes: List<String>.unmodifiable(unregisteredTypes),
    crossReferences: CrossReferenceUpgradeReport(
      rewritten: List<BlockId>.unmodifiable(rewrittenXrefs),
      broken: List<BlockId>.unmodifiable(brokenXrefs),
    ),
  );
}
