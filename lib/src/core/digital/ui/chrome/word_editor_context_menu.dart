part of taleweaver_word_editor;

/// Word-style context menu for the document surface (right click, Shift+F10
/// or the Menu key): clipboard with paste options, links, comment /
/// paragraph / font hooks, table commands inside a table and field update.
///
/// Commands owned by other ribbon tools are reached through their ribbon
/// buttons (`data-command` ids), so this menu never duplicates their logic
/// and silently omits a command the shell does not provide. Shift+right
/// click keeps the browser's native menu, which carries its spelling
/// suggestions.

/// One context-menu entry; `null` entries render separators.
typedef _MenuEntry = ({
  String id,
  String label,
  String? shortcut,
  bool enabled,
  void Function() run,
});

extension _TaleweaverEditorContextMenu on TaleweaverEditor {
  void _installContextMenu() {
    _listenInteraction(_documentHost.surface, 'contextmenu', (event) {
      final mouse = event as web.MouseEvent;
      if (_destroyed || mouse.shiftKey) return; // native menu + spelling
      mouse.preventDefault();
      _syncSelectionForContextMenu(mouse);
      final rect = root.getBoundingClientRect();
      _openContextMenu(mouse.clientX.toDouble() - rect.left,
          mouse.clientY.toDouble() - rect.top);
    });
  }

  /// Right click outside the selection moves the caret there first (Word);
  /// inside a selection the selection is kept so Copiar / Recortar act on it.
  void _syncSelectionForContextMenu(web.MouseEvent mouse) {
    final dom = _documentHost.selectionBridge.window.getSelection();
    try {
      if (dom != null && dom.rangeCount > 0 && !dom.isCollapsed) {
        final range = dom.getRangeAt(0);
        for (final rect in _rectsOf(range)) {
          if (mouse.clientX >= rect.left &&
              mouse.clientX <= rect.right &&
              mouse.clientY >= rect.top &&
              mouse.clientY <= rect.bottom) {
            _syncSelectionFromDom();
            return;
          }
        }
      }
      final caret =
          _caretRangeAt(mouse.clientX.toDouble(), mouse.clientY.toDouble());
      if (caret != null && dom != null) {
        dom.removeAllRanges();
        dom.addRange(caret);
      }
    } catch (_) {
      // Fall back to the current selection.
    }
    _syncSelectionFromDom();
  }

  List<web.DOMRect> _rectsOf(web.Range range) {
    final list = range.getClientRects();
    return [
      for (var k = 0; k < list.length; k++)
        if (list.item(k) != null) list.item(k)!,
    ];
  }

  web.Range? _caretRangeAt(double x, double y) {
    final document = _document as JSObject;
    if (document.has('caretRangeFromPoint')) {
      final range = document.callMethod<JSAny?>(
          'caretRangeFromPoint'.toJS, x.toJS, y.toJS);
      return range == null ? null : range as web.Range;
    }
    if (document.has('caretPositionFromPoint')) {
      final position = document.callMethod<JSAny?>(
          'caretPositionFromPoint'.toJS, x.toJS, y.toJS);
      if (position == null) return null;
      final node =
          (position as JSObject).getProperty<web.Node?>('offsetNode'.toJS);
      final offset = position.getProperty<JSNumber>('offset'.toJS).toDartInt;
      if (node == null) return null;
      return _document.createRange()
        ..setStart(node, offset)
        ..collapse(true);
    }
    return null;
  }

  /// Opens the menu at the caret (Shift+F10 / Menu key).
  void _openContextMenuAtCaret() {
    final rect = root.getBoundingClientRect();
    final caretTop = _selectionCaretTop();
    final element =
        _documentHost.blockElement(editorState.selection.focus.blockId);
    final blockRect = element?.getBoundingClientRect();
    final x = (blockRect?.left ?? rect.left + 80) - rect.left + 24;
    final y = (caretTop ?? blockRect?.top ?? rect.top + 120) - rect.top + 20;
    _openContextMenu(x, y);
  }

  /// Clicks a ribbon command contributed by another tool, if present.
  bool _runRibbonCommand(List<String> ids) {
    for (final id in ids) {
      final button = _commands[id];
      if (button != null && button.isConnected && !button.disabled) {
        button.click();
        return true;
      }
    }
    return false;
  }

  web.HTMLButtonElement? _ribbonCommand(List<String> ids) {
    for (final id in ids) {
      final button = _commands[id];
      if (button != null && button.isConnected) return button;
    }
    return null;
  }

