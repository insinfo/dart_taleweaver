/// Suggestion highlight rectangle resolution for the print backend.
///
/// Port of `packages/print/src/cursor/suggestion-rects.ts`.
library;

import '../../layout/text_shaper.dart';
import '../../state/block_position.dart';
import '../../state/state.dart';
import '../../state/suggestions.dart';
import '../layout/page_box.dart';
import 'hit_test.dart';
import 'selection_geometry.dart';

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

/// TS-parity query (`getSuggestionRangeRects` in `suggestion-rects.ts`): the
/// suggestion's highlight as page-relative [PageSelectionRect]s over any
/// layout [computeSelectionRects] accepts. One rect per covered line; `[]`
/// when no tagged content survives.
///
/// Not ported: the TS pass that adds the rect of every boundary ¶ glyph whose
/// mark names the suggestion — Dart's [BoundaryMarkEntry] does not carry the
/// mark's suggestion ids.
List<PageSelectionRect> getSuggestionRangePageRects(
  State state,
  Object layout,
  SuggestionId suggestionId, {
  TextShaper? shaper,
}) {
  final range = resolveSuggestionRange(state, suggestionId);
  if (range == null) return const [];
  return computeSelectionRects(
      state, createSpan(range.start, range.end), layout,
      shaper: shaper);
}
