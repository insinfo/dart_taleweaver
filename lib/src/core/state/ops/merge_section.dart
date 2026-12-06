/// Delete a section break.
///
/// Port of `ops/merge-section.ts` (`deleteSectionBreak`).
library;

import '../attrs.dart';
import '../block.dart';
import '../block_id.dart';
import '../block_schema.dart';
import '../inline_content.dart';
import '../state.dart';
import 'merge_blocks.dart';
import 'remove_block.dart';

/// Delete the section break that ENDS section [sectionId] (Word), in ONE
/// step: the break is the ¶ of the section's last paragraph P, so deleting it
/// merges P with the next paragraph by the paragraph rule
/// ([mergeAdjacentBlocks]: the next paragraph R survives; a non-empty P's
/// formatting is applied to R; an empty default P is removed) and the
/// sections merge — the content joins the FOLLOWING section, which keeps its
/// id and attrs (no section-attr copy); [sectionId] leaves the tree.
///
/// Next to an object the ¶ goes through the invariant-I rule: when the next
/// section starts with an object, an EMPTY P that does not follow an object is
/// removed, otherwise the break is kept. (Dart-only, a section ending in an
/// object — never produced by [applySectionBreak] — only merges the
/// sections.)
///
/// Identity no-op (input [state], empty `dirtyIds`) for the last section (it
/// has no break), for an empty section, and when invariant I keeps the break.
/// Throws when [sectionId] does not exist or is not a doc-root section.
OperationResult deleteSectionBreak(
  State state,
  BlockId sectionId, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  final none = OperationResult(state: state, dirtyIds: const {});
  final section = getBlock(state, sectionId);
  if (section == null) {
    throw StateError('deleteSectionBreak: section "$sectionId" not found');
  }
  if (section.type != 'section' || section.parentId != state.rootId) {
    throw StateError('deleteSectionBreak: block "$sectionId" is not a section');
  }
  final lastId = section.lastChildId;
  final nextId = section.nextSiblingId;
  if (nextId == null || lastId == null) return none;
  final next = getBlock(state, nextId);
  final last = getBlock(state, lastId);
  if (next == null || next.type != 'section' || last == null) return none;
  final firstId = next.firstChildId;
  final first = firstId == null ? null : getBlock(state, firstId);

  // How ¶P goes (decided BEFORE anything is written: a kept break is an
  // identity no-op).
  final join = last.inlineContent != null &&
      first != null &&
      first.inlineContent != null &&
      first.firstChildId == null;
  var removeEmpty = false;
  if (!join && last.inlineContent != null && first != null) {
    // An object starts the next section: only an EMPTY P that does not follow
    // an object goes (invariant I).
    final prevId = last.prevSiblingId;
    final prev = prevId == null ? null : getBlock(state, prevId);
    if (inlineContentLength(last.inlineContent!) != 0 ||
        (prev != null && prev.inlineContent == null)) {
      return none;
    }
    removeEmpty = true;
  }

  final moved = _childrenOf(state, section);
  final merged = applyOperation(state, (doc) {
    // The content joins the FOLLOWING section, before its first child.
    for (final id in moved) {
      doc.getBlockMap(id.value)?[BlockFields.parentId] = nextId.value;
      doc.markDirty(id.value);
    }
    final lastMap = doc.getBlockMap(lastId.value);
    if (lastMap != null) {
      if (firstId == null) {
        lastMap.remove(BlockFields.nextSiblingId);
      } else {
        lastMap[BlockFields.nextSiblingId] = firstId.value;
      }
    }
    final nextMap = doc.getBlockMap(nextId.value)!;
    nextMap[BlockFields.firstChildId] = moved.first.value;
    if (firstId == null) {
      nextMap[BlockFields.lastChildId] = lastId.value;
    } else {
      doc.getBlockMap(firstId.value)?[BlockFields.prevSiblingId] = lastId.value;
      doc.markDirty(firstId.value);
    }
    // The section leaves the root's chain.
    final prevSectionId = section.prevSiblingId;
    if (prevSectionId == null) {
      nextMap.remove(BlockFields.prevSiblingId);
      doc.getBlockMap(state.rootId.value)?[BlockFields.firstChildId] =
          nextId.value;
      doc.markDirty(state.rootId.value);
    } else {
      nextMap[BlockFields.prevSiblingId] = prevSectionId.value;
      doc.getBlockMap(prevSectionId.value)?[BlockFields.nextSiblingId] =
          nextId.value;
      doc.markDirty(prevSectionId.value);
    }
    doc.markDirty(nextId.value);
    doc.deleteBlock(sectionId.value);
    // ¶P goes with its keys: P leaves the tree in the join / removal below.
    if (join) {
      joinWithNextInTx(doc, lastId, ResolvedBlockKind.main,
          customEquals: customEquals);
    }
  });
  if (!removeEmpty) return merged;
  final removed = removeBlock(merged.state, lastId);
  return OperationResult(
    state: removed.state,
    dirtyIds: {...merged.dirtyIds, ...removed.dirtyIds},
  );
}

List<BlockId> _childrenOf(State state, Block parent) {
  final out = <BlockId>[];
  var cur = parent.firstChildId;
  final max = blockCount(state) + 1;
  while (cur != null) {
    if (out.length > max) {
      throw StateError('deleteSectionBreak: cycle detected');
    }
    out.add(cur);
    cur = getBlock(state, cur)?.nextSiblingId;
  }
  return out;
}
