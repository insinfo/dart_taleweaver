@TestOn('browser')
library;

// Word-style character formatting in the browser: the digital DOM of the
// new effects, the Fonte group (x₂ / x² / Aa / Fonte…), the Fonte dialog and
// the Word keyboard shortcuts.
//
// Run with:
//   dart test -p chrome test/word_editor_character_format_browser_test.dart

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/taleweaver.dart';

web.HTMLElement _appendContainer() {
  final container = web.document.createElement('div') as web.HTMLElement;
  container.setAttribute('data-test-container', '');
  web.document.body!.appendChild(container);
  return container;
}

TaleweaverEditor _mount(String text) {
  final container = _appendContainer();
  final editor = TaleweaverEditor.mount(
    container,
    // Ctrl-based shortcut events: pin the Ctrl convention on a Mac host too.
    options:
        TaleweaverEditorOptions(initialText: text, height: '640px', mac: false),
  );
  addTearDown(() {
    editor.destroy();
    container.remove();
  });
  return editor;
}

List<TextItem> _items(TaleweaverEditor editor) => [
      for (final block
          in iterateLeafBlocksInDocumentOrder(editor.editorState.state))
        ...?block.inlineContent?.items.whereType<TextItem>(),
    ];

String _text(TaleweaverEditor editor) =>
    _items(editor).map((i) => i.text).join();

/// Selects `[from, to)` of the first paragraph.
void _select(TaleweaverEditor editor, int from, int to) {
  final id = iterateLeafBlocksInDocumentOrder(editor.editorState.state)
      .firstWhere((b) => b.inlineContent != null)
      .id;
  editor.dispatch(SetSelectionAction(Selection(
    anchor: Position(blockId: id, offset: from),
    focus: Position(blockId: id, offset: to),
  )));
}

web.HTMLElement _byTestId(web.HTMLElement root, String testId) {
  final element = root.querySelector('[data-testid="$testId"]');
  expect(element, isNotNull, reason: testId);
  return element! as web.HTMLElement;
}

/// Dispatches a keydown on the document surface (bubbling through the
/// editor root, whose capture listener claims Word's shortcuts).
web.KeyboardEvent _key(TaleweaverEditor editor, String key,
    {String code = '', bool ctrl = false, bool shift = false}) {
  final surface =
      editor.root.querySelector('[data-testid="tw-editor-surface"]')!;
  final event = web.KeyboardEvent(
    'keydown',
    web.KeyboardEventInit(
      key: key,
      code: code,
      ctrlKey: ctrl,
      shiftKey: shift,
      bubbles: true,
      cancelable: true,
    ),
  );
  surface.dispatchEvent(event);
  return event;
}

