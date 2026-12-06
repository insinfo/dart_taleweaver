part of taleweaver_word_editor;

/// The character formatting "Copiar formatação" (Ctrl+Shift+C) holds, per
/// editor, until "Colar formatação" (Ctrl+Shift+V) applies it.
final Expando<Map<String, Object?>> _copiedCharacterFormats =
    Expando<Map<String, Object?>>('copiedCharacterFormat');

/// Character keys "Copiar / Colar formatação" carries (a link is content,
/// not formatting).
const List<String> _characterFormatKeys = [
  'bold',
  'italic',
  'underline',
  'strikethrough',
  'color',
  'backgroundColor',
  'highlight',
  'fontSize',
  'fontFamily',
  'textTransform',
  'verticalAlign',
  'smallCaps',
  'hidden',
  'letterSpacing',
];

/// Word's Ctrl+Shift+< / > size ladder (points).
const List<double> _fontSizeLadder = [
  8,
  9,
  10,
  11,
  12,
  14,
  16,
  18,
  20,
  22,
  24,
  26,
  28,
  36,
  48,
  72,
];

/// The next size on Word's ladder from [size] ([grow] up or down). Past 72
/// the ladder steps by 10; under 8 by 1 (never below 1).
double nextLadderFontSize(double size, {required bool grow}) {
  if (grow) {
    for (final step in _fontSizeLadder) {
      if (step > size) return step;
    }
    return ((size / 10).floor() + 1) * 10.0;
  }
  for (final step in _fontSizeLadder.reversed) {
    if (step < size) return step;
  }
  return size - 1 < 1 ? 1 : size - 1;
}

/// The Word case-change modes offered by the Aa menu.
const List<({String mode, String label})> _caseModes = [
  (mode: 'sentence', label: 'Primeira letra da frase em maiúscula.'),
  (mode: 'lower', label: 'minúsculas'),
  (mode: 'upper', label: 'MAIÚSCULAS'),
  (mode: 'title', label: 'Colocar Cada Palavra em Maiúscula'),
  (mode: 'toggle', label: 'aLTERNAR mAIÚSC./mINÚSC.'),
];

extension _TaleweaverEditorCharacterFormat on TaleweaverEditor {
  // ── Typing attrs ─────────────────────────────────────────────────────────

  /// The formatting the next typed text takes at a collapsed caret when it
  /// is not simply the run at the caret: the pending typing attrs (a format
  /// command at the caret), else an empty paragraph's mark (`markAttrs`).
  /// Null when the ribbon should read the document runs.
  Map<String, dynamic>? _pendingCharacterAttrs(EditorState state) {
    if (!isCollapsed(state.selection)) return null;
    final stored = state.storedAttrs;
    if (stored != null) return Map<String, dynamic>.of(stored);
    final block =
        resolveBlock(state.state, state.selection.focus.blockId)?.block;
    final content = block?.inlineContent;
    if (block == null || content == null || content.items.isNotEmpty) {
      return null;
    }
    final mark = block.markAttrs;
    return mark == null ? null : Map<String, dynamic>.of(mark);
  }

  // ── Ribbon ───────────────────────────────────────────────────────────────

  /// Fonte group additions: subscript, superscript and the Aa case menu.
  List<web.HTMLElement> _characterFormatCommands() => [
        _scriptCommand('subscript', 'Subscrito (Ctrl+=)', 'x', '2', 'sub'),
        _scriptCommand(
            'superscript', 'Sobrescrito (Ctrl+Shift+=)', 'x', '2', 'super'),
        _changeCaseSelect(),
      ];

  /// The Fonte dialog launcher (Ctrl+D).
  web.HTMLButtonElement _fontDialogLauncher() {
    final button =
        _commandCallback('font-dialog', 'Fonte… (Ctrl+D)', _openFontDialog);
    _setCommandGlyph(button, (glyph) {
      glyph.textContent = 'A…';
    });
    return button;
  }

