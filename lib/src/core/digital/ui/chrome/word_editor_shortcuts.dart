part of taleweaver_word_editor;

/// Browser-side state of the Word interaction tools (keyboard shortcuts,
/// context menu, autosave, table picker). Kept in an [Expando] so the shell
/// class itself only gains the small lifecycle hooks that call into these
/// part files.
final class _WordInteractionState {
  final List<({web.EventTarget target, String type, JSFunction callback})>
      listeners = [];
  bool installed = false;
  Timer? autosaveTimer;
  final List<Position> editPositions = [];
  int editCursor = 0;
  EditorAction? repeatable;
  web.HTMLElement? contextMenu;
  web.HTMLElement? recoveryBanner;
  web.HTMLElement? tablePicker;
  web.HTMLElement? popup;
  bool savedSinceChange = true;
  web.HTMLSelectElement? tableBorderWidth;
  web.HTMLInputElement? tableBorderColor;
  web.HTMLInputElement? tableRowHeight;
  web.HTMLInputElement? tableColumnWidth;
}

final Expando<_WordInteractionState> _wordInteractionStates =
    Expando<_WordInteractionState>('taleweaverWordInteraction');

extension _TaleweaverEditorShortcuts on TaleweaverEditor {
  _WordInteractionState get _interaction =>
      _wordInteractionStates[this] ??= _WordInteractionState();

  void _listenInteraction(
      web.EventTarget target, String type, void Function(web.Event) handler,
      {bool capture = false}) {
    final callback = handler.toJS;
    if (capture) {
      target.addEventListener(
          type, callback, web.AddEventListenerOptions(capture: true));
    } else {
      target.addEventListener(type, callback);
    }
    _interaction.listeners
        .add((target: target, type: type, callback: callback));
  }

  /// Called once at the end of mount.
  void _installInteractionTools() {
    final interaction = _interaction;
    if (interaction.installed) return;
    interaction.installed = true;
    // Capture phase: shell shortcuts see the key before the document host,
    // and claim it with preventDefault (the host then skips it).
    _listenInteraction(root, 'keydown', _onShellKeyDown, capture: true);
    // Bubble phase: after the dialog's own handlers (a field's Esc, a
    // dialog that reverts a preview on cancel) had their chance.
    _listenInteraction(root, 'keydown', _onDialogEscape);
    _installContextMenu();
    _offerAutosaveRecovery();
  }

  void _disposeInteractionTools() {
    final interaction = _wordInteractionStates[this];
    if (interaction == null) return;
    interaction.autosaveTimer?.cancel();
    interaction.autosaveTimer = null;
    for (final entry in interaction.listeners) {
      entry.target.removeEventListener(entry.type, entry.callback);
      entry.target.removeEventListener(
          entry.type, entry.callback, web.EventListenerOptions(capture: true));
    }
    interaction.listeners.clear();
    _closeContextMenu();
    _closePopup();
    interaction.recoveryBanner?.remove();
    interaction.recoveryBanner = null;
  }

  /// Document edits: remember the last edit positions (Shift+F5) and schedule
  /// the autosave snapshot.
  void _onInteractionDocumentChanged(EditorState state) {
    final interaction = _interaction;
    final focus = state.selection.focus;
    final positions = interaction.editPositions;
    if (positions.isEmpty || positions.first.blockId != focus.blockId) {
      positions.insert(0, focus);
      if (positions.length > 4) positions.removeLast();
    } else {
      positions[0] = focus;
    }
    interaction.editCursor = 0;
    interaction.savedSinceChange = false;
    _scheduleAutosave();
  }