void main() {
  group('digital DOM', () {
    test('superscript, small caps and hidden runs render as CSS', () {
      final editor = _mount('E=mc2 versalete oculto');
      _select(editor, 4, 5);
      editor.dispatch(const ToggleVerticalAlignAction('super'));
      _select(editor, 6, 15);
      editor.dispatch(const ToggleStyleAction('smallCaps'));
      _select(editor, 16, 22);
      editor.dispatch(const ToggleStyleAction('hidden'));
      final spans = [
        for (final span
            in _all(editor.root, '[data-testid="tw-editor-surface"] span'))
          (span.textContent ?? '', span.getAttribute('style') ?? ''),
      ];
      String styleOf(String text) =>
          spans.firstWhere((s) => s.$1 == text, orElse: () => ('', '')).$2;
      expect(styleOf('2'), contains('vertical-align: super'));
      expect(styleOf('versalete'), contains('font-variant-caps: small-caps'));
      expect(styleOf('oculto'), contains('display: none'));
    });
  });

  group('Fonte group', () {
    test('x² and x₂ toggle exclusively and reflect the selection', () {
      final editor = _mount('H2O');
      _select(editor, 1, 2);
      final sup = _byTestId(editor.root, 'tw-command-superscript')
          as web.HTMLButtonElement;
      final sub = _byTestId(editor.root, 'tw-command-subscript')
          as web.HTMLButtonElement;
      sub.click();
      expect(_items(editor)[1].attrs, {'verticalAlign': 'sub'});
      expect(sub.getAttribute('aria-pressed'), 'true');
      expect(sup.getAttribute('aria-pressed'), 'false');
      sup.click();
      expect(_items(editor)[1].attrs, {'verticalAlign': 'super'});
      expect(sup.getAttribute('aria-pressed'), 'true');
      sup.click();
      expect(_items(editor).every((i) => i.attrs.isEmpty), isTrue);
    });

    test('Aa changes the case as a document edit', () {
      final editor = _mount('olá mundo');
      _select(editor, 0, 9);
      final select = _byTestId(editor.root, 'tw-command-change-case')
          as web.HTMLSelectElement;
      select.value = 'title';
      select.dispatchEvent(web.Event('change'));
      expect(_text(editor), 'Olá Mundo');
      expect(select.value, '');
      select.value = 'upper';
      select.dispatchEvent(web.Event('change'));
      expect(_text(editor), 'OLÁ MUNDO');
      expect(editor.editorState.history.canUndo, isTrue);
    });
  });

  group('Fonte dialog', () {
    test('opens from the launcher and applies only the changed fields', () {
      final editor = _mount('texto de exemplo');
      _select(editor, 0, 5);
      editor.dispatch(const ToggleStyleAction('italic'));
      _select(editor, 0, 16);
      (_byTestId(editor.root, 'tw-command-font-dialog')
              as web.HTMLButtonElement)
          .click();
      final dialog = _byTestId(editor.root, 'tw-font-dialog');
      expect(dialog.getAttribute('role'), 'dialog');
      // The first character's formatting seeds the controls.
      expect(
          (_byTestId(dialog, 'tw-font-style') as web.HTMLSelectElement).value,
          'italic');
      (_byTestId(dialog, 'tw-font-effect-small-caps') as web.HTMLInputElement)
          .click();
      (_byTestId(dialog, 'tw-font-effect-superscript') as web.HTMLInputElement)
          .click();
      final subscript =
          _byTestId(dialog, 'tw-font-effect-subscript') as web.HTMLInputElement;
      subscript.click();
      // Superscript and subscript are exclusive.
      expect(
          (_byTestId(dialog, 'tw-font-effect-superscript')
                  as web.HTMLInputElement)
              .checked,
          isFalse);
      (_byTestId(dialog, 'tw-font-tab-advanced') as web.HTMLButtonElement)
          .click();
      (_byTestId(dialog, 'tw-font-spacing') as web.HTMLSelectElement).value =
          'expanded';
      (_byTestId(dialog, 'tw-font-spacing-by') as web.HTMLInputElement).value =
          '1.5';
      (_byTestId(dialog, 'tw-font-apply') as web.HTMLButtonElement).click();

      expect(
          editor.root.querySelector('[data-testid="tw-font-dialog"]'), isNull);
      final items = _items(editor);
      expect(items.map((i) => i.text).join(), 'texto de exemplo');
      // Italic stays only on "texto": the untouched style field applied
      // nothing.
      expect(items.first.attrs, {
        'italic': true,
        'smallCaps': true,
        'verticalAlign': 'sub',
        'letterSpacing': 1.5,
      });
      expect(items.last.attrs, {
        'smallCaps': true,
        'verticalAlign': 'sub',
        'letterSpacing': 1.5,
      });
      // One undo step.
      editor.dispatch(const UndoAction());
      expect(_items(editor).last.attrs, isEmpty);
    });

    test('Ctrl+D opens it; Escape closes without changes', () {
      final editor = _mount('abc');
      _select(editor, 0, 3);
      final event = _key(editor, 'd', ctrl: true);
      expect(event.defaultPrevented, isTrue);
      final dialog = _byTestId(editor.root, 'tw-font-dialog');
      dialog.dispatchEvent(web.KeyboardEvent(
          'keydown',
          web.KeyboardEventInit(
              key: 'Escape', bubbles: true, cancelable: true)));
      expect(
          editor.root.querySelector('[data-testid="tw-font-dialog"]'), isNull);
      expect(_items(editor).single.attrs, isEmpty);
    });
  });

  group('keyboard shortcuts', () {
    test('Ctrl+= / Ctrl+Shift+= / Ctrl+Shift+K / Ctrl+Shift+A / Ctrl+Space',
        () {
      final editor = _mount('abc');
      _select(editor, 0, 3);
      expect(_key(editor, '=', code: 'Equal', ctrl: true).defaultPrevented,
          isTrue);
      expect(_items(editor).single.attrs, {'verticalAlign': 'sub'});
      _key(editor, '+', code: 'Equal', ctrl: true, shift: true);
      expect(_items(editor).single.attrs, {'verticalAlign': 'super'});
      _key(editor, 'K', code: 'KeyK', ctrl: true, shift: true);
      expect(_items(editor).single.attrs['smallCaps'], isTrue);
      _key(editor, 'A', code: 'KeyA', ctrl: true, shift: true);
      expect(_items(editor).single.attrs['textTransform'], 'uppercase');
      // Ctrl+Shift+A did not select all (the selection is unchanged).
      expect(editor.editorState.selection.focus.offset, 3);
      _key(editor, ' ', code: 'Space', ctrl: true);
      expect(_items(editor).single.attrs, isEmpty);
    });

    test('Shift+F3 cycles the case; Ctrl+] / Ctrl+Shift+> grow the size', () {
      final editor = _mount('caixa');
      _select(editor, 0, 5);
      _key(editor, 'F3', code: 'F3', shift: true);
      expect(_text(editor), 'Caixa');
      _key(editor, 'F3', code: 'F3', shift: true);
      expect(_text(editor), 'CAIXA');
      _key(editor, 'F3', code: 'F3', shift: true);
      expect(_text(editor), 'caixa');
      // Word steps in points (12pt default → 13pt → 14pt → 12pt); the
      // model stores px (pt × 4/3).
      double? pt() => fontSizeAttrToPt(_items(editor).single.attrs['fontSize']);
      _key(editor, ']', code: 'BracketRight', ctrl: true);
      expect(pt(), 13);
      _key(editor, '>', code: 'Period', ctrl: true, shift: true);
      expect(pt(), 14);
      expect(_items(editor).single.attrs['fontSize'], fontSizePtToPx(14));
      _key(editor, '<', code: 'Comma', ctrl: true, shift: true);
      expect(pt(), 12);
      expect(_items(editor).single.attrs['fontSize'], 16);
    });

    test('Ctrl+Shift+C / Ctrl+Shift+V copy and paste character formatting', () {
      final editor = _mount('origem destino');
      _select(editor, 0, 6);
      editor.dispatch(const ToggleStyleAction('bold'));
      editor.dispatch(const ToggleVerticalAlignAction('super'));
      _key(editor, 'C', code: 'KeyC', ctrl: true, shift: true);
      _select(editor, 7, 14);
      final paste = _key(editor, 'V', code: 'KeyV', ctrl: true, shift: true);
      expect(paste.defaultPrevented, isTrue);
      expect(_items(editor).last.text, 'destino');
      expect(
          _items(editor).last.attrs, {'bold': true, 'verticalAlign': 'super'});
    });

    test('a caret format in an empty paragraph shows on the ribbon', () {
      final editor = _mount('');
      _key(editor, '+', code: 'Equal', ctrl: true, shift: true);
      expect(
          _byTestId(editor.root, 'tw-command-superscript')
              .getAttribute('aria-pressed'),
          'true');
      editor.dispatch(const InsertTextAction('n'));
      expect(_items(editor).single.attrs, {'verticalAlign': 'super'});
    });
  });

  group('shortcut mapping', () {
    test('characterShortcutCommand maps Word keys', () {
      String? map(String key,
              {String code = '', bool ctrl = true, bool shift = false}) =>
          characterShortcutCommand(
              key: key, code: code, ctrl: ctrl, shift: shift);
      expect(map('=', code: 'Equal'), 'subscript');
      expect(map('+', code: 'Equal', shift: true), 'superscript');
      expect(map('+', code: 'NumpadAdd'), isNull);
      expect(map('K', shift: true), 'small-caps');
      expect(map('A', shift: true), 'all-caps');
      expect(map('H', shift: true), 'hidden');
      expect(map('C', shift: true), 'copy-format');
      expect(map('V', shift: true), 'paste-format');
      expect(map('<', shift: true), 'shrink-font');
      expect(map('>', shift: true), 'grow-font');
      expect(map('['), 'shrink-font-1');
      expect(map(']'), 'grow-font-1');
      expect(map(' ', code: 'Space'), 'clear-character');
      expect(map(' ', code: 'Space', shift: true), isNull);
      expect(map('d'), 'font-dialog');
      expect(map('F3', ctrl: false, shift: true), 'change-case');
      expect(map('b'), isNull);
      expect(map('a'), isNull);
    });

    test('nextLadderFontSize follows Word sizes', () {
      expect(nextLadderFontSize(11, grow: true), 12);
      expect(nextLadderFontSize(12, grow: true), 14);
      expect(nextLadderFontSize(13, grow: false), 12);
      expect(nextLadderFontSize(72, grow: true), 80);
      expect(nextLadderFontSize(8, grow: false), 7);
      expect(nextLadderFontSize(1, grow: false), 1);
    });
  });
}

List<web.Element> _all(web.Element root, String selector) {
  final list = root.querySelectorAll(selector);
  return [
    for (var i = 0; i < list.length; i++) list.item(i)! as web.Element,
  ];
}
