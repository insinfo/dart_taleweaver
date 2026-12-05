/// Comment highlight rectangle resolution for the print backend.
///
/// Port of `packages/print/src/cursor/comment-rects.ts`.
library;

import '../../layout/text_shaper.dart';
import '../../state/block_compare.dart' show comparePositions;
import '../../state/block_position.dart';
import '../../state/comments.dart';
import '../../state/state.dart';
import '../layout/page_box.dart';
import 'hit_test.dart';
import 'selection_geometry.dart';

/// Compute the pixel highlight rectangles for [commentId]'s anchored range
/// across [pages].
///
/// Returns an empty list when the comment is absent or orphaned.
List<SelectionRect> getCommentRangeRects(
  State state,
  List<PageBox> pages,
  CommentId commentId,
) {
  final range = buildCommentRangeIndex(state)[commentId];
  if (range == null || range.orphaned) return const [];
  return selectionRectsAcrossPages(
    pages,
    range.start,
    range.end,
    state: state,
  );
}

/// TS-parity query (`getCommentRangeRects` in `comment-rects.ts`): the
/// comment's highlight as page-relative [PageSelectionRect]s over any layout
/// [computeSelectionRects] accepts (a [LayoutBox], a `List<PageBox>`, a
/// [VirtualLayoutTree] or a [CursorPageSource]). One rect per covered line;
/// `[]` when the comment is absent or orphaned.
///
/// The zero-width markers make `createSpan(range.start, range.end)` cover
/// exactly the commented glyphs, so no offset adjustment is applied. An
/// inverted pair (end marker before start marker) is treated as orphaned,
/// as TS `resolveCommentRange` does.
List<PageSelectionRect> getCommentRangePageRects(
  State state,
  Object layout,
  CommentId commentId, {
  TextShaper? shaper,
}) {
  final range = buildCommentRangeIndex(state)[commentId];
  if (range == null || range.orphaned) return const [];
  if (comparePositions(state, range.start, range.end) > 0) return const [];
  return computeSelectionRects(
      state, createSpan(range.start, range.end), layout,
      shaper: shaper);
}
