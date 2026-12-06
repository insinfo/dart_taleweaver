@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

void main() {
  editorGroup('Formatação de caracteres', () {
    editorTest('negrito, itálico e sublinhado pela faixa de opções', (e) async {
      await e.selectText('Taleweaver');
      await e.clickCommand('bold');
      await e.clickCommand('italic');
      await e.clickCommand('underline');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '700');
      expect(await e.styleOfText('Taleweaver', 'font-style'), 'italic');
      expect(await e.styleOfText('Taleweaver', 'text-decoration-line'),
          contains('underline'));
      // The rest of the paragraph is untouched.
      expect(await e.styleOfText('Este documento', 'font-weight'), '400');
      // The ribbon mirrors the selection.
      await expectLocator(e.testId('tw-command-bold'))
          .toHaveAttribute('aria-pressed', 'true');
    });

    editorTest('negrito, itálico e sublinhado pelo teclado', (e) async {
      await e.selectText('documento');
      await e.press('Mod+b');
      await expectPoll(() => e.styleOfText('documento', 'font-weight'), '700');
      await e.press('Mod+i');
      await expectPoll(
          () => e.styleOfText('documento', 'font-style'), 'italic');
      await e.press('Mod+u');
      await expectPoll(() => e.styleOfText('documento', 'text-decoration-line'),
          contains('underline'));
      await e.press('Mod+b');
      await expectPoll(() => e.styleOfText('documento', 'font-weight'), '400');
    });

    editorTest('sobrescrito e subscrito (ribbon e Ctrl+= / Ctrl+Shift+=)',
        (e) async {
      await e.selectText('Dart');
      await e.clickCommand('superscript');
      await expectPoll(() => e.styleOfText('Dart', 'vertical-align'), 'super');
      await e.clickCommand('subscript');
      await expectPoll(() => e.styleOfText('Dart', 'vertical-align'), 'sub');

      await e.selectText('editor');
      await e.press('Mod+Shift+Equal');
      await expectPoll(
          () => e.styleOfText('editor', 'vertical-align'), 'super');
      await e.press('Mod+Equal');
      await expectPoll(() => e.styleOfText('editor', 'vertical-align'), 'sub');
      await e.press('Mod+Equal');
      await expectPoll(
          () => e.styleOfText('editor', 'vertical-align'), 'baseline');
    });

    editorTest('tamanho da fonte pela lista e por Ctrl+] / Ctrl+[', (e) async {
      Future<double> size(String needle) async => double.parse(
          (await e.styleOfText(needle, 'font-size')).replaceAll('px', ''));
      final base = await size('Taleweaver');
      await e.selectText('Taleweaver');
      await e.testId('tw-command-font-size').selectOption('24');
      // The digital view renders the point value as CSS px (24 -> 24px),
      // so only the relative sizes are asserted here.
      await expectPoll(() => size('Taleweaver'), greaterThan(base));
      final at24 = await size('Taleweaver');
      expect(await size('Este documento'), base);
      await e.selectText('Taleweaver');
      await e.press('Mod+BracketRight');
      await expectPoll(() => size('Taleweaver'), greaterThan(at24));
      await expectLocator(e.testId('tw-command-font-size')).toHaveValue('25');
      await e.press('Mod+BracketLeft');
      await expectPoll(() => size('Taleweaver'), at24);
      await expectLocator(e.testId('tw-command-font-size')).toHaveValue('24');
    });

    editorTest('família da fonte pela lista', (e) async {
      await e.selectText('Taleweaver');
      await e.testId('tw-command-font-family').selectOption('Georgia');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-family'),
          contains('Georgia'));
    });

    editorTest('cor da fonte e realce', (e) async {
      await e.selectText('Taleweaver');
      await e.testId('tw-command-text-color').fill('#c00000');
      await expectPoll(
          () => e.styleOfText('Taleweaver', 'color'), 'rgb(192, 0, 0)');
      await e.selectText('documento');
      await e.testId('tw-command-highlight').fill('#ffff00');
      await expectPoll(() => e.styleOfText('documento', 'background-color'),
          'rgb(255, 255, 0)');
    });

    editorTest('limpar formatação', (e) async {
      await e.selectText('Taleweaver');
      await e.press('Mod+b');
      await e.press('Mod+i');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '700');
      await e.selectText('Taleweaver');
      await e.clickCommand('clear-format');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '400');
      expect(await e.styleOfText('Taleweaver', 'font-style'), 'normal');
    });

    editorTest('caixa de diálogo Fonte (Ctrl+D)', (e) async {
      await e.selectText('Taleweaver');
      await e.press('Mod+d');
      final dialog = e.testId('tw-font-dialog');
      await expectLocator(dialog).toBeVisible();
      await expectLocator(dialog).toHaveAttribute('role', 'dialog');
      await e.testId('tw-font-style').selectOption('bold-italic');
      await e.testId('tw-font-size').fill('20');
      await e.testId('tw-font-effect-small-caps').check();
      await e.testId('tw-font-apply').click();
      await expectLocator(dialog).toHaveCount(0);
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '700');
      expect(await e.styleOfText('Taleweaver', 'font-style'), 'italic');
      expect(await e.styleOfText('Taleweaver', 'font-size'), '20px');
      expect(
          await e.styleOfText('Taleweaver', 'font-variant-caps'), 'small-caps');

      // Escape closes without applying.
      await e.selectText('documento');
      await e.press('Mod+d');
      await expectLocator(dialog).toBeVisible();
      await e.testId('tw-font-effect-small-caps').check();
      await e.press('Escape');
      await expectLocator(dialog).toHaveCount(0);
      expect(await e.styleOfText('documento', 'font-variant-caps'), 'normal');

      // The launcher on the ribbon opens the same dialog.
      await e.clickCommand('font-dialog');
      await expectLocator(dialog).toBeVisible();
      await e.testId('tw-font-cancel').click();
      await expectLocator(dialog).toHaveCount(0);
    });
  });
}
