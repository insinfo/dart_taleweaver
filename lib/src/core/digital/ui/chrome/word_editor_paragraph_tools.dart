part of taleweaver_word_editor;

/// Browser-side state of the paragraph tools (shortcuts, format painter,
/// ribbon menus, the ¶ toggle and the style hover preview). Kept in an
/// [Expando] so the shell class only gains small lifecycle hooks.
final class _ParagraphToolsState {
  bool installed = false;
  FormatPainterSnapshot? painter;
  bool painterSticky = false;
  int painterClickedAt = 0;
  web.HTMLElement? menu;
  String? menuId;
  // Style hover preview: the previewed element and its original `style`.
  web.HTMLElement? previewElement;
  String? previewStyle;
  String? galleryFingerprint;
}

final Expando<_ParagraphToolsState> _paragraphToolsStates =
    Expando<_ParagraphToolsState>('taleweaverParagraphTools');

/// Public view options of the paragraph tools.
extension TaleweaverEditorFormattingMarks on TaleweaverEditor {
  /// Whether Word's formatting marks (¶, tab arrows) are shown.
  bool get showFormattingMarks => _documentHost.showFormattingMarks;

  /// Shows or hides the formatting marks ("Mostrar/ocultar ¶",
  /// Ctrl+Shift+8). Display-only: the document is not changed.
  void setShowFormattingMarks(bool value) {
    if (_destroyed) return;
    _documentHost.setShowFormattingMarks(value);
    _headerHost?.setShowFormattingMarks(value);
    _footerHost?.setShowFormattingMarks(value);
    root.classList.toggle('tw-editor--formatting-marks', value);
    _setPressed('formatting-marks', value);
  }

  /// Whether the format painter is armed (one use, or locked by a
  /// double-click until Esc).
  bool get formatPainterActive => _paragraphToolsStates[this]?.painter != null;
}

extension _TaleweaverParagraphTools on TaleweaverEditor {
  _ParagraphToolsState get _paragraphTools =>
      _paragraphToolsStates[this] ??= _ParagraphToolsState();

  /// Called once at mount (after the character shortcuts).
  void _installParagraphTools() {
    final tools = _paragraphTools;
    if (tools.installed) return;
    tools.installed = true;
    root.addEventListener(
        'keydown',
        ((web.Event event) {
          if (event.isA<web.KeyboardEvent>()) {
            _onParagraphShortcut(event as web.KeyboardEvent);
          }
        }).toJS,
        true.toJS);
    _documentHost.surface.addEventListener(
        'mouseup', ((web.Event _) => _onFormatPainterPointerUp()).toJS);
    root.addEventListener(
        'pointerdown',
        ((web.Event event) {
          final menu = _paragraphTools.menu;
          final target = event.target;
          if (menu == null || target == null || !target.isA<web.Node>()) {
            return;
          }
          final node = target as web.Node;
          final anchor = _commands[_paragraphTools.menuId ?? ''];
          if (menu.contains(node) || (anchor?.contains(node) ?? false)) return;
          _closeParagraphMenu();
        }).toJS,
        true.toJS);
  }

  // ── Keyboard ───────────────────────────────────────────────────────────

  void _onParagraphShortcut(web.KeyboardEvent key) {
    if (_destroyed || key.defaultPrevented || key.isComposing) return;
    final tools = _paragraphTools;
    if (key.key == 'Escape') {
      if (tools.menu != null) {
        key.preventDefault();
        key.stopPropagation();
        _closeParagraphMenu();
      } else if (tools.painter != null) {
        key.preventDefault();
        key.stopPropagation();
        _stopFormatPainter();
      }
      return;
    }
    final command = paragraphShortcutCommand(
      key: key.key,
      code: key.code,
      ctrl: key.ctrlKey || key.metaKey,
      shift: key.shiftKey,
      alt: key.altKey,
    );
    if (command == null) return;
    final target = key.target;
    if (target == null ||
        !target.isA<web.Node>() ||
        !_documentHost.surface.contains(target as web.Node)) {
      return;
    }
    if (command != 'formatting-marks' && _mode != TaleweaverEditorMode.editor) {
      return;
    }
    key.preventDefault();
    key.stopPropagation();
    _syncSelectionFromDom();
    _runParagraphCommand(command);
  }

