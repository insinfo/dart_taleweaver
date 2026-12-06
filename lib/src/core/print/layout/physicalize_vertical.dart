/// The vertical writing-mode post-layout physicalize pass.
///
/// Port of `packages/print/src/layout/physicalize-vertical.ts`, adapted to
/// the Dart layout's coordinate contract.
///
/// TS box factories run `logicalToPhysical` at creation time, so a
/// `vertical-lr` box is born physical and only the `vertical-rl` block-axis
/// mirror (`x = containerBlockSize − blockOffset − blockSize`) is deferred to
/// this pass (the container block-size is the OUTPUT of laying out its
/// children). The Dart IFC/BFC/table/pagination passes instead lay EVERY
/// writing mode out in the horizontal-tb projection of its logical geometry:
/// `x`/`width` run along the INLINE axis (already RTL-mirrored by the
/// factories), `y`/`height` along the BLOCK axis, and pagination slices the
/// flow along `y`. This pass therefore bakes the whole logical→physical map
/// for both vertical modes once the page tree is frozen:
///
/// * inline axis → physical Y: `y' = x`, `height' = width`;
/// * block axis → physical X: `x' = y` for `vertical-lr`,
///   `x' = containerBlockSize − y − height` for `vertical-rl`;
///   `width' = height`.
///
/// The rebuild is PARENT-RELATIVE (each box is mapped in its container's
/// frame and its children against its own block-size), so the consumers'
/// `absoluteX += parent.x` accumulation composes the correct absolute
/// coordinate at any depth — exactly the TS recursion.
///
/// `horizontal-tb` content is returned UNCHANGED (same reference): the pass
/// is zero-cost and byte-identical for every existing document.
///
/// The pass is meant to run once over the converged pages, after
/// pagination, template/footnote slot placement and page-field substitution
/// (all of which still operate on the horizontal projection). Re-applying it
/// to its own output is a no-op: physicalized pages are remembered.
library;

import '../../styles/writing_mode.dart';
import 'layout_box.dart';
import 'page_box.dart';

/// Whether [mode] is one of the vertical writing modes.
bool isVerticalWritingMode(WritingMode mode) =>
    mode == WritingMode.verticalRl || mode == WritingMode.verticalLr;

/// Pages already produced by [physicalizeVerticalPage] (idempotence guard).
final Expando<bool> _physicalPages = Expando<bool>('physicalVerticalPage');

/// Physicalize [box] — positioned (horizontal projection) in a container of
/// block-size [containerBlockSize] — for its vertical writing mode (TS
/// `physicalizeVertical`).
///
/// A non-vertical box is returned unchanged and its subtree is not walked
/// (TS early return: orthogonal flows are not supported). A [PageBox] is
/// delegated to [physicalizeVerticalPage].
LayoutBox physicalizeVertical(LayoutBox box, double containerBlockSize) {
  if (box is PageBox) return physicalizeVerticalPage(box);
  if (!isVerticalWritingMode(box.writingMode)) return box;
  return _physicalizeBox(box, containerBlockSize);
}

LayoutBox _physicalizeBox(LayoutBox box, double containerBlockSize) {
  final mirrored = box.writingMode == WritingMode.verticalRl;
  // Horizontal projection: x/width = inline axis, y/height = block axis.
  final blockSize = box.height;
  final x = mirrored ? containerBlockSize - box.y - box.height : box.y;
  final y = box.x;
  final children = _childrenOf(box);
  // Abs-pos descendants live in THIS box's own frame — the same frame as its
  // in-flow children — so they map against the same block-size (TS
  // `physicalizeVrl` recursing `absoluteChildren`).
  final abs = box.absoluteChildren;
  return rebuildLayoutBoxPhysical(box,
      x: x,
      y: y,
      width: box.height,
      height: box.width,
      children: children == null
          ? null
          : [for (final c in children) physicalizeVertical(c, blockSize)],
      absoluteChildren: abs == null
          ? null
          : [for (final c in abs) physicalizeVertical(c, blockSize)]);
}

