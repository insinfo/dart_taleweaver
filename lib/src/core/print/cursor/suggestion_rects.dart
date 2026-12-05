/// Suggestion highlight rectangle resolution for the print backend.
///
/// Port of `packages/print/src/cursor/suggestion-rects.ts`.
library;

import '../../state/state.dart';
import '../../state/suggestions.dart';
import '../layout/page_box.dart';
import 'hit_test.dart';

/// Compute the pixel highlight rectangles for [suggestionId]'s pending
/// tracked-change range across [pages].
///
/// Returns an empty list when the suggestion has no live tagged content.
List<SelectionRect> getSuggestionRangeRects(
  State state,
  List<PageBox> pages,
  SuggestionId suggestionId,
) {
  final range = resolveSuggestionRange(state, suggestionId);
  if (range == null) return const [];
  return selectionRectsAcrossPages(
    pages,
    range.start,
    range.end,
    state: state,
  );
}
