/// Pure-Dart PDF 1.7 exporter package (port of `@taleweaver/pdf`).
library;

export 'cff_parser.dart' show CffInfo, CffRosInfo, parseCff;
export 'color.dart' show Rgb, pdfBlack, parseCssColor;
export 'composite_font.dart'
    show
        CffCidSystemInfo,
        CffEmbed,
        CompositeFontData,
        CompositeFontEmbed,
        TrueTypeEmbed,
        sanitizePdfName,
        writeCompositeFontObjects;
export 'content_stream.dart' show ContentStreamBuilder, PdfExtGState, pdfNum;
export 'coordinate.dart' show matrixYUp, mediaBoxOf, pointYUp, pxToPt, rectYUp;
export 'embedded_font_provider.dart' show createEmbeddedFontProvider;
export 'emit_pdf.dart'
    show EmitPdfInput, PdfDestination, PdfOutlineNode, emitPdf;
export 'font_provider.dart'
    show
        EncodedCluster,
        EncodedRun,
        PdfFontHandle,
        PdfFontKind,
        PdfFontProvider,
        createStandard14FontProvider,
        isPdfSoftHyphen;
export 'image_errors.dart' show MalformedImageError;
export 'image_provider.dart'
    show PdfImageHandle, PdfImageProvider, SimplePdfImageHandle;
export 'image_provider_impl.dart' show createImageProvider;
export 'jpeg_parser.dart' show JpegImageInfo, parseJpeg;
export 'page_emitter.dart'
    show
        PageEmitDeps,
        PageEmitResult,
        PdfInternalLinkRect,
        PdfLinkRect,
        PdfStructRef,
        defaultInternalTargetOf,
        emitPageContent;
export 'pdf_emitter.dart' show PrintPdfEmitInput, createPdfEmitter;
export 'pdf_parse.dart' show ParsedPdf, ParsedStreamObject, parsePdf;
export 'pdf_structure.dart'
    show PdfStructRole, PdfStructureNode, mapAccessibilityTree;
export 'pdf_writer.dart' show PdfWriter, decodeLatin1, pdfString, pdfTextString;
export 'png_decode.dart'
    show
        DecodedPng,
        PngColorSpace,
        PngDeviceGray,
        PngDeviceRGB,
        PngIndexed,
        PngSMask,
        decodePng;
export 'png_parser.dart' show PngChunks, parsePng;
export 'sfnt_assembler.dart' show SfntTableOut, assembleSfnt;
export 'subset_cff.dart' show subsetCff;
export 'subset_font.dart' show subsetFont, subsetTag;
export 'subset_glyf.dart' show subsetGlyf;
export 'tounicode.dart' show buildToUnicodeCMap;
export 'truetype_parser.dart'
    show FontDescriptor, MalformedFontError, ParsedFont, TableRecord, parseSfnt;
export 'winansi.dart' show WinAnsiResult, encodeWinAnsi;
export 'zlib.dart' show adler32, zlibCompress, zlibDecompress;

/// Package marker (TS `PDF_PACKAGE_NAME`): identifies the PDF exporter.
const String pdfPackageName = '@taleweaver/pdf';
