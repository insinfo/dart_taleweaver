part of taleweaver_word_editor;

// Word page/section features of the shell: the contextual "Design de
// Cabeçalho e Rodapé" tab, page-number / break / column / line-number menus,
// watermark and page color, endnote commands, their shortcuts and the
// variant-aware (first page / even page) header/footer projection of the
// paginated digital view. Model work lives in
// `editor/page_layout_actions.dart`; this file only builds chrome and
// dispatches those actions.

const double _pagePointsPerCm = 72 / 2.54;

/// Per-editor widgets the page-layout chrome keeps in sync.
class _PageLayoutUi {
  web.HTMLInputElement? titlePage;
  web.HTMLInputElement? evenAndOdd;
  web.HTMLInputElement? headerDistance;
  web.HTMLInputElement? footerDistance;
  bool installedShortcuts = false;
}

final Expando<_PageLayoutUi> _pageLayoutUis = Expando<_PageLayoutUi>();
final Expando<List<SectionLayout>> _sectionLayoutCache =
    Expando<List<SectionLayout>>();

extension _TaleweaverEditorPageLayout on TaleweaverEditor {
  _PageLayoutUi get _pageLayoutUi => _pageLayoutUis[this] ??= _PageLayoutUi();

  // ── Model queries ──────────────────────────────────────────────────────

  List<SectionLayout> _sectionLayoutsOf(State state) =>
      _sectionLayoutCache[state] ??= resolveSectionLayouts(state);

  PageLayoutContext _pageLayoutContext([EditorState? state]) {
    final s = state ?? editorState;
    return pageLayoutContextOf(s.state, s.selection);
  }

  SectionLayout _activeSectionLayout([EditorState? state]) {
    final s = state ?? editorState;
    final layouts = _sectionLayoutsOf(s.state);
    final index =
        _pageLayoutContext(s).sectionIndex.clamp(0, layouts.length - 1);
    return layouts[index];
  }

  Map<String, dynamic> _activeSectionAttrs() {
    final block = getBlock(editorState.state, _pageLayoutContext().ownerId);
    return block == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.of(block.attrs);
  }

  /// Usable text width of the active section, in points.
  double _activeContentWidth() {
    final page = _pageConfigForState(editorState);
    final width = page.width - page.margins.left - page.margins.right;
    return width > 36 ? width : 451;
  }

  // ── Digital pagination projection ──────────────────────────────────────

  /// Profile of an explicit [section] with its header/footer variants and
  /// page numbering ([fallback] reads the legacy attributes when the section
  /// is not resolvable).
  WordPaginationSectionProfile _sectionPageProfile(
    EditorState state,
    Block section,
    WordPaginationMetrics metrics,
    BlockId? Function(String attr) fallback,
  ) {
    SectionLayout? layout;
    for (final candidate in _sectionLayoutsOf(state.state)) {
      if (candidate.sectionId == section.id) layout = candidate;
    }
    if (layout == null) {
      return WordPaginationSectionProfile(
        sectionId: section.id,
        metrics: metrics,
        headerBodyId: fallback('headerBlockId'),
        footerBodyId: fallback('footerBlockId'),
      );
    }
    final options = documentPageOptions(state.state);
    return WordPaginationSectionProfile(
      sectionId: section.id,
      metrics: metrics,
      headerBodyId: layout.template('header', templateVariantDefault),
      footerBodyId: layout.template('footer', templateVariantDefault),
      firstHeaderBodyId: layout.template('header', templateVariantFirst),
      firstFooterBodyId: layout.template('footer', templateVariantFirst),
      evenHeaderBodyId: layout.template('header', templateVariantEven),
      evenFooterBodyId: layout.template('footer', templateVariantEven),
      titlePage: layout.titlePage,
      evenAndOddHeaders: options.evenAndOddHeaders,
      pageNumberFormat: layout.pageNumberFormat,
      pageNumberStart: layout.pageNumberStart,
    );
  }

  /// Root (section-less) document: the template shown on [pageNumber].
  BlockId? _rootTemplateForPage(
      EditorState state, String region, int pageNumber) {
    final layout = _sectionLayoutsOf(state.state).first;
    final label = (layout.pageNumberStart ?? 1) + pageNumber - 1;
    return templateForPage(
      layout,
      region,
      evenAndOddHeaders: documentPageOptions(state.state).evenAndOddHeaders,
      localPageIndex: pageNumber - 1,
      pageNumber: label,
    );
  }