  /// Runs a paragraph command by its id (shortcuts and menus).
  void _runParagraphCommand(String command) {
    final block = _focusBlock();
    final attrs = block?.attrs ?? const <String, dynamic>{};
    switch (command) {
      case 'align-start' || 'align-center' || 'align-end' || 'align-justify':
        final value = switch (command) {
          'align-center' => 'center',
          'align-end' => 'right',
          'align-justify' => 'justify',
          _ => 'left',
        };
        // Word: Ctrl+E / R / J toggle back to left.
        final current = attrs['textAlign'];
        dispatch(SetTextAlignAction(
            current == value && value != 'left' ? 'left' : value));
      case 'line-spacing-1':
        dispatch(const SetLineSpacingAction(1));
      case 'line-spacing-1.5':
        dispatch(const SetLineSpacingAction(1.5));
      case 'line-spacing-2':
        dispatch(const SetLineSpacingAction(2));
      case 'space-before':
        final before = attrs['marginBlockStart'];
        dispatch(SetParagraphSpacingAction(
            'before', before is num && before > 0 ? null : 12));
      case 'indent':
        dispatch(const IndentAction());
      case 'outdent':
        dispatch(const OutdentAction());
      case 'hanging-indent':
        dispatch(const AdjustHangingIndentAction());
      case 'hanging-outdent':
        dispatch(const AdjustHangingIndentAction(increase: false));
      case 'clear-paragraph':
        dispatch(SetParagraphAttrsAction(
            {for (final key in paragraphFormatKeys) key: null}));
      case 'apply-styles':
        _openApplyStylesDialog();
      case 'formatting-marks':
        setShowFormattingMarks(!showFormattingMarks);
      default:
        if (command.startsWith('style-')) {
          _applyNamedStyle(command.substring('style-'.length));
        }
    }
  }

  // ── Format painter ─────────────────────────────────────────────────────

  /// The ribbon button: a click arms the painter for one use, a second click
  /// within the double-click interval locks it until Esc; clicking an armed
  /// one-shot painter again disarms it.
  void _onFormatPainterClick() {
    final tools = _paragraphTools;
    final now = DateTime.now().millisecondsSinceEpoch;
    final doubleClick = now - tools.painterClickedAt < 450;
    tools.painterClickedAt = now;
    if (tools.painter != null) {
      if (doubleClick && !tools.painterSticky) {
        tools.painterSticky = true;
        _statusState.textContent =
            'Pincel de formatação bloqueado. Pressione Esc para sair.';
      } else {
        _stopFormatPainter();
      }
      return;
    }
    _startFormatPainter(sticky: false);
  }

  void _startFormatPainter({required bool sticky}) {
    final tools = _paragraphTools;
    tools.painter = captureFormat(editorState.state, editorState.selection);
    tools.painterSticky = sticky;
    root.classList.add('tw-editor--format-painter');
    _setPressed('format-painter', true);
    _statusState.textContent = sticky
        ? 'Pincel de formatação bloqueado. Pressione Esc para sair.'
        : 'Selecione o texto ou parágrafo que receberá a formatação.';
  }

  void _stopFormatPainter() {
    final tools = _paragraphTools;
    tools.painter = null;
    tools.painterSticky = false;
    root.classList.remove('tw-editor--format-painter');
    _setPressed('format-painter', false);
  }

  void _onFormatPainterPointerUp() {
    if (_destroyed || _paragraphTools.painter == null) return;
    if (_mode != TaleweaverEditorMode.editor) return;
    // After the browser settles the selection of this gesture.
    Timer.run(() {
      if (_destroyed || _paragraphTools.painter == null) return;
      _syncSelectionFromDom();
      _applyFormatPainter();
    });
  }

