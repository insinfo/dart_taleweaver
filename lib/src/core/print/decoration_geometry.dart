/// Print geometry for core decorations.
///
/// Every decoration the canvas draws — host decorations AND the built-in
/// find / comment / suggestion highlights — resolves through this ONE path
/// into [DecorationRect]s in the paint frame of the target: for a [PageBox]
/// the frame `paintPage` / `selectionRectsForRange` use (box positions offset
/// by the page's own `x` / `y`), for a single-canvas tree the root's frame.
///
/// Port of `packages/print/src/decoration-geometry.ts`.
library;

import '../decorations/builtin_highlights.dart';
import '../decorations/decorations.dart';
import '../perf/perf_trace.dart';
import '../state/block_id.dart';
import '../state/block_position.dart';
import '../state/break_suggestions.dart';
import '../state/state.dart';
import '../styles/writing_mode.dart';
import 'cursor/boundary_mark_index.dart';
import 'cursor/hit_test.dart';
import 'layout/layout_box.dart';
import 'layout/page_box.dart';

/// Underline paint geometry: a stroke along the fragment's inline axis at
/// [offset].
class DecorationUnderlinePaint {
  /// `null` ⇒ the decorated run's computed text colour (CSS `currentColor`).
  final String? color;

  /// One of `'solid'`, `'wavy'`, `'dotted'`, `'dashed'`.
  final String style;

  /// Vertical writing mode: the stroke runs along y at x = [offset].
  final bool vertical;

  /// Centre of the stroke on the block axis (y for horizontal, x for
  /// vertical).
  final double offset;

  const DecorationUnderlinePaint({
    this.color,
    required this.style,
    required this.vertical,
    required this.offset,
  });

  @override
  bool operator ==(Object other) =>
      other is DecorationUnderlinePaint &&
      other.color == color &&
      other.style == style &&
      other.vertical == vertical &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(color, style, vertical, offset);

  @override
  String toString() => 'DecorationUnderlinePaint(color: $color, '
      'style: $style, vertical: $vertical, offset: $offset)';
}

/// One painted decoration fragment: a line slice of an inline range
/// (`kind == 'inline'`), or a block box (`kind == 'block'`).
class DecorationRect extends SelectionRect {
  /// The page the fragment is painted on (`0` for the single canvas).
  final int pageIndex;

  /// `'inline'` or `'block'`.
  final String kind;

  /// The live decoration (an [InlineDecoration] or a [BlockDecoration]) —
  /// the identity reported by pointer events.
  final Decoration decoration;

  /// The fragment's inline axis is y (vertical writing mode).
  final bool vertical;
  final String? backgroundColor;
  final DecorationUnderlinePaint? underline;

  const DecorationRect(
    super.x,
    super.y,
    super.width,
    super.height, {
    required this.pageIndex,
    required this.kind,
    required this.decoration,
    required this.vertical,
    this.backgroundColor,
    this.underline,
  });

  @override
  String toString() => 'DecorationRect($kind ${decoration.id} '
      '[$x, $y, $width, $height] page $pageIndex'
      '${backgroundColor == null ? '' : ' bg $backgroundColor'}'
      '${underline == null ? '' : ' $underline'})';
}

/// A fill / underline colour meaning "the decorated text's colour" (CSS
/// `currentColor`); the painter substitutes the run's / box's computed
/// colour.
const String currentColor = 'currentcolor';

/// Gap between the line baseline and an underline stroke's centre.
const double _underlineGap = 2;

/// Half the painted extent of the thickest underline (wavy amplitude + half
/// a stroke).
const double _underlineHalfExtent = 2;

/// A vertical band `[top, bottom]` of the single canvas to resolve.
class DecorationBand {
  final double top;
  final double bottom;
  const DecorationBand({required this.top, required this.bottom});
}

/// Inputs for [computeDecorationRects].
///
/// Dart adaptation: the TS `measurer`, `pageSpanOf` and `resolve` inputs are
/// not needed — Dart's per-page selection geometry
/// ([selectionRectsForRange]) works on the laid-out line boxes alone and
/// natively emits only the part of a block straddling pages that is on the
/// target page.
class DecorationGeometryInput {
  /// The document the [decorations] are valid against (used to resolve which
  /// suggestions a block's tracked `¶` names).
  final Document document;
  final DecorationSet decorations;