  ({int number, String format}) _rootPageLabel(
      EditorState state, int pageNumber) {
    final layout = _sectionLayoutsOf(state.state).first;
    return (
      number: (layout.pageNumberStart ?? 1) + pageNumber - 1,
      format: layout.pageNumberFormat,
    );
  }

  /// The template the editable header/footer surface shows: the one being
  /// edited, else the variant of the active section's first page.
  BlockId? _editableTemplateId(EditorState state, String region) {
    final ctx = _pageLayoutContext(state);
    final layouts = _sectionLayoutsOf(state.state);
    final layout = layouts[ctx.sectionIndex.clamp(0, layouts.length - 1)];
    if (ctx.inTemplate) {
      if (ctx.region == region) return ctx.templateId;
      return layout.template(region, ctx.variant ?? templateVariantDefault);
    }
    return layout.template(region,
        layout.titlePage ? templateVariantFirst : templateVariantDefault);
  }

  /// `header` / `footer` for the template body [templateId], if any.
  String? _templateRegionOf(EditorState state, BlockId templateId) {
    for (final block in iterateBlocksInDocumentOrder(state.state)) {
      if (block.type != 'section' && block.id != state.state.rootId) continue;
      for (final region in templateRegions) {
        for (final variant in templateVariants) {
          if (block.attrs[templateAttrKey(region, variant)] ==
              templateId.value) {
            return region;
          }
        }
      }
    }
    return null;
  }

  /// Contextual tab, option checkboxes and page color.
  void _syncPageLayoutChrome(EditorState state) {
    final ctx = _pageLayoutContext(state);
    final inTemplate = ctx.inTemplate;
    final was = root.classList.contains('tw-editor--in-header-footer');
    root.classList.toggle('tw-editor--in-header-footer', inTemplate);
    if (inTemplate && !was) _activateTab('header-footer');
    if (!inTemplate && _activeTab == 'header-footer') _activateTab('home');

    final layouts = _sectionLayoutsOf(state.state);
    final layout = layouts[ctx.sectionIndex.clamp(0, layouts.length - 1)];
    final options = documentPageOptions(state.state);
    final ui = _pageLayoutUi;
    ui.titlePage?.checked = layout.titlePage;
    ui.evenAndOdd?.checked = options.evenAndOddHeaders;
    String cm(double? points, double fallback) =>
        ((points ?? fallback) / _pagePointsPerCm).toStringAsFixed(2);
    final page = _pageConfigForState(state);
    if (ui.headerDistance != null &&
        _document.activeElement != ui.headerDistance) {
      ui.headerDistance!.value =
          cm(layout.headerDistance, page.headerFooterGap);
    }
    if (ui.footerDistance != null &&
        _document.activeElement != ui.footerDistance) {
      ui.footerDistance!.value =
          cm(layout.footerDistance, page.headerFooterGap);
    }
    final region = ctx.region ?? 'header';
    final variant = ctx.variant ?? templateVariantDefault;
    final linked = inTemplate &&
        ctx.sectionIndex > 0 &&
        !layout.ownsTemplate(region, variant);
    _setPressed('hf-link-previous', linked);
    _commands['hf-link-previous']?.disabled =
        !inTemplate || ctx.sectionIndex == 0;

    final color = options.pageColor;
    root.classList.toggle('tw-editor--page-color', color != null);
    if (color != null) {
      root.style.setProperty('--tw-page-color', color);
    } else {
      root.style.removeProperty('--tw-page-color');
    }
  }

  // ── Shortcuts ──────────────────────────────────────────────────────────

  /// Ctrl+Alt+D (nota de fim), Ctrl+Alt+F (nota de rodapé) and
  /// Ctrl+Shift+Enter (quebra de coluna).
  void _installPageLayoutShortcuts() {
    final ui = _pageLayoutUi;
    if (ui.installedShortcuts) return;
    ui.installedShortcuts = true;
    root.addEventListener(
        'keydown',
        ((web.Event event) {
          if (event.isA<web.KeyboardEvent>()) {
            _onPageLayoutShortcut(event as web.KeyboardEvent);
          }
        }).toJS,
        true.toJS);
  }

