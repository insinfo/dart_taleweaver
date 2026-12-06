@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/taleweaver.dart';

/// Word shell: Inserir (símbolo, data e hora, indicador, referência cruzada,
/// hiperlink), Tabela (seletor, design, layout), Arquivo (novo, propriedades,
/// PDF, autosave) and interaction (menu de contexto, atalhos).
void main() {
  var containers = 0;

  ({TaleweaverEditor editor, web.HTMLElement container}) mountEditor({
    String initialText = '',
    String? id,
  }) {
    final container = web.document.createElement('div') as web.HTMLElement
      ..id = id ?? 'tw-insert-tools-${containers++}'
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
    return (editor: editor, container: container);
  }

  web.HTMLElement? q(TaleweaverEditor editor, String testId) =>
      editor.root.querySelector('[data-testid="$testId"]') as web.HTMLElement?;

  web.HTMLElement byTestId(TaleweaverEditor editor, String testId) {
    final element = q(editor, testId);
    expect(element, isNotNull, reason: 'Elemento $testId ausente');
    return element!;
  }

  web.HTMLButtonElement command(TaleweaverEditor editor, String id) {
    final element = editor.root.querySelector('[data-command="$id"]');
    expect(element, isNotNull, reason: 'Comando $id ausente');
    return element! as web.HTMLButtonElement;
  }

  web.HTMLElement surface(TaleweaverEditor editor) =>
      editor.root.querySelector('[data-tw-digital-surface]') as web.HTMLElement;

  web.KeyboardEvent press(
    TaleweaverEditor editor,
    String key, {
    String code = '',
    bool ctrl = false,
    bool shift = false,
    bool alt = false,
    web.EventTarget? target,
  }) {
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
    (target ?? surface(editor)).dispatchEvent(event);
    return event;
  }

  String plainText(TaleweaverEditor editor) => [
        for (final block
            in iterateLeafBlocksInDocumentOrder(editor.editorState.state))
          if (block.inlineContent != null)
            block.inlineContent!.items
                .whereType<TextItem>()
                .map((t) => t.text)
                .join(),
      ].join('\n');

  void select(TaleweaverEditor editor, BlockId block, int from, int to) {
    editor.dispatch(SetSelectionAction(Selection(
      anchor: Position(blockId: block, offset: from),
      focus: Position(blockId: block, offset: to),
    )));
  }

  BlockId focusBlock(TaleweaverEditor editor) =>
      editor.editorState.selection.focus.blockId;

  TableContext? tableContext(TaleweaverEditor editor) =>
      resolveTableContext(editor.editorState.state, focusBlock(editor));

  group('Inserir', () {
    test('ribbon exposes the new insert commands and the table design tab', () {
      final (:editor, container: _) = mountEditor(initialText: 'Olá');
      for (final id in [
        'table',
        'link',
        'bookmark',
        'cross-reference',
        'date-time',
        'symbol',
        'new-document',
        'export-pdf',
        'print',
        'document-properties',
      ]) {
        command(editor, id);
      }
      expect(byTestId(editor, 'tw-ribbon-tab-table-design').textContent,
          contains('Design da Tabela'));
    });

    test('symbol gallery inserts and remembers recent symbols', () {
      web.window.localStorage.removeItem('taleweaver.word.recentSymbols');
      final (:editor, container: _) = mountEditor(initialText: 'Marca');
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      command(editor, 'symbol').click();
      expect(q(editor, 'tw-symbol-gallery'), isNotNull);
      byTestId(editor, 'tw-symbol-©').click();
      expect(q(editor, 'tw-symbol-gallery'), isNull);
      expect(plainText(editor), 'Marca©');
      expect(web.window.localStorage.getItem('taleweaver.word.recentSymbols'),
          contains('©'));

      command(editor, 'symbol').click();
      byTestId(editor, 'tw-symbol-more').click();
      expect(q(editor, 'tw-symbol-dialog'), isNotNull);
      byTestId(editor, 'tw-symbol-tab-special').click();
      byTestId(editor, 'tw-special-Travessão').click();
      expect(plainText(editor), 'Marca©—');
      expect(byTestId(editor, 'tw-symbol-status').textContent,
          contains('Travessão'));
      byTestId(editor, 'tw-symbol-apply').click();
      expect(q(editor, 'tw-symbol-dialog'), isNull);
      web.window.localStorage.removeItem('taleweaver.word.recentSymbols');
    });

    test('date and time inserts pt-BR text and an updatable field', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      command(editor, 'date-time').click();
      final formats =
          byTestId(editor, 'tw-date-time-formats') as web.HTMLSelectElement;
      expect(formats.options.length, greaterThan(5));
      formats.value = '0';
      byTestId(editor, 'tw-date-time-apply').click();
      expect(plainText(editor), matches(RegExp(r'^\d{2}/\d{2}/\d{4}$')));

      command(editor, 'date-time').click();
      (byTestId(editor, 'tw-date-time-auto') as web.HTMLInputElement).checked =
          true;
      byTestId(editor, 'tw-date-time-apply').click();
      final names = collectBookmarks(editor.editorState.state).keys;
      expect(names.where((n) => n.startsWith('_TwDate_0_')), hasLength(1));
      // Hidden field bookmarks stay out of the Indicador list.
      command(editor, 'bookmark').click();
      expect(
          (byTestId(editor, 'tw-bookmark-list') as web.HTMLSelectElement)
              .options
              .length,
          0);
      byTestId(editor, 'tw-bookmark-apply').click();
      // Up-to-date fields are a no-op for F9 / "Atualizar campos".
      final before = editor.editorState.state;
      press(editor, 'F9', code: 'F9');
      expect(identical(before, editor.editorState.state), isTrue);
      // A stale field is refreshed by F9 and keeps its bookmark.
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      editor.dispatch(const InsertTextAction('antigo'));
      final block = focusBlock(editor);
      final end = editor.editorState.selection.focus.offset;
      editor.dispatch(ApplyOperationAction(
        (state) => insertBookmark(
            state,
            Selection(
                anchor: Position(blockId: block, offset: end - 6),
                focus: Position(blockId: block, offset: end)),
            '_TwDate_0_1',
            hidden: true),
      ));
      expect(plainText(editor), endsWith('antigo'));
      press(editor, 'F9', code: 'F9');
      expect(plainText(editor), isNot(contains('antigo')));
      expect(
          collectBookmarks(editor.editorState.state), contains('_TwDate_0_1'));
      expect(plainText(editor), matches(RegExp(r'^(\d{2}/\d{2}/\d{4})\1\1$')));
      editor.dispatch(const UndoAction());
      expect(plainText(editor), endsWith('antigo'));
    });

    test('bookmark dialog validates, adds, goes to and deletes', () {
      final (:editor, container: _) =
          mountEditor(initialText: 'Introdução do texto');
      final block = focusBlock(editor);
      select(editor, block, 0, 10);
      command(editor, 'bookmark').click();
      final name = byTestId(editor, 'tw-bookmark-name') as web.HTMLInputElement;
      name.value = '1 inválido';
      byTestId(editor, 'tw-bookmark-add').click();
      expect(byTestId(editor, 'tw-bookmark-error').textContent,
          contains('começar com uma letra'));
      name.value = 'Intro';
      byTestId(editor, 'tw-bookmark-add').click();
      expect(q(editor, 'tw-bookmark-dialog'), isNull);
      expect(collectBookmarks(editor.editorState.state), contains('Intro'));
      expect(plainText(editor), 'Introdução do texto');

      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      command(editor, 'bookmark').click();
      final list =
          byTestId(editor, 'tw-bookmark-list') as web.HTMLSelectElement;
      expect(list.options.length, 1);
      list.value = 'Intro';
      byTestId(editor, 'tw-bookmark-goto').click();
      expect(isCollapsed(editor.editorState.selection), isFalse);
      byTestId(editor, 'tw-bookmark-delete').click();
      expect(collectBookmarks(editor.editorState.state), isEmpty);
      byTestId(editor, 'tw-bookmark-apply').click();
    });

    test('cross-reference to a bookmark inserts a live field', () {
      final (:editor, container: _) = mountEditor(initialText: 'Alvo e texto');
      final block = focusBlock(editor);
      select(editor, block, 0, 4);
      command(editor, 'bookmark').click();
      (byTestId(editor, 'tw-bookmark-name') as web.HTMLInputElement).value =
          'Alvo';
      byTestId(editor, 'tw-bookmark-add').click();
      editor.dispatch(const MoveDocumentBoundaryAction('end'));

      command(editor, 'cross-reference').click();
      final type = byTestId(editor, 'tw-xref-type') as web.HTMLSelectElement
        ..value = 'bookmark';
      type.dispatchEvent(web.Event('change'));
      final targets =
          byTestId(editor, 'tw-xref-targets') as web.HTMLSelectElement;
      expect(targets.value, 'Alvo');
      byTestId(editor, 'tw-xref-apply').click();
      expect(q(editor, 'tw-xref-dialog'), isNull);
      final items = getBlock(editor.editorState.state, block)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .where((item) => item.embedType == 'cross-reference')
          .toList();
      expect(items, hasLength(1));
      expect(items.single.properties['bookmarkId'], 'Alvo');
    });

    test('hyperlink dialog: text to display, e-mail and place in document', () {
      final (:editor, container: _) = mountEditor(initialText: 'Contato');
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      // Collapsed caret: the dialog inserts the text to display.
      press(editor, 'k', code: 'KeyK', ctrl: true);
      expect(q(editor, 'tw-link-dialog'), isNotNull);
      (byTestId(editor, 'tw-link-kind') as web.HTMLSelectElement).value =
          'email';
      (byTestId(editor, 'tw-link-email') as web.HTMLInputElement).value =
          'equipe@exemplo.com';
      (byTestId(editor, 'tw-link-subject') as web.HTMLInputElement).value =
          'Olá';
      (byTestId(editor, 'tw-link-text') as web.HTMLInputElement).value =
          ' escreva';
      byTestId(editor, 'tw-link-apply').click();
      expect(plainText(editor), 'Contato escreva');
      final anchor = editor.root.querySelector('a[href^="mailto:"]');
      expect(anchor, isNotNull);
      expect(anchor!.getAttribute('href'),
          startsWith('mailto:equipe@exemplo.com?subject='));

      // Context menu on the link: "Remover link" unlinks the whole run.
      final linkBlock = focusBlock(editor);
      editor.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: linkBlock, offset: 10),
        focus: Position(blockId: linkBlock, offset: 10),
      )));
      press(editor, 'F10', code: 'F10', shift: true);
      byTestId(editor, 'tw-context-link-remove').click();
      expect(editor.root.querySelector('a[href^="mailto:"]'), isNull);
      expect(plainText(editor), 'Contato escreva');

      // Place in this document: the top of the document.
      final block = focusBlock(editor);
      select(editor, block, 0, 7);
      command(editor, 'link').click();
      (byTestId(editor, 'tw-link-kind') as web.HTMLSelectElement).value =
          'place';
      (byTestId(editor, 'tw-link-place') as web.HTMLSelectElement).value =
          'top';
      byTestId(editor, 'tw-link-apply').click();
      expect(collectBookmarks(editor.editorState.state), contains('_Top'));
      expect(editor.root.querySelector('a[href="#_Top"]'), isNotNull);
    });
  });

  group('Tabela', () {
    test('grid picker inserts the hovered size', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      command(editor, 'table').click();
      expect(q(editor, 'tw-table-picker'), isNotNull);
      byTestId(editor, 'tw-table-picker-3x4').click();
      expect(q(editor, 'tw-table-picker'), isNull);
      final context = tableContext(editor);
      expect(context, isNotNull);
      final grid = tableGridOf(editor.editorState.state, context!.tableId)!;
      expect(grid.rows, hasLength(3));
      expect(grid.columns, 4);
    });

    test('insert table dialog applies AutoAjuste ao conteúdo', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      command(editor, 'table').click();
      byTestId(editor, 'tw-table-insert-dialog').click();
      (byTestId(editor, 'tw-insert-table-columns') as web.HTMLInputElement)
          .value = '2';
      (byTestId(editor, 'tw-insert-table-rows') as web.HTMLInputElement).value =
          '3';
      (byTestId(editor, 'tw-insert-table-autofit') as web.HTMLSelectElement)
          .value = 'content';
      byTestId(editor, 'tw-insert-table-apply').click();
      final context = tableContext(editor)!;
      final grid = tableGridOf(editor.editorState.state, context.tableId)!;
      expect(grid.rows, hasLength(3));
      expect(grid.columns, 2);
      expect(
          getBlock(editor.editorState.state, context.tableId)!.attrs['autofit'],
          'content');
    });

    test('design tab styles, borders and undo', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      editor.dispatch(const InsertTableAction(3, 2));
      expect(editor.root.classList.contains('tw-editor--in-table'), isTrue);
      byTestId(editor, 'tw-ribbon-tab-table-design').click();
      command(editor, 'table-style-banded-header').click();
      final context = tableContext(editor)!;
      final grid = tableGridOf(editor.editorState.state, context.tableId)!;
      final header = grid.cells.firstWhere((c) => c.row == 0);
      expect(header.cell.attrs['shading'], isA<String>());
      final cellElement =
          editor.root.querySelector('[data-block-id="${header.cell.id.value}"]')
              as web.HTMLElement?;
      if (cellElement != null) {
        expect(cellElement.style.backgroundColor, isNotEmpty);
      }
      expect(
          command(editor, 'table-style-banded-header')
              .getAttribute('aria-pressed'),
          'true');

      command(editor, 'table-borders-none').click();
      final after = tableGridOf(editor.editorState.state, context.tableId)!;
      for (final slot in after.cells) {
        final borders = slot.cell.attrs['borders'] as Map;
        expect((borders['top'] as Map)['style'], 'none');
      }
      editor.dispatch(const UndoAction());
      final undone = tableGridOf(editor.editorState.state, context.tableId)!;
      expect(
          (undone.cells.first.cell.attrs['borders'] as Map?)?['top'] is Map &&
              ((undone.cells.first.cell.attrs['borders'] as Map)['top']
                      as Map)['style'] ==
                  'none',
          isFalse);
    });

    test('layout extras: alignment, sort and table to text', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      editor.dispatch(const InsertTableAction(3, 1));
      final tableId = tableContext(editor)!.tableId;
      var grid = tableGridOf(editor.editorState.state, tableId)!;
      for (final (row, text) in [(0, 'Nome'), (1, 'Zeca'), (2, 'Ana')]) {
        final cell = grid.cells.firstWhere((c) => c.row == row).cell;
        final leaf = firstLeafBlock(editor.editorState.state, cell);
        editor.dispatch(SetSelectionAction(Selection(
          anchor: Position(blockId: leaf.id, offset: 0),
          focus: Position(blockId: leaf.id, offset: 0),
        )));
        editor.dispatch(InsertTextAction(text));
      }
      byTestId(editor, 'tw-ribbon-tab-table').click();
      command(editor, 'table-align-middle-center').click();
      final cell = tableGridOf(editor.editorState.state, tableId)!
          .cells
          .firstWhere((c) => c.row == 2)
          .cell;
      expect(cell.attrs['verticalAlign'], 'middle');

      command(editor, 'table-sort').click();
      (byTestId(editor, 'tw-sort-header') as web.HTMLInputElement).checked =
          true;
      byTestId(editor, 'tw-sort-apply').click();
      grid = tableGridOf(editor.editorState.state, tableId)!;
      final texts = [
        for (final row in [0, 1, 2])
          blockPlainText(editor.editorState.state,
              grid.cells.firstWhere((c) => c.row == row).cell),
      ];
      expect(texts, ['Nome', 'Ana', 'Zeca']);

      command(editor, 'table-to-text').click();
      byTestId(editor, 'tw-table-to-text-apply').click();
      expect(tableContext(editor), isNull);
      expect(plainText(editor), contains('Nome\nAna\nZeca'));
    });

    test('Tab moves between cells and adds a row from the last cell', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      editor.dispatch(const InsertTableAction(1, 2));
      final tableId = tableContext(editor)!.tableId;
      final event = press(editor, 'Tab', code: 'Tab');
      expect(event.defaultPrevented, isTrue);
      final grid = tableGridOf(editor.editorState.state, tableId)!;
      expect(tableContext(editor)!.cellId,
          grid.cells.firstWhere((c) => c.col == 1).cell.id);
      press(editor, 'Tab', code: 'Tab');
      expect(
          tableGridOf(editor.editorState.state, tableId)!.rows, hasLength(2));
      expect(tableContext(editor)!.rowIndex, 1);
      press(editor, 'Tab', code: 'Tab', shift: true);
      expect(tableContext(editor)!.rowIndex, 0);
    });
  });

  group('Arquivo', () {
    test('properties dialog stores título and autor in the document', () {
      final (:editor, container: _) = mountEditor(initialText: 'Corpo');
      command(editor, 'document-properties').click();
      (byTestId(editor, 'tw-properties-title') as web.HTMLInputElement).value =
          'Relatório anual';
      (byTestId(editor, 'tw-properties-author') as web.HTMLInputElement).value =
          'Equipe';
      (byTestId(editor, 'tw-properties-keywords') as web.HTMLInputElement)
          .value = 'dart, editor';
      byTestId(editor, 'tw-properties-apply').click();
      expect(editor.documentProperties.title, 'Relatório anual');
      expect(editor.documentProperties.author, 'Equipe');
      expect(editor.documentProperties.keywords, 'dart, editor');
      editor.dispatch(const UndoAction());
      expect(editor.documentProperties.title, isEmpty);
    });

    test('Novo asks before discarding unsaved changes', () {
      final (:editor, container: _) = mountEditor(initialText: '');
      editor.dispatch(const InsertTextAction('rascunho'));
      command(editor, 'new-document').click();
      expect(q(editor, 'tw-new-confirm-dialog'), isNotNull);
      byTestId(editor, 'tw-new-discard').click();
      expect(q(editor, 'tw-new-confirm-dialog'), isNull);
      expect(plainText(editor), isEmpty);
    });

    test('PDF export produces a PDF document', () {
      final (:editor, container: _) = mountEditor(initialText: 'Exportar');
      editor.dispatch(const InsertTableAction(2, 2));
      final bytes = editor.exportPdfBytes();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('autosave snapshot is offered back as "Recuperar documento"', () {
      final id = 'tw-autosave-${DateTime.now().microsecondsSinceEpoch}';
      final first = mountEditor(initialText: '', id: id);
      first.editor.dispatch(const InsertTextAction('não salvo'));
      first.editor.saveAutosaveNow();
      final key = first.editor.autosaveKey;
      expect(web.window.localStorage.getItem(key), isNotNull);
      first.editor.destroy();
      first.container.remove();

      final second = mountEditor(initialText: '', id: id);
      expect(q(second.editor, 'tw-recovery-banner'), isNotNull);
      byTestId(second.editor, 'tw-recover-apply').click();
      expect(q(second.editor, 'tw-recovery-banner'), isNull);
      expect(plainText(second.editor), 'não salvo');
      second.editor.clearAutosave();
      expect(web.window.localStorage.getItem(key), isNull);
    });
  });

  group('Interação', () {
    test('context menu offers clipboard, link and table commands', () {
      final (:editor, container: _) = mountEditor(initialText: 'Menu');
      final event = web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(
            bubbles: true, cancelable: true, clientX: 40, clientY: 40),
      );
      surface(editor).dispatchEvent(event);
      expect(event.defaultPrevented, isTrue);
      expect(q(editor, 'tw-context-menu'), isNotNull);
      expect(q(editor, 'tw-context-copy'), isNotNull);
      expect(q(editor, 'tw-context-paste-text'), isNotNull);
      expect(q(editor, 'tw-context-link'), isNotNull);
      expect(q(editor, 'tw-context-table-row-above'), isNull);
      press(editor, 'Escape', target: q(editor, 'tw-context-menu'));
      expect(q(editor, 'tw-context-menu'), isNull);

      editor.dispatch(const InsertTableAction(2, 2));
      press(editor, 'F10', shift: true);
      expect(q(editor, 'tw-context-menu'), isNotNull);
      byTestId(editor, 'tw-context-table-row-below').click();
      expect(q(editor, 'tw-context-menu'), isNull);
      final tableId = tableContext(editor)!.tableId;
      expect(
          tableGridOf(editor.editorState.state, tableId)!.rows, hasLength(3));

      // Shift+right click keeps the browser menu (spelling suggestions).
      final native = web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(bubbles: true, cancelable: true, shiftKey: true),
      );
      surface(editor).dispatchEvent(native);
      expect(native.defaultPrevented, isFalse);
    });

    test('merge-formatting paste strips source styling', () {
      expect(
        mergeFormattingHtml(
            '<p style="color:red" class="x"><span style="font-size:30px">'
            '<b>Oi</b></span> <font face="Arial">mundo</font></p>'),
        '<p><b>Oi</b> mundo</p>',
      );
    });

    test('special characters and paragraph moves from the keyboard', () {
      final (:editor, container: _) = mountEditor(initialText: 'A');
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      press(editor, ' ', code: 'Space', ctrl: true, shift: true);
      press(editor, '_', code: 'Minus', ctrl: true, shift: true);
      expect(plainText(editor), 'A ‑');

      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('B'));
      expect(plainText(editor), 'A ‑\nB');
      press(editor, 'ArrowUp', code: 'ArrowUp', alt: true, shift: true);
      expect(plainText(editor), 'B\nA ‑');
      editor.dispatch(const UndoAction());
      expect(plainText(editor), 'A ‑\nB');
    });

    test('F4 repeats, Ctrl+End moves and Ctrl+G opens Ir para', () {
      final (:editor, container: _) = mountEditor(initialText: 'abc');
      editor.dispatch(const MoveDocumentBoundaryAction('end'));
      editor.dispatch(const InsertTextAction('!'));
      press(editor, 'F4', code: 'F4');
      expect(plainText(editor), 'abc!!');

      editor.dispatch(const MoveDocumentBoundaryAction('start'));
      press(editor, 'End', code: 'End', ctrl: true);
      expect(editor.editorState.selection.focus.offset, 5);

      press(editor, 'g', code: 'KeyG', ctrl: true);
      expect(q(editor, 'tw-goto-dialog'), isNotNull);
      byTestId(editor, 'tw-goto-cancel').click();
      expect(q(editor, 'tw-goto-dialog'), isNull);
    });
  });
}
