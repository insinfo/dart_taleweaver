@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/taleweaver.dart';

/// Word shell: Design de Cabeçalho e Rodapé (aba contextual), número de
/// página, quebras, colunas, numeração de linha, marca d'água, cor da página,
/// notas de fim e seus atalhos.
void main() {
  var containers = 0;

  TaleweaverEditor mountEditor({String initialText = 'Texto'}) {
    final container = web.document.createElement('div') as web.HTMLElement
      ..id = 'tw-page-layout-${containers++}'
      ..setAttribute('data-test-container', '');
    web.document.body!.appendChild(container);
    final editor = TaleweaverEditor.mount(
      container,
      // Ctrl-based shortcut events: pin the Ctrl convention on a Mac host.
      options: TaleweaverEditorOptions(initialText: initialText, mac: false),
    );
    addTearDown(() {
      if (!editor.isDestroyed) {
        editor.clearAutosave();
        editor.destroy();
      }
      container.remove();
    });
    return editor;
  }

  web.HTMLElement byTestId(TaleweaverEditor editor, String testId) {
    final element = editor.root.querySelector('[data-testid="$testId"]');
    expect(element, isNotNull, reason: 'Elemento $testId ausente');
    return element! as web.HTMLElement;
  }

  web.HTMLButtonElement command(TaleweaverEditor editor, String id) {
    final element = editor.root.querySelector('[data-command="$id"]');
    expect(element, isNotNull, reason: 'Comando $id ausente');
    return element! as web.HTMLButtonElement;
  }

  web.HTMLElement surface(TaleweaverEditor editor) =>
      editor.root.querySelector('[data-tw-digital-surface]') as web.HTMLElement;

  void press(TaleweaverEditor editor, String key,
      {String code = '',
      bool ctrl = false,
      bool shift = false,
      bool alt = false}) {
    surface(editor).dispatchEvent(web.KeyboardEvent(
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
    ));
  }

  void caretAtEnd(TaleweaverEditor editor) {
    final leaves =
        iterateLeafBlocksInDocumentOrder(editor.editorState.state).toList();
    final last = leaves.last;
    final content = last.inlineContent;
    final p = Position(
        blockId: last.id,
        offset: content == null ? 0 : inlineContentLength(content));
    editor.dispatch(SetSelectionAction(Selection(anchor: p, focus: p)));
  }

  Map<String, dynamic> rootAttrs(TaleweaverEditor editor) {
    final state = editor.editorState.state;
    return Map<String, dynamic>.of(getBlock(state, state.rootId)!.attrs);
  }

  test('ribbon exposes the page and section commands', () {
    final editor = mountEditor();
    for (final id in [
      'page-number-menu',
      'endnote',
      'next-note',
      'convert-notes',
      'breaks-menu',
      'columns-menu',
      'line-numbers-menu',
      'page-number-format',
      'watermark',
      'page-color',
      'hf-close',
      'hf-link-previous',
    ]) {
      command(editor, id);
    }
    final tab =
        editor.root.querySelector('.tw-editor__tab--contextual-header-footer');
    expect(tab, isNotNull);
    expect(tab!.textContent, contains('Design de Cabeçalho e Rodapé'));
    expect(
        editor.root.classList.contains('tw-editor--in-header-footer'), isFalse);
  });

  test('header editing shows the contextual tab and its options work', () {
    final editor = mountEditor();
    editor.dispatch(const EditHeaderFooterAction('header'));
    expect(
        editor.root.classList.contains('tw-editor--in-header-footer'), isTrue);
    expect(
        templateRootOf(editor.editorState.state,
            editor.editorState.selection.focus.blockId),
        isNotNull);
    final titlePage =
        byTestId(editor, 'tw-hf-title-page') as web.HTMLInputElement;
    titlePage
      ..checked = true
      ..dispatchEvent(web.Event('change'));
    expect(rootAttrs(editor)['titlePage'], isTrue);
    final evenOdd = byTestId(editor, 'tw-hf-even-odd') as web.HTMLInputElement;
    evenOdd
      ..checked = true
      ..dispatchEvent(web.Event('change'));
    expect(rootAttrs(editor)['evenAndOddHeaders'], isTrue);
    final distance =
        byTestId(editor, 'tw-hf-header-distance') as web.HTMLInputElement;
    distance
      ..value = '1'
      ..dispatchEvent(web.Event('change'));
    expect(rootAttrs(editor)['headerDistance'], closeTo(28.35, 0.01));
    command(editor, 'hf-close').click();
    expect(
        editor.root.classList.contains('tw-editor--in-header-footer'), isFalse);
    expect(
        templateRootOf(editor.editorState.state,
            editor.editorState.selection.focus.blockId),
        isNull);
  });

  test('first-page header is the editable page-one surface', () {
    final editor = mountEditor();
    editor.dispatch(const EditHeaderFooterAction('header'));
    editor.dispatch(const InsertTextAction('PADRAO'));
    editor.dispatch(const SetSectionLayoutAction({'titlePage': true}));
    editor.dispatch(
        const EditHeaderFooterAction('header', variant: templateVariantFirst));
    editor.dispatch(const InsertTextAction('PRIMEIRA'));
    editor.dispatch(const CloseHeaderFooterAction());
    final header = byTestId(editor, 'tw-header-surface');
    expect(header.textContent, contains('PRIMEIRA'));
    expect(header.textContent, isNot(contains('PADRAO')));
  });

  test('page number menu inserts a centered footer number', () {
    final editor = mountEditor();
    command(editor, 'page-number-menu').click();
    byTestId(editor, 'tw-page-number-bottom-center').click();
    final footer = rootAttrs(editor)['footerBlockId'];
    expect(footer, isA<String>());
    final body =
        getTemplateContent(editor.editorState.state, BlockId(footer as String));
    expect(body, isNotNull);
  });

  test('page number format dialog sets the section format', () {
    final editor = mountEditor();
    command(editor, 'page-number-format').click();
    (byTestId(editor, 'tw-page-number-format-style') as web.HTMLSelectElement)
        .value = 'lower-roman';
    (byTestId(editor, 'tw-page-number-format-mode') as web.HTMLSelectElement)
        .value = 'start';
    (byTestId(editor, 'tw-page-number-format-start') as web.HTMLInputElement)
        .value = '3';
    byTestId(editor, 'tw-page-number-format-apply').click();
    expect(rootAttrs(editor)['pageNumberFormat'], 'lower-roman');
    expect(rootAttrs(editor)['pageNumberStart'], 3);
  });

  test('breaks and columns menus', () {
    final editor = mountEditor(initialText: 'um dois');
    caretAtEnd(editor);
    command(editor, 'breaks-menu').click();
    byTestId(editor, 'tw-break-section-continuous').click();
    final layouts = resolveSectionLayouts(editor.editorState.state);
    expect(layouts.length, 2);
    expect(layouts.last.breakType, sectionBreakContinuous);

    command(editor, 'columns-menu').click();
    byTestId(editor, 'tw-columns-left').click();
    final section = owningSection(
        editor.editorState.state,
        getBlock(editor.editorState.state,
            editor.editorState.selection.focus.blockId)!)!;
    expect(section.attrs['columnCount'], 2);
    final widths = section.attrs['columnWidths'] as List;
    expect(widths.length, 2);
    expect((widths[0] as num) < (widths[1] as num), isTrue);

    command(editor, 'line-numbers-menu').click();
    byTestId(editor, 'tw-line-numbers-section').click();
    final refreshed = getBlock(editor.editorState.state, section.id)!;
    expect((refreshed.attrs['lineNumbering'] as Map)['mode'],
        lineNumberingRestartSection);
  });

  test('more columns dialog writes unequal widths and a separator line', () {
    final editor = mountEditor();
    command(editor, 'columns-menu').click();
    byTestId(editor, 'tw-columns-more').click();
    final count = byTestId(editor, 'tw-columns-count') as web.HTMLInputElement;
    count
      ..value = '2'
      ..dispatchEvent(web.Event('change'));
    final equal = byTestId(editor, 'tw-columns-equal') as web.HTMLInputElement;
    equal
      ..checked = false
      ..dispatchEvent(web.Event('change'));
    (byTestId(editor, 'tw-columns-width-0') as web.HTMLInputElement).value =
        '5';
    (byTestId(editor, 'tw-columns-width-1') as web.HTMLInputElement).value =
        '8';
    (byTestId(editor, 'tw-columns-line') as web.HTMLInputElement).checked =
        true;
    byTestId(editor, 'tw-columns-apply').click();
    final attrs = rootAttrs(editor);
    expect(attrs['columnCount'], 2);
    expect(attrs['columnRule'], isA<Map>());
    final widths = attrs['columnWidths'] as List;
    expect(widths[0], closeTo(5 * 72 / 2.54, 0.02));
    expect(widths[1], closeTo(8 * 72 / 2.54, 0.02));
  });

  test('watermark and page color', () {
    final editor = mountEditor();
    command(editor, 'watermark').click();
    (byTestId(editor, 'tw-watermark-text') as web.HTMLInputElement).value =
        'RASCUNHO';
    byTestId(editor, 'tw-watermark-apply').click();
    expect(rootAttrs(editor)['watermarkText'], 'RASCUNHO');

    command(editor, 'page-color').click();
    byTestId(editor, 'tw-page-color-fff8dc').click();
    expect(rootAttrs(editor)['pageColor'], '#fff8dc');
    expect(editor.root.classList.contains('tw-editor--page-color'), isTrue);
  });

  test('Ctrl+Alt+D / Ctrl+Alt+F insert notes, Ctrl+Shift+Enter breaks column',
      () {
    final editor = mountEditor(initialText: 'abc');
    caretAtEnd(editor);
    press(editor, 'd', code: 'KeyD', ctrl: true, alt: true);
    expect(collectEndnoteAnchors(editor.editorState.state).length, 1);

    caretAtEnd(editor);
    final leaf = iterateLeafBlocksInDocumentOrder(editor.editorState.state)
        .firstWhere((b) => b.inlineContent != null);
    final p = Position(blockId: leaf.id, offset: 1);
    editor.dispatch(SetSelectionAction(Selection(anchor: p, focus: p)));
    press(editor, 'f', code: 'KeyF', ctrl: true, alt: true);
    final notes = collectNoteAnchors(editor.editorState.state);
    expect(notes.where((n) => !n.endnote).length, 1);
    expect(notes.where((n) => n.endnote).length, 1);

    // Back in the body: a column break splits the paragraph.
    final body = iterateLeafBlocksInDocumentOrder(editor.editorState.state)
        .firstWhere((b) => b.inlineContent != null);
    final q = Position(blockId: body.id, offset: 1);
    editor.dispatch(SetSelectionAction(Selection(anchor: q, focus: q)));
    press(editor, 'Enter', code: 'Enter', ctrl: true, shift: true);
    final broken = iterateLeafBlocksInDocumentOrder(editor.editorState.state)
        .where((b) => b.attrs['breakBefore'] == 'column');
    expect(broken.length, 1);
  });

  test('sectioned pages project first-page variants and section numbering',
      () async {
    final container = web.document.createElement('div') as web.HTMLElement
      ..style.setProperty('width', '720px')
      ..style.setProperty('height', '620px');
    web.document.body!.appendChild(container);
    final editor = TaleweaverEditor.mount(
      container,
      options: const TaleweaverEditorOptions(
        initialText: 'Primeira seção.',
        editorConfig: EditorConfig(
          pageConfig: PageConfig(
            width: 320,
            height: 240,
            margins: PageMargins(top: 36, right: 24, bottom: 36, left: 24),
          ),
        ),
      ),
    );
    addTearDown(() {
      editor.destroy();
      container.remove();
    });
    editor.dispatch(const SplitNodeAction());
    editor.dispatch(const SectionBreakAction());
    editor.dispatch(const InsertTextAction('Segunda seção.'));

    // Section 1: default + different first-page header.
    final firstLeaf =
        iterateLeafBlocksInDocumentOrder(editor.editorState.state).first;
    final start = Position(blockId: firstLeaf.id, offset: 0);
    editor.dispatch(SetSelectionAction(Selection(anchor: start, focus: start)));
    editor.dispatch(const EditHeaderFooterAction('header'));
    editor.dispatch(const InsertTextAction('PADRAO'));
    editor.dispatch(const SetSectionLayoutAction({'titlePage': true}));
    editor.dispatch(
        const EditHeaderFooterAction('header', variant: templateVariantFirst));
    editor.dispatch(const InsertTextAction('PRIMEIRA'));
    editor.dispatch(const CloseHeaderFooterAction());

    // Section 2: upper-roman numbers restarting at 4, number in the footer.
    caretAtEnd(editor);
    editor.dispatch(const SetSectionLayoutAction(
        {'pageNumberFormat': 'upper-roman', 'pageNumberStart': 4}));
    editor.dispatch(const InsertPageNumberAtAction('bottom'));
    editor.dispatch(const CloseHeaderFooterAction());
    await Future<void>.delayed(const Duration(milliseconds: 800));

    final surface = editor.root
        .querySelector('[data-testid="tw-editor-surface"]') as web.HTMLElement;
    final sections = surface.querySelectorAll('[data-tw-section]');
    expect(sections.length, 2);
    final first = sections.item(0) as web.HTMLElement;
    final second = sections.item(1) as web.HTMLElement;
    final firstHeader =
        first.querySelector('.tw-editor__page-header') as web.HTMLElement;
    expect(firstHeader.textContent, contains('PRIMEIRA'));
    // Linked to the previous section; no "first page" option there.
    final secondHeader =
        second.querySelector('.tw-editor__page-header') as web.HTMLElement;
    expect(secondHeader.textContent, contains('PADRAO'));
    final footers = second.querySelectorAll('.tw-editor__page-footer');
    final texts = [
      for (var i = 0; i < footers.length; i++) footers.item(i)!.textContent
    ];
    expect(texts.any((t) => t != null && t.contains('IV')), isTrue,
        reason: 'footers: $texts');
  });
}
