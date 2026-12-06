/// CSS 9.5 floats in a block formatting context's flow.
///
/// Port of the float / clear branches of TS `bfc.ts` `layoutBlock` for the
/// Dart pipeline, which lays every top-level flow block out on its own and
/// stacks the results ([LayoutDriver], `VirtualLayoutTree`):
///
/// - a floated child (`float: inline-start | inline-end`, e.g. an image whose
///   `wrap` attr maps to a float) is OUT of flow: it is placed into the BFC's
///   [FloatContext] at the flow cursor (TS `childBlockOffset`, before the next
///   sibling's collapsed margin) and does not advance the flow;
/// - a following in-flow block that does not establish a new BFC wraps its
///   lines beside the active floats ([LineExclusions]); a BFC root (a table,
///   `flow-root`, …) gets a fresh float environment, exactly like TS (it is
///   NOT shortened to avoid the floats);
/// - `clear` moves a block below the matching floats (clearance interrupts
///   margin collapsing);
/// - the BFC root encloses its floats (its block size reaches the lowest
///   float edge).
///
/// Cross-page float PUSHING (TS `enableFloatPushing`, the virtualized fast
/// path): a float landing at a document offset listed in `pushedFloats` is
/// deferred there — it is invisible (to `clear` and float placement) to the
/// flow above that offset, the lines it lands beside narrow, and its box is
/// emitted after the in-flow block the flow passes it in (so a page walk in
/// child order meets it on its landing page). The landing offsets come from
/// [paginateBlock]'s float fixpoint.
library;

import 'dart:math' as math;

import '../../layout/hyphenator.dart';
import '../../layout/text_intrinsic.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../styles/writing_mode.dart';
import 'bfc.dart';
import 'bfc_establishment.dart';
import 'block_margins.dart';
import 'float_context.dart';
import 'intrinsic_sizes_pass.dart';
import 'layout_box.dart';

/// The stacked flow of one BFC root ([stackFlowBlocks]).
class FlowStack {
  /// The positioned children in flow order (floats at their source position;
  /// a pushed float after the in-flow child its landing falls in).
  final List<LayoutBox> children;

  /// Index into the stacked nodes of each of [children].
  final List<int> sourceIndices;

  /// The in-flow block size (floats excluded; TS `inFlowConsumed`).
  final double inFlowBlockSize;

  /// The block size enclosing the floats too (TS BFC float enclosure).
  final double blockSize;

  /// Whether any float was placed.
  final bool hasFloats;

  const FlowStack({
    required this.children,
    required this.sourceIndices,
    required this.inFlowBlockSize,
    required this.blockSize,
    required this.hasFloats,
  });
}

/// Whether any of [nodes] floats or clears (TS `hasFloatOrClear`): the
/// float machinery (and float pushing) is only engaged for such flows.
bool flowHasFloatOrClear(Iterable<ElementBox> nodes) {
  for (final n in nodes) {
    final cs = n.computedStyle;
    if (cs == null) continue;
    if (cs.float != Float.none || cs.clear != Clear.none) return true;
  }
  return false;
}

/// The logical float side of [node] (`null` = in flow).
FloatSide? floatSideOf(ElementBox node) {
  final cs = node.computedStyle;
  if (cs == null) return null;
  return FloatSide.fromFloat(cs.float);
}

