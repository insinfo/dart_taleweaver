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
import '../../span_iteration.dart' show clipSpanToText;
import '../../grapheme_snap.dart';

import 'insert.dart';
import '../insert_blocks_after.dart'; // for SiblingBlockInit
import '../insert_items.dart';
import '../split_block.dart';
import 'mark.dart';
import 'utils.dart';

/// A new HEAD block of a multi-line suggested fragment (`n > 1`; port of
/// `FragmentHead`): one per line but the last, split off ABOVE the start
/// block B, in document order. The first head holds B's prefix ⊕ line0 (B's
/// type / attrs); each later head holds its own line (its type / attrs).
class FragmentLineBlock {
  final BlockId id;
  final String type;
  final ReadonlyAttrs attrs;

  /// The (insertion-tagged) items inserted at B's start before this head is
  /// split off — the head's line; empty for the first head, whose line0 goes
  /// in at the cut ([ReplaceFragmentPlan.firstLineItems]).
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

  /// `n > 1`: the new heads of lines 0..n-2, in document order before B
  /// (B keeps its id, its ¶ and its struck tail, holding the LAST line).
  final List<FragmentLineBlock> newBlocks;

  /// `n > 1`: the last line's items, inserted at B's start.
  final List<InlineItem> lastLineItems;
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
    this.lastLineItems = const [],
    this.insertionId,
    this.steps = const [],
    this.joinId,
    this.removedBookmarks = const {},
  });

  /// The bookmarks the strike's physical removals remove
  /// ([MarkDeletionPlan.removedBookmarks]).
  final Set<String> removedBookmarks;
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

/// The trackable inline items of a fragment line: content embeds (image,
/// tab, inline hard-break, …) are DROPPED — a suggested paste tracks text runs
/// only (upstream `filterLineContentItems`). Both [_fragmentLineItems] and
/// [_fragmentLineLength] consume it so the tagged items and the caret offset
/// stay in sync.
List<InlineItem> _filterLineContentItems(SiblingBlockInit line) => [
      for (final item in line.inlineContent?.items ?? const <InlineItem>[])
        if (item is! EmbedItem) item,
    ];

List<InlineItem> _fragmentLineItems(SiblingBlockInit line, SuggestionId insId) {
  return _tagInsertionRuns(_filterLineContentItems(line), insId);
}

int _fragmentLineLength(SiblingBlockInit line) {
  return inlineContentLength(InlineContent(_filterLineContentItems(line)));
}