  /// Paints the captured formatting onto the current selection.
  void _applyFormatPainter() {
    final tools = _paragraphTools;
    final snapshot = tools.painter;
    if (snapshot == null) return;
    dispatch(
        applyFormatAction(snapshot, editorState.state, editorState.selection));
    if (!tools.painterSticky) _stopFormatPainter();
  }

  // ── Ribbon controls ────────────────────────────────────────────────────

  web.HTMLElement _formatPainterButton() {
    final button = _commandCallback(
        'format-painter', 'Pincel de formatação', _onFormatPainterClick);
    button.setAttribute('aria-pressed', 'false');
    return button;
  }

  web.HTMLElement _formattingMarksButton() {
    final button = _commandCallback(
        'formatting-marks',
        'Mostrar/ocultar ¶ (Ctrl+Shift+8)',
        () => setShowFormattingMarks(!showFormattingMarks))
      ..setAttribute('aria-pressed', 'false');
    final icon = button.querySelector('.tw-editor__icon');
    if (icon is web.HTMLElement) {
      icon
        ..textContent = '¶'
        ..classList.add('tw-editor__icon--text');
    }
    return button;
  }

  /// The paragraph group's extra row: line spacing, borders, multilevel
  /// list, ¶ and the Parágrafo dialog launcher.
  web.HTMLElement _paragraphToolsRow() =>
      _element('div', 'tw-editor__ribbon-row')
        ..appendChild(_paragraphMenuButton('line-spacing-menu',
            'Espaçamento de linha e parágrafo', _lineSpacingMenuItems))
        ..appendChild(_paragraphMenuButton(
            'multilevel-list', 'Lista de vários níveis', _multilevelMenuItems))
        ..appendChild(_paragraphMenuButton(
            'paragraph-borders', 'Bordas e sombreamento', _borderMenuItems))
        ..appendChild(_formattingMarksButton())
        ..appendChild(_commandCallback('paragraph-dialog',
            'Configurações de parágrafo', () => _openParagraphDialog()));

  web.HTMLButtonElement _paragraphMenuButton(
      String id, String label, List<web.HTMLElement> Function() items) {
    late final web.HTMLButtonElement button;
    button = _commandCallback(id, label, () {
      if (_paragraphTools.menuId == id) {
        _closeParagraphMenu();
      } else {
        _openParagraphMenu(id, button, items());
      }
    });
    button
      ..classList.add('tw-editor__command--menu')
      ..setAttribute('aria-haspopup', 'menu')
      ..setAttribute('aria-expanded', 'false');
    return button;
  }

  void _openParagraphMenu(
      String id, web.HTMLElement anchor, List<web.HTMLElement> items) {
    _closeParagraphMenu();
    final menu = _element('div', 'tw-editor__para-menu')
      ..setAttribute('role', 'menu')
      ..setAttribute('data-testid', 'tw-menu-$id');
    for (final item in items) {
      menu.appendChild(item);
    }
    final rect = anchor.getBoundingClientRect();
    menu.style
      ..setProperty('left', '${rect.left}px')
      ..setProperty('top', '${rect.bottom + 2}px');
    root.appendChild(menu);
    _paragraphTools
      ..menu = menu
      ..menuId = id;
    anchor.setAttribute('aria-expanded', 'true');
  }

  void _closeParagraphMenu() {
    final tools = _paragraphTools;
    final id = tools.menuId;
    tools.menu?.remove();
    tools.menu = null;
    tools.menuId = null;
    if (id != null) _commands[id]?.setAttribute('aria-expanded', 'false');
  }

