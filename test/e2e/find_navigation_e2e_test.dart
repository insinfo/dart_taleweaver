@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

void main() {
  editorGroup('Localizar, substituir e navegação', () {
    editorTest('Ctrl+H: localizar, substituir e substituir tudo', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.typeText('dart aqui e dart ali.');
      await e.press('Mod+h');
      final dialog = e.testId('tw-find-dialog');
      await expectLocator(dialog).toBeVisible();
      // Ctrl+H focuses the replacement field.
      await expectLocator(e.testId('tw-find-replacement')).toBeFocused();

      await e.testId('tw-find-query').fill('dart');
      await expectLocator(e.testId('tw-find-result'))
          .toHaveText('1 de 3 ocorrências');
      await e.testId('tw-find-next').click();
      await expectLocator(e.testId('tw-find-result'))
          .toHaveText('2 de 3 ocorrências');

      // Case-sensitive: only the two lowercase "dart".
      await e.testId('tw-find-case-sensitive').check();
      await expectLocator(e.testId('tw-find-result'))
          .toContainText('de 2 ocorrências');

      await e.testId('tw-find-replacement').fill('Flutter');
      await e.testId('tw-find-replace').click();
      await e.expectDocumentText(anyOf(contains('Flutter aqui e dart ali.'),
          contains('dart aqui e Flutter ali.')));
      await e.testId('tw-find-replace-all').click();
      await e.expectDocumentText(contains('Flutter aqui e Flutter ali.'));
      expect(await e.documentText(), contains('aplicação Dart.'));

      // Escape closes the dialog (from the search field; see the skipped
      // test below for the buttons).
      await e.testId('tw-find-query').focus();
      await e.press('Escape');
      await expectLocator(dialog).toHaveCount(0);
      // Replacing is one undoable document edit.
      await e.press('Mod+z');
      await e.expectDocumentText(contains('Flutter aqui e dart ali.'));
    });

    editorTest('Esc fecha Localizar e substituir com o foco num botão',
        (e) async {
      await e.press('Mod+h');
      await e.testId('tw-find-query').fill('Dart');
      await e.testId('tw-find-next').click();
      await e.press('Escape');
      await expectLocator(e.testId('tw-find-dialog')).toHaveCount(0);
      // The focus goes back to the document.
      expect(await e.documentHasFocus(), isTrue);

      // Also from a checkbox, and from "Ir para" (Ctrl+G) buttons.
      await e.press('Mod+h');
      await e.testId('tw-find-whole-word').focus();
      await e.press('Escape');
      await expectLocator(e.testId('tw-find-dialog')).toHaveCount(0);
      await e.press('Mod+g');
      await e.testId('tw-goto-cancel').focus();
      await e.press('Escape');
      await expectLocator(e.testId('tw-goto-dialog')).toHaveCount(0);
      expect(await e.documentHasFocus(), isTrue);
    });

    editorTest('Ctrl+F abre o painel de navegação com títulos e resultados',
        (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.typeText('Capítulo um');
      await e.press('Mod+Alt+Digit1');
      await e.press('Enter');
      await e.typeText('Texto do capítulo.');
      await e.press('Enter');
      await e.typeText('Capítulo dois');
      await e.press('Mod+Alt+Digit1');
      await e.press('Enter');
      await e.typeText('Mais texto.');

      await e.press('Mod+f');
      final pane = e.testId('tw-navigation-pane');
      await expectLocator(pane).toBeVisible();
      await expectLocator(e.testId('tw-nav-search')).toBeFocused();
      await expectLocator(e.testId('tw-find-dialog')).toHaveCount(0);
      await expectLocator(pane.getByTestId('tw-nav-heading'))
          .toHaveText(['Capítulo um', 'Capítulo dois']);

      // Clicking a heading moves the caret there.
      await pane.getByTestId('tw-nav-heading').first.click();
      await e.typeText('>> ');
      await e.expectDocumentText(contains('>> Capítulo um'));

      await e.testId('tw-nav-search').fill('texto');
      await expectLocator(pane.getByTestId('tw-nav-result')).toHaveCount(2);
      await expectLocator(e.testId('tw-nav-count')).toContainText('2');
      await expectLocator(e.surface.locator('.tw-find')).toHaveCount(2);
      await pane.getByTestId('tw-nav-result').nth(1).click();
      await expectPoll(e.selectedText, equalsIgnoringCase('texto'));

      await e.testId('tw-pane-close').click();
      await expectLocator(pane).toHaveCount(0);
      await expectLocator(e.surface.locator('.tw-find')).toHaveCount(0);
    });
  });
}
