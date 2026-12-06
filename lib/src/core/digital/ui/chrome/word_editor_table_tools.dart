part of taleweaver_word_editor;

/// Word table tools: the **Design da Tabela** contextual tab (style gallery,
/// shading, borders) and the extra **Layout da Tabela** groups (merge, cell
/// size, distribute, AutoFit, alignment, sort, convert).
///
/// Formatting is stored on the table / row / cell blocks by the pure ops of
/// `state/ops/table_formatting.dart` through [ApplyOperationAction], so the
/// browser view, the print engine, the PDF and DOCX all read the same data.

const double _ptPerCm = 72 / 2.54;

extension _TaleweaverEditorTableTools on TaleweaverEditor {
  // ── Panels ─────────────────────────────────────────────────────────────

  web.HTMLElement _tableDesignPanel() {
    final panel = _panel('table-design');
    final gallery = _element('div', 'tw-editor__table-style-gallery')
      ..setAttribute('data-testid', 'tw-table-style-gallery');
    for (final preset in tableStylePresets) {
      final button = _commandCallback('table-style-${preset.id}', preset.label,
          () => _applyTableStylePreset(preset));
      button.classList.add('tw-editor__table-style');
      button.replaceChildren(_tableStylePreview(preset));
      gallery.appendChild(button);
    }
    final shading = _drawingColorInput('table-shading-color', 'Sombreamento',
        (color) => _setSelectedCellShading(color))
      ..setAttribute('value', '#d9e2f3');
    final borderWidth = _selectField(
        'tw-table-border-width',
        const [
          ('0.25', '¼ pt'),
          ('0.5', '½ pt'),
          ('0.75', '¾ pt'),
          ('1', '1 pt'),
          ('1.5', '1½ pt'),
          ('2.25', '2¼ pt'),
          ('3', '3 pt'),
        ],
        value: '0.5')
      ..setAttribute('aria-label', 'Espessura da caneta')
      ..className = 'tw-editor__ribbon-select';
    final borderColor = _document.createElement('input') as web.HTMLInputElement
      ..type = 'color'
      ..value = '#000000'
      ..className = 'tw-editor__color-command'
      ..setAttribute('aria-label', 'Cor da caneta')
      ..setAttribute('title', 'Cor da caneta')
      ..setAttribute('data-testid', 'tw-table-border-color');
    _interaction.tableBorderWidth = borderWidth;
    _interaction.tableBorderColor = borderColor;
    web.HTMLButtonElement border(
            String id, String label, TableBorderPreset p) =>
        _commandCallback('table-borders-$id', label, () => _applyBorders(p));
    final borderRows = _element('div', 'tw-editor__ribbon-rows')
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(borderWidth)
        ..appendChild(borderColor))
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(border('all', 'Todas as bordas', TableBorderPreset.all))
        ..appendChild(
            border('outside', 'Bordas externas', TableBorderPreset.outside))
        ..appendChild(
            border('inside', 'Bordas internas', TableBorderPreset.inside))
        ..appendChild(border('none', 'Sem borda', TableBorderPreset.none)))
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(border('top', 'Borda superior', TableBorderPreset.top))
        ..appendChild(
            border('bottom', 'Borda inferior', TableBorderPreset.bottom))
        ..appendChild(border('left', 'Borda esquerda', TableBorderPreset.left))
        ..appendChild(
            border('right', 'Borda direita', TableBorderPreset.right)));
    panel
      ..appendChild(_group('Estilos de Tabela', [
        gallery,
        _commandCallback('table-style-clear', 'Limpar estilo', () {
          _tableOperation((state, tableId) => clearTableStyle(state, tableId));
        }, large: true),
      ]))
      ..appendChild(_group('Sombreamento', [
        _element('div', 'tw-editor__ribbon-rows')
          ..appendChild(
              _element('div', 'tw-editor__ribbon-row')..appendChild(shading))
          ..appendChild(_element('div', 'tw-editor__ribbon-row')
            ..appendChild(_commandCallback('table-shading-none', 'Sem cor',
                () => _setSelectedCellShading(null)))),
      ]))
      ..appendChild(_group('Bordas', [borderRows], modifier: 'borders'));
    return panel;
  }

  web.HTMLElement _tableStylePreview(TableStylePreset preset) {
    final preview = _element('span', 'tw-editor__table-style-preview')
      ..setAttribute('aria-hidden', 'true');
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 3; c++) {
        final cell = _element('span');
        final header =
            r == 0 && (preset.headerShading != null || preset.boldHeader);
        final band = !header &&
            preset.bandShading != null &&
            (r - (preset.headerShading != null || preset.boldHeader ? 1 : 0))
                .isEven;
        final fill = header
            ? preset.headerShading
            : band
                ? preset.bandShading
                : null;
        if (fill != null) cell.style.backgroundColor = fill;
        final color = preset.borderColor;
        cell.style.border =
            color == null ? '1px dashed #e3e6ea' : '1px solid $color';
        preview.appendChild(cell);
      }
    }
    return preview;
  }

  /// Extra groups of the existing **Layout da Tabela** tab.
  List<web.HTMLElement> _tableLayoutExtraGroups() {
    final height = _numberField('tw-table-row-height', '',
        min: '0', max: '55', step: '0.1')
      ..setAttribute('aria-label', 'Altura da linha (cm)')
      ..placeholder = 'auto'
      ..className = 'tw-editor__ribbon-number';
    final width = _numberField('tw-table-column-width', '',
        min: '0.3', max: '55', step: '0.1')
      ..setAttribute('aria-label', 'Largura da coluna (cm)')
      ..className = 'tw-editor__ribbon-number';
    _interaction.tableRowHeight = height;
    _interaction.tableColumnWidth = width;
    height.addEventListener(
        'change', ((web.Event _) => _applyRowHeightField(height.value)).toJS);
    width.addEventListener(
        'change', ((web.Event _) => _applyColumnWidthField(width.value)).toJS);
    for (final input in [height, width]) {
      input.addEventListener(
          'keydown',
          ((web.Event event) {
            if ((event as web.KeyboardEvent).key == 'Enter') {
              event.preventDefault();
              input.dispatchEvent(web.Event('change'));
              focus();
            }
          }).toJS);
    }
    final sizeRows = _element('div', 'tw-editor__ribbon-rows')
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(_element('span', 'tw-editor__ribbon-label', 'Altura'))
        ..appendChild(height)
        ..appendChild(_commandCallback(
            'table-distribute-rows', 'Distribuir linhas', _distributeRows)))
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(_element('span', 'tw-editor__ribbon-label', 'Largura'))
        ..appendChild(width)
        ..appendChild(_commandCallback(
            'table-distribute-columns', 'Distribuir colunas', () {
          _tableOperation(
              (state, tableId) => distributeTableColumns(state, tableId));
        })));
    web.HTMLButtonElement align(String v, String h, String label) =>
        _commandCallback('table-align-$v-$h', label,
            () => _alignSelectedCells(vertical: v, horizontal: h));
    final alignRows = _element(
        'div', 'tw-editor__ribbon-rows tw-editor__cell-align')
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(align('top', 'left', 'Alinhar em cima à esquerda'))
        ..appendChild(align('top', 'center', 'Alinhar em cima ao centro'))
        ..appendChild(align('top', 'right', 'Alinhar em cima à direita')))
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(align('middle', 'left', 'Centralizar à esquerda'))
        ..appendChild(align('middle', 'center', 'Centralizar'))
        ..appendChild(align('middle', 'right', 'Centralizar à direita')))
      ..appendChild(_element('div', 'tw-editor__ribbon-row')
        ..appendChild(align('bottom', 'left', 'Alinhar embaixo à esquerda'))
        ..appendChild(align('bottom', 'center', 'Alinhar embaixo ao centro'))
        ..appendChild(align('bottom', 'right', 'Alinhar embaixo à direita')));
    return [
      _group('Mesclar', [
        _command(
            'table-merge-cells', 'Mesclar células', const MergeCellsAction(),
            large: true),
      ]),
      _group('Tamanho da Célula', [
        sizeRows,
        _commandCallback('table-autofit', 'AutoAjuste', _openAutofitMenu,
            large: true),
      ]),
      _group('Alinhamento', [alignRows]),
      _group('Dados', [
        _commandCallback('table-sort', 'Classificar', _openSortDialog,
            large: true),
        _commandCallback(
            'table-to-text', 'Converter em texto', _openTableToTextDialog,
            large: true),
      ]),
    ];
  }

  // ── Selection helpers ──────────────────────────────────────────────────

  /// Grid rectangle covered by the selection (both ends in the same table),
  /// or the caret's cell.
  ({
    BlockId tableId,
    List<TableGridCell> cells,
    ({int minRow, int maxRow, int minCol, int maxCol}) region
  })? _selectedTableRegion([EditorState? current]) {
    final state = current ?? editorState;
    final focus = _tableContext(state);
    if (focus == null) return null;
    final grid = tableGridOf(state.state, focus.tableId);
    if (grid == null) return null;
    final anchorBlock = state.selection.anchor.blockId;
    final anchor = getBlock(state.state, anchorBlock) == null
        ? null
        : resolveTableContext(state.state, anchorBlock);
    TableGridCell? slotOf(BlockId cellId) {
      for (final slot in grid.cells) {
        if (slot.cell.id == cellId) return slot;
      }
      return null;
    }

    final a = anchor != null && anchor.tableId == focus.tableId
        ? slotOf(anchor.cellId)
        : null;
    final f = slotOf(focus.cellId);
    if (f == null) return null;
    final from = a ?? f;
    final region = (
      minRow: from.row < f.row ? from.row : f.row,
      maxRow: from.lastRow > f.lastRow ? from.lastRow : f.lastRow,
      minCol: from.col < f.col ? from.col : f.col,
      maxCol: from.lastCol > f.lastCol ? from.lastCol : f.lastCol,
    );
    final cells = [
      for (final slot in grid.cells)
        if (slot.row <= region.maxRow &&
            slot.lastRow >= region.minRow &&
            slot.col <= region.maxCol &&
            slot.lastCol >= region.minCol)
          slot,
    ];
    return (tableId: focus.tableId, cells: cells, region: region);
  }

  void _tableOperation(
      OperationResult Function(State state, BlockId tableId) operation) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => operation(state, region.tableId),
      selectionAfter: (_) => selection,
    ));
  }

  void _applyTableStylePreset(TableStylePreset preset) {
    _tableOperation(
        (state, tableId) => applyTableStyle(state, tableId, preset));
  }

  void _setSelectedCellShading(String? color) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final ids = [for (final slot in region.cells) slot.cell.id];
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => setCellShading(state, ids, color),
      selectionAfter: (_) => selection,
    ));
  }

  void _applyBorders(TableBorderPreset preset) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final width =
        double.tryParse(_interaction.tableBorderWidth?.value ?? '') ?? .5;
    final color = _interaction.tableBorderColor?.value ?? '#000000';
    final selection = editorState.selection;
    // A single cell selection applies the preset to the whole table, like
    // Word's Borders gallery with the caret in a table.
    final whole = region.cells.length <= 1;
    dispatch(ApplyOperationAction(
      (state) => setTableBorders(state, region.tableId, preset,
          width: width, color: color, region: whole ? null : region.region),
      selectionAfter: (_) => selection,
    ));
  }

  void _alignSelectedCells(
      {required String vertical, required String horizontal}) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final cellIds = [for (final slot in region.cells) slot.cell.id];
    final selection = editorState.selection;
    dispatch(ApplyOperationAction((state) {
      final aligned = setCellVerticalAlign(state, cellIds, vertical);
      final patches = <BlockId, Map<String, Object?>>{};
      for (final id in cellIds) {
        final cell = getBlock(aligned.state, id);
        if (cell == null) continue;
        for (final leaf in iterateLeafBlocksInDocumentOrder(aligned.state)) {
          if (!_isInside(aligned.state, leaf, id)) continue;
          patches[leaf.id] = {
            'textAlign': horizontal == 'left' ? null : horizontal
          };
        }
      }
      final result = patchBlockAttrs(aligned.state, patches);
      return OperationResult(
          state: result.state,
          dirtyIds: {...aligned.dirtyIds, ...result.dirtyIds});
    }, selectionAfter: (_) => selection));
  }

  bool _isInside(State state, Block block, BlockId ancestor) {
    var id = block.parentId;
    var guard = 0;
    while (id != null && guard++ < 64) {
      if (id == ancestor) return true;
      id = getBlock(state, id)?.parentId;
    }
    return false;
  }

  double _contentWidthPt() {
    final page = _pageConfigForState(editorState);
    final width = page.width - page.margins.left - page.margins.right;
    return width > 36 ? width : 451;
  }

  void _applyRowHeightField(String raw) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final grid = tableGridOf(editorState.state, region.tableId);
    if (grid == null) return;
    final value = double.tryParse(raw.replaceAll(',', '.'));
    final rows = [
      for (var r = region.region.minRow; r <= region.region.maxRow; r++)
        grid.rows[r].id,
    ];
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => setTableRowHeight(
          state, rows, value == null || value <= 0 ? null : value * _ptPerCm),
      selectionAfter: (_) => selection,
    ));
  }

  void _applyColumnWidthField(String raw) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    final value = double.tryParse(raw.replaceAll(',', '.'));
    if (region == null || value == null || value <= 0) return;
    final fraction = value * _ptPerCm / _contentWidthPt();
    final selection = editorState.selection;
    dispatch(ApplyOperationAction((state) {
      var current = OperationResult(state: state, dirtyIds: const {});
      final dirty = <BlockId>{};
      for (var c = region.region.minCol; c <= region.region.maxCol; c++) {
        current =
            setTableColumnWidth(current.state, region.tableId, c, fraction);
        dirty.addAll(current.dirtyIds);
      }
      return OperationResult(state: current.state, dirtyIds: dirty);
    }, selectionAfter: (_) => selection));
  }

  /// Distribuir linhas: every row of the table gets the average rendered
  /// height (as a "pelo menos" row height).
  void _distributeRows() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final grid = tableGridOf(editorState.state, region.tableId);
    if (grid == null || grid.rows.isEmpty) return;
    var total = 0.0;
    for (final row in grid.rows) {
      final element = _documentHost.blockElement(row.id);
      final height = element?.getBoundingClientRect().height ?? 0;
      total += height / (_zoom > 0 ? _zoom : 1);
    }
    var averagePt = total / grid.rows.length * 72 / 96;
    if (!averagePt.isFinite || averagePt <= 0) averagePt = 18;
    final rows = [for (final row in grid.rows) row.id];
    final selection = editorState.selection;
    dispatch(ApplyOperationAction(
      (state) => setTableRowHeight(state, rows, averagePt),
      selectionAfter: (_) => selection,
    ));
  }

  void _openAutofitMenu() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final popup = _element('div', 'tw-editor__menu-popup')
      ..setAttribute('data-testid', 'tw-table-autofit-menu');
    for (final (mode, label) in const [
      ('content', 'AutoAjuste ao conteúdo'),
      ('window', 'AutoAjuste à janela'),
      ('fixed', 'Largura fixa da coluna'),
    ]) {
      popup.appendChild(_popupButton(label, 'tw-table-autofit-$mode', () {
        _closePopup();
        _tableOperation(
            (state, tableId) => setTableAutofit(state, tableId, mode));
        focus();
      }));
    }
    _showPopupFor('table-autofit', popup);
  }

  // ── Dialogs ────────────────────────────────────────────────────────────

  void _openSortDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final state = editorState.state;
    final grid = tableGridOf(state, region.tableId)!;
    final table = getBlock(state, region.tableId)!;
    final headerRows = table.attrs['headerRowCount'];
    final hasHeaderDefault = headerRows is int && headerRows > 0;
    final header = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..checked = hasHeaderDefault
      ..setAttribute('data-testid', 'tw-sort-header');
    final column = _document.createElement('select') as web.HTMLSelectElement
      ..setAttribute('data-testid', 'tw-sort-column');
    void fillColumns() {
      while (column.firstChild != null) {
        column.removeChild(column.firstChild!);
      }
      for (var c = 0; c < grid.columns; c++) {
        var label = 'Coluna ${c + 1}';
        if (header.checked) {
          for (final slot in grid.cells) {
            if (slot.row == 0 && slot.col == c) {
              final text = blockPlainText(state, slot.cell);
              if (text.isNotEmpty) label = text;
            }
          }
        }
        column.appendChild(_document.createElement('option')
          ..setAttribute('value', '$c')
          ..textContent = label);
      }
      column.value = '${region.region.minCol}';
    }

    header.addEventListener('change', ((web.Event _) => fillColumns()).toJS);
    final type = _selectField('tw-sort-type', const [
      ('text', 'Texto'),
      ('number', 'Número'),
      ('date', 'Data'),
    ]);
    final order = _selectField('tw-sort-order', const [
      ('asc', 'Crescente'),
      ('desc', 'Decrescente'),
    ]);
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'sort',
      title: 'Classificar',
      hint: 'Classifica as linhas da tabela pela coluna escolhida.',
      fields: [
        _dialogField('Classificar por', column),
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Tipo', type))
          ..appendChild(_dialogField('Ordem', order)),
        _findOption(header, 'Minha lista tem linha de cabeçalho'),
        error,
      ],
      onApply: () {
        final before = editorState.state;
        final selection = editorState.selection;
        final sortType = switch (type.value) {
          'number' => TableSortType.number,
          'date' => TableSortType.date,
          _ => TableSortType.text,
        };
        dispatch(ApplyOperationAction(
          (state) => sortTableRows(state, region.tableId,
              column: int.tryParse(column.value) ?? 0,
              descending: order.value == 'desc',
              type: sortType,
              hasHeader: header.checked),
          selectionAfter: (_) => selection,
        ));
        if (identical(before, editorState.state)) {
          final merged = grid.cells.any((slot) => slot.rowSpan > 1);
          if (merged) {
            error.textContent =
                'Não é possível classificar linhas com células mescladas verticalmente.';
            return false;
          }
        }
        return true;
      },
    );
    fillColumns();
    column.focus();
  }

  web.HTMLSelectElement _separatorSelect(String testId) =>
      _selectField(testId, const [
        ('tab', 'Marcas de tabulação'),
        ('semicolon', 'Ponto e vírgula'),
        ('comma', 'Vírgulas'),
        ('paragraph', 'Marcas de parágrafo'),
      ]);

  TableTextSeparator _separatorOf(String value) => switch (value) {
        'semicolon' => TableTextSeparator.semicolon,
        'comma' => TableTextSeparator.comma,
        'paragraph' => TableTextSeparator.paragraph,
        _ => TableTextSeparator.tab,
      };

  void _openTableToTextDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final region = _selectedTableRegion();
    if (region == null) return;
    final separator = _separatorSelect('tw-table-to-text-separator');
    _showSimpleDialog(
      id: 'table-to-text',
      title: 'Converter tabela em texto',
      hint: 'Separar o texto com:',
      fields: [_dialogField('Separador', separator)],
      onApply: () {
        _convertTableToText(region.tableId, _separatorOf(separator.value));
        return true;
      },
    );
    separator.focus();
  }

  void _convertTableToText(BlockId tableId, TableTextSeparator separator) {
    late BlockId first;
    dispatch(ApplyOperationAction((state) {
      final result =
          convertTableToText(state, tableId, separator, productionAllocator);
      if (result == null)
        return OperationResult(state: state, dirtyIds: const {});
      first = result.firstParagraph;
      return result.result;
    }, selectionAfter: (_) {
      final caret = Position(blockId: first, offset: 0);
      return Selection(anchor: caret, focus: caret);
    }));
  }

  /// The main-tree sibling paragraphs spanned by the selection.
  List<BlockId>? _selectedSiblingParagraphs() {
    final state = editorState.state;
    final start = spanStart(state, editorState.selection);
    final end = spanEnd(state, editorState.selection);
    final first = getBlock(state, start.blockId);
    final last = getBlock(state, end.blockId);
    if (first == null || last == null || first.parentId != last.parentId) {
      return null;
    }
    final ids = <BlockId>[];
    BlockId? id = first.id;
    var guard = 0;
    while (id != null && guard++ < 10000) {
      ids.add(id);
      if (id == last.id) return ids;
      id = getBlock(state, id)?.nextSiblingId;
    }
    return null;
  }

  void _openTextToTableDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final separator = _separatorSelect('tw-text-to-table-separator');
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'text-to-table',
      title: 'Converter texto em tabela',
      hint:
          'Cada parágrafo selecionado vira uma linha; o separador define as colunas.',
      fields: [_dialogField('Separar texto em', separator), error],
      onApply: () {
        if (!_convertTextToTable(_separatorOf(separator.value))) {
          error.textContent =
              'Selecione parágrafos consecutivos do corpo do documento (fora de tabelas).';
          return false;
        }
        return true;
      },
    );
    separator.focus();
  }

  bool _convertTextToTable(TableTextSeparator separator) {
    final ids = _selectedSiblingParagraphs();
    if (ids == null) return false;
    final before = editorState.state;
    late BlockId first;
    dispatch(ApplyOperationAction((state) {
      final result =
          convertTextToTable(state, ids, separator, productionAllocator);
      if (result == null)
        return OperationResult(state: state, dirtyIds: const {});
      first = result.firstParagraph;
      return result.result;
    }, selectionAfter: (_) {
      final caret = Position(blockId: first, offset: 0);
      return Selection(anchor: caret, focus: caret);
    }));
    return !identical(before, editorState.state);
  }

  // ── Chrome sync ────────────────────────────────────────────────────────

  void _syncTableToolsChrome(
      EditorState state, TableContext? context, bool inactive) {
    const commands = [
      'table-merge-cells',
      'table-distribute-rows',
      'table-distribute-columns',
      'table-autofit',
      'table-sort',
      'table-to-text',
      'table-style-clear',
      'table-shading-none',
    ];
    final outside = inactive || context == null;
    for (final id in commands) {
      _commands[id]?.disabled = outside;
    }
    for (final entry in _commands.entries) {
      if (entry.key.startsWith('table-style-') ||
          entry.key.startsWith('table-borders-') ||
          entry.key.startsWith('table-align-')) {
        entry.value.disabled = outside;
      }
    }
    final interaction = _interaction;
    if (context == null) return;
    final region = _selectedTableRegion(state);
    _commands['table-merge-cells']?.disabled =
        outside || region == null || region.cells.length < 2;
    final table = getBlock(state.state, context.tableId);
    final style = table?.attrs['tableStyle'];
    for (final preset in tableStylePresets) {
      _setPressed('table-style-${preset.id}', style == preset.id);
    }
    final row = getBlock(state.state, context.rowId);
    final rowHeight = row?.attrs['rowHeight'];
    final heightField = interaction.tableRowHeight;
    if (heightField != null && !_isFocused(heightField)) {
      heightField.value =
          rowHeight is num ? (rowHeight / _ptPerCm).toStringAsFixed(2) : '';
    }
    final widthField = interaction.tableColumnWidth;
    if (widthField != null && !_isFocused(widthField) && table != null) {
      final grid = tableGridOf(state.state, context.tableId);
      final raw = table.attrs['columnWidths'];
      final column = region?.region.minCol ?? 0;
      if (grid != null && raw is List && column < raw.length) {
        final total = raw.fold<num>(0, (a, b) => a + (b is num ? b : 0));
        final fraction =
            total > 0 && raw[column] is num ? (raw[column] as num) / total : 0;
        widthField.value =
            (fraction * _contentWidthPt() / _ptPerCm).toStringAsFixed(2);
      }
    }
    final cell = getBlock(state.state, context.cellId);
    final vAlign = cell?.attrs['verticalAlign'] ?? 'top';
    for (final v in const ['top', 'middle', 'bottom']) {
      for (final h in const ['left', 'center', 'right']) {
        _setPressed('table-align-$v-$h', false);
      }
    }
    final block = _focusBlock(state);
    final h = switch (block?.attrs['textAlign']) {
      'center' => 'center',
      'right' => 'right',
      _ => 'left',
    };
    _setPressed('table-align-$vAlign-$h', true);
  }

  bool _isFocused(web.Element element) =>
      _document.activeElement != null &&
      identical(_document.activeElement, element);
}