  /// A positioned [PageBox] (paginated) or a whole positioned tree (single
  /// canvas).
  final LayoutBox root;

  /// The page [root] is, or `null` for the single-canvas tree.
  final int? pageIndex;

  /// Single canvas only: the vertical band to resolve (the viewport plus a
  /// margin); decorations wholly outside it are skipped, so cost tracks the
  /// viewport.
  final DecorationBand? band;

  const DecorationGeometryInput({
    required this.document,
    required this.decorations,
    required this.root,
    required this.pageIndex,
    this.band,
  });
}

/// The decoration fragments to paint on `root`, bottom-to-top: block
/// backgrounds first, then inline fragments in layer order (suggestions,
/// comments, find, host — [DecorationSet.forBlock] already orders them), then
/// the tracked `¶` / section-break marks a suggestion decoration names. A
/// page visits only the blocks with boxes on it; the single canvas only the
/// blocks with boxes inside `band`.
List<DecorationRect> computeDecorationRects(DecorationGeometryInput input) {
  final decorations = input.decorations;
  if (identical(decorations, emptyDecorationSet) || decorations.isEmpty) {
    return const [];
  }
  final root = input.root;
  final out = <DecorationRect>[];
  final page = input.pageIndex ?? 0;
  // A page: every block box on it (memoized). The single canvas: only the
  // boxes inside the band (a culled walk — O(visible), never the document).
  final index = input.pageIndex != null
      ? _getBlockBoxIndex(root)
      : _collectIndex(root, input.band);
  for (final box in index.boxes) {
    _pushBlock(out, decorations.forBlock(box.blockId).block, box, page);
  }
  final marks = _MarkResolver(input);
  final seen = <BlockId>{};
  for (final box in index.boxes) {
    if (!seen.add(box.blockId)) continue;
    final lines = index.lines[box.blockId] ?? const <_PlacedLine>[];
    if (lines.isNotEmpty) _pushInline(out, input, box.blockId, lines, page);
    marks.push(out, box.blockId, lines, page);
  }
  return out;
}

/// The distinct block ids with a box inside [band] on [root] (paint order) —
/// the blocks whose decorations can be on screen in single-canvas mode.
List<BlockId> blockIdsInBand(LayoutBox root, DecorationBand band) {
  final ids = <BlockId>{};
  for (final b in _collectIndex(root, band).boxes) {
    ids.add(b.blockId);
  }
  return ids.toList();
}

void _pushBlock(
  List<DecorationRect> out,
  List<BlockDecoration> decos,
  _BlockBoxRect box,
  int page,
) {
  for (final d in decos) {
    final bg = d.style?.backgroundColor;
    if (bg == null) continue;
    out.add(DecorationRect(
      box.x,
      box.y,
      box.width,
      box.height,
      pageIndex: page,
      kind: 'block',
      decoration: d,
      vertical: false,
      backgroundColor: bg,
    ));
  }
}

// ── Inline fragments ─────────────────────────────────────────────────────────

/// Fragment cache for inline segments: keyed by the paint target's box
/// identity (a re-laid-out page is a new box), then the decoration object and
/// its segment offsets. A host that re-sends mostly the same decoration
/// objects — or a keystroke that re-lays-out one page — re-resolves only what
/// changed.
class _CachedSegment {
  final int start;
  final int end;
  final int? pageIndex;
  final List<DecorationRect> rects;
  const _CachedSegment(this.start, this.end, this.pageIndex, this.rects);
}

final Expando<Expando<List<_CachedSegment>>> _segmentCache =
    Expando<Expando<List<_CachedSegment>>>('decorationSegments');

