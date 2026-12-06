// Structural dump of a print layout tree — the comparison key of the
// layout equivalence oracle (TS `layout/__tests__/equivalence-oracle.ts`):
// two layouts are equivalent when every box has the same kind, key,
// geometry, text and children, page slots included.
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';

String _n(double v) => v.toStringAsFixed(3);

void _dump(LayoutBox box, String indent, StringBuffer out) {
  out
    ..write(indent)
    ..write(box.runtimeType)
    ..write(' ')
    ..write(box.key)
    ..write(' @')
    ..write(_n(box.x))
    ..write(',')
    ..write(_n(box.y))
    ..write(' ')
    ..write(_n(box.width))
    ..write('x')
    ..write(_n(box.height));
  if (box is TextRunBox) {
    out.write(' "${box.text}" len=${box.offsetLength} '
        'lvl=${box.bidiLevel} start=${box.logicalOffsetStart}');
  } else if (box is MarkerBox) {
    out.write(' marker "${box.text}"');
  } else if (box is LineBox) {
    out.write(' owner=${box.ownerBlockId?.value} off=${box.offsetStart}');
  } else if (box is BlockBox) {
    out.write(' owner=${box.ownerBlockId?.value}');
  }
  out.writeln();
  final kids = switch (box) {
    BlockBox(:final children) => children,
    LineBox(:final children) => children,
    TableBox(:final children) => children,
    TableRowBox(:final children) => children,
    TableCellBox(:final children) => children,
    PageBox(:final children) => children,
    MultiColumnBox(:final columns) => columns,
    _ => const <LayoutBox>[],
  };
  for (final k in kids) {
    _dump(k, '$indent  ', out);
  }
  if (box is PageBox) {
    for (final (name, slot) in [
      ('header', box.headerSlot),
      ('footer', box.footerSlot),
      ('footnotes', box.footnoteSlot),
    ]) {
      if (slot == null) continue;
      out.writeln('$indent  [$name]');
      _dump(slot, '$indent    ', out);
    }
  }
}

/// Text dump of [pages] (see the library comment).
String dumpPages(List<PageBox> pages) {
  final out = StringBuffer();
  for (final p in pages) {
    _dump(p, '', out);
  }
  return out.toString();
}

/// Text dump of one layout [box].
String dumpBox(LayoutBox box) {
  final out = StringBuffer();
  _dump(box, '', out);
  return out.toString();
}
