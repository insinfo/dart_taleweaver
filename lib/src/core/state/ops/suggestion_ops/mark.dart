/// Suggestion mark operations.
library;

import '../../attrs.dart';

import '../../block_id.dart';
import '../../block_position.dart';
import '../../bookmarks.dart';
import '../../break_suggestions.dart';
import '../../break_tags.dart';
import '../../grapheme_snap.dart';
import '../../inline_content.dart';
import '../../span_iteration.dart' show clipSpanToText;
import '../../state.dart';
import '../../suggestions.dart';
import '../../tw_doc.dart';
// yMapAsObject etc if needed? Wait, I will need some y-utils in dart.

import '../apply_attrs.dart';
import '../merge_blocks.dart' show deleteParagraphMark;
import 'utils.dart';

OperationResult markFormatting(
  State state,
  Span span,
  ReadonlyAttrs proposedAttrs,
  SuggestionMintInput input,
) {
  if (proposedAttrs.isEmpty) {
    return OperationResult(state: state, dirtyIds: {});
  }

  if (span.anchor.blockId == span.focus.blockId &&
      span.anchor.offset == span.focus.offset) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final plan = planApplyAttrsToRange(state, span);
  if (plan == null) {
    return OperationResult(state: state, dirtyIds: {});
  }

  // The formatting records tagged inside the span, and the ids shadowed on
  // some span character (upstream `formattingRecordsInSegments`).
  final inSpanIds = <SuggestionId>{};
  final shadowedInSpan = <SuggestionId>{};
  for (final seg in plan.segments) {
    var pos = 0;
    for (final item in seg.block.inlineContent?.items ?? const <InlineItem>[]) {
      final end = pos + (item is TextItem ? item.text.length : 1);
      if (end > seg.rangeStart && pos < seg.rangeEnd) {
        for (final sid in formattingSuggestionIds(item.attrs)) {
          inSpanIds.add(sid);
          if (item.attrs[formattingSuggestionKey(sid)] != true) {
            shadowedInSpan.add(sid);
          }
        }
      }
      pos = end;
    }
  }
  final inSpan = [
    for (final sid in inSpanIds) readSuggestionRecord(state.doc, sid),
  ].whereType<SuggestionRecord>().toList();

  // Never reuse an id shadowed on a span character, nor one that a newer
  // formatting suggestion in the span ranks above.
  final decision = input.noCoalesce
      ? CoalesceDecision(id: input.id, reusing: false)
      : resolveCoalesce(
          state,
          span,
          input.id,
          formattingSuggestionAttr,
          (record) =>
              record.kind == 'formatting' &&
              record.author == input.author &&
              record.groupId == input.groupId &&
              attrsEqual(record.proposedAttrs ?? {}, proposedAttrs) &&
              !shadowedInSpan.contains(record.id) &&
              !inSpan.any((other) =>
                  other.id != record.id &&
                  compareSuggestionOrder(other, record) > 0),
        );

  // Lamport order bump: rank strictly above every formatting suggestion this
  // span already carries, clamped to a safe integer. An invalid input order
  // counts as absent.
  const maxSafeOrder = 9007199254740991;
  var maxExistingOrder = 0;
  for (final rec in inSpan) {
    final o = rec.order ?? 0;
    if (o > maxExistingOrder) maxExistingOrder = o;
  }
  final inputOrder = isValidSuggestionOrder(input.order) ? input.order : null;
  var order = inputOrder ?? (inSpan.isEmpty ? nextSuggestionOrder() : 0);
  if (inSpan.isNotEmpty && order <= maxExistingOrder) {
    order =
        maxExistingOrder >= maxSafeOrder ? maxSafeOrder : maxExistingOrder + 1;
  }
  if (!decision.reusing) observeSuggestionOrder(order);

  return applyOperation(state, (doc) {
    applyAttrsToRangeInTx(
      doc,
      plan,
      {
        formattingSuggestionAttr: decision.id.value,
        formattingSuggestionKey(decision.id): true,
      },
      customEquals: null,
    );
    if (!decision.reusing) {
      writeSuggestionRecordInTx(
        doc,
        SuggestionRecord(
          id: decision.id,
          kind: 'formatting',
          author: input.author,
          createdAt: input.createdAt,
          order: order,
          proposedAttrs: proposedAttrs,
          groupId: input.groupId,
          metadata: input.metadata,
        ),
      );
    }
  });
}

