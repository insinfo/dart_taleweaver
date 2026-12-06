/// Incremental re-wrap with tail convergence.
///
/// Port of `packages/print/src/layout/wrap-incremental.ts`.
///
/// NOT WIRED into the IFC's wrap loop — exactly as in TS. The paragraph-level
/// reuse (an unchanged top-level block keeps its laid-out box: see
/// `layout_reuse.dart` / `LayoutDriver`) already delivers the dominant win;
/// this module adds PARTIAL reuse inside the one edited paragraph, which TS
/// keeps as foundation-built-ahead because a correct wire-in must first
/// solve: (1) re-stamping the block offset of a reused tail after a head
/// line-count change, (2) float-intrusion profiles at the tail's new offset,
/// (3) the paragraph-wide bidi context of reused lines and (4) fragmentation
/// boundaries; hyphenated splits also complicate the contiguous token-range
/// invariant.
library;

import 'layout_box.dart';
import 'ifc_state.dart';

/// One wrap token (the fields of TS IFC `Token` that drive wrapping, and
/// hence the incremental cache key).
class WrapToken {
  final String id;
  final String sourceKey;
  final String text;
  final int sourceLength;
  final int absoluteSourceBase;
  final double width;

  /// The token's computed style, compared by REFERENCE.
  final Object? style;
  final bool isSpace;
  final bool isLineBreak;
  final String? link;
  final List<String> inlineAncestors;

  /// Ancestor computed styles, compared element-wise by reference.
  final List<Object?> inlineAncestorStyles;

  /// The atomic inline-block payload, compared by reference.
  final Object? inlineBlock;
  final bool isTab;

  /// Interior UAX #14 break offsets; `null` ≡ empty.
  final List<int>? softBreaks;

  /// Whether a line may start at this token; `null` ≡ `true`.
  final bool? breakableBefore;

  const WrapToken({
    required this.id,
    this.sourceKey = 'src',
    String? text,
    int? sourceLength,
    this.absoluteSourceBase = 0,
    this.width = 0,
    this.style,
    this.isSpace = false,
    this.isLineBreak = false,
    this.link,
    this.inlineAncestors = const [],
    this.inlineAncestorStyles = const [],
    this.inlineBlock,
    this.isTab = false,
    this.softBreaks,
    this.breakableBefore,
  })  : text = text ?? id,
        sourceLength = sourceLength ?? (text ?? id).length;

  WrapToken copyWith({
    String? text,
    double? width,
    Object? style,
    bool? isSpace,
    bool? isLineBreak,
    List<String>? inlineAncestors,
    List<Object?>? inlineAncestorStyles,
    List<int>? softBreaks,
    bool? breakableBefore,
  }) =>
      WrapToken(
        id: id,
        sourceKey: sourceKey,
        text: text ?? this.text,
        sourceLength: sourceLength,
        absoluteSourceBase: absoluteSourceBase,
        width: width ?? this.width,
        style: style ?? this.style,
        isSpace: isSpace ?? this.isSpace,
        isLineBreak: isLineBreak ?? this.isLineBreak,
        link: link,
        inlineAncestors: inlineAncestors ?? this.inlineAncestors,
        inlineAncestorStyles: inlineAncestorStyles ?? this.inlineAncestorStyles,
        inlineBlock: inlineBlock,
        isTab: isTab,
        softBreaks: softBreaks ?? this.softBreaks,
        breakableBefore: breakableBefore ?? this.breakableBefore,
      );
}

/// Token range one wrapped line consumed (both ends inclusive).
class LineTokenRange {
  final int startTokenIdx;
  final int endTokenIdx;
  const LineTokenRange(this.startTokenIdx, this.endTokenIdx);

  @override
  bool operator ==(Object other) =>
      other is LineTokenRange &&
      other.startTokenIdx == startTokenIdx &&
      other.endTokenIdx == endTokenIdx;

  @override
  int get hashCode => Object.hash(startTokenIdx, endTokenIdx);
}

/// Per-line token ranges, weakly keyed by the [LineBox] (TS `WeakMap`).
typedef LineMeta = Expando<LineTokenRange>;

/// Result of wrapping ONE line (TS `WrapOneLineResult`).
class WrapOneLineResult {
  final LineBox line;
  final int startTokenIdx;
  final int endTokenIdx;

  /// Line width at this block offset.
  final double availableInlineSize;

  const WrapOneLineResult({
    required this.line,
    required this.startTokenIdx,
    required this.endTokenIdx,
    required this.availableInlineSize,
  });
}

/// Wraps tokens from a start index into ONE line (provided by the IFC).
typedef WrapOneLineFn = WrapOneLineResult Function(
    List<WrapToken> tokens, int startTokenIdx);

