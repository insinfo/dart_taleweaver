library;

import 'dart:math' as math;

import '../../cascade/compose.dart';
import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/style.dart';
import '../../styles/writing_mode.dart';
import '../../styles/position.dart';
import 'abs_pos_context.dart';
import 'block_margins.dart';
import 'boundary_marks.dart';
import '../../layout/text_intrinsic.dart' show IntrinsicSizesCache;
import '../../state/inline_content.dart' show hardBreakEmbedType;
import 'collect_page_fields.dart' show isCrossRefPageAtom, isPageFieldAtom;
import 'bfc_establishment.dart';
import 'float_context.dart';
import 'float_flow.dart';
import 'intrinsic_sizes_pass.dart' show computeBlockContainerIntrinsicSizes;
import 'ifc.dart';
import 'layout_box.dart';

BlockBox layoutBlockText(
    {required String key,
    required String text,
    required ownerBlockId,
    required TextShaper shaper,
    required ComputedStyle style,
    required double inlineSize,
    double blockOffset = 0,
    Hyphenator? hyphenator}) {
  final lines = layoutInlineText(
      text: text,
      ownerBlockId: ownerBlockId,
      shaper: shaper,
      style: style,
      maxInlineSize: inlineSize,
      blockOffset: 0,
      hyphenator: hyphenator);
  final blockSize = lines.fold<double>(0, (sum, line) => sum + line.blockSize);
  return BlockBox(
      key: key,
      inlineOffset: 0,
      blockOffset: blockOffset,
      inlineSize: inlineSize,
      blockSize: blockSize,
      x: 0,
      y: blockOffset,
      width: inlineSize,
      height: blockSize,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      children: lines,
      ownerBlockId: ownerBlockId);
}

/// Lay out a leaf paragraph [node] (a render node whose children are inline
/// content) into a [BlockBox] of line boxes — the production counterpart of
/// [layoutBlockText] that keeps the TS IFC's inline semantics:
///
/// - every inline-block / embed (footnote marker, inline image, unresolved
///   field, cross-reference) is ONE atomic token = one cursor/offset unit;
/// - tab embeds become tab tokens;
/// - text runs keep their own cascaded style.
/// - `text-align`, bidi reordering, tab stops and hanging trailing spaces
///   apply (the plain-text [layoutBlockText] path has none of these).
///
/// [fieldWidths] overrides the content inline size of layout-field atoms by
/// render key (the TS `patchFieldWidths` / `patchRootFieldWidths` seam: the
/// field-convergence loop grows a page-mode cross-reference's reservation so
/// the host block re-wraps against the widest resolved value).
///
/// [exclusions] are the float exclusions of the enclosing block formatting
/// context, in this box's frame (TS `ctx.floatEnv` + `paraFlowStart`): the
/// lines beside a float are narrowed (and pushed below it when not even one
/// unit fits), so the block size is the lines' extent.
BlockBox layoutBlockInline({
  required ElementBox node,
  required String key,
  required BlockId ownerBlockId,
  required TextShaper shaper,
  required ComputedStyle style,
  required double inlineSize,
  double blockOffset = 0,
  Hyphenator? hyphenator,
  Map<String, double>? fieldWidths,
  LineExclusions? exclusions,
}) {
  final spans = _collectInlineSpans(node, style, shaper,
      fieldWidths: fieldWidths,
      hyphenator: hyphenator,
      containingInlineSize: inlineSize);
  final lines = layoutInlineSpans(
    spans: spans,
    ownerBlockId: ownerBlockId,
    shaper: shaper,
    blockStyle: style,
    maxInlineSize: inlineSize,
    hyphenator: hyphenator,
    exclusions: exclusions,
  );
  final blockSize = linesBlockExtent(lines);
  return BlockBox(
      key: key,
      inlineOffset: 0,
      blockOffset: blockOffset,
      inlineSize: inlineSize,
      blockSize: blockSize,
      x: 0,
      y: blockOffset,
      width: inlineSize,
      height: blockSize,
      writingMode: style.writingMode,
      direction: style.direction,
      computedStyle: style,
      // TS `resolveRelativeOffset` (containing block-size indefinite here).
      relativeOffset: resolveRelativeOffset(
          style, style.writingMode, style.direction, inlineSize, null),
      children: lines,
      ownerBlockId: ownerBlockId);
}

/// Gap between an `outside` list marker and the item's content edge (TS
/// `bfc.ts` `markerGap`).
const double listMarkerGap = 4;