  void _onPageLayoutShortcut(web.KeyboardEvent key) {
    if (_destroyed || key.defaultPrevented || key.isComposing) return;
    if (_mode != TaleweaverEditorMode.editor) return;
    final target = key.target;
    if (target == null || !target.isA<web.Node>()) return;
    final node = target as web.Node;
    if (!documentSurface.contains(node) &&
        !_headerSurface.contains(node) &&
        !_footerSurface.contains(node)) {
      return;
    }
    final ctrl = key.ctrlKey || key.metaKey;
    EditorAction? action;
    if (ctrl && key.altKey && !key.shiftKey && key.code == 'KeyD') {
      action = const InsertEndnoteAction();
    } else if (ctrl && key.altKey && !key.shiftKey && key.code == 'KeyF') {
      action = const InsertFootnoteAction();
    } else if (ctrl &&
        key.shiftKey &&
        !key.altKey &&
        (key.key == 'Enter' || key.code == 'Enter')) {
      action = const ColumnBreakAction();
    }
    if (action == null) return;
    key.preventDefault();
    key.stopPropagation();
    dispatch(action);
  }

  // ── Ribbon pieces ──────────────────────────────────────────────────────

  web.HTMLElement _pageNumberMenuCommand() => _commandCallback(
      'page-number-menu', 'Número de Página', _openPageNumberMenu,
      large: true);

  List<web.HTMLElement> _noteCommands() => [
        _command('endnote', 'Inserir nota de fim (Ctrl+Alt+D)',
            const InsertEndnoteAction(),
            large: true),
        _commandCallback('next-note', 'Próxima nota', _openNextNoteMenu,
            large: true),
        _commandCallback(
            'convert-notes', 'Converter notas', _openConvertNotesMenu,
            large: true),
      ];

  web.HTMLElement _pageLayoutBreaksGroup() => _group('Configurar seção', [
        _commandCallback('breaks-menu', 'Quebras', _openBreaksMenu,
            large: true),
        _commandCallback('columns-menu', 'Colunas', _openColumnsMenu,
            large: true),
        _commandCallback(
            'line-numbers-menu', 'Números de linha', _openLineNumbersMenu,
            large: true),
        _commandCallback('page-number-format', 'Formatar números de página',
            _openPageNumberFormatDialog,
            large: true),
      ]);

  web.HTMLElement _pageBackgroundGroup() => _group('Plano de fundo da página', [
        _commandCallback('watermark', 'Marca d\'água', _openWatermarkDialog,
            large: true),
        _commandCallback('page-color', 'Cor da página', _openPageColorMenu,
            large: true),
      ]);

  web.HTMLElement _checkboxOption(
      String testId, String label, void Function(bool checked) onChange,
      {required void Function(web.HTMLInputElement input) register}) {
    final input = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..setAttribute('data-testid', testId);
    register(input);
    input.addEventListener(
        'change',
        ((web.Event _) {
          if (_mode != TaleweaverEditorMode.editor) return;
          _restoreRibbonSelection();
          onChange(input.checked);
        }).toJS);
    final wrapper = _element('label', 'tw-editor__ribbon-option')
      ..appendChild(input)
      ..appendChild(_element('span', null, label));
    return wrapper;
  }

  web.HTMLElement _distanceField(
      String testId, String label, void Function(double points) onChange,
      {required void Function(web.HTMLInputElement input) register}) {
    final input = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '0'
      ..max = '20'
      ..step = '0.1'
      ..setAttribute('aria-label', label)
      ..setAttribute('data-testid', testId);
    register(input);
    input.addEventListener(
        'change',
        ((web.Event _) {
          if (_mode != TaleweaverEditorMode.editor) return;
          final value = double.tryParse(input.value.replaceAll(',', '.'));
          if (value == null || !value.isFinite || value < 0) return;
          _restoreRibbonSelection();
          onChange(_round2(value * _pagePointsPerCm));
        }).toJS);
    return _element('label', 'tw-editor__ribbon-option')
      ..appendChild(_element('span', null, label))
      ..appendChild(input);
  }

