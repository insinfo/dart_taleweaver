/// Build the inline [RenderNode] for a `footnote-anchor` embed — the
/// superscript call marker (a raised, reduced-size number, e.g. a small "1").
///
/// The displayed number comes from the footnote numbering module
/// (`footnoteNumbers`), keyed by the anchor's `properties.contentBlockId`.
///
/// Marker geometry (Google Docs parity):
///  - **Reduced font-size.** `font-size: 0.75em` of the surrounding text — the
///    established superscript scale (close to the browser `<sup>` 0.83em
///    default). Expressed as an `em` [Length] so the cascade resolves it as a
///    fraction of the font-size.
///  - **Raised baseline.** `verticalAlign: super` — true superscript: the
///    marker's baseline is raised relative to the surrounding text.
///
/// Cursor semantics: the marker is ONE inline-block [ElementBox] = exactly one
/// state-model cursor stop (one offset unit), identical to every other embed.
/// Giving it visible text content does NOT change its offset contribution —
/// the inline formatting context treats an inline-block as one atom
/// regardless of its children.
///
/// Port of `render/footnote-marker.ts`.
library;

import '../styles/length.dart';
import '../styles/style.dart';
import 'layout_metadata.dart';
import 'render_node.dart';

/// Reduced font-size scale for the marker, relative to the surrounding text —
/// the established superscript scale.
const double footnoteMarkerFontScale = 0.75;

const Length _markerFontSize = Length.em(footnoteMarkerFontScale);

/// The text rendered when an anchor's number is missing from the numbering
/// map.
///
/// This should not happen for a valid anchor — every anchor in the main
/// document is collected by `collectFootnoteAnchors`, so every anchor has a
/// number. Rendering `"?"` instead of crashing keeps a transient
/// inconsistency (e.g. a mid-operation render) visible-but-survivable.
const String footnoteMarkerMissingText = '?';

/// Build the superscript call-marker [RenderNode] for a footnote anchor.
///
/// - [key]: the inline RenderNode key (`${blockId}/inline/${i}`), stable
///   across re-renders of the block.
/// - [itemStyle]: the embed item's own attr-derived style. Footnote anchors
///   carry no wrap attrs today, so this is typically empty — but its non-null
///   fields win over the marker defaults (same precedence as plain embeds).
/// - [formatted]: the displayed number string (`FootnoteNumber.formatted`),
///   or `null` when the anchor is absent from the numbering map.
/// - [metadata]: the embed metadata (`embedType` + `contentBlockId`) so the
///   marker box stays recognizable as a footnote-anchor embed for downstream
///   cursor/hit-test/editing.
ElementBox buildFootnoteMarker(
  String key,
  Style itemStyle,
  String? formatted, [
  LayoutBoxMetadata? metadata,
]) {
  final text = formatted ?? footnoteMarkerMissingText;
  // Marker container: inline-block (one atomic IFC token = one cursor stop),
  // reduced font-size + raised via verticalAlign. Defaults FIRST so a future
  // per-anchor `itemStyle` can override them.
  final markerStyle = _withMarkerDefaults(itemStyle);
  // The number text is a normal inline child of the marker; it inherits the
  // reduced font-size from the marker container during cascade.
  final numberText = createTextBox('$key/marker-text', const Style(), text);
  return createElementBox(key, markerStyle, [numberText], metadata);
}

/// `{display: inline-block, fontSize: 0.75em, verticalAlign: super,
/// ...itemStyle}` — every non-null field of [s] overrides the defaults.
Style _withMarkerDefaults(Style s) => Style(
      display: s.display ?? Display.inlineBlock,
      writingMode: s.writingMode,
      direction: s.direction,
      inlineSize: s.inlineSize,
      blockSize: s.blockSize,
      minInlineSize: s.minInlineSize,
      minBlockSize: s.minBlockSize,
      maxInlineSize: s.maxInlineSize,
      maxBlockSize: s.maxBlockSize,
      boxSizing: s.boxSizing,
      marginBlockStart: s.marginBlockStart,
      marginBlockEnd: s.marginBlockEnd,
      marginInlineStart: s.marginInlineStart,
      marginInlineEnd: s.marginInlineEnd,
      paddingBlockStart: s.paddingBlockStart,
      paddingBlockEnd: s.paddingBlockEnd,
      paddingInlineStart: s.paddingInlineStart,
      paddingInlineEnd: s.paddingInlineEnd,
      borderBlockStartWidth: s.borderBlockStartWidth,
      borderBlockEndWidth: s.borderBlockEndWidth,
      borderInlineStartWidth: s.borderInlineStartWidth,
      borderInlineEndWidth: s.borderInlineEndWidth,
      borderBlockStartStyle: s.borderBlockStartStyle,
      borderBlockEndStyle: s.borderBlockEndStyle,
      borderInlineStartStyle: s.borderInlineStartStyle,
      borderInlineEndStyle: s.borderInlineEndStyle,
      borderBlockStartColor: s.borderBlockStartColor,
      borderBlockEndColor: s.borderBlockEndColor,
      borderInlineStartColor: s.borderInlineStartColor,
      borderInlineEndColor: s.borderInlineEndColor,
      backgroundColor: s.backgroundColor,
      fontFamily: s.fontFamily,
      fontSize: s.fontSize ?? _markerFontSize,
      fontWeight: s.fontWeight,
      fontStyle: s.fontStyle,
      underline: s.underline,
      lineThrough: s.lineThrough,
      lineHeight: s.lineHeight,
      color: s.color,
      whiteSpace: s.whiteSpace,
      verticalAlign: s.verticalAlign ?? VerticalAlign.superAlign,
      textAlign: s.textAlign,
      textIndent: s.textIndent,
      textWrap: s.textWrap,
      hyphens: s.hyphens,
      language: s.language,
      hyphenateLimitChars: s.hyphenateLimitChars,
      overflowWrap: s.overflowWrap,
      letterSpacing: s.letterSpacing,
      wordSpacing: s.wordSpacing,
      textTransform: s.textTransform,
      fontFeatureSettings: s.fontFeatureSettings,
      tabStops: s.tabStops,
      defaultTabStop: s.defaultTabStop,
      float: s.float,
      clear: s.clear,
      breakBefore: s.breakBefore,
      breakAfter: s.breakAfter,
      breakInside: s.breakInside,
      widows: s.widows,
      orphans: s.orphans,
      listStyleType: s.listStyleType,
      listStylePosition: s.listStylePosition,
      markerText: s.markerText,
      position: s.position,
      insetBlockStart: s.insetBlockStart,
      insetBlockEnd: s.insetBlockEnd,
      insetInlineStart: s.insetInlineStart,
      insetInlineEnd: s.insetInlineEnd,
      zIndex: s.zIndex,
      transform: s.transform,
      transformOrigin: s.transformOrigin,
      opacity: s.opacity,
    );