/// Lay out a leaf block (paragraph / heading / list item: inline content
/// only) as a box of its containing flow — [layoutBlockInline] plus the
/// leaf's OWN box model and its list marker (TS `bfc.ts` child placement):
///
/// - inline margins position the border box inside [inlineSize] (block
///   margins stay with the flow, which collapses them);
/// - borders and padding inset the lines (line geometry stays block-
///   relative); the inline-start side is the physical right in `rtl`;
/// - a render-baked `markerText` (list items) generates a [MarkerBox]
///   (TS "Marker generation"): an `outside` marker hangs in the inline-start
///   padding gutter at `contentEdge − markerWidth − [listMarkerGap]`, an
///   `inside` one sits at the content edge. When the marker plus gap is
///   wider than the item's own padding the gutter auto-widens to fit it, so
///   the marker never hangs outside the item's border box. The marker is
///   attached to the FIRST line (line-relative, the line's block size), so
///   it is painted with that line and travels with it through
///   fragmentation — a continuation fragment never repeats it.
///
/// [exclusions] carry the enclosing BFC's floats with their `flowOffset` at
/// this box's border-box top; the lines wrap beside them (TS `bfc.ts` /
/// `ifc.ts` float narrowing).
BlockBox layoutLeafBlock({
  required ElementBox node,
  required String key,
  required BlockId ownerBlockId,
  required TextShaper shaper,
  required ComputedStyle style,
  required double inlineSize,
  double blockOffset = 0,
  Hyphenator? hyphenator,
  Map<String, double>? fieldWidths,
  LineExclusions? exclusions,
}) {
  double len(ComputedLength l) => _resolveComputedLength(l, inlineSize);
  double border(BorderStyle s, double w) => s == BorderStyle.none ? 0.0 : w;
  final marginStart =
      _resolveComputedLengthOrAuto(style.marginInlineStart, inlineSize);
  final marginEnd =
      _resolveComputedLengthOrAuto(style.marginInlineEnd, inlineSize);
  final paddingBlockStart = len(style.paddingBlockStart);
  final paddingBlockEnd = len(style.paddingBlockEnd);
  var paddingInlineStart = len(style.paddingInlineStart);
  final paddingInlineEnd = len(style.paddingInlineEnd);
  final borderBlockStart =
      border(style.borderBlockStartStyle, style.borderBlockStartWidth);
  final borderBlockEnd =
      border(style.borderBlockEndStyle, style.borderBlockEndWidth);
  final borderInlineStart =
      border(style.borderInlineStartStyle, style.borderInlineStartWidth);
  final borderInlineEnd =
      border(style.borderInlineEndStyle, style.borderInlineEndWidth);

  // Marker generation: measure first, so the gutter can auto-widen.
  final markerText = style.markerText;
  final hasMarker = markerText != null && markerText.isNotEmpty;
  final inside = style.listStylePosition == ListStylePosition.inside;
  // The number is formatted with the ¶'s character props (Word; render
  // stamps them as `list.markerStyle` from the paragraph's `markAttrs`).
  final markerStyle = node.metadata?.list?.markerStyle;
  final markerCs =
      markerStyle == null ? style : composeComputed(markerStyle, style);
  var markerWidth = 0.0;
  if (hasMarker) {
    markerWidth = shaper
        .shape(markerText, markerCs, style.direction)
        .unbreakableRunInlineSize;
    if (!inside && markerWidth + listMarkerGap > paddingInlineStart) {
      paddingInlineStart = markerWidth + listMarkerGap;
    }
  }

  final rtl = style.direction == Direction.rtl;
  final borderBoxInlineSize =
      math.max(0.0, inlineSize - marginStart - marginEnd);
  final contentInlineSize = math.max(
      0.0,
      borderBoxInlineSize -
          borderInlineStart -
          borderInlineEnd -
          paddingInlineStart -
          paddingInlineEnd);
  // Physical left edges (the layout runs in logical horizontal coordinates;
  // vertical modes are physicalized afterwards).
  final boxX = rtl ? marginEnd : marginStart;
  final contentX = rtl
      ? borderInlineEnd + paddingInlineEnd
      : borderInlineStart + paddingInlineStart;
  final contentY = borderBlockStart + paddingBlockStart;

  final inner = layoutBlockInline(
    node: node,
    key: key,
    ownerBlockId: ownerBlockId,
    shaper: shaper,
    style: style,
    inlineSize: contentInlineSize,
    hyphenator: hyphenator,
    fieldWidths: fieldWidths,
    // The IFC frame starts at the content top (TS `paraFlowStart`).
    exclusions: exclusions == null
        ? null
        : LineExclusions(exclusions.env, exclusions.flowOffset + contentY),
  );
  final lines = <LayoutBox>[];
  for (var i = 0; i < inner.children.length; i++) {
    var line = translateLayoutBox(inner.children[i], contentX, contentY);
    if (i == 0 && hasMarker && line is LineBox) {
      final double markerX;
      if (rtl) {
        markerX = inside
            ? contentX + contentInlineSize - markerWidth
            : contentX + contentInlineSize + listMarkerGap;
      } else {
        markerX = inside ? contentX : contentX - markerWidth - listMarkerGap;
      }
      line = _withLeadingChild(
        line,
        MarkerBox(
          key: '$key:marker',
          inlineOffset: markerX - line.x,
          blockOffset: 0,
          inlineSize: markerWidth,
          blockSize: line.blockSize,
          x: markerX - line.x,
          y: 0,
          width: markerWidth,
          height: line.blockSize,
          writingMode: style.writingMode,
          direction: style.direction,
          computedStyle: markerCs,
          text: markerText,
          ownerBlockId: ownerBlockId,
        ),
      );
    }
    lines.add(line);
  }
  // The suggested paragraph-break ¶ (change tracking) at this block's last
  // line's caret position — no line space, no offset (TS `bfc.ts`
  // `boundaryMarkBoxes`).
  final markedLines = withBoundaryMarks(lines, node.metadata, shaper);
  final blockSize = borderBlockStart +
      paddingBlockStart +
      inner.blockSize +
      paddingBlockEnd +
      borderBlockEnd;
  return BlockBox(
    key: key,
    inlineOffset: boxX,
    blockOffset: blockOffset,
    inlineSize: borderBoxInlineSize,
    blockSize: blockSize,
    x: boxX,
    y: blockOffset,
    width: borderBoxInlineSize,
    height: blockSize,
    writingMode: style.writingMode,
    direction: style.direction,
    computedStyle: style,
    usedStyle: {
      'marginInlineStart': marginStart,
      'marginInlineEnd': marginEnd,
      'paddingBlockStart': paddingBlockStart,
      'paddingBlockEnd': paddingBlockEnd,
      'paddingInlineStart': paddingInlineStart,
      'paddingInlineEnd': paddingInlineEnd,
      'borderBlockStart': borderBlockStart,
      'borderBlockEnd': borderBlockEnd,
      'borderInlineStart': borderInlineStart,
      'borderInlineEnd': borderInlineEnd,
    },
    relativeOffset: inner.relativeOffset,
    children: markedLines,
    ownerBlockId: ownerBlockId,
    metadata: node.metadata,
  );
}