  /// F4 repeats the last formatting / insertion command run from the shell.
  void _rememberRepeatableAction(EditorAction action) {
    if (action is ToggleStyleAction ||
        action is SetTextColorAction ||
        action is SetHighlightAction ||
        action is SetFontSizeAction ||
        action is SetFontFamilyAction ||
        action is SetTextAlignAction ||
        action is SetLineSpacingAction ||
        action is ClearFormattingAction ||
        action is ToggleListAction ||
        action is IndentAction ||
        action is OutdentAction ||
        action is SetBlockTypeAction ||
        action is SetHeadingLevelAction ||
        action is PageBreakAction ||
        action is InsertHorizontalLineAction ||
        action is InsertTableAction ||
        action is InsertTableRowAction ||
        action is InsertTableColumnAction ||
        action is DeleteTableRowAction ||
        action is DeleteTableColumnAction ||
        action is InsertTextAction) {
      _interaction.repeatable = action;
    }
  }

  bool _eventInside(web.Event event, web.Node? container) {
    final target = event.target;
    return container != null &&
        target is web.Node &&
        container.contains(target);
  }

  void _onShellKeyDown(web.Event event) {
    if (_destroyed) return;
    final key = event as web.KeyboardEvent;
    if (key.defaultPrevented || key.isComposing || key.keyCode == 229) return;
    final interaction = _interaction;
    final mod = _isPrimaryModifier(key);
    final lower = key.key.toLowerCase();

    // An open context menu owns navigation keys.
    if (interaction.contextMenu != null) {
      if (_handleContextMenuKey(key)) return;
    }
    // Dialogs and popups handle their own keys.
    if (_eventInside(key, _dialog) || _eventInside(key, interaction.popup)) {
      return;
    }

    // ── File (anywhere in the editor) ───────────────────────────────────
    if (mod && !key.altKey && lower == 's') {
      _claim(key);
      key.shiftKey ? _saveDocumentAs() : _saveDocument();
      return;
    }
    if (key.key == 'F12' && !mod) {
      _claim(key);
      _saveDocumentAs();
      return;
    }
    if (mod && !key.altKey && !key.shiftKey && lower == 'o') {
      _claim(key);
      _requestOpenDocx();
      return;
    }
    if (mod && !key.altKey && !key.shiftKey && lower == 'p') {
      _claim(key);
      _printDocument();
      return;
    }

    final inDocument = _eventInside(key, _documentHost.surface);
    if (!inDocument) return;
    final editable = _mode == TaleweaverEditorMode.editor;

    // ── Dialog shortcuts ────────────────────────────────────────────────
    if (mod && !key.altKey && !key.shiftKey) {
      switch (lower) {
        case 'k':
          if (!editable) return;
          _claim(key);
          _syncSelectionFromDom();
          _openLinkDialog();
          return;
        case 'f':
          _claim(key);
          _syncSelectionFromDom();
          _openFindDialog();
          return;
        case 'h':
          if (!editable) return;
          _claim(key);
          _syncSelectionFromDom();
          _openFindDialog();
          (root.querySelector('[data-testid="tw-find-replacement"]')
                  as web.HTMLElement?)
              ?.focus();
          return;
        case 'g':
          _claim(key);
          _openGoToDialog();
          return;
      }
    }
    if (key.key == 'F5' && !mod && !key.altKey) {
      _claim(key);
      if (key.shiftKey) {
        _goToLastEdit();
      } else {
        _openGoToDialog();
      }
      return;
    }
    if ((key.key == 'F10' && key.shiftKey && !mod) ||
        key.key == 'ContextMenu') {
      _claim(key);
      _syncSelectionFromDom();
      _openContextMenuAtCaret();
      return;
    }

    // ── Navigation ──────────────────────────────────────────────────────
    if (mod && !key.altKey && (key.key == 'Home' || key.key == 'End')) {
      _claim(key);
      _syncSelectionFromDom();
      final boundary = key.key == 'Home' ? 'start' : 'end';
      dispatch(key.shiftKey
          ? ExpandDocumentBoundaryAction(boundary)
          : MoveDocumentBoundaryAction(boundary));
      _scrollCaretIntoView();
      return;
    }

    if (!editable) return;

    // ── Editing ─────────────────────────────────────────────────────────
    if (key.key == 'F4' && !mod && !key.shiftKey && !key.altKey) {
      final action = interaction.repeatable;
      if (action == null) return;
      _claim(key);
      _syncSelectionFromDom();
      dispatch(action);
      return;
    }
    if (key.key == 'F9' && !mod && !key.shiftKey && !key.altKey) {
      _claim(key);
      if (!_updateDateFields()) {
        _statusState.textContent = 'Os campos já estão atualizados.';
      }
      return;
    }
    if (mod && key.shiftKey && !key.altKey && key.code == 'Space') {
      _claim(key);
      _syncSelectionFromDom();
      dispatch(const InsertTextAction(' '));
      return;
    }
    if (mod && key.shiftKey && !key.altKey && key.code == 'Minus') {
      _claim(key);
      _syncSelectionFromDom();
      dispatch(const InsertTextAction('‑'));
      return;
    }
    if (key.altKey &&
        key.shiftKey &&
        !mod &&
        (key.key == 'ArrowUp' || key.key == 'ArrowDown')) {
      _claim(key);
      _syncSelectionFromDom();
      _moveActiveParagraph(key.key == 'ArrowUp' ? -1 : 1);
      return;
    }
    if (key.key == 'Tab' && !mod && !key.altKey) {
      if (_tableContext(editorState) != null) {
        _claim(key);
        _syncSelectionFromDom();
        _moveToAdjacentCell(forward: !key.shiftKey);
      }
      return;
    }
  }

