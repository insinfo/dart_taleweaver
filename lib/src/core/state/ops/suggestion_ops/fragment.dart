/// Suggestion fragment operations.
///
/// Port of the fragment-replace ops of `suggestion-ops.ts`
/// (`planReplaceWithSuggestedFragment` / `replaceWithSuggestedFragment`): a
/// possibly multi-block selection is replaced by a possibly multi-line
/// fragment as ONE tracked suggestion. The fragment is a suggested INSERTION
/// whose inter-line ¶s are keyed with the insertion id
/// (`Block.breakSuggestion`), and a non-collapsed selection is SOFT-DELETED
/// (struck) with the ¶s inside it keyed as deletions ([planMarkSteps]) — so
/// accept re-flows the merged paragraph and reject restores the original
/// split. (Legacy `block-split-suggestion` / `block-join-suggestion` embeds
/// are no longer written; resolve still understands them in old documents.)
library;

import '../../block_compare.dart';
import '../../attrs.dart';
import '../../block_id.dart';
import '../../block_position.dart';
import '../../block_schema.dart';
import '../../break_suggestions.dart';
import '../../break_tags.dart';
import '../../inline_content.dart';
import '../../state.dart';
import '../../suggestions.dart';
import '../../tw_doc.dart';

import 'insert.dart';
import '../insert_blocks_after.dart'; // for SiblingBlockInit
import '../insert_items.dart';
import '../split_block.dart';
import 'mark.dart';
import 'utils.dart';

/// One line after the first of a multi-line suggested fragment (`n > 1`): the
/// new block split off below the start block B, in document order.
class FragmentLineBlock {
  final BlockId id;
  final String type;
  final ReadonlyAttrs attrs;

  /// The line's (insertion-tagged) items, inserted at the block's start.
  final List<InlineItem> items;

  const FragmentLineBlock({
    required this.id,
    required this.type,
    required this.attrs,
    required this.items,
  });
}

class ReplaceFragmentPlan {
  final List<ResolveWrite> writes;

  /// `n > 1`: the blocks of lines 1..n-1 (the last one takes B's original ¶
  /// and B's struck tail).
  final List<FragmentLineBlock> newBlocks;
  final List<SuggestionRecord> records;
  final Position endPosition;

  /// `n == 1`: B's post-insert content (full replace after the strike).
  final InsertItemsPlan? bInsertPlan;
  final int fragmentLength;

  /// The cut in B where line0 goes (the span start).
  final int cut;

  /// `n >= 1`: line0's tagged items.
  final List<InlineItem> firstLineItems;

  /// The insertion id keying each inserted ¶ (`n > 1`), else null.
  final SuggestionId? insertionId;

  /// The ¶s inside the struck span this deletion keys / removes, with [joinId].
  final List<MarkDeletionStep> steps;
  final SuggestionId? joinId;

  const ReplaceFragmentPlan({
    required this.writes,
    required this.newBlocks,
    required this.records,
    required this.endPosition,
    this.bInsertPlan,
    required this.fragmentLength,
    required this.cut,
    this.firstLineItems = const [],
    this.insertionId,
    this.steps = const [],
    this.joinId,
  });
}

List<InlineItem> _tagInsertionRuns(List<InlineItem> items, SuggestionId insId) {
  return items.map((it) {
    if (it is TextItem) {
      return TextItem(
          text: it.text,
          attrs: {...it.attrs, insertionSuggestionAttr: insId.value});
    }
    return it;
  }).toList();
}

List<InlineItem> _fragmentLineItems(SiblingBlockInit line, SuggestionId insId) {
  final items = line.inlineContent?.items ?? [];
  return _tagInsertionRuns(List<InlineItem>.from(items), insId);
}

int _fragmentLineLength(SiblingBlockInit line) {
  return inlineContentLength(line.inlineContent ?? const InlineContent([]));
}

int _itemsLength(List<InlineItem> items) =>
    items.fold(0, (n, it) => n + (it is TextItem ? it.text.length : 1));

