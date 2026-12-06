/// DOCX (Office Open XML / WordprocessingML) interchange for the editor
/// model.
///
/// Import and export cover everything the model represents: paragraphs,
/// headings, lists (multi-level definitions, start values and restarts),
/// tables (spans, header rows, column widths), run and paragraph formatting,
/// hyperlinks, tabs and breaks, inline and floating images, text boxes and
/// shapes, horizontal lines, sections (page size, orientation, margins,
/// columns), headers/footers, footnotes, comments with replies and
/// resolution, tracked changes (insertions, deletions, paragraph marks and
/// run formatting), bookmarks, cross-references, page fields and tables of
/// contents. Named styles are resolved (`basedOn`, `docDefaults`) on import
/// and a `styles.xml` describing the editor look is emitted on export.
///
/// Features without a model equivalent are listed in [DocxImportReport]
/// rather than silently dropped. The implementation is pure Dart (its own
/// ZIP/DEFLATE and XML handling) and runs on the VM and in browsers.
library;

import 'dart:typed_data';

import '../block_id.dart';
import '../state.dart';
import 'docx/docx_export.dart';
import 'docx/docx_import.dart';
import 'docx/docx_report.dart';
import 'docx/docx_validate.dart';
import 'docx/docx_zip.dart';
import 'document_serializer.dart';

export 'docx/docx_report.dart'
    show
        DocxExportResult,
        DocxImportReport,
        UnsupportedDocxError,
        docxFeatureMessages,
        docxFormat;
export 'docx/docx_validate.dart' show validateDocxParts;
export 'docx/docx_xml.dart' show isWellFormedXml;
export 'docx/docx_zip.dart' show readZip;

/// MIME type of a DOCX package.
const String docxMediaType =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

/// Result of importing a DOCX package without discarding diagnostics.
class DocxImportResult {
  final State state;
  final DocxImportReport report;

  const DocxImportResult(this.state, this.report);
}

/// Stateless DOCX serializer. It is usable in browser and VM builds because
/// ZIP and XML handling are pure Dart.
class DocxSerializer implements DocumentSerializer<Uint8List> {
  final IdAllocator allocator;

  DocxSerializer({IdAllocator? allocator})
      : allocator = allocator ?? productionAllocator;

  @override
  String get format => docxFormat;

  @override
  Uint8List encode(State state) => encodeDocx(state);

  @override
  State decode(Uint8List source) => decodeDocx(source, allocator: allocator);
}

DocxSerializer createDocxSerializer({IdAllocator? allocator}) =>
    DocxSerializer(allocator: allocator ?? productionAllocator);

/// Encodes [state] as a DOCX package.
Uint8List encodeDocx(State state) => encodeDocxWithReport(state).bytes;

/// Encodes [state] and reports the model features that were approximated.
DocxExportResult encodeDocxWithReport(State state) => exportDocxPackage(state);

/// Decodes a DOCX package, returning the model and an import report.
///
/// Throws [UnsupportedDocxError] for a package without a main document and
/// [MalformedDocumentError] for bytes that are not a readable DOCX.
DocxImportResult decodeDocxWithReport(Uint8List source,
    {IdAllocator? allocator}) {
  try {
    final result = importDocxPackage(source, allocator ?? productionAllocator);
    return DocxImportResult(result.state, result.report);
  } on UnsupportedDocxError {
    rethrow;
  } catch (_) {
    throw MalformedDocumentError(docxFormat);
  }
}

/// Decodes a DOCX package into a model [State].
State decodeDocx(Uint8List source, {IdAllocator? allocator}) =>
    decodeDocxWithReport(source, allocator: allocator).state;

/// Structural validation of a DOCX package: every XML part is well-formed,
/// the required parts exist, every internal relationship target exists and
/// every part has a content type. Returns the problems found (empty when the
/// package is structurally valid).
List<String> validateDocxPackage(Uint8List bytes) {
  final Map<String, Uint8List> parts;
  try {
    parts = readZip(bytes);
  } on FormatException catch (e) {
    return ['Not a readable ZIP package: ${e.message}'];
  }
  return validateDocxParts(parts);
}