/// [span] normalized forward with its endpoints snapped OUT to grapheme
/// boundaries (start backward, end forward; a collapsed span snaps backward)
/// — computed ONCE so the strike, the cut and the insert use the same offsets
/// (upstream `snapSpanOut`).
Span snapSpanOut(State state, Span span) {
  final start = spanStart(state, span);
  final end = spanEnd(state, span);
  List<InlineItem> itemsOf(BlockId id) =>
      resolveBlock(state, id)?.block.inlineContent?.items ?? const [];
  final s = Position(
      blockId: start.blockId,
      offset: snapOffset(itemsOf(start.blockId), start.offset));
  final collapsed = start.blockId == end.blockId && start.offset == end.offset;
  final e = collapsed
      ? s
      : Position(
          blockId: end.blockId,
          offset: snapOffset(itemsOf(end.blockId), end.offset, 1));
  return createSpan(s, e);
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
  // TS: the fragment goes at the start of the span's TEXT (`clipSpanToText`:
  // after an object start) — a covered object stays in place.
  final rawSpan = span;
  span = snapSpanOut(state, span);
  final at = snapSpanOut(state, clipSpanToText(state, rawSpan)).anchor;
  final resolved = resolveBlock(state, at.blockId);
  if (resolved == null || resolved.block.inlineContent == null) {
    throw StateError(
        'planReplaceWithSuggestedFragment: block "${at.blockId}" not found or not a leaf');
  }

  final kind = resolved.kind;
  var c = at.offset;
  final n = fragment.length;

  final delPlan = planMarkDeletion(
      state,
      span,
      SuggestionMintInput(
        id: input.deletionId,
        author: input.author,
        createdAt: input.createdAt,
        order: input.order,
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
    // The seam (post-strike): where a removed bookmark's start marker just
    // before the span was.
    final seam = delPlan.seam;
    if (seam != null && seam.blockId == startBlockId) c = seam.offset;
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
        order: input.order,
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
      removedBookmarks: delPlan?.removedBookmarks ?? const {},
    );
  }

  // Insertion id: n == 1 coalesces into an adjacent same-author insertion;
  // n > 1 ALWAYS mints fresh — the whole paste is ONE accept/reject unit and
  // its ¶ keys must NOT fold into a pre-existing insertion's id.
  SuggestionId insId;
  SuggestionRecord? insRecord;

  if (n == 1) {
    final decision = input.noCoalesce
        ? CoalesceDecision(id: input.insertionId, reusing: false)
        : resolveCoalesce(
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
            createdAt: input.createdAt,
            order: input.order);
  } else {
    insId = input.insertionId;
    insRecord = SuggestionRecord(
        id: insId,
        kind: 'insertion',
        author: input.author,
        createdAt: input.createdAt,
        order: input.order);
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
      removedBookmarks: delPlan?.removedBookmarks ?? const {},
    );
  }

  // n > 1 (the NEW ¶ ends the head, as upstream): line0 is inserted into B
  // at `c`, then B is split after it — the new head H0 holds prefix ⊕ line0
  // (B's type / attrs) — and each middle line L_i is inserted at B's start and
  // split off into a new head H_i (its own type / attrs). B keeps its id, its
  // ¶ (and its keys) and the struck tail, and holds the LAST (open) line ⊕ the
  // tail. Every new ¶ (each head's) is keyed as the suggested insertion.
  if (resolved.block.parentId == null) {
    throw StateError(
        'planReplaceWithSuggestedFragment: block "${at.blockId}" is a root');
  }
  final newBlocks = <FragmentLineBlock>[];
  for (var i = 0; i < n - 1; i++) {
    final line = fragment[i];
    newBlocks.add(i == 0
        ? FragmentLineBlock(
            id: allocator.allocate(),
            type: resolved.block.type,
            attrs: resolved.block.attrs,
            items: const [],
          )
        : FragmentLineBlock(
            id: allocator.allocate(),
            type: line.type,
            attrs: line.attrs ?? const {},
            items: _fragmentLineItems(line, insId),
          ));
  }

  return ReplaceFragmentPlan(
    writes: [bWriteEntry(bStrikeItems), ...extraWrites],
    newBlocks: newBlocks,
    records: records,
    endPosition: Position(
        blockId: at.blockId, offset: _fragmentLineLength(fragment[n - 1])),
    bInsertPlan: null,
    fragmentLength: n,
    cut: c,
    firstLineItems: line0Items,
    lastLineItems: _fragmentLineItems(fragment[n - 1], insId),
    insertionId: insId,
    steps: steps,
    joinId: joinId,
    removedBookmarks: delPlan?.removedBookmarks ?? const {},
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
  // B keeps its ¶ (the split heads take the new ones), so a deletion step
  // naming ¶B still names it.
  final steps = plan.steps;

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
        removedBookmarks: plan.removedBookmarks,
      );
    }

    if (plan.fragmentLength == 1) {
      insertItemsInTx(doc, plan.bInsertPlan!);
    } else if (plan.fragmentLength > 1) {
      _insertItemsAtInTx(
          doc, startBlockId, kind, plan.cut, plan.firstLineItems, customEquals);
      // Split B after line0 (head H0), then each later line goes in at B's
      // start and every line but the last is split off into its head H_i.
      // Each new ¶ is keyed.
      for (var i = 0; i < plan.newBlocks.length; i++) {
        final nb = plan.newBlocks[i];
        if (i > 0) {
          _insertItemsAtInTx(
              doc, startBlockId, kind, 0, nb.items, customEquals);
        }
        final cutAt = i == 0
            ? plan.cut + _itemsLength(plan.firstLineItems)
            : _itemsLength(nb.items);
        splitBlockAtPositionInTx(
          doc,
          SplitBlockPlan(
            blockId: startBlockId,
            kind: kind,
            newBlockId: nb.id,
            headType: nb.type,
            headAttrs: nb.attrs,
            offset: cutAt,
          ),
        );
        writeBreakTagInTx(doc, nb.id, insertionTagKey, plan.insertionId!);
      }
      _insertItemsAtInTx(
          doc, startBlockId, kind, 0, plan.lastLineItems, customEquals);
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
      order: input.order,
      noCoalesce: input.noCoalesce,
    ),
    allocator,
    customEquals,
  );
}