/// Full content equality of two tokens (TS `tokensEqual`).
bool wrapTokensEqual(WrapToken a, WrapToken b) {
  if (identical(a, b)) return true;
  if (a.id != b.id) return false;
  if (a.text != b.text) return false;
  if (a.width != b.width) return false;
  if (a.isSpace != b.isSpace) return false;
  if (a.isLineBreak != b.isLineBreak) return false;
  if (!identical(a.style, b.style)) return false;
  if (!identical(a.inlineBlock, b.inlineBlock)) return false;
  if (!_shallowEqual(a.inlineAncestors, b.inlineAncestors)) return false;
  if (!_identityEqual(a.inlineAncestorStyles, b.inlineAncestorStyles)) {
    return false;
  }
  // softBreaks / breakableBefore derive from the IFC source text, so keying
  // on them never weakens the cache.
  if (!_shallowEqual(a.softBreaks ?? const <int>[], b.softBreaks ?? const [])) {
    return false;
  }
  if ((a.breakableBefore ?? true) != (b.breakableBefore ?? true)) return false;
  return true;
}

bool _shallowEqual<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _identityEqual(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

/// Index of the first token of [next] whose content differs from [prev]'s,
/// the shorter length when one list extends the other, or `-1` when
/// identical (TS `findChangePoint`).
int findChangePoint(List<WrapToken> prev, List<WrapToken> next) {
  final len = prev.length < next.length ? prev.length : next.length;
  for (var i = 0; i < len; i++) {
    if (!wrapTokensEqual(prev[i], next[i])) return i;
  }
  if (prev.length != next.length) return len;
  return -1;
}

/// Index of the line containing [tokenIdx], or `lines.length` when past the
/// last line; lines without metadata are skipped (TS `findLineForToken`).
int findLineForToken(List<LineBox> lines, int tokenIdx, LineMeta lineMeta) {
  for (var i = 0; i < lines.length; i++) {
    final meta = lineMeta[lines[i]];
    if (meta == null) continue;
    if (tokenIdx >= meta.startTokenIdx && tokenIdx <= meta.endTokenIdx) {
      return i;
    }
  }
  return lines.length;
}

/// Index of the line starting at [tokenIdx], or `-1` (TS
/// `findLineByStartToken`).
int findLineByStartToken(List<LineBox> lines, int tokenIdx, LineMeta lineMeta) {
  for (var i = 0; i < lines.length; i++) {
    final meta = lineMeta[lines[i]];
    if (meta == null) continue;
    if (meta.startTokenIdx == tokenIdx) return i;
  }
  return -1;
}

/// Re-wraps incrementally (TS `rewrapIncremental`). Without a previous
/// state or at a different width: a full wrap. Identical tokens: the
/// previous lines, by reference. Otherwise the lines before the one holding
/// the change point are reused, wrapping restarts at that line's first token
/// and, as soon as a new line ends right before a token that STARTS a
/// previous line (at the same available width), the previous tail is reused
/// (convergence).
List<LineBox> rewrapIncremental(
  IfcState? prev,
  List<WrapToken> newTokens,
  double availableInlineSize,
  WrapOneLineFn wrapOneLine,
  LineMeta lineMeta,
) {
  if (prev == null || prev.availableInlineSize != availableInlineSize) {
    return _wrapAll(newTokens, wrapOneLine, lineMeta);
  }
  final changePoint = findChangePoint(prev.tokens, newTokens);
  if (changePoint == -1) return prev.lines;

  final startLineIdx = findLineForToken(prev.lines, changePoint, lineMeta);
  final reusedHead = prev.lines.sublist(0, startLineIdx);
  final startMeta = startLineIdx < prev.lines.length
      ? lineMeta[prev.lines[startLineIdx]]
      : null;
  final startTokenIdx = startMeta?.startTokenIdx ?? changePoint;

  final newLines = <LineBox>[];
  var cursor = startTokenIdx;
  while (cursor < newTokens.length) {
    final r = wrapOneLine(newTokens, cursor);
    newLines.add(r.line);
    lineMeta[r.line] = LineTokenRange(r.startTokenIdx, r.endTokenIdx);

    final matchingPrev =
        findLineByStartToken(prev.lines, r.endTokenIdx + 1, lineMeta);
    if (matchingPrev != -1 &&
        lineMeta[prev.lines[matchingPrev]] != null &&
        r.availableInlineSize == availableInlineSize) {
      return [
        ...reusedHead,
        ...newLines,
        ...prev.lines.sublist(matchingPrev),
      ];
    }
    cursor = r.endTokenIdx + 1;
  }
  return [...reusedHead, ...newLines];
}

List<LineBox> _wrapAll(
  List<WrapToken> tokens,
  WrapOneLineFn wrapOneLine,
  LineMeta lineMeta,
) {
  final lines = <LineBox>[];
  var cursor = 0;
  while (cursor < tokens.length) {
    final r = wrapOneLine(tokens, cursor);
    lines.add(r.line);
    lineMeta[r.line] = LineTokenRange(r.startTokenIdx, r.endTokenIdx);
    cursor = r.endTokenIdx + 1;
  }
  return lines;
}
