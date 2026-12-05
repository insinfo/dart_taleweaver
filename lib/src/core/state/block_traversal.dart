/// Block traversal — document-order navigation across all three block trees.
///
/// Port of `block-traversal.ts`.
library;

import 'block.dart';
import 'block_id.dart';
import 'state.dart';

Block? _resolve(State state, BlockId id) => resolveBlock(state, id)?.block;

/// Next block in document order (depth-first pre-order).
///
/// 1. If current has children → first child.
/// 2. Else if current has a next sibling → next sibling.
/// 3. Else walk up to the nearest ancestor that has a next sibling.
///
/// Works across all three trees (main, embedContents, templateContents).
Block? nextBlockInDocOrder(State state, Block block) {
  if (block.firstChildId != null) {
    return _resolve(state, block.firstChildId!);
  }
  return nextBlockAfterSubtree(state, block);
}

/// The next block in document order AFTER [block]'s whole subtree (never
/// descends into [block]). Returns null at end of document/tree.
Block? nextBlockAfterSubtree(State state, Block block) {
  final bound = blockCount(state) + 1;
  var steps = 0;
  Block? current = block;
  while (current != null) {
    steps++;
    if (steps > bound) {
      throw StateError(
        'nextBlockInDocOrder: cycle detected in block tree (visited >$bound blocks)',
      );
    }
    if (current.nextSiblingId != null) {
      return _resolve(state, current.nextSiblingId!);
    }
    if (current.parentId != null) {
      current = _resolve(state, current.parentId!);
    } else {
      current = null;
    }
  }
  return null;
}

/// Previous block in document order (reverse depth-first pre-order).
///
/// 1. If current has a prev sibling → last descendant of that sibling.
/// 2. Else → parent.
///
/// Works across all three trees.
Block? prevBlockInDocOrder(State state, Block block) {
  if (block.prevSiblingId != null) {
    var prev = _resolve(state, block.prevSiblingId!);
    if (prev == null) return null;
    final bound = blockCount(state) + 1;
    var steps = 0;
    while (prev!.lastChildId != null) {
      steps++;
      if (steps > bound) {
        throw StateError(
          'prevBlockInDocOrder: cycle detected in block tree (visited >$bound blocks)',
        );
      }
      final next = _resolve(state, prev.lastChildId!);
      if (next == null) break;
      prev = next;
    }
    return prev;
  }

  if (block.parentId != null) {
    return _resolve(state, block.parentId!);
  }

  return null;
}

/// Walk from [block] up to the root, collecting ancestor blocks.
///
/// Returns the chain from [block] (index 0) to the root (last index).
List<Block> ancestorChain(State state, Block block) {
  final chain = <Block>[block];
  final bound = blockCount(state) + 1;
  var steps = 0;
  var current = block;
  while (current.parentId != null) {
    steps++;
    if (steps > bound) {
      throw StateError(
        'ancestorChain: cycle detected in block tree (visited >$bound blocks)',
      );
    }
    final parent = _resolve(state, current.parentId!);
    if (parent == null) break;
    chain.add(parent);
    current = parent;
  }
  return chain;
}

/// The first leaf block in the subtree rooted at [block].
Block firstLeafBlock(State state, Block block) {
  final bound = blockCount(state) + 1;
  var steps = 0;
  var current = block;
  while (current.firstChildId != null) {
    steps++;
    if (steps > bound) {
      throw StateError(
        'firstLeafBlock: cycle detected in block tree (visited >$bound blocks)',
      );
    }
    final child = _resolve(state, current.firstChildId!);
    if (child == null) break;
    current = child;
  }
  return current;
}

/// The last leaf block in the subtree rooted at [block].
Block lastLeafBlock(State state, Block block) {
  final bound = blockCount(state) + 1;
  var steps = 0;
  var current = block;
  while (current.lastChildId != null) {
    steps++;
    if (steps > bound) {
      throw StateError(
        'lastLeafBlock: cycle detected in block tree (visited >$bound blocks)',
      );
    }
    final child = _resolve(state, current.lastChildId!);
    if (child == null) break;
    current = child;
  }
  return current;
}

/// Next leaf block after [block] in document order.
Block? nextLeafBlock(State state, Block block) {
  var next = nextBlockInDocOrder(state, block);
  while (next != null && !next.isLeaf) {
    next = nextBlockInDocOrder(state, next);
  }
  return next;
}

/// Previous leaf block before [block] in document order.
Block? prevLeafBlock(State state, Block block) {
  var prev = prevBlockInDocOrder(state, block);
  while (prev != null && !prev.isLeaf) {
    prev = prevBlockInDocOrder(state, prev);
  }
  return prev;
}

/// The document's top-level content block IDs in order.
///
/// Handles both `section`-wrapped roots (flattening each section's children)
/// and direct root children (paragraphs/tables/etc. directly under root).
List<BlockId> topLevelBlockIds(State state) {
  final out = <BlockId>[];
  final root = _resolve(state, state.rootId);
  if (root == null) return out;

  final bound = blockCount(state) + 1;
  var steps = 0;
  var childId = root.firstChildId;
  while (childId != null) {
    steps++;
    if (steps > bound) {
      throw StateError('topLevelBlockIds: cycle in the sibling chain');
    }
    final child = _resolve(state, childId);
    if (child == null) break;
    if (child.type == 'section') {
      var secChildId = child.firstChildId;
      while (secChildId != null) {
        steps++;
        if (steps > bound) {
          throw StateError('topLevelBlockIds: cycle in the sibling chain');
        }
        out.add(secChildId);
        secChildId = _resolve(state, secChildId)?.nextSiblingId;
      }
    } else {
      out.add(child.id);
    }
    childId = child.nextSiblingId;
  }
  return out;
}

/// Iterate over all blocks in the tree rooted at [rootId] in document order.
Iterable<Block> iterateBlocksInDocumentOrder(State state,
    [BlockId? rootId]) sync* {
  rootId ??= state.rootId;
  final root = _resolve(state, rootId);
  if (root == null) return;

  var current = root;
  while (true) {
    yield current;
    final next = nextBlockInDocOrder(state, current);
    if (next == null) break;
    current = next;
  }
}

/// Iterate over all leaf blocks in the tree rooted at [rootId] in document order.
Iterable<Block> iterateLeafBlocksInDocumentOrder(State state,
    [BlockId? rootId]) sync* {
  rootId ??= state.rootId;
  final root = _resolve(state, rootId);
  if (root == null) return;

  var current = root.isLeaf ? root : firstLeafBlock(state, root);
  while (true) {
    yield current;
    final next = nextLeafBlock(state, current);
    if (next == null) break;
    current = next;
  }
}
