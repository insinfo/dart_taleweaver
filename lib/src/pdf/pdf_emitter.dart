/// Adapter from pdf-type-free print emit inputs (carrying core's
/// [AccessibilityNode]) to [emitPdf].
library;

import 'dart:typed_data';

import '../core/accessibility/accessibility.dart';
import '../core/print/layout/layout_box.dart';
import '../core/print/layout/page_box.dart';
import 'emit_pdf.dart';
import 'font_provider.dart';
import 'image_provider.dart';
import 'pdf_structure.dart';

class PrintPdfEmitInput {
  final int pageCount;
  final PageBox Function(int i) getPage;
  final PdfDestination? Function(String targetId)? resolveInternalDestination;
  final List<PdfOutlineNode>? outline;
  final AccessibilityNode? accessibilityTree;
  final String? lang;
  final String? Function(TextRunBox box)? linkOf;
  final String? Function(LayoutBox box)? internalTargetOf;

  const PrintPdfEmitInput({
    required this.pageCount,
    required this.getPage,
    this.resolveInternalDestination,
    this.outline,
    this.accessibilityTree,
    this.lang,
    this.linkOf,
    this.internalTargetOf,
  });
}

/// Create a PDF emitter function configured with optional font and image
/// providers, mapping [PrintPdfEmitInput.accessibilityTree] via
/// [mapAccessibilityTree].
Uint8List Function(PrintPdfEmitInput input) createPdfEmitter({
  PdfFontProvider? fontProvider,
  PdfImageProvider? imageProvider,
}) {
  return (PrintPdfEmitInput input) => emitPdf(
        EmitPdfInput(
          pageCount: input.pageCount,
          getPage: input.getPage,
          fontProvider: fontProvider,
          imageProvider: imageProvider,
          resolveInternalDestination: input.resolveInternalDestination,
          outline: input.outline,
          structureTree: input.accessibilityTree != null
              ? mapAccessibilityTree(input.accessibilityTree!)
              : null,
          lang:
              input.lang != null && input.lang!.isNotEmpty ? input.lang : null,
          linkOf: input.linkOf,
          internalTargetOf: input.internalTargetOf,
        ),
      );
}