  web.HTMLButtonElement _scriptCommand(
      String id, String label, String base, String script, String value) {
    final button = _commandCallback(
        id, label, () => dispatch(ToggleVerticalAlignAction(value)));
    _setCommandGlyph(button, (glyph) {
      glyph
        ..appendChild(_document.createTextNode(base))
        ..appendChild(_element(value == 'super' ? 'sup' : 'sub', null, script));
    });
    return button;
  }

  /// Replaces a command's icon-font glyph with a text glyph (x², x₂, A…).
  void _setCommandGlyph(
      web.HTMLButtonElement button, void Function(web.HTMLElement) build) {
    button.classList.add('tw-editor__command--glyph');
    final icon = button.querySelector('.tw-editor__icon');
    final glyph = _element('span', 'tw-editor__command-glyph')
      ..setAttribute('aria-hidden', 'true');
    build(glyph);
    if (icon != null) {
      button.replaceChild(glyph, icon);
    } else {
      button.insertBefore(glyph, button.firstChild);
    }
  }

  web.HTMLElement _changeCaseSelect() {
    final wrapper =
        _element('div', 'tw-editor__font-select tw-editor__font-select--case');
    final select = _document.createElement('select') as web.HTMLSelectElement
      ..className = 'tw-editor__case-select'
      ..title = 'Maiúsculas e minúsculas (Shift+F3)'
      ..setAttribute('aria-label', 'Maiúsculas e minúsculas')
      ..setAttribute('data-command', 'change-case')
      ..setAttribute('data-testid', 'tw-command-change-case');
    select.appendChild(_document.createElement('option')
      ..setAttribute('value', '')
      ..textContent = 'Aa');
    for (final entry in _caseModes) {
      select.appendChild(_document.createElement('option')
        ..setAttribute('value', entry.mode)
        ..textContent = entry.label);
    }
    select.addEventListener(
        'change',
        ((web.Event _) {
          final mode = select.value;
          select.value = '';
          if (mode.isEmpty || _mode != TaleweaverEditorMode.editor) return;
          _restoreRibbonSelection();
          dispatch(ChangeCaseAction(mode));
          focus();
        }).toJS);
    wrapper.appendChild(select);
    return wrapper;
  }

  /// Pressed / enabled state of the character-format chrome for [attrs].
  void _syncCharacterFormatChrome(Map<String, dynamic> attrs) {
    _setPressed('superscript', attrs['verticalAlign'] == 'super');
    _setPressed('subscript', attrs['verticalAlign'] == 'sub');
    final select = root.querySelector('[data-command="change-case"]');
    if (select != null && select.isA<web.HTMLSelectElement>()) {
      (select as web.HTMLSelectElement).disabled =
          _mode == TaleweaverEditorMode.viewer;
    }
  }

  // ── Keyboard ─────────────────────────────────────────────────────────────

  /// Word's character-format shortcuts, claimed in the capture phase before
  /// the document host's own key bindings (Ctrl+B / I / U stay there).
  void _installCharacterShortcuts() {
    root.addEventListener(
        'keydown',
        ((web.Event event) {
          if (event.isA<web.KeyboardEvent>()) {
            _onCharacterShortcut(event as web.KeyboardEvent);
          }
        }).toJS,
        true.toJS);
  }

  bool _isDocumentKeyTarget(web.EventTarget? target) {
    if (target == null || !target.isA<web.Node>()) return false;
    final node = target as web.Node;
    return documentSurface.contains(node) ||
        _headerSurface.contains(node) ||
        _footerSurface.contains(node);
  }

  void _onCharacterShortcut(web.KeyboardEvent key) {
    if (_destroyed || key.defaultPrevented || key.isComposing) return;
    if (_mode != TaleweaverEditorMode.editor) return;
    if (!_isDocumentKeyTarget(key.target)) return;
    final run = characterShortcutCommand(
      key: key.key,
      code: key.code,
      ctrl: key.ctrlKey || key.metaKey,
      shift: key.shiftKey,
      alt: key.altKey,
    );
    if (run == null) return;
    if (run == 'paste-format' && _copiedCharacterFormats[this] == null) {
      // Nothing copied: Ctrl+Shift+V keeps its paste-as-plain-text meaning.
      return;
    }
    key.preventDefault();
    key.stopPropagation();
    _runCharacterCommand(run);
  }

