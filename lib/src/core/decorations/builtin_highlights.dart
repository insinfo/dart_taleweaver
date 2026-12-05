/// Built-in highlights (find matches, comments, suggestions) expressed as
/// ordinary [InlineDecoration]s.
///
/// Port of `decorations/builtin-highlights.ts`.
library;

import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/comments.dart';
import '../state/find_matches.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'decorations.dart';

/// Inactive / active find-match fills (Google Docs yellow / orange).
const String findHighlightFill = 'rgba(255, 213, 0, 0.40)';
const String activeFindHighlightFill = 'rgba(255, 138, 0, 0.55)';

/// Inactive / active comment fills (soft / deeper amber).
const String commentHighlightFill = 'rgba(255, 199, 110, 0.35)';
const String activeCommentHighlightFill = 'rgba(255, 167, 38, 0.55)';

/// Inactive / active suggestion fills (soft / deeper teal).
const String suggestionHighlightFill = 'rgba(45, 178, 168, 0.30)';
const String activeSuggestionHighlightFill = 'rgba(20, 150, 140, 0.50)';

class CommentHighlight {
  final CommentId commentId;
  final bool active;

  const CommentHighlight({required this.commentId, this.active = false});
}

class SuggestionHighlight {
  final SuggestionId suggestionId;
  final bool active;

  const SuggestionHighlight({required this.suggestionId, this.active = false});
}

/// Stable decoration id per find match occurrence.
String findDecorationId(TextMatch match) =>
    'tw-find:${match.blockId.value}:${match.start}';

/// Convert [matches] to inline decorations; [activeIndex] is emphasized.
List<InlineDecoration> findHighlightDecorations(
  List<TextMatch> matches,
  int activeIndex, {
  Set<BlockId>? onlyBlocks,
}) {
  final out = <InlineDecoration>[];
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    if (onlyBlocks != null && !onlyBlocks.contains(m.blockId)) continue;
    final active = i == activeIndex;
    out.add(InlineDecoration(
      id: findDecorationId(m),
      from: Position(blockId: m.blockId, offset: m.start),
      to: Position(blockId: m.blockId, offset: m.end),
      cssClass: active ? 'tw-find tw-find-active' : 'tw-find',
      style: DecorationStyle(
        backgroundColor: active ? activeFindHighlightFill : findHighlightFill,
      ),
      data: const {'kind': 'find'},
    ));
  }
  return out;
}

/// Resolve comment highlights from live document state into inline decorations.
List<InlineDecoration> commentHighlightDecorations(
  Document document,
  List<CommentHighlight> highlights,
) {
  if (highlights.isEmpty) return const [];
  final index = buildCommentRangeIndex(document);
  final out = <InlineDecoration>[];
  for (final h in highlights) {
    final range = index[h.commentId];
    if (range == null || range.orphaned) continue;
    out.add(InlineDecoration(
      id: 'tw-comment:${h.commentId.value}',
      from: range.start,
      to: range.end,
      inclusiveEnd: true,
      cssClass: h.active ? 'tw-comment tw-comment-active' : 'tw-comment',
      style: DecorationStyle(
        backgroundColor:
            h.active ? activeCommentHighlightFill : commentHighlightFill,
      ),
      data: {'kind': 'comment', 'commentId': h.commentId.value},
    ));
  }
  return out;
}

/// Resolve pending suggestion highlights from live document state.
List<InlineDecoration> suggestionHighlightDecorations(
  Document document,
  List<SuggestionHighlight> highlights,
) {
  if (highlights.isEmpty) return const [];
  final index = buildSuggestionRangeIndex(document);
  final out = <InlineDecoration>[];
  for (final h in highlights) {
    final range = index[h.suggestionId];
    if (range == null) continue;
    out.add(InlineDecoration(
      id: 'tw-suggestion:${h.suggestionId.value}',
      from: range.start,
      to: range.end,
      cssClass:
          h.active ? 'tw-suggestion tw-suggestion-active' : 'tw-suggestion',
      style: DecorationStyle(
        backgroundColor:
            h.active ? activeSuggestionHighlightFill : suggestionHighlightFill,
      ),
      data: {'kind': 'suggestion', 'suggestionId': h.suggestionId.value},
    ));
  }
  return out;
}

/// Host per-group styling of open suggestion groups.
List<InlineDecoration> suggestionGroupDecorations(
  Document document,
  DecorationAttrs? Function(SuggestionGroup group) styleOf,
) {
  final out = <InlineDecoration>[];
  for (final group in getSuggestionGroups(document)) {
    final look = styleOf(group);
    if (look == null) continue;
    for (var n = 0; n < group.ranges.length; n++) {
      final range = group.ranges[n];
      out.add(InlineDecoration(
        id: 'suggestion-group:${group.id}:$n',
        from: range.start,
        to: range.end,
        style: look.style,
        cssClass: look.cssClass,
        attributes: look.attributes,
        data: group,
      ));
    }
  }
  return out;
}

/// Extract suggestion IDs named by a built-in suggestion decoration's [data].
List<String> suggestionIdsOf(Object? data) {
  if (data is SuggestionGroup) {
    return data.suggestions.map((s) => s.id.value).toList();
  }
  if (data is Map && data['suggestionId'] is String) {
    return [data['suggestionId'] as String];
  }
  return const [];
}
