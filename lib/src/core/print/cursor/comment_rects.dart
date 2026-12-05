/// Comment highlight rectangle resolution for the print backend.
///
/// Port of `packages/print/src/cursor/comment-rects.ts`.
library;

import '../../state/comments.dart';
import '../../state/state.dart';
import '../layout/page_box.dart';
import 'hit_test.dart';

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
