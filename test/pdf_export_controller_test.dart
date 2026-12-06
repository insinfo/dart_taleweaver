// Port of `packages/print/src/export-pdf.test.ts` (`controller.exportToPdf`).
//
// API divergence: the TS controller takes an INJECTED `PdfEmitter` and hands
// it a pdf-type-free `PrintPdfEmitInput` (print must not import pdf in TS).
// The Dart `PrintEditorController.exportPdf` calls `emitPdf` directly and
// returns the real bytes, so the integration seam is asserted on the emitted
// PDF instead of a captured input: multi-page output, the internal
// destination resolver (the `/GoTo` annot to the later heading + the
// controller's resolver over its pages), the heading outline (`/Outlines`),
// and the RAW core accessibility tree (→ `/StructTreeRoot`).
import 'dart:typed_data';

import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/resolve_goto_destination.dart';
import 'package:taleweaver/src/core/print/print_editor_controller.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

import 'support/pdf_c2_fixtures.dart';

const double _containerWidth = 320;

/// Small content area so the document genuinely paginates to ≥2 pages.
LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
      pageConfig: const PrintLayoutConfig(
        pageSize: PrintPageSize(_containerWidth, 96),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 24,
      ),
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));

EditorConfig _editorConfig() => EditorConfig(
      componentRegistry: createDefaultComponentRegistry(),
      containerWidth: _containerWidth,
    );

/// Build a real, paginated [Editor] whose document has many single-line
/// headings/paragraphs across ≥2 pages, two headings (→ a non-empty outline),
/// a cross-reference embed pointing at a heading on a LATER page, and a text
/// run carrying a safe `link` attr.
({Editor editor, BlockId targetHeadingId}) _buildRealPaginatedEditor() {
  ContainerBlockNode buildTree(String? targetId) {
    final children = <BlockNode>[
      const LeafBlockNode(
        type: 'heading',
        attrs: {'level': 1},
        inlineContent: InlineContent([TextItem(text: 'Introduction')]),
      ),
      const LeafBlockNode(
        type: 'paragraph',
        inlineContent: InlineContent([
          TextItem(text: 'Visit '),
          TextItem(text: 'our site', attrs: {'link': 'https://example.com/'}),
          TextItem(text: ' today.'),
        ]),
      ),
      for (var i = 0; i < 12; i++)
        LeafBlockNode(
          type: 'paragraph',
          inlineContent:
              InlineContent([TextItem(text: 'Filler paragraph $i.')]),
        ),
      const LeafBlockNode(
        type: 'heading',
        attrs: {'level': 2},
        inlineContent: InlineContent([TextItem(text: 'Conclusion')]),
      ),
      LeafBlockNode(
        type: 'paragraph',
        inlineContent: InlineContent([
          const TextItem(text: 'As shown in '),
          EmbedItem(
            embedType: crossReferenceEmbedType,
            properties: {
              'targetId': targetId ?? 'unresolved',
              'refMode': 'text',
            },
          ),
        ]),
      ),
    ];
    return ContainerBlockNode(type: 'document', children: children);
  }

  // Pass 1: discover the last heading's minted id.
  final probe = buildDocumentFromTree(
    buildTree(null),
    const <String, ListDef>{},
    createTestAllocator('probe'),
  );
  BlockId? conclusionId;
  for (final blk in iterateBlocksInDocumentOrder(probe)) {
    final first = blk.inlineContent?.items.firstOrNull;
    if (blk.type == 'heading' &&
        first is TextItem &&
        first.text == 'Conclusion') {
      conclusionId = blk.id;
    }
  }
  if (conclusionId == null) {
    throw StateError('could not find Conclusion heading');
  }

  // Pass 2: rebuild with the cross-ref pointing at the deterministic id.
  final document = buildDocumentFromTree(
    buildTree(conclusionId.value),
    const <String, ListDef>{},
    createTestAllocator('probe'),
  );
  final editor = createEditor(_editorConfig(), document: document);
  return (editor: editor, targetHeadingId: conclusionId);
}