class DeletionRebuild {
  final List<InlineItem> items;
  final bool tagged;

  /// Whether anything changes (a run tagged, or an own insertion removed).
  final bool changed;

  const DeletionRebuild(
      {required this.items, required this.tagged, this.changed = true});
}

class MarkDeletionPlan {
  final List<ResolveWrite> writes;

  /// The ¶s inside the span this deletion keys or (own insertions) removes.
  final List<MarkDeletionStep> steps;

  /// True iff ≥1 in-range run received the deletion attr or ≥1 ¶ key is
  /// written (drives the record write).
  final bool taggedAny;
  final SuggestionId id;
  final bool reusing;
  final ResolvedBlockKind kind;

  /// False when nothing would change (every run and ¶ in the span already
  /// carries a live deletion): [markDeletion] is then an identity no-op.
  final bool changesAny;

  /// The bookmarks the deletion's PHYSICAL removals (the deleter's own pending
  /// insertions) remove — one [bookmarksRemovedBy] over all of them: their
  /// markers go with the struck text.
  final Set<String> removedBookmarks;

  /// Where a suggested replacement goes: the start of the span's text
  /// (`clipSpanToText`), or where a removed bookmark's start marker just
  /// before it was (as `bookmarkDeletionSpan`). Post-strike coordinates.
  final Position? seam;

  const MarkDeletionPlan({
    required this.writes,
    this.steps = const [],
    required this.taggedAny,
    required this.id,
    required this.reusing,
    required this.kind,
    this.changesAny = true,
    this.removedBookmarks = const {},
    this.seam,
  });
}

/// The deleter's own pending-insertion runs of `items[rangeStart, rangeEnd)`
/// (adjacent ones joined). Port of `ownInsertionRuns` (`suggestion-ops.ts`).
List<({int from, int to})> ownInsertionRuns(
  List<InlineItem> items,
  int rangeStart,
  int rangeEnd,
  String author,
  TwDoc doc,
) {
  final out = <({int from, int to})>[];
  var pos = 0;
  for (final item in items) {
    if (pos >= rangeEnd) break;
    final len = item is TextItem ? item.text.length : 1;
    final lo = pos > rangeStart ? pos : rangeStart;
    final hi = pos + len < rangeEnd ? pos + len : rangeEnd;
    if (lo < hi && isOwnInsertion(item, author, doc)) {
      if (out.isNotEmpty && out.last.to == lo) {
        out[out.length - 1] = (from: out.last.from, to: hi);
      } else {
        out.add((from: lo, to: hi));
      }
    }
    pos += len;
  }
  return out;
}

/// [items] without the markers of the [removed] bookmarks.
List<InlineItem> _withoutRemovedBookmarkMarkers(
    List<InlineItem> items, Set<String> removed) {
  if (removed.isEmpty) return items;
  return [
    for (final it in items)
      if (!removed.contains(bookmarkIdOf(it))) it,
  ];
}

/// One ¶ a suggested deletion acts on: keyed with the deletion id, or — the
/// author's own pending insertion — removed for real.
class MarkDeletionStep {
  final BlockId id;
  final bool remove;

  const MarkDeletionStep({required this.id, required this.remove});
}

/// The ¶s a suggested deletion over [span] by [author] acts on
/// ([paragraphMarksInSpan]: every ¶ inside the span that accepting would
/// delete), minus those already deletion-keyed.
///
/// Port of `planMarkSteps` (`suggestion-ops.ts`).
List<MarkDeletionStep> planMarkSteps(State state, Span span, String author) {
  final out = <MarkDeletionStep>[];
  for (final b in paragraphMarksInSpan(state, span)) {
    final rule = markDeletionOf(state, b, author);
    if (rule != MarkDeletion.keep) {
      out.add(MarkDeletionStep(id: b.id, remove: rule == MarkDeletion.remove));
    }
  }
  return out;
}

