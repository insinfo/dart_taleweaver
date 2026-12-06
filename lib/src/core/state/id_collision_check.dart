/// Guard against an allocator returning an id already present in the state.
///
/// Port of `id-collision-check.ts`.
library;

import 'block_id.dart';
import 'tw_doc.dart';

/// Assert that [newId] does NOT already exist in the blocks map, the
/// embed-contents map, or the template-contents map of [doc] (BlockIds are
/// one namespace across the three trees). Throws a contextual error if the
/// allocator returned a colliding id — without it the write would silently
/// overwrite the existing block.
void assertNoIdCollision(TwDoc doc, BlockId newId, String opName) {
  final id = newId.value;
  if (doc.getBlockMap(id) != null ||
      doc.getEmbedContentMap(id) != null ||
      doc.getTemplateContentMap(id) != null) {
    throw StateError(
      '$opName: allocator returned a colliding id "$newId" — already exists '
      'in state',
    );
  }
}