  /// Runs a character-format command by its shortcut id.
  void _runCharacterCommand(String command) {
    switch (command) {
      case 'superscript':
        dispatch(const ToggleVerticalAlignAction('super'));
      case 'subscript':
        dispatch(const ToggleVerticalAlignAction('sub'));
      case 'small-caps':
        dispatch(const ToggleStyleAction('smallCaps'));
      case 'hidden':
        dispatch(const ToggleStyleAction('hidden'));
      case 'all-caps':
        final on = _activeAttrs()['textTransform'] == 'uppercase';
        dispatch(SetTextTransformAction(on ? 'none' : 'uppercase'));
      case 'change-case':
        dispatch(const ChangeCaseAction('cycle'));
      case 'clear-character':
        dispatch(const ClearFormattingAction());
      case 'grow-font' || 'shrink-font':
        final current = _activeAttrs()['fontSize'];
        final size = current is num ? current.toDouble() : 12.0;
        dispatch(SetFontSizeAction(
            nextLadderFontSize(size, grow: command == 'grow-font')));
      case 'grow-font-1':
        _adjustFontSize(1);
      case 'shrink-font-1':
        _adjustFontSize(-1);
      case 'copy-format':
        final attrs = _activeAttrs();
        _copiedCharacterFormats[this] = {
          for (final key in _characterFormatKeys)
            if (attrs[key] != null) key: attrs[key],
        };
        _statusState.textContent = 'Formatação copiada.';
      case 'paste-format':
        final copied = _copiedCharacterFormats[this];
        if (copied == null) return;
        dispatch(SetCharacterFormatAction({
          for (final key in _characterFormatKeys) key: copied[key],
        }));
      case 'font-dialog':
        _openFontDialog();
    }
  }

  // ── Fonte dialog ─────────────────────────────────────────────────────────

  /// Word's Fonte dialog (Ctrl+D): font, style, size, colour, underline,
  /// effects and character spacing. Only the fields the user changes are
  /// applied, so mixed formatting elsewhere in the selection survives; the
  /// whole change is one undo step.
  void _openFontDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    _closeDialog();
    final selection = editorState.selection;
    final attrs = _activeAttrs();

