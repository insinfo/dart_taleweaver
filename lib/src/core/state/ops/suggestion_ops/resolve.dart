/// Suggestion resolve operations.
library;

import '../../attrs.dart';
import '../../block_id.dart';
import '../../block.dart';
import '../../block_traversal.dart';
import '../../break_suggestions.dart'; // fallback if doc order not there // need iterateBlocksInDocumentOrder
import '../../inline_content.dart';
import '../../state.dart';
import '../../suggestions.dart';
import '../../tw_doc.dart';

import 'mark.dart' show mergeAdjacentSameAttrsTextItems;
import '../../block_schema.dart';
import '../../break_tags.dart';
import '../../document_order.dart';
import '../../paragraph_neighbour.dart';
import '../merge_blocks.dart' show deleteParagraphMark;
import 'utils.dart'; // for suggestionIdsOnItem

enum ResolveAction { strip, drop, applyStrip }

abstract class ScanItemResult {
  const ScanItemResult();
}

class ScanKeep extends ScanItemResult {
  const ScanKeep();
}

class ScanRewrite extends ScanItemResult {
  final ReadonlyAttrs attrs;
  const ScanRewrite(this.attrs);
}

class ScanDrop extends ScanItemResult {
  const ScanDrop();
}

class ScanBreakDrop extends ScanItemResult {
  final bool merge;
  const ScanBreakDrop(this.merge);
}

class ResolveDecisionWrite {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final List<ScanItemResult> decisions;

  const ResolveDecisionWrite({
    required this.blockId,
    required this.kind,
    required this.decisions,
  });
}

bool _isBreakEmbed(InlineItem item) {
  if (item is! EmbedItem) return false;
  return item.embedType == blockSplitSuggestionEmbedType ||
      item.embedType == blockJoinSuggestionEmbedType;
}

void applyResolveDecisionsInTx(
  TwDoc doc,
  BlockId blockId,
  ResolvedBlockKind kind,
  List<ScanItemResult> decisions,
  Map<String, AttrEqualsFn>? customEquals,
) {
  final targetMap = kind == ResolvedBlockKind.embed
      ? doc.getEmbedContentMap(blockId.value)
      : (kind == ResolvedBlockKind.template
          ? doc.getTemplateContentMap(blockId.value)
          : doc.getBlockMap(blockId.value));
  if (targetMap == null) return;
  final content = targetMap['inlineContent'];
  if (content is! InlineContent) return;

  final yItems = List<InlineItem>.from(content.items);
  var liveIndex = 0;

  for (final d in decisions) {
    if (d is ScanKeep) {
      liveIndex++;
    } else if (d is ScanRewrite) {
      final item = yItems[liveIndex];
      if (item is TextItem) {
        yItems[liveIndex] = TextItem(text: item.text, attrs: d.attrs);
      } else if (item is EmbedItem) {
        yItems[liveIndex] = EmbedItem(
          embedType: item.embedType,
          attrs: d.attrs,
          properties: item.properties,
        );
      }
      liveIndex++;
    } else if (d is ScanDrop || d is ScanBreakDrop) {
      yItems.removeAt(liveIndex);
    }
  }

  targetMap['inlineContent'] =
      InlineContent(mergeAdjacentSameAttrsTextItems(yItems, customEquals));
  doc.markDirty(blockId.value);
}

class _BlockScanResult {
  final List<ResolveDecisionWrite> writes;
  final List<_MergeOwner> mergeOwners;
  const _BlockScanResult(this.writes, this.mergeOwners);
}

class _MergeOwner {
  final BlockId ownerId;
  final ResolvedBlockKind kind;
  const _MergeOwner(this.ownerId, this.kind);
}

_BlockScanResult _resolveBlockScan(
  State state,
  ScanItemResult Function(InlineItem) classify,
) {
  final writes = <ResolveDecisionWrite>[];
  final mergeOwners = <_MergeOwner>[];

  for (final block in iterateBlocksInDocumentOrder(state)) {
    final content = block.inlineContent;
    if (content == null) continue;
    var touched = false;
    final decisions = <ScanItemResult>[];

    for (final item in content.items) {
      final r = classify(item);
      if (r is! ScanKeep) {
        touched = true;
        if (r is ScanBreakDrop && r.merge) {
          final kind =
              resolveBlock(state, block.id)?.kind ?? ResolvedBlockKind.main;
          mergeOwners.add(_MergeOwner(block.id, kind));
        }
      }
      decisions.add(r);
    }

    if (touched) {
      final kind =
          resolveBlock(state, block.id)?.kind ?? ResolvedBlockKind.main;
      writes.add(ResolveDecisionWrite(
          blockId: block.id, kind: kind, decisions: decisions));
    }
  }
  return _BlockScanResult(writes, mergeOwners);
}

