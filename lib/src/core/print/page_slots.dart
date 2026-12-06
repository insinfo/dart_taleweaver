/// On-screen page placement for a paginated print layout: the headless half
/// of TS `editor-controller.ts`'s `syncPageDom` / `syncPageCanvases`, the
/// pointer → page mapping of its mouse handler, `scrollVisualIntoView` and
/// the visible-page range its IntersectionObserver tracks.
///
/// TS stacks one page SLOT per page TOP-TO-BOTTOM in the scroll container
/// (`height` + `marginBottom: gap`, summed), in page order, whatever the
/// document's writing mode: the page FRAME's own `x`/`y` (vertical pages sit
/// side by side along physical X in the layout tree) never reaches the
/// screen — every page is painted page-locally into its own slot. This file
/// keeps that model. The one adaptation: a slot is sized to the page's
/// PHYSICAL frame ([PageBox.width] × [PageBox.height], what TS's positioned
/// path uses), so a vertical page — `pageBlockSize` wide, `pageInlineSize`
/// tall — is not clipped; for `horizontal-tb` this is exactly TS's
/// `pageInlineSize × blockSize` slot and `top == blockOffset`.
library;

import 'layout/page_box.dart';

/// One page's slot in the scroll container (TS `PageSlotGeom`).
class PageSlotGeometry {
  /// Slot (page) physical width.
  final double width;

  /// Slot (page) physical height.
  final double height;

  /// Gap below this slot (TS per-entry `pageGap`; not added after the last).
  final double gap;

  /// Container-local top edge: the running sum of the previous slots'
  /// `height + gap`.
  final double top;

  const PageSlotGeometry(
      {required this.width,
      required this.height,
      required this.gap,
      required this.top});

  double get bottom => top + height;

  @override
  bool operator ==(Object other) =>
      other is PageSlotGeometry &&
      other.width == width &&
      other.height == height &&
      other.gap == gap &&
      other.top == top;

  @override
  int get hashCode => Object.hash(width, height, gap, top);

  @override
  String toString() =>
      'PageSlotGeometry(width: $width, height: $height, gap: $gap, top: $top)';
}

/// Stack page slots top-to-bottom from per-page physical sizes and gaps.
List<PageSlotGeometry> stackPageSlots(
    Iterable<({double width, double height, double gap})> sizes) {
  final out = <PageSlotGeometry>[];
  var top = 0.0;
  for (final s in sizes) {
    out.add(PageSlotGeometry(
        width: s.width, height: s.height, gap: s.gap, top: top));
    top += s.height + s.gap;
  }
  return List.unmodifiable(out);
}

/// Slots of a positioned page list (TS positioned path: `c.width`,
/// `c.height`, doc-wide [pageGap]).
List<PageSlotGeometry> pageSlotsOfPages(List<PageBox> pages,
        {required double pageGap}) =>
    stackPageSlots([
      for (final p in pages) (width: p.width, height: p.height, gap: pageGap),
    ]);

/// Total container height of [slots] (no trailing gap; `0` when empty).
double pageSlotsExtent(List<PageSlotGeometry> slots) =>
    slots.isEmpty ? 0 : slots.last.bottom;

/// Container-local [y] → page index (TS `pageIndexAtBlockOffset` over the
/// slot tops): the last slot whose top is at/above [y], clamped to
/// `[0, slots.length − 1]`; `-1` when there are no slots.
int pageIndexAtSlotY(List<PageSlotGeometry> slots, double y) {
  final last = slots.length - 1;
  if (last < 0) return -1;
  if (y <= slots.first.top) return 0;
  var lo = 0;
  var hi = last;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (slots[mid].top <= y) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

/// A container-local point resolved to a page (TS mouse handler result).
class PagePoint {
  final int pageIndex;

  /// Page-local (page-relative) coordinates, the frame of
  /// `resolvePositionFromPixel` / `resolvePixelPosition`.
  final double x;
  final double y;

  const PagePoint(this.pageIndex, this.x, this.y);

  @override
  bool operator ==(Object other) =>
      other is PagePoint &&
      other.pageIndex == pageIndex &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash(pageIndex, x, y);

  @override
  String toString() => 'PagePoint(page: $pageIndex, x: $x, y: $y)';
}

/// A physical rectangle in container-local coordinates on page
/// [pageIndex] (a caret is a zero-width or zero-height rect).
class PageVisualRect {
  final int pageIndex;
  final double x;
  final double y;
  final double width;
  final double height;

  const PageVisualRect(this.pageIndex, this.x, this.y, this.width, this.height);

  @override
  String toString() =>
      'PageVisualRect(page: $pageIndex, x: $x, y: $y, w: $width, h: $height)';
}

/// Map a container-local point to its page and page-local coordinates (TS
/// "click outside any slot — find the page by visual Y"): the page is the
/// last slot whose top is at/above [y]; the page-local y subtracts that
/// slot's top and clamps to the slot's own height. `x` is container-local
/// (slots are left-aligned). `null` when there are no slots.
PagePoint? pagePointAt(List<PageSlotGeometry> slots, double x, double y) {
  final idx = pageIndexAtSlotY(slots, y);
  if (idx < 0) return null;
  final slot = slots[idx];
  final local = y - slot.top;
  return PagePoint(
      idx, x, local < 0 ? 0 : (local > slot.height ? slot.height : local));
}

/// The inclusive range of pages whose slot intersects the container band
/// `[viewTop, viewBottom)` — the pages a virtualizing host keeps a canvas
/// for (TS: the IntersectionObserver's `activeCanvases`). `null` when no
/// slot is visible.
({int first, int last})? visiblePageRange(
    List<PageSlotGeometry> slots, double viewTop, double viewBottom) {
  if (slots.isEmpty || viewBottom <= viewTop) return null;
  var first = pageIndexAtSlotY(slots, viewTop);
  // The band may start in the gap below `first`.
  if (slots[first].bottom <= viewTop) first++;
  if (first >= slots.length || slots[first].top >= viewBottom) return null;
  var last = pageIndexAtSlotY(slots, viewBottom);
  if (slots[last].top >= viewBottom) last--;
  return (first: first, last: last);
}

/// TS `scrollVisualIntoView` (scroll-parent branch): the new `scrollTop`
/// that brings the container-local band `[targetTop, targetTop +
/// targetHeight]` into a viewport of [viewportHeight] currently scrolled to
/// [scrollTop] with [padding] (TS `scrollPadding = 64`), or `null` when it is
/// already visible. [containerOffset] is the container's top inside the
/// scroll parent's content.
double? scrollTopToReveal({
  required double targetTop,
  required double targetHeight,
  required double scrollTop,
  required double viewportHeight,
  double containerOffset = 0,
  double padding = 64,
}) {
  final target = containerOffset + targetTop;
  if (target + targetHeight + padding > scrollTop + viewportHeight) {
    return target + targetHeight + padding - viewportHeight;
  }
  if (target < scrollTop + padding) {
    final next = target - padding;
    return next < 0 ? 0 : next;
  }
  return null;
}