ReplaceFragmentPlan planReplaceWithSuggestedFragment(
    State state,
    Span span,
    List<SiblingBlockInit> fragment,
    ReplaceSuggestionInput input,
    IdAllocator allocator,
    [Map<String, AttrEqualsFn>? customEquals]) {
  final at = spanStart(state, span);
  final resolved = resolveBlock(state, at.blockId);
  if (resolved == null || resolved.block.inlineContent == null) {
    throw StateError(
        'planReplaceWithSuggestedFragment: block "${at.blockId}" not found or not a leaf');
  }

  final kind = resolved.kind;
  final c = at.offset;
  final n = fragment.length;

  final delPlan = planMarkDeletion(
      state,
      span,
      SuggestionMintInput(
        id: input.deletionId,
        author: input.author,
        createdAt: input.createdAt,
      ));

  // The start block B's post-strike content (prefix [0:c] plain ++ struck
  // tail), the writes for OTHER struck blocks (interveners + E, struck in
  // place) and the deletion record (≥1 run / ¶ tagged and not coalesced).
  List<InlineItem> bStrikeItems;
  final extraWrites = <ResolveWrite>[];
  SuggestionRecord? delRecord;
  SuggestionId? bDeletionId;
  var bRangeStart = 0;
  var bRangeEnd = 0;

  if (delPlan == null) {
    bStrikeItems = resolved.block.inlineContent!.items.toList();
  } else {
    final startBlockId = at.blockId;
    final bWrite =
        delPlan.writes.where((w) => w.blockId == startBlockId).firstOrNull;
    if (bWrite != null) {
      bRangeStart = bWrite.rangeStart;
      bRangeEnd = bWrite.rangeEnd;
    }
    bDeletionId = bWrite != null ? delPlan.id : null;
    bStrikeItems = bWrite != null
        ? bWrite.items
        : resolved.block.inlineContent!.items.toList();

    for (final w in delPlan.writes) {
      if (w.blockId == startBlockId) continue;
      extraWrites.add(ResolveWrite(
        blockId: w.blockId,
        kind: delPlan.kind,
        items: w.items,
        rangeStart: w.rangeStart,
        rangeEnd: w.rangeEnd,
        deletionId: delPlan.id,
        appendJoinEmbed: false,
      ));
    }

    if (delPlan.taggedAny && !delPlan.reusing) {
      delRecord = SuggestionRecord(
        id: delPlan.id,
        kind: 'deletion',
        author: input.author,
        createdAt: input.createdAt,
      );
    }
  }

  ResolveWrite bWriteEntry(List<InlineItem> items) => ResolveWrite(
        blockId: at.blockId,
        kind: kind,
        items: items,
        rangeStart: bRangeStart,
        rangeEnd: bRangeEnd,
        deletionId: bDeletionId,
        appendJoinEmbed: false,
      );

  final steps = delPlan?.steps ?? const <MarkDeletionStep>[];
  final joinId = delPlan?.id;

  if (n == 0) {
    return ReplaceFragmentPlan(
      writes: [bWriteEntry(bStrikeItems), ...extraWrites],
      newBlocks: const [],
      records: delRecord == null ? [] : [delRecord],
      endPosition: at,
      bInsertPlan: null,
      fragmentLength: n,
      cut: c,
      steps: steps,
      joinId: joinId,
    );
  }

  // Insertion id: n == 1 coalesces into an adjacent same-author insertion;
  // n > 1 ALWAYS mints fresh — the whole paste is ONE accept/reject unit and
  // its ¶ keys must NOT fold into a pre-existing insertion's id.
  SuggestionId insId;
  SuggestionRecord? insRecord;

  if (n == 1) {
    final decision = resolveCoalesce(
      state,
      createSpan(at, at),
      input.insertionId,
      insertionSuggestionAttr,
      (rec) => rec.kind == 'insertion' && rec.author == input.author,
    );
    insId = decision.id;
    insRecord = decision.reusing
        ? null
        : SuggestionRecord(
            id: insId,
            kind: 'insertion',
            author: input.author,
            createdAt: input.createdAt);
  } else {
    insId = input.insertionId;
    insRecord = SuggestionRecord(
        id: insId,
        kind: 'insertion',
        author: input.author,
        createdAt: input.createdAt);
  }

  final records = <SuggestionRecord>[];
  if (insRecord != null) records.add(insRecord);
  if (delRecord != null) records.add(delRecord);

  final line0 = fragment[0];
  final line0Items = _fragmentLineItems(line0, insId);

  if (n == 1) {
    final bInsertPlan = planInsertItemsSplitInPlace(
      at.blockId,
      kind,
      bStrikeItems,
      c,
      line0Items,
      customEquals,
    );

    return ReplaceFragmentPlan(
      writes: [bWriteEntry(bInsertPlan.items), ...extraWrites],
      newBlocks: const [],
      records: records,
      endPosition:
          Position(blockId: at.blockId, offset: c + _fragmentLineLength(line0)),
      bInsertPlan: bInsertPlan,
      fragmentLength: n,
      cut: c,
      firstLineItems: line0Items,
      steps: steps,
      joinId: joinId,
    );
  }

  // n > 1: line0 goes into B at `c` and B is split after it — B keeps its id,
  // its type and prefix ⊕ line0, and ends with the NEW ¶ (keyed); each later
  // line is a block split off below (a middle line takes its own type /
  // attrs); the LAST one holds the last line ⊕ B's struck tail and B's
  // original ¶ (B's type / attrs, as upstream's B). (Dart's split keeps the
  // original id on the head.)
  if (resolved.block.parentId == null) {
    throw StateError(
        'planReplaceWithSuggestedFragment: block "${at.blockId}" is a root');
  }
  final newBlocks = <FragmentLineBlock>[];
  for (var i = 1; i < n; i++) {
    final line = fragment[i];
    final isLast = i == n - 1;
    newBlocks.add(FragmentLineBlock(
      id: allocator.allocate(),
      type: isLast ? resolved.block.type : line.type,
      attrs: isLast ? resolved.block.attrs : (line.attrs ?? const {}),
      items: _fragmentLineItems(line, insId),
    ));
  }

  return ReplaceFragmentPlan(
    writes: [bWriteEntry(bStrikeItems), ...extraWrites],
    newBlocks: newBlocks,
    records: records,
    endPosition: Position(
        blockId: newBlocks.last.id,
        offset: _fragmentLineLength(fragment[n - 1])),
    bInsertPlan: null,
    fragmentLength: n,
    cut: c,
    firstLineItems: line0Items,
    insertionId: insId,
    steps: steps,
    joinId: joinId,
  );
}

