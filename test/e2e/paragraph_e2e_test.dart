@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

void main() {
  editorGroup('Parágrafo', () {
    editorTest('alinhamento pelos atalhos Ctrl+E / Ctrl+R / Ctrl+J / Ctrl+L',
        (e) async {
      await e.selectText('Taleweaver');
      Future<String> align() => e.blockStyleOfText('Taleweaver', 'text-align');
      await e.press('Mod+e');
      await expectPoll(align, 'center');
      await expectLocator(e.testId('tw-command-align-center'))
          .toHaveAttribute('aria-pressed', 'true');
      await e.press('Mod+r');
      await expectPoll(align, anyOf('right', 'end'));
      await e.press('Mod+j');
      await expectPoll(align, 'justify');
      await e.press('Mod+l');
      await expectPoll(align, anyOf('left', 'start'));
      // The ribbon buttons do the same.
      await e.clickCommand('align-center');
      await expectPoll(align, 'center');
    });

    editorTest('espaçamento entre linhas (atalhos, botões e menu)', (e) async {
      Future<double> lineHeight() async {
        final value = await e.blockStyleOfText('Taleweaver', 'line-height');
        final fontSize = await e.styleOfText('Taleweaver', 'font-size');
        return double.parse(value.replaceAll('px', '')) /
            double.parse(fontSize.replaceAll('px', ''));
      }

      await e.selectText('Taleweaver');
      await e.press('Mod+2');
      await expectPoll(lineHeight, closeTo(2, 0.01));
      await e.press('Mod+5');
      await expectPoll(lineHeight, closeTo(1.5, 0.01));
      await e.press('Mod+1');
      await expectPoll(lineHeight, closeTo(1, 0.01));
      await e.clickCommand('line-spacing-double');
      await expectPoll(lineHeight, closeTo(2, 0.01));

      await e.clickCommand('line-spacing-menu');
      await expectLocator(e.testId('tw-menu-line-spacing-menu')).toBeVisible();
      await e.testId('tw-line-spacing-1.15').click();
      await expectLocator(e.testId('tw-menu-line-spacing-menu')).toHaveCount(0);
      await expectPoll(lineHeight, closeTo(1.15, 0.01));
    });

    editorTest('lista numerada com Tab para o nível 2 e Shift+Tab', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.typeText('primeiro');
      await e.clickCommand('numbering');
      await e.press('Enter');
      await e.typeText('segundo');
      await expectPoll(() => e.listMarkerOfText('primeiro'), '1.');
      await expectPoll(() => e.listMarkerOfText('segundo'), '2.');
      await expectLocator(e.testId('tw-command-numbering'))
          .toHaveAttribute('aria-pressed', 'true');

      await e.lineStart();
      await e.press('Tab');
      await expectPoll(() => e.listLevelOfText('segundo'), 2);
      expect(await e.listMarkerOfText('segundo'), 'a.');
      await e.press('Shift+Tab');
      await expectPoll(() => e.listLevelOfText('segundo'), 1);
      expect(await e.listMarkerOfText('segundo'), '2.');

      // Enter on an empty item leaves the list.
      await e.lineEnd();
      await e.press('Enter');
      await e.press('Enter');
      await e.typeText('fora da lista');
      await expectPoll(() => e.listMarkerOfText('fora da lista'), isNull);
    });

    editorTest('lista com marcadores pela faixa de opções', (e) async {
      await e.selectText('Taleweaver');
      await e.clickCommand('bullets');
      await expectPoll(() => e.listMarkerOfText('Taleweaver'), isNotNull);
      final marker = await e.listMarkerOfText('Taleweaver');
      expect(marker, isNot(matches(RegExp(r'^\d'))));
      await expectLocator(e.testId('tw-command-bullets'))
          .toHaveAttribute('aria-pressed', 'true');
      await e.clickCommand('bullets');
      await expectPoll(() => e.listMarkerOfText('Taleweaver'), isNull);
    });

    editorTest('galeria de estilos aplica Título 1 e volta ao Normal',
        (e) async {
      await e.selectText('Taleweaver');
      await e.testId('tw-style-heading-1').click();
      await expectPoll(() => e.blockTagOfText('Taleweaver'), 'h1');
      await expectLocator(e.testId('tw-style-heading-1'))
          .toHaveAttribute('aria-pressed', 'true');
      final size = double.parse((await e.styleOfText('Taleweaver', 'font-size'))
          .replaceAll('px', ''));
      expect(size, greaterThan(16));
      // Ctrl+Alt+2 = Título 2, Ctrl+Shift+N = Normal.
      await e.press('Mod+Alt+Digit2');
      await expectPoll(() => e.blockTagOfText('Taleweaver'), 'h2');
      await e.press('Mod+Shift+KeyN');
      await expectPoll(() => e.blockTagOfText('Taleweaver'), 'div');
      // The named-style gallery: "Título" (Title).
      await e.selectText('Taleweaver');
      await e.testId('tw-named-style-Title').click();
      await expectLocator(e.testId('tw-named-style-Title'))
          .toHaveAttribute('aria-pressed', 'true');
    });

    editorTest('pincel de formatação copia negrito e alinhamento', (e) async {
      await e.focusEnd();
      await e.press('Enter');
      await e.typeText('alvo do pincel');
      await e.selectText('Taleweaver');
      await e.press('Mod+b');
      await e.press('Mod+e');
      await expectPoll(() => e.styleOfText('Taleweaver', 'font-weight'), '700');

      await e.clickCommand('format-painter');
      await expectLocator(e.testId('tw-command-format-painter'))
          .toHaveAttribute('aria-pressed', 'true');
      // Paint by dragging over the target with the mouse.
      final target = e.surface.getByText('alvo do pincel');
      final box = (await target.boundingBox())!;
      await e.page.mouse.move(box.x + 1, box.y + box.height / 2);
      await e.page.mouse.down();
      await e.page.mouse
          .move(box.x + box.width - 1, box.y + box.height / 2, steps: 8);
      // Let the browser publish the drag selection (selectionchange is
      // asynchronous) before releasing the button, like a human would.
      await e.page.waitForTimeout(const Duration(milliseconds: 100));
      await e.page.mouse.up();
      await expectPoll(
          () => e.styleOfText('alvo do pincel', 'font-weight'), '700');
      await expectPoll(
          () => e.blockStyleOfText('alvo do pincel', 'text-align'), 'center');
      await expectLocator(e.testId('tw-command-format-painter'))
          .toHaveAttribute('aria-pressed', 'false');
    });

    editorTest('caixa de diálogo Parágrafo', (e) async {
      await e.selectText('Taleweaver');
      await e.clickCommand('paragraph-dialog');
      final dialog = e.testId('tw-paragraph-dialog');
      await expectLocator(dialog).toBeVisible();
      await e.testId('tw-para-align').selectOption('center');
      await e.testId('tw-para-indent-left').fill('36');
      await e.testId('tw-para-space-before').fill('18');
      await e.testId('tw-para-line-rule').selectOption('exact');
      await e.testId('tw-para-line-value').fill('24');
      await e.testId('tw-para-tab-breaks').click();
      await expectLocator(e.testId('tw-para-panel-breaks')).toBeVisible();
      await e.testId('tw-para-keep-next').check();
      await e.testId('tw-para-apply').click();
      await expectLocator(dialog).toHaveCount(0);

      await expectPoll(
          () => e.blockStyleOfText('Taleweaver', 'text-align'), 'center');
      expect(await e.blockStyleOfText('Taleweaver', 'line-height'), '24px');
      expect(await e.blockStyleOfText('Taleweaver', 'margin-left'), '36px');
      expect(await e.blockStyleOfText('Taleweaver', 'margin-top'), '18px');

      // One undo step reverts the whole dialog.
      await e.press('Mod+z');
      await expectPoll(() => e.blockStyleOfText('Taleweaver', 'text-align'),
          anyOf('left', 'start'));
      expect(await e.blockStyleOfText('Taleweaver', 'margin-left'), '0px');
    });
  });
}
