/// Late binding of layout-dependent field values (page-number, page-count,
/// page-mode cross-references).
///
/// Two seams:
///
/// - [substituteLayoutFields] — port of
///   `packages/print/src/layout/substitute-layout-fields.ts`: spine-clone a
///   render tree, replacing each field atom's placeholder text with its value.
/// - [substituteFieldRunsOnPage] — the Dart layout-box counterpart used after
///   pagination: field atoms are laid out as single atomic [TextRunBox]es that
///   carry the atom's [TextRunBox.metadata], so the value is bound on the
///   PAGINATED geometry without re-running the inline formatting context.
library;

import '../../state/section_layout.dart' show PageLabel, formatPageNumber;
import '../../layout/text_shaper.dart';
import '../../render/render_node.dart';
import '../../render/resolve_cross_reference.dart'
    show brokenCrossReferenceText;
import '../../state/block_id.dart';
import '../../styles/computed_style.dart';
import '../../styles/format_counter.dart';
import '../../styles/writing_mode.dart';
import 'bfc.dart' show atomicInlineChrome;
import 'collect_page_fields.dart';
import 'layout_box.dart';
import 'page_box.dart';
import 'page_of_field_target.dart';

// ---------------------------------------------------------------------------
// Render-tree substitution (TS substituteLayoutFields)
// ---------------------------------------------------------------------------

/// Spine-clone [body] to each layout-field atom, replacing its placeholder
/// text with the value for page [pageIndex] (0-based):
///
/// - page-field `page-number` -> `formatCounter(pageIndex + 1, numberStyle)`;
/// - page-field `page-count` -> `globalFieldValues[embedKey]` (absent -> the
///   placeholder is left unchanged, never a fabricated digit);
/// - page-mode cross-reference -> `globalFieldValues[embedKey]`, the `''`
///   broken-ref sentinel mapping to [brokenCrossReferenceText] (absent ->
///   unchanged).
///
/// Nodes not on a path to a substituted field keep their identity; returns
/// the SAME [body] when nothing changed. A malformed atom (not exactly one
/// text child) is left unchanged.
ElementBox substituteLayoutFields(
  ElementBox body,
  int pageIndex,
  Map<String, String> globalFieldValues,
) =>
    _substNode(body, pageIndex, globalFieldValues) as ElementBox;

RenderNode _substNode(
    RenderNode node, int pageIndex, Map<String, String> globals) {
  if (node is! ElementBox) return node;
  String? value;
  var isField = false;
  if (isPageFieldAtom(node)) {
    isField = true;
    final md = node.metadata!;
    value = md.fieldKind == 'page-number'
        ? formatCounter(pageIndex + 1, md.numberStyle ?? 'decimal')
        : globals[node.key];
  } else if (isCrossRefPageAtom(node)) {
    isField = true;
    final raw = globals[node.key];
    value = raw == null ? null : (raw.isEmpty ? brokenCrossReferenceText : raw);
  }
  if (isField) {
    if (value == null) return node;
    if (node.children.length != 1 || node.children.single is! TextBox) {
      return node; // malformed atom: leave unchanged rather than mangle it
    }
    final child = node.children.single as TextBox;
    if (child.text == value) return node;
    return node.copyWith(children: [
      TextBox(
        key: child.key,
        style: child.style,
        text: value,
        computedStyle: child.computedStyle,
        link: child.link,
        marks: child.marks,
      ),
    ]);
  }
  var changed = false;
  final next = <RenderNode>[];
  for (final child in node.children) {
    final n = _substNode(child, pageIndex, globals);
    if (!identical(n, child)) changed = true;
    next.add(n);
  }
  return changed ? node.copyWith(children: next) : node;
}

// ---------------------------------------------------------------------------
// Layout-box substitution
// ---------------------------------------------------------------------------

/// Resolves the display text of a layout-field run on page [pageIndex], or
/// `null` when [run] is not a layout field (left untouched).
typedef FieldRunValue = String? Function(TextRunBox run, int pageIndex);

/// Whether [run] was laid out from a page-mode cross-reference atom.
bool isCrossRefPageRun(TextRunBox run) {
  final md = run.metadata;
  return md != null &&
      md.embedType == 'cross-reference' &&
      md.refMode == 'page';
}