void _pushInline(
  List<DecorationRect> out,
  DecorationGeometryInput input,
  BlockId blockId,
  List<_PlacedLine> lines,
  int page,
) {
  final perRoot = _segmentCache[input.root] ??=
      Expando<List<_CachedSegment>>('decorationSegmentsPerRoot');
  for (final seg in input.decorations.forBlock(blockId).inline) {
    final style = seg.decoration.style;
    if (style?.backgroundColor == null && style?.underline == null) continue;
    final entries = perRoot[seg.decoration];
    _CachedSegment? hit;
    if (entries != null) {
      for (final c in entries) {
        if (c.start == seg.start &&
            c.end == seg.end &&
            c.pageIndex == input.pageIndex) {
          hit = c;
          break;
        }
      }
    }
    if (hit != null) {
      out.addAll(hit.rects);
      continue;
    }
    // Deterministic perf counter (no-op unless tracing): segment geometries
    // computed (cache misses).
    recordSample('decorations.segmentGeometry', 0);
    final from = Position(blockId: blockId, offset: seg.start);
    final to = Position(blockId: blockId, offset: seg.end);
    final fragments = <DecorationRect>[];
    for (final line in lines) {
      for (final r in selectionRectsForRange(line.probe, from, to)) {
        fragments.add(_decorate(r, page, seg.decoration, style, lines));
      }
    }
    out.addAll(fragments);
    final entry = _CachedSegment(
        seg.start, seg.end, input.pageIndex, List.unmodifiable(fragments));
    if (entries != null) {
      entries.add(entry);
    } else {
      perRoot[seg.decoration] = [entry];
    }
  }
}

DecorationRect _decorate(
  SelectionRect r,
  int page,
  Decoration decoration,
  DecorationStyle? style,
  List<_PlacedLine> lines,
) {
  final cy = r.y + r.height / 2;
  final cx = r.x + r.width / 2;
  _PlacedLine? line;
  for (final l in lines) {
    final hit = l.line.writingMode == WritingMode.horizontalTb
        ? l.y <= cy && cy < l.y + l.line.height
        : l.x <= cx && cx < l.x + l.line.width;
    if (hit) {
      line = l;
      break;
    }
  }
  final vertical = line != null
      ? line.line.writingMode != WritingMode.horizontalTb
      : r.height > r.width;
  final u = style?.underline;
  return DecorationRect(
    r.x,
    r.y,
    r.width,
    r.height,
    pageIndex: page,
    kind: 'inline',
    decoration: decoration,
    vertical: vertical,
    backgroundColor: style?.backgroundColor,
    underline: u == null
        ? null
        : DecorationUnderlinePaint(
            color: u.color,
            style: u.style ?? 'solid',
            vertical: vertical,
            offset: _underlineOffset(r, vertical, line),
          ),
  );
}

/// Where the underline stroke sits. Horizontal: just under the line's
/// baseline. Vertical: on the LINE-RIGHT (physical right) side — what
/// browsers' `text-underline-position: auto` draws, so print matches the
/// digital backend. Clamped so the whole stroke (incl. a wave's amplitude)
/// stays inside the fragment.
double _underlineOffset(SelectionRect r, bool vertical, _PlacedLine? line) {
  if (vertical) {
    final a = r.x + _underlineHalfExtent;
    final b = r.x + r.width - _underlineHalfExtent;
    return a > b ? a : b;
  }
  final baseline = line != null
      ? line.y + line.line.baseline
      : r.y + r.height - 2 * _underlineGap;
  final lo = r.y + _underlineHalfExtent;
  final hi = r.y + r.height - _underlineHalfExtent;
  final v = baseline + _underlineGap;
  final capped = v < hi ? v : hi;
  return lo > capped ? lo : capped;
}

// ── Tracked ¶ / section-break marks ──────────────────────────────────────────

/// A suggestion decoration (the built-in highlight, a host group style) also
/// covers the tracked `¶` glyphs / section-break labels of a block naming one
/// of its suggestions: a `¶` suggestion's range covers no character of the
/// block, so the glyph / label rect is the fragment — painted once under the
/// glyph and hit by the pointer.
///
/// Dart adaptation: the TS port reads the mark's suggestion ids from the
/// mark's layout box and the decorations from `forBlock(blockId).inline`.
/// Dart's [DecorationSet] drops the zero-length per-block segments a `¶`
/// suggestion range produces, and [BoundaryMarkEntry] carries no suggestion
/// ids, so this resolves the decorations from the whole set (lazily, once
/// per call) and the mark's ids via [endMarkOf].
class _MarkResolver {
  final DecorationGeometryInput input;
  List<(InlineDecoration, List<String>)>? _suggestionDecos;
  Map<BlockId, List<BoundaryMarkEntry>>? _marks;

