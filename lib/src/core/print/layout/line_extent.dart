/// The inline extent of a line's CONTENT.
///
/// A [LineBox] spans its whole available band (TS `buildLineWithFragments`:
/// the line's inline size is the content box narrowed beside floats, and the
/// `text-align` offset shifts its runs), so the line's own `x` / `width` are
/// NOT the content edges. Consumers that need where the text actually ends
/// (a synthetic hyphen, a ¶ end mark, the caret past the last run) read it
/// from the inline-level children here.
library;

import '../../styles/writing_mode.dart';
import 'layout_box.dart';

/// Line-relative physical inline extent `[start, end)` of [line]'s inline
/// content (text runs and inline atomics; the list marker, which hangs
/// outside the content, is skipped). An empty line yields its inline-start
/// edge (the left edge, the right one in `rtl`).
({double start, double end}) lineContentExtent(LineBox line) {
  var start = double.infinity;
  var end = double.negativeInfinity;
  for (final c in line.children) {
    if (c is MarkerBox) continue;
    if (c is! TextRunBox) continue;
    if (c.x < start) start = c.x;
    if (c.x + c.width > end) end = c.x + c.width;
  }
  if (start == double.infinity) {
    final edge = line.direction == Direction.rtl ? line.width : 0.0;
    return (start: edge, end: edge);
  }
  return (start: start, end: end);
}

/// Line-relative end of [line]'s inline content along its PHYSICAL inline
/// axis: x for a horizontal line, y for a (physicalized) vertical one. Where
/// a line broken at a hyphen opportunity paints its synthetic hyphen.
double lineContentInlineEnd(LineBox line) {
  if (line.writingMode == WritingMode.horizontalTb) {
    return lineContentExtent(line).end;
  }
  var end = 0.0;
  for (final c in line.children) {
    if (c is TextRunBox && c.y + c.height > end) end = c.y + c.height;
  }
  return end;
}
