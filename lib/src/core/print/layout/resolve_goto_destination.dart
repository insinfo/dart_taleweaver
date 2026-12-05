/// Internal `/GoTo` destination resolution for the PDF exporter.
///
/// Port of `packages/print/src/layout/resolve-goto-destination.ts`.
library;

import '../../state/block_id.dart';
import '../../state/block_position.dart';
import '../../state/bookmarks.dart';
import '../../state/state.dart';
import '../cursor/hit_test.dart';
import 'layout_box.dart';
import 'page_box.dart';

/// An internal-link destination: 0-based [pageIndex] and page-relative
/// physical top-left coordinates in engine px (PDF `/XYZ left top`).
class InternalDestination {
  final int pageIndex;
  final double yTopPx;
  final double xLeftPx;

  const InternalDestination({
    required this.pageIndex,
    required this.yTopPx,
    required this.xLeftPx,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InternalDestination &&
          pageIndex == other.pageIndex &&
          yTopPx == other.yTopPx &&
          xLeftPx == other.xLeftPx;

  @override
  int get hashCode => Object.hash(pageIndex, yTopPx, xLeftPx);

  @override
  String toString() =>
      'InternalDestination(pageIndex: $pageIndex, xLeftPx: $xLeftPx, yTopPx: $yTopPx)';
}

/// Resolve a cross-reference / TOC target block id (or optional [bookmarkId])
/// to its exact PDF destination in [pages], or `null` when the target is
/// missing or lives only in a header/footer/footnote slot.
InternalDestination? resolveGotoDestination(
  State state,
  BlockId targetId,
  List<PageBox> pages, {
  String? bookmarkId,
  Map<String, BookmarkRange>? bookmarks,
}) {
  BlockId resolvedBlockId = targetId;
  var resolvedOffset = 0;

  if (bookmarkId != null) {
    final map = bookmarks ?? collectBookmarks(state);
    final range = map[bookmarkId];
    if (range == null) return null;
    resolvedBlockId = range.start.blockId;
    resolvedOffset = range.start.offset;
  } else {
    // Reject deleted or non-main-tree blocks (slots return null from getBlock).
    if (getBlock(state, resolvedBlockId) == null) return null;
  }

  for (final page in pages) {
    // Only search the page's main body children — never header/footer/footnote slots.
    final hit = _findDestinationInChildren(
      page.children,
      0.0,
      0.0,
      page,
      resolvedBlockId,
      resolvedOffset,
    );
    if (hit != null) return hit;
  }
  return null;
}

InternalDestination? _findDestinationInChildren(
  List<LayoutBox> boxes,
  double parentX,
  double parentY,
  PageBox page,
  BlockId targetId,
  int offset,
) {
  for (final box in boxes) {
    final x = parentX + box.x;
    final y = parentY + box.y;

    if (box is LineBox && box.ownerBlockId == targetId) {
      // Try exact caret x when offset is within this line.
      final caret = caretRectForPosition(
        page,
        Position(blockId: targetId, offset: offset),
      );
      if (caret != null) {
        return InternalDestination(
          pageIndex: page.pageIndex,
          yTopPx: caret.y - page.y,
          xLeftPx: caret.x - page.x,
        );
      }
      return InternalDestination(
        pageIndex: page.pageIndex,
        yTopPx: y,
        xLeftPx: x,
      );
    }

    if (box is BlockBox &&
        (box.ownerBlockId == targetId || box.key == targetId.value)) {
      // Prefer a descendant line's exact caret coordinates if present.
      final nested = _findDestinationInChildren(
        box.children,
        x,
        y,
        page,
        targetId,
        offset,
      );
      if (nested != null) return nested;
      return InternalDestination(
        pageIndex: page.pageIndex,
        yTopPx: y,
        xLeftPx: x,
      );
    }

    if ((box is TableBox || box is ImageBox) && box.key == targetId.value) {
      return InternalDestination(
        pageIndex: page.pageIndex,
        yTopPx: y,
        xLeftPx: x,
      );
    }

    final children = switch (box) {
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };
    if (children.isNotEmpty) {
      final nested = _findDestinationInChildren(
        children,
        x,
        y,
        page,
        targetId,
        offset,
      );
      if (nested != null) return nested;
    }
  }
  return null;
}

/// Partial-apply [resolveGotoDestination] over [state] and [pages], returning
/// a `(targetId) => InternalDestination?` closure suitable for PDF emitters.
///
/// Accepts either a `bookmarkId` (if it matches a paired bookmark in [state])
/// or a raw `BlockId` string.
InternalDestination? Function(String targetId) makeInternalDestinationResolver(
  State state,
  List<PageBox> pages,
) {
  final bookmarks = collectBookmarks(state);
  return (String targetId) {
    if (bookmarks.containsKey(targetId)) {
      return resolveGotoDestination(
        state,
        BlockId(targetId),
        pages,
        bookmarkId: targetId,
        bookmarks: bookmarks,
      );
    }
    return resolveGotoDestination(
      state,
      BlockId(targetId),
      pages,
      bookmarks: bookmarks,
    );
  };
}
