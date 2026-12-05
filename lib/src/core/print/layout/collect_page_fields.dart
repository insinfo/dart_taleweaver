/// Layout-field spec extraction over the CASCADED render trees.
///
/// Port of `packages/print/src/layout/collect-page-fields.ts`.
library;

import '../../render/inline_render_key.dart';
import '../../render/render_node.dart';
import '../../state/block_id.dart';
import '../../state/ops/insert_cross_reference.dart'
    show crossReferenceEmbedType;
import '../../state/page_field.dart';
import '../../styles/computed_style.dart';

const String _tocKeySeparator = '/toc/';

/// `fieldType` of a page-mode cross-reference spec.
const String crossRefPageFieldType = 'cross-ref-page';

/// Identifies one layout-field instance, keyed by the stable RENDER KEY
/// (`${blockId}/inline/${i}`, or `${tocId}/toc/${i}` for a synthesized TOC
/// page atom) — the same key [resolvePageFields] keys its values by and the
/// substitution passes match on.
///
/// [fieldType] is `page-number` / `page-count` (a `page-field` placeholder) or
/// [crossRefPageFieldType] (a `"page"`-mode cross-reference placeholder,
/// whose value is the 1-based page of [targetId]).
class FieldSpec {
  final String fieldType;
  final String embedKey;

  /// `template` (header/footer body) or `main` (document body).
  final String host;
  final BlockId hostBlockId;

  /// The cross-reference's target block; `null` for page-fields.
  final BlockId? targetId;
  final String numberStyle;
  final ComputedStyle computedStyle;

  const FieldSpec({
    required this.fieldType,
    required this.embedKey,
    required this.host,
    required this.hostBlockId,
    this.targetId,
    required this.numberStyle,
    required this.computedStyle,
  });

  bool get isCrossRefPage => fieldType == crossRefPageFieldType;

  @override
  String toString() => 'FieldSpec($fieldType, $embedKey, host: $host, '
      'hostBlockId: ${hostBlockId.value}, targetId: ${targetId?.value}, '
      'numberStyle: $numberStyle)';
}

/// Whether [node] is a page-mode cross-reference atom.
bool isCrossRefPageAtom(ElementBox node) =>
    node.metadata?.embedType == crossReferenceEmbedType &&
    node.metadata?.refMode == 'page';

/// Whether [node] is a `page-field` (page-number / page-count) atom.
bool isPageFieldAtom(ElementBox node) =>
    node.metadata?.embedType == pageFieldEmbedType &&
    node.metadata?.fieldKind != null;

/// Host block of a field atom from its render key: the part before
/// `/inline/` (a real inline field) or `/toc/` (a synthesized TOC page atom,
/// whose host is the plan-indexed TOC block). `null` when neither occurs.
BlockId? fieldHostBlockId(String key) {
  final inlineIdx = key.indexOf(inlineKeySeparator);
  if (inlineIdx >= 0) return BlockId(key.substring(0, inlineIdx));
  final tocIdx = key.indexOf(_tocKeySeparator);
  if (tocIdx >= 0) return BlockId(key.substring(0, tocIdx));
  return null;
}

/// Walk the cascaded template bodies ([cascadedTemplateContents], host
/// `template`) and the main tree's [rootChildren] (host `main`), emitting one
/// [FieldSpec] per page-field atom and per page-mode cross-reference atom.
///
/// Must run over CASCADED trees: an atom without `computedStyle` throws a
/// [StateError] (a pre-cascade tree is a programming error), as does a field
/// atom whose key is not an inline (or, for cross-references, TOC) render
/// key. A cross-reference atom with no `targetId` is skipped (no spec).
List<FieldSpec> collectFieldSpecs(
  Map<BlockId, ElementBox> cascadedTemplateContents,
  Iterable<RenderNode> rootChildren,
) {
  final out = <FieldSpec>[];
  for (final body in cascadedTemplateContents.values) {
    _walk(body, 'template', out);
  }
  for (final child in rootChildren) {
    _walk(child, 'main', out);
  }
  return out;
}

void _walk(RenderNode node, String host, List<FieldSpec> out) {
  if (node is! ElementBox) return;
  final md = node.metadata;
  if (isPageFieldAtom(node)) {
    final style = node.computedStyle;
    if (style == null) {
      throw StateError('collectFieldSpecs: page-field atom "${node.key}" has '
          'no computedStyle (walk must run on cascaded trees)');
    }
    final sep = node.key.indexOf(inlineKeySeparator);
    if (sep < 0) {
      throw StateError('collectFieldSpecs: page-field atom key "${node.key}" '
          'is not an inline render key');
    }
    out.add(FieldSpec(
      fieldType: md!.fieldKind!,
      embedKey: node.key,
      host: host,
      hostBlockId: BlockId(node.key.substring(0, sep)),
      numberStyle:
          isPageFieldNumberStyle(md.numberStyle) ? md.numberStyle! : 'decimal',
      computedStyle: style,
    ));
    return; // a page-field atom has no nested fields
  }
  if (isCrossRefPageAtom(node)) {
    final style = node.computedStyle;
    if (style == null) {
      throw StateError('collectFieldSpecs: cross-ref-page atom "${node.key}" '
          'has no computedStyle (walk must run on cascaded trees)');
    }
    final hostBlockId = fieldHostBlockId(node.key);
    if (hostBlockId == null) {
      throw StateError('collectFieldSpecs: cross-ref-page atom key '
          '"${node.key}" is not an inline or toc render key');
    }
    final rawTarget = md!.targetId;
    if (rawTarget == null) return; // broken target -> no spec
    out.add(FieldSpec(
      fieldType: crossRefPageFieldType,
      embedKey: node.key,
      host: host,
      hostBlockId: hostBlockId,
      targetId: BlockId(rawTarget),
      numberStyle:
          isPageFieldNumberStyle(md.numberStyle) ? md.numberStyle! : 'decimal',
      computedStyle: style,
    ));
    return; // a cross-ref atom has no nested fields
  }
  for (final child in node.children) {
    _walk(child, host, out);
  }
}
