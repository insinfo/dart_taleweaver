// Port of `packages/pdf/src/pdf-emitter.test.ts`.
//
// `createPdfEmitter` adapts the pdf-type-free `PrintPdfEmitInput` (carrying
// core's RAW accessibility tree) to `emitPdf`. A REAL one-page layout is built
// through the genuine core → print pipeline (`buildDocumentFromTree` →
// `createLayoutDriver(...).layout`) so the input carries genuine `PageBox`es.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/pdf/index.dart';
import 'package:test/test.dart';

const double _containerWidth = 320;

/// A real single-page layout for a tiny document, plus the doc's raw core
/// accessibility tree — both built through the genuine core pipeline.
({List<PageBox> pages, AccessibilityNode accessibilityTree})
    _buildRealLayout() {
  final document = buildDocumentFromTree(
    const ContainerBlockNode(type: 'document', children: [
      LeafBlockNode(
        type: 'heading',
        attrs: {'level': 1},
        inlineContent: InlineContent([TextItem(text: 'Title')]),
      ),
      LeafBlockNode(
        type: 'paragraph',
        inlineContent: InlineContent([TextItem(text: 'Body text.')]),
      ),
    ]),
    const <String, ListDef>{},
    createTestAllocator('pdf-emit'),
  );
  final driver = createLayoutDriver(LayoutConfig(
    pageConfig: const PrintLayoutConfig(
      pageSize: PrintPageSize(_containerWidth, 200),
      margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
      pageGap: 24,
    ),
    shaper: createMockShaper(8, 16),
    registry: createDefaultComponentRegistry(),
  ));
  final pages = driver.layout(document);
  return (pages: pages, accessibilityTree: buildAccessibilityTree(document));
}

PrintPdfEmitInput _emitInput({
  AccessibilityNode? accessibilityTree,
  String? lang,
}) {
  final pages = _buildRealLayout().pages;
  return PrintPdfEmitInput(
    pageCount: pages.length,
    getPage: (i) => pages[i],
    accessibilityTree: accessibilityTree,
    lang: lang,
  );
}

bool _startsWithPdfMagic(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46;

void main() {
  group('createPdfEmitter', () {
    test(
        'emits a non-empty %PDF byte stream from a PrintPdfEmitInput (no accessibility tree)',
        () {
      final emit = createPdfEmitter();
      final bytes = emit(_emitInput());
      expect(bytes.length, greaterThan(0));
      expect(_startsWithPdfMagic(bytes), isTrue);
    });

    test(
        'maps a non-null accessibility tree to a /StructTreeRoot (still emits %PDF)',
        () {
      final real = _buildRealLayout();
      final emit = createPdfEmitter();
      final bytes = emit(PrintPdfEmitInput(
        pageCount: real.pages.length,
        getPage: (i) => real.pages[i],
        accessibilityTree: real.accessibilityTree,
      ));
      expect(_startsWithPdfMagic(bytes), isTrue);
      expect(latin1.decode(bytes), contains('/StructTreeRoot'));
    });

    test('threads the document lang to the catalog /Lang', () {
      final real = _buildRealLayout();
      final emit = createPdfEmitter();
      final bytes = emit(PrintPdfEmitInput(
        pageCount: real.pages.length,
        getPage: (i) => real.pages[i],
        accessibilityTree: real.accessibilityTree,
        lang: 'de-DE',
      ));
      final text = latin1.decode(bytes);
      expect(text, contains('/Lang'));
      expect(text, contains('de-DE'));
    });
  });
}
