/// Shared expanded-selection guards (port of `editor/actions/helpers/`
/// `is-cross-context-selection.ts` + `expanded-span-collapse-point.ts`).
library;

import '../state/block_compare.dart';
import '../state/block_position.dart';
import '../state/ops/delete_range.dart';
import '../state/state.dart';

/// True iff [span]'s anchor and focus resolve to different selection-context
/// roots (main body ↔ header/footer/footnote body).
bool isCrossContextSelection(State state, Span span) =>
    selectionContextOf(state, span.anchor.blockId) !=
    selectionContextOf(state, span.focus.blockId);

/// The seam a direct `deleteRange` of [span] leaves, or null when the span is
/// not deletable: an endpoint does not resolve, or the span is cross-parent
/// (`deleteRange` throws on it).
Position? expandedSpanCollapsePoint(State state, Span span) {
  final anchor = resolveBlock(state, span.anchor.blockId)?.block;
  final focus = resolveBlock(state, span.focus.blockId)?.block;
  if (anchor == null || focus == null) return null;
  if (span.anchor.blockId != span.focus.blockId &&
      anchor.parentId != focus.parentId) {
    return null;
  }
  return deleteRangeSeam(state, span);
}
