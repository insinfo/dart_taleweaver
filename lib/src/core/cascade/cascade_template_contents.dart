/// Cascade every header/footer template body in `templateContents`.
///
/// Port of `cascade/cascade-template-contents.ts`.
library;

import '../render/render_node.dart';
import '../state/block_id.dart';
import 'cascade_bodies.dart';

/// Cascade every header/footer template body in [templateContents] with full
/// and incremental reuse semantics (see [cascadeBodies]).
Map<BlockId, ElementBox> cascadeTemplateContents(
  Map<BlockId, RenderNode> templateContents,
  Map<BlockId, RenderNode>? prevTemplateContents,
  Map<BlockId, ElementBox>? prevCascaded, {
  Set<BlockId>? dirtyIds,
}) {
  return cascadeBodies(
    'cascadeTemplateContents',
    templateContents,
    prevTemplateContents,
    prevCascaded,
    dirtyIds: dirtyIds,
  );
}
