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
      await e.clickRibbonTab('insert');
      expect(await e.documentHasFocus(), isTrue);
      await e.clickCommand('page-break');
      await e.typeText('Depois da quebra');
      await e.expectDocumentText(contains('Depois da quebra'));
    });

    editorTest('a faixa continua navegável pelo teclado', (e) async {
      await e.focusEnd();
      // Tab parada na aba selecionada; setas trocam de aba sem sair da faixa.
      await e.testId('tw-ribbon-tab-home').focus();
      await e.press('ArrowRight');
      await expectLocator(e.testId('tw-ribbon-tab-insert')).toBeFocused();
      await expectLocator(e.testId('tw-ribbon-tab-insert'))
          .toHaveAttribute('aria-selected', 'true');
      await e.press('ArrowLeft');
      await expectLocator(e.testId('tw-ribbon-tab-home')).toBeFocused();
      await e.press('End');
      await expectLocator(e.testId('tw-ribbon-tab-view'))
          .toHaveAttribute('aria-selected', 'true');
      // Enter numa aba (ativação pelo teclado) mantém o foco nela.
      await e.press('Home');
      await e.press('Enter');
      await expectLocator(e.testId('tw-ribbon-tab-file')).toBeFocused();
      // Esc volta ao documento, com o cursor onde estava.
      await e.press('Escape');
      expect(await e.documentHasFocus(), isTrue);
      await e.typeText(' fim');
      await e.expectDocumentText(endsWith('Dart. fim'));
      // Um clique numa aba com o foco na faixa também devolve o foco.
      await e.testId('tw-ribbon-tab-home').focus();
      await e.clickRibbonTab('insert');
      expect(await e.documentHasFocus(), isTrue);
    });

    editorTest('nota de rodapé: referência no texto e texto da nota',
        (e) async {
      await e.selectText('Taleweaver');
      await e.press('ArrowRight');
      await e.clickCommand('footnote', tab: 'insert');
      // The reference mark is inserted after "Taleweaver".
      await expectLocator(e.surface.locator('[data-inline-embed]'))
          .toHaveText('1');
      // Word moves the caret into the new note at the foot of the page.
      final note = e.testId('tw-note');
      await expectLocator(note).toHaveCount(1);
      await expectLocator(note.getByTestId('tw-note-number')).toHaveText('1');
      final body = note.getByTestId('tw-note-surface');
      await expectLocator(body).toBeFocused();
      await e.typeText('Texto da nota');
      await expectLocator(body).toHaveText('Texto da nota');
      expect(await e.documentText(), isNot(contains('Texto da nota')));

      // The note is drawn at the bottom of page 1: below the text and the
      // separator rule, above the page footer.
      await expectLocator(note).toHaveAttribute('data-page-number', '1');
      final geometry = await e.page.evaluate('''() => {
        const s = document.querySelector('[data-testid="tw-editor-surface"]');
        const note = document.querySelector('[data-testid="tw-note"]')
            .getBoundingClientRect();
        const ref = s.querySelector('[data-tw-note-ref]')
            .getBoundingClientRect();
        const footer = s.querySelector(
            '.tw-editor__page-footer[data-page-number="1"]')
            .getBoundingClientRect();
        const rule = s.querySelector(
            '[data-tw-note-area][data-page-number="1"] .tw-editor__note-separator');
        return [note.top - ref.bottom, footer.top - note.bottom,
            footer.top - note.top, !!rule];
      }''') as List;
      expect(geometry[0] as num, greaterThan(0));
      expect(geometry[1] as num, greaterThanOrEqualTo(-1));
      expect(geometry[2] as num, lessThan(120));
      expect(geometry[3], isTrue);

      // Double-clicking the note number goes back to the reference.
      await note.getByTestId('tw-note-number').dblclick();
      await expectLocator(e.surface).toBeFocused();
      await e.typeText('!');
      await e.expectDocumentText(contains('Taleweaver1!'));
      await expectLocator(body).toHaveText('Texto da nota');
    });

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
