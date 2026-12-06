// Shared fixtures for the TS cursor/nav parity suites
// (`packages/print/src/cursor/*.test.ts`, `packages/print/src/nav/*.test.ts`).
//
// Layouts are built with the REAL Dart pipeline (LayoutDriver + span IFC with
// `createMockShaper(8, 16)`). The TS "non-paginated" `layoutTree(root, W)` is
// emulated by one tall page of width W with zero margins, so page-relative
// coordinates equal the TS document-relative ones.
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/physicalize_vertical.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_state_from_blocks.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

/// 8px per character, 16px line height (TS `createMockShaper(8, 16)`).
final TextShaper mockShaper = createMockShaper(8, 16);

BlockId bid(String id) => BlockId(id);

/// Declarative block for [buildDoc]: leaf when [inline] is set, container
/// otherwise. Children are listed in order through [parent].
class B {
  final String id;
  final String type;
  final String? parent;
  final InlineContent? inline;
  final ReadonlyAttrs attrs;

  const B(this.id, this.type,
      {this.parent, this.inline, this.attrs = const {}});
}

/// Atomic leaf block types: no inline content, no children (TS object
/// leaves). [buildDoc] leaves their `inlineContent` null.
const Set<String> atomicBlockTypes = {
  'image',
  'horizontal-line',
  'table-of-contents',
};

InlineContent txt(String text) => InlineContent([TextItem(text: text)]);

/// Build an id-preserving [State] (TS `buildDocument`). Sibling and child
/// pointers are derived from the order of [blocks] per parent. The first
/// block is the root unless [rootId] is given. [embedContents] /
/// [templateContents] are built the same way into their side trees.
State buildDoc(
  List<B> blocks, {
  String? rootId,
  List<B> embedContents = const [],
  List<B> templateContents = const [],
  Map<String, dynamic>? rootAttrs,
}) {
  List<Block> lower(List<B> specs) {
    final childrenOf = <String, List<String>>{};
    for (final b in specs) {
      if (b.parent != null) (childrenOf[b.parent!] ??= []).add(b.id);
    }
    return [
      for (final b in specs)
        () {
          final siblings = b.parent == null ? null : childrenOf[b.parent!]!;
          final i = siblings?.indexOf(b.id) ?? -1;
          final kids = childrenOf[b.id] ?? const <String>[];
          return Block(
            id: BlockId(b.id),
            type: b.type,
            attrs: b.attrs,
            parentId: b.parent == null ? null : BlockId(b.parent!),
            prevSiblingId: i > 0 ? BlockId(siblings![i - 1]) : null,
            nextSiblingId: siblings != null && i >= 0 && i < siblings.length - 1
                ? BlockId(siblings[i + 1])
                : null,
            firstChildId: kids.isEmpty ? null : BlockId(kids.first),
            lastChildId: kids.isEmpty ? null : BlockId(kids.last),
            inlineContent: b.inline ??
                (kids.isEmpty &&
                        b.parent != null &&
                        !atomicBlockTypes.contains(b.type)
                    ? InlineContent.empty
                    : null),
          );
        }(),
    ];
  }

  final root = rootId ?? blocks.first.id;
  final lowered = lower(blocks);
  if (rootAttrs != null) {
    final i = lowered.indexWhere((b) => b.id.value == root);
    lowered[i] =
        lowered[i].copyWith(attrs: {...lowered[i].attrs, ...rootAttrs});
  }
  return buildStateFromBlocks(BuildStateFromBlocksArgs(
    rootId: BlockId(root),
    blocks: lowered,
    embedContents: embedContents.isEmpty ? null : lower(embedContents),
    templateContents: templateContents.isEmpty ? null : lower(templateContents),
  ));
}

/// A single paragraph `p` under document `doc` (TS `singleParagraph`).
/// [whiteSpace] pins the paragraph's `white-space` attr.
State singleParagraph(String text,
        {String? whiteSpace, Map<String, dynamic>? attrs}) =>
    buildDoc([
      const B('doc', 'document'),
      B('p', 'paragraph', parent: 'doc', inline: txt(text), attrs: {
        if (whiteSpace != null) 'whiteSpace': whiteSpace,
        ...?attrs,
      }),
    ]);

/// Paragraphs `p0..pN` (or the given ids) under `doc`.
State paragraphs(List<String> texts, {List<String>? ids}) => buildDoc([
      const B('doc', 'document'),
      for (var i = 0; i < texts.length; i++)
        B(ids?[i] ?? 'p$i', 'paragraph', parent: 'doc', inline: txt(texts[i])),
    ]);

/// A paginated page config: [width]×[height] pages with uniform [margin].
PrintLayoutConfig pageConfig(
        {double width = 800,
        double height = 1000,
        double margin = 0,
        double pageGap = 0}) =>
    PrintLayoutConfig(
        pageSize: PrintPageSize(width, height),
        margins: PrintPageMargins(
            top: margin, right: margin, bottom: margin, left: margin),
        pageGap: pageGap);

LayoutDriver driverFor(PrintLayoutConfig config, {TextShaper? shaper}) =>
    createLayoutDriver(LayoutConfig(
        pageConfig: config,
        shaper: shaper ?? mockShaper,
        registry: createDefaultComponentRegistry()));

/// TS `positionTreeForTest(layoutTree(root, W[, pageConfig]))`: without
/// [config] one unbounded zero-margin page of width [inlineSize].
///
/// The pages go through [physicalizeVerticalPages] (TS `paginate.ts` /
/// `materializePage` run `physicalizeVertical` on every page): a no-op for
/// horizontal-tb documents, and idempotent should the driver apply it too.
List<PageBox> layoutPages(State state,
    {double inlineSize = 800, PrintLayoutConfig? config, TextShaper? shaper}) {
  final cfg = config ??
      PrintLayoutConfig(
          pageSize: PrintPageSize(inlineSize, 100000),
          margins: const PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          pageGap: 0);
  return physicalizeVerticalPages(driverFor(cfg, shaper: shaper).layout(state));
}

/// TS `new VirtualLayoutTree(...)` over the same driver.
VirtualLayoutTree virtualTree(State state,
        {PrintLayoutConfig? config, double inlineSize = 800}) =>
    VirtualLayoutTree(
        state: state,
        driver: driverFor(config ??
            PrintLayoutConfig(
                pageSize: PrintPageSize(inlineSize, 100000),
                margins: const PrintPageMargins(
                    top: 0, right: 0, bottom: 0, left: 0),
                pageGap: 0)));
