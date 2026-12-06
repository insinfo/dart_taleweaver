@Tags(['e2e'])
library;

import 'dart:convert';

import 'support/editor_harness.dart';

/// A 2x2 red PNG.
final List<int> _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGP4z8AARAwQCgAf7gP9i18U1AAAAABJRU5ErkJggg==');

void main() {
  editorGroup('Inserir', () {
    Future<int> rows(EditorPage e) async => await e.page.evaluate(
            '() => document.querySelectorAll(\'[data-testid="tw-editor-surface"] table tr\').length')
        as int;
    Future<int> columns(EditorPage e) async => await e.page.evaluate(
            '() => { const r = document.querySelector(\'[data-testid="tw-editor-surface"] table tr\'); return r ? r.children.length : 0; }')
        as int;

    editorTest('tabela pela grade, digitação nas células e linhas/colunas',
        (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.clickCommand('table', tab: 'insert');
      await expectLocator(e.testId('tw-table-picker')).toBeVisible();
      await e.testId('tw-table-picker-2x3').hover();
      await expectLocator(e.testId('tw-table-picker-label')).toContainText('3');
      await e.testId('tw-table-picker-2x3').click();
      await expectLocator(e.testId('tw-table-picker')).toHaveCount(0);
      await expectPoll(() => rows(e), 2);
      expect(await columns(e), 3);

      // The caret is in the first cell; Tab moves to the next one.
      await e.typeText('A1');
      await e.press('Tab');
      await e.typeText('B1');
      await expectLocator(e.surface.locator('table td').nth(0))
          .toHaveText('A1');
      await expectLocator(e.surface.locator('table td').nth(1))
          .toHaveText('B1');

      // The contextual "Layout da Tabela" tab appears inside a table.
      await expectLocator(e.testId('tw-ribbon-tab-table')).toBeVisible();
      await e.clickCommand('table-row-below', tab: 'table');
      await expectPoll(() => rows(e), 3);
      await e.clickCommand('table-column-right');
      await expectPoll(() => columns(e), 4);
      await e.clickCommand('table-delete-row');
      await expectPoll(() => rows(e), 2);

      // Tab in the last cell adds a row.
      await e.surface.locator('table td').last.click();
      await e.press('Tab');
      await expectPoll(() => rows(e), 3);
    });

    editorTest('imagem do computador (seletor de arquivo)', (e) async {
      await e.focusEnd();
      await e.chooseFile(() => e.clickCommand('image', tab: 'insert'),
          name: 'quadrado.png', mimeType: 'image/png', bytes: _png);
      final image = e.surface.locator('img');
      await expectLocator(image).toHaveCount(1);
      await expectLocator(image)
          .toHaveAttribute('src', RegExp(r'^(data|blob):'));
      // Selecting the image shows the contextual "Formato da Imagem" tab.
      await image.click();
      await expectLocator(e.testId('tw-ribbon-tab-image')).toBeVisible();
    });

    editorTest('link pelo Ctrl+K', (e) async {
      await e.selectText('Taleweaver');
      await e.press('Mod+k');
      final dialog = e.testId('tw-link-dialog');
      await expectLocator(dialog).toBeVisible();
      await e.testId('tw-link-url').fill('https://example.com/taleweaver');
      await e.testId('tw-link-apply').click();
      await expectLocator(dialog).toHaveCount(0);
      final anchor =
          e.surface.locator('a[href="https://example.com/taleweaver"]');
      await expectLocator(anchor).toHaveText('Taleweaver');
    });

    editorTest('quebra de página (Ctrl+Enter e Inserir › Quebra de página)',
        (e) async {
      await e.focusEnd();
      await e.press('Mod+Enter');
      await e.typeText('Página dois');
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText(RegExp('de 2'));
      await e.clickCommand('page-break', tab: 'insert');
      await e.typeText('Página três');
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText(RegExp('de 3'));
      await expectPoll(
          e.paragraphs, containsAllInOrder(['Página dois', 'Página três']));
    });

    editorTest('o foco volta ao documento depois de trocar de aba na faixa',
        (e) async {
      await e.focusEnd();
      await e.clickRibbonTab('insert', keepFocus: false);
      await e.clickCommand('page-break');
      await e.typeText('Depois da quebra');
      await e.expectDocumentText(contains('Depois da quebra'));
    },
        skip: 'BUG: clicar numa aba da faixa (ex.: "Inserir") move o foco '
            'para o botão da aba e o editor não o devolve ao documento; o '
            'comando seguinte (Quebra de página, Nota de rodapé...) funciona, '
            'mas o texto digitado depois se perde até o usuário clicar no '
            'documento.');

    editorTest('nota de rodapé: referência no texto e texto da nota',
        (e) async {
      await e.selectText('Taleweaver');
      await e.press('ArrowRight');
      await e.clickCommand('footnote', tab: 'insert');
      // The reference mark is inserted after "Taleweaver".
      await expectLocator(e.surface.locator('[data-inline-embed]'))
          .toHaveText('1');
      // Word moves the caret into the note area at the bottom of the page.
      await e.typeText('Texto da nota');
      await expectLocator(e.page.getByText('Texto da nota')).toBeVisible();
      expect(await e.documentText(), isNot(contains('Texto da nota')));
    },
        skip: 'FALTA: "Nota de rodapé" só insere a marca de referência; o '
            'Layout de impressão (visão digital) não mostra nem deixa editar '
            'a área das notas no pé da página, e o cursor continua no corpo '
            'do texto (o que se digita em seguida vai para o parágrafo).');

    editorTest('nota de rodapé insere a marca de referência numerada',
        (e) async {
      await e.selectText('Taleweaver');
      await e.press('ArrowRight');
      await e.clickCommand('footnote', tab: 'insert');
      await expectLocator(e.surface.locator('[data-inline-embed]'))
          .toHaveText('1');
      await e.selectText('Dart');
      await e.press('ArrowRight');
      await e.clickCommand('footnote');
      await expectLocator(e.surface.locator('[data-inline-embed]'))
          .toHaveText(['1', '2']);
      await e.press('Mod+z');
      await expectLocator(e.surface.locator('[data-inline-embed]'))
          .toHaveCount(1);
    });

    editorTest('símbolo pela galeria e pela caixa de diálogo', (e) async {
      await e.focusEnd();
      await e.clickCommand('symbol', tab: 'insert');
      await expectLocator(e.testId('tw-symbol-gallery')).toBeVisible();
      await e.testId('tw-symbol-©').click();
      await expectLocator(e.testId('tw-symbol-gallery')).toHaveCount(0);
      await e.expectDocumentText(endsWith('Dart.©'));

      await e.clickCommand('symbol');
      await e.testId('tw-symbol-more').click();
      await expectLocator(e.testId('tw-symbol-dialog')).toBeVisible();
      await e.testId('tw-symbol-tab-special').click();
      await e.testId('tw-special-Travessão').click();
      await expectLocator(e.testId('tw-symbol-status'))
          .toContainText('Travessão');
      await e.testId('tw-symbol-apply').click();
      await expectLocator(e.testId('tw-symbol-dialog')).toHaveCount(0);
      await e.expectDocumentText(endsWith('Dart.©—'));
    });
  });
}
