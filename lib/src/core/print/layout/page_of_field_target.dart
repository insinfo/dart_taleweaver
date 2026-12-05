/// Resolve the page a layout field's (possibly nested) target block is on.
///
/// Port of `packages/print/src/layout/page-of-field-target.ts`.
library;

import '../../editor/block_parent_lookup.dart';
import '../../state/block_id.dart';
import 'layout_box.dart';
import 'page_box.dart';

export '../../editor/block_parent_lookup.dart' show BlockParentLookup;

/// Minimal structural slice of the page plan this resolver needs.
abstract interface class PageSpanIndex {
  /// The 0-based first/last page a block occupies, or `null` when the block is
  /// not indexed.
  ({int first, int last})? pageSpanOfBlock(String blockKey);
}

/// [PageSpanIndex] backed by a plain map of block key -> page span.
class MapPageSpanIndex implements PageSpanIndex {
  final Map<String, ({int first, int last})> spans;

  const MapPageSpanIndex(this.spans);

  @override
  ({int first, int last})? pageSpanOfBlock(String blockKey) => spans[blockKey];
}

/// Build a [PageSpanIndex] from paginated [pages], indexing only top-level
/// page children (mirrors TS `recordBlockMaps`, which indexes only root
/// children). Each owning block's span runs from the first to the last page
/// one of its fragments appears on.
///
/// A child's owner is its `ownerBlockId` ([BlockBox] / [LineBox]); a
/// [TableBox], [ImageBox] or owner-less [BlockBox] (e.g. a table of
/// contents) is owned by its key with any pagination `-fragment-N` suffix
/// stripped. A [MultiColumnBox] is transparent: its column tracks' children
/// are the page's top-level flow blocks.
PageSpanIndex pageSpanIndexFromPages(Iterable<PageBox> pages) =>
    pageSpanIndexFromSlices([
      for (final page in pages)
        (pageIndex: page.pageIndex, children: page.children),
    ]);

/// [pageSpanIndexFromPages] over raw page slices (a producer's page plan
/// before it materializes [PageBox]es).
PageSpanIndex pageSpanIndexFromSlices(
    Iterable<({int pageIndex, List<LayoutBox> children})> slices) {
  final spans = <String, ({int first, int last})>{};
  void record(String owner, int index) {
    final prev = spans[owner];
    spans[owner] = prev == null
        ? (first: index, last: index)
        : (
            first: index < prev.first ? index : prev.first,
            last: index > prev.last ? index : prev.last,
          );
  }

  void visit(LayoutBox child, int index) {
    if (child is MultiColumnBox) {
      for (final column in child.columns) {
        for (final c in column.children) {
          visit(c, index);
        }
      }
      return;
    }
    final String? owner = switch (child) {
      BlockBox(:final ownerBlockId?) => ownerBlockId,
      LineBox(:final ownerBlockId?) => ownerBlockId,
      BlockBox() || TableBox() || ImageBox() => _stripFragment(child.key),
      _ => null,
    };
    if (owner != null) record(owner, index);
  }

  for (final slice in slices) {
    for (final child in slice.children) {
      visit(child, slice.pageIndex);
    }
  }
  return MapPageSpanIndex(spans);
}

final RegExp _fragmentSuffix = RegExp(r'(-fragment-\d+)+$');

String _stripFragment(String key) => key.replaceFirst(_fragmentSuffix, '');

/// Adapt a first-page index (e.g. `buildPageIndex`) to a [PageSpanIndex];
/// each block's span is the single page recorded for it.
PageSpanIndex pageSpanIndexFromFirstPages(Map<BlockId, int> firstPages) =>
    MapPageSpanIndex({
      for (final e in firstPages.entries)
        e.key: (first: e.value, last: e.value),
    });

/// Walk a target's ancestor chain (via [parentOf]) to the nearest block the
/// page plan indexes. Returns that ancestor's id, or `null` if none is
/// indexed. The 1024-step guard terminates parent cycles.
BlockId? nearestTopLevelIndexedAncestor(
  BlockParentLookup parentOf,
  PageSpanIndex plan,
  BlockId targetId,
) {
  var id = parentOf(targetId);
  var steps = 0;
  while (id != null) {
    if (++steps > 1024) return null;
    if (plan.pageSpanOfBlock(id) != null) return id;
    id = parentOf(id);
  }
  return null;
}

/// The 0-based page a layout field's target is on, or `-1` (broken-ref):
///  - top-level target -> its own first page (exact);
///  - nested target (not indexed) -> the page where its nearest indexed
///    ancestor BEGINS ("container-start" for a page-spanning ancestor);
///  - no [parentOf] capability, or no indexed ancestor -> `-1`.
int pageOfFieldTarget(
  PageSpanIndex plan,
  BlockId targetId, [
  BlockParentLookup? parentOf,
]) {
  final span = plan.pageSpanOfBlock(targetId);
  if (span != null) return span.first;
  if (parentOf == null) return -1;
  final ancestor = nearestTopLevelIndexedAncestor(parentOf, plan, targetId);
  if (ancestor == null) return -1;
  return plan.pageSpanOfBlock(ancestor)?.first ?? -1;
}