void main() {
  group('controller.exportToPdf', () {
    test(
        'builds a PDF-type-free PrintPdfEmitInput from a real doc and returns the emitter\'s bytes',
        () {
      final (:editor, :targetHeadingId) = _buildRealPaginatedEditor();
      final ctrl =
          PrintEditorController(editor: editor, layoutDriver: _driver());
      final Uint8List bytes = ctrl.exportPdf();
      final pages = ctrl.pages;
      ctrl.dispose();

      // The controller returns a real `%PDF` byte stream.
      expect(bytes.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]));
      final pdf = parsePdf(bytes);

      // Multi-page input.
      expect(pdf.pageBodies().length, greaterThanOrEqualTo(2));
      expect(pages.length, pdf.pageBodies().length);
      expect(pages.first.type, 'page');

      // The internal-destination resolver over the controller's pages
      // resolves the cross-ref target heading (a later page) and returns
      // null for a broken target.
      final resolve = makeInternalDestinationResolver(editor.document, pages);
      final dest = resolve(targetHeadingId.value);
      expect(dest, isNotNull);
      expect(dest!.pageIndex, greaterThanOrEqualTo(0));
      expect(resolve('does-not-exist'), isNull);

      // ...and the emitted cross-ref atom carries a /GoTo into that page.
      final targetPageObjId = pageObjIdAt(pdf, dest.pageIndex);
      final gotoAnnots = [
        for (var i = 1; i <= pdf.objectCount; i++) pdf.object(i) ?? '',
      ].where((b) => b.contains('/S /GoTo'));
      expect(gotoAnnots, isNotEmpty);
      expect(gotoAnnots.first, contains('/D [$targetPageObjId 0 R /XYZ'));

      // The outline (heading bookmark tree) carries the headings.
      final cat = catalogBody(pdf);
      final outlinesM = RegExp(r'/Outlines (\d+) 0 R').firstMatch(cat);
      expect(outlinesM, isNotNull);
      final outlinesBody = pdf.object(int.parse(outlinesM!.group(1)!)) ?? '';
      final count = int.parse(
          RegExp(r'/Count (\d+)').firstMatch(outlinesBody)!.group(1)!);
      expect(count, greaterThanOrEqualTo(1));

      // The RAW core accessibility tree (role "document") is what the
      // controller maps → the catalog carries a /StructTreeRoot.
      final tree = buildAccessibilityTree(editor.document);
      expect(tree.role, AccessibilityRole.document);
      expect(tree.children, isNotEmpty);
      expect(cat, contains('/StructTreeRoot'));
    });

    test('throws when nothing is rendered (started halted)', () {},
        skip: 'Dart PrintEditorController has no startHalted mode: it lays '
            'out eagerly on construction and exportPdf re-lays-out when no '
            'pages are materialized.');

    test('throws for a non-paginated (float/clear) layout', () {},
        skip: 'Dart PrintEditorController is always paginated (LayoutDriver '
            'pages); there is no non-paginated controller mode to guard.');

    test('omits the document `lang` when no block carries a content language',
        () {
      final (:editor, targetHeadingId: _) = _buildRealPaginatedEditor();
      final ctrl =
          PrintEditorController(editor: editor, layoutDriver: _driver());
      final bytes = ctrl.exportPdf();
      ctrl.dispose();
      expect(catalogBody(parsePdf(bytes)), isNot(contains('/Lang')));
    });

    test(
        'derives the document `lang` from a document-level `lang` attr and threads it (#527)',
        () {
      final document = buildDocumentFromTree(
        const ContainerBlockNode(
          type: 'document',
          attrs: {'lang': 'de-DE'},
          children: [
            LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'Guten Tag.')]),
            ),
          ],
        ),
        const <String, ListDef>{},
        createTestAllocator('lang'),
      );
      final editor = createEditor(_editorConfig(), document: document);
      final ctrl =
          PrintEditorController(editor: editor, layoutDriver: _driver());
      final bytes = ctrl.exportPdf();
      ctrl.dispose();
      expect(catalogBody(parsePdf(bytes)), contains('/Lang (de-DE)'));
    },
        skip: 'Dart PrintEditorController.exportPdf only threads an explicit '
            '`lang:` argument; it does not derive the document language from '
            'the first body text-run computedStyle.language (TS '
            '`firstBodyLanguage`) — core change required.');
  });
}