/// Stacks [nodes] (the in-flow and floated children of one BFC root of
/// content inline size [inlineSize]) vertically, collapsing adjacent block
/// margins (the root has no block boundary, TS `bfc.ts`), placing floats and
/// applying `clear`.
///
/// - [layoutInFlow] lays out node `i` at the origin; its [LineExclusions]
///   (`flowOffset` = the box's border-box top in this flow) is non-null when
///   a float reaches the block (a BFC-root child never gets one).
/// - [layoutFloat] lays out floated node `i` at the origin (its own BFC).
/// - [placeInFlow] moves an in-flow box to block offset `y`.
///
/// [floats] `false` stacks floated nodes in flow (contexts without float
/// layout, e.g. the multi-column fit). [direction] is the BFC root's.
FlowStack stackFlowBlocks({
  required List<ElementBox> nodes,
  required double inlineSize,
  required LayoutBox Function(int index, LineExclusions? exclusions)
      layoutInFlow,
  required LayoutBox Function(int index) layoutFloat,
  required LayoutBox Function(LayoutBox box, double y) placeInFlow,
  Direction direction = Direction.ltr,
  bool floats = true,
  Map<String, double> pushedFloats = const {},
}) {
  final env = FloatContext(direction: direction);
  final margins =
      BlockMarginCollapser(noTopBoundary: true, noBottomBoundary: true);
  final children = <LayoutBox>[];
  final sourceIndices = <int>[];
  var cursor = 0.0;
  var hasFloats = false;

  // Pushed floats not yet in the environment, in source order.
  final pending = <({int index, LayoutBox box, FloatSide side, double at})>[];

  LayoutBox place(
      FloatContext into, LayoutBox box, FloatSide side, double requested) {
    final landing = into.placeFloat(
      side: side,
      requestedBlockOffset: requested,
      inlineSize: box.inlineSize,
      blockSize: box.blockSize,
      containingInlineSize: inlineSize,
    );
    return positionFloatBox(box, landing, inlineSize);
  }

  // Places every pending pushed float whose landing is at or above [y].
  void flushPending(double y) {
    while (pending.isNotEmpty && pending.first.at <= y) {
      final p = pending.removeAt(0);
      children.add(place(env, p.box, p.side, p.at));
      sourceIndices.add(p.index);
    }
  }

  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    final style = node.computedStyle;
    final side = floats ? floatSideOf(node) : null;
    if (side != null) {
      // FLOAT BRANCH: out of normal flow — no cursor advance, no margin
      // collapse (TS `bfc.ts`).
      hasFloats = true;
      final box = layoutFloat(i);
      final pushedTo = pushedFloats[node.key];
      if (pushedTo != null && pushedTo > cursor) {
        // Landing order: by landing offset, source order among equals.
        var at = pending.length;
        while (at > 0 && pending[at - 1].at > pushedTo) {
          at--;
        }
        pending.insert(at, (index: i, box: box, side: side, at: pushedTo));
        continue;
      }
      flushPending(cursor);
      children.add(place(env, box, side, cursor));
      sourceIndices.add(i);
      continue;
    }

    final m = usedBlockMargins(style, inlineSize);
    // CLEAR BRANCH (TS `bfc.ts`): clearance moves the block below the
    // matching floats and interrupts margin collapsing.
    var cleared = false;
    if (floats && style != null && style.clear != Clear.none) {
      flushPending(cursor);
      final to = env.clear(ClearSide.fromClear(style.clear), cursor);
      if (to > cursor) {
        cursor = to;
        cleared = true;
      }
    }
    final y = margins.offsetBefore(cursor, m.start, clearance: cleared);
    flushPending(y);

    LineExclusions? exclusions;
    if (floats &&
        style != null &&
        !establishesNewBFC(style) &&
        (!env.isEmpty || pending.isNotEmpty)) {
      // A pushed float landing inside this block narrows the lines beside
      // it, without being visible above its landing.
      var lineEnv = env;
      if (pending.isNotEmpty) {
        lineEnv = env.copy();
        for (final p in pending) {
          place(lineEnv, p.box, p.side, p.at);
        }
      }
      if (lineEnv.lowestFloatBlockEdge() > y) {
        exclusions = LineExclusions(lineEnv, y);
      }
    }

    final box = layoutInFlow(i, exclusions);
    cursor = margins.place(y, box.blockSize, m.start, m.end);
    children.add(
        placeInFlow(box, box.blockSize == 0 ? margins.emptyChildOffset : y));
    sourceIndices.add(i);
    // Pushed floats landing INSIDE this block: the flow has passed them.
    while (pending.isNotEmpty && pending.first.at < cursor) {
      flushPending(pending.first.at);
    }
  }
  flushPending(double.infinity);

  final inFlow = cursor + margins.trailing();
  return FlowStack(
    children: children,
    sourceIndices: sourceIndices,
    inFlowBlockSize: inFlow,
    blockSize: math.max(inFlow, env.lowestFloatBlockEdge()),
    hasFloats: hasFloats,
  );
}

/// [box] (laid out at the origin) moved to its float [landing] in a BFC of
/// content inline size [containingInlineSize]: the logical inline offset is
/// mirrored to the physical x in the box's own direction (TS `withOffsets`).
LayoutBox positionFloatBox(
    LayoutBox box, FloatPlacement landing, double containingInlineSize) {
  final x = box.direction == Direction.rtl
      ? containingInlineSize - landing.inlineOffset - box.inlineSize
      : landing.inlineOffset;
  return translateLayoutBox(box, x - box.x, landing.blockOffset - box.y);
}

/// Lays out a floated element at the origin (TS `sizeFloat`): its own BFC,
/// shrink-to-fit unless it has a definite inline size, an explicit block
/// size honored. An image float is its [ImageBox].
LayoutBox layoutFloatBox({
  required ElementBox node,
  required double containingInlineSize,
  required TextShaper shaper,
  required ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
  IntrinsicSizesCache? intrinsics,
}) {
  final style = node.computedStyle ?? fallbackStyle;
  final image = node.metadata?.image;
  if (image != null) {
    final w =
        explicitSizePx(style.inlineSize, containingInlineSize) ?? image.width;
    final h =
        explicitSizePx(style.blockSize, containingInlineSize) ?? image.height;
    return ImageBox(
      key: node.key,
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: w,
      blockSize: h,
      x: 0,
      y: 0,
      width: w,
      height: h,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      src: image.src,
      alt: image.alt,
    );
  }
  final explicit = explicitSizePx(style.inlineSize, containingInlineSize);
  final double width;
  if (explicit != null) {
    width = explicit;
  } else {
    final sizes = computeBlockContainerIntrinsicSizes(
        node, shaper, intrinsics ?? createIntrinsicSizesCache(),
        fallbackStyle: fallbackStyle);
    width = math.min(
        sizes.maxContent, math.max(sizes.minContent, containingInlineSize));
  }
  return layoutBlockTree(
    root: node,
    shaper: shaper,
    inlineSize: width,
    fallbackStyle: fallbackStyle,
    hyphenator: hyphenator,
  );
}