OperationResult _runResolve(
  State state,
  List<SuggestionId> idsToDelete,
  ScanItemResult Function(InlineItem) classify,
  Map<String, AttrEqualsFn>? customEquals, {
  _PlannedBoundary? boundaries,
}) {
  final scan = _resolveBlockScan(state, classify);
  final ops = boundaries?.ops ?? const <_BoundaryOp>[];
  final first = applyOperation(state, (d) {
    for (final write in scan.writes) {
      applyResolveDecisionsInTx(
          d, write.blockId, write.kind, write.decisions, customEquals);
    }
    for (var i = scan.mergeOwners.length - 1; i >= 0; i--) {
      final owner = scan.mergeOwners[i];
      mergeWithNextSiblingLiveInTx(d, owner.ownerId, owner.kind, customEquals);
    }
    // ¶ keys: a key-only resolution deletes the decided keys; a ¶ the resolve
    // deletes loses every key (they go with its entry) before the structural
    // removal below.
    for (final op in ops) {
      if (op.mark) {
        setBreakSuggestionTagInTx(d, op.owner,
            clearInsertion: true, clearDeletion: true);
      } else {
        setBreakSuggestionTagInTx(
          d,
          op.owner,
          clearInsertion: op.tags.any((t) => t.key == insertionTagKey),
          clearDeletion: op.tags.any((t) => t.key == deletionTagKey),
        );
      }
    }
    for (final id in idsToDelete) {
      d.suggestions.remove(id.value);
    }
    if (scan.writes.isEmpty) {
      d.markDirty(state.rootId.value);
    }
  });
  // The ¶s the resolve deletes (reject insertion / accept deletion), in
  // REVERSE document order: a merge keeps the earlier block, so every earlier
  // owner id stays valid.
  var result = first;
  for (var i = ops.length - 1; i >= 0; i--) {
    final op = ops[i];
    if (!op.mark) continue;
    final removal = deleteParagraphMark(result.state, op.owner,
        joinParagraphsAtSection: op.joinAtSection, customEquals: customEquals);
    if (!removal.deleted) continue;
    result = OperationResult(
      state: removal.result.state,
      dirtyIds: {...result.dirtyIds, ...removal.result.dirtyIds},
    );
  }
  return result;
}

// ---------------------------------------------------------------------------
// Tracked-¶ resolution (port of `planBoundaryResolution` /
// `applyBoundaryOpsInTx`, `suggestion-ops.ts`)
// ---------------------------------------------------------------------------

/// One key on a ¶.
class _BoundaryTag {
  final String key;
  final SuggestionId id;
  const _BoundaryTag(this.key, this.id);
}

/// What to do at one ¶: delete only the decided [tags] ([mark] false), or
/// delete ¶[owner] itself ([mark] true; its keys go with it).
class _BoundaryOp {
  final bool mark;
  final BlockId owner;
  final List<_BoundaryTag> tags;

  /// An accepted DELETION removes ¶owner: at a section end the paragraphs
  /// join as well (a rejected insertion only undoes the section break).
  final bool joinAtSection;
  const _BoundaryOp({
    required this.mark,
    required this.owner,
    required this.tags,
    this.joinAtSection = false,
  });
}

/// The planned ¶ ops (document order) + the occurrences of undecided keys.
class _PlannedBoundary {
  final List<_BoundaryOp> ops;
  final Set<SuggestionId> dropped;
  final Set<SuggestionId> survivors;
  const _PlannedBoundary(this.ops, this.dropped, this.survivors);
}

/// `true` = accept, `false` = reject, `null` = not resolved here.
typedef _Decide = bool? Function(SuggestionId id);

/// True iff resolving [id] as accept ([isAccept]) / reject deletes its ¶
/// (deletion accept / insertion reject).
bool _deletesBoundary(TwDoc doc, SuggestionId id, bool isAccept) {
  final kind = readSuggestionRecord(doc, id)?.kind;
  return (kind == 'deletion' && isAccept) || (kind == 'insertion' && !isAccept);
}

