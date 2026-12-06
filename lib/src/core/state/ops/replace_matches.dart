/// Replace all matches.
///
/// Port of `ops/replace-matches.ts`.
library;

import '../attrs.dart';
import '../block_id.dart';
import '../block_position.dart';
import '../bookmarks.dart';
import '../embed_content_cascade.dart';
import '../find_matches.dart';
import '../inline_content.dart';
import '../mark_attrs.dart';
import '../state.dart';
import 'delete_range.dart' show bookmarkDeletionSpan;

class BlockWrite {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final List<InlineItem> items;

  /// Each replacement's start (descending, as applied): the span start widened
  /// over a removed bookmark's start marker (`bookmarkDeletionSpan`) — the seam
  /// the replacement text is written at. The block's first replacement is the
  /// LAST entry.
  final List<int> starts;

  const BlockWrite({
    required this.blockId,
    required this.kind,
    required this.items,
    this.starts = const [],
  });
}

class ReplaceAllPlan {
  final List<BlockWrite> blockWrites;
  final Set<BlockId> embedContentIdsToDelete;

  const ReplaceAllPlan({
    required this.blockWrites,
    required this.embedContentIdsToDelete,
  });
}

/// Replace units `[start, end)` of [items] with [text]: bookmark markers in the
/// range whose bookmark is NOT in [removed] are kept (at the collapse point,
/// after the replacement text); edge markers of [removed] bookmarks go
/// (upstream `deleteUnits` + `writeReplacementText`).
({List<InlineItem> items, List<InlineItem> deleted}) _spliceRun(
  List<InlineItem> items,
  int start,
  int end,
  Set<String> removed,
  String text,
  ReadonlyAttrs attrs, [
  Map<String, AttrEqualsFn>? customEquals,
]) {
  final res = deleteKeepingBookmarksItems(items, start, end, removed);
  final split = splitInlineContentAtOffset(InlineContent(res.remaining), start);
  final mid = text.isEmpty
      ? <InlineItem>[]
      : <InlineItem>[TextItem(text: text, attrs: attrs)];

  return (
    items: mergeAdjacentTextItems([...split.$1, ...mid, ...split.$2],
        customEquals: customEquals),
    deleted: res.deleted,
  );
}

ReplaceAllPlan planReplaceMatches(
  State state,
  List<TextMatch> matches,
  String replacement, [
  Map<String, AttrEqualsFn>? customEquals,
]) {
  final groups = <BlockId, List<TextMatch>>{};
  for (final m in matches) {
    groups.putIfAbsent(m.blockId, () => []).add(m);
  }

  final blockWrites = <BlockWrite>[];
  final embedContentIdsToDelete = <BlockId>{};

  for (final entry in groups.entries) {
    final blockId = entry.key;
    final blockMatches = entry.value;

    final resolved = resolveBlock(state, blockId);
    if (resolved == null) {
      throw StateError('planReplaceMatches: block "$blockId" not found');
    }
    final block = resolved.block;
    final kind = resolved.kind;
    if (block.inlineContent == null) {
      throw StateError(
          'planReplaceMatches: block "$blockId" is not a leaf (no inlineContent)');
    }

    for (var i = 1; i < blockMatches.length; i++) {
      final prev = blockMatches[i - 1];
      final curr = blockMatches[i];
      if (curr.start < prev.end) {
        throw StateError(
          'planReplaceMatches: matches in block "$blockId" must be ascending and '
          'non-overlapping (got [${prev.start},${prev.end}) then [${curr.start},${curr.end}))',
        );
      }
    }

    var items = block.inlineContent!.items;
    final starts = <int>[];
    // Upstream writes through `attrRegistryOf(doc)`: a registry-equal
    // neighbour's stored value wins (canonical storage).
    final equals = customEquals ??
        boundAttrEquals(state.doc, {
          for (final it in items) ...it.attrs.keys,
        });

    for (var i = blockMatches.length - 1; i >= 0; i--) {
      final m = blockMatches[i];

      final content = InlineContent(items);
      // attrs for the replacement = the run containing the match's FIRST char.
      final attrs = attrsAtOffset(content, m.start);
      // The span the deletion acts on: widened over the edge markers of the
      // bookmarks the match covers ALL the content of (those are removed).
      // Matches are applied descending, so [0, widened end) still reads as
      // the original block.
      final deletion = bookmarkDeletionSpan(
        state,
        Span(
          anchor: Position(blockId: blockId, offset: m.start),
          focus: Position(blockId: blockId, offset: m.end),
        ),
      );
      final from = deletion.span.anchor.offset;
      final to = deletion.span.focus.offset;
      final spliced = _spliceRun(
          items, from, to, deletion.removed, replacement, attrs, equals);

      collectEmbedContentSubtreeFromInlineContent(
        state,
        InlineContent(spliced.deleted),
        embedContentIdsToDelete,
      );

      items = spliced.items;
      starts.add(from);
    }

    blockWrites.add(
        BlockWrite(blockId: blockId, kind: kind, items: items, starts: starts));
  }

  return ReplaceAllPlan(
    blockWrites: blockWrites,
    embedContentIdsToDelete: embedContentIdsToDelete,
  );
}

OperationResult replaceAllMatches(
  State state,
  List<TextMatch> matches,
  String replacement, [
  Map<String, AttrEqualsFn>? customEquals,
]) {
  final plan = planReplaceMatches(state, matches, replacement, customEquals);
  if (plan.blockWrites.isEmpty && plan.embedContentIdsToDelete.isEmpty) {
    return OperationResult(state: state, dirtyIds: {});
  }
  return applyReplaceAllPlan(state, plan);
}

OperationResult applyReplaceAllPlan(
  State state,
  ReplaceAllPlan plan,
) {
  return applyOperation(state, (doc) {
    for (final w in plan.blockWrites) {
      final yBlock = w.kind == ResolvedBlockKind.embed
          ? doc.getEmbedContentMap(w.blockId.value)
          : (w.kind == ResolvedBlockKind.template
              ? doc.getTemplateContentMap(w.blockId.value)
              : doc.getBlockMap(w.blockId.value));

      if (yBlock != null) {
        yBlock['inlineContent'] = InlineContent(w.items);
        doc.markDirty(w.blockId.value);
      }
    }

    if (plan.embedContentIdsToDelete.isNotEmpty) {
      for (final id in plan.embedContentIdsToDelete) {
        doc.deleteEmbedContent(id.value);
      }
    }
  });
}
