part of taleweaver_word_editor;

/// Word **Inserir** tools: Símbolo, Caracteres especiais, Data e hora,
/// Indicador, Referência cruzada, Hiperlink and the Tabela grid picker.
///
/// Every command dispatches model actions (or [ApplyOperationAction] over a
/// pure op), so each insertion is one undo step and reaches print, PDF and
/// DOCX exactly like typed content.

const String _recentSymbolsKey = 'taleweaver.word.recentSymbols';

const List<String> _commonSymbols = [
  '©', '®', '™', '§', '¶', '…', '—', '–', '€', '£', '¥', '¢', //
  '°', '±', '×', '÷', '≠', '≤', '≥', '≈', '∞', '√', '∑', 'π', //
  'µ', 'Ω', 'α', 'β', 'γ', 'δ', 'λ', 'σ', '←', '→', '↑', '↓', //
  '↔', '⇒', '⇔', '•', '·', '†', '‡', '‰', '½', '¼', '¾', '¹', //
  '²', '³', 'ª', 'º', '«', '»', '‘', '’', '“', '”', '¿', '¡', //
  '✓', '✗', '★', '☆', '♠', '♣', '♥', '♦', '☺', '☎', '✉', '♪',
];

/// Word's "Caracteres especiais" tab: (name, character, shortcut).
const List<(String, String, String)> _specialCharacters = [
  ('Travessão', '—', ''),
  ('Meia-risca', '–', ''),
  ('Hífen não separável', '‑', 'Ctrl+Shift+-'),
  ('Hífen opcional', '­', ''),
  ('Espaço não separável', ' ', 'Ctrl+Shift+Espaço'),
  ('Espaço eme', ' ', ''),
  ('Espaço ene', ' ', ''),
  ('Espaço de 1/4 eme', ' ', ''),
  ('Direitos autorais', '©', ''),
  ('Registrado', '®', ''),
  ('Marca registrada', '™', ''),
  ('Seção', '§', ''),
  ('Parágrafo', '¶', ''),
  ('Reticências', '…', ''),
  ('Aspa simples de abertura', '‘', ''),
  ('Aspa simples de fechamento', '’', ''),
  ('Aspas duplas de abertura', '“', ''),
  ('Aspas duplas de fechamento', '”', ''),
];

const List<String> _monthNames = [
  'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', //
  'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
];

const List<String> _weekdayNames = [
  'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', //
  'sexta-feira', 'sábado', 'domingo',
];

/// The pt-BR formats offered by **Data e hora** (Word's list, abridged).
const List<String> wordDateTimeFormats = [
  'dd/MM/yyyy',
  "d 'de' MMMM 'de' yyyy",
  "EEEE, d 'de' MMMM 'de' yyyy",
  'dd/MM/yy',
  'yyyy-MM-dd',
  "MMMM 'de' yyyy",
  'dd/MM/yyyy HH:mm',
  'HH:mm',
  'HH:mm:ss',
];

/// Formats [time] with one of [wordDateTimeFormats] (pt-BR names).
String formatWordDateTime(DateTime time, String pattern) {
  String two(int v) => v.toString().padLeft(2, '0');
  final out = StringBuffer();
  var i = 0;
  while (i < pattern.length) {
    final char = pattern[i];
    if (char == "'") {
      final end = pattern.indexOf("'", i + 1);
      out.write(pattern.substring(i + 1, end < 0 ? pattern.length : end));
      i = end < 0 ? pattern.length : end + 1;
      continue;
    }
    var run = 1;
    while (i + run < pattern.length && pattern[i + run] == char) {
      run++;
    }
    switch (char) {
      case 'd':
        out.write(run >= 2 ? two(time.day) : '${time.day}');
      case 'M':
        out.write(run >= 4
            ? _monthNames[time.month - 1]
            : run == 3
                ? _monthNames[time.month - 1].substring(0, 3)
                : run == 2
                    ? two(time.month)
                    : '${time.month}');
      case 'y':
        out.write(run == 2 ? two(time.year % 100) : '${time.year}');
      case 'E':
        out.write(_weekdayNames[time.weekday - 1]);
      case 'H':
        out.write(run >= 2 ? two(time.hour) : '${time.hour}');
      case 'm':
        out.write(two(time.minute));
      case 's':
        out.write(two(time.second));
      default:
        out.write(char * run);
    }
    i += run;
  }
  return out.toString();
}

/// Hidden bookmark prefix of an auto-updating date (Word `DATE` field).
const String _dateFieldPrefix = '_TwDate';

extension _TaleweaverEditorInsertTools on TaleweaverEditor {
  // ── Ribbon groups ──────────────────────────────────────────────────────

  web.HTMLElement _insertTableGroup() => _group('Tabela', [
        _commandCallback('table', 'Tabela', _openTablePicker, large: true),
      ]);

