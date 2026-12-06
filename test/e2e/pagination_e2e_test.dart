@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

/// 60 short paragraphs: more than one A4/Letter page of body text.
final String _longText = [
  for (var i = 1; i <= 60; i++) 'Parágrafo número $i do texto longo.',
].join('\n');

void main() {
  editorGroup('Paginação, cabeçalho e rodapé', () {
    Future<int> pageCount(EditorPage e) async =>
        int.parse(await e.page.evaluate(
            '() => document.querySelector(\'[data-testid="tw-editor-surface"] '
            '.tw-editor__pagination\').dataset.pageCount') as String);

    editorTest('texto longo flui para a página 2', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.paste(text: _longText);
      await e.expectDocumentText(contains('Parágrafo número 60'));
      await expectPoll(() => pageCount(e), greaterThanOrEqualTo(2));
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText(RegExp(r'de [2-9]'));

      // The last paragraph sits below the first page.
      final pageHeight = await e.page.evaluate('''() => parseFloat(
          getComputedStyle(document.querySelector('[data-testid="tw-editor"]'))
              .getPropertyValue('--tw-page-height'))''') as num;
      final first = (await e.surface
          .getByText('Parágrafo número 1 do texto longo.', exact: true)
          .boundingBox())!;
      final last = (await e.surface
          .getByText('Parágrafo número 60 do texto longo.', exact: true)
          .boundingBox())!;
      expect(last.y - first.y, greaterThan(pageHeight * 0.8));

      // Removing the text brings the document back to one page.
      await e.press('Mod+z');
      await expectPoll(() => pageCount(e), 1);
      await e.waitForStatus('Página 1 de 1');
    });

    editorTest('cabeçalho repetido e número de página no rodapé', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.paste(text: _longText);
      await expectPoll(() => pageCount(e), greaterThanOrEqualTo(2));

      // Inserir › Cabeçalho: edit the header, type, close.
      await e.clickCommand('header', tab: 'insert');
      await expectLocator(e.testId('tw-editor'))
          .toHaveClass(RegExp('tw-editor--in-header-footer'));
      await expectLocator(e.testId('tw-ribbon-tab-header-footer'))
          .toBeVisible();
      await e.typeText('Relatório anual');
      await e.clickCommand('hf-close', tab: 'header-footer');
      await expectLocator(e.testId('tw-editor'))
          .not
          .toHaveClass(RegExp('tw-editor--in-header-footer'));
      await expectLocator(e.testId('tw-header-surface'))
          .toContainText('Relatório anual');
      expect(await e.documentText(), isNot(contains('Relatório anual')));
      // Page 1 shows the live header surface; the following pages show its
      // projection.
      await expectLocator(e.testId('tw-page-header'))
          .toContainText('Relatório anual');
      await expectLocator(e.surface
              .locator('.tw-editor__page-header[data-page-number="2"]'))
          .toHaveText('Relatório anual');

      // Inserir › Número de Página › Inferior centralizado.
      await e.clickCommand('page-number-menu', tab: 'insert');
      await e.testId('tw-page-number-bottom-center').click();
      await expectLocator(e.testId('tw-page-footer')).toHaveText('1');
      await expectLocator(e.surface
              .locator('.tw-editor__page-footer[data-page-number="2"]'))
          .toHaveText('2');
      final last = await pageCount(e);
      await expectLocator(e.surface
              .locator('.tw-editor__page-footer[data-page-number="$last"]'))
          .toHaveText('$last');
    });
  });
}