    web.HTMLInputElement checkbox(String testId) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = 'checkbox'
          ..setAttribute('data-testid', testId);
    web.HTMLSelectElement select(
        String label, String testId, List<(String, String)> options) {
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

    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-font-dialog-backdrop');
    final dialog =
        _element('section', 'tw-editor__dialog tw-editor__font-dialog')
          ..setAttribute('role', 'dialog')
          ..setAttribute('aria-modal', 'true')
          ..setAttribute('aria-labelledby', 'tw-font-dialog-title')
          ..setAttribute('data-testid', 'tw-font-dialog');
    final heading = _element('h2', null, 'Fonte')..id = 'tw-font-dialog-title';

    // Font tab.
    final familyList = _element('datalist')..id = 'tw-font-dialog-families';
    for (final family in const [
      'Calibri',
      'Arial',
      'Cambria',
      'Courier New',
      'Georgia',
      'Times New Roman',
      'Verdana',
    ]) {
      familyList.appendChild(
          _document.createElement('option')..setAttribute('value', family));
    }
    final initialFamily =
        attrs['fontFamily'] is String ? attrs['fontFamily'] as String : '';
    final family = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..value = initialFamily
      ..placeholder = 'Calibri'
      ..setAttribute('list', 'tw-font-dialog-families')
      ..setAttribute('aria-label', 'Fonte')
      ..setAttribute('data-testid', 'tw-font-family');
    String styleOf(bool bold, bool italic) => bold && italic
        ? 'bold-italic'
        : bold
            ? 'bold'
            : italic
                ? 'italic'
                : 'regular';
    final initialStyle =
        styleOf(attrs['bold'] == true, attrs['italic'] == true);
    final fontStyle = select('Estilo da fonte', 'tw-font-style', const [
      ('regular', 'Normal'),
      ('italic', 'Itálico'),
      ('bold', 'Negrito'),
      ('bold-italic', 'Negrito Itálico'),
    ])
      ..value = initialStyle;
    final currentSize = attrs['fontSize'];
    final initialSize = currentSize is num ? _formatPoints(currentSize) : '';
    final size = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '1'
      ..max = '1638'
      ..step = '0.5'
      ..value = initialSize
      ..placeholder = '12'
      ..setAttribute('aria-label', 'Tamanho')
      ..setAttribute('data-testid', 'tw-font-size');
    final initialColor =
        attrs['color'] is String ? attrs['color'] as String : '';
    final colorAuto = checkbox('tw-font-color-auto')
      ..checked = initialColor.isEmpty;
    final color = _document.createElement('input') as web.HTMLInputElement
      ..type = 'color'
      ..value = _hexColorOr(initialColor, '#000000')
      ..setAttribute('aria-label', 'Cor da fonte')
      ..setAttribute('data-testid', 'tw-font-color');
    final initialUnderline = attrs['underline'] == true ? 'single' : 'none';
    final underline = select('Estilo de sublinhado', 'tw-font-underline',
        const [('none', '(nenhum)'), ('single', 'Simples')])
      ..value = initialUnderline;

    final effects = <String, web.HTMLInputElement>{
      'strikethrough': checkbox('tw-font-effect-strikethrough')
        ..checked = attrs['strikethrough'] == true,
      'superscript': checkbox('tw-font-effect-superscript')
        ..checked = attrs['verticalAlign'] == 'super',
      'subscript': checkbox('tw-font-effect-subscript')
        ..checked = attrs['verticalAlign'] == 'sub',
      'smallCaps': checkbox('tw-font-effect-small-caps')
        ..checked = attrs['smallCaps'] == true,
      'allCaps': checkbox('tw-font-effect-all-caps')
        ..checked = attrs['textTransform'] == 'uppercase',
      'hidden': checkbox('tw-font-effect-hidden')
        ..checked = attrs['hidden'] == true,
    };
    final initialEffects = {
      for (final entry in effects.entries) entry.key: entry.value.checked,
    };
    // Word keeps these pairs exclusive.
    void exclusive(String a, String b) {
      effects[a]!.addEventListener(
          'change',
          ((web.Event _) {
            if (effects[a]!.checked) effects[b]!.checked = false;
          }).toJS);
      effects[b]!.addEventListener(
          'change',
          ((web.Event _) {
            if (effects[b]!.checked) effects[a]!.checked = false;
          }).toJS);
    }

    exclusive('superscript', 'subscript');
    exclusive('smallCaps', 'allCaps');

    // Advanced tab.
    final spacingValue = attrs['letterSpacing'];
    final initialSpacing = spacingValue is num ? spacingValue.toDouble() : 0.0;
    final spacing = select('Espaçamento', 'tw-font-spacing', const [
      ('normal', 'Normal'),
      ('expanded', 'Expandido'),
      ('condensed', 'Condensado'),
    ])
      ..value = initialSpacing > 0
          ? 'expanded'
          : initialSpacing < 0
              ? 'condensed'
              : 'normal';
    final spacingBy = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '0'
      ..step = '0.1'
      ..value = initialSpacing == 0 ? '1' : _formatPoints(initialSpacing.abs())
      ..setAttribute('aria-label', 'Espaçamento por (pt)')
      ..setAttribute('data-testid', 'tw-font-spacing-by');

    final preview = _element('div', 'tw-editor__font-preview')
      ..setAttribute('data-testid', 'tw-font-preview')
      ..setAttribute('aria-hidden', 'true');
    final previewText = _element('span', null, 'Taleweaver AaBbCc');
    preview.appendChild(previewText);

    double readSpacing() {
      final by = double.tryParse(spacingBy.value.replaceAll(',', '.'));
      final amount = by == null || !by.isFinite ? 0.0 : by.abs();
      return switch (spacing.value) {
        'expanded' => amount,
        'condensed' => -amount,
        _ => 0.0,
      };
    }

    void refreshPreview() {
      final s = previewText.style;
      final name = family.value.trim();
      s.setProperty('font-family', name.isEmpty ? 'inherit' : name);
      final style = fontStyle.value;
      s.setProperty('font-weight', style.startsWith('bold') ? 'bold' : '');
      s.setProperty('font-style', style.endsWith('italic') ? 'italic' : '');
      final pt = double.tryParse(size.value.replaceAll(',', '.'));
      s.setProperty('font-size', pt == null ? '' : '${pt}px');
      s.setProperty('color', colorAuto.checked ? '' : color.value);
      final lines = [
        if (underline.value == 'single') 'underline',
        if (effects['strikethrough']!.checked) 'line-through',
      ];
      s.setProperty('text-decoration-line', lines.join(' '));
      s.setProperty(
          'vertical-align',
          effects['superscript']!.checked
              ? 'super'
              : effects['subscript']!.checked
                  ? 'sub'
                  : '');
      s.setProperty('font-variant-caps',
          effects['smallCaps']!.checked ? 'small-caps' : '');
      s.setProperty(
          'text-transform', effects['allCaps']!.checked ? 'uppercase' : '');
      s.setProperty('opacity', effects['hidden']!.checked ? '.45' : '');
      final ls = readSpacing();
      s.setProperty('letter-spacing', ls == 0 ? '' : '${ls}px');
    }

    // Tabs.
    final tabList = _element('div', 'tw-editor__dialog-tabs')
      ..setAttribute('role', 'tablist');
    final fontPanel = _element('div', 'tw-editor__dialog-panel')
      ..setAttribute('role', 'tabpanel')
      ..setAttribute('data-testid', 'tw-font-panel-font');
    final advancedPanel = _element('div', 'tw-editor__dialog-panel')
      ..setAttribute('role', 'tabpanel')
      ..setAttribute('data-testid', 'tw-font-panel-advanced')
      ..toggleAttribute('hidden', true);
    web.HTMLButtonElement tab(String label, String id) {
      final button = _document.createElement('button') as web.HTMLButtonElement
        ..type = 'button'
        ..className = 'tw-editor__dialog-tab'
        ..textContent = label
        ..setAttribute('role', 'tab')
        ..setAttribute('data-testid', id);
      return button;
    }

    final fontTab = tab('Fonte', 'tw-font-tab-font');
    final advancedTab = tab('Avançado', 'tw-font-tab-advanced');
    void selectTab(bool advanced) {
      fontPanel.toggleAttribute('hidden', advanced);
      advancedPanel.toggleAttribute('hidden', !advanced);
      fontTab.setAttribute('aria-selected', '${!advanced}');
      advancedTab.setAttribute('aria-selected', '$advanced');
    }

    fontTab.addEventListener('click', ((web.Event _) => selectTab(false)).toJS);
    advancedTab.addEventListener(
        'click', ((web.Event _) => selectTab(true)).toJS);
    selectTab(false);
    tabList
      ..appendChild(fontTab)
      ..appendChild(advancedTab);

    web.HTMLElement effect(String key, String label) =>
        _element('label', 'tw-editor__find-option')
          ..appendChild(effects[key]!)
          ..appendChild(_element('span', null, label));
    final colorRow = _element('div', 'tw-editor__font-color')
      ..appendChild(color)
      ..appendChild(_element('label', 'tw-editor__find-option')
        ..appendChild(colorAuto)
        ..appendChild(_element('span', null, 'Automática')));
    fontPanel
      ..appendChild(_element('div', 'tw-editor__font-dialog-grid')
        ..appendChild(_dialogField('Fonte', family))
        ..appendChild(_dialogField('Estilo da fonte', fontStyle))
        ..appendChild(_dialogField('Tamanho', size))
        ..appendChild(_dialogField('Cor da fonte', colorRow))
        ..appendChild(_dialogField('Estilo de sublinhado', underline)))
      ..appendChild(familyList)
      ..appendChild(_element('fieldset', 'tw-editor__font-effects')
        ..appendChild(_element('legend', null, 'Efeitos'))
        ..appendChild(effect('strikethrough', 'Tachado'))
        ..appendChild(effect('superscript', 'Sobrescrito'))
        ..appendChild(effect('subscript', 'Subscrito'))
        ..appendChild(effect('smallCaps', 'Versalete'))
        ..appendChild(effect('allCaps', 'Todas em maiúsculas'))
        ..appendChild(effect('hidden', 'Oculto')));
    advancedPanel.appendChild(_element('div', 'tw-editor__font-dialog-grid')
      ..appendChild(_dialogField('Espaçamento', spacing))
      ..appendChild(_dialogField('Por (pt)', spacingBy)));

    final validation = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    final actions = _element('div', 'tw-editor__dialog-actions');
    final cancel = _dialogButton('Cancelar', secondary: true)
      ..setAttribute('data-testid', 'tw-font-cancel');
    final apply = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-font-apply');

    void close() {
      _closeDialog();
      focus();
    }

    void submit() {
      final out = <String, Object?>{};
      final name = family.value.trim();
      if (name != initialFamily) out['fontFamily'] = name.isEmpty ? null : name;
      if (fontStyle.value != initialStyle) {
        out['bold'] = fontStyle.value.startsWith('bold') ? true : null;
        out['italic'] = fontStyle.value.endsWith('italic') ? true : null;
      }
      final sizeText = size.value.trim().replaceAll(',', '.');
      if (sizeText != initialSize) {
        final pt = double.tryParse(sizeText);
        if (sizeText.isNotEmpty &&
            (pt == null || !pt.isFinite || pt < 1 || pt > 1638)) {
          validation.textContent = 'Informe um tamanho entre 1 e 1638 pt.';
          size.focus();
          return;
        }
        out['fontSize'] = pt;
      }
      final nextColor = colorAuto.checked ? '' : color.value;
      if (nextColor.toLowerCase() != initialColor.toLowerCase() &&
          !(colorAuto.checked && initialColor.isEmpty)) {
        out['color'] = nextColor.isEmpty ? null : nextColor;
      }
      if (underline.value != initialUnderline) {
        out['underline'] = underline.value == 'single' ? true : null;
      }
      bool changed(String key) => effects[key]!.checked != initialEffects[key];
      if (changed('strikethrough')) {
        out['strikethrough'] = effects['strikethrough']!.checked ? true : null;
      }
      if (changed('superscript') || changed('subscript')) {
        out['verticalAlign'] = effects['superscript']!.checked
            ? 'super'
            : effects['subscript']!.checked
                ? 'sub'
                : null;
      }
      if (changed('smallCaps')) {
        out['smallCaps'] = effects['smallCaps']!.checked ? true : null;
      }
      if (changed('allCaps')) {
        out['textTransform'] = effects['allCaps']!.checked ? 'uppercase' : null;
      }
      if (changed('hidden')) {
        out['hidden'] = effects['hidden']!.checked ? true : null;
      }
      final nextSpacing = readSpacing();
      if (nextSpacing != initialSpacing) {
        out['letterSpacing'] = nextSpacing == 0 ? null : nextSpacing;
      }
      _closeDialog();
      if (out.isNotEmpty) {
        if (!selectionsEqual(editorState.selection, selection)) {
          dispatch(SetSelectionAction(selection));
        }
        dispatch(SetCharacterFormatAction(out));
      }
      focus();
    }

    for (final control in <web.HTMLElement>[
      family,
      fontStyle,
      size,
      colorAuto,
      color,
      underline,
      spacing,
      spacingBy,
      ...effects.values,
    ]) {
      control.addEventListener(
          'input', ((web.Event _) => refreshPreview()).toJS);
      control.addEventListener(
          'change', ((web.Event _) => refreshPreview()).toJS);
    }
    color.addEventListener(
        'input', ((web.Event _) => colorAuto.checked = false).toJS);
    dialog.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          if (key.key == 'Escape') {
            key.preventDefault();
            close();
          } else if (key.key == 'Enter' &&
              !(key.target != null &&
                  (key.target as web.Node).isA<web.HTMLButtonElement>())) {
            key.preventDefault();
            submit();
          }
        }).toJS);
    cancel.addEventListener('click', ((web.Event _) => close()).toJS);
    apply.addEventListener('click', ((web.Event _) => submit()).toJS);
    backdrop.addEventListener(
        'pointerdown',
        ((web.Event event) {
          if (event.target == backdrop) _closeDialog();
        }).toJS);
    actions
      ..appendChild(cancel)
      ..appendChild(apply);
    dialog
      ..appendChild(heading)
      ..appendChild(tabList)
      ..appendChild(fontPanel)
      ..appendChild(advancedPanel)
      ..appendChild(
          _element('p', 'tw-editor__font-preview-label', 'Visualização'))
      ..appendChild(preview)
      ..appendChild(validation)
      ..appendChild(actions);
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    refreshPreview();
    family.focus();
  }

  String _formatPoints(num value) {
    final v = value.toDouble();
    return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  }

  /// [css] as a `#rrggbb` colour-input value, or [fallback].
  String _hexColorOr(String css, String fallback) {
    final value = css.trim().toLowerCase();
    if (RegExp(r'^#[0-9a-f]{6}$').hasMatch(value)) return value;
    final short =
        RegExp(r'^#([0-9a-f])([0-9a-f])([0-9a-f])$').firstMatch(value);
    if (short != null) {
      return '#${short[1]}${short[1]}${short[2]}${short[2]}${short[3]}${short[3]}';
    }
    return fallback;
  }
}

