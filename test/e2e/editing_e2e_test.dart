@Tags(['e2e'])
library;

import 'dart:io';

import 'support/editor_harness.dart';

const _initial =
    'Este documento demonstra o editor Taleweaver incorporado em uma aplicação Dart.';

void main() {
  editorGroup('Edição básica', () {
    editorTest('carrega a página com o conteúdo inicial', (e) async {
      expect(await e.page.title(), 'Taleweaver — Editor Word');
      await expectLocator(e.testId('tw-ribbon-tabs')).toBeVisible();
      await expectLocator(e.surface).toHaveAttribute('contenteditable', 'true');
      expect(await e.documentText(), contains(_initial));
      await e.waitForStatus('Página 1 de 1');
      await expectLocator(e.testId('tw-status-words'))
          .toHaveText('11 palavras');
      await expectLocator(e.testId('tw-save-state')).toHaveText('Salvo');
    });

    editorTest('digitação no fim do documento', (e) async {
      await e.focusEnd();
      await e.typeText(' Texto digitado.');
      await e.expectDocumentText(contains('aplicação Dart. Texto digitado.'));
      await expectLocator(e.testId('tw-status-words'))
          .toHaveText('13 palavras');
    });

    editorTest('Enter, Backspace e Delete atravessam parágrafos', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.typeText('Segundo');
      await e.press('Enter');
      await e.typeText('Terceiro');
      await expectPoll(e.paragraphs, [_initial, 'Segundo', 'Terceiro']);

      // Backspace at the start of a paragraph joins it with the previous.
      await e.lineStart();
      await e.press('Backspace');
      await expectPoll(e.paragraphs, [_initial, 'SegundoTerceiro']);

      // Delete at the end of a paragraph pulls the next one in.
      await e.press('Enter');
      await e.press('ArrowLeft');
      await e.press('Delete');
      await expectPoll(e.paragraphs, [_initial, 'SegundoTerceiro']);

      // Plain Backspace / Delete remove one character.
      await e.lineEnd();
      await e.press('Backspace');
      await e.lineStart();
      await e.press('Delete');
      await expectPoll(e.paragraphs, [_initial, 'egundoTerceir']);
    });

    editorTest('desfazer e refazer pelo teclado e pela barra de título',
        (e) async {
      await e.focusEnd();
      await e.typeText(' alfa');
      await e.expectDocumentText(endsWith('Dart. alfa'));
      await e.press('Mod+z');
      await e.expectDocumentText(isNot(contains('alfa')));
      await e.press('Mod+y');
      await e.expectDocumentText(endsWith('Dart. alfa'));
      await e.press('Mod+z');
      await e.expectDocumentText(isNot(contains('alfa')));
      await e.press('Mod+Shift+z');
      await e.expectDocumentText(endsWith('Dart. alfa'));

      await e.clickCommand('undo');
      await e.expectDocumentText(isNot(contains('alfa')));
      await e.clickCommand('redo');
      await e.expectDocumentText(endsWith('Dart. alfa'));
    });

    editorTest('Cmd+Z e Cmd+B no macOS (user agent de Mac)', (e) async {
      expect(e.macUserAgent, isTrue);
      await e.focusEnd();
      await e.typeText(' alfa');
      await e.page.keyboard.press('Meta+z');
      await e.expectDocumentText(isNot(contains('alfa')));
      await e.selectText('Taleweaver');
      await e.page.keyboard.press('Meta+b');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '700');
    },
        skip: !Platform.isMacOS
            ? 'Só faz sentido num host macOS (user agent de Mac).'
            : 'BUG: TaleweaverEditor cria o DigitalEditorController sem `mac:` '
                '(word_editor.dart, _mount), e o DigitalEditorHost herda '
                '`controller.mac == false`; num Mac, Cmd+Z/Cmd+Y/Cmd+B/Cmd+I/'
                'Cmd+U/Cmd+Enter não fazem nada (só Ctrl funciona).');

    editorTest('colar HTML e texto puro da área de transferência', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.paste(
          html: '<p>Colado <b>negrito</b> e <i>itálico</i></p>',
          text: 'Colado negrito e itálico');
      await e.expectDocumentText(contains('Colado negrito e itálico'));
      expect(await e.styleOfText('negrito', 'font-weight'), '700');
      expect(await e.styleOfText('itálico', 'font-style'), 'italic');

      await e.press('Enter');
      await e.paste(text: 'Só texto\nem duas linhas');
      await e.expectDocumentText(contains('Só texto'));
      await expectPoll(
          e.paragraphs, containsAllInOrder(['Só texto', 'em duas linhas']));
    });

    editorTest('menu de contexto com o botão direito', (e) async {
      await e.selectText('Taleweaver');
      await e.surface
          .getByText('Taleweaver', exact: false)
          .first
          .click(button: 'right');
      final menu = e.testId('tw-context-menu');
      await expectLocator(menu).toBeVisible();
      await expectLocator(e.testId('tw-context-copy')).toBeVisible();
      await expectLocator(e.testId('tw-context-link')).toBeVisible();
      await e.press('Escape');
      await expectLocator(menu).toHaveCount(0);
    });

    editorTest('zoom pela barra de status', (e) async {
      final zoom = e.testId('tw-status-zoom');
      await expectLocator(zoom).toHaveText('100%');
      await e.testId('tw-command-zoom-in').click();
      await expectLocator(zoom).toHaveText('110%');
      await e.testId('tw-command-zoom-out').click();
      await e.testId('tw-command-zoom-out').click();
      await expectLocator(zoom).toHaveText('90%');
      await e.clickCommand('zoom-100', tab: 'view');
      await expectLocator(zoom).toHaveText('100%');
    });

    editorTest('barra de status acompanha palavras e páginas', (e) async {
      await e.focusEnd();
      await e.typeText(' um dois três');
      await expectLocator(e.testId('tw-status-words'))
          .toHaveText('14 palavras');
      await e.press('Mod+Enter');
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText(RegExp(r'de 2\b'));
      await e.typeText('Na segunda página');
      await e.surface.getByText('Na segunda página').click();
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText('Página 2 de 2');
    });

    editorTest('"Página X" segue o cursor do teclado após Ctrl+Enter',
        (e) async {
      await e.focusEnd();
      await e.press('Mod+Enter');
      await e.typeText('Na segunda página');
      await expectLocator(e.testId('tw-status-page'))
          .toHaveText('Página 2 de 2');
    },
        skip: 'BUG: depois de Ctrl+Enter e digitação o cursor está na página 2 '
            'mas a barra de status continua em "Página 1 de 2"; só atualiza '
            'quando o cursor é posicionado com o mouse.');
  });
}
