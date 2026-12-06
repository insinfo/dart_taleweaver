@Tags(['e2e'])
library;

import 'support/editor_harness.dart';

/// Smoke test: the compiled demo page mounts the whole Word shell and the
/// basic editing loop (type, format, undo/redo) works in Chromium.
void main() {
  editorGroup('Smoke', () {
    editorTest('editor supports typing, formatting and history in Chromium',
        (e) async {
      expect(await e.page.title(), 'Taleweaver — Editor Word');
      await expectLocator(e.surface).toContainText('Este documento demonstra');

      await e.focusEnd();
      await e.typeText(' typed');
      await e.expectDocumentText(contains('typed'));

      await e.selectText('typed');
      await e.clickCommand('bold');
      await expectPoll(() => e.styleOfText('typed', 'font-weight'), '700');
      await e.clickCommand('undo');
      await expectPoll(() => e.styleOfText('typed', 'font-weight'), '400');
      await e.clickCommand('redo');
      await expectPoll(() => e.styleOfText('typed', 'font-weight'), '700');
      await e.clickCommand('line-spacing');

      expect(await e.documentText(), contains('typed'));
      expect(await e.page.getByTestId(RegExp('^tw-command-')).count(),
          greaterThanOrEqualTo(20));
    });
  });
}
