/// Bounded change chain linking consecutive document transitions.
///
/// Port of `editor/document-change.ts`.
library;

import '../state/block_id.dart';
import '../state/state.dart';

/// One document change: the [Document] it was made from and its raw dirty set,
/// linked to the change before it ([prior]) so a consumer that missed
/// intermediate states (a host that batches dispatches) can still compose the
/// mappings across them. The chain is bounded: [depth] counts it, and
/// [recordChange] trims it once it grows past [maxChangeChain] (older changes
/// are then unknown, so mapping across that many batched changes degrades to
/// "unknown").
class DocumentChange {
  final Document from;
  final Set<BlockId> dirtyIds;
  final DocumentChange? prior;
  final int depth;

  const DocumentChange({
    required this.from,
    required this.dirtyIds,
    required this.prior,
    required this.depth,
  });
}

/// Changes kept reachable through `lastChange.prior` (trimmed to half when
/// exceeded).
const int maxChangeChain = 128;

/// Extend [prior] with a new change, trimming the chain when it grows too long
/// (amortized O(1)).
DocumentChange recordChange(
  DocumentChange? prior,
  Document from,
  Set<BlockId> dirtyIds,
) {
  var base = prior;
  if (base != null && base.depth >= maxChangeChain) {
    // Rebuild the most recent half of the chain (copying MAX/2 nodes once per
    // MAX/2 changes).
    final keep = <DocumentChange>[];
    for (DocumentChange? c = base;
        c != null && keep.length < maxChangeChain ~/ 2;
        c = c.prior) {
      keep.add(c);
    }
    DocumentChange? acc;
    for (var i = keep.length - 1; i >= 0; i--) {
      final c = keep[i];
      acc = DocumentChange(
        from: c.from,
        dirtyIds: c.dirtyIds,
        prior: acc,
        depth: (acc?.depth ?? 0) + 1,
      );
    }
    base = acc;
  }
  return DocumentChange(
    from: from,
    dirtyIds: Set<BlockId>.unmodifiable(dirtyIds),
    prior: base,
    depth: (base?.depth ?? 0) + 1,
  );
}
