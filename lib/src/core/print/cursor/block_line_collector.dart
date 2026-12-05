/// Collect a block's line fragments across the pages it spans.
///
/// Port of `packages/print/src/cursor/block-line-collector.ts`.
library;

import '../../state/block_id.dart';
import 'cursor_position.dart';
import 'line_flatten.dart';

/// A block's line fragments across [span] (inclusive), in page order (TS
/// `collectBlockLinesAcrossPages`).
///
/// The lines carry PAGE-LOCAL geometry (each from its own page frame): the
/// list is for the OFFSET domain (cross-fragment ordering / find-by-offset),
/// not a uniform coordinate space. [tree] is a [VirtualLayoutTree], a
/// [CursorPageSource] or a `List<PageBox>`.
List<AbsoluteLineBox> collectBlockLinesAcrossPages(
  Object tree,
  BlockId blockId,
  ({int first, int last}) span,
) {
  final source = cursorPageSourceOf(tree) ??
      (tree is List ? PageListSource(tree.cast()) : null);
  if (source == null) {
    throw ArgumentError.value(tree, 'tree', 'expected a paged layout');
  }
  final out = <AbsoluteLineBox>[];
  for (var p = span.first; p <= span.last; p++) {
    out.addAll(getLineIndex(source.getPage(p)).linesOf(blockId));
  }
  return out;
}
