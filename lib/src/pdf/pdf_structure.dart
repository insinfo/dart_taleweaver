/// The pdf-package-local structure MODEL: a [PdfStructureNode] tree mirroring
/// the core accessibility projection but in PDF's standard structure-element
/// vocabulary.
library;

import '../core/accessibility/accessibility.dart';

/// PDF standard structure types this engine emits (PDF 32000-1 §14.8.4).
/// `Lbl`/`LBody` are produced by the emit consumer's LI split, not here.
enum PdfStructRole {
  document('Document'),
  p('P'),
  h1('H1'),
  h2('H2'),
  h3('H3'),
  h4('H4'),
  h5('H5'),
  h6('H6'),
  l('L'),
  li('LI'),
  lbl('Lbl'),
  lBody('LBody'),
  table('Table'),
  tr('TR'),
  td('TD'),
  th('TH'),
  figure('Figure'),
  note('Note'),
  toc('TOC');

  const PdfStructRole(this.pdfName);

  /// The PDF structure type name (without leading slash).
  final String pdfName;
}

/// A node in the pdf-package structure model. [blockId] is the source block id
/// or null for synthetic grouping nodes. [alt] carries a figure's alt text.
class PdfStructureNode {
  final PdfStructRole role;
  final String? blockId;
  final String? alt;
  final List<PdfStructureNode> children;

  const PdfStructureNode({
    required this.role,
    required this.blockId,
    this.alt,
    this.children = const [],
  });
}

PdfStructRole _headingRole(int? level) {
  final clamped = (level ?? 1).clamp(1, 6);
  switch (clamped) {
    case 1:
      return PdfStructRole.h1;
    case 2:
      return PdfStructRole.h2;
    case 3:
      return PdfStructRole.h3;
    case 4:
      return PdfStructRole.h4;
    case 5:
      return PdfStructRole.h5;
    default:
      return PdfStructRole.h6;
  }
}

PdfStructRole? _roleOf(AccessibilityRole role, String? name) {
  switch (role) {
    case AccessibilityRole.document:
      return PdfStructRole.document;
    case AccessibilityRole.paragraph:
      return PdfStructRole.p;
    case AccessibilityRole.list:
      return PdfStructRole.l;
    case AccessibilityRole.listitem:
      return PdfStructRole.li;
    case AccessibilityRole.table:
      return PdfStructRole.table;
    case AccessibilityRole.row:
      return PdfStructRole.tr;
    case AccessibilityRole.cell:
      return PdfStructRole.td;
    case AccessibilityRole.columnheader:
      return PdfStructRole.th;
    case AccessibilityRole.footnote:
      return PdfStructRole.note;
    case AccessibilityRole.navigation:
      return PdfStructRole.toc;
    case AccessibilityRole.image:
      return name != null && name.isNotEmpty ? PdfStructRole.figure : null;
    case AccessibilityRole.heading:
      return PdfStructRole.h1;
    case AccessibilityRole.separator:
    case AccessibilityRole.banner:
    case AccessibilityRole.contentinfo:
      return null;
  }
}

List<PdfStructureNode> _mapChildren(List<AccessibilityNode> nodes) {
  final out = <PdfStructureNode>[];
  for (final child in nodes) {
    final mapped = _mapNode(child);
    if (mapped != null) out.add(mapped);
  }
  return out;
}

PdfStructureNode? _mapNode(AccessibilityNode node) {
  final role = node.role == AccessibilityRole.heading
      ? _headingRole(node.level)
      : _roleOf(node.role, node.name);
  if (role == null) return null;
  final alt = node.role == AccessibilityRole.image ? node.name : null;
  return PdfStructureNode(
    role: role,
    blockId: node.sourceBlockId?.value,
    alt: alt != null && alt.isNotEmpty ? alt : null,
    children: _mapChildren(node.children),
  );
}

/// Map a core [AccessibilityNode] tree to the pdf structure model. Returns
/// null for nodes that must NOT appear (banner/contentinfo, separators,
/// decorative images); their whole subtree is dropped.
PdfStructureNode? mapAccessibilityTree(AccessibilityNode node) =>
    _mapNode(node);