/// Key the ¶ steps with deletion id [id] (the own-insertion removals are left
/// to [applyMarkStepRemovals], run after the transaction). Run AFTER every
/// offset write of the op. Returns whether any key was written (the caller
/// writes the record). MUST run inside a transaction.
bool applyMarkStepKeysInTx(
    TwDoc doc, List<MarkDeletionStep> steps, SuggestionId id) {
  var wrote = false;
  for (final m in steps) {
    if (m.remove) continue;
    writeBreakTagInTx(doc, m.id, deletionTagKey, id);
    wrote = true;
  }
  return wrote;
}

/// Delete the author's own pending ¶s of [steps] for real
/// ([deleteParagraphMark]) on top of [result], in REVERSE document order (a
/// removal merges ¶'s owner into the next paragraph, which survives, so only
/// the owner's id goes and earlier ids stay valid). A spent insertion record no carrier names any
/// more is dropped (as [markParagraphMarkDeletion]; upstream leaves it
/// orphaned, which its reads skip).
OperationResult applyMarkStepRemovals(
  OperationResult result,
  List<MarkDeletionStep> steps, {
  Map<String, AttrEqualsFn>? customEquals,
}) {
  if (!steps.any((m) => m.remove)) return result;
  var state = result.state;
  final dirty = <BlockId>{...result.dirtyIds};
  final spent = <SuggestionId>{};
  for (var i = steps.length - 1; i >= 0; i--) {
    final m = steps[i];
    if (!m.remove) continue;
    final insId = resolveBlock(state, m.id)?.block.breakSuggestion?.insertionId;
    final removal =
        deleteParagraphMark(state, m.id, customEquals: customEquals);
    if (!removal.deleted) continue;
    if (insId != null) spent.add(insId);
    state = removal.result.state;
    dirty.addAll(removal.result.dirtyIds);
  }
  if (spent.isEmpty) return OperationResult(state: state, dirtyIds: dirty);
  final live = buildSuggestionRangeIndex(state);
  final orphans = [
    for (final id in spent)
      if (!live.containsKey(id) && state.doc.suggestions.containsKey(id.value))
        id,
  ];
  if (orphans.isNotEmpty) {
    final rootId = state.rootId;
    final cleaned = applyOperation(state, (doc) {
      for (final id in orphans) {
        doc.suggestions.remove(id.value);
      }
      doc.markDirty(rootId.value);
    });
    state = cleaned.state;
    dirty.addAll(cleaned.dirtyIds);
  }
  return OperationResult(state: state, dirtyIds: dirty);
}

class ResolveWrite {
  final BlockId blockId;
  final ResolvedBlockKind kind;
  final List<InlineItem> items;
  final int rangeStart;
  final int rangeEnd;
  final SuggestionId? deletionId;
  final bool appendJoinEmbed;

  const ResolveWrite({
    required this.blockId,
    required this.kind,
    required this.items,
    required this.rangeStart,
    required this.rangeEnd,
    required this.deletionId,
    required this.appendJoinEmbed,
  });
}

OperationResult markDeletion(State state, Span span, SuggestionMintInput input,
    [Map<String, AttrEqualsFn>? customEquals]) {
  final plan = planMarkDeletion(state, span, input);
  // Nothing to mark / nothing would change (every run and ¶ already carries a
  // live deletion) → identity no-op: a caret-only outcome, no history entry.
  if (plan == null || !plan.changesAny) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final struck = applyOperation(state, (d) {
    for (final write in plan.writes) {
      applyDeletionStrikeInTx(
        d,
        write.blockId,
        plan.kind,
        write.rangeStart,
        write.rangeEnd,
        plan.id,
        input.author,
        customEquals,
        'markDeletion',
        removedBookmarks: plan.removedBookmarks,
      );
    }
    // The ¶s inside the span (after the strikes).
    applyMarkStepKeysInTx(d, plan.steps, plan.id);

    if (plan.taggedAny && !plan.reusing) {
      writeSuggestionRecordInTx(
          d,
          SuggestionRecord(
            id: plan.id,
            kind: 'deletion',
            author: input.author,
            createdAt: input.createdAt,
            order: input.order ?? nextSuggestionOrder(),
            groupId: input.groupId,
            metadata: input.metadata,
          ));
    }
  });
  return applyMarkStepRemovals(struck, plan.steps, customEquals: customEquals);
}