  List<_MenuEntry?> _contextMenuEntries() {
    final state = editorState;
    final editable = _mode == TaleweaverEditorMode.editor;
    final hasSelection = !isCollapsed(state.selection);
    final link = _activeAttrs(state)['link'];
    final inTable = _tableContext(state) != null;
    _MenuEntry entry(String id, String label, void Function() run,
            {String? shortcut, bool enabled = true}) =>
        (id: id, label: label, shortcut: shortcut, enabled: enabled, run: run);
    final entries = <_MenuEntry?>[
      entry('cut', 'Recortar', _cutSelection,
          shortcut: 'Ctrl+X', enabled: editable && hasSelection),
      entry('copy', 'Copiar', _copySelection,
          shortcut: 'Ctrl+C', enabled: hasSelection),
      entry('paste-keep', 'Colar: Manter formatação original',
          () => _pasteFromClipboard(_PasteMode.keep),
          shortcut: 'Ctrl+V', enabled: editable),
      entry('paste-merge', 'Colar: Mesclar formatação',
          () => _pasteFromClipboard(_PasteMode.merge),
          enabled: editable),
      entry('paste-text', 'Colar: Manter somente texto',
          () => _pasteFromClipboard(_PasteMode.text),
          shortcut: 'Ctrl+Shift+V', enabled: editable),
      null,
    ];
    if (link is String && link.isNotEmpty) {
      entries
        ..add(entry('link-edit', 'Editar link…', _openLinkDialog,
            shortcut: 'Ctrl+K', enabled: editable))
        ..add(entry('link-open', 'Abrir link', () => _openLink(link),
            enabled: !link.startsWith('#') || link.length > 1))
        ..add(entry('link-remove', 'Remover link', _removeLinkAtCaret,
            enabled: editable));
    } else {
      entries.add(entry('link', 'Link…', _openLinkDialog,
          shortcut: 'Ctrl+K', enabled: editable));
    }
    final comment = _ribbonCommand(
        const ['new-comment', 'comment-new', 'comment-add', 'comment']);
    if (comment != null) {
      entries.add(entry('comment', 'Novo comentário', () {
        _runRibbonCommand(
            const ['new-comment', 'comment-new', 'comment-add', 'comment']);
      }, enabled: editable && !comment.disabled));
    }
    entries.add(null);
    final font = _ribbonCommand(const ['font-dialog', 'font-settings']);
    if (font != null) {
      entries.add(entry('font', 'Fonte…', () {
        _runRibbonCommand(const ['font-dialog', 'font-settings']);
      }, shortcut: 'Ctrl+D', enabled: editable && !font.disabled));
    }
    final paragraph =
        _ribbonCommand(const ['paragraph-dialog', 'paragraph-settings']);
    if (paragraph != null) {
      entries.add(entry('paragraph', 'Parágrafo…', () {
        _runRibbonCommand(const ['paragraph-dialog', 'paragraph-settings']);
      }, enabled: editable && !paragraph.disabled));
    }
    if (inTable) {
      entries
        ..add(null)
        ..add(entry('table-row-above', 'Inserir linha acima',
            () => dispatch(const InsertTableRowAction('above')),
            enabled: editable))
        ..add(entry('table-row-below', 'Inserir linha abaixo',
            () => dispatch(const InsertTableRowAction('below')),
            enabled: editable))
        ..add(entry('table-column-left', 'Inserir coluna à esquerda',
            () => dispatch(const InsertTableColumnAction('left')),
            enabled: editable))
        ..add(entry('table-column-right', 'Inserir coluna à direita',
            () => dispatch(const InsertTableColumnAction('right')),
            enabled: editable))
        ..add(entry('table-delete-row', 'Excluir linha',
            () => dispatch(const DeleteTableRowAction()),
            enabled: editable))
        ..add(entry('table-delete-column', 'Excluir coluna',
            () => dispatch(const DeleteTableColumnAction()),
            enabled: editable))
        ..add(entry('table-merge-cells', 'Mesclar células',
            () => dispatch(const MergeCellsAction()),
            enabled: editable &&
                (_selectedTableRegion(state)?.cells.length ?? 0) > 1))
        ..add(entry('table-split-cell', 'Dividir célula',
            () => dispatch(const SplitCellAction()),
            enabled: editable &&
                _canSplitActiveTableCell(state, _tableContext(state)!)))
        ..add(entry('table-distribute-columns', 'Distribuir colunas', () {
          _tableOperation((s, tableId) => distributeTableColumns(s, tableId));
        }, enabled: editable))
        ..add(entry('table-delete', 'Excluir tabela',
            () => dispatch(const DeleteTableAction()),
            enabled: editable));
    }
    entries
      ..add(null)
      ..add(entry('update-fields', 'Atualizar campos', () {
        if (!_updateDateFields()) {
          _statusState.textContent = 'Os campos já estão atualizados.';
        }
      }, shortcut: 'F9', enabled: editable))
      ..add(entry('select-all', 'Selecionar tudo',
          () => dispatch(const SelectAllAction()),
          shortcut: 'Ctrl+A'));
    return entries;
  }