/// The character-format command a Word keyboard shortcut runs, or null.
///
/// [ctrl] is Ctrl (or Cmd on macOS). Ids: `superscript` (Ctrl+Shift+=),
/// `subscript` (Ctrl+=), `small-caps` (Ctrl+Shift+K), `all-caps`
/// (Ctrl+Shift+A), `hidden` (Ctrl+Shift+H), `change-case` (Shift+F3),
/// `grow-font` / `shrink-font` (Ctrl+Shift+> / <), `grow-font-1` /
/// `shrink-font-1` (Ctrl+] / [), `clear-character` (Ctrl+Espaço),
/// `copy-format` / `paste-format` (Ctrl+Shift+C / V) and `font-dialog`
/// (Ctrl+D).
String? characterShortcutCommand({
  required String key,
  String code = '',
  bool ctrl = false,
  bool shift = false,
  bool alt = false,
}) {
  if (alt) return null;
  if (!ctrl) {
    return key == 'F3' && shift ? 'change-case' : null;
  }
  final lower = key.toLowerCase();
  final unidentified = key == 'Dead' || key == 'Unidentified';
  if (code == 'Equal') return shift ? 'superscript' : 'subscript';
  if (key == '=') return 'subscript';
  if (key == '+' && shift) return 'superscript';
  // Ctrl+Shift+Space stays the non-breaking space.
  if (!shift && (key == ' ' || code == 'Space')) return 'clear-character';
  if (key == '<' || (shift && key == ',')) return 'shrink-font';
  if (key == '>' || (shift && key == '.')) return 'grow-font';
  if (shift) {
    return switch (lower) {
      'k' => 'small-caps',
      'a' => 'all-caps',
      'h' => 'hidden',
      'c' => 'copy-format',
      'v' => 'paste-format',
      _ => null,
    };
  }
  if (key == '[' || (unidentified && code == 'BracketLeft')) {
    return 'shrink-font-1';
  }
  if (key == ']' || (unidentified && code == 'BracketRight')) {
    return 'grow-font-1';
  }
  if (lower == 'd') return 'font-dialog';
  return null;
}
