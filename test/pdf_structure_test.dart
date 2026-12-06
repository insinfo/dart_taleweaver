// Port of packages/pdf/src/pdf-structure.test.ts.
//
// `mapAccessibilityTree`: pure mapping from the core `AccessibilityNode`
// projection to the pdf-package-local `PdfStructureNode` model. Asserts the
// role map, the alt-text carry for figures, the DROP set (banner/contentinfo/
// separator/decorative-image → no node), and that a dropped container's ENTIRE
// subtree is excluded.
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/pdf/pdf_structure.dart';
import 'package:test/test.dart';

/// Build an AccessibilityNode with sensible defaults.
AccessibilityNode _node(
  AccessibilityRole role, {
  BlockId? sourceBlockId,
  String? name,
  int? level,
  List<AccessibilityNode> children = const [],
}) =>
    AccessibilityNode(
      role: role,
      sourceBlockId: sourceBlockId,
      name: name,
      level: level,
      children: children,
    );

String _roleOf(AccessibilityNode n) => mapAccessibilityTree(n)!.role.pdfName;

void main() {
  group('mapAccessibilityTree', () {
    test('maps the structural roles to PDF standard structure types', () {
      expect(_roleOf(_node(AccessibilityRole.document)), 'Document');
      expect(_roleOf(_node(AccessibilityRole.paragraph)), 'P');
      expect(_roleOf(_node(AccessibilityRole.list)), 'L');
      expect(_roleOf(_node(AccessibilityRole.listitem)), 'LI');
      expect(_roleOf(_node(AccessibilityRole.table)), 'Table');
      expect(_roleOf(_node(AccessibilityRole.row)), 'TR');
      expect(_roleOf(_node(AccessibilityRole.cell)), 'TD');
      expect(_roleOf(_node(AccessibilityRole.columnheader)), 'TH');
      // TS role "doc-footnote".
      expect(_roleOf(_node(AccessibilityRole.footnote)), 'Note');
      expect(_roleOf(_node(AccessibilityRole.navigation)), 'TOC');
    });

    test('maps heading level to H1..H6, clamped to 1..6', () {
      expect(_roleOf(_node(AccessibilityRole.heading, level: 2)), 'H2');
      expect(_roleOf(_node(AccessibilityRole.heading, level: 1)), 'H1');
      // Clamp: an out-of-range / absent level collapses into the valid band.
      expect(_roleOf(_node(AccessibilityRole.heading, level: 9)), 'H6');
      expect(_roleOf(_node(AccessibilityRole.heading, level: 0)), 'H1');
      expect(_roleOf(_node(AccessibilityRole.heading)), 'H1');
    });

    test('maps a labeled image to Figure carrying its alt text', () {
      final fig = mapAccessibilityTree(
          _node(AccessibilityRole.image, name: 'A red barn'))!;
      expect(fig.role, PdfStructRole.figure);
      expect(fig.role.pdfName, 'Figure');
      expect(fig.alt, 'A red barn');
    });

    test('DROPS a decorative image (name === "")', () {
      expect(mapAccessibilityTree(_node(AccessibilityRole.image, name: '')),
          isNull);
    });

    test('DROPS banner / contentinfo / separator (no node)', () {
      expect(mapAccessibilityTree(_node(AccessibilityRole.banner)), isNull);
      expect(
          mapAccessibilityTree(_node(AccessibilityRole.contentinfo)), isNull);
      expect(mapAccessibilityTree(_node(AccessibilityRole.separator)), isNull);
    });

    test(
        'prunes a dropped child but keeps the surviving siblings under the '
        'parent', () {
      final doc = mapAccessibilityTree(_node(
        AccessibilityRole.document,
        children: [
          _node(AccessibilityRole.paragraph),
          _node(AccessibilityRole.banner),
        ],
      ))!;
      expect(doc.role.pdfName, 'Document');
      // The banner produced no node; only the paragraph survives.
      expect(doc.children.length, 1);
      expect(doc.children[0].role.pdfName, 'P');
    });

    test("drops a dropped container's entire subtree (no hoist)", () {
      // A dropped banner with a mapped paragraph child: both vanish (running
      // header/footer content is /Artifact and carries no MCID).
      final doc = mapAccessibilityTree(_node(
        AccessibilityRole.document,
        children: [
          _node(AccessibilityRole.banner,
              children: [_node(AccessibilityRole.paragraph)]),
        ],
      ))!;
      expect(doc.role.pdfName, 'Document');
      expect(doc.children.length, 0);
    });

    test(
        "excludes a dropped container's WHOLE subtree, incl. a labeled image "
        '(T5 ghost-node guard)', () {
      final doc = mapAccessibilityTree(_node(
        AccessibilityRole.document,
        children: [
          _node(AccessibilityRole.contentinfo,
              children: [_node(AccessibilityRole.paragraph)]),
          _node(AccessibilityRole.banner,
              children: [_node(AccessibilityRole.image, name: 'A logo')]),
        ],
      ))!;
      expect(doc.role.pdfName, 'Document');
      // Both the contentinfo subtree and the banner (incl. its labeled image)
      // vanish.
      expect(doc.children.length, 0);
    });

    test('carries sourceBlockId through as a string blockId', () {
      final id = asBlockId('blk-1');
      final p = mapAccessibilityTree(
          _node(AccessibilityRole.paragraph, sourceBlockId: id))!;
      expect(p.blockId, 'blk-1');
      // A null sourceBlockId carries through as null.
      final synthetic = mapAccessibilityTree(_node(AccessibilityRole.list))!;
      expect(synthetic.blockId, isNull);
    });

    test('recurses children depth-first, mapping nested structure', () {
      final tree = mapAccessibilityTree(_node(
        AccessibilityRole.document,
        children: [
          _node(AccessibilityRole.list, children: [
            _node(AccessibilityRole.listitem),
            _node(AccessibilityRole.listitem),
          ]),
        ],
      ))!;
      final list = tree.children[0];
      expect(list.role.pdfName, 'L');
      expect(list.children.length, 2);
      expect(list.children[0].role.pdfName, 'LI');
    });
  });
}