  void _openContextMenu(double x, double y) {
    _closeContextMenu();
    _closePopup();
    final menu = _element('div', 'tw-editor__context-menu')
      ..setAttribute('role', 'menu')
      ..setAttribute('aria-label', 'Menu de contexto')
      ..setAttribute('data-testid', 'tw-context-menu')
      ..tabIndex = -1;
    var previousWasSeparator = true;
    for (final entry in _contextMenuEntries()) {
      if (entry == null) {
        if (!previousWasSeparator) {
          menu.appendChild(_element('div', 'tw-editor__context-separator')
            ..setAttribute('role', 'separator'));
        }
        previousWasSeparator = true;
        continue;
      }
      previousWasSeparator = false;
      final item = _document.createElement('button') as web.HTMLButtonElement
        ..type = 'button'
        ..className = 'tw-editor__context-item'
        ..disabled = !entry.enabled
        ..setAttribute('role', 'menuitem')
        ..setAttribute('data-testid', 'tw-context-${entry.id}')
        ..appendChild(_element('span', null, entry.label))
        ..appendChild(_element('kbd', null, entry.shortcut ?? ''));
      item.addEventListener(
          'pointerdown', ((web.Event e) => e.preventDefault()).toJS);
      item.addEventListener(
          'click',
          ((web.Event _) {
            _closeContextMenu();
            entry.run();
          }).toJS);
      menu.appendChild(item);
    }
    if (menu.lastElementChild?.classList
            .contains('tw-editor__context-separator') ??
        false) {
      menu.lastElementChild!.remove();
    }
    menu.style
      ..left = '${x.clamp(0, double.infinity).toStringAsFixed(0)}px'
      ..top = '${y.clamp(0, double.infinity).toStringAsFixed(0)}px';
    root.appendChild(menu);
    _interaction.contextMenu = menu;
    // Keep the menu inside the editor.
    final rootRect = root.getBoundingClientRect();
    final rect = menu.getBoundingClientRect();
    if (rect.right > rootRect.right) {
      menu.style.left =
          '${(x - (rect.right - rootRect.right) - 4).clamp(0, double.infinity)}px';
    }
    if (rect.bottom > rootRect.bottom) {
      menu.style.top =
          '${(y - rect.height).clamp(0, double.infinity).toStringAsFixed(0)}px';
    }
    late final JSFunction outside;
    outside = ((web.Event event) {
      final target = event.target;
      if (target is web.Node && menu.contains(target)) return;
      _document.removeEventListener('pointerdown', outside, true.toJS);
      if (identical(_wordInteractionStates[this]?.contextMenu, menu)) {
        _closeContextMenu();
      }
    }).toJS;
    _document.addEventListener('pointerdown', outside, true.toJS);
    final first =
        menu.querySelector('.tw-editor__context-item:not([disabled])');
    (first as web.HTMLElement?)?.focus();
  }

  void _closeContextMenu() {
    final interaction = _wordInteractionStates[this];
    final menu = interaction?.contextMenu;
    if (menu == null) return;
    interaction!.contextMenu = null;
    menu.remove();
  }

  /// Arrow keys, Enter and Escape inside the open menu.
  bool _handleContextMenuKey(web.KeyboardEvent key) {
    final menu = _interaction.contextMenu;
    if (menu == null) return false;
    final items = <web.HTMLElement>[];
    final list =
        menu.querySelectorAll('.tw-editor__context-item:not([disabled])');
    for (var k = 0; k < list.length; k++) {
      items.add(list.item(k) as web.HTMLElement);
    }
    final active = _document.activeElement;
    final index = items.indexWhere((item) => identical(item, active));
    switch (key.key) {
      case 'Escape':
        _claim(key);
        _closeContextMenu();
        focus();
        return true;
      case 'ArrowDown':
        _claim(key);
        if (items.isNotEmpty) items[(index + 1) % items.length].focus();
        return true;
      case 'ArrowUp':
        _claim(key);
        if (items.isNotEmpty) {
          items[(index <= 0 ? items.length : index) - 1].focus();
        }
        return true;
      case 'Enter' || ' ':
        if (index >= 0) {
          _claim(key);
          items[index].click();
          return true;
        }
    }
    if (!_eventInside(key, menu)) _closeContextMenu();
    return false;
  }

