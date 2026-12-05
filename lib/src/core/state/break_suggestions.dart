/// Tracked paragraph / section break suggestions (read model & helpers).
///
/// Port of `break-suggestions.ts`.
library;

import 'block.dart';
import 'block_id.dart';
import 'block_position.dart';
import 'block_schema.dart';
import 'break_tags.dart';
import 'inline_content.dart';
import 'paragraph_neighbour.dart';
import 'span_iteration.dart';
import 'state.dart';
import 'suggestions.dart';
import 'tw_doc.dart';

/// What a tracked ¶ shows: a paragraph mark or section-end item, inserted and/or deleted.
enum BoundaryMarkKind {
  split,
  join,
  splitAndJoin,
  sectionJoin,
  sectionInsert,
  sectionInsertAndSectionJoin,
}

/// One drawn tracked ¶: its kind + the visible suggestion ids naming it (insertion first).
class BoundaryMark {
  final BoundaryMarkKind kind;
  final List<SuggestionId> suggestionIds;

  const BoundaryMark({required this.kind, required this.suggestionIds});
}

bool _isLive(TwDoc doc, SuggestionId? id) =>
    id != null && doc.suggestions.containsKey(id.value);

/// The tracked ¶ at the END of text block [blockId], or null when none is live.
BoundaryMark? endMarkOf(Document document, BlockId blockId) {
  final b = resolveBlock(document, blockId)?.block;
  if (b == null || b.inlineContent == null) return null;
  final tags = b.breakSuggestion;
  if (tags == null) return null;
  final ins = _isLive(document.doc, tags.insertionId) ? tags.insertionId : null;
  final del = _isLive(document.doc, tags.deletionId) ? tags.deletionId : null;
  if (ins == null && del == null) return null;

  final section = blockAfter(document, b)?.sectionBreak != null;
  final BoundaryMarkKind kind;
  if (ins != null && del != null) {
    kind = section
        ? BoundaryMarkKind.sectionInsertAndSectionJoin
        : BoundaryMarkKind.splitAndJoin;
  } else if (ins != null) {
    kind = section ? BoundaryMarkKind.sectionInsert : BoundaryMarkKind.split;
  } else {
    kind = section ? BoundaryMarkKind.sectionJoin : BoundaryMarkKind.join;
  }

  return BoundaryMark(
    kind: kind,
    suggestionIds: List.unmodifiable([
      if (ins != null) ins,
      if (del != null) del,
    ]),
  );
}

/// True iff text blocks [left] | [right] read as ONE paragraph in [view].
bool boundaryMergesInView(
  Document document,
  Block left,
  Block right,
  SuggestionView view,
) {
  if (view == SuggestionView.suggesting ||
      left.inlineContent == null ||
      right.inlineContent == null) {
    return false;
  }
  final id = view == SuggestionView.finalView
      ? left.breakSuggestion?.deletionId
      : left.breakSuggestion?.insertionId;
  return _isLive(document.doc, id) &&
      blockAfter(document, left)?.block.id == right.id;
}

/// One `[start, end)` range contribution of a ¶ key.
class BoundaryRangePart {
  final SuggestionId id;
  final Position start;
  final Position end;

  const BoundaryRangePart({
    required this.id,
    required this.start,
    required this.end,
  });
}

/// The range parts of text block [b]'s keyed ¶.
List<BoundaryRangePart> boundaryRangeParts(Document document, Block b) {
  final tags = b.breakSuggestion;
  if (b.inlineContent == null || tags == null) return const [];
  final start = Position(
    blockId: b.id,
    offset: inlineContentLength(b.inlineContent!),
  );
  final next = blockAfter(document, b)?.block;
  final end = next != null && next.inlineContent != null
      ? Position(blockId: next.id, offset: 0)
      : start;
  return [
    if (tags.insertionId != null)
      BoundaryRangePart(id: tags.insertionId!, start: start, end: end),
    if (tags.deletionId != null)
      BoundaryRangePart(id: tags.deletionId!, start: start, end: end),
  ];
}

/// What a suggested deletion by `author` does to a ¶.
enum MarkDeletion { remove, keep, key }

/// The suggested-deletion rule for ¶[b].
MarkDeletion markDeletionOf(Document document, Block b, String author) {
  final ins = b.breakSuggestion?.insertionId;
  if (_isLive(document.doc, ins) &&
      readSuggestionRecord(document.doc, ins!)?.author == author) {
    return MarkDeletion.remove;
  }
  return _isLive(document.doc, b.breakSuggestion?.deletionId)
      ? MarkDeletion.keep
      : MarkDeletion.key;
}

bool _liveOutside(List<InlineItem> items, int from, int to) {
  var pos = 0;
  for (final it in items) {
    final len = it is TextItem ? it.text.length : 1;
    final outside = pos < from || pos + len > to;
    if (outside && it.attrs[deletionSuggestionAttr] is! String) return true;
    pos += len;
  }
  return false;
}

