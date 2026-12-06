/// Test fixtures — port of `packages/core/src/test-utils/document-builders.ts`.
///
/// Shared by the TS-parity suites: build `Block`-shape fixtures and
/// materialize them into a TwDoc-backed `State` (the Dart port's stand-in for
/// the upstream Y.Doc-backed `Document`).
library;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_definition.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/block_view.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/mark_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/style.dart';

/// `text(content, attrs?)`.
TextItem text(String content, [ReadonlyAttrs? attrs]) =>
    TextItem(text: content, attrs: attrs ?? const {});

/// `embed(embedType, properties?, attrs?)`.
EmbedItem embed(
  String embedType, [
  Map<String, dynamic>? properties,
  ReadonlyAttrs? attrs,
]) =>
    EmbedItem(
      embedType: embedType,
      properties: properties ?? const {},
      attrs: attrs ?? const {},
    );

/// `inlineContent(items)`.
InlineContent inlineContent(List<InlineItem> items) =>
    InlineContent(List<InlineItem>.unmodifiable(items));

BlockId? _id(String? s) => s == null ? null : BlockId(s);

/// `buildBlock({...})` — a frozen Block fixture.
Block buildBlock({
  required String id,
  required String type,
  Map<String, dynamic>? attrs,
  String? parentId,
  String? prevSiblingId,
  String? nextSiblingId,
  String? firstChildId,
  String? lastChildId,
  InlineContent? inlineContent,
  ReadonlyAttrs? markAttrs,
}) =>
    Block(
      id: BlockId(id),
      type: type,
      attrs: Map<String, dynamic>.unmodifiable(attrs ?? const {}),
      parentId: _id(parentId),
      prevSiblingId: _id(prevSiblingId),
      nextSiblingId: _id(nextSiblingId),
      firstChildId: _id(firstChildId),
      lastChildId: _id(lastChildId),
      inlineContent: inlineContent,
      markAttrs: markAttrs,
    );

/// `buildDocument({rootId, blocks, embedContents?, templateContents?})`.
State buildDocument({
  required String rootId,
  required List<Block> blocks,
  List<Block>? embedContents,
  List<Block>? templateContents,
  Map<String, ListDef>? listDefs,
  List<CommentRecord>? comments,
  List<SuggestionRecord>? suggestions,
}) =>
    buildStateFromBlocks(BuildStateFromBlocksArgs(
      rootId: BlockId(rootId),
      blocks: blocks,
      embedContents: embedContents,
      templateContents: templateContents,
      listDefs: listDefs,
      comments: comments,
      suggestions: suggestions,
    ));

/// The storage-shape authority test fixtures bind (`TEST_RESOLVER`).
final ComponentRegistry testResolver = createDefaultComponentRegistry();

class _TestContainer extends ContainerComponentDefinition {
  @override
  final String type;
  _TestContainer(this.type);
  @override
  RenderNode render(ContainerBlockView view, RenderContext context,
          List<RenderNode> childRenderNodes) =>
      createElementBox(view.id.value, const Style(display: Display.block),
          [...childRenderNodes]);
}

class _TestLeaf extends LeafComponentDefinition {
  @override
  final String type;
  @override
  final String leafShape;
  @override
  String? get splitFollowOnType => null;
  _TestLeaf(this.type, this.leafShape);
  @override
  RenderNode render(LeafBlockView view, RenderContext context,
          List<RenderNode> inlineRenderNodes) =>
      createElementBox(
          view.id.value, const Style(display: Display.block), const []);
}

/// A minimal host container type (renders a plain block box).
ComponentDefinition testContainer(String type) => _TestContainer(type);

/// A minimal host leaf type.
ComponentDefinition testLeaf(String type, [String leafShape = 'atomic']) =>
    _TestLeaf(type, leafShape);

/// A fresh default registry plus [defs].
ComponentRegistry registryWith(List<ComponentDefinition> defs) {
  final reg = createDefaultComponentRegistry();
  for (final d in defs) {
    reg.register(d);
  }
  return reg;
}

// ---------------------------------------------------------------------------
// FlowSpec
// ---------------------------------------------------------------------------

/// A compact document spec for structural tests (`FlowSpec`).
sealed class FlowSpec {
  const FlowSpec();
  String get id;
}

/// `{ p, t?, type?, attrs?, markAttrs? }`.
class P extends FlowSpec {
  final String p;
  final String? t;
  final String? type;
  final Map<String, dynamic>? attrs;
  final ReadonlyAttrs? markAttrs;
  const P(this.p, [this.t, this.type, this.attrs, this.markAttrs]);
  @override
  String get id => p;
}

