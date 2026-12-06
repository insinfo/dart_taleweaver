/// Suggestion insert operations.
library;

import '../../attrs.dart';
import '../../block_position.dart';
import '../../block_schema.dart';
import '../../inline_content.dart';
import '../../state.dart';
import '../../suggestions.dart';
import '../../span_iteration.dart' show clipSpanToText;

import '../insert_text.dart'; // need to import planInsertText, insertTextInTx etc
import 'mark.dart';
import 'utils.dart';

OperationResult mintInsertion(
  State state,
  Position position,
  String text,
  ReadonlyAttrs attrs,
  SuggestionMintInput input,
) {
  if (text.isEmpty) {
    return OperationResult(state: state, dirtyIds: {});
  }

  final decision = input.noCoalesce
      ? CoalesceDecision(id: input.id, reusing: false)
      : resolveCoalesce(
          state,
          createSpan(position, position),
          input.id,
          insertionSuggestionAttr,
          (record) =>
              record.kind == 'insertion' &&
              record.author == input.author &&
              record.groupId == input.groupId,
        );

  final insertAttrs = {...attrs, insertionSuggestionAttr: decision.id.value};
  final plan = planInsertText(state, position, text, insertAttrs);

  return applyOperation(state, (doc) {
    insertTextInTx(doc, plan);
    if (!decision.reusing) {
      writeSuggestionRecordInTx(
          doc,
          SuggestionRecord(
            id: decision.id,
            kind: 'insertion',
            author: input.author,
            createdAt: input.createdAt,
            order: input.order ?? nextSuggestionOrder(),
            groupId: input.groupId,
            metadata: input.metadata,
          ));
    }
  });
}

/// Insert a tracked soft line break (`hard-break` embed) tagged with
/// `insertionSuggestionId`.
OperationResult mintLineBreak(
  State state,
  Position position,
  SuggestionMintInput input,
) {
  final resolved = resolveBlock(state, position.blockId);
  if (resolved == null) {
    throw StateError('mintLineBreak: block "${position.blockId}" not found');
  }
  final block = resolved.block;
  if (block.inlineContent == null) {
    throw StateError(
        'mintLineBreak: block "${position.blockId}" is not a leaf');
  }
  final totalLen = inlineContentLength(block.inlineContent!);
  if (position.offset < 0 || position.offset > totalLen) {
    throw RangeError('mintLineBreak: offset out of range');
  }

  final decision = input.noCoalesce
      ? CoalesceDecision(id: input.id, reusing: false)
      : resolveCoalesce(
          state,
          createSpan(position, position),
          input.id,
          insertionSuggestionAttr,
          (record) =>
              record.kind == 'insertion' &&
              record.author == input.author &&
              record.groupId == input.groupId,
        );

  final embed = EmbedItem(
    embedType: hardBreakEmbedType,
    attrs: {insertionSuggestionAttr: decision.id.value},
    properties: const {},
  );

  return applyOperation(state, (doc) {
    final map = resolved.kind == ResolvedBlockKind.embed
        ? doc.getEmbedContentMap(position.blockId.value)
        : (resolved.kind == ResolvedBlockKind.template
            ? doc.getTemplateContentMap(position.blockId.value)
            : doc.getBlockMap(position.blockId.value));
    if (map != null) {
      final content = map[BlockFields.inlineContent] as InlineContent? ??
          InlineContent.empty;
      final (left, right) =
          splitInlineContentAtOffset(content, position.offset);
      map[BlockFields.inlineContent] =
          InlineContent(mergeAdjacentTextItems([...left, embed, ...right]));
      doc.markDirty(position.blockId.value);
    }
    if (!decision.reusing) {
      writeSuggestionRecordInTx(
        doc,
        SuggestionRecord(
          id: decision.id,
          kind: 'insertion',
          author: input.author,
          createdAt: input.createdAt,
          order: input.order ?? nextSuggestionOrder(),
          groupId: input.groupId,
          metadata: input.metadata,
        ),
      );
    }
  });
}

