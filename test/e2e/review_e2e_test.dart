@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

void main() {
  editorGroup('Revisão', () {
    editorTest(
        'controlar alterações (Ctrl+Shift+E): sugestões, aceitar e '
        'rejeitar', (e) async {
      final track = e.testId('tw-status-track');
      await expectLocator(track).toContainText('Desativado');
      await e.focusEnd();
      await e.press('Mod+Shift+e');
      await expectLocator(track).toContainText('Ativado');
      await expectLocator(e.testId('tw-command-track-changes'))
          .toHaveAttribute('aria-pressed', 'true');

      // An insertion shows underlined, a deletion struck through (the text
      // stays in the document until the change is accepted).
      await e.typeText(' novo');
      await e.selectText('Este');
      await e.press('Backspace');
      await expectPoll(() => e.ancestorsOfText(' novo'), contains('u'));
      await expectPoll(() => e.ancestorsOfText('Este'), contains('s'));
      expect(await e.documentText(), startsWith('Este documento'));
      final balloon = e.testId('tw-change-balloon');
      await expectLocator(balloon).toHaveCount(1);
      await expectLocator(balloon).toContainText('Excluído: Este');

      // Painel de revisão lists both.
      await e.clickCommand('review-pane', tab: 'review');
      await expectLocator(e.testId('tw-review-pane')).toBeVisible();
      await expectLocator(e.testId('tw-review-item')).toHaveCount(2);

      // Accept the deletion from its balloon, reject the insertion from the
      // ribbon.
      await balloon.getByTestId('tw-change-accept').click();
      await e.expectDocumentText(startsWith(' documento demonstra'));
      await expectLocator(e.testId('tw-review-item')).toHaveCount(1);
      await e.selectText(' novo');
      await e.clickCommand('reject-change');
      await e.expectDocumentText(isNot(contains('novo')));
      await expectLocator(e.testId('tw-review-item')).toHaveCount(0);

      await e.press('Mod+Shift+e');
      await expectLocator(track).toContainText('Desativado');
      await e.focusEnd();
      await e.typeText('!');
      await expectPoll(() => e.ancestorsOfText('!'), isNot(contains('u')));
    });

    editorTest('aceitar tudo e rejeitar tudo', (e) async {
      await e.focusEnd();
      await e.press('Mod+Shift+e');
      await e.typeText(' primeiro');
      await e.clickCommand('reject-all', tab: 'review');
      await e.expectDocumentText(isNot(contains('primeiro')));
      await e.focusEnd();
      await e.typeText(' segundo');
      await e.clickCommand('accept-all');
      await e.expectDocumentText(endsWith('Dart. segundo'));
      await expectPoll(
          () => e.ancestorsOfText('segundo'), isNot(contains('u')));
      await expectLocator(e.testId('tw-change-balloon')).toHaveCount(0);
    });

    editorTest('comentário novo (Ctrl+Alt+M), resposta e resolver', (e) async {
      await e.selectText('Taleweaver');
      await e.press('Mod+Alt+KeyM');
      final draft = e.testId('tw-comment-draft-input');
      await expectLocator(draft).toBeFocused();
      await draft.fill('Conferir o nome do produto');
      await e.testId('tw-comment-draft-post').click();
      await expectLocator(e.testId('tw-comment-draft')).toHaveCount(0);

      final balloon = e.testId('tw-comment-balloon');
      await expectLocator(balloon).toHaveCount(1);
      await expectLocator(balloon.getByTestId('tw-comment-body'))
          .toHaveText('Conferir o nome do produto');
      // The commented range is highlighted in the text.
      await expectLocator(e.surface.locator('.tw-comment').last)
          .toHaveText('Taleweaver');

      await balloon.getByTestId('tw-comment-reply').click();
      await e.testId('tw-comment-reply-input').fill('Nome conferido');
      await e.testId('tw-comment-reply-submit').click();
      await expectLocator(balloon.getByTestId('tw-comment-reply-item'))
          .toContainText('Nome conferido');

      await balloon.getByTestId('tw-comment-resolve').click();
      await expectLocator(balloon)
          .toHaveClass(RegExp(r'tw-editor__balloon--resolved'));

      // The ribbon "Novo comentário" works too.
      await e.selectText('Dart');
      await e.clickCommand('comment-new', tab: 'review');
      await e.testId('tw-comment-draft-input').fill('Segundo');
      await e.testId('tw-comment-draft-post').click();
      await expectLocator(balloon).toHaveCount(2);
      await e.clickCommand('comment-delete-all');
      await expectLocator(balloon).toHaveCount(0);
    });
  });
}