  /// Esc closes the open dialog or popup from anywhere inside it (buttons,
  /// checkboxes, selects...), not only from the fields that handle it
  /// themselves, and returns the focus to the document.
  void _onDialogEscape(web.Event event) {
    if (_destroyed) return;
    final key = event as web.KeyboardEvent;
    if (key.key != 'Escape' || key.defaultPrevented || key.isComposing) {
      return;
    }
    final interaction = _interaction;
    if (_dialog != null && _eventInside(key, _dialog)) {
      _claim(key);
      _closeDialog();
      focus();
    } else if (interaction.popup != null &&
        _eventInside(key, interaction.popup)) {
      _claim(key);
      _closePopup();
      focus();
    }
  }

  void _claim(web.KeyboardEvent key) {
    key.preventDefault();
    key.stopPropagation();
  }

  /// The browser moves the caret before the model hears `selectionchange`;
  /// commands run from a key must read the live DOM selection first.
  void _syncSelectionFromDom() {
    try {
      final selection = _documentHost.selectionBridge.readDomSelection();
      if (selection != null &&
          !selectionsEqual(selection, editorState.selection)) {
        dispatch(SetSelectionAction(selection));
      }
    } catch (_) {
      // A stale DOM selection keeps the model selection.
    }
  }

  void _scrollCaretIntoView() {
    final element =
        _documentHost.blockElement(editorState.selection.focus.blockId);
    element?.scrollIntoView(web.ScrollIntoViewOptions(block: 'nearest'));
  }

  /// Shift+F5: cycle through the last edit positions (Word keeps three).
  void _goToLastEdit() {
    final interaction = _interaction;
    final positions = interaction.editPositions
        .where((p) => resolveBlock(editorState.state, p.blockId) != null)
        .toList();
    if (positions.isEmpty) {
      _statusState.textContent = 'Nenhuma edição recente neste documento.';
      return;
    }
    final index = interaction.editCursor % positions.length;
    interaction.editCursor = index + 1;
    final position = positions[index];
    final content =
        resolveBlock(editorState.state, position.blockId)?.block.inlineContent;
    final offset = content == null
        ? 0
        : position.offset.clamp(0, inlineContentLength(content)).toInt();
    final caret = Position(blockId: position.blockId, offset: offset);
    dispatch(SetSelectionAction(Selection(anchor: caret, focus: caret)));
    focus();
    _scrollCaretIntoView();
  }

