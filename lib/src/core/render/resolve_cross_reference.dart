/// Resolve cross reference.
///
/// Port of `render/resolve-cross-reference.ts`.
library;

import '../numbering/types.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/bookmarks.dart';
import '../state/extract_text.dart';
import '../state/inline_content.dart';
import '../state/page_field.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import '../styles/format_counter.dart';

const String brokenCrossReferenceText = 'Error! Reference source not found.';

class CrossReferenceProps {
  final BlockId? targetId;
  final String? bookmarkId;
  final BookmarkRange? range;
  final String refMode; // "number" | "text" | "page"

  /// Counter style of a `"page"`-mode reference (`decimal`, `lower-roman`,
  /// ...). Ignored by the `number`/`text` modes; an unknown style falls back to
  /// decimal, matching the page-field contract.
  final String numberStyle;

  const CrossReferenceProps({
    this.targetId,
    this.bookmarkId,
    this.range,
    required this.refMode,
    this.numberStyle = 'decimal',
  });
}

String _formatPage(int? page, String numberStyle) {
  if (page == null) return brokenCrossReferenceText;
  return formatCounter(
      page + 1, isPageFieldNumberStyle(numberStyle) ? numberStyle : 'decimal');
}

String resolveCrossReference(
  State state,
  Map<BlockId, CounterValue> numbering,
  CrossReferenceProps props, {
  SuggestionView view = SuggestionView.suggesting,
  Map<BlockId, int>? pageNumbers,
  Map<String, BookmarkRange>? bookmarks,
}) {
  final refMode = props.refMode;

  // Prefer explicit BookmarkRange or bookmarkId (Word bookmark model).
  BookmarkRange? range = props.range;
  if (range == null && props.bookmarkId != null) {
    final map = bookmarks ?? collectBookmarks(state);
    range = map[props.bookmarkId!];
    if (range == null) {
      // Fallback to targetId only if explicitly provided alongside bookmarkId.
      if (props.targetId == null) return brokenCrossReferenceText;
    }
  }

  if (range != null) {
    if (refMode == 'number') {
      final counter = numbering[range.start.blockId];
      return counter == null ? brokenCrossReferenceText : counter.formatted;
    }
    if (refMode == 'page') {
      return _formatPage(pageNumbers?[range.start.blockId], props.numberStyle);
    }
    // refMode == 'text'
    if (range.start.blockId == range.end.blockId &&
        range.start.offset >= range.end.offset) {
      return '';
    }
    return extractText(
      state,
      createSpan(range.start, range.end),
      captionEmbedSerializer,
      view,
    );
  }

  // Legacy targetId fallback.
  final targetId = props.targetId;
  if (targetId == null) return brokenCrossReferenceText;

  if (refMode == 'number') {
    final counter = numbering[targetId];
    return counter == null ? brokenCrossReferenceText : counter.formatted;
  }

  if (refMode == 'page') {
    return _formatPage(pageNumbers?[targetId], props.numberStyle);
  }

  // refMode == "text".
  final block = getBlock(state, targetId);
  if (block == null || block.inlineContent == null) {
    return brokenCrossReferenceText;
  }

  final length = inlineContentLength(block.inlineContent!);
  if (length == 0) return '';

  final span =
      createSpan(createPosition(targetId, 0), createPosition(targetId, length));
  return extractText(state, span, captionEmbedSerializer, view);
}