  _MarkResolver(this.input);

  List<(InlineDecoration, List<String>)> get _decos => _suggestionDecos ??= [
        for (final d in input.decorations.decorations)
          if (d is InlineDecoration &&
              (d.style?.backgroundColor != null || d.style?.underline != null))
            if (suggestionIdsOf(d.data) case final ids when ids.isNotEmpty)
              (d, ids),
      ];

  void push(
    List<DecorationRect> out,
    BlockId blockId,
    List<_PlacedLine> lines,
    int page,
  ) {
    if (_decos.isEmpty) return;
    final mark = endMarkOf(input.document, blockId);
    if (mark == null) return;
    final markIds = {for (final id in mark.suggestionIds) id.value};
    final entries = (_marks ??= _getBoundaryMarksByBlock(input.root))[blockId];
    if (entries == null || entries.isEmpty) return;
    for (final (d, ids) in _decos) {
      if (!ids.any(markIds.contains)) continue;
      for (final m in entries) {
        out.add(_decorate(SelectionRect(m.x, m.y, m.width, m.height), page, d,
            d.style, lines));
      }
    }
  }
}

final Expando<Map<BlockId, List<BoundaryMarkEntry>>> _marksCache =
    Expando<Map<BlockId, List<BoundaryMarkEntry>>>('decorationMarks');

/// The boundary marks on [root] by block, in the decoration frame. Memoized
/// per root box identity.
Map<BlockId, List<BoundaryMarkEntry>> _getBoundaryMarksByBlock(LayoutBox root) {
  final cached = _marksCache[root];
  if (cached != null) return cached;
  // `buildBoundaryMarkIndex` is page-local (origin 0, 0): shift into the
  // paint frame by the page offset. A non-page tree is probed through an
  // unbounded synthetic page at the origin.
  final page = root is PageBox ? root : _probePage(root, 0, 0, unbounded: true);
  final dx = root is PageBox ? root.x : 0.0;
  final dy = root is PageBox ? root.y : 0.0;
  final index = buildBoundaryMarkIndex(page);
  final result = <BlockId, List<BoundaryMarkEntry>>{
    for (final e in index.byBlock.entries)
      e.key: [
        for (final m in e.value)
          dx == 0 && dy == 0
              ? m
              : BoundaryMarkEntry(
                  blockId: m.blockId,
                  x: m.x + dx,
                  y: m.y + dy,
                  width: m.width,
                  height: m.height,
                  glyphX: m.glyphX + dx,
                  glyphY: m.glyphY + dy,
                  pageIndex: m.pageIndex,
                  isSectionBreak: m.isSectionBreak,
                ),
      ],
  };
  _marksCache[root] = result;
  return result;
}

// ── Block-box index ──────────────────────────────────────────────────────────

class _BlockBoxRect {
  final BlockId blockId;
  final double x;
  final double y;
  final double width;
  final double height;
  const _BlockBoxRect(this.blockId, this.x, this.y, this.width, this.height);
}

/// A line box at its paint-frame position, with a one-line synthetic page
/// ([probe]) that lets [selectionRectsForRange] measure it in place.
class _PlacedLine {
  final LineBox line;
  final double x;
  final double y;
  _PlacedLine(this.line, this.x, this.y);

  late final PageBox probe = _probePage(line, x - line.x, y - line.y);
}

class _BlockBoxIndex {
  final List<_BlockBoxRect> boxes;

  /// Owner block → its line boxes (paint order).
  final Map<BlockId, List<_PlacedLine>> lines;
  const _BlockBoxIndex(this.boxes, this.lines);
}

final Expando<_BlockBoxIndex> _blockBoxIndexCache =
    Expando<_BlockBoxIndex>('decorationBlockBoxes');

/// Every block-level box on a page (paint order), keyed by its source block
/// id, at its painted position. Memoized per page box identity (a re-laid-out
/// page is a new box).
_BlockBoxIndex _getBlockBoxIndex(LayoutBox root) =>
    _blockBoxIndexCache[root] ??= _collectIndex(root, null);

