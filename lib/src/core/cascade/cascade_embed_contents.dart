/// Cascade every footnote body in `embedContents`.
///
/// Port of `cascade/cascade-embed-contents.ts`.
library;

import '../render/render_node.dart';
import '../state/block_id.dart';
import 'cascade_bodies.dart';

/// Cascade every footnote body in [embedContents] with full and incremental
/// reuse semantics (see [cascadeBodies]).
Map<BlockId, ElementBox> cascadeEmbedContents(
  Map<BlockId, RenderNode> embedContents,
  Map<BlockId, RenderNode>? prevEmbedContents,
  Map<BlockId, ElementBox>? prevCascaded, {
  Set<BlockId>? dirtyIds,
}) {
  return cascadeBodies(
    'cascadeEmbedContents',
    embedContents,
    prevEmbedContents,
    prevCascaded,
    dirtyIds: dirtyIds,
  );
}
