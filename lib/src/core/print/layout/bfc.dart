library;

import 'dart:math' as math;

import '../../layout/hyphenator.dart';
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/length.dart';
import '../../styles/style.dart';
import 'block_margins.dart';
import '../../layout/text_intrinsic.dart' show IntrinsicSizesCache;
import '../../state/inline_content.dart' show hardBreakEmbedType;
import 'collect_page_fields.dart' show isCrossRefPageAtom, isPageFieldAtom;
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
  );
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
BlockBox layoutBlockTree({
  required ElementBox root,
  required TextShaper shaper,
  required double inlineSize,
  required ComputedStyle fallbackStyle,
  double blockOffset = 0,
  Hyphenator? hyphenator,
}) {
  final style = root.computedStyle ?? fallbackStyle;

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
        final m = usedBlockMargins(childStyle, contentInlineSize);
        final at = margins.offsetBefore(cursorY, m.start);
        final laid = layoutBlockTree(
          root: child,
          shaper: shaper,
          inlineSize: contentInlineSize,
          fallbackStyle: style,
          blockOffset: at,
          hyphenator: hyphenator,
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
          children: laid.children,
          ownerBlockId: laid.ownerBlockId,
        );
        children.add(placed);
      }
    }
    cursorY += margins.trailing();
    contentHeight = cursorY - contentOriginY;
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
      contentHeight += line.blockSize;
    }
  }

  final borderBoxBlockSize = borderBlockStart +
      paddingBlockStart +
      contentHeight +
      paddingBlockEnd +
      borderBlockEnd;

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
    children: children,
    ownerBlockId: BlockId(root.key),
  );
}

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
