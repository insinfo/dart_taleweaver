@Tags(['e2e'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';

import '../docx_test_support.dart';
import 'support/editor_harness.dart';

/// `word/document.xml` text of a DOCX package.
String _documentXml(List<int> bytes) =>
    utf8.decode(readZip(Uint8List.fromList(bytes))['word/document.xml']!);

void main() {
  editorGroup('Arquivo', () {
    editorTest('Salvar como DOCX baixa um pacote com o texto editado',
        (e) async {
      await e.focusEnd();
      await e.typeText(' Texto salvo.');
      await e.selectText('Texto salvo.');
      await e.press('Mod+b');
      await e.clickRibbonTab('file');
      final download =
          await e.captureDownload(() => e.clickCommand('save-docx'));
      expect(download.name, endsWith('.docx'));
      // A ZIP (OOXML) package that the core decoder reads back.
      expect(download.bytes.take(2), [0x50, 0x4b]);
      expect(validateDocxPackage(Uint8List.fromList(download.bytes)), isEmpty);
      final xml = _documentXml(download.bytes);
      expect(xml, contains('Taleweaver'));
      expect(xml, contains('Texto salvo.'));
      expect(xml, contains('<w:b/>'));
      await expectLocator(e.testId('tw-save-state')).toHaveText('DOCX salvo');
    });

    Future<void> openDocx(EditorPage e) async {
      final docx = encodeDocx(build(box('document', [
        t('Relatório importado'),
        p([
          tx('Parte em '),
          tx('negrito', {'bold': true}),
          tx(' no DOCX.')
        ]),
      ])));
      await e.clickRibbonTab('file');
      await e.chooseFile(() => e.clickCommand('open-docx'),
          name: 'Relatorio.docx',
          mimeType: 'application/vnd.openxmlformats-officedocument'
              '.wordprocessingml.document',
          bytes: docx);
      await expectLocator(e.testId('tw-save-state')).toHaveText('Carregado');
    }

    editorTest('Abrir DOCX pelo seletor de arquivo carrega o documento',
        (e) async {
      await openDocx(e);
      // The model was replaced: the status bar counts the imported words.
      await expectLocator(e.testId('tw-status-words')).toHaveText('7 palavras');
      // (Re-render workaround, see the skipped test below.)
      await e.surface.click();
      await e.press('Mod+Home');
      await e.typeText('» ');
      await e.expectDocumentText(
          '» Relatório importado\nParte em negrito no DOCX.');
      expect(await e.styleOfText('negrito', 'font-weight'), '700');
    });

    editorTest('Abrir DOCX mostra o conteúdo importado imediatamente',
        (e) async {
      await openDocx(e);
      await e
          .expectDocumentText('Relatório importado\nParte em negrito no DOCX.');
    },
        skip: 'BUG: depois de Arquivo › Abrir DOCX o modelo é substituído '
            '(status "Carregado", contagem de palavras do arquivo novo), mas '
            'a superfície do documento continua mostrando o texto antigo até '
            'a próxima edição (digitar uma tecla redesenha tudo).');

    editorTest('Exportar PDF baixa um arquivo %PDF', (e) async {
      await e.clickRibbonTab('file');
      final download =
          await e.captureDownload(() => e.clickCommand('export-pdf'));
      expect(download.name, endsWith('.pdf'));
      expect(ascii.decode(download.bytes.take(5).toList()), '%PDF-');
      expect(
          ascii.decode(download.bytes.sublist(download.bytes.length - 8),
              allowInvalid: true),
          contains('%%EOF'));
    });

    editorTest('Novo documento pergunta antes de descartar alterações',
        (e) async {
      await e.focusEnd();
      await e.typeText(' rascunho');
      await e.clickRibbonTab('file');
      await e.clickCommand('new-document');
      final dialog = e.testId('tw-new-confirm-dialog');
      await expectLocator(dialog).toBeVisible();
      await e.testId('tw-new-discard').click();
      await expectLocator(dialog).toHaveCount(0);
      await e.expectDocumentText('');
      await expectLocator(e.testId('tw-status-words')).toHaveText('0 palavras');
      // The new document is editable right away.
      await e.typeText('Documento novo');
      await e.expectDocumentText('Documento novo');
    });
  });
}