  /// The contextual "Design de Cabeçalho e Rodapé" tab.
  web.HTMLElement _headerFooterDesignPanel() {
    final ui = _pageLayoutUi;
    final panel = _panel('header-footer');
    panel
      ..appendChild(_group('Cabeçalho e Rodapé', [
        _command('hf-edit-header', 'Cabeçalho',
            const EditHeaderFooterAction('header'),
            large: true),
        _command(
            'hf-edit-footer', 'Rodapé', const EditHeaderFooterAction('footer'),
            large: true),
        _commandCallback(
            'hf-page-number', 'Número de Página', _openPageNumberMenu,
            large: true),
      ]))
      ..appendChild(_group('Navegação', [
        _commandCallback('hf-go-header', 'Ir para Cabeçalho', () {
          final ctx = _pageLayoutContext();
          dispatch(EditHeaderFooterAction('header',
              variant: ctx.variant ?? templateVariantDefault));
        }, large: true),
        _commandCallback('hf-go-footer', 'Ir para Rodapé', () {
          final ctx = _pageLayoutContext();
          dispatch(EditHeaderFooterAction('footer',
              variant: ctx.variant ?? templateVariantDefault));
        }, large: true),
        _command('hf-previous', 'Anterior',
            const GoToAdjacentHeaderFooterAction(next: false),
            large: true),
        _command('hf-next', 'Próximo',
            const GoToAdjacentHeaderFooterAction(next: true),
            large: true),
        _commandCallback('hf-link-previous', 'Vincular ao Anterior', () {
          final ctx = _pageLayoutContext();
          if (!ctx.inTemplate || ctx.sectionIndex == 0) return;
          final layout = _activeSectionLayout();
          final region = ctx.region ?? 'header';
          final variant = ctx.variant ?? templateVariantDefault;
          dispatch(LinkHeaderFooterToPreviousAction(region,
              variant: variant, link: layout.ownsTemplate(region, variant)));
        }, large: true),
      ]))
      ..appendChild(_group('Opções', [
        _checkboxOption(
            'tw-hf-title-page',
            'Primeira página diferente',
            (checked) =>
                dispatch(SetSectionLayoutAction({'titlePage': checked})),
            register: (input) => ui.titlePage = input),
        _checkboxOption(
            'tw-hf-even-odd',
            'Páginas pares e ímpares diferentes',
            (checked) => dispatch(
                SetDocumentPageOptionsAction({'evenAndOddHeaders': checked})),
            register: (input) => ui.evenAndOdd = input),
      ]))
      ..appendChild(_group('Posição', [
        _distanceField(
            'tw-hf-header-distance',
            'Cabeçalho a partir da parte superior (cm)',
            (points) =>
                dispatch(SetSectionLayoutAction({'headerDistance': points})),
            register: (input) => ui.headerDistance = input),
        _distanceField(
            'tw-hf-footer-distance',
            'Rodapé a partir da parte inferior (cm)',
            (points) =>
                dispatch(SetSectionLayoutAction({'footerDistance': points})),
            register: (input) => ui.footerDistance = input),
      ]))
      ..appendChild(_group('Fechar', [
        _command('hf-close', 'Fechar Cabeçalho e Rodapé',
            const CloseHeaderFooterAction(),
            large: true),
      ]));
    return panel;
  }

  // ── Menus ──────────────────────────────────────────────────────────────

  void _menu(String commandId, String testId,
      List<(String label, String id, void Function() run)> items) {
    if (_mode != TaleweaverEditorMode.editor) return;
    final popup = _element('div', 'tw-editor__menu-popup')
      ..setAttribute('data-testid', testId);
    for (final (label, id, run) in items) {
      if (id.isEmpty) {
        popup.appendChild(_element('div', 'tw-editor__popup-heading', label));
        continue;
      }
      popup.appendChild(_popupButton(label, id, () {
        _closePopup();
        _restoreRibbonSelection();
        run();
        focus();
      }));
    }
    _showPopupFor(commandId, popup);
  }

  void _openPageNumberMenu() {
    void at(String position, String align) =>
        dispatch(InsertPageNumberAtAction(position, align: align));
    final command = _commands.containsKey('hf-page-number') &&
            root.classList.contains('tw-editor--in-header-footer')
        ? 'hf-page-number'
        : 'page-number-menu';
    _menu(command, 'tw-page-number-menu', [
      ('Início da Página', '', () {}),
      (
        'Simples — esquerda',
        'tw-page-number-top-start',
        () => at('top', 'left')
      ),
      (
        'Simples — centro',
        'tw-page-number-top-center',
        () => at('top', 'center')
      ),
      ('Simples — direita', 'tw-page-number-top-end', () => at('top', 'right')),
      ('Fim da Página', '', () {}),
      (
        'Simples — esquerda',
        'tw-page-number-bottom-start',
        () => at('bottom', 'left')
      ),
      (
        'Simples — centro',
        'tw-page-number-bottom-center',
        () => at('bottom', 'center')
      ),
      (
        'Simples — direita',
        'tw-page-number-bottom-end',
        () => at('bottom', 'right')
      ),
      ('Margens da Página', '', () {}),
      (
        'Margem direita (no cabeçalho)',
        'tw-page-number-margin-end',
        () => at('top', 'right')
      ),
      (
        'Posição Atual',
        'tw-page-number-current',
        () => dispatch(const InsertPageNumberAction())
      ),
      (
        'Formatar Números de Página...',
        'tw-page-number-format',
        _openPageNumberFormatDialog
      ),
    ]);
  }

