/// Layered decoration coordinator (suggestion highlights, group styles,
/// comments, find matches, host decorations) with incremental mapping on edits.
///
/// Port of `decorations/decoration-layers.ts`.
library;

import '../perf/perf_trace.dart';
import '../state/block.dart';
import '../state/block_id.dart';
import '../state/comments.dart';
import '../state/find_matches.dart';
import '../state/inline_content.dart';
import '../state/position_mapping.dart';
import '../state/state.dart';
import '../state/suggestions.dart';
import 'builtin_highlights.dart';
import 'decorations.dart';

/// How the host styles a suggestion group (null = leave built-in visuals).
typedef SuggestionGroupStyle = DecorationAttrs? Function(SuggestionGroup group);

String _markerSignature(Block? block) {
  if (block?.inlineContent == null) return '';
  final buf = StringBuffer();
  for (final i in block!.inlineContent!.items) {
    if (i is EmbedItem &&
        (i.embedType == commentStartEmbedType ||
            i.embedType == commentEndEmbedType)) {
      buf.write('${i.embedType}:${i.properties['commentId']};');
    }
  }
  return buf.toString();
}

bool _markersChanged(Document prev, Document next, Set<BlockId>? dirty) {
  if (dirty == null) return true;
  final before = StringBuffer();
  final after = StringBuffer();
  for (final id in dirty) {
    final p = peekBlock(prev, id);
    final n = resolveBlock(next, id)?.block;
    if (p == null && n != null && _markerSignature(n).isNotEmpty) return true;
    before.write('${id.value}=${_markerSignature(p)}|');
    after.write('${id.value}=${_markerSignature(n)}|');
  }
  return before.toString() != after.toString();
}

bool _holdsSuggestion(Block? block) {
  if (block == null) return false;
  if (block.breakSuggestion != null) return true;
  for (final i in block.inlineContent?.items ?? const <InlineItem>[]) {
    if (i.attrs.containsKey(insertionSuggestionAttr) ||
        i.attrs.containsKey(deletionSuggestionAttr) ||
        i.attrs.keys.any(isFormattingSuggestionKey)) {
      return true;
    }
  }
  return false;
}

bool _dirtyTouches(
  Document prev,
  Document next,
  Set<BlockId>? dirty,
  bool Function(Block?) pred,
) {
  if (dirty == null) return true;
  for (final id in dirty) {
    if (pred(peekBlock(prev, id)) || pred(resolveBlock(next, id)?.block)) {
      return true;
    }
  }
  return false;
}

/// Manages bottom-to-top decoration layers:
/// suggestion highlights → suggestion group styles → comment highlights →
/// find highlights → host decorations.
class DecorationLayers {
  DecorationSet _host = emptyDecorationSet;
  SuggestionGroupStyle? _groupStyle;
  DecorationSet _groupStyleSet = emptyDecorationSet;
  DecorationSet _find = emptyDecorationSet;
  List<CommentHighlight>? _comments;
  List<SuggestionHighlight>? _suggestions;
  DecorationSet _commentSet = emptyDecorationSet;
  DecorationSet _suggestionSet = emptyDecorationSet;
  DecorationSet _merged = emptyDecorationSet;

  /// The host layer, mapped to the current state.
  DecorationSet get host => _host;

  /// Every layer merged — what a backend draws.
  DecorationSet get merged => _merged;

  void _remerge() {
    _merged = mergeDecorationSets([
      _suggestionSet,
      _groupStyleSet,
      _commentSet,
      _find,
      _host,
    ]);
  }

  // Each content-derived layer is re-derived on its own (a setter / trigger
  // never re-scans the others). The perf counters let tests prove it.
  DecorationSet _deriveComments(Document document) {
    final comments = _comments;
    if (comments == null) return emptyDecorationSet;
    recordSample('decorations.deriveComments', 0);
    return createDecorationSet(
        document, commentHighlightDecorations(document, comments));
  }

  DecorationSet _deriveSuggestions(Document document) {
    final suggestions = _suggestions;
    if (suggestions == null) return emptyDecorationSet;
    recordSample('decorations.deriveSuggestions', 0);
    return createDecorationSet(
        document, suggestionHighlightDecorations(document, suggestions));
  }