MarkDeletionPlan? planMarkDeletion(
  State state,
  Span span,
  SuggestionMintInput input,
) {
  if (span.anchor.blockId == span.focus.blockId &&
      span.anchor.offset == span.focus.offset) {
    return null;
  }

  final plan = planApplyAttrsToRange(state, span);
  if (plan == null) {
    return null;
  }

  final decision = input.noCoalesce
      ? CoalesceDecision(id: input.id, reusing: false)
      : resolveCoalesce(
          state,
          span,
          input.id,
          deletionSuggestionAttr,
          (record) =>
              record.kind == 'deletion' &&
              record.author == input.author &&
              record.groupId == input.groupId,
        );

  final doc = state.doc;
  final writes = <ResolveWrite>[];
  final steps = planMarkSteps(state, span, input.author);
  var taggedAny = steps.any((m) => !m.remove);
  var changesAny = steps.isNotEmpty;

  // The physical removals (the deleter's own pending insertions) are a
  // deletion: the bookmark rule judges them together (kept content between
  // them breaks the run).
  final parts = <DeletedPart>[];
  var gap = false;
  for (final seg in plan.segments) {
    final items = seg.block.inlineContent?.items;
    if (items == null || seg.rangeStart >= seg.rangeEnd) continue;
    final own = ownInsertionRuns(
        items, seg.rangeStart, seg.rangeEnd, input.author, doc);
    for (final o in own) {
      parts.add(DeletedPart(
        items: items,
        from: o.from,
        to: o.to,
        id: seg.block.id.value,
        afterGap: gap,
      ));
      gap = false;
    }
    if (own.isEmpty && hasContent(items, seg.rangeStart, seg.rangeEnd)) {
      gap = true;
    }
  }
  final removedBookmarks = bookmarksRemovedBy(parts);

  for (final seg in plan.segments) {
    if (seg.rangeStart >= seg.rangeEnd) continue;
    final content = seg.block.inlineContent;
    if (content == null) continue;

    final result = rebuildBlockForDeletion(
      content.items,
      seg.rangeStart,
      seg.rangeEnd,
      decision.id,
      input.author,
      doc,
      removedBookmarks: removedBookmarks,
    );
    if (result.tagged) taggedAny = true;
    if (result.changed) changesAny = true;
    writes.add(ResolveWrite(
      blockId: seg.block.id,
      kind: plan.kind,
      items: mergeAdjacentTextItems(result.items),
      rangeStart: seg.rangeStart,
      rangeEnd: seg.rangeEnd,
      deletionId: decision.id,
      appendJoinEmbed: false, // only used in fragment-replace
    ));
  }

  // The seam: where a suggested replacement goes — the start of the span's
  // text, or where a removed bookmark's start marker just before it was.
  final textStart = clipSpanToText(state, span).anchor;
  final startItems =
      resolveBlock(state, textStart.blockId)?.block.inlineContent?.items ??
          const <InlineItem>[];
  final seamOffset = widenOverBookmarkMarkers(
      startItems, textStart.offset, 'backward', removedBookmarks);

  return MarkDeletionPlan(
    writes: writes,
    steps: steps,
    taggedAny: taggedAny,
    id: decision.id,
    reusing: decision.reusing,
    kind: plan.kind,
    changesAny: changesAny,
    removedBookmarks: removedBookmarks,
    seam: Position(
      blockId: textStart.blockId,
      offset: seamOffset -
          _removedMarkersBefore(startItems, seamOffset, removedBookmarks),
    ),
  );
}

/// The [removed] bookmarks' markers in `items[0, offset)` (units a strike
/// deletes before [offset]).
int _removedMarkersBefore(
    List<InlineItem> items, int offset, Set<String> removed) {
  if (removed.isEmpty) return 0;
  var pos = 0;
  var n = 0;
  for (final it in items) {
    if (pos >= offset) break;
    if (removed.contains(bookmarkIdOf(it))) n++;
    pos += it is TextItem ? it.text.length : 1;
  }
  return n;
}