/// True iff accepting a suggested deletion of ¶[b] would delete it on the
/// "final" projection: false at a flow's last ¶; true when a text paragraph
/// follows; before an object, true only when the paragraph ¶[b] would leave
/// is empty and does not follow an object.
bool markDeletableInFinal(Document document, Block b) {
  final after = blockAfter(document, b)?.block;
  if (after == null) return false;
  if (after.inlineContent != null) return true;
  Block? cur = b;
  while (cur != null) {
    if (cur.inlineContent == null ||
        _liveOutside(cur.inlineContent!.items, 0, 0)) {
      return false;
    }
    final prevId = cur.prevSiblingId;
    if (prevId == null) return true;
    final prev = resolveBlock(document, prevId)?.block;
    if (prev == null) return true;
    if (prev.inlineContent == null) return false;
    if (!_isLive(document.doc, prev.breakSuggestion?.deletionId)) return true;
    cur = prev;
  }
  return true;
}

/// The ¶s a suggested deletion over [span] acts on, in document order: the ¶
/// of every text block in the span except the last segment's (a span ending
/// at (Q, 0) covers ¶ of Q's predecessor), MINUS each ¶ the deletion would
/// keep if accepted — the invariant-I check run on the "final" projection,
/// where struck content and earlier keyed ¶s count as deleted:
/// - the flow's last ¶ (no unit after it) is skipped (I2);
/// - a ¶ followed by an object is skipped when the paragraph it would leave
///   (its surviving content, merged with earlier keyed ¶s' runs) is non-empty
///   or follows an object (I1).
///
/// Port of `paragraphMarksInSpan` (`break-suggestions.ts`).
List<Block> paragraphMarksInSpan(Document document, Span span) {
  final segs = iterateSpan(document, span).toList();
  final out = <Block>[];
  var runLive = false;
  var runAfterObject = false;
  var runOpen = false;
  for (var i = 0; i < segs.length; i++) {
    final seg = segs[i];
    final b = seg.block;
    if (b.inlineContent == null) {
      runOpen = false;
      continue;
    }
    if (!runOpen) {
      final prevId = b.prevSiblingId;
      final prev =
          prevId == null ? null : resolveBlock(document, prevId)?.block;
      runAfterObject = prev != null && prev.inlineContent == null;
      runLive = false;
      runOpen = true;
    }
    runLive = runLive ||
        _liveOutside(b.inlineContent!.items, seg.rangeStart, seg.rangeEnd);
    if (i == segs.length - 1) continue;
    final after = blockAfter(document, b)?.block;
    final deletable = after != null &&
        (after.inlineContent != null || (!runLive && !runAfterObject));
    if (deletable) {
      out.add(b);
    } else {
      runOpen = false;
    }
  }
  return out;
}

/// Write a single break suggestion tag (`insertionTagKey` or `deletionTagKey`)
/// on [blockId] inside an open transaction.
void writeBreakTagInTx(
  TwDoc doc,
  BlockId blockId,
  String key,
  SuggestionId suggestionId,
) {
  if (key == insertionTagKey) {
    setBreakSuggestionTagInTx(doc, blockId, insertionId: suggestionId);
  } else if (key == deletionTagKey) {
    setBreakSuggestionTagInTx(doc, blockId, deletionId: suggestionId);
  } else {
    throw ArgumentError.value(key, 'key', 'Unknown break tag key');
  }
}

/// Set or clear a break suggestion tag on [blockId] inside an open transaction.
void setBreakSuggestionTagInTx(
  TwDoc doc,
  BlockId blockId, {
  SuggestionId? insertionId,
  SuggestionId? deletionId,
  bool clearInsertion = false,
  bool clearDeletion = false,
}) {
  final map = doc.getBlockMap(blockId.value) ??
      doc.getEmbedContentMap(blockId.value) ??
      doc.getTemplateContentMap(blockId.value);
  if (map == null) return;
  final existing = breakSuggestionFromMap(map);
  final nextIns =
      clearInsertion ? null : (insertionId ?? existing?.insertionId);
  final nextDel = clearDeletion ? null : (deletionId ?? existing?.deletionId);
  map.remove(insertionTagKey);
  map.remove(deletionTagKey);
  if (nextIns == null && nextDel == null) {
    map.remove(BlockFields.breakSuggestion);
  } else {
    map[BlockFields.breakSuggestion] = BreakSuggestion(
      insertionId: nextIns,
      deletionId: nextDel,
    );
  }
  doc.markDirty(blockId.value);
}

/// Make [survivor]'s ¶ keys those of [source]'s ¶ (raw block maps, inside an
/// open transaction): used when ¶survivor is deleted by a merge and the joined
/// paragraph ends with ¶source. Clears [survivor]'s keys when [source] has none.
void takeBreakSuggestionOf(
  Map<String, dynamic> survivor,
  Map<String, dynamic> source,
) {
  final moved = breakSuggestionFromMap(source);
  survivor.remove(insertionTagKey);
  survivor.remove(deletionTagKey);
  if (moved == null) {
    survivor.remove(BlockFields.breakSuggestion);
  } else {
    survivor[BlockFields.breakSuggestion] = moved;
  }
}
