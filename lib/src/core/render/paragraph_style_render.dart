/// Render-time cascade of named styles and Word paragraph formatting.
///
/// Called by `render.dart` for every block: a text block (one with inline
/// content) gets
///
/// 1. its paragraph style's paragraph attrs merged UNDER its direct attrs —
///    the component reads the merged bag, so alignment / spacing / indents
///    of a style behave exactly like direct formatting;
/// 2. its paragraph style's character attrs as the block's own character
///    style (the runs inherit it; their direct attrs still win);
/// 3. the Word paragraph extras ([paragraphFormatStyle]: exact / at-least
///    line spacing, keep rules, widow control, borders, shading).
///
/// Runs resolve their character style ([styledRunAttrs]) under their direct
/// attrs. A document without a style table and without the extras renders
/// exactly as before (identical attrs, an empty overlay).
library;

import '../cascade/attr_registry.dart';
import '../components/paragraph_format_attrs.dart';
import '../state/attrs.dart';
import '../state/block.dart';
import '../state/named_styles.dart';
import '../styles/style.dart';
import 'render_node.dart';

/// The attrs a block's component renders from (see library doc, step 1).
ReadonlyAttrs paragraphViewAttrs(Map<String, NamedStyle> styles, Block block) {
  if (block.inlineContent == null) return block.attrs;
  return styledBlockAttrs(styles, block);
}

/// [rendered] (a text block's box) with steps 2 and 3 of the library doc
/// applied. Returns [rendered] itself when nothing changes.
RenderNode withParagraphFormatting(
  RenderNode rendered,
  Map<String, NamedStyle> styles,
  Block block,
  ReadonlyAttrs viewAttrs,
  AttrRegistry registry,
) {
  if (rendered is! ElementBox || block.inlineContent == null) return rendered;
  final run = paragraphStyleRunAttrs(styles, block);
  final format = paragraphFormatStyle(viewAttrs);
  final hasRun = run.isNotEmpty;
  final hasFormat = !identical(format, const Style()) && _sets(format);
  if (!hasRun && !hasFormat) return rendered;
  var style = rendered.style;
  if (hasRun) style = style.overlay(registry.applyAll(run));
  if (hasFormat) style = style.overlay(format);
  return ElementBox(
    key: rendered.key,
    style: style,
    children: rendered.children,
    computedStyle: rendered.computedStyle,
    metadata: rendered.metadata,
  );
}

/// The run attrs an inline item cascades from: its character style under
/// its direct attrs.
ReadonlyAttrs runViewAttrs(
        Map<String, NamedStyle> styles, ReadonlyAttrs itemAttrs) =>
    styledRunAttrs(styles, itemAttrs);

bool _sets(Style s) =>
    s.lineHeight != null ||
    s.breakAfter != null ||
    s.breakInside != null ||
    s.widows != null ||
    s.backgroundColor != null ||
    s.borderBlockStartStyle != null ||
    s.borderBlockEndStyle != null ||
    s.borderInlineStartStyle != null ||
    s.borderInlineEndStyle != null;
