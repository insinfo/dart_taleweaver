/// Resolve a page-relative pixel to a document [Position] (click hit-test).
///
/// Port of `resolvePositionFromPixel` from
/// `packages/print/src/cursor/hit-test.ts`, built on the flat line index
/// ([getLineIndex]) and the per-line bidi view, so it is the exact inverse of
/// [resolvePixelPosition].
///
/// Unlike the legacy [hitTestPage] (document-strip coordinates, `null` when
/// the point misses every line), this resolver works in PAGE-RELATIVE
/// coordinates and always clamps to the nearest line of the clicked region:
/// above the first line → first line, past all content → last line, past a
/// line's end → its trailing offset.
///
/// Transforms (TS approach (b)): each candidate line maps the click through
/// its baked [AbsoluteLineBox.inverseTransform] before the pre-transform
/// bounds test; a singular (zero-area) line is skipped.
///
/// Not ported: the tracked ¶-glyph pre-pass (Dart's boundary-mark index does
/// not carry the mark's placement offset).
library;

import '../../cursor/cursor_ops.dart' show caretAfterMarkers;
import '../../cursor/selection.dart';
import '../../layout/text_shaper.dart';
import '../../state/block_compare.dart' show selectionContextOf;
import '../../state/block_position.dart';
import '../../state/state.dart';
import '../../styles/writing_mode.dart';
import '../layout/column_at_point.dart';
import '../layout/layout_box.dart';
import '../layout/page_box.dart';
import '../layout/table_cell_at_point.dart';
import 'atomic_box_index.dart';
import 'cursor_position.dart';
import 'line_bidi.dart';
import 'line_flatten.dart';

/// A resolved click: the [position] plus the caret-affinity seed.
class PixelHit {
  final Position position;
  final CaretAffinity caretAffinity;

  const PixelHit(this.position, this.caretAffinity);

  @override
  String toString() => 'PixelHit($position, $caretAffinity)';
}

/// Resolve the page-relative point `(x, y)` on page [pageIndex] to a
/// [Position] (TS `resolvePositionFromPixel`).
///
/// [layout] is a [PageBox], a non-paginated [LayoutBox], a `List<PageBox>`,
/// a [VirtualLayoutTree] or a [CursorPageSource]. When [objectSelection] is
/// set, a click inside an atomic object block (image / horizontal line)
/// selects it as `{blockId, 0}` first (TS: when a `resolver` is passed).
///
/// Returns `null` when the layout has no lines on the page or the picked
/// line's block is unknown to [state].
PixelHit? resolvePositionFromPixel(
  State state,
  Object layout,
  double x,
  double y, {
  int pageIndex = 0,
  TextShaper? shaper,
  bool objectSelection = false,
}) {
  final hit = _hitTest(state, layout, x, y, pageIndex, shaper, objectSelection);
  if (hit == null) return null;
  final position = caretAfterMarkers(state, hit.position);
  return position.offset == hit.position.offset
      ? hit
      : PixelHit(position, 'after');
}

/// The layout root to point-test for [pageIndex], or `null`.
LayoutBox? _rootFor(Object layout, int pageIndex) {
  final source = cursorPageSourceOf(layout);
  if (source != null) {
    if (pageIndex < 0 || pageIndex >= source.pageCount) return null;
    return source.getPage(pageIndex);
  }
  if (layout is List<PageBox>) {
    for (final page in layout) {
      if (page.pageIndex == pageIndex) return page;
    }
    return null;
  }
  if (layout is LayoutBox) return layout;
  throw ArgumentError.value(layout, 'layout', 'unsupported layout');
}