class ReplaceFragmentResult {
  final OperationResult result;
  final Position endPosition;
  const ReplaceFragmentResult(this.result, this.endPosition);
}

ReplaceFragmentResult replaceWithSuggestedFragment(
    State state,
    Span span,
    List<SiblingBlockInit> fragment,
    ReplaceSuggestionInput input,
    IdAllocator allocator,
    [Map<String, AttrEqualsFn>? customEquals]) {
  final plan = planReplaceWithSuggestedFragment(
      state, span, fragment, input, allocator, customEquals);
  final startWrite = plan.writes[0];
  final startBlockId = startWrite.blockId;
  final kind = startWrite.kind;

  // n > 1: B's original ¶ (and a deletion step naming it) moves to the last
  // new block, which the split leaves ending with it.
  final steps = plan.newBlocks.isEmpty
      ? plan.steps
      : [
          for (final m in plan.steps)
            m.id == startBlockId
                ? MarkDeletionStep(id: plan.newBlocks.last.id, remove: m.remove)
                : m,
        ];

  final applied = applyOperation(state, (doc) {
    // Surgical strike of every struck block (one deletion id).
    for (final w in plan.writes) {
      if (w.deletionId == null || w.rangeStart >= w.rangeEnd) continue;
      applyDeletionStrikeInTx(
        doc,
        w.blockId,
        w.kind,
        w.rangeStart,
        w.rangeEnd,
        w.deletionId!,
        input.author,
        customEquals,
        'replaceWithSuggestedFragment',
      );
    }

    if (plan.fragmentLength == 1) {
      insertItemsInTx(doc, plan.bInsertPlan!);
    } else if (plan.fragmentLength > 1) {
      _insertItemsAtInTx(
          doc, startBlockId, kind, plan.cut, plan.firstLineItems, customEquals);
      var cur = startBlockId;
      var cutAt = plan.cut + _itemsLength(plan.firstLineItems);
      for (final nb in plan.newBlocks) {
        _splitOffInTx(doc, cur, kind, cutAt, nb);
        writeBreakTagInTx(doc, cur, insertionTagKey, plan.insertionId!);
        _insertItemsAtInTx(doc, nb.id, kind, 0, nb.items, customEquals);
        cur = nb.id;
        cutAt = _itemsLength(nb.items);
      }
    }

    // The ¶s inside the struck span (after every offset write).
    if (plan.joinId != null) applyMarkStepKeysInTx(doc, steps, plan.joinId!);

    for (final rec in plan.records) {
      writeSuggestionRecordInTx(doc, rec);
    }
  });

  final result =
      applyMarkStepRemovals(applied, steps, customEquals: customEquals);
  return ReplaceFragmentResult(result, plan.endPosition);
}