_BlockBoxIndex _collectIndex(LayoutBox root, DecorationBand? band) {
  final boxes = <_BlockBoxRect>[];
  final lines = <BlockId, List<_PlacedLine>>{};
  if (root is PageBox) {
    // Same frame and slot handling as the cursor / painter: children at the
    // page offset; a slot whose children were already flattened into
    // `children` (legacy pages) is not walked twice.
    bool flattened(BlockBox slot) => slot.children
        .any((c) => root.children.any((existing) => identical(existing, c)));
    final header = root.headerSlot;
    if (header != null && !flattened(header)) {
      _collectBlockBoxes(header, root.x, root.y, boxes, lines, band);
    }
    for (final child in root.children) {
      _collectBlockBoxes(child, root.x, root.y, boxes, lines, band);
    }
    for (final slot in [root.footerSlot, root.footnoteSlot]) {
      if (slot != null && !flattened(slot)) {
        _collectBlockBoxes(slot, root.x, root.y, boxes, lines, band);
      }
    }
  } else {
    _collectBlockBoxes(root, 0, 0, boxes, lines, band);
  }
  return _BlockBoxIndex(boxes, lines);
}

final RegExp _fragmentSuffix = RegExp(r'(-fragment-\d+)+$');

/// The source block a block-level box paints, or `null` for synthetic
/// wrappers (columns, table rows, multi-column containers, anonymous boxes).
BlockId? _sourceBlockIdOf(LayoutBox box) {
  if (box.key.contains('/anon[')) return null;
  return switch (box) {
    BlockBox(:final ownerBlockId) => ownerBlockId,
    // Paginated table fragments are re-keyed `<id>-fragment-<n>`.
    TableBox(:final key) => BlockId(key.replaceFirst(_fragmentSuffix, '')),
    TableCellBox(:final key) => BlockId(key),
    _ => null,
  };
}

void _collectBlockBoxes(
  LayoutBox box,
  double parentX,
  double parentY,
  List<_BlockBoxRect> out,
  Map<BlockId, List<_PlacedLine>> lines,
  DecorationBand? band,
) {
  if (box is TextRunBox || box is MarkerBox || box is ImageBox) return;
  // `position: relative` shifts the painted box and everything inside it
  // (TS `collectBlockBoxes` rel accumulation).
  final rel = box.relativeOffset;
  final absX = parentX + box.x + (rel?.dx ?? 0);
  final absY = parentY + box.y + (rel?.dy ?? 0);
  if (box is LineBox) {
    final owner = box.ownerBlockId;
    if (owner != null) {
      (lines[owner] ??= <_PlacedLine>[]).add(_PlacedLine(box, absX, absY));
    }
    return;
  }
  if (band != null && (absY > band.bottom || absY + box.height < band.top)) {
    return;
  }
  final id = _sourceBlockIdOf(box);
  if (id != null) {
    out.add(_BlockBoxRect(id, absX, absY, box.width, box.height));
  }
  final children = switch (box) {
    BlockBox(:final children) => children,
    TableBox(:final children) => children,
    TableRowBox(:final children) => children,
    TableCellBox(:final children) => children,
    MultiColumnBox(:final columns) => columns,
    PageBox(:final children) => children,
    _ => const <LayoutBox>[],
  };
  for (final child in children) {
    _collectBlockBoxes(child, absX, absY, out, lines, band);
  }
  // Out-of-flow abs-pos children, placed against this box's frame.
  for (final abs in box.absoluteChildren ?? const <LayoutBox>[]) {
    _collectBlockBoxes(abs, absX, absY, out, lines, band);
  }
}

/// A synthetic [PageBox] at `(x, y)` holding [child], used to run the
/// page-based cursor geometry ([selectionRectsForRange],
/// [buildBoundaryMarkIndex]) on a single line or a non-page tree.
PageBox _probePage(LayoutBox child, double x, double y,
        {bool unbounded = false}) =>
    PageBox(
      key: '${child.key}/decoration-probe',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 0,
      blockSize: 0,
      x: x,
      y: y,
      width: unbounded ? double.infinity : 0,
      height: unbounded ? double.infinity : 0,
      writingMode: child.writingMode,
      direction: child.direction,
      children: [child],
      pageIndex: 0,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );
