/// Shared body-cascade engine for side-tree bodies (`embedContents` and
/// `templateContents`).
///
/// Port of `cascade/cascade-bodies.ts`.
library;

import '../render/render_node.dart';
import '../state/block_id.dart';
import 'cascade_pass.dart';

/// Cascade every side-tree body in [bodies], returning a map keyed by each
/// body's root [BlockId] with populated `computedStyle`.
///
/// When [dirtyIds] is non-null and a body's [RenderNode] is reference-equal
/// (`identical`) to its counterpart in [prevBodies], its prior cascaded
/// [ElementBox] from [prevCascaded] is reused by reference. Otherwise it runs
/// [cascadePassIncremental] when a prior body and prior cascaded body exist,
/// or a full [cascadePass].
///
/// Throws [StateError] if any body cascades to a non-[ElementBox] node.
Map<BlockId, ElementBox> cascadeBodies(
  String opName,
  Map<BlockId, RenderNode> bodies,
  Map<BlockId, RenderNode>? prevBodies,
  Map<BlockId, ElementBox>? prevCascaded, {
  Set<BlockId>? dirtyIds,
}) {
  final out = <BlockId, ElementBox>{};
  for (final entry in bodies.entries) {
    final id = entry.key;
    final body = entry.value;
    final prevBody = prevBodies?[id];
    final prevCascadedBody = prevCascaded?[id];

    if (dirtyIds != null &&
        prevBody != null &&
        prevCascadedBody != null &&
        identical(body, prevBody)) {
      out[id] = prevCascadedBody;
      continue;
    }

    final cascaded =
        dirtyIds != null && prevBody != null && prevCascadedBody != null
            ? cascadePassIncremental(body, prevBody, prevCascadedBody)
            : cascadePass(body);

    if (cascaded is! ElementBox) {
      throw StateError(
          '$opName: body "${id.value}" cascaded to a non-element node');
    }
    out[id] = cascaded;
  }
  return out;
}