Map<String, dynamic>? _mapOf(TwDoc doc, BlockId id, ResolvedBlockKind kind) =>
    switch (kind) {
      ResolvedBlockKind.embed => doc.getEmbedContentMap(id.value),
      ResolvedBlockKind.template => doc.getTemplateContentMap(id.value),
      ResolvedBlockKind.main => doc.getBlockMap(id.value),
    };

/// Insert [items] at [offset] of text block [blockId]'s live content. MUST
/// run inside a transaction.
void _insertItemsAtInTx(
  TwDoc doc,
  BlockId blockId,
  ResolvedBlockKind kind,
  int offset,
  List<InlineItem> items,
  Map<String, AttrEqualsFn>? customEquals,
) {
  if (items.isEmpty) return;
  final map = _mapOf(doc, blockId, kind);
  final content = map?[BlockFields.inlineContent];
  if (map == null || content is! InlineContent) {
    throw StateError(
        'replaceWithSuggestedFragment: block "$blockId" not found or not a leaf');
  }
  final (left, right) = splitInlineContentAtOffset(content, offset);
  map[BlockFields.inlineContent] = InlineContent(mergeAdjacentTextItems(
    [...left, ...items, ...right],
    customEquals: customEquals,
  ));
  doc.markDirty(blockId.value);
}

/// Split [blockId] at [offset] of its live content, the tail becoming [nb]
/// (its id / type / attrs); the tail takes the block's ¶ and its keys. MUST
/// run inside a transaction.
void _splitOffInTx(
  TwDoc doc,
  BlockId blockId,
  ResolvedBlockKind kind,
  int offset,
  FragmentLineBlock nb,
) {
  final map = _mapOf(doc, blockId, kind);
  final parent = map?[BlockFields.parentId];
  if (map == null || parent is! String) {
    throw StateError(
        'replaceWithSuggestedFragment: block "$blockId" has no parent');
  }
  final next = map[BlockFields.nextSiblingId];
  splitBlockAtPositionInTx(
    doc,
    SplitBlockPlan(
      blockId: blockId,
      kind: kind,
      parentId: BlockId(parent),
      originalNextId: next is String ? BlockId(next) : null,
      newBlockId: nb.id,
      newType: nb.type,
      newAttrs: nb.attrs,
      offset: offset,
    ),
  );
}

ReplaceFragmentResult insertFragmentAsSuggestion(
    State state,
    Position at,
    List<SiblingBlockInit> fragment,
    SuggestionMintInput input,
    IdAllocator allocator,
    [Map<String, AttrEqualsFn>? customEquals]) {
  return replaceWithSuggestedFragment(
    state,
    createSpan(at, at),
    fragment,
    ReplaceSuggestionInput(
      deletionId: input.id,
      insertionId: input.id,
      author: input.author,
      createdAt: input.createdAt,
    ),
    allocator,
    customEquals,
  );
}