/// True iff ¶[b] can be deleted in the current state: a paragraph follows, a
/// section break follows (the sections merge), or — before an object — [b]
/// is empty and does not follow an object. False at a flow's last ¶.
bool _markDeletableNow(State state, Block b) {
  final after = blockAfter(state, b);
  if (after == null) return false;
  if (after.sectionBreak != null) return true;
  if (after.block.inlineContent != null) return true;
  final prevId = b.prevSiblingId;
  final prev = prevId == null ? null : resolveBlock(state, prevId)?.block;
  return b.inlineContent != null &&
      inlineContentLength(b.inlineContent!) == 0 &&
      (prev == null || prev.inlineContent != null);
}

/// Plan the ¶ side of a resolve: one op per keyed ¶ with a decided key.
/// Accept insertion / reject deletion → the key is deleted; reject insertion /
/// accept deletion → the ¶ is deleted (the merge rule), its other key with it.
/// A ¶ invariant I keeps keeps the ¶ and drops the key.
_PlannedBoundary _planBoundaryResolution(State state, _Decide decide) {
  final doc = state.doc;
  final ops = <_BoundaryOp>[];
  final dropped = <SuggestionId>{};
  final survivors = <SuggestionId>{};
  for (final b in iterateAllBlocksInDocumentOrder(state)) {
    final bs = b.breakSuggestion;
    if (b.inlineContent == null || bs == null) continue;
    final tags = <_BoundaryTag>[
      if (bs.insertionId != null)
        _BoundaryTag(insertionTagKey, bs.insertionId!),
      if (bs.deletionId != null) _BoundaryTag(deletionTagKey, bs.deletionId!),
    ];
    final decided = tags.where((t) => decide(t.id) != null).toList();
    final removes =
        decided.any((t) => _deletesBoundary(doc, t.id, decide(t.id)!));
    final gone = removes && _markDeletableNow(state, b);
    for (final t in tags) {
      if (decide(t.id) == null) (gone ? dropped : survivors).add(t.id);
    }
    if (decided.isEmpty) continue;
    ops.add(_BoundaryOp(
      mark: gone,
      owner: b.id,
      tags: decided,
      joinAtSection: decided.any((t) =>
          decide(t.id) == true &&
          readSuggestionRecord(doc, t.id)?.kind == 'deletion'),
    ));
  }
  return _PlannedBoundary(ops, dropped, survivors);
}

/// [ids] plus every undecided key's id that only lived on a deleted ¶.
List<SuggestionId> _withBoundaryCoTenants(
  List<SuggestionId> ids,
  _PlannedBoundary boundaries,
) {
  final out = <SuggestionId>[...ids];
  for (final c in boundaries.dropped) {
    if (!boundaries.survivors.contains(c) && !out.contains(c)) out.add(c);
  }
  return out;
}

OperationResult acceptSuggestion(State state, SuggestionId id,
    [Map<String, AttrEqualsFn>? customEquals]) {
  return _resolve(state, id, true, customEquals);
}

OperationResult rejectSuggestion(State state, SuggestionId id,
    [Map<String, AttrEqualsFn>? customEquals]) {
  return _resolve(state, id, false, customEquals);
}

OperationResult _resolve(
  State state,
  SuggestionId id,
  bool isAccept,
  Map<String, AttrEqualsFn>? customEquals,
) {
  final doc = state.doc;
  final record = readSuggestionRecord(doc, id);
  if (record == null) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final attrKey = _attrKeyByKind(record.kind);
  final action = _resolveAction(record.kind, isAccept);

  final breakMerge = (record.kind == 'insertion' && !isAccept) ||
      (record.kind == 'deletion' && isAccept);

  ScanItemResult classify(InlineItem item) {
    if (_isBreakEmbed(item) &&
        (item as EmbedItem).properties['suggestionId'] == id.value) {
      return ScanBreakDrop(breakMerge);
    }
    if (record.kind == 'formatting') {
      final fmtIds = formattingSuggestionIds(item.attrs);
      if (fmtIds.contains(id)) {
        final nextAttrs = resolveFormattingSuggestionTags(
          item.attrs,
          (sid) => sid == id ? (isAccept ? 'accept' : 'reject') : null,
          (sid) => readSuggestionRecord(doc, sid),
        );
        return ScanRewrite(nextAttrs);
      }
      return const ScanKeep();
    }
    if (item.attrs[attrKey] == id.value) {
      switch (action) {
        case ResolveAction.strip:
          return ScanRewrite(_attrsWithout(item.attrs, attrKey));
        case ResolveAction.drop:
          return const ScanDrop();
        case ResolveAction.applyStrip:
          return ScanRewrite(mergeAttrs(_attrsWithout(item.attrs, attrKey),
              record.proposedAttrs ?? const {}));
      }
    }
    return const ScanKeep();
  }

  final boundaries =
      _planBoundaryResolution(state, (sid) => sid == id ? isAccept : null);
  final deletes =
      _collectResolveRecordDeletes(state, id, classify, boundaries.survivors);
  return _runResolve(
    state,
    _withBoundaryCoTenants(deletes, boundaries),
    classify,
    customEquals,
    boundaries: boundaries,
  );
}

