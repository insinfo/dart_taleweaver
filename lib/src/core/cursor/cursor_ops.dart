/// Cursor movement and marker-skipping helpers.
///
/// Port of `cursor/cursor-ops.ts`.
library;

import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/block_traversal.dart';
import '../state/embed_markers.dart';
import '../state/inline_content.dart';
import '../state/state.dart';
import 'grapheme_utils.dart';

bool _isMarkerItem(InlineItem item) =>
    item is EmbedItem && isStructuralMarkerEmbedType(item.embedType);

int _offsetAfterMarkers(InlineContent content, int offset) {
  final located = findItemAtOffset(content, offset);
  if (located.withinItem != 0) return offset;
  var at = offset;
  for (var i = located.itemIndex;
      i < content.items.length && _isMarkerItem(content.items[i]);
      i++) {
    at++;
  }
  return at;
}

int _offsetBeforeMarkers(InlineContent content, int offset) {
  final located = findItemAtOffset(content, offset);
  if (located.withinItem != 0) return offset;
  var at = offset;
  for (var i = located.itemIndex - 1;
      i >= 0 && _isMarkerItem(content.items[i]);
      i--) {
    at--;
  }
  return at;
}

/// Caret-affinity normalization: [position] moved past every structural marker
/// adjacent on its right.
Position caretAfterMarkers(Document document, Position position) {
  final content = resolveBlock(document, position.blockId)?.block.inlineContent;
  if (content == null) return position;
  final at = _offsetAfterMarkers(content, position.offset);
  return at == position.offset
      ? position
      : Position(blockId: position.blockId, offset: at);
}

/// [position] moved back before every structural marker adjacent on its left.
Position caretBeforeMarkers(Document document, Position position) {
  final content = resolveBlock(document, position.blockId)?.block.inlineContent;
  if (content == null) return position;
  final at = _offsetBeforeMarkers(content, position.offset);
  return at == position.offset
      ? position
      : Position(blockId: position.blockId, offset: at);
}

/// Finds the next leaf block that owns inline content, skipping structural
/// containers in document order (across all three trees via [resolveBlock]).
BlockId? findNextContentBlock(State state, BlockId id) {
  var next = resolveBlock(state, id)?.block;
  while (next != null) {
    next = nextBlockInDocOrder(state, next);
    if (next?.inlineContent != null) return next?.id;
  }
  return null;
}

/// Finds the previous leaf block that owns inline content, skipping structural
/// containers in document order (across all three trees via [resolveBlock]).
BlockId? findPrevContentBlock(State state, BlockId id) {
  var previous = resolveBlock(state, id)?.block;
  while (previous != null) {
    previous = prevBlockInDocOrder(state, previous);
    if (previous?.inlineContent != null) return previous?.id;
  }
  return null;
}

int _advanceForward(InlineContent content, int offset, {required bool word}) {
  final located = findItemAtOffset(content, offset);
  if (located.itemIndex >= content.items.length) return offset;
  final item = content.items[located.itemIndex];
  if (item is! TextItem) return offset + 1;
  final boundary = word
      ? nextWordBoundary(item.text, located.withinItem)
      : nextGraphemeBoundary(item.text, located.withinItem);
  return offset +
      (boundary > located.withinItem ? boundary - located.withinItem : 1);
}

int _advanceBackward(InlineContent content, int offset, {required bool word}) {
  final located = findItemAtOffset(content, offset);
  if (located.withinItem > 0 && located.itemIndex < content.items.length) {
    final item = content.items[located.itemIndex];
    if (item is TextItem) {
      final boundary = word
          ? prevWordBoundary(item.text, located.withinItem)
          : prevGraphemeBoundary(item.text, located.withinItem);
      return offset - (located.withinItem - boundary);
    }
    return offset - 1;
  }
  if (located.itemIndex == 0) return offset;
  final previous = content.items[located.itemIndex - 1];
  if (previous is! TextItem) return offset - 1;
  final boundary = word
      ? prevWordBoundary(previous.text, previous.text.length)
      : prevGraphemeBoundary(previous.text, previous.text.length);
  return offset - (previous.text.length - boundary);
}

