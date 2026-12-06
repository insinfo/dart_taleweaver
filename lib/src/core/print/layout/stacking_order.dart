/// CSS 2.2 Appendix E (§E.2) stacking order of a box's children.
///
/// Pure port of the z-index / stacking-context partition in TS
/// `canvas-renderer.ts` (`isStackingContext`, `isPositioned`,
/// `needsStackingReorder`, `partitionStackingChildren`), shared by the canvas
/// painter and the PDF emitter so both composite in the same order.
///
/// Within a stacking context the §E.2 painting order is:
///
/// 1. negative-z stacking-context children (z < 0, ascending);
/// 2. the box's own background + borders;
/// 3–5. in-flow non-positioned descendants (blocks, floats, inline content);
/// 6. positioned descendants with z-index `auto` / `0` and z-less stacking
///    contexts (opacity / transform), in tree order;
/// 7. positive-z stacking-context children (z > 0, ascending).
///
/// Tree order is `children` first, then `absoluteChildren`. A box with no
/// stacking participant takes the plain document-order path
/// ([needsStackingReorder] is `false`), byte-identical to a painter that
/// knows nothing about positioning.
library;

import '../../styles/computed_style.dart';
import '../../styles/position.dart';
import 'layout_box.dart';
import 'page_box.dart';

/// A box's children partitioned into the §E.2 buckets (TS
/// `StackingPartition`).
class StackingPartition {
  /// Bucket 1: negative-z stacking contexts, z ascending (tree-order ties).
  final List<LayoutBox> negZ;

  /// Buckets 3–5: non-positioned, non-stacking children (tree order).
  final List<LayoutBox> inFlow;

  /// Bucket 6: positioned z auto|0 + z-less stacking contexts (tree order).
  final List<LayoutBox> bucket6;

  /// Bucket 7: positive-z stacking contexts, z ascending (tree-order ties).
  final List<LayoutBox> posZ;

  const StackingPartition({
    required this.negZ,
    required this.inFlow,
    required this.bucket6,
    required this.posZ,
  });
}

/// The in-flow children of a container box (multicolumn columns for a
/// [MultiColumnBox]); `const []` for leaves.
List<LayoutBox> stackingChildrenOf(LayoutBox box) => switch (box) {
      BlockBox(:final children) => children,
      LineBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      PageBox(:final children) => children,
      MultiColumnBox(:final columns) => columns,
      _ => const <LayoutBox>[],
    };

/// Whether [box] establishes a stacking context (TS `isStackingContext`).
bool isStackingContextBox(LayoutBox box) =>
    box.stackingContextRole == StackingContextRole.self;

/// Whether [box] is positioned (`relative` / `absolute`; TS
/// `isPositioned`). A box without a computed style is static.
bool isPositionedBox(LayoutBox box) {
  final cs = box.computedStyle;
  return cs is ComputedStyle &&
      (cs.position == Position.relative || cs.position == Position.absolute);
}

/// Whether any direct child or abs-pos child of [box] participates in
/// stacking order (TS `needsStackingReorder`). `false` is the common path.
bool needsStackingReorder(LayoutBox box) {
  final abs = box.absoluteChildren;
  if (abs != null && abs.isNotEmpty) return true;
  for (final c in stackingChildrenOf(box)) {
    if (isStackingContextBox(c) || isPositionedBox(c)) return true;
  }
  return false;
}

/// Partition [box]'s children + abs-pos children into the §E.2 buckets (TS
/// `partitionStackingChildren`). The numeric-z buckets are stably sorted by
/// z ascending with a document-order tiebreak.
StackingPartition partitionStackingChildren(LayoutBox box) {
  final negZ = <(LayoutBox, num, int)>[];
  final posZ = <(LayoutBox, num, int)>[];
  final inFlow = <LayoutBox>[];
  final bucket6 = <LayoutBox>[];
  var order = 0;
  void classify(LayoutBox c) {
    final cs = c.computedStyle;
    final z = cs is ComputedStyle ? cs.zIndex : null;
    final sc = isStackingContextBox(c);
    if (sc && z is num && z < 0) {
      negZ.add((c, z, order++));
    } else if (sc && z is num && z > 0) {
      posZ.add((c, z, order++));
    } else if (isPositionedBox(c) || sc) {
      bucket6.add(c);
      order++;
    } else {
      inFlow.add(c);
      order++;
    }
  }

  for (final c in stackingChildrenOf(box)) {
    classify(c);
  }
  for (final c in box.absoluteChildren ?? const <LayoutBox>[]) {
    classify(c);
  }
  int byZThenOrder((LayoutBox, num, int) a, (LayoutBox, num, int) b) =>
      a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3);
  negZ.sort(byZThenOrder);
  posZ.sort(byZThenOrder);
  return StackingPartition(
    negZ: [for (final e in negZ) e.$1],
    inFlow: inFlow,
    bucket6: bucket6,
    posZ: [for (final e in posZ) e.$1],
  );
}
