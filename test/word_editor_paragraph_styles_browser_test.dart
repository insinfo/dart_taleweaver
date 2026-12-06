@TestOn('browser')
library;

// Word-style paragraph formatting and styles in the browser: the Parágrafo
// dialog, the line spacing / borders / multilevel list menus, the styles
// gallery (live preview, create, apply), the format painter, ¶ and the
// paragraph keyboard shortcuts.
//
// Run with:
//   dart test -p chrome test/word_editor_paragraph_styles_browser_test.dart

import 'dart:async';
import 'dart:js_interop';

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

List<Block> _paragraphs(TaleweaverEditor editor) => [
      for (final block
          in iterateLeafBlocksInDocumentOrder(editor.editorState.state))
        if (block.inlineContent != null) block,
    ];

Block _block(TaleweaverEditor editor, [int index = 0]) =>
    _paragraphs(editor)[index];

/// Selects `[from, to)` of paragraph [index].
void _select(TaleweaverEditor editor, int from, int to, [int index = 0]) {
  final id = _block(editor, index).id;
  editor.dispatch(SetSelectionAction(Selection(
    anchor: Position(blockId: id, offset: from),
    focus: Position(blockId: id, offset: to),
  )));
}

/// Two paragraphs: "primeiro" / "segundo".
TaleweaverEditor _two() {
  final editor = _mount('primeiro');
  final id = _block(editor).id;
  editor.dispatch(SetSelectionAction(Selection(
      anchor: Position(blockId: id, offset: 8),
      focus: Position(blockId: id, offset: 8))));
  editor.dispatch(const SplitNodeAction());
  editor.dispatch(const InsertTextAction('segundo'));
  return editor;
}

web.HTMLElement _byTestId(web.HTMLElement root, String testId) {
  final element = root.querySelector('[data-testid="$testId"]');
  expect(element, isNotNull, reason: testId);
  return element! as web.HTMLElement;
}

web.HTMLButtonElement _command(web.HTMLElement root, String command) {
  final element = root.querySelector('[data-command="$command"]');
  expect(element, isA<web.HTMLButtonElement>(), reason: command);
  return element! as web.HTMLButtonElement;
}

web.HTMLElement _surface(TaleweaverEditor editor) =>
    _byTestId(editor.root, 'tw-editor-surface');

web.KeyboardEvent _key(TaleweaverEditor editor, String key,
    {String code = '',
    bool ctrl = false,
    bool shift = false,
    bool alt = false}) {
  final event = web.KeyboardEvent(
    'keydown',
    web.KeyboardEventInit(
      key: key,
      code: code,
      ctrlKey: ctrl,
      shiftKey: shift,
      altKey: alt,
      bubbles: true,
      cancelable: true,
    ),
  );
  _surface(editor).dispatchEvent(event);
  return event;
}

void _input(web.HTMLElement root, String testId, String value) {
  final element = _byTestId(root, testId);
  if (element.isA<web.HTMLSelectElement>()) {
    (element as web.HTMLSelectElement).value = value;
  } else {
    (element as web.HTMLInputElement).value = value;
  }
  element.dispatchEvent(web.Event('change'));
}

void _check(web.HTMLElement root, String testId, bool value) {
  (_byTestId(root, testId) as web.HTMLInputElement).checked = value;
}

web.CSSStyleDeclaration _blockStyle(TaleweaverEditor editor, [int index = 0]) {
  final id = _block(editor, index).id.value;
  final element =
      editor.root.querySelector('[data-block-id="$id"]')! as web.HTMLElement;
  return web.window.getComputedStyle(element);
}