/// Where a suggested replacement of [span] by [author] inserts its text (the
/// post-strike seam of [planMarkDeletion]); the span's text start when
/// nothing would be struck.
Position suggestedReplacementSeam(State state, Span span, String author) {
  final plan = planMarkDeletion(state, span,
      SuggestionMintInput(id: SuggestionId(''), author: author, createdAt: 0));
  return plan?.seam ?? clipSpanToText(state, span).anchor;
}

/// True iff [attrs] carry a deletion id whose record exists (a live deletion).
bool _hasLiveDeletion(ReadonlyAttrs attrs, TwDoc doc) {
  final raw = attrs[deletionSuggestionAttr];
  return raw is String && doc.suggestions.containsKey(raw);
}

DeletionRebuild rebuildBlockForDeletion(
  List<InlineItem> items,
  int rangeStart,
  int rangeEnd,
  SuggestionId id,
  String author,
  TwDoc doc, {
  Set<String> removedBookmarks = const {},
}) {
  final out = <InlineItem>[];
  var tagged = false;
  var changed = false;
  var cursor = 0;

  for (final item in items) {
    final len = item is TextItem ? item.text.length : 1;
    final itemStart = cursor;
    final itemEnd = cursor + len;
    cursor = itemEnd;

    if (itemEnd <= rangeStart || itemStart >= rangeEnd) {
      out.add(item);
      continue;
    }

    // An embed (length 1, wholly in range here): the deleter's own pending
    // inserted embed (a tracked soft line break) goes for real; any other is
    // kept untagged (embed soft-deletion is not tracked).
    if (item is! TextItem) {
      if (isOwnInsertion(item, author, doc)) {
        changed = true;
      } else {
        out.add(item);
      }
      continue;
    }

    final localStart = (rangeStart - itemStart).clamp(0, len);
    final localEnd = (rangeEnd - itemStart).clamp(0, len);
    final before = item.text.substring(0, localStart);
    final middle = item.text.substring(localStart, localEnd);
    final after = item.text.substring(localEnd);

    if (before.isNotEmpty) {
      out.add(TextItem(text: before, attrs: item.attrs));
    }

    if (isOwnInsertion(item, author, doc)) {
      // The deleter's OWN pending insertion: removed for real (omitted).
      changed = true;
    } else if (_hasLiveDeletion(item.attrs, doc)) {
      // Already suggested for deletion (any author): left untouched.
      out.add(TextItem(text: middle, attrs: item.attrs));
    } else {
      out.add(TextItem(
        text: middle,
        attrs: {...item.attrs, deletionSuggestionAttr: id.value},
      ));
      tagged = true;
      changed = true;
    }

    if (after.isNotEmpty) {
      out.add(TextItem(text: after, attrs: item.attrs));
    }
  }
  final kept = _withoutRemovedBookmarkMarkers(out, removedBookmarks);
  if (kept.length != out.length) changed = true;
  return DeletionRebuild(items: kept, tagged: tagged, changed: changed);
}

bool isOwnInsertionAttrs(
  ReadonlyAttrs attrs,
  String author,
  TwDoc doc,
) {
  final raw = attrs[insertionSuggestionAttr];
  if (raw is! String) return false;
  final record = readSuggestionRecord(doc, SuggestionId(raw));
  return record != null &&
      record.kind == 'insertion' &&
      record.author == author;
}

/// [isOwnInsertionAttrs] for a whole item (a text run or an embed revision).
bool isOwnInsertion(InlineItem item, String author, TwDoc doc) =>
    isOwnInsertionAttrs(item.attrs, author, doc);

bool applyDeletionStrikeInTx(
  TwDoc doc,
  BlockId blockId,
  ResolvedBlockKind kind,
  int rangeStart,
  int rangeEnd,
  SuggestionId id,
  String author,
  Map<String, AttrEqualsFn>? customEquals,
  String opName, {
  Set<String> removedBookmarks = const {},
}) {
  final yBlock = kind == ResolvedBlockKind.embed
      ? doc.getEmbedContentMap(blockId.value)
      : (kind == ResolvedBlockKind.template
          ? doc.getTemplateContentMap(blockId.value)
          : doc.getBlockMap(blockId.value));
  if (yBlock == null) return false;
  final content = yBlock['inlineContent'];
  if (content is! InlineContent) return false;

  final yItems = List<InlineItem>.from(content.items);
  if (rangeStart >= rangeEnd) return false;
  // The range is snapped OUT to grapheme boundaries once (upstream).
  final (start, end) = snapRange(yItems, rangeStart, rangeEnd);
  final tagged = _strikeBlockRange(yItems, start, end, id, author, doc);
  // The removed bookmarks' markers go with the struck text (upstream: one
  // `deleteUnits` with the plan's `removedBookmarks`).
  final kept = _withoutRemovedBookmarkMarkers(yItems, removedBookmarks);

  yBlock['inlineContent'] =
      InlineContent(mergeAdjacentSameAttrsTextItems(kept, customEquals));
  doc.markDirty(blockId.value);
  return tagged;
}