  void _openLink(String link) {
    if (link.startsWith('#')) {
      final range = collectBookmarks(editorState.state)[link.substring(1)];
      if (range == null) return;
      dispatch(SetSelectionAction(
          Selection(anchor: range.start, focus: range.start)));
      _scrollCaretIntoView();
      return;
    }
    if (isOpenableLinkUrl(link)) {
      web.window.open(link, '_blank', 'noopener');
    }
  }

  /// Removes the link around the caret (the whole linked run, like Word).
  void _removeLinkAtCaret() {
    final state = editorState;
    if (!isCollapsed(state.selection)) {
      dispatch(const SetLinkAction(null));
      return;
    }
    final focus = state.selection.focus;
    final content =
        resolveBlock(state.state, focus.blockId)?.block.inlineContent;
    if (content == null) return;
    final link = _activeAttrs(state)['link'];
    if (link == null) return;
    // The contiguous run of items carrying this link around the caret.
    var offset = 0;
    int? runStart;
    int? start;
    int? end;
    for (final item in content.items) {
      final length = item is TextItem ? item.text.length : 1;
      if (item.attrs['link'] == link) {
        runStart ??= offset;
        if (runStart <= focus.offset && focus.offset <= offset + length) {
          start = runStart;
          end = offset + length;
        }
      } else {
        if (start != null) break;
        runStart = null;
      }
      offset += length;
    }
    if (start == null || end == null) return;
    dispatch(SetSelectionAction(Selection(
      anchor: Position(blockId: focus.blockId, offset: start),
      focus: Position(blockId: focus.blockId, offset: end),
    )));
    dispatch(const SetLinkAction(null));
    dispatch(SetSelectionAction(Selection(anchor: focus, focus: focus)));
  }

  /// Context-menu paste with Word's three paste options.
  void _pasteFromClipboard(_PasteMode mode) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final clipboard = web.window.navigator.clipboard;
    void unavailable() {
      if (!_destroyed) {
        _statusState.textContent =
            'O navegador bloqueou a leitura da área de transferência. Use Ctrl+V.';
      }
    }

    void pasteText(String text) {
      if (_destroyed || text.isEmpty) return;
      dispatch(PasteTextAction(text));
      focus();
    }

    Future<void> plain() async {
      final text = (await clipboard.readText().toDart).toDart;
      pasteText(text);
    }

    Future<void> rich() async {
      final items = (await clipboard.read().toDart).toDart;
      String? html;
      String? text;
      for (final item in items) {
        final types = item.types.toDart.map((t) => t.toDart).toList();
        if (html == null && types.contains('text/html')) {
          final blob = await item.getType('text/html').toDart;
          html = (await blob.text().toDart).toDart;
        }
        if (text == null && types.contains('text/plain')) {
          final blob = await item.getType('text/plain').toDart;
          text = (await blob.text().toDart).toDart;
        }
      }
      if (_destroyed) return;
      if (html == null || html.isEmpty) {
        pasteText(text ?? '');
        return;
      }
      dispatch(PasteAction(
        html: mode == _PasteMode.merge ? mergeFormattingHtml(html) : html,
        text: text,
      ));
      focus();
    }

    Future<void> run() async {
      try {
        if (mode == _PasteMode.text) {
          await plain();
          return;
        }
        try {
          await rich();
        } catch (_) {
          // Some browsers only allow readText(); fall back to plain text.
          await plain();
        }
      } catch (_) {
        unavailable();
      }
    }

    unawaited(run());
  }
}

enum _PasteMode { keep, merge, text }

/// Word's "Mesclar formatação": keeps structure and emphasis (bold, italic,
/// underline, lists, tables, links) but drops the source's fonts, colors,
/// sizes and classes so the text adopts the destination formatting.
String mergeFormattingHtml(String html) {
  var out = html
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  out = out.replaceAllMapped(
      RegExp(
          r'''\s(style|class|color|face|size|bgcolor|align|lang)\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)''',
          caseSensitive: false),
      (_) => '');
  out = out.replaceAll(RegExp(r'</?font\b[^>]*>', caseSensitive: false), '');
  out = out.replaceAll(RegExp(r'</?span\b[^>]*>', caseSensitive: false), '');
  return out;
}
