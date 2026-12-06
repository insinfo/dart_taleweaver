/// Diagnostics shared by the DOCX importer, exporter and the editor shell.
library;

import 'dart:typed_data';

import '../document_serializer.dart';

const String docxFormat = 'docx';

/// Human-readable (pt-BR) descriptions of the stable feature keys reported
/// by the importer and exporter.
const Map<String, String> docxFeatureMessages = {
  'endnotes': 'Notas de fim não são suportadas e foram omitidas.',
  'superscript-subscript':
      'Sobrescrito e subscrito foram importados como texto normal.',
  'small-caps': 'Versalete foi importado como texto normal.',
  'hidden-text': 'Texto oculto foi importado como texto visível.',
  'text-effects': 'Efeitos de texto (contorno, relevo, sombra) foram omitidos.',
  'column-break': 'Quebras de coluna viraram quebras de linha.',
  'first-page-header':
      'Cabeçalho/rodapé diferente na primeira página foi ignorado.',
  'even-page-header': 'Cabeçalho/rodapé de páginas pares foi ignorado.',
  'paragraph-format-change':
      'Alterações controladas de formatação de parágrafo foram aplicadas.',
  'tracked-table-change': 'Alterações controladas em tabelas foram aplicadas.',
  'tracked-section-change':
      'Alterações controladas de seção ou numeração foram aplicadas.',
  'paragraph-borders': 'Bordas de parágrafo foram ignoradas.',
  'paragraph-shading': 'Sombreamento de parágrafo foi ignorado.',
  'cell-shading': 'Sombreamento de células de tabela foi ignorado.',
  'exact-line-spacing': 'Espaçamento de linha exato ou mínimo foi ignorado.',
  'charts': 'Gráficos não são suportados e foram omitidos.',
  'smartart': 'Elementos SmartArt foram omitidos.',
  'group-shapes': 'Grupos de formas foram omitidos.',
  'ole-objects': 'Objetos incorporados (OLE) foram omitidos.',
  'equations': 'Equações foram importadas como texto simples.',
  'floating-position':
      'Imagens e formas flutuantes tiveram a posição aproximada.',
  'inline-shape': 'Formas dentro de linhas de texto foram movidas para blocos.',
  'image-format':
      'Imagens em formato não suportado (EMF, WMF, TIFF, SVG) foram omitidas.',
  'vml-shapes': 'Formas VML antigas foram omitidas.',
  'fields': 'Campos não suportados foram mantidos com o último resultado.',
  'section-break-type':
      'Quebras de seção contínuas/pares/ímpares viraram quebras de página.',
  'unequal-columns': 'Colunas de larguras diferentes foram igualadas.',
  'line-numbering': 'Numeração de linhas foi ignorada.',
  'page-number-format':
      'Formato e início da numeração de páginas da seção foram ignorados.',
  'numbered-headings': 'Numeração automática de títulos foi ignorada.',
  'list-format':
      'Formatos de numeração não suportados foram convertidos em decimais.',
  'custom-footnote-mark':
      'Marcas personalizadas de notas de rodapé viraram números.',
  'table-row-offset':
      'Células deslocadas em linhas de tabela (gridBefore/After) foram ignoradas.',
  'alt-chunk': 'Conteúdo externo incorporado (altChunk) foi omitido.',
  'subdocument': 'Subdocumentos foram omitidos.',
  'ruby': 'Texto fonético (ruby) foi importado apenas com o texto base.',
  'frames': 'Quadros de texto (framePr) foram importados como parágrafos.',
  'external-image': 'Imagens vinculadas externamente foram mantidas por URL.',
  'toc-options':
      'Opções do sumário (níveis não contíguos, preenchimento) foram ajustadas.',
  'column-rule-style': 'Linha entre colunas foi exportada como linha simples.',
};

/// Non-fatal features found in a DOCX package but outside the model.
class DocxImportReport {
  /// Package parts that exist but were not imported at all.
  final Set<String> unsupportedParts;

  /// Stable keys of features that were dropped or approximated (see
  /// [docxFeatureMessages]).
  final Set<String> unsupportedFeatures;
  final int importedParagraphs;
  final int importedTables;
  final int importedImages;
  final int importedFootnotes;
  final int importedComments;
  final int importedSuggestions;
  final int importedHeadersFooters;

  const DocxImportReport({
    this.unsupportedParts = const {},
    this.unsupportedFeatures = const {},
    this.importedParagraphs = 0,
    this.importedTables = 0,
    this.importedImages = 0,
    this.importedFootnotes = 0,
    this.importedComments = 0,
    this.importedSuggestions = 0,
    this.importedHeadersFooters = 0,
  });

  bool get hasWarnings =>
      unsupportedParts.isNotEmpty || unsupportedFeatures.isNotEmpty;

  /// Human-readable pt-BR warnings, one per reported part / feature.
  List<String> get warnings => [
        for (final key in unsupportedFeatures)
          docxFeatureMessages[key] ?? 'Recurso não suportado: $key.',
        for (final part in unsupportedParts) 'Parte ignorada: $part.',
      ];
}

/// Result of exporting a DOCX package without discarding diagnostics.
class DocxExportResult {
  final Uint8List bytes;

  /// Stable keys of model features approximated in the package.
  final Set<String> unsupportedFeatures;

  const DocxExportResult(this.bytes, this.unsupportedFeatures);

  List<String> get warnings => [
        for (final key in unsupportedFeatures)
          docxFeatureMessages[key] ?? 'Recurso não suportado: $key.',
      ];
}

class UnsupportedDocxError extends MalformedDocumentError {
  final String reason;

  UnsupportedDocxError(this.reason) : super(docxFormat);

  @override
  String toString() => 'UnsupportedDocxError: $reason';
}