/// The children (or multicolumn columns) of a container box; `null` for a
/// leaf.
List<LayoutBox>? _childrenOf(LayoutBox box) => switch (box) {
      BlockBox(:final children) => children,
      LineBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      MultiColumnBox(:final columns) => columns,
      _ => null,
    };

/// A named slot root is a BFC laid out in the PAGE's layout context (TS
/// `materializePage` lays the slot with the page context, whose writing
/// mode the slot root box takes), so it adopts the page's writing mode even
/// when the template producer left it on the horizontal-tb fallback.
BlockBox? _physicalizeSlot(
    BlockBox? slot, WritingMode pageMode, double pageBlockSize) {
  if (slot == null) return null;
  final root = slot.writingMode == pageMode
      ? slot
      : BlockBox(
          key: slot.key,
          inlineOffset: slot.inlineOffset,
          blockOffset: slot.blockOffset,
          inlineSize: slot.inlineSize,
          blockSize: slot.blockSize,
          x: slot.x,
          y: slot.y,
          width: slot.width,
          height: slot.height,
          writingMode: pageMode,
          direction: slot.direction,
          computedStyle: slot.computedStyle,
          usedStyle: slot.usedStyle,
          children: slot.children,
          ownerBlockId: slot.ownerBlockId);
  final phys = physicalizeVertical(root, pageBlockSize);
  if (phys is! BlockBox) {
    throw StateError('physicalizeVertical: a PageBox slot changed type to '
        '${phys.type} (expected block)');
  }
  return phys;
}

/// Physicalize a [PageBox] (TS `physicalizeVrl`'s page arm).
///
/// The page FRAME is not writing-mode mirrored: [createPageBox] already maps
/// it through `logicalToPhysical`, so vertical pages stack along physical X
/// (`x = blockOffset`). Only the page CONTENT — body children and the
/// header/footer/footnote slots, all page-relative — is mapped, against the
/// page's FULL block-size (the body sits at its page-relative block offset,
/// so the coordinate parent is the whole sheet, as in TS `paginate.ts`).
///
/// Returns [page] itself for a horizontal-tb page or one this pass already
/// produced.
PageBox physicalizeVerticalPage(PageBox page) {
  if (!isVerticalWritingMode(page.writingMode)) return page;
  if (_physicalPages[page] == true) return page;
  final blockSize = page.blockSize;
  final frame = logicalToPhysical(
      LogicalRect(
          inlineOffset: page.inlineOffset,
          blockOffset: page.blockOffset,
          inlineSize: page.inlineSize,
          blockSize: page.blockSize),
      page.writingMode,
      Direction.ltr,
      page.inlineSize);
  final out = PageBox(
      key: page.key,
      inlineOffset: page.inlineOffset,
      blockOffset: page.blockOffset,
      inlineSize: page.inlineSize,
      blockSize: page.blockSize,
      x: frame.x,
      y: frame.y,
      width: frame.width,
      height: frame.height,
      writingMode: page.writingMode,
      direction: page.direction,
      computedStyle: page.computedStyle,
      usedStyle: page.usedStyle,
      children: List.unmodifiable(
          [for (final c in page.children) physicalizeVertical(c, blockSize)]),
      headerSlot:
          _physicalizeSlot(page.headerSlot, page.writingMode, blockSize),
      footerSlot:
          _physicalizeSlot(page.footerSlot, page.writingMode, blockSize),
      footnoteSlot:
          _physicalizeSlot(page.footnoteSlot, page.writingMode, blockSize),
      pageIndex: page.pageIndex,
      effectiveTopInset: page.effectiveTopInset,
      effectiveBottomInset: page.effectiveBottomInset);
  _physicalPages[out] = true;
  return out;
}

/// [physicalizeVerticalPage] over a paginated layout. Returns [pages] itself
/// when no page changed (every horizontal-tb document).
List<PageBox> physicalizeVerticalPages(List<PageBox> pages) {
  List<PageBox>? out;
  for (var i = 0; i < pages.length; i++) {
    final phys = physicalizeVerticalPage(pages[i]);
    if (out == null && identical(phys, pages[i])) continue;
    out ??= List<PageBox>.of(pages.take(i));
    out.add(phys);
  }
  return out == null ? pages : List.unmodifiable(out);
}