Position moveByCharacter(State state, Position position, String direction) {
  final block = resolveBlock(state, position.blockId)?.block;
  if (block == null) return position;
  final content = block.inlineContent ?? InlineContent.empty;
  final total = inlineContentLength(content);
  if (direction == 'forward') {
    final from = _offsetAfterMarkers(content, position.offset);
    if (from >= total) {
      final next = findNextContentBlock(state, position.blockId);
      return next == null
          ? position
          : caretAfterMarkers(state, Position(blockId: next, offset: 0));
    }
    return Position(
      blockId: position.blockId,
      offset: _offsetAfterMarkers(
          content, _advanceForward(content, from, word: false)),
    );
  }
  final from = _offsetBeforeMarkers(content, position.offset);
  if (from <= 0) {
    final previous = findPrevContentBlock(state, position.blockId);
    if (previous == null) return position;
    final previousBlock = resolveBlock(state, previous)?.block;
    if (previousBlock == null) return position;
    return Position(
      blockId: previous,
      offset: inlineContentLength(
          previousBlock.inlineContent ?? InlineContent.empty),
    );
  }
  return Position(
    blockId: position.blockId,
    offset: _advanceBackward(content, from, word: false),
  );
}

Position moveByWord(State state, Position position, String direction) {
  final block = resolveBlock(state, position.blockId)?.block;
  if (block == null) return position;
  final content = block.inlineContent ?? InlineContent.empty;
  final total = inlineContentLength(content);
  if (direction == 'forward') {
    final from = _offsetAfterMarkers(content, position.offset);
    if (from >= total) {
      final next = findNextContentBlock(state, position.blockId);
      return next == null
          ? position
          : caretAfterMarkers(state, Position(blockId: next, offset: 0));
    }
    return Position(
      blockId: position.blockId,
      offset: _offsetAfterMarkers(
          content, _advanceForward(content, from, word: true)),
    );
  }
  final from = _offsetBeforeMarkers(content, position.offset);
  if (from <= 0) {
    final previous = findPrevContentBlock(state, position.blockId);
    if (previous == null) return position;
    final previousBlock = resolveBlock(state, previous)?.block;
    if (previousBlock == null) return position;
    final previousContent = previousBlock.inlineContent ?? InlineContent.empty;
    var base = 0;
    var lastWordStart = 0;
    var foundWord = false;
    for (final item in previousContent.items) {
      if (item is TextItem) {
        for (final segment in iterateWordSegments(item.text)) {
          if (segment.isWordLike) {
            lastWordStart = base + segment.start;
            foundWord = true;
          }
        }
        base += item.text.length;
      } else {
        base++;
      }
    }
    return Position(
        blockId: previous, offset: foundWord ? lastWordStart : base);
  }
  return Position(
    blockId: position.blockId,
    offset: _advanceBackward(content, from, word: true),
  );
}

Span selectWord(State state, Position position) {
  final block = resolveBlock(state, position.blockId)?.block;
  if (block == null || block.inlineContent == null) {
    return Span(anchor: position, focus: position);
  }
  final content = block.inlineContent!;
  final located = findItemAtOffset(content, position.offset);
  if (located.itemIndex >= content.items.length ||
      content.items[located.itemIndex] is! TextItem) {
    return Span(anchor: position, focus: position);
  }
  final item = content.items[located.itemIndex] as TextItem;
  var itemStart = 0;
  for (var i = 0; i < located.itemIndex; i++) {
    itemStart += content.items[i] is TextItem
        ? (content.items[i] as TextItem).text.length
        : 1;
  }
  ({int start, int end})? word;
  ({int start, int end})? previous;
  ({int start, int end})? next;
  for (final segment in iterateWordSegments(item.text)) {
    if (!segment.isWordLike) continue;
    if (segment.start <= located.withinItem &&
        segment.end >= located.withinItem) {
      word = (start: segment.start, end: segment.end);
      break;
    }
    if (segment.end <= located.withinItem) {
      previous = (start: segment.start, end: segment.end);
    }
    if (segment.start > located.withinItem && next == null) {
      next = (start: segment.start, end: segment.end);
    }
  }
  word ??= previous ?? next;
  if (word == null) return Span(anchor: position, focus: position);
  return Span(
    anchor: Position(blockId: position.blockId, offset: itemStart + word.start),
    focus: Position(blockId: position.blockId, offset: itemStart + word.end),
  );
}

Span expandSelection(State state, Span span, String direction) => Span(
      anchor: span.anchor,
      focus: moveByCharacter(state, span.focus, direction),
    );