  DecorationSet _deriveGroupStyles(Document document) {
    final groupStyle = _groupStyle;
    if (groupStyle == null) return emptyDecorationSet;
    recordSample('decorations.deriveGroupStyles', 0);
    return createDecorationSet(
        document, suggestionGroupDecorations(document, groupStyle));
  }

  void setHost(Document document, List<Decoration> decorations) {
    _host = createDecorationSet(document, decorations);
    _remerge();
  }

  void setFind(Document document, List<TextMatch> matches, int activeIndex) {
    _find = createDecorationSet(
      document,
      findHighlightDecorations(matches, activeIndex),
    );
    _remerge();
  }

  void patchFind(
    Document document,
    List<TextMatch> matches,
    int activeIndex,
    Set<BlockId> blocks,
  ) {
    _find = patchDecorationSet(
      _find,
      document,
      blocks,
      findHighlightDecorations(matches, activeIndex, onlyBlocks: blocks),
    );
    _remerge();
  }

  void setComments(Document document, List<CommentHighlight>? highlights) {
    _comments = highlights;
    _commentSet = _deriveComments(document);
    _remerge();
  }

  void setSuggestions(
    Document document,
    List<SuggestionHighlight>? highlights,
  ) {
    _suggestions = highlights;
    _suggestionSet = _deriveSuggestions(document);
    _remerge();
  }

  void setSuggestionStyles(Document document, SuggestionGroupStyle? styleOf) {
    _groupStyle = styleOf;
    _groupStyleSet = _deriveGroupStyles(document);
    _remerge();
  }

  /// Carry every layer through the document transition `prev → next`.
  ///
  /// [dirtyIds] is the transition's raw dirty set (`EditorState.lastDirtyIds`
  /// of the change made from [prev]; `null` = unknown extent). [mapping]
  /// defaults to `createPositionMapping(prev, next, dirtyIds)`.
  ///
  /// A text-identical change (formatting, accepting / rejecting a formatting
  /// suggestion, a comment / suggestion record change) maps as identity — no
  /// position moves — but can still change which runs are tracked: the layers
  /// derived from live state then judge the change by [dirtyIds] (TS: the
  /// `touched` set of `advance`, read from `lastChange.dirtyIds`).
  void advance(
    Document prev,
    Document next,
    Set<BlockId>? dirtyIds, {
    PositionMapping? mapping,
  }) {
    if (identical(prev, next)) return;
    final anything = !_host.isEmpty ||
        !_find.isEmpty ||
        _comments != null ||
        _suggestions != null ||
        _groupStyle != null;
    if (!anything) return;
    final m = mapping ?? createPositionMapping(prev, next, dirtyIds);
    final touched = m.identity ? dirtyIds : m.dirty;
    if (m.identity && touched == null) return;

    _host = mapDecorationSet(_host, next, m);
    _find = mapDecorationSet(_find, next, m);

    // Comment / suggestion ranges are derived from document content: re-scan
    // only when the edit touched a marker / tracked run (it may have created,
    // split or removed one); otherwise their ranges move like any position.
    if (_comments != null) {
      _commentSet = _markersChanged(prev, next, touched)
          ? _deriveComments(next)
          : mapDecorationSet(_commentSet, next, m);
    }

    if (_suggestions != null) {
      _suggestionSet = _dirtyTouches(prev, next, touched, _holdsSuggestion)
          ? _deriveSuggestions(next)
          : mapDecorationSet(_suggestionSet, next, m);
    }

    // Group styling: group records live in a side table (a change to them
    // surfaces the root as dirty), runs in the blocks — re-derive when either
    // was touched.
    if (_groupStyle != null) {
      final records = touched == null || touched.contains(next.rootId);
      _groupStyleSet =
          records || _dirtyTouches(prev, next, touched, _holdsSuggestion)
              ? _deriveGroupStyles(next)
              : mapDecorationSet(_groupStyleSet, next, m);
    }

    _remerge();
  }
}

DecorationLayers createDecorationLayers() => DecorationLayers();
