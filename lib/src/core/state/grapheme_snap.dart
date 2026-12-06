/// Snap inline-content offsets OUT to grapheme-cluster boundaries.
///
/// Port of `snapOffset` / `snapRange` (`y-inline.ts`): a range cut never
/// splits a grapheme cluster (a surrogate pair, a combining sequence, an
/// emoji ZWJ sequence).
library;

import '../cursor/grapheme_utils.dart';
import 'inline_content.dart';

int _itemLength(InlineItem item) => item is TextItem ? item.text.length : 1;

/// The maximal text run strictly containing [offset] (an offset at a run
/// edge or on an embed is never inside one), or null.
({String text, int base})? _textRunAround(List<InlineItem> items, int offset) {
  var pos = 0;
  var runText = '';
  var runBase = 0;
  for (final item in items) {
    if (item is TextItem) {
      if (runText.isEmpty) runBase = pos;
      runText += item.text;
      pos += item.text.length;
      continue;
    }
    if (runText.isNotEmpty && offset > runBase && offset < pos) {
      return (text: runText, base: runBase);
    }
    runText = '';
    pos += 1;
  }
  if (runText.isNotEmpty && offset > runBase && offset < pos) {
    return (text: runText, base: runBase);
  }
  return null;
}

int _snap(List<InlineItem> items, int offset, int dir) {
  final run = _textRunAround(items, offset);
  if (run == null) return offset;
  final local = offset - run.base;
  final clusterStart = prevGraphemeBoundary(run.text, local + 1);
  if (clusterStart == local) return offset;
  final snapped =
      dir < 0 ? clusterStart : nextGraphemeBoundary(run.text, local);
  return run.base + snapped;
}

/// Snap one offset to a grapheme boundary (clamped to the content): backward
/// by default, forward with [dir] = 1 (a range END snapped OUT).
int snapOffset(List<InlineItem> items, int offset, [int dir = -1]) {
  final len = items.fold<int>(0, (n, it) => n + _itemLength(it));
  return _snap(items, offset.clamp(0, len), dir);
}

/// Snap a range OUT to grapheme boundaries (start backward, end forward),
/// clamped to the content.
(int, int) snapRange(List<InlineItem> items, int start, int end) {
  final len = items.fold<int>(0, (n, it) => n + _itemLength(it));
  final s = start.clamp(0, len);
  final e = end.clamp(s, len);
  return (_snap(items, s, -1), _snap(items, e, 1));
}