/// [line] with [first] prepended to its children.
LineBox _withLeadingChild(LineBox line, LayoutBox first) => LineBox(
      key: line.key,
      inlineOffset: line.inlineOffset,
      blockOffset: line.blockOffset,
      inlineSize: line.inlineSize,
      blockSize: line.blockSize,
      x: line.x,
      y: line.y,
      width: line.width,
      height: line.height,
      writingMode: line.writingMode,
      direction: line.direction,
      computedStyle: line.computedStyle,
      usedStyle: line.usedStyle,
      relativeOffset: line.relativeOffset,
      absoluteChildren: line.absoluteChildren,
      children: [first, ...line.children],
      baseline: line.baseline,
      ownerBlockId: line.ownerBlockId,
      offsetStart: line.offsetStart,
      endsWithHyphen: line.endsWithHyphen,
      isBlockBoundaryLine: line.isBlockBoundaryLine,
    );

double _resolveComputedLength(ComputedLength len, double containingInlineSize) {
  return switch (len) {
    ComputedPxLength(:final value) => value,
    ComputedPercentLength(:final value) => containingInlineSize * value / 100.0,
  };
}

double _resolveComputedLengthOrAuto(
  ComputedLengthOrAuto len,
  double containingInlineSize,
) {
  return switch (len) {
    ComputedAutoLength() => 0.0,
    ComputedLengthValue(:final value) =>
      _resolveComputedLength(value, containingInlineSize),
  };
}

/// Lay out a cascaded [ElementBox] block tree handling margins (including
/// vertical sibling margin collapsing), padding, borders, nested block
/// containers, and multi-span inline formatting contexts via [layoutInlineSpans].
///
/// Positioning (TS `bfc.ts` POSITIONING slices 2/3):
///
/// - a `position: relative` box keeps its in-flow geometry and carries a
///   physical [LayoutBox.relativeOffset] resolved from its `inset*` against
///   its containing block (inline size = the parent's content inline size,
///   block size = [containingBlockSize], `null` = indefinite);
/// - a `position: absolute` child is OUT of flow: its static position is
///   registered with the nearest absolute containing block (abc) — the root
///   or the nearest ancestor that [establishesAbsoluteContainingBlock] —
///   which lays it out in a second pass and attaches it to its
///   [LayoutBox.absoluteChildren], positioned in that box's own frame.
///
/// A definite px `block-size` overrides the content-derived block size (TS
/// `resolveExplicitBlockSizeOrNull`).
BlockBox layoutBlockTree({
  required ElementBox root,
  required TextShaper shaper,
  required double inlineSize,
  required ComputedStyle fallbackStyle,
  double blockOffset = 0,
  Hyphenator? hyphenator,
  double? containingBlockSize,
}) =>
    _layoutBlockTree(
      root: root,
      shaper: shaper,
      inlineSize: inlineSize,
      fallbackStyle: fallbackStyle,
      blockOffset: blockOffset,
      hyphenator: hyphenator,
      containingBlockSize: containingBlockSize,
      abc: AbsoluteContainingBlockScope.root(),
    );