/// Whether [run] was laid out from a `page-field` atom.
bool isPageFieldRun(TextRunBox run) {
  final md = run.metadata;
  return md != null && md.embedType == 'page-field' && md.fieldKind != null;
}

/// The standard [FieldRunValue] over a paginated layout:
///
/// - page-mode cross-reference: `globalFieldValues[embedKey]` when present
///   (the convergence loop's resolution), else the target's page resolved
///   through [plan] / [parentOf] ([pageOfFieldTarget]), formatted with the
///   field's `numberStyle`; unresolvable or target-less ->
///   [brokenCrossReferenceText];
/// - page-field `page-number` -> `pageIndex + 1`; `page-count` ->
///   [totalPages] (both formatted with the field's `numberStyle`).
FieldRunValue layoutFieldRunResolver({
  required PageSpanIndex plan,
  required int totalPages,
  BlockParentLookup? parentOf,
  Map<String, String> globalFieldValues = const {},
  PageLabel? Function(int pageIndex)? pageLabelOf,
}) {
  // The displayed number of a page: its section label (restart + section
  // format for a field without an explicit style), else `pageIndex + 1`.
  String pageText(int pageIndex, String numberStyle) {
    final label = pageLabelOf?.call(pageIndex);
    if (label == null) return formatCounter(pageIndex + 1, numberStyle);
    final style = numberStyle == 'decimal' ? label.format : numberStyle;
    return formatPageNumber(label.number, style);
  }

  return (run, pageIndex) {
    final md = run.metadata;
    if (md == null) return null;
    final numberStyle = md.numberStyle ?? 'decimal';
    if (isCrossRefPageRun(run)) {
      final known =
          run.embedKey == null ? null : globalFieldValues[run.embedKey];
      if (known != null) {
        return known.isEmpty ? brokenCrossReferenceText : known;
      }
      final target = md.targetId;
      if (target == null) return brokenCrossReferenceText;
      final page = pageOfFieldTarget(plan, BlockId(target), parentOf);
      return page < 0 ? brokenCrossReferenceText : pageText(page, numberStyle);
    }
    if (isPageFieldRun(run)) {
      return switch (md.fieldKind) {
        'page-number' => pageText(pageIndex, numberStyle),
        'page-count' => formatCounter(totalPages, numberStyle),
        _ => null,
      };
    }
    return null;
  };
}

/// Bind every layout-field run on [page] (body, header, footer and footnote
/// slots) to the value [valueOf] resolves for it.
///
/// The run keeps its laid-out width when the value fits (the reservation the
/// pagination was computed with — TS sizes a materialized field atom to its
/// grown-or-reserved width, so measure and materialize agree). When the value
/// is WIDER (an unconverged reservation, or a field outside the convergence
/// loop such as a template cross-reference), the run grows to the value's
/// width and its line is patched: runs visually after it shift by the
/// growth, and a centered / end-aligned line re-aligns around the new width.
///
/// Returns the SAME [page] when nothing changed.
PageBox substituteFieldRunsOnPage(
  PageBox page,
  FieldRunValue valueOf, {
  required TextShaper shaper,
}) {
  final ctx = _SubstContext(valueOf, shaper, page.pageIndex);
  var changed = false;
  final children = <LayoutBox>[];
  for (final child in page.children) {
    final next = ctx.box(child);
    if (!identical(next, child)) changed = true;
    children.add(next);
  }
  final header = _slot(ctx, page.headerSlot);
  final footer = _slot(ctx, page.footerSlot);
  final footnote = _slot(ctx, page.footnoteSlot);
  if (!changed &&
      identical(header, page.headerSlot) &&
      identical(footer, page.footerSlot) &&
      identical(footnote, page.footnoteSlot)) {
    return page;
  }
  return PageBox(
    key: page.key,
    inlineOffset: page.inlineOffset,
    blockOffset: page.blockOffset,
    inlineSize: page.inlineSize,
    blockSize: page.blockSize,
    x: page.x,
    y: page.y,
    width: page.width,
    height: page.height,
    writingMode: page.writingMode,
    direction: page.direction,
    computedStyle: page.computedStyle,
    usedStyle: page.usedStyle,
    children: List.unmodifiable(children),
    headerSlot: header,
    footerSlot: footer,
    footnoteSlot: footnote,
    pageIndex: page.pageIndex,
    effectiveTopInset: page.effectiveTopInset,
    effectiveBottomInset: page.effectiveBottomInset,
  );
}