/// Accept every suggestion in [groupId] in a single transaction.
OperationResult acceptSuggestionGroup(
  State state,
  String groupId, [
  Map<String, AttrEqualsFn>? customEquals,
]) {
  return _resolveGroup(state, groupId, true, customEquals);
}

/// Reject every suggestion in [groupId] in a single transaction.
OperationResult rejectSuggestionGroup(
  State state,
  String groupId, [
  Map<String, AttrEqualsFn>? customEquals,
]) {
  return _resolveGroup(state, groupId, false, customEquals);
}

OperationResult _resolveGroup(
  State state,
  String groupId,
  bool isAccept,
  Map<String, AttrEqualsFn>? customEquals,
) {
  final doc = state.doc;
  final memberIds = <SuggestionId>{};
  for (final rec in getSuggestions(state)) {
    if (suggestionGroupOf(rec) == groupId) {
      memberIds.add(rec.id);
    }
  }
  if (memberIds.isEmpty) {
    return OperationResult(state: state, dirtyIds: {});
  }

  ScanItemResult classify(InlineItem item) {
    if (_isBreakEmbed(item)) {
      final sid = (item as EmbedItem).properties['suggestionId'];
      if (sid is String && memberIds.contains(SuggestionId(sid))) {
        final rec = readSuggestionRecord(doc, SuggestionId(sid));
        final merge = rec != null &&
            ((rec.kind == 'insertion' && !isAccept) ||
                (rec.kind == 'deletion' && isAccept));
        return ScanBreakDrop(merge);
      }
      return const ScanKeep();
    }

    var attrs = item.attrs;
    var changed = false;

    final ins = attrs[insertionSuggestionAttr];
    if (ins is String && memberIds.contains(SuggestionId(ins))) {
      if (!isAccept) return const ScanDrop();
      attrs = _attrsWithout(attrs, insertionSuggestionAttr);
      changed = true;
    }

    final del = attrs[deletionSuggestionAttr];
    if (del is String && memberIds.contains(SuggestionId(del))) {
      if (isAccept) return const ScanDrop();
      attrs = _attrsWithout(attrs, deletionSuggestionAttr);
      changed = true;
    }

    final fmtIds = formattingSuggestionIds(attrs);
    if (fmtIds.any(memberIds.contains)) {
      attrs = resolveFormattingSuggestionTags(
        attrs,
        (sid) =>
            memberIds.contains(sid) ? (isAccept ? 'accept' : 'reject') : null,
        (sid) => readSuggestionRecord(doc, sid),
      );
      changed = true;
    }

    return changed ? ScanRewrite(attrs) : const ScanKeep();
  }

  final boundaries = _planBoundaryResolution(
      state, (sid) => memberIds.contains(sid) ? isAccept : null);
  final deletes = <SuggestionId>[...memberIds];
  return _runResolve(
    state,
    _withBoundaryCoTenants(deletes, boundaries),
    classify,
    customEquals,
    boundaries: boundaries,
  );
}

List<SuggestionId> _collectResolveRecordDeletes(
  State state,
  SuggestionId id,
  ScanItemResult Function(InlineItem) classify, [
  Set<SuggestionId> boundarySurvivors = const {},
]) {
  final droppedCoTenants = <SuggestionId>{};
  final survivors = <SuggestionId>{...boundarySurvivors};

  for (final block in iterateBlocksInDocumentOrder(state)) {
    final content = block.inlineContent;
    if (content == null) continue;
    for (final item in content.items) {
      final op = classify(item);
      final dropped = op is ScanDrop || op is ScanBreakDrop;
      for (final sid in suggestionIdsOnItem(item)) {
        if (sid == id) continue;
        if (dropped) {
          droppedCoTenants.add(sid);
        } else {
          survivors.add(sid);
        }
      }
    }
  }

  final out = <SuggestionId>[id];
  for (final c in droppedCoTenants) {
    if (!survivors.contains(c)) out.add(c);
  }
  return out;
}