BlockBox _layoutBlockTree({
  required ElementBox root,
  required TextShaper shaper,
  required double inlineSize,
  required ComputedStyle fallbackStyle,
  required AbsoluteContainingBlockScope abc,
  double blockOffset = 0,
  Hyphenator? hyphenator,
  double? containingBlockSize,
  double? borderBoxBlockSizeOverride,
  FloatContext? floatEnv,
  double floatOrigin = 0,
}) {
  final style = root.computedStyle ?? fallbackStyle;
  // TS `makeChildContext`: a BFC root (this call without [floatEnv]) gets a
  // fresh float environment in its own frame (its border-box top = 0) and
  // encloses its floats; any other block shares its ancestor BFC's, with
  // [floatOrigin] = its border-box top in that environment's frame.
  final ownsFloats = floatEnv == null;
  final env = floatEnv ?? FloatContext(direction: style.direction);
  final envOrigin = ownsFloats ? 0.0 : floatOrigin;

  final marginBlockStart =
      _resolveComputedLengthOrAuto(style.marginBlockStart, inlineSize);
  final marginBlockEnd =
      _resolveComputedLengthOrAuto(style.marginBlockEnd, inlineSize);
  final marginInlineStart =
      _resolveComputedLengthOrAuto(style.marginInlineStart, inlineSize);
  final marginInlineEnd =
      _resolveComputedLengthOrAuto(style.marginInlineEnd, inlineSize);

  final paddingBlockStart =
      _resolveComputedLength(style.paddingBlockStart, inlineSize);
  final paddingBlockEnd =
      _resolveComputedLength(style.paddingBlockEnd, inlineSize);
  final paddingInlineStart =
      _resolveComputedLength(style.paddingInlineStart, inlineSize);
  final paddingInlineEnd =
      _resolveComputedLength(style.paddingInlineEnd, inlineSize);

  final borderBlockStart = style.borderBlockStartStyle == BorderStyle.none
      ? 0.0
      : style.borderBlockStartWidth;
  final borderBlockEnd = style.borderBlockEndStyle == BorderStyle.none
      ? 0.0
      : style.borderBlockEndWidth;
  final borderInlineStart = style.borderInlineStartStyle == BorderStyle.none
      ? 0.0
      : style.borderInlineStartWidth;
  final borderInlineEnd = style.borderInlineEndStyle == BorderStyle.none
      ? 0.0
      : style.borderInlineEndWidth;

  final borderBoxInlineSize =
      math.max(0.0, inlineSize - marginInlineStart - marginInlineEnd);
  final contentInlineSize = math.max(
    0.0,
    borderBoxInlineSize -
        borderInlineStart -
        borderInlineEnd -
        paddingInlineStart -
        paddingInlineEnd,
  );

  final contentOriginX = borderInlineStart + paddingInlineStart;
  final contentOriginY = borderBlockStart + paddingBlockStart;

  // TS `resolveRelativeOffset`: resolved here, where both containing-block
  // axis bases are known; the geometry below stays PRE-offset.
  final relativeOffset = resolveRelativeOffset(style, style.writingMode,
      style.direction, inlineSize, containingBlockSize);

  // The definite content block-size (an explicit px / resolvable `block-size`)
  // — the block-axis percent base of children and of this box's abc.
  final explicitBlockSize = explicitSizePx(style.blockSize, inlineSize);

  final hasBlockChildren =
      root.children.any((c) => c is ElementBox && _isBlockLevel(c));

  final children = <LayoutBox>[];
  var contentHeight = 0.0;

  if (hasBlockChildren) {
    var cursorY = contentOriginY;
    // TS `bfc.ts` margin collapsing (shared with the template / table-cell
    // and document flows): siblings collapse to the larger margin; the first
    // / last child's outer margin is suppressed without a block-start /
    // block-end padding or border; empty children collapse through.
    final margins = BlockMarginCollapser(
      noTopBoundary: paddingBlockStart == 0 && borderBlockStart == 0,
      noBottomBoundary: paddingBlockEnd == 0 && borderBlockEnd == 0,
    );
    for (final child in root.children) {
      if (child is ElementBox && _displayOf(child) != Display.none) {
        final childStyle = child.computedStyle ?? style;
        // FLOAT BRANCH (TS `bfc.ts`): out of flow — no cursor advance, no
        // margin collapse. Its own BFC, placed into the shared float
        // environment at the flow cursor (TS `childBlockOffset`).
        final floatSide = FloatSide.fromFloat(childStyle.float);
        if (floatSide != null) {
          final box = layoutFloatBox(
            node: child,
            containingInlineSize: contentInlineSize,
            shaper: shaper,
            fallbackStyle: style,
            hyphenator: hyphenator,
          );
          final landing = env.placeFloat(
            side: floatSide,
            requestedBlockOffset: envOrigin + cursorY,
            inlineSize: box.inlineSize,
            blockSize: box.blockSize,
            containingInlineSize: contentInlineSize,
          );
          children.add(translateLayoutBox(
              positionFloatBox(
                  box,
                  FloatPlacement(
                      blockOffset: landing.blockOffset - envOrigin,
                      inlineOffset: landing.inlineOffset),
                  contentInlineSize),
              contentOriginX,
              0));
          continue;
        }
        // ABS-POS BRANCH (TS `bfc.ts`): out of flow — no cursor advance, no
        // margin collapse. Register the STATIC position (where the in-flow
        // algorithm would place its margin box), expressed in the abc's
        // frame, for the establishing box's second pass.
        if (childStyle.position == Position.absolute) {
          abc.pending.register(PendingAbsChild(
            node: child,
            computedStyle: childStyle,
            staticInlineOffset: abc.originInline + contentOriginX,
            staticBlockOffset: abc.originBlock + cursorY,
          ));
          continue;
        }
        final m = usedBlockMargins(childStyle, contentInlineSize);
        // CLEAR BRANCH (TS `bfc.ts`): clearance moves the child below the
        // matching floats and interrupts margin collapsing.
        var cleared = false;
        if (childStyle.clear != Clear.none) {
          final to = env.clear(
                  ClearSide.fromClear(childStyle.clear), envOrigin + cursorY) -
              envOrigin;
          if (to > cursorY) {
            cursorY = to;
            cleared = true;
          }
        }
        final at = margins.offsetBefore(cursorY, m.start, clearance: cleared);
        final childMarginInlineStart = _resolveComputedLengthOrAuto(
            childStyle.marginInlineStart, contentInlineSize);
        final laid = _layoutBlockTree(
          root: child,
          shaper: shaper,
          inlineSize: contentInlineSize,
          fallbackStyle: style,
          blockOffset: at,
          hyphenator: hyphenator,
          containingBlockSize: explicitBlockSize,
          abc: abc.forChild(childStyle,
              childInline: contentOriginX + childMarginInlineStart,
              childBlock: at),
          floatEnv: establishesNewBFC(childStyle) ? null : env,
          floatOrigin: envOrigin + at,
        );
        cursorY = margins.place(at, laid.blockSize, m.start, m.end);
        final y = laid.blockSize == 0 ? margins.emptyChildOffset : at;
        // Position child relative to this block's border box.
        final placed = BlockBox(
          key: laid.key,
          inlineOffset: contentOriginX + laid.inlineOffset,
          blockOffset: y,
          inlineSize: laid.inlineSize,
          blockSize: laid.blockSize,
          x: contentOriginX + laid.x,
          y: y,
          width: laid.width,
          height: laid.height,
          writingMode: laid.writingMode,
          direction: laid.direction,
          computedStyle: laid.computedStyle,
          usedStyle: laid.usedStyle,
          relativeOffset: laid.relativeOffset,
          absoluteChildren: laid.absoluteChildren,
          children: laid.children,
          ownerBlockId: laid.ownerBlockId,
          metadata: laid.metadata,
        );
        children.add(placed);
      }
    }
    cursorY += margins.trailing();
    contentHeight = cursorY - contentOriginY;
    // FLOAT ENCLOSURE (TS `bfc.ts`): only a BFC root encloses its floats.
    if (ownsFloats && !env.isEmpty) {
      contentHeight =
          math.max(contentHeight, env.lowestFloatBlockEdge() - contentOriginY);
    }
  } else {
    final spans = _collectInlineSpans(root, style, shaper,
        hyphenator: hyphenator, containingInlineSize: contentInlineSize);
    final lines = layoutInlineSpans(
      spans: spans,
      ownerBlockId: BlockId(root.key),
      shaper: shaper,
      blockStyle: style,
      maxInlineSize: contentInlineSize,
      blockOffset: contentOriginY,
      hyphenator: hyphenator,
      // The lines wrap beside the ancestor BFC's floats (TS `ifc.ts`
      // `effectiveLineDims`, `paraFlowStart` = the content top).
      exclusions:
          env.isEmpty ? null : LineExclusions(env, envOrigin + contentOriginY),
    );
    for (final line in lines) {
      children.add(LineBox(
        key: line.key,
        inlineOffset: contentOriginX + line.inlineOffset,
        blockOffset: line.blockOffset,
        inlineSize: line.inlineSize,
        blockSize: line.blockSize,
        x: contentOriginX + line.x,
        y: line.y,
        width: line.width,
        height: line.height,
        writingMode: line.writingMode,
        direction: line.direction,
        computedStyle: line.computedStyle,
        usedStyle: line.usedStyle,
        children: line.children,
        baseline: line.baseline,
        ownerBlockId: line.ownerBlockId,
        offsetStart: line.offsetStart,
        endsWithHyphen: line.endsWithHyphen,
        isBlockBoundaryLine: line.isBlockBoundaryLine,
      ));
    }
    contentHeight = linesBlockExtent(lines, contentOriginY);
  }

  if (explicitBlockSize != null) contentHeight = explicitBlockSize;
  var borderBoxBlockSize = borderBlockStart +
      paddingBlockStart +
      contentHeight +
      paddingBlockEnd +
      borderBlockEnd;
  if (borderBoxBlockSizeOverride != null) {
    borderBoxBlockSize = borderBoxBlockSizeOverride;
  }

  // ABS-POS SECOND PASS (TS `bfc.ts`): when THIS box owns its abc (the root
  // always, or an establishing box), drain the pending list and lay each
  // abs-pos child out against the now-resolved abc frame (this box's
  // content box, in its own frame).
  List<LayoutBox>? absoluteChildren;
  if (abc.owns) {
    final pending = abc.pending.drain();
    if (pending.isNotEmpty) {
      final contentBlockResolved = math.max(
          0.0,
          borderBoxBlockSize -
              borderBlockStart -
              paddingBlockStart -
              paddingBlockEnd -
              borderBlockEnd);
      absoluteChildren = _layoutAbsoluteChildren(
        pending,
        _ResolvedAbc(
          originInline: contentOriginX,
          originBlock: contentOriginY,
          inlineSize: contentInlineSize,
          contentBlockResolved: contentBlockResolved,
          blockPercentBase: explicitBlockSize != null && explicitBlockSize > 0
              ? contentBlockResolved
              : null,
        ),
        shaper,
        style,
        hyphenator,
      );
    }
  }

  return BlockBox(
    key: root.key,
    inlineOffset: marginInlineStart,
    blockOffset: blockOffset + marginBlockStart,
    inlineSize: borderBoxInlineSize,
    blockSize: borderBoxBlockSize,
    x: marginInlineStart,
    y: blockOffset + marginBlockStart,
    width: borderBoxInlineSize,
    height: borderBoxBlockSize,
    writingMode: style.writingMode,
    direction: style.direction,
    computedStyle: style,
    usedStyle: {
      'marginBlockStart': marginBlockStart,
      'marginBlockEnd': marginBlockEnd,
      'marginInlineStart': marginInlineStart,
      'marginInlineEnd': marginInlineEnd,
      'paddingBlockStart': paddingBlockStart,
      'paddingBlockEnd': paddingBlockEnd,
      'paddingInlineStart': paddingInlineStart,
      'paddingInlineEnd': paddingInlineEnd,
      'borderBlockStart': borderBlockStart,
      'borderBlockEnd': borderBlockEnd,
      'borderInlineStart': borderInlineStart,
      'borderInlineEnd': borderInlineEnd,
    },
    relativeOffset: relativeOffset,
    absoluteChildren: absoluteChildren,
    children: children,
    ownerBlockId: BlockId(root.key),
  );
}

