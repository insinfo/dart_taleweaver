/// Neighbouring block across a paragraph boundary (including doc-root sections).
///
/// Port of `paragraph-neighbour.ts`.
library;

import 'block.dart';
import 'block_id.dart';
import 'state.dart';

/// The block on the other side of a ¶ boundary of `current`: its sibling, or —
/// across a doc-root section boundary — the neighbouring section's last/first
/// block. [sectionBreak] names the section whose section-end item is the ¶
/// between them, else null.
class ParagraphNeighbour {
  final Block block;
  final BlockId? sectionBreak;

  const ParagraphNeighbour({required this.block, this.sectionBreak});
}

Block? _blockOf(State document, BlockId? id) =>
    id == null ? null : resolveBlock(document, id)?.block;

Block? _rootSectionOf(State document, Block b) {
  final s = _blockOf(document, b.parentId);
  return s != null && s.type == 'section' && s.parentId == document.rootId
      ? s
      : null;
}

/// The unit before [current]'s first caret position (Backspace at (current, 0)).
ParagraphNeighbour? blockBefore(State document, Block current) {
  final prev = _blockOf(document, current.prevSiblingId);
  if (prev != null) return ParagraphNeighbour(block: prev);
  final section = _rootSectionOf(document, current);
  final prevSection =
      section == null ? null : _blockOf(document, section.prevSiblingId);
  final last =
      prevSection == null ? null : _blockOf(document, prevSection.lastChildId);
  if (prevSection == null || last == null) return null;
  return ParagraphNeighbour(block: last, sectionBreak: prevSection.id);
}

/// The unit after ¶[current] (Delete at (current, len)).
ParagraphNeighbour? blockAfter(State document, Block current) {
  final next = _blockOf(document, current.nextSiblingId);
  if (next != null) return ParagraphNeighbour(block: next);
  final section = _rootSectionOf(document, current);
  final nextSection =
      section == null ? null : _blockOf(document, section.nextSiblingId);
  final first =
      nextSection == null ? null : _blockOf(document, nextSection.firstChildId);
  if (section == null || first == null) return null;
  return ParagraphNeighbour(block: first, sectionBreak: section.id);
}