  /// Alt+Shift+↑/↓ moves the current paragraph among its siblings.
  void _moveActiveParagraph(int delta) {
    final block = _focusBlock();
    if (block == null || block.inlineContent == null) return;
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => moveBlockAmongSiblings(state, block.id, delta),
      selectionAfter: (_) => selection,
    ));
    _scrollCaretIntoView();
  }

  /// Word table navigation: Tab selects the next cell's content, Shift+Tab the
  /// previous one; Tab in the last cell appends a row.
  void _moveToAdjacentCell({required bool forward}) {
    final context = _tableContext(editorState);
    if (context == null) return;
    final grid = tableGridOf(editorState.state, context.tableId);
    if (grid == null) return;
    final ordered = [...grid.cells]..sort((a, b) =>
        a.row != b.row ? a.row.compareTo(b.row) : a.col.compareTo(b.col));
    final index = ordered.indexWhere((slot) => slot.cell.id == context.cellId);
    if (index < 0) return;
    final target = index + (forward ? 1 : -1);
    if (target < 0) return;
    if (target >= ordered.length) {
      // Last cell: a new row below, caret in its first cell.
      final rowCountBefore = grid.rows.length;
      dispatch(const InsertTableRowAction('below'));
      final after = tableGridOf(editorState.state, context.tableId);
      if (after == null || after.rows.length == rowCountBefore) return;
      final first = after.cells
          .where((slot) => slot.row == after.rows.length - 1)
          .fold<TableGridCell?>(
              null,
              (best, slot) =>
                  best == null || slot.col < best.col ? slot : best);
      if (first != null) _selectCellContent(first.cell);
      return;
    }
    _selectCellContent(ordered[target].cell);
  }

  void _selectCellContent(Block cell) {
    final state = editorState.state;
    final first = firstLeafBlock(state, cell);
    var last = first;
    var id = cell.lastChildId;
    while (id != null) {
      final block = getBlock(state, id);
      if (block == null) break;
      if (block.inlineContent != null) {
        last = block;
        break;
      }
      id = block.lastChildId;
    }
    final end = last.inlineContent == null
        ? 0
        : inlineContentLength(last.inlineContent!);
    dispatch(SetSelectionAction(Selection(
      anchor: Position(blockId: first.id, offset: 0),
      focus: Position(blockId: last.id, offset: end),
    )));
  }

  /// Ctrl+G / F5: Word's "Ir para" (page, bookmark or heading).
  void _openGoToDialog() {
    if (_destroyed) return;
    _closeDialog();
    final targets = <({String label, Position position})>[];
    for (final bookmark in listBookmarks(editorState.state)) {
      targets.add((
        label: 'Indicador: ${bookmark.name}',
        position: bookmark.range.start,
      ));
    }
    for (final block in iterateLeafBlocksInDocumentOrder(editorState.state)) {
      if (block.type != 'heading') continue;
      final text = _blockText(block);
      if (text.isEmpty) continue;
      targets.add((
        label:
            'Título: ${text.length > 50 ? '${text.substring(0, 47)}…' : text}',
        position: Position(blockId: block.id, offset: 0),
      ));
    }
    final page = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '1'
      ..value = '${_activePhysicalPagePosition(editorState)?.pageNumber ?? 1}'
      ..setAttribute('data-testid', 'tw-goto-page');
    final select = _document.createElement('select') as web.HTMLSelectElement
      ..setAttribute('data-testid', 'tw-goto-target');
    select.appendChild(_document.createElement('option')
      ..setAttribute('value', '')
      ..textContent = 'Página');
    for (var k = 0; k < targets.length; k++) {
      select.appendChild(_document.createElement('option')
        ..setAttribute('value', '$k')
        ..textContent = targets[k].label);
    }
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'goto',
      title: 'Ir para',
      hint: 'Escolha uma página, um indicador ou um título.',
      fields: [
        _dialogField('Ir para', select),
        _dialogField('Número da página', page),
        error,
      ],
      applyLabel: 'Ir para',
      onApply: () {
        final choice = int.tryParse(select.value);
        if (choice != null && choice < targets.length) {
          final caret = targets[choice].position;
          dispatch(SetSelectionAction(Selection(anchor: caret, focus: caret)));
          _scrollCaretIntoView();
          return true;
        }
        final number = int.tryParse(page.value);
        if (number == null || number < 1) {
          error.textContent = 'Informe um número de página válido.';
          return false;
        }
        if (!_goToPage(number)) {
          error.textContent =
              'O documento tem $_physicalPageCount página${_physicalPageCount == 1 ? '' : 's'}.';
          return false;
        }
        return true;
      },
    );
    page.focus();
  }

  /// Places the caret at the first paragraph of physical page [number].
  bool _goToPage(int number) {
    if (number > _physicalPageCount) return false;
    if (number == 1 || _documentView != TaleweaverDocumentView.paginated) {
      dispatch(const MoveDocumentBoundaryAction('start'));
      _scrollCaretIntoView();
      return number == 1;
    }
    for (final block in iterateLeafBlocksInDocumentOrder(editorState.state)) {
      final element = _documentHost.blockElement(block.id);
      final page = _pagination.pagePositionForElement(element)?.pageNumber;
      if (page != null && page >= number) {
        final caret = Position(blockId: block.id, offset: 0);
        dispatch(SetSelectionAction(Selection(anchor: caret, focus: caret)));
        element?.scrollIntoView(web.ScrollIntoViewOptions(block: 'start'));
        return true;
      }
    }
    return false;
  }

  String _blockText(Block block) {
    final buffer = StringBuffer();
    for (final item in block.inlineContent?.items ?? const <InlineItem>[]) {
      if (item is TextItem) buffer.write(item.text);
    }
    return buffer.toString().trim();
  }

  /// A standard modal dialog: heading, hint, fields and Cancel/Apply.
  /// [onApply] returns true to close.
  web.HTMLElement _showSimpleDialog({
    required String id,
    required String title,
    String? hint,
    required List<web.HTMLElement> fields,
    String applyLabel = 'OK',
    required bool Function() onApply,
    List<web.HTMLButtonElement> extraButtons = const [],
    String? className,
  }) {
    _closeDialog();
    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-$id-dialog-backdrop');
    final dialog = _element(
        'section', 'tw-editor__dialog${className == null ? '' : ' $className'}')
      ..setAttribute('role', 'dialog')
      ..setAttribute('aria-modal', 'true')
      ..setAttribute('aria-labelledby', 'tw-$id-dialog-title')
      ..setAttribute('data-testid', 'tw-$id-dialog');
    dialog.appendChild(_element('h2', null, title)..id = 'tw-$id-dialog-title');
    if (hint != null) dialog.appendChild(_element('p', null, hint));
    for (final field in fields) {
      dialog.appendChild(field);
    }
    final actions = _element('div', 'tw-editor__dialog-actions');
    final cancel = _dialogButton('Cancelar', secondary: true)
      ..setAttribute('data-testid', 'tw-$id-cancel');
    final apply = _dialogButton(applyLabel)
      ..setAttribute('data-testid', 'tw-$id-apply');
    void submit() {
      if (onApply()) {
        _closeDialog();
        focus();
      }
    }

    cancel.addEventListener(
        'click',
        ((web.Event _) {
          _closeDialog();
          focus();
        }).toJS);
    apply.addEventListener('click', ((web.Event _) => submit()).toJS);
    dialog.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          if (key.key == 'Escape') {
            key.preventDefault();
            _closeDialog();
            focus();
          } else if (key.key == 'Enter' &&
              key.target.isA<web.HTMLInputElement>() &&
              !const {'checkbox', 'radio', 'button'}
                  .contains((key.target as web.HTMLInputElement).type)) {
            key.preventDefault();
            submit();
          }
        }).toJS);
    backdrop.addEventListener(
        'pointerdown',
        ((web.Event event) {
          if (event.target == backdrop) _closeDialog();
        }).toJS);
    for (final button in extraButtons) {
      actions.appendChild(button);
    }
    actions
      ..appendChild(cancel)
      ..appendChild(apply);
    dialog.appendChild(actions);
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    return dialog;
  }

  void _closePopup() {
    final interaction = _wordInteractionStates[this];
    interaction?.popup?.remove();
    if (interaction != null) interaction.popup = null;
  }
}