  web.HTMLElement _paragraphMenuItem(
    String testId,
    String label,
    void Function() run, {
    bool checked = false,
    bool enabled = true,
    web.HTMLElement? preview,
  }) {
    final item = _document.createElement('button') as web.HTMLButtonElement
      ..type = 'button'
      ..className = 'tw-editor__para-menu-item'
      ..disabled = !enabled
      ..setAttribute('role', checked ? 'menuitemcheckbox' : 'menuitem')
      ..setAttribute('data-testid', testId);
    if (checked) item.setAttribute('aria-checked', 'true');
    item.appendChild(
        _element('span', 'tw-editor__para-menu-check', checked ? '✓' : ''));
    if (preview != null) item.appendChild(preview);
    item.appendChild(_element('span', 'tw-editor__para-menu-label', label));
    item.addEventListener(
        'pointerdown', ((web.Event event) => event.preventDefault()).toJS);
    item.addEventListener(
        'click',
        ((web.Event _) {
          _closeParagraphMenu();
          if (_mode != TaleweaverEditorMode.editor) return;
          _restoreRibbonSelection();
          run();
        }).toJS);
    return item;
  }

  web.HTMLElement _paragraphMenuSeparator() =>
      _element('div', 'tw-editor__para-menu-separator')
        ..setAttribute('role', 'separator');

  // ── Line spacing ───────────────────────────────────────────────────────

  List<web.HTMLElement> _lineSpacingMenuItems() {
    final block = _focusBlock();
    final attrs = block == null
        ? const <String, dynamic>{}
        : styledBlockAttrs(getNamedStyles(editorState.state), block);
    final line = attrs['lineHeight'];
    String label(double v) =>
        v.toStringAsFixed(v == v.roundToDouble() ? 1 : 2).replaceAll('.', ',');
    final before = attrs['marginBlockStart'];
    final after = attrs['marginBlockEnd'];
    final hasBefore = before is num && before > 0;
    final hasAfter = after is num && after > 0;
    return [
      for (final v in const [1.0, 1.15, 1.5, 2.0, 2.5, 3.0])
        _paragraphMenuItem('tw-line-spacing-${_numberId(v)}', label(v),
            () => dispatch(SetLineSpacingAction(v)),
            checked: line is num && (line - v).abs() < 0.001),
      _paragraphMenuSeparator(),
      _paragraphMenuItem('tw-line-spacing-options',
          'Opções de espaçamento de linha...', () => _openParagraphDialog()),
      _paragraphMenuSeparator(),
      _paragraphMenuItem(
          'tw-space-before',
          hasBefore
              ? 'Remover espaço antes do parágrafo'
              : 'Adicionar espaço antes do parágrafo',
          () => dispatch(
              SetParagraphSpacingAction('before', hasBefore ? 0 : 12))),
      _paragraphMenuItem(
          'tw-space-after',
          hasAfter
              ? 'Remover espaço depois do parágrafo'
              : 'Adicionar espaço depois do parágrafo',
          () =>
              dispatch(SetParagraphSpacingAction('after', hasAfter ? 0 : 12))),
    ];
  }

