/// Paragraph-mark selection helper (triple-click selects paragraph including ¶).
///
/// Port of `cursor/paragraph-mark.ts`.
library;

import '../state/block_position.dart';
import '../state/inline_content.dart';
import '../state/paragraph_neighbour.dart';
import '../state/state.dart';

export '../state/paragraph_neighbour.dart'
    show blockBefore, blockAfter, ParagraphNeighbour;

/// Select the paragraph holding [position] INCLUDING its ¶: `(P, 0)–(N, 0)`
/// where `N` is the block after ¶P, or `(P, 0)–(P, len)` at a flow's last
/// paragraph. Returns a collapsed span when [position] is not in a text block.
Span selectParagraph(Document document, Position position) {
  final block = resolveBlock(document, position.blockId)?.block;
  if (block == null || block.inlineContent == null) {
    return Span(anchor: position, focus: position);
  }
  final start = Position(blockId: block.id, offset: 0);
  final after = blockAfter(document, block);
  final end = after == null
      ? Position(
          blockId: block.id,
          offset: inlineContentLength(block.inlineContent!),
        )
      : Position(blockId: after.block.id, offset: 0);
  return Span(anchor: start, focus: end);
}