  void _openBreaksMenu() {
    _menu('breaks-menu', 'tw-breaks-menu', [
      ('Quebras de página', '', () {}),
      ('Página', 'tw-break-page', () => dispatch(const PageBreakAction())),
      (
        'Coluna (Ctrl+Shift+Enter)',
        'tw-break-column',
        () => dispatch(const ColumnBreakAction())
      ),
      ('Quebras de seção', '', () {}),
      (
        'Próxima Página',
        'tw-break-section-next',
        () =>
            dispatch(const InsertSectionBreakOfTypeAction(sectionBreakNextPage))
      ),
      (
        'Contínua',
        'tw-break-section-continuous',
        () => dispatch(
            const InsertSectionBreakOfTypeAction(sectionBreakContinuous))
      ),
      (
        'Página Par',
        'tw-break-section-even',
        () =>
            dispatch(const InsertSectionBreakOfTypeAction(sectionBreakEvenPage))
      ),
      (
        'Página Ímpar',
        'tw-break-section-odd',
        () =>
            dispatch(const InsertSectionBreakOfTypeAction(sectionBreakOddPage))
      ),
    ]);
  }

  /// Applies a column preset; [ratios] gives unequal widths.
  void _applyColumns(int count, {List<double>? ratios}) {
    const gap = 36.0;
    if (ratios == null) {
      dispatch(SetSectionLayoutAction({
        'columnCount': count,
        'columnGap': count > 1 ? gap : null,
        'columnWidths': null,
        'columnSpacings': null,
      }));
      return;
    }
    final available = _activeContentWidth() - gap * (count - 1);
    final total = ratios.fold<double>(0, (a, b) => a + b);
    dispatch(SetSectionLayoutAction({
      'columnCount': count,
      'columnGap': gap,
      'columnWidths': [for (final r in ratios) _round2(available * r / total)],
      'columnSpacings': [for (var i = 0; i < count - 1; i++) gap],
    }));
  }

  void _openColumnsMenu() {
    _menu('columns-menu', 'tw-columns-menu', [
      ('Uma', 'tw-columns-1', () => _applyColumns(1)),
      ('Duas', 'tw-columns-2', () => _applyColumns(2)),
      ('Três', 'tw-columns-3', () => _applyColumns(3)),
      (
        'Esquerda',
        'tw-columns-left',
        () => _applyColumns(2, ratios: const [1, 2])
      ),
      (
        'Direita',
        'tw-columns-right',
        () => _applyColumns(2, ratios: const [2, 1])
      ),
      ('Mais Colunas...', 'tw-columns-more', _openMoreColumnsDialog),
    ]);
  }

  void _openLineNumbersMenu() {
    void mode(String? value) {
      final current =
          LineNumbering.fromAttr(_activeSectionAttrs()['lineNumbering']) ??
              const LineNumbering();
      dispatch(SetSectionLayoutAction({
        'lineNumbering': value == null
            ? null
            : LineNumbering(
                mode: value,
                countBy: current.countBy,
                start: current.start,
                distance: current.distance,
              ).toAttr(),
      }));
    }

    _menu('line-numbers-menu', 'tw-line-numbers-menu', [
      ('Nenhum', 'tw-line-numbers-none', () => mode(null)),
      (
        'Contínuo',
        'tw-line-numbers-continuous',
        () => mode(lineNumberingContinuous)
      ),
      (
        'Reiniciar Cada Página',
        'tw-line-numbers-page',
        () => mode(lineNumberingRestartPage)
      ),
      (
        'Reiniciar Cada Seção',
        'tw-line-numbers-section',
        () => mode(lineNumberingRestartSection)
      ),
      (
        'Opções de Numeração de Linha...',
        'tw-line-numbers-options',
        _openLineNumberingDialog
      ),
    ]);
  }

  void _openNextNoteMenu() {
    _menu('next-note', 'tw-next-note-menu', [
      (
        'Próxima Nota de Rodapé',
        'tw-note-next-footnote',
        () => dispatch(const GoToNoteAction(next: true, kind: 'footnote'))
      ),
      (
        'Nota de Rodapé Anterior',
        'tw-note-previous-footnote',
        () => dispatch(const GoToNoteAction(next: false, kind: 'footnote'))
      ),
      (
        'Próxima Nota de Fim',
        'tw-note-next-endnote',
        () => dispatch(const GoToNoteAction(next: true, kind: 'endnote'))
      ),
      (
        'Nota de Fim Anterior',
        'tw-note-previous-endnote',
        () => dispatch(const GoToNoteAction(next: false, kind: 'endnote'))
      ),
    ]);
  }

