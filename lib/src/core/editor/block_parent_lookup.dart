/// Build the layout layer's parent-lookup capability from editor [Document].
///
/// Port of `editor/block-parent-lookup.ts`.
library;

import '../state/block_id.dart';
import '../state/state.dart';

typedef BlockParentLookup = BlockId? Function(BlockId id);

/// Unknown ids return `null` (not a throw) — [resolveBlock] returns `null` for
/// an unknown id.
BlockParentLookup makeBlockParentLookup(Document document) {
  return (BlockId id) => resolveBlock(document, id)?.block.parentId;
}
