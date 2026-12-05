/// Per-box paint-input hash cache and dirty-region snapshot types.
///
/// Port of `packages/print/src/paint-cache.ts`.
library;

import '../styles/computed_style.dart';
import 'layout/layout_box.dart';
import 'layout/page_box.dart';

/// An axis-aligned rectangle used for dirty-region tracking.
class PaintRect {
  final double x;
  final double y;
  final double w;
  final double h;

  const PaintRect({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PaintRect &&
          x == other.x &&
          y == other.y &&
          w == other.w &&
          h == other.h;

  @override
  int get hashCode => Object.hash(x, y, w, h);
}

/// A decoration-fragment snapshot for dirty-region tracking: painted region
/// plus its visual [look] signature (fill + underline).
class DecorationRectSnapshot extends PaintRect {
  final String look;

  const DecorationRectSnapshot({
    required super.x,
    required super.y,
    required super.w,
    required super.h,
    required this.look,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DecorationRectSnapshot &&
          x == other.x &&
          y == other.y &&
          w == other.w &&
          h == other.h &&
          look == other.look;

  @override
  int get hashCode => Object.hash(x, y, w, h, look);
}

/// Snapshot of the cursor's last paint inputs.
class CursorSnapshot {
  final double x;
  final double y;
  final double height;
  final String state; // 'active' | 'inactive' | 'hidden'

  const CursorSnapshot({
    required this.x,
    required this.y,
    required this.height,
    required this.state,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CursorSnapshot &&
          x == other.x &&
          y == other.y &&
          height == other.height &&
          state == other.state;

  @override
  int get hashCode => Object.hash(x, y, height, state);
}

typedef PaintInputHash = String;

/// Compute a deterministic paint-input hash for [box].
///
/// Two boxes with equal hashes produce identical paint output.
PaintInputHash hashPaintInputs(LayoutBox box) {
  final buf = StringBuffer()
    ..write('${box.x}:${box.y}:${box.width}:${box.height}');

  final cs = box.computedStyle;
  if (cs is ComputedStyle) {
    buf
      ..write('|cs:${cs.backgroundColor}:${cs.color}:${cs.fontFamily}:'
          '${cs.fontSize}:${cs.fontWeight}:${cs.fontStyle}:'
          '${cs.underline}:${cs.lineThrough}')
      ..write(':${cs.borderBlockStartStyle}:${cs.borderBlockEndStyle}:'
          '${cs.borderInlineStartStyle}:${cs.borderInlineEndStyle}')
      ..write(':${cs.borderBlockStartColor}:${cs.borderBlockEndColor}:'
          '${cs.borderInlineStartColor}:${cs.borderInlineEndColor}')
      ..write(':${cs.direction}');
    if (cs.transform.isNotEmpty) {
      buf.write('|tf:${cs.transform}:${cs.transformOrigin}');
    }
    if (cs.opacity < 1.0) {
      buf.write('|op:${cs.opacity}');
    }
  }

  final us = box.usedStyle;
  if (us is Map) {
    buf.write('|us:${us['paddingBlockStart']}:${us['paddingBlockEnd']}:'
        '${us['paddingInlineStart']}:${us['paddingInlineEnd']}:'
        '${us['borderBlockStart']}:${us['borderBlockEnd']}:'
        '${us['borderInlineStart']}:${us['borderInlineEnd']}');
  }

  if (box is TextRunBox) {
    buf.write('|text:${box.text}');
    if (box.tabLeader != null) {
      buf.write('|leader:${box.tabLeader}');
    }
  } else if (box is LineBox) {
    buf.write('|baseline:${box.baseline}:hyphen:${box.endsWithHyphen}');
  } else if (box is TableBox) {
    buf.write('|cols:${box.columnWidths.join(',')}');
  } else if (box is ImageBox) {
    buf.write('|img:${box.src}');
  } else if (box is PageBox) {
    buf.write('|page:${box.pageIndex}');
  }

  return buf.toString();
}

/// Per-box paint-input hash cache backed by a weak [Expando].
class PaintCache {
  Expando<PaintInputHash> _hashes = Expando<PaintInputHash>('paintCache');
  LayoutBox? _lastRoot;
  CursorSnapshot? _lastCursor;
  List<PaintRect>? _lastSelectionRects;
  List<DecorationRectSnapshot>? _lastDecorationRects;

  PaintInputHash? get(LayoutBox box) => _hashes[box];

  void set(LayoutBox box, PaintInputHash hash) {
    _hashes[box] = hash;
  }

  /// Returns `true` if [box] has a cached hash matching its current paint inputs.
  bool isUnchanged(LayoutBox box) {
    final cached = _hashes[box];
    if (cached == null) return false;
    return cached == hashPaintInputs(box);
  }

  /// Reset all per-box hashes and frame snapshots.
  void clear() {
    _hashes = Expando<PaintInputHash>('paintCache');
    _lastRoot = null;
    _lastCursor = null;
    _lastSelectionRects = null;
    _lastDecorationRects = null;
  }

  LayoutBox? getLastRoot() => _lastRoot;
  void setLastRoot(LayoutBox? root) => _lastRoot = root;

  CursorSnapshot? getLastCursor() => _lastCursor;
  void setLastCursor(CursorSnapshot? cursor) => _lastCursor = cursor;

  List<PaintRect>? getLastSelectionRects() => _lastSelectionRects;
  void setLastSelectionRects(List<PaintRect>? rects) =>
      _lastSelectionRects = rects == null ? null : List.unmodifiable(rects);

  List<DecorationRectSnapshot>? getLastDecorationRects() =>
      _lastDecorationRects;
  void setLastDecorationRects(List<DecorationRectSnapshot>? rects) =>
      _lastDecorationRects = rects == null ? null : List.unmodifiable(rects);
}

/// Create a fresh [PaintCache].
PaintCache createPaintCache() => PaintCache();