String _attrKeyByKind(String kind) {
  switch (kind) {
    case 'insertion':
      return insertionSuggestionAttr;
    case 'deletion':
      return deletionSuggestionAttr;
    case 'formatting':
      return formattingSuggestionAttr;
    default:
      return '';
  }
}

ResolveAction _resolveAction(String kind, bool isAccept) {
  switch (kind) {
    case 'insertion':
      return isAccept ? ResolveAction.strip : ResolveAction.drop;
    case 'deletion':
      return isAccept ? ResolveAction.drop : ResolveAction.strip;
    case 'formatting':
      return isAccept ? ResolveAction.applyStrip : ResolveAction.strip;
    default:
      return ResolveAction.strip;
  }
}

ReadonlyAttrs _attrsWithout(ReadonlyAttrs attrs, String key) {
  final copy = Map<String, dynamic>.from(attrs);
  copy.remove(key);
  return copy;
}

OperationResult acceptAll(State state,
    [Map<String, AttrEqualsFn>? customEquals]) {
  return _resolveAll(state, true, customEquals);
}

OperationResult rejectAll(State state,
    [Map<String, AttrEqualsFn>? customEquals]) {
  return _resolveAll(state, false, customEquals);
}

OperationResult _resolveAll(
    State state, bool isAccept, Map<String, AttrEqualsFn>? customEquals) {
  final doc = state.doc;
  final ids = doc.suggestions.keys.map((k) => SuggestionId(k)).toList();
  if (ids.isEmpty) return OperationResult(state: state, dirtyIds: {});
  final idSet = ids.toSet();
  final boundaries = _planBoundaryResolution(
      state, (sid) => idSet.contains(sid) ? isAccept : null);

  return _runResolve(state, ids, (item) {
    if (_isBreakEmbed(item)) {
      final sidRaw = (item as EmbedItem).properties['suggestionId'];
      var merge = false;
      if (sidRaw is String) {
        final record = readSuggestionRecord(doc, SuggestionId(sidRaw));
        merge = record != null &&
            ((record.kind == 'insertion' && !isAccept) ||
                (record.kind == 'deletion' && isAccept));
      }
      return ScanBreakDrop(merge);
    }

    if (item is TextItem) {
      final rewrite = isAccept ? _acceptAllRun(item, doc) : _rejectAllRun(item);
      if (!rewrite.touched) return const ScanKeep();
      return rewrite.keep && rewrite.item != null
          ? ScanRewrite(rewrite.item!.attrs)
          : const ScanDrop();
    }

    if (item is EmbedItem) {
      final hasIns = item.attrs[insertionSuggestionAttr] is String;
      final hasDel = item.attrs[deletionSuggestionAttr] is String;
      final hasFmt = formattingSuggestionIds(item.attrs).isNotEmpty;
      if (!hasIns && !hasDel && !hasFmt) return const ScanKeep();
      if (isAccept && hasDel) return const ScanDrop();
      if (!isAccept && hasIns) return const ScanDrop();
      var attrs = item.attrs;
      if (hasIns) attrs = _attrsWithout(attrs, insertionSuggestionAttr);
      if (hasDel) attrs = _attrsWithout(attrs, deletionSuggestionAttr);
      if (hasFmt) {
        attrs = resolveFormattingSuggestionTags(
          attrs,
          (_) => isAccept ? 'accept' : 'reject',
          (sid) => readSuggestionRecord(doc, sid),
        );
      }
      return ScanRewrite(attrs);
    }
    return const ScanKeep();
  }, customEquals, boundaries: boundaries);
}

class _AllRewrite {
  final bool touched;
  final bool keep;
  final TextItem? item;
  const _AllRewrite({required this.touched, required this.keep, this.item});
}