  void _openConvertNotesMenu() {
    _menu('convert-notes', 'tw-convert-notes-menu', [
      (
        'Converter esta nota em nota de fim',
        'tw-convert-note-endnote',
        () => dispatch(const ConvertNotesAction(toEndnote: true))
      ),
      (
        'Converter esta nota em nota de rodapé',
        'tw-convert-note-footnote',
        () => dispatch(const ConvertNotesAction(toEndnote: false))
      ),
      (
        'Converter todas as notas de rodapé em notas de fim',
        'tw-convert-all-endnote',
        () => dispatch(const ConvertNotesAction(toEndnote: true, all: true))
      ),
      (
        'Converter todas as notas de fim em notas de rodapé',
        'tw-convert-all-footnote',
        () => dispatch(const ConvertNotesAction(toEndnote: false, all: true))
      ),
    ]);
  }

  void _openPageColorMenu() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final popup = _element('div', 'tw-editor__menu-popup')
      ..setAttribute('data-testid', 'tw-page-color-menu');
    void apply(String? color) {
      _closePopup();
      _restoreRibbonSelection();
      dispatch(SetDocumentPageOptionsAction({'pageColor': color}));
      focus();
    }

    for (final (label, color) in const [
      ('Creme', '#fff8dc'),
      ('Azul-claro', '#e8f1fb'),
      ('Verde-claro', '#eaf6ea'),
      ('Cinza-claro', '#f2f2f2'),
      ('Amarelo-claro', '#fffbe0'),
    ]) {
      popup.appendChild(_popupButton(
          label, 'tw-page-color-${color.substring(1)}', () => apply(color))
        ..style.setProperty('border-left', '14px solid $color'));
    }
    final custom = _document.createElement('input') as web.HTMLInputElement
      ..type = 'color'
      ..value = documentPageOptions(editorState.state).pageColor ?? '#ffffff'
      ..setAttribute('aria-label', 'Mais cores')
      ..setAttribute('data-testid', 'tw-page-color-custom');
    custom.addEventListener(
        'change', ((web.Event _) => apply(custom.value)).toJS);
    popup
      ..appendChild(_element('label', 'tw-editor__popup-heading', 'Mais cores')
        ..appendChild(custom))
      ..appendChild(
          _popupButton('Sem Cor', 'tw-page-color-none', () => apply(null)));
    _showPopupFor('page-color', popup);
  }

  // ── Dialogs ────────────────────────────────────────────────────────────

  void _openPageNumberFormatDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final layout = _activeSectionLayout();
    final format = _selectField(
        'tw-page-number-format-style',
        const [
          ('decimal', '1, 2, 3, ...'),
          ('lower-roman', 'i, ii, iii, ...'),
          ('upper-roman', 'I, II, III, ...'),
          ('lower-alpha', 'a, b, c, ...'),
          ('upper-alpha', 'A, B, C, ...'),
        ],
        value: layout.pageNumberFormat);
    final mode = _selectField(
        'tw-page-number-format-mode',
        const [
          ('continue', 'Continuar da seção anterior'),
          ('start', 'Iniciar em'),
        ],
        value: layout.pageNumberStart == null ? 'continue' : 'start');
    final start = _numberField(
        'tw-page-number-format-start', '${layout.pageNumberStart ?? 1}',
        min: '0', max: '32767');
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'page-number-format',
      title: 'Formatar Números de Página',
      hint: 'Vale para a seção atual: campos PÁGINA, cabeçalhos, rodapés e '
          'referências cruzadas usam este formato.',
      fields: [
        _dialogField('Formato do número', format),
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Numeração de página', mode))
          ..appendChild(_dialogField('Iniciar em', start)),
        error,
      ],
      onApply: () {
        int? first;
        if (mode.value == 'start') {
          first = int.tryParse(start.value);
          if (first == null || first < 0) {
            error.textContent = 'Informe um número inicial válido.';
            return false;
          }
        }
        _restoreRibbonSelection();
        dispatch(SetSectionLayoutAction({
          'pageNumberFormat': format.value,
          'pageNumberStart': first,
        }));
        return true;
      },
    );
  }

  void _openMoreColumnsDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final attrs = _activeSectionAttrs();
    final rawCount = attrs['columnCount'];
    final currentCount =
        rawCount is num && rawCount >= 1 ? rawCount.toInt() : 1;
    final gapRaw = attrs['columnGap'];
    final gap = gapRaw is num && gapRaw >= 0 ? gapRaw.toDouble() : 36.0;
    final unequal = sectionColumnWidths(attrs);
    final contentWidth = _activeContentWidth();
    String cm(double points) => (points / _pagePointsPerCm).toStringAsFixed(2);

    final count =
        _numberField('tw-columns-count', '$currentCount', min: '1', max: '13');
    final line = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..checked = attrs['columnRule'] is Map
      ..setAttribute('data-testid', 'tw-columns-line');
    final equal = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..checked = unequal == null
      ..setAttribute('data-testid', 'tw-columns-equal');
    final table = _element('div', 'tw-editor__columns-table')
      ..setAttribute('data-testid', 'tw-columns-widths');
    final widthInputs = <web.HTMLInputElement>[];
    final spacingInputs = <web.HTMLInputElement>[];

    void rebuild() {
      while (table.firstChild != null) {
        table.removeChild(table.firstChild!);
      }
      widthInputs.clear();
      spacingInputs.clear();
      final n = (int.tryParse(count.value) ?? 1).clamp(1, 13);
      final equalWidth = (contentWidth - gap * (n - 1)) / n;
      for (var i = 0; i < n; i++) {
        final w = unequal != null && unequal.widths.length == n
            ? unequal.widths[i]
            : equalWidth;
        final s = unequal != null && unequal.widths.length == n && i < n - 1
            ? unequal.spacings[i]
            : gap;
        final width = _numberField('tw-columns-width-$i', cm(w),
            min: '0.5', max: '60', step: '0.01')
          ..disabled = equal.checked && i > 0;
        final spacing = _numberField('tw-columns-spacing-$i', cm(s),
            min: '0', max: '20', step: '0.01')
          ..disabled = (equal.checked && i > 0) || i == n - 1;
        widthInputs.add(width);
        spacingInputs.add(spacing);
        table.appendChild(_element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Coluna ${i + 1}: largura (cm)', width))
          ..appendChild(_dialogField('Espaçamento (cm)', spacing)));
      }
    }

    rebuild();
    count.addEventListener('change', ((web.Event _) => rebuild()).toJS);
    equal.addEventListener('change', ((web.Event _) => rebuild()).toJS);
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    _showSimpleDialog(
      id: 'columns',
      title: 'Colunas',
      hint: 'Número de colunas, larguras, espaçamento e linha entre colunas '
          'da seção atual.',
      fields: [
        _dialogField('Número de colunas', count),
        _element('label', 'tw-editor__ribbon-option')
          ..appendChild(line)
          ..appendChild(_element('span', null, 'Linha entre colunas')),
        _element('label', 'tw-editor__ribbon-option')
          ..appendChild(equal)
          ..appendChild(_element('span', null, 'Colunas de mesma largura')),
        table,
        error,
      ],
      onApply: () {
        final n = int.tryParse(count.value);
        if (n == null || n < 1 || n > 13) {
          error.textContent = 'Informe de 1 a 13 colunas.';
          return false;
        }
        double? read(web.HTMLInputElement input) {
          final v = double.tryParse(input.value.replaceAll(',', '.'));
          return v == null || !v.isFinite || v < 0
              ? null
              : _round2(v * _pagePointsPerCm);
        }

        final firstSpacing =
            spacingInputs.isEmpty ? null : read(spacingInputs.first);
        final spacing = n > 1 ? (firstSpacing ?? gap) : gap;
        final rule = line.checked && n > 1
            ? {'width': 1.0, 'style': 'solid', 'color': '#000000'}
            : null;
        final out = <String, dynamic>{
          'columnCount': n,
          'columnGap': n > 1 ? spacing : null,
          'columnRule': rule,
          'columnWidths': null,
          'columnSpacings': null,
        };
        if (!equal.checked && n > 1) {
          final widths = <double>[];
          final spacings = <double>[];
          for (var i = 0; i < n; i++) {
            final w = read(widthInputs[i]);
            if (w == null || w <= 0) {
              error.textContent = 'Informe larguras positivas para as colunas.';
              return false;
            }
            widths.add(w);
            if (i < n - 1) spacings.add(read(spacingInputs[i]) ?? spacing);
          }
          final total = widths.fold<double>(0, (a, b) => a + b) +
              spacings.fold<double>(0, (a, b) => a + b);
          if (total > contentWidth + 1) {
            error.textContent = 'As colunas e espaçamentos excedem a largura '
                'do texto (${cm(contentWidth)} cm).';
            return false;
          }
          out['columnWidths'] = widths;
          out['columnSpacings'] = spacings;
        }
        _restoreRibbonSelection();
        dispatch(SetSectionLayoutAction(out));
        return true;
      },
    );
  }

  void _openLineNumberingDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final current =
        LineNumbering.fromAttr(_activeSectionAttrs()['lineNumbering']);
    final enabled = _document.createElement('input') as web.HTMLInputElement
      ..type = 'checkbox'
      ..checked = current != null
      ..setAttribute('data-testid', 'tw-line-numbering-enabled');
    final value = current ?? const LineNumbering();
    final start = _numberField('tw-line-numbering-start', '${value.start}',
        min: '1', max: '32767');
    final countBy = _numberField(
        'tw-line-numbering-count-by', '${value.countBy}',
        min: '1', max: '100');
    final distance = _numberField('tw-line-numbering-distance',
        (value.distance / _pagePointsPerCm).toStringAsFixed(2),
        min: '0', max: '5', step: '0.01');
    final mode = _selectField(
        'tw-line-numbering-mode',
        const [
          (lineNumberingRestartPage, 'Reiniciar cada página'),
          (lineNumberingRestartSection, 'Reiniciar cada seção'),
          (lineNumberingContinuous, 'Contínuo'),
        ],
        value: value.mode);
    _showSimpleDialog(
      id: 'line-numbering',
      title: 'Números de Linha',
      hint: 'Exibidos no layout de impressão e no PDF, na margem esquerda.',
      fields: [
        _element('label', 'tw-editor__ribbon-option')
          ..appendChild(enabled)
          ..appendChild(_element('span', null, 'Adicionar numeração de linha')),
        _element('div', 'tw-editor__page-setup-fields')
          ..appendChild(_dialogField('Iniciar em', start))
          ..appendChild(_dialogField('Intervalo', countBy))
          ..appendChild(_dialogField('Distância do texto (cm)', distance)),
        _dialogField('Numeração', mode),
      ],
      onApply: () {
        _restoreRibbonSelection();
        if (!enabled.checked) {
          dispatch(const SetSectionLayoutAction({'lineNumbering': null}));
          return true;
        }
        final d = double.tryParse(distance.value.replaceAll(',', '.'));
        dispatch(SetSectionLayoutAction({
          'lineNumbering': LineNumbering(
            mode: mode.value,
            start: (int.tryParse(start.value) ?? 1).clamp(1, 32767),
            countBy: (int.tryParse(countBy.value) ?? 1).clamp(1, 100),
            distance: d == null || !d.isFinite || d < 0
                ? 18
                : _round2(d * _pagePointsPerCm),
          ).toAttr(),
        }));
        return true;
      },
    );
  }

  void _openWatermarkDialog() {
    if (_mode != TaleweaverEditorMode.editor) return;
    final options = documentPageOptions(editorState.state);
    final preset = _selectField(
        'tw-watermark-preset',
        const [
          ('', 'Sem marca d\'água'),
          ('CONFIDENCIAL', 'CONFIDENCIAL'),
          ('RASCUNHO', 'RASCUNHO'),
          ('URGENTE', 'URGENTE'),
          ('NÃO COPIAR', 'NÃO COPIAR'),
          ('AMOSTRA', 'AMOSTRA'),
        ],
        value: options.watermarkText ?? '');
    final text = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..maxLength = 60
      ..value = options.watermarkText ?? ''
      ..setAttribute('aria-label', 'Texto')
      ..setAttribute('data-testid', 'tw-watermark-text');
    final color = _document.createElement('input') as web.HTMLInputElement
      ..type = 'color'
      ..value = options.watermarkColor.length == 7
          ? options.watermarkColor
          : '#c0c0c0'
      ..setAttribute('aria-label', 'Cor')
      ..setAttribute('data-testid', 'tw-watermark-color');
    preset.addEventListener(
        'change', ((web.Event _) => text.value = preset.value).toJS);
    _showSimpleDialog(
      id: 'watermark',
      title: 'Marca d\'água',
      hint: 'Texto diagonal semitransparente atrás do conteúdo de todas as '
          'páginas (layout de impressão e PDF).',
      fields: [
        _dialogField('Modelo', preset),
        _dialogField('Texto', text),
        _dialogField('Cor', color),
      ],
      onApply: () {
        _restoreRibbonSelection();
        final value = text.value.trim();
        dispatch(SetDocumentPageOptionsAction({
          'watermarkText': value.isEmpty ? null : value,
          'watermarkColor': value.isEmpty ? null : color.value,
        }));
        return true;
      },
    );
  }
}
