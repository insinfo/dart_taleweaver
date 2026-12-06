/// Layout-box reuse across edits.
///
/// Port of `packages/print/src/layout/layout-reuse.ts`, plus the
/// [BlockLayoutCache] the production drivers ([LayoutDriver] and
/// `VirtualLayoutTree`) share: the Dart pipeline lays every top-level flow
/// block out on its own and stacks the results, so subtree reuse happens at
/// that granularity (TS `layoutBlock` consults the same kind of cache per
/// block through `LayoutContext.prevLayoutCache`).
library;

import '../../render/render_node.dart';
import '../../styles/computed_style.dart';
import '../../styles/style.dart';
import '../../styles/writing_mode.dart';
import 'float_context.dart';
import 'layout_box.dart';
import 'page_box.dart';

/// One cached layout (TS `LayoutBoxCacheEntry`).
class LayoutBoxCacheEntry {
  /// The box produced from [renderNode] in the previous pass.
  final LayoutBox box;

  /// The render node that produced [box]: even when two nodes share a key, a
  /// changed reference may mean changed content, so the reuse gate checks it.
  final RenderNode renderNode;

  /// In-flow block size consumed by the box's flow (excludes out-of-flow
  /// floats). The Dart BFC grows a block to contain its floats, so this is
  /// the box's block size.
  final double inFlowConsumed;

  const LayoutBoxCacheEntry({
    required this.box,
    required this.renderNode,
    required this.inFlowConsumed,
  });
}

/// Snapshot of a previous layout keyed by render-node key (TS
/// `LayoutBoxCache`).
class LayoutBoxCache {
  final Map<String, LayoutBoxCacheEntry> _map = {};

  LayoutBoxCacheEntry? get(String renderNodeKey) => _map[renderNodeKey];

  void set(String renderNodeKey, LayoutBoxCacheEntry entry) =>
      _map[renderNodeKey] = entry;

  void clear() => _map.clear();

  int get length => _map.length;

  Iterable<String> get keys => _map.keys;
}

/// TS `createLayoutBoxCache`.
LayoutBoxCache createLayoutBoxCache() => LayoutBoxCache();

/// Builds a [LayoutBoxCache] by walking a previous layout tree [root] in
/// lockstep with the render tree [renderRoot] that produced it, indexing
/// each box whose key matches a render node (TS
/// `buildLayoutBoxCacheFromTree`).
///
/// Boxes whose key matches no render-node sibling (pages, per-page
/// fragments, lines, anonymous wrappers) are TRANSPARENT: the walk descends
/// into them with the same render-node map, so per-paragraph boxes deep in a
/// paginated tree still pair with their render nodes. Render children are
/// indexed through `display: contents` flattening (layout hoists their
/// children). A paragraph fragmented across pages indexes once per fragment
/// (last write wins) — like TS, reuse is only consulted for fresh starts.
LayoutBoxCache buildLayoutBoxCacheFromTree(
  LayoutBox root,
  RenderNode renderRoot, [
  LayoutBoxCache? cache,
]) {
  final out = cache ?? LayoutBoxCache();

  late final void Function(LayoutBox box, RenderNode rn) visitPair;

  void walkChildren(List<LayoutBox> boxes, Map<String, RenderNode> rnByKey) {
    for (final childBox in boxes) {
      final childRn = rnByKey[childBox.key];
      if (childRn != null) {
        visitPair(childBox, childRn);
      } else {
        walkChildren(_childrenOf(childBox), rnByKey);
      }
    }
  }

  visitPair = (LayoutBox box, RenderNode rn) {
    out.set(
        box.key,
        LayoutBoxCacheEntry(
            box: box, renderNode: rn, inFlowConsumed: box.blockSize));
    if (rn is! ElementBox) return;
    final kids = _childrenOf(box);
    if (kids.isEmpty) return;
    walkChildren(kids, {
      for (final child in flattenContents(rn.children)) child.key: child,
    });
  };

  visitPair(root, renderRoot);
  return out;
}

/// [nodes] with every `display: contents` element replaced by its own
/// (recursively flattened) children (TS `group-children.ts`
/// `flattenContents`). Returns [nodes] itself when none is `contents`.
List<RenderNode> flattenContents(List<RenderNode> nodes) {
  if (!nodes.any(_isContents)) return nodes;
  final out = <RenderNode>[];
  void add(RenderNode n) {
    if (n is ElementBox && _isContents(n)) {
      for (final c in n.children) {
        add(c);
      }
    } else {
      out.add(n);
    }
  }

  for (final n in nodes) {
    add(n);
  }
  return out;
}

bool _isContents(RenderNode n) =>
    n is ElementBox &&
    (n.computedStyle?.display ?? n.style.display) == Display.contents;

/// Whether two render nodes would produce identical layout output (TS
/// `renderNodesLayoutEquivalent`): a STRONGER condition than identity that
/// recognizes a node the incremental render rebuilt although its children
/// are reference-equal to the cached ones.
///
/// Elements: same key, same computed style and metadata references, and
/// per-position identical children. Text: same key, computed style
/// reference and text. Dart addition: the layout also reads a few SPECIFIED
/// properties (the `display` fallback, `float`, `clear`, an explicit
/// `writing-mode` / `direction`), so those must match as well.
bool renderNodesLayoutEquivalent(RenderNode a, RenderNode b) {
  if (identical(a, b)) return true;
  if (a.key != b.key) return false;
  if (a is ElementBox && b is ElementBox) {
    if (!identical(a.computedStyle, b.computedStyle)) return false;
    if (!_sameLayoutRawStyle(a.style, b.style)) return false;
    if (!identical(a.metadata, b.metadata)) return false;
    if (a.children.length != b.children.length) return false;
    for (var i = 0; i < a.children.length; i++) {
      if (!identical(a.children[i], b.children[i])) return false;
    }
    return true;
  }
  if (a is TextBox && b is TextBox) {
    return identical(a.computedStyle, b.computedStyle) &&
        a.text == b.text &&
        a.link == b.link;
  }
  return false;
}