/// A definite px size from a computed sizing value (`inline-size` /
/// `block-size`): a positive bare number, a px length, or a percent resolved
/// against [percentBasis] (`null` = indefinite → `null`). `auto`, the
/// intrinsic keywords and non-positive values yield `null` (TS
/// `resolveExplicitBlockSizeOrNull`).
double? explicitSizePx(Object? value, double? percentBasis) {
  final px = switch (value) {
    num() => value.toDouble(),
    ComputedLengthValue(:final value) => explicitSizePx(value, percentBasis),
    LengthValue(:final value) => explicitSizePx(value, percentBasis),
    ComputedPxLength(:final value) || PxLength(:final value) => value,
    ComputedPercentLength(:final value) ||
    PercentLength(:final value) =>
      percentBasis == null ? null : percentBasis * value / 100,
    _ => null,
  };
  return px != null && px > 0 ? px : null;
}

/// The resolved absolute containing block of the box draining its pending
/// abs-pos children (TS `ResolvedAbc`), in that box's own frame.
class _ResolvedAbc {
  /// The abc content-box inline-start / block-start.
  final double originInline;
  final double originBlock;

  /// The abc content-area inline size (definite).
  final double inlineSize;

  /// The abc content-area block size resolved at drain time (px end
  /// anchoring / auto fill).
  final double contentBlockResolved;

  /// The base block-axis PERCENT insets resolve against: the resolved size
  /// when the abc has an explicit block-size, else `null` (indefinite — a
  /// percent then computes to `auto`, CSS §10.5).
  final double? blockPercentBase;

  const _ResolvedAbc({
    required this.originInline,
    required this.originBlock,
    required this.inlineSize,
    required this.contentBlockResolved,
    required this.blockPercentBase,
  });
}

/// Lay out the abs-pos children whose abc just finished its in-flow layout
/// (TS `layoutAbsoluteChildren`):
///
/// 1. resolve the inline insets against `abc.inlineSize`, the block insets
///    against `abc.blockPercentBase` (percent) / px;
/// 2. the used inline size: `auto` with both inline insets fills the gap,
///    else an explicit size, else shrink-to-fit;
/// 3. lay the child out as its own BFC root (it owns a fresh abc for its
///    own abs-pos descendants), then resolve the used block size (`auto` with
///    both block insets fills, else explicit, else content);
/// 4. place its margin box: inset-start wins, else inset-end anchors the
///    end edge, else the captured static position.
List<LayoutBox>? _layoutAbsoluteChildren(
  List<PendingAbsChild> pending,
  _ResolvedAbc abc,
  TextShaper shaper,
  ComputedStyle fallbackStyle,
  Hyphenator? hyphenator,
) {
  final out = <LayoutBox>[];
  for (final p in pending) {
    final cs = p.computedStyle;
    final marginInline =
        _resolveComputedLengthOrAuto(cs.marginInlineStart, abc.inlineSize) +
            _resolveComputedLengthOrAuto(cs.marginInlineEnd, abc.inlineSize);
    final marginBlockStart =
        _resolveComputedLengthOrAuto(cs.marginBlockStart, abc.inlineSize);
    final marginBlockEnd =
        _resolveComputedLengthOrAuto(cs.marginBlockEnd, abc.inlineSize);

    // ── Inline axis ──
    final insetInlineStart =
        resolveInsetOrNull(cs.insetInlineStart, abc.inlineSize);
    final insetInlineEnd =
        resolveInsetOrNull(cs.insetInlineEnd, abc.inlineSize);
    final explicitInline = explicitSizePx(cs.inlineSize, abc.inlineSize);
    double usedInlineSize; // border box
    if (explicitInline == null &&
        insetInlineStart != null &&
        insetInlineEnd != null) {
      usedInlineSize = math.max(0.0,
          abc.inlineSize - insetInlineStart - insetInlineEnd - marginInline);
    } else if (explicitInline != null) {
      usedInlineSize = explicitInline + _inlineChrome(cs, abc.inlineSize);
    } else {
      // Shrink-to-fit: min(max-content, max(min-content, available)).
      final intrinsic = computeBlockContainerIntrinsicSizes(
          p.node, shaper, IntrinsicSizesCache(),
          fallbackStyle: cs);
      final available = math.max(
          0.0,
          abc.inlineSize -
              (insetInlineStart ?? 0) -
              (insetInlineEnd ?? 0) -
              marginInline);
      final content = math.min(
          intrinsic.maxContent, math.max(intrinsic.minContent, available));
      usedInlineSize = content + _inlineChrome(cs, abc.inlineSize);
    }
    final double inlinePos; // margin-box start, abc content frame
    if (insetInlineStart != null) {
      inlinePos = insetInlineStart;
    } else if (insetInlineEnd != null) {
      inlinePos =
          abc.inlineSize - insetInlineEnd - usedInlineSize - marginInline;
    } else {
      inlinePos = p.staticInlineOffset - abc.originInline;
    }

    // ── Block axis ──
    final insetBlockStart =
        resolveInsetOrNull(cs.insetBlockStart, abc.blockPercentBase);
    final insetBlockEnd =
        resolveInsetOrNull(cs.insetBlockEnd, abc.blockPercentBase);
    final explicitBlock = explicitSizePx(cs.blockSize, abc.blockPercentBase);
    final fillBlock = explicitBlock == null &&
            insetBlockStart != null &&
            insetBlockEnd != null
        ? math.max(
            0.0,
            abc.contentBlockResolved -
                insetBlockStart -
                insetBlockEnd -
                marginBlockStart -
                marginBlockEnd)
        : null;
    final laid = _layoutBlockTree(
      root: p.node,
      shaper: shaper,
      inlineSize: usedInlineSize + marginInline,
      fallbackStyle: fallbackStyle,
      hyphenator: hyphenator,
      abc: AbsoluteContainingBlockScope.root(),
      borderBoxBlockSizeOverride: fillBlock,
    );
    final double blockPos;
    if (insetBlockStart != null) {
      blockPos = insetBlockStart;
    } else if (insetBlockEnd != null) {
      blockPos = abc.contentBlockResolved -
          insetBlockEnd -
          laid.blockSize -
          marginBlockStart -
          marginBlockEnd;
    } else {
      blockPos = p.staticBlockOffset - abc.originBlock;
    }
    // `laid` sits at (marginInlineStart, marginBlockStart): translating it by
    // the margin-box origin places its border box inside the abc frame.
    out.add(translateLayoutBox(
        laid, abc.originInline + inlinePos, abc.originBlock + blockPos));
  }
  return out.isEmpty ? null : List.unmodifiable(out);
}

