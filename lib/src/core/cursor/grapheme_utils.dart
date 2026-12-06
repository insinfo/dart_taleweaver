/// UTF-16 offset helpers for grapheme-like and word boundaries.
library;

bool _isCombining(int rune) =>
    (rune >= 0x300 && rune <= 0x36f) ||
    (rune >= 0x1ab0 && rune <= 0x1aff) ||
    (rune >= 0x1dc0 && rune <= 0x1dff) ||
    (rune >= 0x20d0 && rune <= 0x20ff) ||
    (rune >= 0xfe20 && rune <= 0xfe2f);

bool _isVariation(int rune) =>
    (rune >= 0xfe00 && rune <= 0xfe0f) || (rune >= 0xe0100 && rune <= 0xe01ef);

bool _isModifier(int rune) => rune >= 0x1f3fb && rune <= 0x1f3ff;

/// UAX #29 `Extend` as this segmenter models it (GB9): combining marks,
/// variation selectors and emoji modifiers.
bool _isExtend(int rune) =>
    _isCombining(rune) || _isVariation(rune) || _isModifier(rune);

/// `Extended_Pictographic` (Unicode emoji-data.txt), as packed ranges
/// `[start0, end0, start1, end1, …]`.
const List<int> _extPictRanges = [
  0x00a9, 0x00a9, 0x00ae, 0x00ae, 0x203c, 0x203c, 0x2049, 0x2049, //
  0x2122, 0x2122, 0x2139, 0x2139, 0x2194, 0x2199, 0x21a9, 0x21aa, //
  0x231a, 0x231b, 0x2328, 0x2328, 0x2388, 0x2388, 0x23cf, 0x23cf, //
  0x23e9, 0x23f3, 0x23f8, 0x23fa, 0x24c2, 0x24c2, 0x25aa, 0x25ab, //
  0x25b6, 0x25b6, 0x25c0, 0x25c0, 0x25fb, 0x25fe, 0x2600, 0x2605, //
  0x2607, 0x2612, 0x2614, 0x2685, 0x2690, 0x2705, 0x2708, 0x2712, //
  0x2714, 0x2714, 0x2716, 0x2716, 0x271d, 0x271d, 0x2721, 0x2721, //
  0x2728, 0x2728, 0x2733, 0x2734, 0x2744, 0x2744, 0x2747, 0x2747, //
  0x274c, 0x274c, 0x274e, 0x274e, 0x2753, 0x2755, 0x2757, 0x2757, //
  0x2763, 0x2767, 0x2795, 0x2797, 0x27a1, 0x27a1, 0x27b0, 0x27b0, //
  0x27bf, 0x27bf, 0x2934, 0x2935, 0x2b05, 0x2b07, 0x2b1b, 0x2b1c, //
  0x2b50, 0x2b50, 0x2b55, 0x2b55, 0x3030, 0x3030, 0x303d, 0x303d, //
  0x3297, 0x3297, 0x3299, 0x3299, 0x1f000, 0x1f0ff, 0x1f10d, 0x1f10f, //
  0x1f12f, 0x1f12f, 0x1f16c, 0x1f171, 0x1f17e, 0x1f17f, 0x1f18e, 0x1f18e,
  0x1f191, 0x1f19a, 0x1f1ad, 0x1f1e5, 0x1f201, 0x1f20f, 0x1f21a, 0x1f21a,
  0x1f22f, 0x1f22f, 0x1f232, 0x1f23a, 0x1f23c, 0x1f23f, 0x1f249, 0x1f3fa,
  0x1f400, 0x1f53d, 0x1f546, 0x1f64f, 0x1f680, 0x1f6ff, 0x1f774, 0x1f77f,
  0x1f7d5, 0x1f7ff, 0x1f80c, 0x1f80f, 0x1f848, 0x1f84f, 0x1f85a, 0x1f85f,
  0x1f888, 0x1f88f, 0x1f8ae, 0x1f8ff, 0x1f90c, 0x1f93a, 0x1f93c, 0x1f945,
  0x1f947, 0x1faff, 0x1fc00, 0x1fffd,
];