class ReplaceSuggestionInput {
  final SuggestionId deletionId;
  final SuggestionId insertionId;
  final String author;
  final int createdAt;

  const ReplaceSuggestionInput({
    required this.deletionId,
    required this.insertionId,
    required this.author,
    required this.createdAt,
  });
}

OperationResult replaceWithSuggestion(State state, Span span, String text,
    ReadonlyAttrs attrs, ReplaceSuggestionInput input,
    [Map<String, AttrEqualsFn>? customEquals]) {
  if (text.isEmpty) {
    return markDeletion(
        state,
        span,
        SuggestionMintInput(
          id: input.deletionId,
          author: input.author,
          createdAt: input.createdAt,
        ),
        customEquals);
  }

  if (span.anchor.blockId == span.focus.blockId &&
      span.anchor.offset == span.focus.offset) {
    return mintInsertion(
        state,
        span.anchor,
        text,
        attrs,
        SuggestionMintInput(
          id: input.insertionId,
          author: input.author,
          createdAt: input.createdAt,
        ));
  }

  final delPlan = planMarkDeletion(
      state,
      span,
      SuggestionMintInput(
        id: input.deletionId,
        author: input.author,
        createdAt: input.createdAt,
      ));

  // TS: the insert lands in the span's TEXT (a span starting on an object
  // inserts at the first text position after it).
  final start = clipSpanToText(state, span).anchor;
  if (delPlan == null) {
    return mintInsertion(
        state,
        start,
        text,
        attrs,
        SuggestionMintInput(
          id: input.insertionId,
          author: input.author,
          createdAt: input.createdAt,
        ));
  }

  final decisionIns = resolveCoalesce(
    state,
    createSpan(start, start),
    input.insertionId,
    insertionSuggestionAttr,
    (record) => record.kind == 'insertion' && record.author == input.author,
  );

  final insertAttrs = {...attrs, insertionSuggestionAttr: decisionIns.id.value};

  final startWrite =
      delPlan.writes.where((w) => w.blockId == start.blockId).firstOrNull;
  final insertPlan = startWrite != null
      ? planInsertTextFullReplace(
          start.blockId,
          delPlan.kind,
          startWrite.items,
          start.offset,
          text,
          insertAttrs,
          customEquals: customEquals,
        )
      : planInsertText(state, start, text, insertAttrs,
          customEquals: customEquals);

  final applied = applyOperation(state, (d) {
    for (final write in delPlan.writes) {
      if (startWrite != null && write.blockId == start.blockId) continue;
      applyDeletionStrikeInTx(
        d,
        write.blockId,
        delPlan.kind,
        write.rangeStart,
        write.rangeEnd,
        delPlan.id,
        input.author,
        customEquals,
        'replaceWithSuggestion',
      );
    }

    if (startWrite != null) {
      applyDeletionStrikeInTx(
        d,
        startWrite.blockId,
        delPlan.kind,
        startWrite.rangeStart,
        startWrite.rangeEnd,
        delPlan.id,
        input.author,
        customEquals,
        'replaceWithSuggestion',
      );
    }

    insertTextInTx(d, insertPlan);
    // The ¶s inside the struck span, keyed AFTER the insert at the seam (an
    // own-insertion ¶ removal merges the next paragraph into the start block).
    applyMarkStepKeysInTx(d, delPlan.steps, delPlan.id);

    if (delPlan.taggedAny && !delPlan.reusing) {
      writeSuggestionRecordInTx(
          d,
          SuggestionRecord(
            id: delPlan.id,
            kind: 'deletion',
            author: input.author,
            createdAt: input.createdAt,
          ));
    }

    if (!decisionIns.reusing) {
      writeSuggestionRecordInTx(
          d,
          SuggestionRecord(
            id: decisionIns.id,
            kind: 'insertion',
            author: input.author,
            createdAt: input.createdAt,
          ));
    }
  });
  return applyMarkStepRemovals(applied, delPlan.steps,
      customEquals: customEquals);
}
