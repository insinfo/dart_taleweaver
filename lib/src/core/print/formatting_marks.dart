/// "Mostrar/ocultar ¶" (Word's formatting marks) for the print backend: the
/// paragraph mark at the end of every paragraph's last line.
///
/// Pure geometry over a laid-out [PageBox] (VM-testable); the canvas
/// painter (`canvas_renderer.dart`, `paintPage(showFormattingMarks: true)`)
/// draws the glyphs. A line that already carries a tracked ¶ (change
/// tracking, [BoundaryMarkPlacement]) gets none — that mark is painted
/// already.
library;

import '../styles/computed_style.dart';
import '../styles/writing_mode.dart';
import 'cursor/line_flatten.dart' show cursorChildrenOf;
import 'layout/boundary_marks.dart' show pilcrowGlyph;
import 'layout/layout_box.dart';
import 'layout/line_extent.dart';
import 'layout/page_box.dart';

/// One ¶ to paint.
class FormattingMark {
  /// The glyph (`¶`).
  final String glyph;

  /// The paragraph's last line.
  final LineBox line;

  /// The line's painted origin (page frame, the frame `paintPage` uses).
  final double x;
  final double y;

  /// Line-relative position of the glyph's inline START along the line's
  /// physical inline axis (x horizontal, y vertical). For a right-to-left
  /// line this is the content's inline start — the glyph is drawn ENDING
  /// there ([rtl]).
  final double inlineOffset;

  /// The glyph extends leftward from [inlineOffset] (RTL line).
  final bool rtl;

  /// Style of the glyph: the line's last text run (the line's own when
  /// empty).
  final ComputedStyle? style;

  const FormattingMark({
    required this.line,
    required this.x,
    required this.y,
    required this.inlineOffset,
    required this.rtl,
    this.style,
    this.glyph = pilcrowGlyph,
  });
}

/// Every paragraph mark of [page] in paint order (body, then header /
/// footer / footnote slots not flattened into the body).
List<FormattingMark> formattingMarksOf(PageBox page) {
  final out = <FormattingMark>[];
  final roots = <LayoutBox>[...page.children];
  for (final slot in [page.headerSlot, page.footerSlot, page.footnoteSlot]) {
    if (slot == null) continue;
    final flattened = slot.children.any(
        (child) => page.children.any((existing) => identical(existing, child)));
    if (!flattened) roots.add(slot);
  }
  void visit(LayoutBox box, double parentX, double parentY) {
    final rel = box.relativeOffset;
    final x = parentX + box.x + (rel?.dx ?? 0);
    final y = parentY + box.y + (rel?.dy ?? 0);
    if (box is LineBox) {
      final mark = _markOf(box, x, y);
      if (mark != null) out.add(mark);
      return;
    }
    for (final child in cursorChildrenOf(box)) {
      visit(child, x, y);
    }
    for (final child in box.absoluteChildren ?? const <LayoutBox>[]) {
      visit(child, x, y);
    }
  }

  for (final root in roots) {
    visit(root, page.x, page.y);
  }
  return out;
}

FormattingMark? _markOf(LineBox line, double x, double y) {
  if (!line.isBlockBoundaryLine || line.ownerBlockId == null) return null;
  ComputedStyle? style;
  for (final child in line.children) {
    if (child is MarkerBox && child.boundaryMark != null) return null;
    if (child is TextRunBox && child.computedStyle is ComputedStyle) {
      style = child.computedStyle as ComputedStyle;
    }
  }
  style ??= line.computedStyle is ComputedStyle
      ? line.computedStyle as ComputedStyle
      : null;
  final horizontal = line.writingMode == WritingMode.horizontalTb;
  final rtl = horizontal && line.direction == Direction.rtl;
  final inline =
      rtl ? lineContentExtent(line).start : lineContentInlineEnd(line);
  return FormattingMark(
    line: line,
    x: x,
    y: y,
    inlineOffset: inline,
    rtl: rtl,
    style: style,
  );
}