_AllRewrite _acceptAllRun(TextItem item, TwDoc doc) {
  final hasInsertion = item.attrs[insertionSuggestionAttr] is String;
  final hasDeletion = item.attrs[deletionSuggestionAttr] is String;
  final hasFormatting = formattingSuggestionIds(item.attrs).isNotEmpty;

  if (!hasInsertion && !hasDeletion && !hasFormatting) {
    return _AllRewrite(touched: false, keep: true, item: item);
  }
  if (hasDeletion) {
    return const _AllRewrite(touched: true, keep: false);
  }

  var attrs = _attrsWithout(item.attrs, insertionSuggestionAttr);
  if (hasFormatting) {
    attrs = resolveFormattingSuggestionTags(
      attrs,
      (_) => 'accept',
      (sid) => readSuggestionRecord(doc, sid),
    );
  }
  return _AllRewrite(
      touched: true, keep: true, item: TextItem(text: item.text, attrs: attrs));
}

_AllRewrite _rejectAllRun(TextItem item) {
  final hasInsertion = item.attrs[insertionSuggestionAttr] is String;
  final hasDeletion = item.attrs[deletionSuggestionAttr] is String;
  final hasFormatting = formattingSuggestionIds(item.attrs).isNotEmpty;

  if (!hasInsertion && !hasDeletion && !hasFormatting) {
    return _AllRewrite(touched: false, keep: true, item: item);
  }
  if (hasInsertion) {
    return const _AllRewrite(touched: true, keep: false);
  }

  var attrs = item.attrs;
  if (hasDeletion) attrs = _attrsWithout(attrs, deletionSuggestionAttr);
  if (hasFormatting) {
    attrs = resolveFormattingSuggestionTags(
      attrs,
      (_) => 'reject',
      (_) => null,
    );
  }
  return _AllRewrite(
      touched: true, keep: true, item: TextItem(text: item.text, attrs: attrs));
}

void mergeWithNextSiblingLiveInTx(
    TwDoc doc, BlockId blockId, ResolvedBlockKind kind,
    [Map<String, AttrEqualsFn>? customEquals]) {
  final leftMap = kind == ResolvedBlockKind.embed
      ? doc.getEmbedContentMap(blockId.value)
      : (kind == ResolvedBlockKind.template
          ? doc.getTemplateContentMap(blockId.value)
          : doc.getBlockMap(blockId.value));
  if (leftMap == null) return;

  final rightIdVal = leftMap[BlockFields.nextSiblingId];
  if (rightIdVal is! String) return;
  final rightId = BlockId(rightIdVal);

  final rightMap = kind == ResolvedBlockKind.embed
      ? doc.getEmbedContentMap(rightId.value)
      : (kind == ResolvedBlockKind.template
          ? doc.getTemplateContentMap(rightId.value)
          : doc.getBlockMap(rightId.value));
  if (rightMap == null) return;

  final leftItems = (leftMap[BlockFields.inlineContent] as InlineContent).items;
  final rightItems =
      (rightMap[BlockFields.inlineContent] as InlineContent).items;

  final merged = mergeAdjacentSameAttrsTextItems(
    [...leftItems, ...rightItems],
    customEquals,
  );

  leftMap[BlockFields.inlineContent] = InlineContent(merged);
  takeBreakSuggestionOf(leftMap, rightMap);
  final rightNextIdVal = rightMap[BlockFields.nextSiblingId];
  leftMap[BlockFields.nextSiblingId] = rightNextIdVal;
  doc.markDirty(blockId.value);

  if (rightNextIdVal is String) {
    final nextMap = kind == ResolvedBlockKind.embed
        ? doc.getEmbedContentMap(rightNextIdVal)
        : (kind == ResolvedBlockKind.template
            ? doc.getTemplateContentMap(rightNextIdVal)
            : doc.getBlockMap(rightNextIdVal));
    if (nextMap != null) {
      nextMap[BlockFields.prevSiblingId] = blockId.value;
      doc.markDirty(rightNextIdVal);
    }
  } else {
    final parentIdVal = leftMap[BlockFields.parentId];
    if (parentIdVal is String) {
      final parentMap = kind == ResolvedBlockKind.embed
          ? doc.getEmbedContentMap(parentIdVal)
          : (kind == ResolvedBlockKind.template
              ? doc.getTemplateContentMap(parentIdVal)
              : doc.getBlockMap(parentIdVal));
      if (parentMap != null) {
        parentMap[BlockFields.lastChildId] = blockId.value;
        doc.markDirty(parentIdVal);
      }
    }
  }

  if (kind == ResolvedBlockKind.main) {
    doc.deleteBlock(rightId.value);
  } else if (kind == ResolvedBlockKind.embed) {
    doc.deleteEmbedContent(rightId.value);
  } else if (kind == ResolvedBlockKind.template) {
    doc.deleteTemplateContent(rightId.value);
  }
}
