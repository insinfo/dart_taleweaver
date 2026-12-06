/// Build the inline [RenderNode] for a `cross-reference` embed — the resolved
/// field ATOM.
///
/// A cross-reference renders its RESOLVED string (the target's list number,
/// its bookmarked text, a page number, a page placeholder, or the
/// broken-reference text) as ONE `display: inline-block` [ElementBox] holding
/// exactly one [TextBox] child. The inline formatting context emits a single
/// atomic token per inline-block regardless of its children, so the field is
/// exactly one cursor stop — matching the state model's 1-unit offset for an
/// `EmbedItem`. A bare `createTextBox(resolved)` would tokenize the string
/// into `len(text)` tokens and drift every offset after the field by
/// `len - 1`, corrupting cursor/hit-test (and the digital selection bridge,
/// which counts `[data-inline-embed]` atoms as one unit).
///
/// Mirrors the `CROSS_REFERENCE_EMBED_TYPE` branch of TS
/// `render/render-core.ts` (`expandInlineItems`); the marker builder is split
/// out like [buildFootnoteMarker] (`render/footnote_marker.dart`).
library;

import '../styles/length.dart';
import '../styles/style.dart';
import 'layout_metadata.dart';
import 'render_node.dart';

/// Build the cross-reference atom for inline render key [key]
/// (`${blockId}/inline/${i}`).
///
/// - [itemStyle]: the embed item's own attr-derived style. Every field is
///   kept except `display`, which is FORCED to `inline-block`: the single-token
///   atomicity is load-bearing for the offset accounting, not a stylistic
///   default (TS spreads `display: "inline-block"` LAST — unlike the footnote
///   marker, whose defaults-first order lets `itemStyle` override `display`).
/// - [text]: the resolved display string. It becomes the lone child TextBox
///   keyed `${key}/0`, with an EMPTY style: it inherits font/etc. from the
///   atom's cascade (re-applying [itemStyle] would double-apply em-relative
///   properties, e.g. a `1.5em` font size compounding to 2.25x).
/// - [metadata]: `embedType: "cross-reference"` plus the field properties the
///   downstream passes read (`targetId` in every mode for the PDF /GoTo link;
///   `refMode`/`numberStyle` for the page-mode late-binding seam).
ElementBox buildCrossReferenceAtom(
  String key,
  Style itemStyle,
  String text,
  LayoutBoxMetadata metadata,
) {
  return createElementBox(
    key,
    _asInlineBlock(itemStyle),
    [createTextBox('$key/0', const Style(), text)],
    metadata,
  );
}

/// Build the atom for a comment-range marker embed (`comment-start` /
/// `comment-end`) at inline render key [key]: a ZERO-WIDTH, childless
/// `display: inline-block` box — one IFC token (the marker's 1-unit state
/// offset) that paints nothing. TS spreads `{...itemStyle, inlineSize: 0,
/// display: "inline-block"}`, so both overrides win over [itemStyle].
ElementBox buildCommentMarkerAtom(
  String key,
  Style itemStyle,
  LayoutBoxMetadata metadata,
) {
  return createElementBox(
    key,
    _asInlineBlock(itemStyle, inlineSize: const Length.px(0)),
    const [],
    metadata,
  );
}

/// `{...s, display: inline-block}` — `display` always wins (and
/// [inlineSize], when given).
Style _asInlineBlock(Style s, {Object? inlineSize}) => Style(
      display: Display.inlineBlock,
      writingMode: s.writingMode,
      direction: s.direction,
      inlineSize: inlineSize ?? s.inlineSize,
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
      fontSize: s.fontSize,
      fontWeight: s.fontWeight,
      fontStyle: s.fontStyle,
      underline: s.underline,
      lineThrough: s.lineThrough,
      lineHeight: s.lineHeight,
      color: s.color,
      whiteSpace: s.whiteSpace,
      verticalAlign: s.verticalAlign,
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