PixelHit? _hitTest(
  State state,
  Object layout,
  double x,
  double y,
  int pageIndex,
  TextShaper? shaper,
  bool objectSelection,
) {
  final root = _rootFor(layout, pageIndex);
  if (root == null) return null;
  final page = root is PageBox ? root : null;

  if (objectSelection && page != null) {
    final atomic =
        hitTestAtomicIndex(buildAtomicBoxIndex(page, state: state), x, y);
    if (atomic != null) {
      return PixelHit(Position(blockId: atomic.blockId, offset: 0), 'after');
    }
  }

  final allLines = getLineIndex(root).all;
  if (allLines.isEmpty) return null;
  final hasPagination = allLines.any((l) => l.pageIndex > 0);
  final visible = hasPagination
      ? [
          for (final l in allLines)
            if (l.pageIndex == pageIndex) l,
        ]
      : allLines;
  if (visible.isEmpty) return null;

  var region = _pickRegionByBand(state, page, visible, x, y);

  final locatedCol = locateColumnAtPoint(root, x, y, pageIndex: pageIndex);
  if (locatedCol != null) {
    final c = locatedCol.column;
    final inColumn = [
      for (final l in region)
        if (l.absoluteX >= locatedCol.absX &&
            l.absoluteX < locatedCol.absX + c.width &&
            l.absoluteY >= locatedCol.absY &&
            l.absoluteY < locatedCol.absY + c.height)
          l,
    ];
    if (inColumn.isNotEmpty) region = inColumn;
  }

  final located = locateTableCellAtPoint(root, x, y, pageIndex: pageIndex);
  if (located != null) {
    final cell = located.cell;
    final inCell = [
      for (final l in region)
        if (l.absoluteX >= located.absX &&
            l.absoluteX < located.absX + cell.width &&
            l.absoluteY >= located.absY &&
            l.absoluteY < located.absY + cell.height)
          l,
    ];
    if (inCell.isNotEmpty) region = inCell;
  }

  var targetIdx = region.length - 1;
  for (var i = 0; i < region.length; i++) {
    final l = region[i];
    // Map the click into THIS line's PRE-transform space (TS
    // `mapClickForLine`): identity fast path → verbatim; transformed →
    // through the baked inverse; singular → the line can never own it.
    final mapped = l.mapClick(x, y);
    if (mapped == null) continue;
    final lAm = axisMapFor(l.line.writingMode, l.line.direction);
    final clickBlock = lAm.block == 'x' ? mapped.x : mapped.y;
    final start = lineCoordOf(l, lAm.block);
    final extent = lineSizeAlong(l, lAm.block);
    final reversed = l.line.writingMode == WritingMode.verticalRl;
    final flowSign = reversed ? -1 : 1;
    final facing = reversed ? start : start + extent;
    if (flowSign * clickBlock < flowSign * facing || i == region.length - 1) {
      if (i + 1 < region.length) {
        final next = region[i + 1];
        final nextAm = axisMapFor(next.line.writingMode, next.line.direction);
        final nextReversed = next.line.writingMode == WritingMode.verticalRl;
        final nextFacing = nextReversed
            ? lineCoordOf(next, nextAm.block) +
                lineSizeAlong(next, nextAm.block)
            : lineCoordOf(next, nextAm.block);
        targetIdx = (clickBlock - nextFacing).abs() < 0.5 ? i + 1 : i;
      } else {
        targetIdx = i;
      }
      break;
    }
  }
  final targetLine = region[targetIdx];
  final owner = targetLine.ownerBlockId;
  if (resolveBlock(state, owner) == null) return null;

  final view = buildLineBidiView(targetLine);
  if (view.isEmpty) {
    return PixelHit(
        Position(blockId: owner, offset: targetLine.inlineOffsetStart),
        'after');
  }
  final am = view.axisMap;
  // The leaf pick runs in the target line's PRE-transform space; a singular
  // last-line fallback uses the raw click defensively (TS).
  final targetClick = targetLine.mapClick(x, y) ?? (x: x, y: y);
  final clickInline = am.inline == 'x' ? targetClick.x : targetClick.y;
  final leaves = view.visualLeaves;
  var leafIdx = leaves.length - 1;
  for (var i = 0; i < leaves.length; i++) {
    final leaf = leaves[i].leaf;
    final leafStart = coordOf(leaf, am.inline);
    if (clickInline < leafStart) {
      leafIdx = i > 0 ? i - 1 : i;
      break;
    }
    if (clickInline < leafStart + sizeAlong(leaf, am.inline)) {
      leafIdx = i;
      break;
    }
  }
  final target = leaves[leafIdx];
  final offset = offsetInLeaf(
      target, clickInline - coordOf(target.leaf, am.inline), am,
      shaper: shaper);
  final CaretAffinity affinity =
      offset == target.logEnd && offset != target.logStart ? 'before' : 'after';
  return PixelHit(Position(blockId: owner, offset: offset), affinity);
}

/// Region-aware band selection (TS `pickRegionByBand`): a click in the top
/// margin enters the header, at/below the content bottom the footer, inside
/// the footnote band the footnote slot, anywhere else the BODY (so a click
/// in the empty body tail clamps to the body instead of a slot line).
List<AbsoluteLineBox> _pickRegionByBand(
  State state,
  PageBox? page,
  List<AbsoluteLineBox> visible,
  double x,
  double y,
) {
  final body = <AbsoluteLineBox>[];
  final slot = <AbsoluteLineBox>[];
  for (final l in visible) {
    if (selectionContextOf(state, l.ownerBlockId) == state.rootId) {
      body.add(l);
    } else {
      slot.add(l);
    }
  }
  if (slot.isEmpty) return visible;
  if (page == null || body.isEmpty) return visible;

  final pageAm = axisMapFor(page.writingMode, page.direction);
  final pageBlockSize = page.blockSize;
  final reversed = page.writingMode == WritingMode.verticalRl;
  double lineLogical(AbsoluteLineBox l) {
    final phys = lineCoordOf(l, pageAm.block);
    if (!reversed) return phys;
    return pageBlockSize - (phys + lineSizeAlong(l, pageAm.block));
  }

  final clickPhys = pageAm.block == 'x' ? x : y;
  final clickLogical = reversed ? pageBlockSize - clickPhys : clickPhys;
  final contentTop = page.effectiveTopInset;
  final contentBottom = page.blockSize - page.effectiveBottomInset;
  final footnoteTop = page.footnoteSlot?.blockOffset ?? double.infinity;
  final header = <AbsoluteLineBox>[];
  final footnote = <AbsoluteLineBox>[];
  final footer = <AbsoluteLineBox>[];
  for (final l in slot) {
    final b = lineLogical(l);
    if (b >= contentBottom) {
      footer.add(l);
    } else if (b >= footnoteTop) {
      footnote.add(l);
    } else if (b < contentTop) {
      header.add(l);
    }
  }
  if (footer.isNotEmpty && clickLogical >= contentBottom) return footer;
  if (footnote.isNotEmpty &&
      clickLogical >= footnoteTop &&
      clickLogical < contentBottom) {
    return footnote;
  }
  if (header.isNotEmpty && clickLogical < contentTop) return header;
  return body;
}
