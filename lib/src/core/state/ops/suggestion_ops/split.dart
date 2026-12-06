/// Suggestion split operations.
library;

import '../../attrs.dart';
import '../../block_id.dart';
import '../../block_position.dart';
import '../../bookmarks.dart';
import '../../break_suggestions.dart';
import '../../break_tags.dart';
import '../../inline_content.dart';
import '../../span_iteration.dart' show clipSpanToText;
import '../../state.dart';
import '../../suggestions.dart';

import 'fragment.dart' show snapSpanOut;
import 'insert.dart'; // for ReplaceSuggestionInput
import 'mark.dart';
import '../split_block.dart'; // needs planSplitBlockAtPosition, splitBlockAtPositionInTx, splitWithSuggestion

OperationResult splitWithSuggestionOverSelection(
    State state, Span span, IdAllocator allocator, ReplaceSuggestionInput input,
    [Map<String, dynamic>? newBlockInit,
    Map<String, AttrEqualsFn>? customEquals]) {
  // Snapped ONCE: the strike, the split offset and the split tag share one
  // cut. The split lands in the span's TEXT (`clipSpanToText`).
  final rawSpan = span;
  span = snapSpanOut(state, rawSpan);
  final text = snapSpanOut(state, clipSpanToText(state, rawSpan));
  final start = text.anchor;
  final end = text.focus;
  final blockB = start.blockId;

  final delPlan = planMarkDeletion(
      state,
      span,
      SuggestionMintInput(
        id: input.deletionId,
        author: input.author,
        createdAt: input.createdAt,
        order: input.order,
      ));

  if (delPlan == null) {
    return splitWithSuggestion(
        state,
        start,
        allocator,
        SuggestionMintInput(
          id: input.insertionId,
          author: input.author,
          createdAt: input.createdAt,
          order: input.order,
        ),
        newBlockInit);
  }

  final resolvedB = resolveBlock(state, blockB);
  if (resolvedB == null || resolvedB.block.inlineContent == null) {
    throw StateError(
        'splitWithSuggestionOverSelection: block "$blockB" not found or not a leaf');
  }

  final bWrite = delPlan.writes.where((w) => w.blockId == blockB).firstOrNull;
  final bItems =
      bWrite != null ? bWrite.items : resolvedB.block.inlineContent!.items;

  final preItems = resolvedB.block.inlineContent!.items;
  final preLen = inlineContentLength(resolvedB.block.inlineContent!);
  // The clean suffix after the span, in post-strike units: a removed
  // bookmark's end marker just after the span goes with the struck text.
  var tailLen = preLen - end.offset;
  if (delPlan.removedBookmarks.isNotEmpty) {
    var pos = 0;
    for (final it in preItems) {
      if (pos >= end.offset &&
          delPlan.removedBookmarks.contains(bookmarkIdOf(it))) {
        tailLen--;
      }
      pos += it is TextItem ? it.text.length : 1;
    }
  }
  final postLen = inlineContentLength(InlineContent(bItems));
  final splitOffset = postLen - tailLen;

  final splitPlan = planSplitBlockAtPosition(
    state,
    Position(blockId: blockB, offset: splitOffset),
    allocator,
    newType: newBlockInit?['type'] as String?,
    newAttrs: newBlockInit?['attrs'] as Map<String, dynamic>?,
    initAtAnyOffset: newBlockInit?['initAtAnyOffset'] == true,
  );

  return applyOperation(state, (doc) {
    for (final w in delPlan.writes) {
      applyDeletionStrikeInTx(
        doc,
        w.blockId,
        delPlan.kind,
        w.rangeStart,
        w.rangeEnd,
        delPlan.id,
        input.author,
        customEquals,
        'splitWithSuggestionOverSelection',
        removedBookmarks: delPlan.removedBookmarks,
      );
    }

    // The REAL structural split; then key the new ¶ — the new HEAD's, which
    // keeps the struck selection before the cut (B keeps the clean suffix and
    // its own ¶) — as the suggested split.
    splitBlockAtPositionInTx(doc, splitPlan);
    writeBreakTagInTx(
        doc, splitPlan.newBlockId, insertionTagKey, input.insertionId);

    if (delPlan.taggedAny && !delPlan.reusing) {
      writeSuggestionRecordInTx(
          doc,
          SuggestionRecord(
            id: delPlan.id,
            kind: 'deletion',
            author: input.author,
            createdAt: input.createdAt,
            order: input.order,
          ));
    }

    writeSuggestionRecordInTx(
        doc,
        SuggestionRecord(
          id: input.insertionId,
          kind: 'insertion',
          author: input.author,
          createdAt: input.createdAt,
          order: input.order ?? nextSuggestionOrder(),
        ));
  });
}