bool _strikeBlockRange(
  List<InlineItem> yItems,
  int start,
  int end,
  SuggestionId id,
  String author,
  TwDoc doc,
) {
  if (start == end) return false;
  var tagged = false;
  var cursor = 0;
  var i = 0;

  while (i < yItems.length) {
    final yItem = yItems[i];
    final itemLen = yItem is TextItem ? yItem.text.length : 1;
    final itemEnd = cursor + itemLen;

    if (itemEnd <= start) {
      cursor = itemEnd;
      i++;
      continue;
    }
    if (cursor >= end) break;
    if (yItem is! TextItem) {
      // An own inserted embed is deleted for real; other embeds stay.
      if (isOwnInsertionAttrs(yItem.attrs, author, doc)) {
        yItems.removeAt(i);
      } else {
        i++;
      }
      cursor = itemEnd;
      continue;
    }

    final existing = yItem.attrs;
    final ownIns = isOwnInsertionAttrs(existing, author, doc);
    // A run already carrying a live deletion (any author) is left untouched.
    if (!ownIns && _hasLiveDeletion(existing, doc)) {
      cursor = itemEnd;
      i++;
      continue;
    }
    final localStart = (start - cursor).clamp(0, itemLen);
    final localEnd = (end - cursor).clamp(0, itemLen);

    if (localStart == 0 && localEnd == itemLen) {
      if (ownIns) {
        yItems.removeAt(i);
        cursor = itemEnd;
      } else {
        if (existing[deletionSuggestionAttr] != id.value) {
          yItems[i] = TextItem(
              text: yItem.text,
              attrs: {...existing, deletionSuggestionAttr: id.value});
        }
        tagged = true;
        cursor = itemEnd;
        i++;
      }
      continue;
    }

    final text = yItem.text;
    final before = text.substring(0, localStart);
    final middle = text.substring(localStart, localEnd);
    final after = text.substring(localEnd);
    final repl = <InlineItem>[];

    if (before.isNotEmpty) {
      repl.add(TextItem(text: before, attrs: existing));
    }
    if (!ownIns) {
      repl.add(TextItem(
          text: middle,
          attrs: {...existing, deletionSuggestionAttr: id.value}));
      tagged = true;
    }
    if (after.isNotEmpty) {
      repl.add(TextItem(text: after, attrs: existing));
    }

    yItems.removeAt(i);
    yItems.insertAll(i, repl);
    i += repl.length;
    cursor = itemEnd;
  }
  return tagged;
}

List<InlineItem> mergeAdjacentSameAttrsTextItems(List<InlineItem> items,
    [Map<String, AttrEqualsFn>? customEquals]) {
  // simple version since dart doesn't have Yjs CRDT in-place mutation needs
  final out = <InlineItem>[];
  for (final item in items) {
    if (out.isNotEmpty && out.last is TextItem && item is TextItem) {
      final prev = out.last as TextItem;
      if (attrsEqual(prev.attrs, item.attrs, customEquals: customEquals)) {
        out.removeLast();
        out.add(TextItem(text: prev.text + item.text, attrs: prev.attrs));
        continue;
      }
    }
    out.add(item);
  }
  return out;
}

bool attrsEqualWithRegistry(
    ReadonlyAttrs a, ReadonlyAttrs b, Map<String, AttrEqualsFn>? customEquals) {
  if (customEquals != null) {
    // Ideally use registry.equals, but fallback to attrsEqual
  }
  return attrsEqual(a, b);
}