  web.HTMLElement _insertLinksGroup() => _group('Links', [
        _commandCallback('link', 'Link', _openLinkDialog, large: true),
        _commandCallback('bookmark', 'Indicador', _openBookmarkDialog,
            large: true),
        _commandCallback(
            'cross-reference', 'Referência cruzada', _openCrossReferenceDialog,
            large: true),
      ]);

  web.HTMLElement _insertSymbolsGroup() => _group('Símbolos', [
        _commandCallback('date-time', 'Data e hora', _openDateTimeDialog,
            large: true),
        _commandCallback('symbol', 'Símbolo', _openSymbolGallery, large: true),
      ]);

  // ── Popups ─────────────────────────────────────────────────────────────

  /// Shows [popup] under ribbon command [commandId] (closing any other).
  void _showPopupFor(String commandId, web.HTMLElement popup) {
    _closePopup();
    _closeContextMenu();
    final anchor = _commands[commandId];
    final rootRect = root.getBoundingClientRect();
    var left = 12.0;
    var top = 120.0;
    if (anchor != null) {
      final rect = anchor.getBoundingClientRect();
      left = rect.left - rootRect.left;
      top = rect.bottom - rootRect.top + 2;
    }
    popup
      ..classList.add('tw-editor__popup')
      ..setAttribute('role', 'dialog')
      ..style.left = '${left.toStringAsFixed(0)}px'
      ..style.top = '${top.toStringAsFixed(0)}px';
    popup.addEventListener(
        'keydown',
        ((web.Event event) {
          if ((event as web.KeyboardEvent).key == 'Escape') {
            event.preventDefault();
            _closePopup();
            focus();
          }
        }).toJS);
    root.appendChild(popup);
    _interaction.popup = popup;
    // Close on the next outside pointer press.
    late final JSFunction outside;
    outside = ((web.Event event) {
      final target = event.target;
      if (target is web.Node && popup.contains(target)) return;
      if (target is web.Node && (anchor?.contains(target) ?? false)) return;
      _document.removeEventListener('pointerdown', outside, true.toJS);
      if (identical(_wordInteractionStates[this]?.popup, popup)) {
        _closePopup();
      }
    }).toJS;
    _document.addEventListener('pointerdown', outside, true.toJS);
  }

  web.HTMLButtonElement _popupButton(
      String label, String testId, void Function() onClick,
      {String className = 'tw-editor__popup-item'}) {
    final button = _document.createElement('button') as web.HTMLButtonElement
      ..type = 'button'
      ..className = className
      ..textContent = label
      ..setAttribute('data-testid', testId);
    button.addEventListener(
        'pointerdown', ((web.Event e) => e.preventDefault()).toJS);
    button.addEventListener('click', ((web.Event _) => onClick()).toJS);
    return button;
  }

  // ── Table picker ───────────────────────────────────────────────────────