/// Inline padding + borders around a box's content inline size.
double _inlineChrome(ComputedStyle style, double basis) =>
    _resolveComputedLength(style.paddingInlineStart, basis) +
    _resolveComputedLength(style.paddingInlineEnd, basis) +
    (style.borderInlineStartStyle == BorderStyle.none
        ? 0.0
        : style.borderInlineStartWidth) +
    (style.borderInlineEndStyle == BorderStyle.none
        ? 0.0
        : style.borderInlineEndWidth);

List<StyledInlineSpan> _collectInlineSpans(
  ElementBox parent,
  ComputedStyle fallbackStyle,
  TextShaper shaper, {
  Map<String, double>? fieldWidths,
  Hyphenator? hyphenator,
  double containingInlineSize = 0,
}) {
  final out = <StyledInlineSpan>[];
  void walk(RenderNode node, ComputedStyle inherited) {
    if (node is TextBox) {
      out.add(StyledInlineSpan(
        text: node.text,
        style: node.computedStyle ?? inherited,
        link: node.link,
      ));
      return;
    }
    if (node is ElementBox) {
      final s = node.computedStyle ?? inherited;
      if (node.metadata?.embedType == 'tab') {
        out.add(StyledInlineSpan(text: '\t', style: s, isTab: true));
        return;
      }
      // A `<br>` / hard-break embed is a FORCED line break (TS: the IFC
      // recognizes `metadata.embedType` and emits a LINE_BREAK-shaped unit —
      // width 0, one offset unit), never an atomic token.
      if (node.metadata?.embedType == hardBreakEmbedType) {
        out.add(StyledInlineSpan(text: '', style: s, isHardBreak: true));
        return;
      }
      final display = _displayOf(node);
      if (display == Display.none) return;
      // An inline-block with BLOCK-level children establishes its own BFC
      // (TS `collectInlineTokens` lays every inline-block out with
      // `layoutBlock`): lay it out at its resolved inline size and carry the
      // result so its nested lines exist in the line tree. Still ONE atomic
      // token = one offset unit in the parent IFC.
      if (display == Display.inlineBlock &&
          node.metadata?.embedType == null &&
          node.children.any((c) => c is ElementBox && _isBlockLevel(c))) {
        final nested = _layoutInlineBlockBfc(
            node, s, shaper, hyphenator, containingInlineSize);
        out.add(StyledInlineSpan(
          text: '',
          style: s,
          isAtomic: true,
          atomicInlineSize: nested.inlineSize,
          atomicBlockSize: nested.blockSize,
          metadata: node.metadata,
          embedKey: node.key,
          nestedBlock: nested.box,
        ));
        return;
      }
      // An inline-block (e.g. the footnote call marker) or a child-less
      // embed is ONE atomic token = one cursor/offset unit, regardless of
      // its children — the TS IFC rule. Its text stays visible (display
      // text) and is measured in its own cascaded style.
      if (display == Display.inlineBlock || node.metadata?.embedType != null) {
        out.add(StyledInlineSpan(
          text: _textContent(node),
          style: s,
          isAtomic: true,
          atomicInlineSize: _atomicInlineSize(node, s, shaper,
              _isLayoutFieldAtom(node) ? (fieldWidths?[node.key]) : null),
          metadata: node.metadata,
          embedKey: node.key,
        ));
        return;
      }
      for (final child in node.children) {
        walk(child, s);
      }
    }
  }

  for (final child in parent.children) {
    walk(child, fallbackStyle);
  }
  return out;
}