/// [substituteFieldRunsOnPage] over every page; returns the SAME list when no
/// page changed.
List<PageBox> substituteFieldRuns(
  List<PageBox> pages,
  FieldRunValue valueOf, {
  required TextShaper shaper,
}) {
  var changed = false;
  final out = <PageBox>[];
  for (final page in pages) {
    final next = substituteFieldRunsOnPage(page, valueOf, shaper: shaper);
    if (!identical(next, page)) changed = true;
    out.add(next);
  }
  return changed ? out : pages;
}

BlockBox? _slot(_SubstContext ctx, BlockBox? slot) =>
    slot == null ? null : ctx.box(slot) as BlockBox;

/// Substitute the layout-field runs of one [LayoutBox] subtree on page
/// [pageIndex]. Exposed for producers that materialize page content outside
/// a [PageBox] (e.g. a virtual page slice).
LayoutBox substituteFieldRunsInBox(
  LayoutBox box,
  FieldRunValue valueOf, {
  required TextShaper shaper,
  required int pageIndex,
}) =>
    _SubstContext(valueOf, shaper, pageIndex).box(box);

class _SubstContext {
  final FieldRunValue valueOf;
  final TextShaper shaper;
  final int pageIndex;

  _SubstContext(this.valueOf, this.shaper, this.pageIndex);

  List<LayoutBox>? _children(List<LayoutBox> children) {
    List<LayoutBox>? out;
    for (var i = 0; i < children.length; i++) {
      final next = box(children[i]);
      if (!identical(next, children[i])) {
        out ??= List.of(children);
        out[i] = next;
      }
    }
    return out;
  }

  LayoutBox box(LayoutBox b) {
    switch (b) {
      case LineBox():
        return _line(b);
      case BlockBox():
        final kids = _children(b.children);
        if (kids == null) return b;
        return BlockBox(
            key: b.key,
            inlineOffset: b.inlineOffset,
            blockOffset: b.blockOffset,
            inlineSize: b.inlineSize,
            blockSize: b.blockSize,
            x: b.x,
            y: b.y,
            width: b.width,
            height: b.height,
            writingMode: b.writingMode,
            direction: b.direction,
            computedStyle: b.computedStyle,
            usedStyle: b.usedStyle,
            children: kids,
            ownerBlockId: b.ownerBlockId,
            metadata: b.metadata);
      case TableBox():
        final kids = _children(b.children);
        if (kids == null) return b;
        return TableBox(
            key: b.key,
            inlineOffset: b.inlineOffset,
            blockOffset: b.blockOffset,
            inlineSize: b.inlineSize,
            blockSize: b.blockSize,
            x: b.x,
            y: b.y,
            width: b.width,
            height: b.height,
            writingMode: b.writingMode,
            direction: b.direction,
            computedStyle: b.computedStyle,
            usedStyle: b.usedStyle,
            children: kids,
            columnWidths: b.columnWidths,
            rowHeights: b.rowHeights,
            headerRowCount: b.headerRowCount);
      case TableRowBox():
        final kids = _children(b.children);
        if (kids == null) return b;
        return TableRowBox(
            key: b.key,
            inlineOffset: b.inlineOffset,
            blockOffset: b.blockOffset,
            inlineSize: b.inlineSize,
            blockSize: b.blockSize,
            x: b.x,
            y: b.y,
            width: b.width,
            height: b.height,
            writingMode: b.writingMode,
            direction: b.direction,
            computedStyle: b.computedStyle,
            usedStyle: b.usedStyle,
            children: kids);
      case TableCellBox():
        final kids = _children(b.children);
        if (kids == null) return b;
        return TableCellBox(
            key: b.key,
            inlineOffset: b.inlineOffset,
            blockOffset: b.blockOffset,
            inlineSize: b.inlineSize,
            blockSize: b.blockSize,
            x: b.x,
            y: b.y,
            width: b.width,
            height: b.height,
            writingMode: b.writingMode,
            direction: b.direction,
            computedStyle: b.computedStyle,
            usedStyle: b.usedStyle,
            children: kids,
            rowSpan: b.rowSpan,
            colSpan: b.colSpan);
      case MultiColumnBox():
        final cols = _children(b.columns);
        if (cols == null) return b;
        return MultiColumnBox(
            key: b.key,
            inlineOffset: b.inlineOffset,
            blockOffset: b.blockOffset,
            inlineSize: b.inlineSize,
            blockSize: b.blockSize,
            x: b.x,
            y: b.y,
            width: b.width,
            height: b.height,
            writingMode: b.writingMode,
            direction: b.direction,
            computedStyle: b.computedStyle,
            usedStyle: b.usedStyle,
            columns: cols.cast<BlockBox>(),
            columnGap: b.columnGap,
            columnRule: b.columnRule);
      default:
        return b;
    }
  }