  void _openTablePicker() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final popup = _element('div', 'tw-editor__table-picker')
      ..setAttribute('data-testid', 'tw-table-picker')
      ..setAttribute('aria-label', 'Inserir tabela');
    final label =
        _element('div', 'tw-editor__table-picker-label', 'Inserir tabela')
          ..setAttribute('data-testid', 'tw-table-picker-label');
    final grid = _element('div', 'tw-editor__table-picker-grid');
    const columns = 10;
    const rows = 8;
    final cells = <web.HTMLElement>[];
    void highlight(int r, int c) {
      for (var k = 0; k < cells.length; k++) {
        final row = k ~/ columns;
        final col = k % columns;
        cells[k]
            .classList
            .toggle('tw-editor__table-picker-cell--on', row <= r && col <= c);
      }
      label.textContent = 'Tabela ${c + 1}x${r + 1}';
    }

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < columns; c++) {
        final cell = _document.createElement('button') as web.HTMLButtonElement
          ..type = 'button'
          ..className = 'tw-editor__table-picker-cell'
          ..setAttribute('aria-label', '${c + 1} colunas por ${r + 1} linhas')
          ..setAttribute('data-testid', 'tw-table-picker-${r + 1}x${c + 1}');
        final row = r;
        final col = c;
        cell.addEventListener(
            'pointerdown', ((web.Event e) => e.preventDefault()).toJS);
        cell.addEventListener(
            'pointerenter', ((web.Event _) => highlight(row, col)).toJS);
        cell.addEventListener(
            'focus', ((web.Event _) => highlight(row, col)).toJS);
        cell.addEventListener(
            'click',
            ((web.Event _) {
              _closePopup();
              _restoreRibbonSelection();
              dispatch(InsertTableAction(row + 1, col + 1));
              focus();
            }).toJS);
        cells.add(cell);
        grid.appendChild(cell);
      }
    }
    popup
      ..appendChild(label)
      ..appendChild(grid)
      ..appendChild(
          _popupButton('Inserir tabela…', 'tw-table-insert-dialog', () {
        _closePopup();
        _openInsertTableDialog();
      }))
      ..appendChild(_popupButton(
          'Converter texto em tabela…', 'tw-table-convert-text', () {
        _closePopup();
        _openTextToTableDialog();
      }));
    _showPopupFor('table', popup);
  }

  web.HTMLInputElement _numberField(String testId, String value,
          {String min = '1', String max = '63', String step = '1'}) =>
      _document.createElement('input') as web.HTMLInputElement
        ..type = 'number'
        ..min = min
        ..max = max
        ..step = step
        ..value = value
        ..setAttribute('data-testid', testId);

  web.HTMLSelectElement _selectField(
      String testId, List<(String value, String label)> choices,
      {String? value}) {
    final select = _document.createElement('select') as web.HTMLSelectElement
      ..setAttribute('data-testid', testId);
    for (final choice in choices) {
      select.appendChild(_document.createElement('option')
        ..setAttribute('value', choice.$1)
        ..textContent = choice.$2);
    }
    if (value != null) select.value = value;
    return select;
  }

  void _openInsertTableDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final columns = _numberField('tw-insert-table-columns', '5');
    final rows = _numberField('tw-insert-table-rows', '2', max: '500');
    final autofit = _selectField('tw-insert-table-autofit', const [
      ('window', 'AutoAjuste à janela'),
      ('fixed', 'Largura fixa da coluna'),
      ('content', 'AutoAjuste ao conteúdo'),
    ]);
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'insert-table',
      title: 'Inserir tabela',
      hint: 'Tamanho da tabela e comportamento de AutoAjuste.',
      fields: [
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Número de colunas', columns))
          ..appendChild(_dialogField('Número de linhas', rows)),
        _dialogField('Comportamento de AutoAjuste', autofit),
        error,
      ],
      onApply: () {
        final c = int.tryParse(columns.value);
        final r = int.tryParse(rows.value);
        if (c == null || r == null || c < 1 || r < 1 || c > 63 || r > 500) {
          error.textContent = 'Informe de 1 a 63 colunas e de 1 a 500 linhas.';
          return false;
        }
        _restoreRibbonSelection();
        final mode = autofit.value;
        dispatch(TransactionAction((tx) {
          tx.dispatch(InsertTableAction(r, c));
          if (mode == 'window') return;
          final context = resolveTableContext(
              tx.editor.document, tx.editor.selection.focus.blockId);
          if (context == null) return;
          tx.dispatch(ApplyOperationAction(
              (state) => setTableAutofit(state, context.tableId, mode),
              selectionAfter: (_) => tx.editor.selection));
        }));
        return true;
      },
    );
    columns.focus();
  }

  // ── Symbols ────────────────────────────────────────────────────────────

  List<String> _recentSymbols() {
    try {
      final raw = web.window.localStorage.getItem(_recentSymbolsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final s in decoded)
            if (s is String && s.isNotEmpty) s
        ];
      }
    } catch (_) {}
    return const [];
  }

  void _insertSymbol(String symbol) {
    if (_mode != TaleweaverEditorMode.editor) return;
    _restoreRibbonSelection();
    dispatch(InsertTextAction(symbol));
    final recent = [symbol, ..._recentSymbols().where((s) => s != symbol)]
        .take(20)
        .toList();
    try {
      web.window.localStorage.setItem(_recentSymbolsKey, jsonEncode(recent));
    } catch (_) {
      // Storage may be disabled (private mode); recents are a convenience.
    }
  }

  void _openSymbolGallery() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final popup = _element('div', 'tw-editor__symbol-gallery')
      ..setAttribute('data-testid', 'tw-symbol-gallery');
    final grid = _element('div', 'tw-editor__symbol-grid');
    final shown = <String>{};
    for (final symbol in [..._recentSymbols(), ..._commonSymbols]) {
      if (shown.length >= 20) break;
      if (!shown.add(symbol)) continue;
      grid.appendChild(_popupButton(symbol, 'tw-symbol-$symbol', () {
        _closePopup();
        _insertSymbol(symbol);
        focus();
      }, className: 'tw-editor__symbol'));
    }
    popup
      ..appendChild(grid)
      ..appendChild(_popupButton('Mais símbolos…', 'tw-symbol-more', () {
        _closePopup();
        _openSymbolDialog();
      }));
    _showPopupFor('symbol', popup);
  }

  void _openSymbolDialog({bool special = false}) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final status = _element('p', 'tw-editor__find-result')
      ..setAttribute('aria-live', 'polite')
      ..setAttribute('data-testid', 'tw-symbol-status');
    final symbols =
        _element('div', 'tw-editor__symbol-grid tw-editor__symbol-grid--large')
          ..setAttribute('data-testid', 'tw-symbol-dialog-grid');
    void insert(String value, String name) {
      _insertSymbol(value);
      status.textContent = 'Inserido: $name';
    }

    for (final symbol in _commonSymbols) {
      symbols.appendChild(_popupButton(
          symbol, 'tw-symbol-dialog-$symbol', () => insert(symbol, symbol),
          className: 'tw-editor__symbol'));
    }
    final recent = _element('div', 'tw-editor__symbol-grid')
      ..setAttribute('data-testid', 'tw-symbol-recent');
    for (final symbol in _recentSymbols()) {
      recent.appendChild(_popupButton(
          symbol, 'tw-symbol-recent-$symbol', () => insert(symbol, symbol),
          className: 'tw-editor__symbol'));
    }
    final specials = _element('div', 'tw-editor__special-list')
      ..setAttribute('data-testid', 'tw-special-characters');
    for (final (name, char, shortcut) in _specialCharacters) {
      final row = _popupButton('', 'tw-special-$name', () => insert(char, name),
          className: 'tw-editor__special-item')
        ..appendChild(_element('span', 'tw-editor__special-char',
            char.trim().isEmpty || char == '­' ? '·' : char))
        ..appendChild(_element('span', null, name))
        ..appendChild(_element('small', null, shortcut));
      specials.appendChild(row);
    }
    final symbolsTab = _dialogButton('Símbolos', secondary: special)
      ..setAttribute('data-testid', 'tw-symbol-tab-symbols');
    final specialTab = _dialogButton('Caracteres especiais', secondary: true)
      ..setAttribute('data-testid', 'tw-symbol-tab-special');
    final recentHeading = _element('strong', 'tw-editor__dialog-subheading',
        'Símbolos usados recentemente');
    final tabs = _element('div', 'tw-editor__dialog-tabs')
      ..appendChild(symbolsTab)
      ..appendChild(specialTab);
    void show(bool specialTabActive) {
      symbols.style.display = specialTabActive ? 'none' : '';
      recent.style.display = specialTabActive ? 'none' : '';
      recentHeading.style.display = specialTabActive ? 'none' : '';
      specials.style.display = specialTabActive ? '' : 'none';
      symbolsTab.classList
          .toggle('tw-editor__dialog-button--secondary', specialTabActive);
      specialTab.classList
          .toggle('tw-editor__dialog-button--secondary', !specialTabActive);
    }

    symbolsTab.addEventListener('click', ((web.Event _) => show(false)).toJS);
    specialTab.addEventListener('click', ((web.Event _) => show(true)).toJS);
    _showSimpleDialog(
      id: 'symbol',
      title: 'Símbolo',
      hint:
          'Clique para inserir no ponto de inserção. Os usados recentemente ficam salvos neste navegador.',
      className: 'tw-editor__symbol-dialog',
      fields: [
        tabs,
        symbols,
        recentHeading,
        recent,
        specials,
        status,
      ],
      applyLabel: 'Fechar',
      onApply: () => true,
    );
    show(special);
  }

  // ── Date and time ──────────────────────────────────────────────────────

  void _openDateTimeDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final now = DateTime.now();
    final list = _document.createElement('select') as web.HTMLSelectElement
      ..size = wordDateTimeFormats.length
      ..className = 'tw-editor__dialog-list'
      ..setAttribute('data-testid', 'tw-date-time-formats');
    for (var k = 0; k < wordDateTimeFormats.length; k++) {
      list.appendChild(_document.createElement('option')
        ..setAttribute('value', '$k')
        ..textContent = formatWordDateTime(now, wordDateTimeFormats[k]));
    }
    list.value = '0';
    final auto = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..setAttribute('data-testid', 'tw-date-time-auto');
    _showSimpleDialog(
      id: 'date-time',
      title: 'Data e hora',
      hint: 'Formatos disponíveis em português (Brasil).',
      fields: [
        _dialogField('Formatos disponíveis', list),
        _findOption(auto, 'Atualizar automaticamente'),
      ],
      applyLabel: 'Inserir',
      onApply: () {
        final index = int.tryParse(list.value) ?? 0;
        _insertDateTime(index, autoUpdate: auto.checked);
        return true;
      },
    );
    list.focus();
  }

  /// Inserts the current date/time in format [formatIndex]. With
  /// [autoUpdate], the text is wrapped in a hidden bookmark
  /// (`_TwDate_<format>_<n>`) that F9, printing and PDF export refresh.
  void _insertDateTime(int formatIndex, {bool autoUpdate = false}) {
    final index = formatIndex.clamp(0, wordDateTimeFormats.length - 1);
    final text = formatWordDateTime(DateTime.now(), wordDateTimeFormats[index]);
    _restoreRibbonSelection();
    if (!autoUpdate) {
      dispatch(InsertTextAction(text));
      return;
    }
    final name =
        '${_dateFieldPrefix}_${index}_${DateTime.now().microsecondsSinceEpoch % 100000000}';
    dispatch(TransactionAction((tx) {
      tx.dispatch(InsertTextAction(text));
      final end = tx.editor.selection.focus;
      final start =
          Position(blockId: end.blockId, offset: end.offset - text.length);
      tx.dispatch(ApplyOperationAction(
        (state) => insertBookmark(
            state, Selection(anchor: start, focus: end), name,
            hidden: true),
        selectionAfter: (state) {
          final range = collectBookmarks(state)[name];
          final caret = range == null
              ? end
              : Position(
                  blockId: range.end.blockId, offset: range.end.offset + 1);
          return Selection(anchor: caret, focus: caret);
        },
      ));
    }));
  }

  /// F9 / before printing: refreshes every auto-updating date.
  ///
  /// [collectBookmarks] ranges sit between the markers. Replacing the whole
  /// content in one step would delete the bookmark with it (Word's rule for
  /// a deletion that covers both markers), so the new text is inserted right
  /// after the start marker and only then is the old text removed.
  bool _updateDateFields() {
    final now = DateTime.now();
    final updates = <({BookmarkRange range, String text})>[];
    final pattern = RegExp('^${_dateFieldPrefix}_(\\d+)_');
    for (final entry in collectBookmarks(editorState.state).entries) {
      final match = pattern.firstMatch(entry.key);
      if (match == null) continue;
      final range = entry.value;
      if (range.start.blockId != range.end.blockId) continue;
      final format = int.parse(match.group(1)!);
      if (format >= wordDateTimeFormats.length) continue;
      final text = formatWordDateTime(now, wordDateTimeFormats[format]);
      final current = _textBetween(
          range.start.blockId, range.start.offset, range.end.offset);
      if (current == text) continue;
      updates.add((range: range, text: text));
    }
    if (updates.isEmpty) return false;
    // Later ranges first so earlier offsets in the same block stay valid.
    updates.sort((a, b) => a.range.start.blockId == b.range.start.blockId
        ? b.range.start.offset.compareTo(a.range.start.offset)
        : 0);
    final selection = editorState.selection;
    dispatch(TransactionAction((tx) {
      for (final (:range, :text) in updates) {
        final at = range.start;
        tx.dispatch(SetSelectionAction(Selection(anchor: at, focus: at)));
        tx.dispatch(InsertTextAction(text));
        final oldLength = range.end.offset - range.start.offset;
        if (oldLength > 0) {
          tx.dispatch(DeleteRangeAction(Span(
            anchor:
                Position(blockId: at.blockId, offset: at.offset + text.length),
            focus: Position(
                blockId: at.blockId,
                offset: at.offset + text.length + oldLength),
          )));
        }
      }
      tx.dispatch(SetSelectionAction(selection));
    }));
    return true;
  }

  String _textBetween(BlockId blockId, int start, int end) {
    final content =
        resolveBlock(editorState.state, blockId)?.block.inlineContent;
    if (content == null) return '';
    final buffer = StringBuffer();
    var offset = 0;
    for (final item in content.items) {
      final length = item is TextItem ? item.text.length : 1;
      if (item is TextItem) {
        final from = (start - offset).clamp(0, length);
        final to = (end - offset).clamp(0, length);
        if (to > from) buffer.write(item.text.substring(from, to));
      }
      offset += length;
    }
    return buffer.toString();
  }

  // ── Bookmarks ──────────────────────────────────────────────────────────

  void _openBookmarkDialog() {
    if (_destroyed) return;
    final name = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..maxLength = 40
      ..setAttribute('data-testid', 'tw-bookmark-name');
    final list = _document.createElement('select') as web.HTMLSelectElement
      ..size = 7
      ..className = 'tw-editor__dialog-list'
      ..setAttribute('data-testid', 'tw-bookmark-list');
    final byName = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..checked = true
      ..setAttribute('data-testid', 'tw-bookmark-sort-name');
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite')
      ..setAttribute('data-testid', 'tw-bookmark-error');
    void refresh() {
      while (list.firstChild != null) {
        list.removeChild(list.firstChild!);
      }
      for (final bookmark
          in listBookmarks(editorState.state, byName: byName.checked)) {
        list.appendChild(_document.createElement('option')
          ..setAttribute('value', bookmark.name)
          ..textContent = bookmark.preview.isEmpty
              ? bookmark.name
              : '${bookmark.name} — ${bookmark.preview}');
      }
    }

    list.addEventListener(
        'change', ((web.Event _) => name.value = list.value).toJS);
    byName.addEventListener('change', ((web.Event _) => refresh()).toJS);
    final add = _dialogButton('Adicionar')
      ..setAttribute('data-testid', 'tw-bookmark-add');
    final remove = _dialogButton('Excluir', secondary: true)
      ..setAttribute('data-testid', 'tw-bookmark-delete');
    final goTo = _dialogButton('Ir para', secondary: true)
      ..setAttribute('data-testid', 'tw-bookmark-goto');
    add.addEventListener(
        'click',
        ((web.Event _) {
          if (_mode != TaleweaverEditorMode.editor) return;
          final value = name.value.trim();
          if (!isValidBookmarkName(value)) {
            error.textContent =
                'O nome deve começar com uma letra e conter apenas letras, números e sublinhado (sem espaços, até 40 caracteres).';
            return;
          }
          final selection = editorState.selection;
          if (getBlock(editorState.state, selection.focus.blockId) == null ||
              getBlock(editorState.state, selection.anchor.blockId) == null) {
            error.textContent = 'Indicadores ficam no corpo do documento.';
            return;
          }
          dispatch(ApplyOperationAction(
              (state) => insertBookmark(state, selection, value),
              selectionAfter: (_) => selection));
          _closeDialog();
          focus();
        }).toJS);
    remove.addEventListener(
        'click',
        ((web.Event _) {
          final value = list.value.isNotEmpty ? list.value : name.value.trim();
          if (value.isEmpty || _mode != TaleweaverEditorMode.editor) return;
          final selection = editorState.selection;
          dispatch(ApplyOperationAction((state) => deleteBookmark(state, value),
              selectionAfter: (_) => selection));
          name.value = '';
          refresh();
        }).toJS);
    goTo.addEventListener(
        'click',
        ((web.Event _) {
          final value = list.value.isNotEmpty ? list.value : name.value.trim();
          final range = collectBookmarks(editorState.state)[value];
          if (range == null) return;
          dispatch(SetSelectionAction(
              Selection(anchor: range.start, focus: range.end)));
          _scrollCaretIntoView();
        }).toJS);
    final dialog = _showSimpleDialog(
      id: 'bookmark',
      title: 'Indicador',
      hint:
          'Marque a seleção com um nome para usá-lo em links e referências cruzadas.',
      fields: [
        _dialogField('Nome do indicador', name),
        list,
        _findOption(byName, 'Classificar por nome'),
        error,
      ],
      applyLabel: 'Fechar',
      onApply: () => true,
      extraButtons: [goTo, remove, add],
    );
    // "Fechar" is secondary here; the primary is Adicionar.
    dialog.querySelector('[data-testid="tw-bookmark-cancel"]')?.remove();
    refresh();
    name.focus();
  }

  // ── Cross-references ───────────────────────────────────────────────────

  void _openCrossReferenceDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final type = _selectField('tw-xref-type', const [
      ('heading', 'Título'),
      ('bookmark', 'Indicador'),
      ('numbered', 'Item numerado'),
    ]);
    final mode = _selectField('tw-xref-mode', const []);
    final targets = _document.createElement('select') as web.HTMLSelectElement
      ..size = 8
      ..className = 'tw-editor__dialog-list'
      ..setAttribute('data-testid', 'tw-xref-targets');
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    void fill() {
      while (targets.firstChild != null) {
        targets.removeChild(targets.firstChild!);
      }
      while (mode.firstChild != null) {
        mode.removeChild(mode.firstChild!);
      }
      final modes = switch (type.value) {
        'numbered' => const [
            ('number', 'Número do parágrafo'),
            ('text', 'Texto do parágrafo'),
            ('page', 'Número de página'),
          ],
        'bookmark' => const [
            ('text', 'Texto do indicador'),
            ('page', 'Número de página'),
          ],
        _ => const [
            ('text', 'Texto do título'),
            ('page', 'Número de página'),
          ],
      };
      for (final (value, label) in modes) {
        mode.appendChild(_document.createElement('option')
          ..setAttribute('value', value)
          ..textContent = label);
      }
      if (type.value == 'bookmark') {
        for (final bookmark in listBookmarks(editorState.state)) {
          targets.appendChild(_document.createElement('option')
            ..setAttribute('value', bookmark.name)
            ..textContent = bookmark.name);
        }
      } else {
        for (final block
            in iterateLeafBlocksInDocumentOrder(editorState.state)) {
          final wanted = type.value == 'heading'
              ? block.type == 'heading'
              : block.type == 'list-item' && !_listIsUnordered(block);
          if (!wanted) continue;
          final text = _blockText(block);
          if (text.isEmpty) continue;
          targets.appendChild(_document.createElement('option')
            ..setAttribute('value', block.id.value)
            ..textContent =
                text.length > 70 ? '${text.substring(0, 67)}…' : text);
        }
      }
      if (targets.options.length > 0) targets.selectedIndex = 0;
      error.textContent = targets.options.length == 0
          ? 'Não há itens deste tipo no documento.'
          : '';
    }

    type.addEventListener('change', ((web.Event _) => fill()).toJS);
    _showSimpleDialog(
      id: 'xref',
      title: 'Referência cruzada',
      hint:
          'O campo acompanha o destino: atualiza ao editar o texto ou a paginação.',
      fields: [
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Tipo de referência', type))
          ..appendChild(_dialogField('Inserir referência para', mode)),
        _dialogField('Para qual', targets),
        error,
      ],
      applyLabel: 'Inserir',
      onApply: () {
        final target = targets.value;
        if (target.isEmpty) {
          error.textContent = 'Escolha um destino.';
          return false;
        }
        _restoreRibbonSelection();
        final before = editorState.state;
        if (type.value == 'bookmark') {
          final caret = editorState.selection.focus;
          dispatch(ApplyOperationAction(
            (state) =>
                insertBookmarkCrossReference(state, caret, target, mode.value),
            selectionAfter: (_) {
              final next =
                  Position(blockId: caret.blockId, offset: caret.offset + 1);
              return Selection(anchor: next, focus: next);
            },
          ));
        } else {
          dispatch(InsertCrossReferenceAction(target, mode.value));
        }
        if (identical(before, editorState.state)) {
          error.textContent =
              'A referência não pode ser inserida neste ponto (use o corpo do documento).';
          return false;
        }
        return true;
      },
    );
    fill();
    type.focus();
  }

  // ── Hyperlink ──────────────────────────────────────────────────────────

  /// Word's "Inserir hiperlink": web address, place in this document or
  /// e-mail address, with the text to display.
  void _openHyperlinkDialog() {
    if (_destroyed || _mode == TaleweaverEditorMode.viewer) return;
    final state = editorState;
    final selection = state.selection;
    final current = _activeAttrs()['link'];
    final currentUrl = current is String ? current : '';
    final start = spanStart(state.state, selection);
    final end = spanEnd(state.state, selection);
    final singleBlock = start.blockId == end.blockId;
    final selectedText = isCollapsed(selection)
        ? ''
        : singleBlock
            ? _textBetween(start.blockId, start.offset, end.offset)
            : extractText(state.state, selection);
    final kind = _selectField('tw-link-kind', const [
      ('web', 'Página da Web ou arquivo'),
      ('place', 'Colocar neste documento'),
      ('email', 'Endereço de e-mail'),
    ]);
    final text = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..value = selectedText
      ..setAttribute('aria-label', 'Texto para exibir')
      ..setAttribute('data-testid', 'tw-link-text');
    if (!isCollapsed(selection) && !singleBlock) text.disabled = true;
    final url = _document.createElement('input') as web.HTMLInputElement
      ..type = 'url'
      ..placeholder = 'https://exemplo.com'
      ..setAttribute('aria-label', 'Endereço do link')
      ..setAttribute('data-testid', 'tw-link-url');
    final place = _document.createElement('select') as web.HTMLSelectElement
      ..size = 6
      ..className = 'tw-editor__dialog-list'
      ..setAttribute('data-testid', 'tw-link-place');
    place.appendChild(_document.createElement('option')
      ..setAttribute('value', 'top')
      ..textContent = 'Início do documento');
    for (final block in iterateLeafBlocksInDocumentOrder(state.state)) {
      if (block.type != 'heading') continue;
      final label = _blockText(block);
      if (label.isEmpty) continue;
      place.appendChild(_document.createElement('option')
        ..setAttribute('value', 'heading:${block.id.value}')
        ..textContent = 'Título: $label');
    }
    for (final bookmark in listBookmarks(state.state, byName: true)) {
      place.appendChild(_document.createElement('option')
        ..setAttribute('value', 'bookmark:${bookmark.name}')
        ..textContent = 'Indicador: ${bookmark.name}');
    }
    final email = _document.createElement('input') as web.HTMLInputElement
      ..type = 'email'
      ..placeholder = 'nome@exemplo.com'
      ..setAttribute('data-testid', 'tw-link-email');
    final subject = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..setAttribute('data-testid', 'tw-link-subject');
    if (currentUrl.startsWith('mailto:')) {
      kind.value = 'email';
      final uri = Uri.tryParse(currentUrl);
      email.value = uri?.path ?? currentUrl.substring(7);
      subject.value = uri?.queryParameters['subject'] ?? '';
    } else if (currentUrl.startsWith('#')) {
      kind.value = 'place';
      place.value = 'bookmark:${currentUrl.substring(1)}';
    } else {
      url.value = currentUrl;
    }
    final webField = _dialogField('Endereço', url);
    final placeField =
        _dialogField('Selecione um local neste documento', place);
    final emailFields = _element('div', 'tw-editor__page-setup-fields')
      ..appendChild(_dialogField('Endereço de e-mail', email))
      ..appendChild(_dialogField('Assunto', subject));
    void sync() {
      webField.style.display = kind.value == 'web' ? '' : 'none';
      placeField.style.display = kind.value == 'place' ? '' : 'none';
      emailFields.style.display = kind.value == 'email' ? '' : 'none';
    }

    kind.addEventListener('change', ((web.Event _) => sync()).toJS);
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    final remove = _dialogButton('Remover link', secondary: true)
      ..setAttribute('data-testid', 'tw-link-remove');
    remove.addEventListener(
        'click',
        ((web.Event _) {
          dispatch(SetSelectionAction(selection));
          dispatch(const SetLinkAction(null));
          _closeDialog();
          focus();
        }).toJS);
    _showSimpleDialog(
      id: 'link',
      title: 'Inserir hiperlink',
      hint:
          'Endereços https, http, mailto e tel, ou um local deste documento. Deixe o endereço vazio para remover o link.',
      className: 'tw-editor__link-dialog',
      fields: [
        _dialogField('Vincular a', kind),
        _dialogField('Texto para exibir', text),
        webField,
        placeField,
        emailFields,
        error,
      ],
      applyLabel: 'Aplicar',
      extraButtons: [if (currentUrl.isNotEmpty) remove],
      onApply: () {
        String target;
        String? headingBookmark;
        BlockId? headingId;
        switch (kind.value) {
          case 'email':
            final address = email.value.trim();
            if (address.isEmpty || !address.contains('@')) {
              error.textContent = 'Informe um endereço de e-mail válido.';
              return false;
            }
            target = Uri(
              scheme: 'mailto',
              path: address,
              queryParameters: subject.value.trim().isEmpty
                  ? null
                  : {'subject': subject.value.trim()},
            ).toString();
          case 'place':
            final choice = place.value;
            if (choice.isEmpty) {
              error.textContent = 'Escolha um local do documento.';
              return false;
            }
            if (choice == 'top') {
              final first = firstLeafBlock(editorState.state,
                  getBlock(editorState.state, editorState.state.rootId)!);
              headingId = first.id;
              headingBookmark = '_Top';
            } else if (choice.startsWith('heading:')) {
              headingId = BlockId(choice.substring(8));
              headingBookmark =
                  '_Ref${headingId.value.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').padRight(8, '0').substring(0, 8)}';
            }
            target = choice.startsWith('bookmark:')
                ? '#${choice.substring(9)}'
                : '#$headingBookmark';
          default:
            target = url.value.trim();
            if (target.isNotEmpty && !isExportSafeLinkUrl(target)) {
              error.textContent = 'Esse tipo de endereço não é permitido.';
              return false;
            }
        }
        final display = text.value;
        dispatch(SetSelectionAction(selection));
        if (target.isEmpty) {
          if (isCollapsed(selection)) {
            error.textContent = 'Selecione um texto antes de aplicar um link.';
            return false;
          }
          dispatch(const SetLinkAction(null));
          return true;
        }
        final needsText = isCollapsed(selection) ||
            (singleBlock && !text.disabled && display != selectedText);
        if (isCollapsed(selection) &&
            display.isEmpty &&
            kind.value == 'place') {
          error.textContent = 'Informe o texto para exibir.';
          return false;
        }
        final shown = display.isEmpty
            ? (kind.value == 'email' ? email.value.trim() : target)
            : display;
        dispatch(TransactionAction((tx) {
          if (headingId != null && headingBookmark != null) {
            final id = headingId;
            final name = headingBookmark;
            if (!collectBookmarks(tx.editor.document).containsKey(name)) {
              final heading = getBlock(tx.editor.document, id);
              final length = heading?.inlineContent == null
                  ? 0
                  : inlineContentLength(heading!.inlineContent!);
              final keep = tx.editor.selection;
              tx.dispatch(ApplyOperationAction(
                (state) => insertBookmark(
                    state,
                    Selection(
                        anchor: Position(blockId: id, offset: 0),
                        focus: Position(blockId: id, offset: length)),
                    name,
                    hidden: true),
                selectionAfter: (next) => _rebaseAfterMarkers(next, keep, id),
              ));
            }
          }
          if (needsText) {
            tx.dispatch(InsertTextAction(shown));
            final caret = tx.editor.selection.focus;
            tx.dispatch(SetSelectionAction(Selection(
              anchor: Position(
                  blockId: caret.blockId, offset: caret.offset - shown.length),
              focus: caret,
            )));
            tx.dispatch(SetLinkAction(target));
            tx.dispatch(
                SetSelectionAction(Selection(anchor: caret, focus: caret)));
          } else {
            tx.dispatch(SetLinkAction(target));
          }
        }));
        return true;
      },
    );
    sync();
    (kind.value == 'web' ? url : text).focus();
  }

  /// [selection] after bookmark markers were inserted into block [blockId]:
  /// offsets in that block shift past the new start marker.
  Selection _rebaseAfterMarkers(
      State next, Selection selection, BlockId blockId) {
    Position shift(Position p) => p.blockId == blockId
        ? Position(blockId: blockId, offset: p.offset + 1)
        : p;
    final anchor = shift(selection.anchor);
    final focus = shift(selection.focus);
    final content = getBlock(next, blockId)?.inlineContent;
    if (content == null) return selection;
    final length = inlineContentLength(content);
    Position clamp(Position p) => p.blockId == blockId
        ? Position(blockId: blockId, offset: p.offset.clamp(0, length).toInt())
        : p;
    return Selection(anchor: clamp(anchor), focus: clamp(focus));
  }
}