/// Whether [rune] has the `Extended_Pictographic` property (UAX #29 GB11).
bool isExtendedPictographic(int rune) {
  if (rune < 0xa9) return false;
  var lo = 0;
  var hi = _extPictRanges.length ~/ 2 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (rune < _extPictRanges[2 * mid]) {
      hi = mid - 1;
    } else if (rune > _extPictRanges[2 * mid + 1]) {
      lo = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}

bool _isRegional(int rune) => rune >= 0x1f1e6 && rune <= 0x1f1ff;
bool _isWordRune(int rune) =>
    (rune >= 0x30 && rune <= 0x39) ||
    (rune >= 0x41 && rune <= 0x5a) ||
    (rune >= 0x61 && rune <= 0x7a) ||
    rune == 0x5f ||
    (rune >= 0xc0 &&
        rune <= 0x2fff &&
        !_isWhitespace(rune) &&
        !_isPunctuation(rune));

bool _isWhitespace(int rune) => String.fromCharCode(rune).trim().isEmpty;
bool _isPunctuation(int rune) => const {
      0x2e,
      0x2c,
      0x21,
      0x3f,
      0x3b,
      0x3a,
      0x28,
      0x29,
      0x5b,
      0x5d,
      0x7b,
      0x7d,
      0x22,
      0x27,
      0x2d,
    }.contains(rune);

List<(int start, int end, bool word)> _segments(String text) {
  final codePoints = <(int offset, int rune)>[];
  var offset = 0;
  for (final rune in text.runes) {
    codePoints.add((offset, rune));
    offset += String.fromCharCode(rune).length;
  }
  final result = <(int, int, bool)>[];
  var i = 0;
  while (i < codePoints.length) {
    final start = codePoints[i].$1;
    final word = _isWordRune(codePoints[i].$2);
    var j = i + 1;
    while (j < codePoints.length && _isWordRune(codePoints[j].$2) == word) {
      j++;
    }
    final end = j < codePoints.length ? codePoints[j].$1 : text.length;
    result.add((start, end, word));
    i = j;
  }
  return result;
}

List<(int start, int end)> _graphemes(String text) {
  final points = <(int offset, int rune)>[];
  var offset = 0;
  for (final rune in text.runes) {
    points.add((offset, rune));
    offset += String.fromCharCode(rune).length;
  }
  final result = <(int, int)>[];
  for (var i = 0; i < points.length; i++) {
    final start = points[i].$1;
    var j = i + 1;
    var regionalCount = _isRegional(points[i].$2) ? 1 : 0;
    // GB11 context: the cluster so far ends in `ExtPict Extend*` (before the
    // ZWJ under test) — only then does a ZWJ join a following pictograph.
    var pictographic = isExtendedPictographic(points[i].$2);
    while (j < points.length) {
      final rune = points[j].$2;
      final previous = points[j - 1].$2;
      if (previous == 0x0d && rune == 0x0a) {
        j++;
        continue;
      }
      // GB9: never break before Extend or ZWJ.
      if (_isExtend(rune) || rune == 0x200d) {
        if (rune == 0x200d && previous == 0x200d) pictographic = false;
        j++;
        continue;
      }
      // GB11: ExtPict Extend* ZWJ × ExtPict.
      if (previous == 0x200d && pictographic && isExtendedPictographic(rune)) {
        j++;
        continue;
      }
      if (_isRegional(rune) && regionalCount == 1) {
        regionalCount++;
        j++;
        continue;
      }
      break;
    }
    final end = j < points.length ? points[j].$1 : text.length;
    result.add((start, end));
    i = j - 1;
  }
  return result;
}

int nextGraphemeBoundary(String text, int offset) {
  if (offset >= text.length) return text.length;
  for (final segment in _graphemes(text)) {
    if (segment.$2 > offset) return segment.$2;
  }
  return text.length;
}

int prevGraphemeBoundary(String text, int offset) {
  if (offset <= 0) return 0;
  var previous = 0;
  for (final segment in _graphemes(text)) {
    if (segment.$1 >= offset) return previous;
    previous = segment.$1;
  }
  return previous;
}

int nextWordBoundary(String text, int offset) {
  if (offset >= text.length) return text.length;
  for (final segment in _segments(text)) {
    if (segment.$3 && segment.$2 > offset) return segment.$2;
  }
  return text.length;
}

int prevWordBoundary(String text, int offset) {
  if (offset <= 0) return 0;
  var lastWordStart = 0;
  var found = false;
  for (final segment in _segments(text)) {
    if (!segment.$3) continue;
    if (segment.$2 >= offset) {
      if (segment.$1 < offset && segment.$1 > 0) return segment.$1;
      if (segment.$1 >= offset) return found ? lastWordStart : 0;
    }
    lastWordStart = segment.$1;
    found = true;
  }
  return found ? lastWordStart : 0;
}

Iterable<({int start, int end, bool isWordLike})> iterateWordSegments(
  String text,
) sync* {
  for (final segment in _segments(text)) {
    yield (start: segment.$1, end: segment.$2, isWordLike: segment.$3);
  }
}
