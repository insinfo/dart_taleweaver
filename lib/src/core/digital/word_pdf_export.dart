/// PDF export for the Word shell (**Arquivo › Exportar › PDF**, Ctrl+P).
///
/// The digital editor flows in the browser, but a PDF needs the print
/// engine's own pagination. This helper lays the current document out with
/// the print [LayoutDriver] and emits it through the package's pure-Dart PDF
/// writer, so the export never depends on the browser's print pipeline.
///
/// Units: the Word shell stores page setup in points and renders CSS pixels
/// (`pt × 96 / 72`); the print engine works in CSS pixels and emits PDF points
/// (`px × 0.75`). The page geometry (root and explicit sections) is therefore
/// scaled to pixels before layout so the PDF page has the document's real
/// paper size.
library;

import 'dart:typed_data';

import '../components/component_registry.dart';
import '../editor/editor.dart';
import '../editor/editor_state.dart';
import '../layout/text_shaper.dart';
import '../print/layout/layout_driver.dart';
import '../print/layout/page_config.dart';
import '../print/print_editor_controller.dart';
import '../state/block_traversal.dart';
import '../state/document_properties.dart';
import '../state/ops/table_formatting.dart' show patchBlockAttrs;
import '../state/page_config.dart';
import '../state/state.dart';
import '../state/block_id.dart';
import '../../pdf/index.dart' as pdf;

const double _pxPerPt = 96 / 72;

/// Lays out [document] on [page] (points) and returns PDF bytes.
///
/// [shaper] measures text (a canvas shaper in the browser). [images] maps an
/// image `src` to its bytes for embedding; images without bytes are skipped
/// by the emitter.
Uint8List exportWordDocumentPdf(
  State document, {
  required PageConfig page,
  required TextShaper shaper,
  ComponentRegistry? registry,
  Map<String, Uint8List> images = const {},
  String? lang,
}) {
  final components = registry ?? createDefaultComponentRegistry();
  final scaled = _scalePageGeometry(document);
  final layoutConfig = LayoutConfig(
    pageConfig: PrintLayoutConfig(
      pageSize: PrintPageSize(page.width * _pxPerPt, page.height * _pxPerPt),
      margins: PrintPageMargins(
        top: page.margins.top * _pxPerPt,
        right: page.margins.right * _pxPerPt,
        bottom: page.margins.bottom * _pxPerPt,
        left: page.margins.left * _pxPerPt,
      ),
    ),
    shaper: shaper,
    registry: components,
  );
  final editor = createEditor(
    EditorConfig(
      componentRegistry: components,
      containerWidth:
          (page.width - page.margins.left - page.margins.right) * _pxPerPt,
    ),
    document: scaled,
  );
  final controller = PrintEditorController(
    editor: editor,
    layoutDriver: createLayoutDriver(layoutConfig),
  );
  try {
    final properties = documentPropertiesOf(document);
    return controller.exportPdf(
      imageProvider:
          images.isEmpty ? null : pdf.createImageProvider(images: images),
      title: properties.title.isEmpty ? null : properties.title,
      author: properties.author.isEmpty ? null : properties.author,
      lang: lang,
    );
  } finally {
    controller.dispose();
  }
}

/// Section page sizes / margins (points in the model) → print pixels.
State _scalePageGeometry(State state) {
  final patches = <BlockId, Map<String, Object?>>{};
  for (final block in iterateBlocksInDocumentOrder(state)) {
    if (block.type != 'section') continue;
    final patch = <String, Object?>{};
    for (final key in const ['pageInlineSize', 'pageBlockSize', 'pageGap']) {
      final value = block.attrs[key];
      if (value is num && value.isFinite) patch[key] = value * _pxPerPt;
    }
    final margins = block.attrs['pageMargins'];
    if (margins is Map) {
      patch['pageMargins'] = {
        for (final entry in margins.entries)
          entry.key: entry.value is num
              ? (entry.value as num) * _pxPerPt
              : entry.value,
      };
    }
    if (patch.isNotEmpty) patches[block.id] = patch;
  }
  if (patches.isEmpty) return state;
  return patchBlockAttrs(state, patches).state;
}
