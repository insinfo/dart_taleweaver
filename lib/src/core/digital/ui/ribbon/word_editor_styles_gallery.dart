part of taleweaver_word_editor;

/// The *Estilos* group: the quick styles gallery (with a live preview on
/// hover), the styles menu (create / modify / update to match / apply) and
/// the style dialogs. Styles live in the document (`state/named_styles.dart`)
/// so every command is an undoable document edit.
extension _TaleweaverStylesGallery on TaleweaverEditor {
  /// The group content: the semantic heading gallery of
  /// [TaleweaverEditorOptions.headingStyles] (Normal + headings, kept for
  /// compatibility) followed by the document's other quick styles and the
  /// styles menu.
  web.HTMLElement _namedStylesGallery() {
    final wrapper = _element('div', 'tw-editor__styles')
      ..setAttribute('data-testid', 'tw-styles');
    final gallery = _styleGallery();
    // Preview the heading buttons in their heading look.
    final buttons = gallery.querySelectorAll('[data-tw-style-level]');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i);
      if (button is! web.HTMLElement) continue;
      final level =
          int.tryParse(button.getAttribute('data-tw-style-level') ?? '') ?? 0;
      final id = level == 0 ? normalStyleId : headingStyleId(level);
      button.setAttribute('data-tw-named-style', id);
      _bindStylePreview(button, id);
    }
    final named = _element(
        'div', 'tw-editor__style-gallery tw-editor__style-gallery--named')
      ..setAttribute('data-testid', 'tw-named-style-gallery');
    wrapper
      ..appendChild(gallery)
      ..appendChild(named)
      ..appendChild(_paragraphMenuButton(
          'styles-menu', 'Mais estilos e opções', _stylesMenuItems));
    // Filled by [_syncNamedStyleGallery] once the document host exists.
    _paragraphTools.galleryFingerprint = null;
    return wrapper;
  }

  /// The quick styles that are not already in the heading gallery.
  List<NamedStyle> _galleryStyles(State state) => [
        for (final style in getNamedStyles(state).values)
          if (style.quickStyle &&
              style.id != normalStyleId &&
              headingLevelOfStyleId(style.id) == null)
            style,
      ];

  String _galleryFingerprint(State state) => jsonEncode({
        for (final e in storedNamedStyles(state.doc).entries)
          e.key: e.value.toJson(),
      });

  void _fillNamedStyleGallery(web.HTMLElement gallery, State state) {
    while (gallery.firstChild != null) {
      gallery.removeChild(gallery.firstChild!);
    }
    for (final style in _galleryStyles(state)) {
      final button = _document.createElement('button') as web.HTMLButtonElement
        ..className = 'tw-editor__style tw-editor__style--named'
        ..type = 'button'
        ..title = '${style.name}${style.isCharacter ? ' (caractere)' : ''}'
        ..setAttribute('data-testid', 'tw-named-style-${style.id}')
        ..setAttribute('data-tw-named-style', style.id)
        ..setAttribute('aria-pressed', 'false');
      final label = _element('strong', null, style.name);
      label.setAttribute(
          'style', _stylePreviewCss(state, style.id, maxFontSize: 16));
      button
        ..appendChild(label)
        ..appendChild(_element(
            'small', null, style.isCharacter ? 'Caractere' : 'Parágrafo'));
      button.addEventListener(
          'pointerdown', ((web.Event e) => e.preventDefault()).toJS);
      button.addEventListener(
          'click',
          ((web.Event _) {
            if (_mode != TaleweaverEditorMode.editor) return;
            _restoreRibbonSelection();
            _applyNamedStyle(style.id);
          }).toJS);
      button.addEventListener(
          'contextmenu',
          ((web.Event e) {
            if (_mode != TaleweaverEditorMode.editor) return;
            e.preventDefault();
            _openStyleDialog(editing: style.id);
          }).toJS);
      _bindStylePreview(button, style.id);
      gallery.appendChild(button);
    }
    _paragraphTools.galleryFingerprint = _galleryFingerprint(state);
  }

  /// Applies paragraph or character style [id] to the selection.
  void _applyNamedStyle(String id) {
    _endStylePreview();
    if (getNamedStyle(editorState.state, id) == null) return;
    dispatch(ApplyNamedStyleAction(id));
  }

  /// Rebuilds the gallery when the style table changed and marks the
  /// selection's styles.
  void _syncNamedStyleGallery(EditorState state) {
    final named = root.querySelector('[data-testid="tw-named-style-gallery"]');
    if (named is web.HTMLElement &&
        _paragraphTools.galleryFingerprint !=
            _galleryFingerprint(state.state)) {
      _fillNamedStyleGallery(named, state.state);
    }
    final block = _focusBlock(state);
    final paragraphStyle = block == null || block.inlineContent == null
        ? null
        : paragraphStyleIdOf(block);
    final charStyle = _activeAttrs(state)[characterStyleAttr];
    final buttons = root.querySelectorAll('[data-tw-named-style]');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i);
      if (button is! web.HTMLElement) continue;
      final id = button.getAttribute('data-tw-named-style');
      final pressed = id != null && (id == paragraphStyle || id == charStyle);
      button.setAttribute('aria-pressed', '$pressed');
    }
  }

  // ── Live preview ────────────────────────────────────────────────────────

  void _bindStylePreview(web.HTMLElement button, String id) {
    button.addEventListener(
        'pointerenter', ((web.Event _) => _beginStylePreview(id)).toJS);
    button.addEventListener(
        'pointerleave', ((web.Event _) => _endStylePreview()).toJS);
    button.addEventListener(
        'focus', ((web.Event _) => _beginStylePreview(id)).toJS);
    button.addEventListener('blur', ((web.Event _) => _endStylePreview()).toJS);
  }

  /// Word's gallery live preview: the paragraph at the caret is shown in
  /// style [id] (display-only inline CSS on its element; the document is not
  /// changed) until the pointer leaves the button.
  void _beginStylePreview(String id) {
    if (_destroyed || _mode != TaleweaverEditorMode.editor) return;
    _endStylePreview();
    final block = _focusBlock();
    if (block == null || block.inlineContent == null) return;
    final element = _documentHost.blockElement(block.id);
    if (element == null) return;
    final tools = _paragraphTools;
    tools.previewElement = element;
    tools.previewStyle = element.getAttribute('style');
    final css = _stylePreviewCss(editorState.state, id);
    final base = tools.previewStyle ?? '';
    element.setAttribute(
        'style', base.isEmpty ? css : '${base.trimRight()}; $css');
    element.setAttribute('data-tw-style-preview', id);
  }

  void _endStylePreview() {
    final tools = _paragraphTools;
    final element = tools.previewElement;
    if (element == null) return;
    tools.previewElement = null;
    if (element.getAttribute('data-tw-style-preview') != null) {
      final original = tools.previewStyle;
      if (original == null) {
        element.removeAttribute('style');
      } else {
        element.setAttribute('style', original);
      }
      element.removeAttribute('data-tw-style-preview');
    }
    tools.previewStyle = null;
  }

  /// Inline CSS rendering style [id] (gallery labels, hover preview).
  String _stylePreviewCss(State state, String id, {double? maxFontSize}) {
    final resolved = resolvedNamedStyleAttrs(getNamedStyles(state), id);
    final run = resolved.run;
    final paragraph = resolved.paragraph;
    final out = <String>[];
    final size = run['fontSize'];
    if (size is num && size > 0) {
      final px = maxFontSize == null ? size : math.min(size, maxFontSize);
      out.add('font-size: ${px}px');
    }
    if (run['bold'] == true) out.add('font-weight: 700');
    if (run['italic'] == true) out.add('font-style: italic');
    final lines = [
      if (run['underline'] == true) 'underline',
      if (run['strikethrough'] == true) 'line-through',
    ];
    if (lines.isNotEmpty) out.add('text-decoration-line: ${lines.join(' ')}');
    final color = run['color'];
    if (color is String && color.isNotEmpty) out.add('color: $color');
    final family = run['fontFamily'];
    if (family is String && family.isNotEmpty) {
      out.add("font-family: '${family.replaceAll("'", '')}'");
    }
    if (run['textTransform'] == 'uppercase') {
      out.add('text-transform: uppercase');
    }
    if (run['smallCaps'] == true) out.add('font-variant-caps: small-caps');
    final letter = run['letterSpacing'];
    if (letter is num && letter != 0) out.add('letter-spacing: ${letter}px');
    if (maxFontSize == null) {
      final align = switch (paragraph['textAlign']) {
        'center' => 'center',
        'right' || 'end' => 'right',
        'justify' => 'justify',
        'left' || 'start' => 'left',
        _ => null,
      };
      if (align != null) out.add('text-align: $align');
    }
    return out.join('; ');
  }

  // ── Styles menu ─────────────────────────────────────────────────────────

  List<web.HTMLElement> _stylesMenuItems() {
    final block = _focusBlock();
    final current = block == null || block.inlineContent == null
        ? normalStyleId
        : paragraphStyleIdOf(block);
    final currentName =
        getNamedStyle(editorState.state, current)?.name ?? current;
    return [
      _paragraphMenuItem(
          'tw-style-create', 'Criar um estilo...', () => _openStyleDialog()),
      _paragraphMenuItem('tw-style-modify', 'Modificar "$currentName"...',
          () => _openStyleDialog(editing: current)),
      _paragraphMenuItem(
          'tw-style-update',
          'Atualizar "$currentName" para corresponder à seleção',
          () => dispatch(UpdateNamedStyleFromSelectionAction(current))),
      _paragraphMenuSeparator(),
      _paragraphMenuItem('tw-style-apply-dialog',
          'Aplicar estilos... (Ctrl+Shift+S)', _openApplyStylesDialog),
      _paragraphMenuItem('tw-style-clear', 'Limpar formatação',
          () => _applyNamedStyle(normalStyleId)),
    ];
  }

  // ── Aplicar estilos (Ctrl+Shift+S) ──────────────────────────────────────

  /// Word's "Aplicar Estilos": type or pick a style name; a new name creates
  /// a paragraph style from the selection's formatting.
  void _openApplyStylesDialog() {
    if (_destroyed || _mode == TaleweaverEditorMode.viewer) return;
    _closeDialog();
    final selection = editorState.selection;
    final styles = getNamedStyles(editorState.state);
    final block = _focusBlock();
    final current = block == null || block.inlineContent == null
        ? normalStyleId
        : paragraphStyleIdOf(block);

    final list = _element('datalist')..id = 'tw-apply-style-names';
    for (final style in styles.values) {
      list.appendChild(
          _document.createElement('option')..setAttribute('value', style.name));
    }
    final name = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..value = styles[current]?.name ?? current
      ..setAttribute('list', 'tw-apply-style-names')
      ..setAttribute('aria-label', 'Nome do estilo')
      ..setAttribute('data-testid', 'tw-apply-style-name');
    final validation = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');

    NamedStyle? find(String text) {
      final wanted = text.trim().toLowerCase();
      for (final style in styles.values) {
        if (style.name.toLowerCase() == wanted ||
            style.id.toLowerCase() == wanted) {
          return style;
        }
      }
      return null;
    }

    void restore() {
      if (!selectionsEqual(editorState.selection, selection)) {
        dispatch(SetSelectionAction(selection));
      }
    }

    void close() {
      _closeDialog();
      focus();
    }

    void apply() {
      final text = name.value.trim();
      if (text.isEmpty) {
        validation.textContent = 'Informe o nome de um estilo.';
        name.focus();
        return;
      }
      _closeDialog();
      restore();
      final style = find(text);
      if (style != null) {
        _applyNamedStyle(style.id);
      } else {
        // Word: a new name defines a style by example.
        final format = selectionFormatting(editorState.state, selection);
        dispatch(DefineNamedStyleAction(
          NamedStyle(
            id: uniqueNamedStyleId(styles, text),
            name: text,
            basedOn: current,
            next: normalStyleId,
            paragraphAttrs: format.paragraph,
            runAttrs: format.run,
          ),
          applyToSelection: true,
        ));
      }
      focus();
    }

    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-apply-style-backdrop');
    final dialog = _element('section', 'tw-editor__dialog')
      ..setAttribute('role', 'dialog')
      ..setAttribute('aria-modal', 'true')
      ..setAttribute('aria-labelledby', 'tw-apply-style-title')
      ..setAttribute('data-testid', 'tw-apply-style-dialog');
    final heading = _element('h2', null, 'Aplicar estilos')
      ..id = 'tw-apply-style-title';
    final modify = _dialogButton('Modificar...', secondary: true)
      ..setAttribute('data-testid', 'tw-apply-style-modify');
    final create = _dialogButton('Novo...', secondary: true)
      ..setAttribute('data-testid', 'tw-apply-style-new');
    final ok = _dialogButton('Aplicar')
      ..setAttribute('data-testid', 'tw-apply-style-apply');
    modify.addEventListener(
        'click',
        ((web.Event _) {
          final style = find(name.value) ?? styles[current];
          _closeDialog();
          restore();
          _openStyleDialog(editing: style?.id ?? current);
        }).toJS);
    create.addEventListener(
        'click',
        ((web.Event _) {
          _closeDialog();
          restore();
          _openStyleDialog();
        }).toJS);
    ok.addEventListener('click', ((web.Event _) => apply()).toJS);
    dialog.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          if (key.key == 'Escape') {
            key.preventDefault();
            close();
          } else if (key.key == 'Enter' && key.target == name) {
            key.preventDefault();
            apply();
          }
        }).toJS);
    backdrop.addEventListener(
        'pointerdown',
        ((web.Event event) {
          if (event.target == backdrop) _closeDialog();
        }).toJS);
    dialog
      ..appendChild(heading)
      ..appendChild(_dialogField('Nome do estilo', name))
      ..appendChild(list)
      ..appendChild(validation)
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(modify)
        ..appendChild(create)
        ..appendChild(ok));
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    name
      ..focus()
      ..select();
  }

  // ── Criar / Modificar estilo ────────────────────────────────────────────

  /// "Criar estilo" (no [editing]) or "Modificar estilo" ([editing] id):
  /// name, type, *baseado em*, *estilo do parágrafo seguinte*, font and
  /// paragraph formatting. Modifying keeps every attr the dialog does not
  /// show; a new style is applied to the selection.
  void _openStyleDialog({String? editing}) {
    if (_destroyed || _mode == TaleweaverEditorMode.viewer) return;
    _closeDialog();
    final state = editorState.state;
    final selection = editorState.selection;
    final styles = getNamedStyles(state);
    final existing = editing == null ? null : styles[editing];
    if (editing != null && existing == null) return;
    final block = _focusBlock();
    final current = block == null || block.inlineContent == null
        ? normalStyleId
        : paragraphStyleIdOf(block);
    // A new style starts from the selection's formatting (Word: "por
    // exemplo"), based on the current paragraph style.
    final example = existing == null
        ? selectionFormatting(state, selection)
        : (paragraph: <String, dynamic>{}, run: <String, dynamic>{});
    final paragraph = <String, dynamic>{
      ...?existing?.paragraphAttrs,
      ...example.paragraph,
    };
    final run = <String, dynamic>{...?existing?.runAttrs, ...example.run};
    final creating = existing == null;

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

    web.HTMLInputElement input(String testId, String label, String value,
            {String type = 'text'}) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = type
          ..value = value
          ..setAttribute('aria-label', label)
          ..setAttribute('data-testid', testId);

    web.HTMLInputElement checkbox(String testId, bool checked) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = 'checkbox'
          ..checked = checked
          ..setAttribute('data-testid', testId);

    String num0(Object? v) => v is num ? _formatPoints(v) : '';

    final name = input('tw-style-name', 'Nome', existing?.name ?? 'Estilo1');
    final type = select('tw-style-type', 'Tipo de estilo', const [
      ('paragraph', 'Parágrafo'),
      ('character', 'Caractere'),
    ])
      ..value = existing?.type.name ?? 'paragraph'
      ..disabled = !creating;
    final paragraphStyles = [
      for (final s in styles.values)
        if (s.isParagraph && s.id != existing?.id) s,
    ];
    final characterStyles = [
      for (final s in styles.values)
        if (s.isCharacter && s.id != existing?.id) s,
    ];
    final basedOn = select('tw-style-based-on', 'Estilo baseado em', const []);
    void fillBasedOn() {
      while (basedOn.firstChild != null) {
        basedOn.removeChild(basedOn.firstChild!);
      }
      basedOn.appendChild(_document.createElement('option')
        ..setAttribute('value', '')
        ..textContent = '(sem estilo)');
      final pool =
          type.value == 'character' ? characterStyles : paragraphStyles;
      for (final s in pool) {
        basedOn.appendChild(_document.createElement('option')
          ..setAttribute('value', s.id)
          ..textContent = s.name);
      }
    }

    fillBasedOn();
    basedOn.value = existing?.basedOn ??
        (creating && type.value == 'paragraph' ? current : '');
    final next = select('tw-style-next', 'Estilo do parágrafo seguinte', [
      ('', '(o mesmo estilo)'),
      for (final s in styles.values)
        if (s.isParagraph) (s.id, s.name),
    ])
      ..value = existing?.next ?? (creating ? normalStyleId : '');
    final font = input('tw-style-font', 'Fonte',
        run['fontFamily'] is String ? run['fontFamily'] as String : '')
      ..placeholder = '(herdada)';
    // The field speaks points; the model `fontSize` is px
    // (font_size_units.dart).
    final initialSizePt = fontSizeAttrToPt(run['fontSize']);
    final initialSizeText =
        initialSizePt == null ? '' : formatFontSizePt(initialSizePt);
    final size =
        input('tw-style-size', 'Tamanho (pt)', initialSizeText, type: 'number')
          ..placeholder = '(herdado)';
    final bold = checkbox('tw-style-bold', run['bold'] == true);
    final italic = checkbox('tw-style-italic', run['italic'] == true);
    final underline = checkbox('tw-style-underline', run['underline'] == true);
    final colorValue = run['color'];
    final color = input('tw-style-color', 'Cor da fonte',
        _hexColorOr(colorValue is String ? colorValue : '', '#202124'),
        type: 'color');
    final colorAuto = checkbox('tw-style-color-auto', colorValue == null);
    color.addEventListener(
        'input', ((web.Event _) => colorAuto.checked = false).toJS);
    final align = select('tw-style-align', 'Alinhamento', const [
      ('', '(herdado)'),
      ('left', 'Esquerda'),
      ('center', 'Centralizado'),
      ('right', 'Direita'),
      ('justify', 'Justificado'),
    ])
      ..value = switch (paragraph['textAlign']) {
        'start' || 'left' => 'left',
        'end' || 'right' => 'right',
        'center' => 'center',
        'justify' => 'justify',
        _ => '',
      };
    final spaceBefore = input('tw-style-space-before', 'Espaço antes (pt)',
        num0(paragraph['marginBlockStart']),
        type: 'number');
    final spaceAfter = input('tw-style-space-after', 'Espaço depois (pt)',
        num0(paragraph['marginBlockEnd']),
        type: 'number');
    final lineHeight = paragraph['lineHeight'];
    final line = input('tw-style-line', 'Entre linhas (múltiplos)',
        lineHeight is num ? _formatPoints(lineHeight) : '');
    final indentLeft = input('tw-style-indent', 'Recuo à esquerda (pt)',
        num0(paragraph['marginInlineStart']),
        type: 'number');
    final keepNext =
        checkbox('tw-style-keep-next', paragraph['keepWithNext'] == true);
    final quick = checkbox('tw-style-quick', existing?.quickStyle ?? true);

    final preview = _element('div', 'tw-editor__font-preview')
      ..setAttribute('data-testid', 'tw-style-preview')
      ..setAttribute('aria-hidden', 'true');
    final previewText = _element('span', null, 'Taleweaver AaBbCc');
    preview.appendChild(previewText);
    void refreshPreview() {
      final s = previewText.style;
      s.setProperty('font-family', font.value.trim());
      final pt = _parseNumber(size.value);
      s.setProperty('font-size', pt == null ? '' : '${math.min(pt, 24)}pt');
      s.setProperty('font-weight', bold.checked ? '700' : '');
      s.setProperty('font-style', italic.checked ? 'italic' : '');
      s.setProperty(
          'text-decoration-line', underline.checked ? 'underline' : '');
      s.setProperty('color', colorAuto.checked ? '' : color.value);
      final isParagraph = type.value == 'paragraph';
      for (final element in <web.HTMLElement>[
        align,
        spaceBefore,
        spaceAfter,
        line,
        indentLeft,
        keepNext,
        next,
      ]) {
        if (element.isA<web.HTMLInputElement>()) {
          (element as web.HTMLInputElement).disabled = !isParagraph;
        } else if (element.isA<web.HTMLSelectElement>()) {
          (element as web.HTMLSelectElement).disabled = !isParagraph;
        }
      }
    }

    type.addEventListener(
        'change',
        ((web.Event _) {
          fillBasedOn();
          refreshPreview();
        }).toJS);

    final validation = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');

    void close() {
      _closeDialog();
      focus();
    }

    void submit() {
      final title = name.value.trim();
      if (title.isEmpty) {
        validation.textContent = 'Informe o nome do estilo.';
        name.focus();
        return;
      }
      final clash = styles.values.any((s) =>
          s.id != existing?.id && s.name.toLowerCase() == title.toLowerCase());
      if (clash) {
        validation.textContent = 'Já existe um estilo com esse nome.';
        name.focus();
        return;
      }
      final outRun = Map<String, dynamic>.of(run);
      void put(Map<String, dynamic> into, String key, Object? value) {
        if (value == null) {
          into.remove(key);
        } else {
          into[key] = value;
        }
      }

      put(outRun, 'fontFamily',
          font.value.trim().isEmpty ? null : font.value.trim());
      final pt = _parseNumber(size.value);
      if (size.value.trim().isNotEmpty && (pt == null || pt < 1 || pt > 1638)) {
        validation.textContent = 'Informe um tamanho entre 1 e 1638 pt.';
        size.focus();
        return;
      }
      // An untouched field keeps the stored px exactly (no pt round trip).
      if (size.value.trim() != initialSizeText) {
        put(outRun, 'fontSize', pt == null ? null : fontSizePtToPx(pt));
      }
      put(outRun, 'bold', bold.checked ? true : null);
      put(outRun, 'italic', italic.checked ? true : null);
      put(outRun, 'underline', underline.checked ? true : null);
      put(outRun, 'color', colorAuto.checked ? null : color.value);

      final outParagraph = Map<String, dynamic>.of(paragraph);
      final isParagraph = type.value == 'paragraph';
      if (isParagraph) {
        put(outParagraph, 'textAlign',
            align.value.isEmpty ? null : align.value);
        double? readPt(web.HTMLInputElement field) =>
            field.value.trim().isEmpty ? null : _parseNumber(field.value);
        put(outParagraph, 'marginBlockStart', readPt(spaceBefore));
        put(outParagraph, 'marginBlockEnd', readPt(spaceAfter));
        put(outParagraph, 'marginInlineStart', readPt(indentLeft));
        final multiple = readPt(line);
        if (line.value.trim().isNotEmpty &&
            (multiple == null || multiple <= 0 || multiple >= 4)) {
          validation.textContent = 'Informe um múltiplo entre 0,06 e 3,99.';
          line.focus();
          return;
        }
        if (line.value.trim().isNotEmpty || lineHeight is num) {
          put(outParagraph, 'lineHeight', multiple);
        }
        put(outParagraph, 'keepWithNext', keepNext.checked ? true : null);
      } else {
        outParagraph.clear();
      }
      final style = NamedStyle(
        id: existing?.id ?? uniqueNamedStyleId(styles, title),
        name: title,
        type: isParagraph ? NamedStyleType.paragraph : NamedStyleType.character,
        basedOn: basedOn.value.isEmpty ? null : basedOn.value,
        next: !isParagraph || next.value.isEmpty ? null : next.value,
        paragraphAttrs: outParagraph,
        runAttrs: outRun,
        headingLevel: existing?.headingLevel,
        builtin: existing?.builtin ?? false,
        quickStyle: quick.checked,
      );
      _closeDialog();
      if (!selectionsEqual(editorState.selection, selection)) {
        dispatch(SetSelectionAction(selection));
      }
      dispatch(DefineNamedStyleAction(style, applyToSelection: creating));
      focus();
    }

    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-style-dialog-backdrop');
    final dialog =
        _element('section', 'tw-editor__dialog tw-editor__style-dialog')
          ..setAttribute('role', 'dialog')
          ..setAttribute('aria-modal', 'true')
          ..setAttribute('aria-labelledby', 'tw-style-dialog-title')
          ..setAttribute('data-testid', 'tw-style-dialog');
    final heading = _element(
        'h2',
        null,
        creating
            ? 'Criar novo estilo a partir da formatação'
            : 'Modificar estilo')
      ..id = 'tw-style-dialog-title';
    web.HTMLElement option(web.HTMLInputElement box, String label) =>
        _element('label', 'tw-editor__find-option')
          ..appendChild(box)
          ..appendChild(_element('span', null, label));
    final properties = _element('fieldset', 'tw-editor__para-fieldset')
      ..appendChild(_element('legend', null, 'Propriedades'))
      ..appendChild(_element('div', 'tw-editor__font-dialog-grid')
        ..appendChild(_dialogField('Nome', name))
        ..appendChild(_dialogField('Tipo de estilo', type))
        ..appendChild(_dialogField('Estilo baseado em', basedOn))
        ..appendChild(_dialogField('Estilo do parágrafo seguinte', next)));
    final formatting = _element('fieldset', 'tw-editor__para-fieldset')
      ..appendChild(_element('legend', null, 'Formatação'))
      ..appendChild(_element('div', 'tw-editor__font-dialog-grid')
        ..appendChild(_dialogField('Fonte', font))
        ..appendChild(_dialogField('Tamanho (pt)', size))
        ..appendChild(_dialogField(
            'Cor da fonte',
            _element('div', 'tw-editor__font-color')
              ..appendChild(color)
              ..appendChild(option(colorAuto, 'Automática'))))
        ..appendChild(_dialogField('Alinhamento', align))
        ..appendChild(_dialogField('Espaço antes (pt)', spaceBefore))
        ..appendChild(_dialogField('Espaço depois (pt)', spaceAfter))
        ..appendChild(_dialogField('Entre linhas (múltiplos)', line))
        ..appendChild(_dialogField('Recuo à esquerda (pt)', indentLeft)))
      ..appendChild(_element('div', 'tw-editor__style-dialog-toggles')
        ..appendChild(option(bold, 'Negrito'))
        ..appendChild(option(italic, 'Itálico'))
        ..appendChild(option(underline, 'Sublinhado'))
        ..appendChild(option(keepNext, 'Manter com o próximo'))
        ..appendChild(option(quick, 'Adicionar à galeria de Estilos')));
    final cancel = _dialogButton('Cancelar', secondary: true)
      ..setAttribute('data-testid', 'tw-style-cancel');
    final ok = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-style-apply');
    cancel.addEventListener('click', ((web.Event _) => close()).toJS);
    ok.addEventListener('click', ((web.Event _) => submit()).toJS);
    for (final control in <web.HTMLElement>[
      font,
      size,
      bold,
      italic,
      underline,
      color,
      colorAuto,
    ]) {
      control.addEventListener(
          'input', ((web.Event _) => refreshPreview()).toJS);
      control.addEventListener(
          'change', ((web.Event _) => refreshPreview()).toJS);
    }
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
    backdrop.addEventListener(
        'pointerdown',
        ((web.Event event) {
          if (event.target == backdrop) _closeDialog();
        }).toJS);
    dialog
      ..appendChild(heading)
      ..appendChild(properties)
      ..appendChild(formatting)
      ..appendChild(
          _element('p', 'tw-editor__font-preview-label', 'Visualização'))
      ..appendChild(preview)
      ..appendChild(validation)
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(cancel)
        ..appendChild(ok));
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    refreshPreview();
    name
      ..focus()
      ..select();
  }
}