/// Lays out an inline-block [node] with block children as its own BFC (TS
/// `collectInlineTokens` inline-block branch): a definite px `inline-size`
/// wins; otherwise the shrink-to-fit width `min(max-content,
/// max(min-content, available))` (CSS Sizing 3 §10.3.5). A definite px
/// `block-size` overrides the laid-out block extent.
({BlockBox box, double inlineSize, double blockSize}) _layoutInlineBlockBfc(
  ElementBox node,
  ComputedStyle style,
  TextShaper shaper,
  Hyphenator? hyphenator,
  double available,
) {
  final explicit = style.inlineSize;
  double resolved;
  if (explicit is num && explicit > 0) {
    resolved = explicit.toDouble();
  } else {
    final intrinsic = computeBlockContainerIntrinsicSizes(
        node, shaper, IntrinsicSizesCache(),
        fallbackStyle: style);
    resolved = available > 0
        ? math.min(
            intrinsic.maxContent, math.max(intrinsic.minContent, available))
        : intrinsic.maxContent;
  }
  final layoutSize = resolved > 0 ? resolved : 100.0;
  final box = layoutBlockTree(
    root: node,
    shaper: shaper,
    inlineSize: layoutSize,
    fallbackStyle: style,
    hyphenator: hyphenator,
  );
  final inlineSize = resolved > 0 ? resolved : box.width;
  final explicitBlock = style.blockSize;
  final blockSize = explicitBlock is num && explicitBlock > 0
      ? explicitBlock.toDouble()
      : box.height;
  return (box: box, inlineSize: inlineSize, blockSize: blockSize);
}

/// Whether [node] is a layout-dependent field atom (a page field or a
/// page-mode cross-reference) — the only atoms a `fieldWidths` override may
/// resize (TS `patchFieldWidths` gates on the embed type the same way).
bool _isLayoutFieldAtom(ElementBox node) =>
    isPageFieldAtom(node) || isCrossRefPageAtom(node);

/// The node's display: cascaded when available, else specified, else `null`.
Display? _displayOf(ElementBox node) =>
    node.computedStyle?.display ?? node.style.display;

/// Whether [child] forces block layout of its parent's children (TS
/// `group-children.ts` `isInlineChild` negated): every display other than
/// `inline`/`inline-block` is block-level. An UNCASCADED child with no
/// display is block-level (TS parity), except an inline embed — the render
/// layer emits embeds (images, unresolved fields, comment markers) as
/// display-less inline content, so they stay inline in a leaf paragraph.
bool _isBlockLevel(ElementBox child) {
  final display = _displayOf(child);
  if (display == null) return child.metadata?.embedType == null;
  return switch (display) {
    Display.inline ||
    Display.inlineBlock ||
    Display.none ||
    Display.contents =>
      false,
    _ => true,
  };
}

/// Concatenated descendant text of an atomic inline (its display text).
String _textContent(RenderNode node) {
  if (node is TextBox) return node.text;
  if (node is! ElementBox) return '';
  final buf = StringBuffer();
  for (final child in node.children) {
    buf.write(_textContent(child));
  }
  return buf.toString();
}

/// Inline advance of an atomic inline (TS: the inline-block's laid-out
/// inline size).
///
/// - A definite (positive px) `inline-size` wins (TS: `inlineSizePx > 0`).
/// - An inline image uses its intrinsic width.
/// - A layout-field width override ([fieldOverride], the grown reservation
///   of the field-convergence loop) replaces the shrink-to-fit content width.
/// - Otherwise the shrink-to-fit content width: each descendant text shaped
///   in ITS OWN cascaded style, plus the box's inline padding and borders.
double _atomicInlineSize(ElementBox node, ComputedStyle style,
    TextShaper shaper, double? fieldOverride) {
  final explicit = style.inlineSize;
  if (explicit is num && explicit > 0) return explicit.toDouble();
  final image = node.metadata?.image;
  if (image != null) return image.width;
  if (fieldOverride != null) return fieldOverride + atomicInlineChrome(style);

  var content = 0.0;
  void measure(RenderNode n, ComputedStyle inherited) {
    if (n is TextBox) {
      if (n.text.isEmpty) return;
      final s = n.computedStyle ?? inherited;
      content += shaper.shape(n.text, s, s.direction).unbreakableRunInlineSize;
    } else if (n is ElementBox) {
      final s = n.computedStyle ?? inherited;
      for (final c in n.children) {
        measure(c, s);
      }
    }
  }

  for (final c in node.children) {
    measure(c, style);
  }
  return content + atomicInlineChrome(style);
}

/// Inline padding + borders an atomic inline adds around its content width.
double atomicInlineChrome(ComputedStyle style) {
  double px(ComputedLength len) => len is ComputedPxLength ? len.value : 0.0;
  return px(style.paddingInlineStart) +
      px(style.paddingInlineEnd) +
      (style.borderInlineStartStyle == BorderStyle.none
          ? 0.0
          : style.borderInlineStartWidth) +
      (style.borderInlineEndStyle == BorderStyle.none
          ? 0.0
          : style.borderInlineEndWidth);
}
