part of taleweaver_word_editor;

/// Word's "Parágrafo" dialog: *Recuos e espaçamento* and *Quebras de linha e
/// de página*. Values are shown as the paragraph renders them (its style
/// under its direct formatting); only the fields the user changed are written,
/// as direct paragraph formatting, in one undo step.
extension _TaleweaverParagraphDialog on TaleweaverEditor {
  void _openParagraphDialog({bool breaksTab = false}) {
    if (_destroyed || _mode == TaleweaverEditorMode.viewer) return;
    final block = _focusBlock();
    if (block == null || block.inlineContent == null) return;
    _closeDialog();
    final selection = editorState.selection;
    final attrs = styledBlockAttrs(getNamedStyles(editorState.state), block);

    String pt(Object? value) => value is num ? _formatPoints(value) : '0';

    web.HTMLInputElement number(String testId, String label, String value,
            {String min = '0', String step = '0.5'}) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = 'number'
          ..step = step
          ..min = min
          ..value = value
          ..setAttribute('aria-label', label)
          ..setAttribute('data-testid', testId);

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

    web.HTMLInputElement checkbox(String testId, bool checked) =>
        _document.createElement('input') as web.HTMLInputElement
          ..type = 'checkbox'
          ..checked = checked
          ..setAttribute('data-testid', testId);

    // ── Recuos e espaçamento ──────────────────────────────────────────────
    final initialAlign = switch (attrs['textAlign']) {
      'center' => 'center',
      'right' || 'end' => 'right',
      'justify' => 'justify',
      _ => 'left',
    };
    final align = select('tw-para-align', 'Alinhamento', const [
      ('left', 'Esquerda'),
      ('center', 'Centralizado'),
      ('right', 'Direita'),
      ('justify', 'Justificado'),
    ])
      ..value = initialAlign;
    final left = number('tw-para-indent-left', 'Recuo à esquerda (pt)',
        pt(attrs['marginInlineStart']));
    final right = number('tw-para-indent-right', 'Recuo à direita (pt)',
        pt(attrs['marginInlineEnd']));
    final indent = attrs['textIndent'];
    final initialSpecial = indent is num && indent > 0
        ? 'first'
        : indent is num && indent < 0
            ? 'hanging'
            : 'none';
    final special = select('tw-para-special', 'Especial', const [
      ('none', '(nenhum)'),
      ('first', 'Primeira linha'),
      ('hanging', 'Deslocamento'),
    ])
      ..value = initialSpecial;
    final specialBy = number('tw-para-special-by', 'Por (pt)',
        indent is num && indent != 0 ? _formatPoints(indent.abs()) : '36');
    final before = number('tw-para-space-before', 'Espaçamento antes (pt)',
        pt(attrs['marginBlockStart']),
        step: '6');
    final after = number('tw-para-space-after', 'Espaçamento depois (pt)',
        pt(attrs['marginBlockEnd']),
        step: '6');

    final line = attrs['lineHeight'];
    final rule = LineHeightRule.fromAttr(line);
    final (initialRule, initialLineValue) = switch (line) {
      _ when rule != null => (
          rule.atLeast ? 'atLeast' : 'exact',
          _formatPoints(rule.value)
        ),
      num v when (v - 1).abs() < 0.001 => ('single', '1'),
      num v when (v - 1.5).abs() < 0.001 => ('onehalf', '1,5'),
      num v when (v - 2).abs() < 0.001 => ('double', '2'),
      num v => ('multiple', _formatPoints(v)),
      _ => ('single', '1'),
    };
    final lineRule = select('tw-para-line-rule', 'Entre linhas', const [
      ('single', 'Simples'),
      ('onehalf', '1,5 linha'),
      ('double', 'Duplo'),
      ('atLeast', 'Pelo menos'),
      ('exact', 'Exatamente'),
      ('multiple', 'Múltiplos'),
    ])
      ..value = initialRule;
    final lineValue = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..value = initialLineValue
      ..setAttribute('aria-label', 'Em')
      ..setAttribute('data-testid', 'tw-para-line-value');
    void syncLineValue() {
      switch (lineRule.value) {
        case 'single':
          lineValue.value = '1';
        case 'onehalf':
          lineValue.value = '1,5';
        case 'double':
          lineValue.value = '2';
        case 'atLeast' || 'exact':
          final current = _parseNumber(lineValue.value);
          if (current == null || current < 4) lineValue.value = '12';
        case 'multiple':
          final current = _parseNumber(lineValue.value);
          if (current == null || current >= 4) lineValue.value = '3';
      }
      lineValue.disabled =
          const {'single', 'onehalf', 'double'}.contains(lineRule.value);
    }

    lineRule.addEventListener(
        'change', ((web.Event _) => syncLineValue()).toJS);
    syncLineValue();
    if (initialRule == 'atLeast' ||
        initialRule == 'exact' ||
        initialRule == 'multiple') {
      lineValue.value = initialLineValue;
    }

    // ── Quebras de linha e de página ──────────────────────────────────────
    final widow = checkbox('tw-para-widow', attrs['widowControl'] != false);
    final keepNext =
        checkbox('tw-para-keep-next', attrs['keepWithNext'] == true);
    final keepLines =
        checkbox('tw-para-keep-lines', attrs['keepLinesTogether'] == true);
    final pageBreak =
        checkbox('tw-para-page-break-before', attrs['breakBefore'] == 'page');

    // ── Visualização ──────────────────────────────────────────────────────
    final preview = _element('div', 'tw-editor__para-preview')
      ..setAttribute('data-testid', 'tw-para-preview')
      ..setAttribute('aria-hidden', 'true');
    final previewBefore = _element('p', 'tw-editor__para-preview-ghost',
        'Parágrafo anterior parágrafo anterior parágrafo anterior.');
    final previewSample = _element(
        'p',
        'tw-editor__para-preview-sample',
        'Texto de exemplo texto de exemplo texto de exemplo texto de exemplo '
            'texto de exemplo texto de exemplo texto de exemplo.');
    final previewAfter = _element('p', 'tw-editor__para-preview-ghost',
        'Parágrafo seguinte parágrafo seguinte parágrafo seguinte.');
    preview
      ..appendChild(previewBefore)
      ..appendChild(previewSample)
      ..appendChild(previewAfter);

    Object? readLine() {
      final v = _parseNumber(lineValue.value);
      return switch (lineRule.value) {
        'single' => 1.0,
        'onehalf' => 1.5,
        'double' => 2.0,
        'atLeast' when v != null && v > 0 =>
          LineHeightRule(v, atLeast: true).toAttr(),
        'exact' when v != null && v > 0 => LineHeightRule(v).toAttr(),
        'multiple' when v != null && v > 0 && v < 4 => v,
        _ => null,
      };
    }

    void refreshPreview() {
      // The preview is scaled to the dialog: 1 pt ≈ 0.5 px.
      double read(web.HTMLInputElement input) =>
          (_parseNumber(input.value) ?? 0) / 2;
      final s = previewSample.style;
      s.setProperty('text-align', align.value);
      s.setProperty('margin-left', '${read(left)}px');
      s.setProperty('margin-right', '${read(right)}px');
      s.setProperty('margin-top', '${read(before)}px');
      s.setProperty('margin-bottom', '${read(after)}px');
      final by = read(specialBy);
      s.setProperty(
          'text-indent',
          switch (special.value) {
            'first' => '${by}px',
            'hanging' => '${-by}px',
            _ => '0',
          });
      final lineHeight = readLine();
      s.setProperty(
          'line-height',
          switch (lineHeight) {
            num v => '$v',
            Map<String, dynamic> m when m['rule'] == 'atLeast' =>
              'max(${(m['value'] as num) / 2}px, 1.2em)',
            Map<String, dynamic> m => '${(m['value'] as num) / 2}px',
            _ => 'normal',
          });
      s.setProperty(
          'padding-left', special.value == 'hanging' ? '${by}px' : '0');
    }

    // ── Layout ────────────────────────────────────────────────────────────
    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', 'tw-paragraph-dialog-backdrop');
    final dialog =
        _element('section', 'tw-editor__dialog tw-editor__paragraph-dialog')
          ..setAttribute('role', 'dialog')
          ..setAttribute('aria-modal', 'true')
          ..setAttribute('aria-labelledby', 'tw-paragraph-dialog-title')
          ..setAttribute('data-testid', 'tw-paragraph-dialog');
    final heading = _element('h2', null, 'Parágrafo')
      ..id = 'tw-paragraph-dialog-title';

    final tabList = _element('div', 'tw-editor__dialog-tabs')
      ..setAttribute('role', 'tablist');
    final indentsPanel = _element('div', 'tw-editor__dialog-panel')
      ..setAttribute('role', 'tabpanel')
      ..setAttribute('data-testid', 'tw-para-panel-indents');
    final breaksPanel = _element('div', 'tw-editor__dialog-panel')
      ..setAttribute('role', 'tabpanel')
      ..setAttribute('data-testid', 'tw-para-panel-breaks');
    web.HTMLButtonElement tab(String label, String testId) =>
        _document.createElement('button') as web.HTMLButtonElement
          ..type = 'button'
          ..className = 'tw-editor__dialog-tab'
          ..textContent = label
          ..setAttribute('role', 'tab')
          ..setAttribute('data-testid', testId);
    final indentsTab = tab('Recuos e espaçamento', 'tw-para-tab-indents');
    final breaksTab_ =
        tab('Quebras de linha e de página', 'tw-para-tab-breaks');
    void selectTab(bool breaks) {
      indentsPanel.toggleAttribute('hidden', breaks);
      breaksPanel.toggleAttribute('hidden', !breaks);
      indentsTab.setAttribute('aria-selected', '${!breaks}');
      breaksTab_.setAttribute('aria-selected', '$breaks');
    }

    indentsTab.addEventListener(
        'click', ((web.Event _) => selectTab(false)).toJS);
    breaksTab_.addEventListener(
        'click', ((web.Event _) => selectTab(true)).toJS);
    tabList
      ..appendChild(indentsTab)
      ..appendChild(breaksTab_);

    web.HTMLElement fieldset(String legend, List<web.HTMLElement> children) {
      final set = _element('fieldset', 'tw-editor__para-fieldset')
        ..appendChild(_element('legend', null, legend));
      final grid = _element('div', 'tw-editor__font-dialog-grid');
      for (final child in children) {
        grid.appendChild(child);
      }
      return set..appendChild(grid);
    }

    web.HTMLElement option(web.HTMLInputElement input, String label) =>
        _element('label', 'tw-editor__find-option')
          ..appendChild(input)
          ..appendChild(_element('span', null, label));

    indentsPanel
      ..appendChild(fieldset('Geral', [_dialogField('Alinhamento', align)]))
      ..appendChild(fieldset('Recuo', [
        _dialogField('Esquerda (pt)', left),
        _dialogField('Direita (pt)', right),
        _dialogField('Especial', special),
        _dialogField('Por (pt)', specialBy),
      ]))
      ..appendChild(fieldset('Espaçamento', [
        _dialogField('Antes (pt)', before),
        _dialogField('Depois (pt)', after),
        _dialogField('Entre linhas', lineRule),
        _dialogField('Em', lineValue),
      ]));
    breaksPanel.appendChild(_element('fieldset', 'tw-editor__font-effects')
      ..appendChild(_element('legend', null, 'Paginação'))
      ..appendChild(option(widow, 'Controle de linhas órfãs/viúvas'))
      ..appendChild(option(keepNext, 'Manter com o próximo'))
      ..appendChild(option(keepLines, 'Manter linhas juntas'))
      ..appendChild(option(pageBreak, 'Quebrar página antes')));

    final validation = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    final cancel = _dialogButton('Cancelar', secondary: true)
      ..setAttribute('data-testid', 'tw-para-cancel');
    final ok = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-para-apply');

    void close() {
      _closeDialog();
      focus();
    }

    void submit() {
      final out = <String, dynamic>{};
      if (align.value != initialAlign) out['textAlign'] = align.value;
      bool readInto(web.HTMLInputElement input, String key, String initial,
          {bool allowNegative = false}) {
        if (input.value.trim() == initial) return true;
        final v = _parseNumber(input.value);
        if (v == null || (!allowNegative && v < 0) || v > 1584) {
          validation.textContent = 'Informe um valor entre 0 e 1584 pt.';
          input.focus();
          return false;
        }
        out[key] = v == 0 ? null : v;
        return true;
      }

      if (!readInto(
              left, 'marginInlineStart', pt(attrs['marginInlineStart'])) ||
          !readInto(right, 'marginInlineEnd', pt(attrs['marginInlineEnd'])) ||
          !readInto(
              before, 'marginBlockStart', pt(attrs['marginBlockStart'])) ||
          !readInto(after, 'marginBlockEnd', pt(attrs['marginBlockEnd']))) {
        return;
      }
      // A zero overriding the paragraph style's value stays explicit.
      final fromStyle = resolvedNamedStyleAttrs(
              getNamedStyles(editorState.state), paragraphStyleIdOf(block))
          .paragraph;
      for (final key in const [
        'marginInlineStart',
        'marginInlineEnd',
        'marginBlockStart',
        'marginBlockEnd',
      ]) {
        if (out.containsKey(key) &&
            out[key] == null &&
            fromStyle.containsKey(key)) {
          out[key] = 0;
        }
      }
      final by = _parseNumber(specialBy.value);
      if (special.value != 'none' && (by == null || by < 0 || by > 1584)) {
        validation.textContent = 'Informe o recuo especial em pt.';
        specialBy.focus();
        return;
      }
      final nextIndent = switch (special.value) {
        'first' => by,
        'hanging' => -(by ?? 0),
        _ => null,
      };
      final currentIndent = indent is num && indent != 0 ? indent : null;
      if (nextIndent != currentIndent) {
        out['textIndent'] = nextIndent == 0 ? null : nextIndent;
      }
      if (lineRule.value != initialRule ||
          lineValue.value.trim() != initialLineValue) {
        final next = readLine();
        if (next == null) {
          validation.textContent = lineRule.value == 'multiple'
              ? 'Informe um múltiplo entre 0,06 e 3,99.'
              : 'Informe o espaçamento entre linhas em pt.';
          lineValue.focus();
          return;
        }
        out['lineHeight'] = next;
      }
      if (widow.checked != (attrs['widowControl'] != false)) {
        out['widowControl'] = widow.checked ? null : false;
      }
      if (keepNext.checked != (attrs['keepWithNext'] == true)) {
        out['keepWithNext'] = keepNext.checked ? true : null;
      }
      if (keepLines.checked != (attrs['keepLinesTogether'] == true)) {
        out['keepLinesTogether'] = keepLines.checked ? true : null;
      }
      if (pageBreak.checked != (attrs['breakBefore'] == 'page')) {
        out['breakBefore'] = pageBreak.checked ? 'page' : null;
      }
      _closeDialog();
      if (out.isNotEmpty) {
        if (!selectionsEqual(editorState.selection, selection)) {
          dispatch(SetSelectionAction(selection));
        }
        dispatch(SetParagraphAttrsAction(out));
      }
      focus();
    }

    for (final control in <web.HTMLElement>[
      align,
      left,
      right,
      special,
      specialBy,
      before,
      after,
      lineRule,
      lineValue,
    ]) {
      control.addEventListener(
          'input', ((web.Event _) => refreshPreview()).toJS);
      control.addEventListener(
          'change', ((web.Event _) => refreshPreview()).toJS);
    }
    cancel.addEventListener('click', ((web.Event _) => close()).toJS);
    ok.addEventListener('click', ((web.Event _) => submit()).toJS);
    backdrop.addEventListener(
        'pointerdown',
        ((web.Event event) {
          if (event.target == backdrop) _closeDialog();
        }).toJS);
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

    dialog
      ..appendChild(heading)
      ..appendChild(tabList)
      ..appendChild(indentsPanel)
      ..appendChild(breaksPanel)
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
    selectTab(breaksTab);
    refreshPreview();
    (breaksTab ? widow : align).focus();
  }

  /// A decimal typed with a comma or a dot.
  double? _parseNumber(String text) {
    final v = double.tryParse(text.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite ? null : v;
  }
}