void main() {
  group('keyboard shortcuts', () {
    test('alignment, spacing, indents, styles and clear formatting', () {
      final editor = _mount('Atalhos de parágrafo');
      _select(editor, 0, 0);
      expect(
          _key(editor, 'e', code: 'KeyE', ctrl: true).defaultPrevented, isTrue);
      expect(_block(editor).attrs['textAlign'], 'center');
      _key(editor, 'e', code: 'KeyE', ctrl: true);
      expect(_block(editor).attrs['textAlign'], 'left');
      _key(editor, 'j', code: 'KeyJ', ctrl: true);
      expect(_block(editor).attrs['textAlign'], 'justify');
      _key(editor, '2', code: 'Digit2', ctrl: true);
      expect(_block(editor).attrs['lineHeight'], 2);
      _key(editor, '5', code: 'Digit5', ctrl: true);
      expect(_block(editor).attrs['lineHeight'], 1.5);
      _key(editor, '0', code: 'Digit0', ctrl: true);
      expect(_block(editor).attrs['marginBlockStart'], 12);
      _key(editor, 'm', code: 'KeyM', ctrl: true);
      expect(_block(editor).attrs['marginInlineStart'], 48);
      _key(editor, 't', code: 'KeyT', ctrl: true);
      expect(_block(editor).attrs['textIndent'], isNegative);
      _key(editor, 'q', code: 'KeyQ', ctrl: true);
      for (final key in paragraphFormatKeys) {
        expect(_block(editor).attrs.containsKey(key), isFalse, reason: key);
      }
      _key(editor, '1', code: 'Digit1', ctrl: true, alt: true);
      expect(_block(editor).type, 'heading');
      expect(_block(editor).attrs['level'], 1);
      _key(editor, 'N', code: 'KeyN', ctrl: true, shift: true);
      expect(_block(editor).type, 'paragraph');
    });

    test('Ctrl+Shift+8 toggles the formatting marks', () {
      final editor = _mount('Marcas');
      final surface = _surface(editor);
      expect(surface.classList.contains('tw-show-formatting-marks'), isFalse);
      _key(editor, '*', code: 'Digit8', ctrl: true, shift: true);
      expect(editor.showFormattingMarks, isTrue);
      expect(surface.classList.contains('tw-show-formatting-marks'), isTrue);
      expect(
          _command(editor.root, 'formatting-marks')
              .getAttribute('aria-pressed'),
          'true');
      final id = _block(editor).id.value;
      final element = editor.root.querySelector('[data-block-id="$id"]')!;
      final mark = web.window.getComputedStyle(element, '::after').content;
      expect(mark, contains('¶'));
      _command(editor.root, 'formatting-marks').click();
      expect(editor.showFormattingMarks, isFalse);
      // The model never sees the marks.
      expect(editor.editorState.state, isNotNull);
      expect((_block(editor).inlineContent!.items.single as TextItem).text,
          'Marcas');
    });
  });

  group('Parágrafo dialog', () {
    test('exact spacing, indents and the line / page break options', () {
      final editor = _mount('Parágrafo com espaçamento exato');
      _select(editor, 0, 0);
      _command(editor.root, 'paragraph-dialog').click();
      final root = editor.root;
      _byTestId(root, 'tw-paragraph-dialog');
      _input(root, 'tw-para-align', 'center');
      _input(root, 'tw-para-indent-left', '18');
      _input(root, 'tw-para-special', 'hanging');
      _input(root, 'tw-para-special-by', '9');
      _input(root, 'tw-para-space-after', '6');
      _input(root, 'tw-para-line-rule', 'exact');
      _input(root, 'tw-para-line-value', '18');
      _byTestId(root, 'tw-para-tab-breaks').click();
      expect(_byTestId(root, 'tw-para-panel-breaks').hasAttribute('hidden'),
          isFalse);
      _check(root, 'tw-para-keep-next', true);
      _check(root, 'tw-para-keep-lines', true);
      _check(root, 'tw-para-widow', false);
      _byTestId(root, 'tw-para-apply').click();
      expect(root.querySelector('[data-testid="tw-paragraph-dialog"]'), isNull);
      final attrs = _block(editor).attrs;
      expect(attrs['textAlign'], 'center');
      expect(attrs['marginInlineStart'], 18);
      expect(attrs['textIndent'], -9);
      expect(attrs['marginBlockEnd'], 6);
      expect(attrs['lineHeight'], {'unit': 'px', 'value': 18});
      expect(attrs['keepWithNext'], isTrue);
      expect(attrs['keepLinesTogether'], isTrue);
      expect(attrs['widowControl'], isFalse);
      expect(_blockStyle(editor).lineHeight, '18px');
      // One undo step.
      editor.dispatch(const UndoAction());
      expect(_block(editor).attrs, isEmpty);
    });

    test('at-least spacing renders as a CSS max()', () {
      final editor = _mount('Pelo menos');
      _select(editor, 0, 0);
      _command(editor.root, 'paragraph-dialog').click();
      _input(editor.root, 'tw-para-line-rule', 'atLeast');
      _input(editor.root, 'tw-para-line-value', '40');
      _byTestId(editor.root, 'tw-para-apply').click();
      expect(_block(editor).attrs['lineHeight'],
          {'unit': 'px', 'value': 40, 'rule': 'atLeast'});
      expect(_blockStyle(editor).lineHeight, '40px');
    });
  });

  group('ribbon menus', () {
    test('line spacing menu and space before / after', () {
      final editor = _mount('Menu de espaçamento');
      _select(editor, 0, 0);
      _command(editor.root, 'line-spacing-menu').click();
      _byTestId(editor.root, 'tw-menu-line-spacing-menu');
      _byTestId(editor.root, 'tw-line-spacing-1.15').click();
      expect(
          editor.root
              .querySelector('[data-testid="tw-menu-line-spacing-menu"]'),
          isNull);
      expect(_block(editor).attrs['lineHeight'], 1.15);
      _command(editor.root, 'line-spacing-menu').click();
      expect(
          _byTestId(editor.root, 'tw-line-spacing-1.15')
              .getAttribute('aria-checked'),
          'true');
      _byTestId(editor.root, 'tw-space-before').click();
      expect(_block(editor).attrs['marginBlockStart'], 12);
      _command(editor.root, 'line-spacing-menu').click();
      expect(_byTestId(editor.root, 'tw-space-before').textContent,
          contains('Remover'));
      _byTestId(editor.root, 'tw-space-before').click();
      expect(_block(editor).attrs['marginBlockStart'], 0);
    });

    test('borders and shading render on the paragraph', () {
      final editor = _mount('Bordas');
      _select(editor, 0, 0);
      _command(editor.root, 'paragraph-borders').click();
      _byTestId(editor.root, 'tw-border-bottom').click();
      expect(_block(editor).attrs['paragraphBorders'], {
        'bottom': {
          'style': 'solid',
          'width': 0.75,
          'color': '#000000',
          'space': 1
        },
      });
      expect(_blockStyle(editor).borderBottomStyle, 'solid');
      _command(editor.root, 'paragraph-borders').click();
      _byTestId(editor.root, 'tw-shading-yellow').click();
      expect(_block(editor).attrs['paragraphShading'], '#fff2cc');
      expect(_blockStyle(editor).backgroundColor, 'rgb(255, 242, 204)');
      _command(editor.root, 'paragraph-borders').click();
      _byTestId(editor.root, 'tw-border-none').click();
      expect(_block(editor).attrs.containsKey('paragraphBorders'), isFalse);
    });

    test('multilevel list gallery, number format and restart', () {
      final editor = _two();
      final first = _block(editor, 0).id;
      final second = _block(editor, 1).id;
      editor.dispatch(SetSelectionAction(Selection(
          anchor: Position(blockId: first, offset: 0),
          focus: Position(blockId: second, offset: 7))));
      _command(editor.root, 'multilevel-list').click();
      _byTestId(editor.root, 'tw-multilevel-legal').click();
      expect(_block(editor, 0).type, 'list-item');
      expect(_block(editor, 1).type, 'list-item');
      editor.dispatch(SetSelectionAction(Selection(
          anchor: Position(blockId: second, offset: 0),
          focus: Position(blockId: second, offset: 0))));
      editor.dispatch(const ListIndentAction());
      final markers = editor.root.querySelectorAll('[data-tw-marker]');
      final texts = [
        for (var i = 0; i < markers.length; i++) markers.item(i)!.textContent,
      ];
      expect(texts, ['1.', '1.1.']);
      // Definir novo formato de número (level 2 → "(a)").
      _command(editor.root, 'multilevel-list').click();
      _byTestId(editor.root, 'tw-define-number-format').click();
      expect(
          (_byTestId(editor.root, 'tw-number-format-level')
                  as web.HTMLSelectElement)
              .value,
          '1');
      _input(editor.root, 'tw-number-format-style', 'lower-alpha');
      _input(editor.root, 'tw-number-format-text', '(%2)');
      _byTestId(editor.root, 'tw-number-format-apply').click();
      final after = editor.root.querySelectorAll('[data-tw-marker]');
      expect(after.item(1)!.textContent, '(a)');
    });
  });

  group('styles', () {
    test('gallery applies paragraph and character styles; hover previews', () {
      final editor = _mount('Estilos rápidos');
      _select(editor, 0, 0);
      final quote = _byTestId(editor.root, 'tw-named-style-Quote');
      // Live preview: display-only, removed on leave.
      quote.dispatchEvent(web.PointerEvent('pointerenter'));
      final id = _block(editor).id.value;
      final element = editor.root.querySelector('[data-block-id="$id"]')!
          as web.HTMLElement;
      expect(element.getAttribute('data-tw-style-preview'), 'Quote');
      expect(element.style.fontStyle, 'italic');
      expect(_block(editor).attrs.containsKey('styleId'), isFalse);
      quote.dispatchEvent(web.PointerEvent('pointerleave'));
      expect(element.hasAttribute('data-tw-style-preview'), isFalse);

      quote.click();
      expect(_block(editor).attrs['styleId'], 'Quote');
      expect(quote.getAttribute('aria-pressed'), 'true');
      expect(_blockStyle(editor).fontStyle, 'italic');
      expect(
          _byTestId(editor.root, 'tw-style-paragraph')
              .getAttribute('aria-pressed'),
          'false');

      // Character style on a range.
      _select(editor, 0, 7);
      _byTestId(editor.root, 'tw-named-style-Strong').click();
      final run = _block(editor).inlineContent!.items.first as TextItem;
      expect(run.attrs['charStyle'], 'Strong');

      // Normal (the semantic gallery) clears the paragraph style.
      _select(editor, 0, 0);
      _byTestId(editor.root, 'tw-style-paragraph').click();
      expect(_block(editor).attrs.containsKey('styleId'), isFalse);
    });

    test('create a style from the selection, then modify it', () {
      final editor = _mount('Estilo personalizado');
      _select(editor, 0, 0);
      _command(editor.root, 'styles-menu').click();
      _byTestId(editor.root, 'tw-style-create').click();
      _input(editor.root, 'tw-style-name', 'Meu Destaque');
      _input(editor.root, 'tw-style-size', '20');
      _check(editor.root, 'tw-style-bold', true);
      _input(editor.root, 'tw-style-align', 'center');
      _byTestId(editor.root, 'tw-style-apply').click();
      expect(_block(editor).attrs['styleId'], 'MeuDestaque');
      final button = _byTestId(editor.root, 'tw-named-style-MeuDestaque');
      expect(button.getAttribute('aria-pressed'), 'true');
      expect(_blockStyle(editor).textAlign, 'center');
      expect(_blockStyle(editor).fontWeight, '700');

      // Modify: every paragraph using the style follows.
      _command(editor.root, 'styles-menu').click();
      _byTestId(editor.root, 'tw-style-modify').click();
      expect(
          (_byTestId(editor.root, 'tw-style-name') as web.HTMLInputElement)
              .value,
          'Meu Destaque');
      _input(editor.root, 'tw-style-align', 'right');
      _byTestId(editor.root, 'tw-style-apply').click();
      expect(_blockStyle(editor).textAlign, anyOf('right', 'end'));
      expect(
          getNamedStyle(editor.editorState.state, 'MeuDestaque')!
              .paragraphAttrs['textAlign'],
          'right');
    });

    test('update a style to match the selection', () {
      final editor = _mount('Atualizar estilo');
      _select(editor, 0, 0);
      editor.dispatch(const ApplyNamedStyleAction('Quote'));
      editor.dispatch(const SetParagraphAttrsAction({'textAlign': 'right'}));
      _command(editor.root, 'styles-menu').click();
      _byTestId(editor.root, 'tw-style-update').click();
      expect(
          getNamedStyle(editor.editorState.state, 'Quote')!
              .paragraphAttrs['textAlign'],
          'right');
      expect(_block(editor).attrs.containsKey('textAlign'), isFalse);
    });

    test('Ctrl+Shift+S applies a style by name, or defines a new one', () {
      final editor = _mount('Aplicar estilos');
      _select(editor, 0, 0);
      expect(
          _key(editor, 'S', code: 'KeyS', ctrl: true, shift: true)
              .defaultPrevented,
          isTrue);
      _input(editor.root, 'tw-apply-style-name', 'Título');
      _byTestId(editor.root, 'tw-apply-style-apply').click();
      expect(_block(editor).attrs['styleId'], 'Title');

      _key(editor, 'S', code: 'KeyS', ctrl: true, shift: true);
      _input(editor.root, 'tw-apply-style-name', 'Cláusula');
      _byTestId(editor.root, 'tw-apply-style-apply').click();
      final id = _block(editor).attrs['styleId'] as String;
      final style = getNamedStyle(editor.editorState.state, id)!;
      expect(style.name, 'Cláusula');
      expect(style.basedOn, 'Title');
    });
  });

  group('format painter', () {
    test('one click paints once; double click locks until Esc', () async {
      final editor = _two();
      // Source: a centred, bold first paragraph.
      _select(editor, 0, 8);
      editor.dispatch(const ToggleStyleAction('bold'));
      editor.dispatch(const SetTextAlignAction('center'));
      _select(editor, 2, 2);
      final painter = _command(editor.root, 'format-painter');
      painter.click();
      expect(editor.formatPainterActive, isTrue);
      expect(painter.getAttribute('aria-pressed'), 'true');
      expect(
          editor.root.classList.contains('tw-editor--format-painter'), isTrue);

      // Target: the whole second paragraph.
      _select(editor, 0, 7, 1);
      _surface(editor).dispatchEvent(web.MouseEvent('mouseup'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(_block(editor, 1).attrs['textAlign'], 'center');
      expect(
          (_block(editor, 1).inlineContent!.items.single as TextItem)
              .attrs['bold'],
          isTrue);
      expect(editor.formatPainterActive, isFalse);

      // Double click: stays armed until Esc.
      _select(editor, 2, 2);
      painter.click();
      painter.click();
      expect(editor.formatPainterActive, isTrue);
      _select(editor, 0, 3, 1);
      _surface(editor).dispatchEvent(web.MouseEvent('mouseup'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(editor.formatPainterActive, isTrue);
      _key(editor, 'Escape');
      expect(editor.formatPainterActive, isFalse);
      expect(painter.getAttribute('aria-pressed'), 'false');
    });
  });
}