/// `{ img }`.
class Img extends FlowSpec {
  final String img;
  const Img(this.img);
  @override
  String get id => img;
}

/// `{ table, cells }` — one row, one paragraph per cell.
class Tbl extends FlowSpec {
  final String table;
  final List<String> cells;
  const Tbl(this.table, this.cells);
  @override
  String get id => table;
}

/// `{ sec, attrs?, children }`.
class Sec extends FlowSpec {
  final String sec;
  final Map<String, dynamic>? attrs;
  final List<FlowSpec> children;
  const Sec(this.sec, this.children, [this.attrs]);
  @override
  String get id => sec;
}

void _specBlocks(String parent, List<FlowSpec> children, List<Block> out) {
  final ids = [for (final c in children) c.id];
  for (var k = 0; k < children.length; k++) {
    final c = children[k];
    final prev = k > 0 ? ids[k - 1] : null;
    final next = k + 1 < ids.length ? ids[k + 1] : null;
    switch (c) {
      case P():
        out.add(buildBlock(
          id: c.p,
          type: c.type ?? 'paragraph',
          attrs: c.attrs,
          parentId: parent,
          prevSiblingId: prev,
          nextSiblingId: next,
          inlineContent: inlineContent(
              c.t == null || c.t!.isEmpty ? const [] : [text(c.t!)]),
          markAttrs: c.markAttrs,
        ));
      case Img():
        out.add(buildBlock(
          id: c.img,
          type: 'image',
          parentId: parent,
          prevSiblingId: prev,
          nextSiblingId: next,
        ));
      case Tbl():
        final row = '${c.table}-r';
        out.add(buildBlock(
          id: c.table,
          type: 'table',
          parentId: parent,
          prevSiblingId: prev,
          nextSiblingId: next,
          firstChildId: row,
          lastChildId: row,
        ));
        out.add(buildBlock(
          id: row,
          type: 'table-row',
          parentId: c.table,
          firstChildId: c.cells.isNotEmpty ? '${c.cells.first}-c' : null,
          lastChildId: c.cells.isNotEmpty ? '${c.cells.last}-c' : null,
        ));
        for (var i = 0; i < c.cells.length; i++) {
          final cp = c.cells[i];
          final cell = '$cp-c';
          out.add(buildBlock(
            id: cell,
            type: 'table-cell',
            parentId: row,
            prevSiblingId: i > 0 ? '${c.cells[i - 1]}-c' : null,
            nextSiblingId:
                i < c.cells.length - 1 ? '${c.cells[i + 1]}-c' : null,
            firstChildId: cp,
            lastChildId: cp,
          ));
          out.add(buildBlock(
            id: cp,
            type: 'paragraph',
            parentId: cell,
            inlineContent: inlineContent(const []),
          ));
        }
      case Sec():
        final cids = [for (final x in c.children) x.id];
        out.add(buildBlock(
          id: c.sec,
          type: 'section',
          attrs: c.attrs,
          parentId: parent,
          prevSiblingId: prev,
          nextSiblingId: next,
          firstChildId: cids.isEmpty ? null : cids.first,
          lastChildId: cids.isEmpty ? null : cids.last,
        ));
        _specBlocks(c.sec, c.children, out);
    }
  }
}

/// A `doc`-rooted State from a [FlowSpec] list (`buildFlowDoc`).
///
/// Divergence: the Dart port has no implicit final section, so a
/// section-less list sits directly under the root.
State buildFlowDoc(List<FlowSpec> children) {
  final ids = [for (final c in children) c.id];
  final blocks = <Block>[
    buildBlock(
      id: 'doc',
      type: 'document',
      firstChildId: ids.isEmpty ? null : ids.first,
      lastChildId: ids.isEmpty ? null : ids.last,
    ),
  ];
  _specBlocks('doc', children, blocks);
  return buildDocument(rootId: 'doc', blocks: blocks);
}

/// The document's final top-level child (`finalSectionOf`).
BlockId finalSectionOf(State document) {
  final f = getBlock(document, document.rootId)?.lastChildId;
  if (f == null) throw StateError('no final section');
  return f;
}

/// The top-level block boxes of a rendered document: the children of the
/// root's section boxes, in order (`bodyChildren`).
List<RenderNode> bodyChildren(RenderNode root) {
  if (root is! ElementBox) return const [];
  return [
    for (final s in root.children)
      if (s is ElementBox) ...s.children,
  ];
}

final AttrRegistry _testAttrs = createDefaultAttrRegistry();

/// [x] with [registry] (default: the default attr registry) bound to its doc
/// (`withTestAttrs`).
State withTestAttrs(State x, [AttrRegistry? registry]) {
  bindAttrRegistry(x.doc, registry ?? _testAttrs);
  return x;
}