  String _numberId(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  // ── Borders and shading ────────────────────────────────────────────────

  List<web.HTMLElement> _borderMenuItems() {
    final block = _focusBlock();
    final current = paragraphBordersFromAttr(block?.attrs['paragraphBorders']);
    void setSides(Map<String, ParagraphBorderSide> sides) =>
        dispatch(SetParagraphAttrsAction(
            {'paragraphBorders': paragraphBordersToAttr(sides)}));
    web.HTMLElement side(String id, String label) => _paragraphMenuItem(
          'tw-border-$id',
          label,
          () {
            final next = Map<String, ParagraphBorderSide>.of(current);
            if (next.containsKey(id)) {
              next.remove(id);
            } else {
              next[id] = const ParagraphBorderSide(width: 0.75, space: 1);
            }
            setSides(next);
          },
          checked: current.containsKey(id),
        );
    web.HTMLElement shade(String id, String label, String? color) =>
        _paragraphMenuItem(
          'tw-shading-$id',
          label,
          () => dispatch(SetParagraphAttrsAction({'paragraphShading': color})),
          checked: block?.attrs['paragraphShading'] == color,
          preview: _element('span', 'tw-editor__para-menu-swatch')
            ..style.setProperty('background', color ?? 'transparent'),
        );
    return [
      side('bottom', 'Borda inferior'),
      side('top', 'Borda superior'),
      side('left', 'Borda esquerda'),
      side('right', 'Borda direita'),
      _paragraphMenuItem(
          'tw-border-all',
          'Bordas externas',
          () => setSides({
                for (final s in paragraphBorderSides)
                  s: const ParagraphBorderSide(width: 0.75, space: 1),
              }),
          checked: current.length == 4),
      _paragraphMenuItem(
          'tw-border-none', 'Sem borda', () => setSides(const {}),
          checked: current.isEmpty),
      _paragraphMenuSeparator(),
      shade('yellow', 'Sombreamento amarelo', '#fff2cc'),
      shade('gray', 'Sombreamento cinza', '#e7e6e6'),
      shade('blue', 'Sombreamento azul', '#deeaf6'),
      shade('none', 'Sem sombreamento', null),
    ];
  }

  // ── Multilevel lists ───────────────────────────────────────────────────

  List<web.HTMLElement> _multilevelMenuItems() {
    final block = _focusBlock();
    final inList = block?.type == 'list-item';
    return [
      for (final preset in multilevelListPresets)
        _paragraphMenuItem(
          'tw-multilevel-${preset.id}',
          preset.label,
          () => dispatch(ApplyMultilevelListAction(preset.levels)),
          preview: _element('span', 'tw-editor__multilevel-sample')
            ..appendChild(_element('span', null, preset.sample[0]))
            ..appendChild(_element('span', null, preset.sample[1]))
            ..appendChild(_element('span', null, preset.sample[2])),
        ),
      _paragraphMenuSeparator(),
      _paragraphMenuItem('tw-list-level-down', 'Aumentar nível (Tab)',
          () => dispatch(const ListIndentAction()),
          enabled: inList),
      _paragraphMenuItem('tw-list-level-up', 'Diminuir nível (Shift+Tab)',
          () => dispatch(const ListOutdentAction()),
          enabled: inList),
      _paragraphMenuSeparator(),
      _paragraphMenuItem('tw-continue-numbering', 'Continuar numeração',
          () => dispatch(const ContinueNumberingAction()),
          enabled: inList),
      _paragraphMenuItem('tw-restart-numbering', 'Reiniciar em 1',
          () => dispatch(const RestartNumberingAction()),
          enabled: inList),
      _paragraphMenuItem('tw-define-number-format',
          'Definir novo formato de número...', _openNumberFormatDialog,
          enabled: inList),
    ];
  }

  /// "Definir novo formato de número": the style, format text and start
  /// value of one level of the current list.
  void _openNumberFormatDialog() {
    if (_destroyed || _mode == TaleweaverEditorMode.viewer) return;
    final block = _focusBlock();
    if (block == null || block.type != 'list-item') return;
    final listId = block.attrs['listId'];
    final def = listId is String
        ? getListDefsForState(editorState.state)[listId]
        : null;
    final currentLevel = (block.attrs['listLevel'] as num?)?.toInt() ?? 0;
    _closeDialog();
    final selection = editorState.selection;

    web.HTMLSelectElement select(
        String testId, String label, List<(String, String)> options) {
      final element = _document.createElement('select') as web.HTMLSelectElement
        ..setAttribute('aria-label', label)
        ..setAttribute('data-testid', testId);
      for (final (value, text) in options) {
        element.appendChild(_document.createElement('option')
          ..setAttribute('value', value)
          ..textContent = text);
      }
      return element;
    }

    final level = select('tw-number-format-level', 'Nível', [
      for (var i = 0; i < 9; i++) ('$i', '${i + 1}'),
    ])
      ..value = '$currentLevel';
    final style = select('tw-number-format-style', 'Estilo de número', const [
      ('decimal', '1, 2, 3, ...'),
      ('decimal-leading-zero', '01, 02, 03, ...'),
      ('upper-roman', 'I, II, III, ...'),
      ('lower-roman', 'i, ii, iii, ...'),
      ('upper-alpha', 'A, B, C, ...'),
      ('lower-alpha', 'a, b, c, ...'),
      ('disc', '• (marcador)'),
      ('circle', '○ (marcador)'),
      ('square', '▪ (marcador)'),
    ]);
    final format = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..setAttribute('aria-label', 'Formato do número')
      ..setAttribute('data-testid', 'tw-number-format-text');
    final start = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '0'
      ..step = '1'
      ..setAttribute('aria-label', 'Iniciar em')
      ..setAttribute('data-testid', 'tw-number-format-start');
    final validation = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');

    void load() {
      final index = int.tryParse(level.value) ?? 0;
      final levels = def?.levels ?? const <ListLevelConfig>[];
      final config = index < levels.length ? levels[index] : null;
      final current = config?.style ?? 'decimal';
      if (style.querySelector('option[value="$current"]') == null) {
        style.appendChild(_document.createElement('option')
          ..setAttribute('value', current)
          ..textContent = current);
      }
      style.value = current;
      format.value = config?.text ?? '%${index + 1}.';
      start.value = '${config?.start ?? 1}';
    }

    level.addEventListener('change', ((web.Event _) => load()).toJS);
    load();

    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-number-format-backdrop');
    final dialog = _element('section', 'tw-editor__dialog')
      ..setAttribute('role', 'dialog')
      ..setAttribute('aria-modal', 'true')
      ..setAttribute('aria-labelledby', 'tw-number-format-title')
      ..setAttribute('data-testid', 'tw-number-format-dialog');
    final heading = _element('h2', null, 'Definir novo formato de número')
      ..id = 'tw-number-format-title';
    final grid = _element('div', 'tw-editor__font-dialog-grid')
      ..appendChild(_dialogField('Nível', level))
      ..appendChild(_dialogField('Estilo de número', style))
      ..appendChild(_dialogField('Formato do número (%n = nível n)', format))
      ..appendChild(_dialogField('Iniciar em', start));
    final cancel = _dialogButton('Cancelar', secondary: true)
      ..setAttribute('data-testid', 'tw-number-format-cancel');
    final ok = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-number-format-apply');
    void close() {
      _closeDialog();
      focus();
    }

    void submit() {
      final index = int.tryParse(level.value) ?? 0;
      final first = int.tryParse(start.value.trim());
      if (first == null || first < 0) {
        validation.textContent = 'Informe um número inicial válido.';
        start.focus();
        return;
      }
      final text = format.value.trim();
      final bullet = const {'disc', 'circle', 'square'}.contains(style.value);
      if (!bullet && text.isNotEmpty && !text.contains('%${index + 1}')) {
        validation.textContent =
            'O formato deve conter %${index + 1} (o número deste nível).';
        format.focus();
        return;
      }
      _closeDialog();
      if (!selectionsEqual(editorState.selection, selection)) {
        dispatch(SetSelectionAction(selection));
      }
      dispatch(SetListLevelFormatAction(
        index,
        ListLevelConfig(
          style: style.value,
          start: first,
          restart: 'after-break',
          text: bullet || text.isEmpty ? null : text,
        ),
      ));
      focus();
    }

    cancel.addEventListener('click', ((web.Event _) => close()).toJS);
    ok.addEventListener('click', ((web.Event _) => submit()).toJS);
    dialog.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          if (key.key == 'Escape') {
            key.preventDefault();
            close();
          } else if (key.key == 'Enter') {
            key.preventDefault();
            submit();
          }
        }).toJS);
    dialog
      ..appendChild(heading)
      ..appendChild(grid)
      ..appendChild(validation)
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(cancel)
        ..appendChild(ok));
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    style.focus();
  }

  // ── Chrome sync ────────────────────────────────────────────────────────

  /// Called at the end of `_syncChrome`.
  void _syncParagraphChrome(EditorState state) {
    _setPressed('formatting-marks', _documentHost.showFormattingMarks);
    _setPressed('format-painter', _paragraphTools.painter != null);
    _syncNamedStyleGallery(state);
  }
}