  LineBox _line(LineBox line) {
    var children = line.children;
    // The line spans its available band (TS): a grown atom shifts the RUNS
    // by the alignment anchor shift; the line geometry stays.
    var contentShift = 0.0;
    var changed = false;
    for (var i = 0; i < children.length; i++) {
      final run = children[i];
      if (run is! TextRunBox || run.metadata == null) continue;
      final value = valueOf(run, pageIndex);
      if (value == null || value == run.text) continue;
      changed = true;
      final style = run.computedStyle;
      final needed = style is ComputedStyle
          ? (value.isEmpty
                  ? 0.0
                  : shaper
                      .shape(value, style, style.direction)
                      .unbreakableRunInlineSize) +
              atomicInlineChrome(style)
          : run.width;
      final delta = needed - run.width;
      if (delta <= _epsilon) {
        // Fits the reservation: keep the laid-out geometry.
        children = List.of(children)..[i] = run.copyWith(text: value);
        continue;
      }
      // Grow the run and patch its line.
      final anchorShift = _anchorShift(line, delta);
      final runEnd = run.x + run.width;
      final next = <LayoutBox>[];
      for (var j = 0; j < children.length; j++) {
        final c = children[j];
        if (j == i) {
          next.add(run.copyWith(
            text: value,
            width: needed,
            inlineSize: needed,
            x: run.x,
            inlineOffset: run.inlineOffset,
            clusters: _growClusters(run.clusters, delta),
          ));
        } else if (c is TextRunBox) {
          final shift = c.x >= runEnd - _epsilon ? delta : 0.0;
          next.add(shift == 0
              ? c
              : c.copyWith(
                  x: c.x + shift, inlineOffset: c.inlineOffset + shift));
        } else {
          next.add(c);
        }
      }
      children = next;
      contentShift += anchorShift;
    }
    if (!changed) return line;
    if (contentShift != 0) {
      children = [
        for (final c in children)
          c is MarkerBox ? c : translateLayoutBox(c, contentShift, 0),
      ];
    }
    return LineBox(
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
        children: children,
        baseline: line.baseline,
        ownerBlockId: line.ownerBlockId,
        offsetStart: line.offsetStart,
        endsWithHyphen: line.endsWithHyphen,
        isBlockBoundaryLine: line.isBlockBoundaryLine);
  }
}

const double _epsilon = 0.01;

/// How far a line's content moves when it grows by [delta]: `0` for a
/// line anchored at its physical left edge (left / LTR start / justify),
/// `-delta / 2` for centered, `-delta` for one anchored at the right edge.
double _anchorShift(LineBox line, double delta) {
  final style = line.computedStyle;
  if (style is! ComputedStyle) return 0.0;
  final rtl = style.direction == Direction.rtl;
  switch (style.textAlign.value) {
    case 'center':
      return -delta / 2;
    case 'right':
      return -delta;
    case 'left' || 'justify':
      return 0.0;
    case 'end':
      return rtl ? 0.0 : -delta;
    default: // start
      return rtl ? -delta : 0.0;
  }
}

/// An atomic run has one cluster spanning its whole advance; grow it by
/// [delta] (the last cluster absorbs it for multi-cluster input).
List<Cluster>? _growClusters(List<Cluster>? clusters, double delta) {
  if (clusters == null || clusters.isEmpty) return clusters;
  final last = clusters.last;
  return [
    ...clusters.take(clusters.length - 1),
    Cluster(
      start: last.start,
      end: last.end,
      inlineAdvance: last.inlineAdvance + delta,
      glyphs: last.glyphs,
      isLigature: last.isLigature,
    ),
  ];
}