bool _sameLayoutRawStyle(Style a, Style b) =>
    identical(a, b) ||
    (a.display == b.display &&
        a.float == b.float &&
        a.clear == b.clear &&
        a.writingMode == b.writingMode &&
        a.direction == b.direction);

/// Inputs of [isLayoutBoxReusable] (TS `ReuseInputs`).
class ReuseInputs {
  final ComputedStyle computedStyle;
  final double availableInlineSize;
  final WritingMode writingMode;
  final Direction direction;

  /// The float environment's dirty block offset: a float placed at or above
  /// the box's block end may push its content. `double.infinity` = no float
  /// change.
  final double floatEnvDirtyBlockOffset;

  const ReuseInputs({
    required this.computedStyle,
    required this.availableInlineSize,
    required this.writingMode,
    required this.direction,
    this.floatEnvDirtyBlockOffset = double.infinity,
  });
}

/// Whether [prev] can be reused for a layout with [inputs] (TS
/// `isLayoutBoxReusable`; conservative): equal computed style, inline size
/// equal to the available one, same writing mode and direction, and the
/// float-environment dirty offset strictly below the box's block end.
bool isLayoutBoxReusable(LayoutBox prev, ReuseInputs inputs) {
  final style = prev.computedStyle;
  if (!identical(style, inputs.computedStyle) &&
      style != inputs.computedStyle) {
    return false;
  }
  if (prev.inlineSize != inputs.availableInlineSize) return false;
  if (prev.writingMode != inputs.writingMode) return false;
  if (prev.direction != inputs.direction) return false;
  if (inputs.floatEnvDirtyBlockOffset <= prev.blockOffset + prev.blockSize) {
    return false;
  }
  return true;
}

/// Per-top-level-block layout cache of the production drivers.
///
/// A block keeps its laid-out box while its cascaded node is
/// [renderNodesLayoutEquivalent] to the cached one and the inline size is
/// unchanged; callers bypass the cache for layouts with grown field
/// reservations (they depend on the converged pagination, not on the node).
class BlockLayoutCache {
  final Map<String, _BlockEntry> _entries = {};
  int _hits = 0;
  int _misses = 0;

  /// Cumulative cache hits.
  int get hits => _hits;

  /// Cumulative cache misses (fresh layouts, including bypasses).
  int get misses => _misses;

  /// Number of cached blocks.
  int get length => _entries.length;

  /// The cached box of [node] at [inlineSize] when reusable, else a fresh
  /// [layout] (stored for the next pass).
  ///
  /// [exclusions] is the float context the block wraps against (a value-
  /// equal key, e.g. [FloatExclusionKey]; `null` = no float reaches the
  /// block): a block laid out beside floats is only reused against the SAME
  /// floats at the same relative position (TS `isLayoutBoxReusable`
  /// `floatEnvDirtyBlockOffset` gate), and a float appearing / moving /
  /// disappearing re-wraps it.
  LayoutBox layoutOrReuse(
    ElementBox node,
    double inlineSize,
    LayoutBox Function() layout, {
    Object? exclusions,
  }) {
    final cached = _entries[node.key];
    if (cached != null &&
        cached.inlineSize == inlineSize &&
        cached.exclusions == exclusions &&
        renderNodesLayoutEquivalent(cached.node, node)) {
      _hits++;
      // Track the latest node so the next pass compares against it.
      if (!identical(cached.node, node)) {
        _entries[node.key] =
            _BlockEntry(node, inlineSize, cached.box, exclusions);
      }
      return cached.box;
    }
    _misses++;
    final box = layout();
    _entries[node.key] = _BlockEntry(node, inlineSize, box, exclusions);
    return box;
  }

  /// A fresh layout that bypasses (and does not populate) the cache.
  LayoutBox bypass(LayoutBox Function() layout) {
    _misses++;
    return layout();
  }

  /// Drops every entry whose key is not in [activeKeys] (deleted blocks).
  void retainKeys(Set<String> activeKeys) =>
      _entries.removeWhere((key, _) => !activeKeys.contains(key));

  void clear() => _entries.clear();
}

class _BlockEntry {
  final ElementBox node;
  final double inlineSize;
  final LayoutBox box;
  final Object? exclusions;
  const _BlockEntry(this.node, this.inlineSize, this.box, this.exclusions);
}

/// The [BlockLayoutCache.layoutOrReuse] `exclusions` key of a block laid
/// out against [exclusions] (`null` when no float reaches it).
FloatExclusionKey? floatExclusionKey(LineExclusions? exclusions) =>
    exclusions == null ? null : FloatExclusionKey(exclusions.signatureFrom(0));

/// Value-equal cache key of the floats a block wraps against: the placed
/// floats reaching below its top, relative to it ([LineExclusions.
/// signatureFrom]).
class FloatExclusionKey {
  final List<PlacedFloat> floats;
  const FloatExclusionKey(this.floats);

  @override
  bool operator ==(Object other) {
    if (other is! FloatExclusionKey) return false;
    if (other.floats.length != floats.length) return false;
    for (var i = 0; i < floats.length; i++) {
      if (other.floats[i] != floats[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(floats);
}

List<LayoutBox> _childrenOf(LayoutBox box) => switch (box) {
      BlockBox(:final children) => children,
      LineBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      PageBox(:final children) => children,
      MultiColumnBox(:final columns) => columns,
      _ => const <LayoutBox>[],
    };
