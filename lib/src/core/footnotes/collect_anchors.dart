/// Ordered footnote anchor walk (port of `footnotes/collect-anchors.ts`).
library;

import '../state/block.dart';
import '../state/block_id.dart';
import '../state/block_traversal.dart';
import '../state/inline_content.dart';
import '../state/ops/insert_footnote.dart';
import '../state/state.dart';
import 'types.dart';

const String sectionBlockType = 'section';

const List<FootnoteAnchorRef> emptyFootnoteAnchors = <FootnoteAnchorRef>[];

/// Collect every footnote anchor in the main document, in document order
/// (endnote anchors — `noteKind: 'endnote'` — excluded).
List<FootnoteAnchorRef> collectFootnoteAnchors(State state) {
  final refs = <FootnoteAnchorRef>[];
  Block? current = getBlock(state, state.rootId);
  while (current != null) {
    final content = current.inlineContent;
    if (content != null) {
      final sectionId = _nearestSectionId(state, current);
      for (final item in content.items) {
        if (item is! EmbedItem) continue;
        if (item.embedType != footnoteAnchorEmbedType) continue;
        // Endnotes share the anchor embed but never enter the footnote flow
        // (see `endnotes.dart`).
        if (item.properties['noteKind'] == 'endnote') continue;
        final raw = item.properties['contentBlockId'];
        if (raw is! String) continue;
        refs.add(FootnoteAnchorRef(
          contentBlockId: BlockId(raw),
          blockId: current.id,
          sectionId: sectionId,
        ));
      }
    }
    current = nextBlockInDocOrder(state, current);
  }
  return refs;
}

BlockId? _nearestSectionId(State state, Block block) {
  for (final ancestor in ancestorChain(state, block)) {
    if (ancestor.type == sectionBlockType) return ancestor.id;
  }
  return null;
}
