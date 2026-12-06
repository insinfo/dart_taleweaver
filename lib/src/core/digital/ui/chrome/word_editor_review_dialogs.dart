part of taleweaver_word_editor;

/// Ribbon panels (Revisão, Exibir) and dialogs (Contar palavras, Idioma,
/// Nome de usuário, Zoom) of the review / view experience.
extension _TaleweaverEditorReviewChrome on TaleweaverEditor {
  /// A ribbon command with a specific icon and, for small buttons, a
  /// visible label (Word's labelled small buttons).
  web.HTMLButtonElement _reviewCommand(
    String id,
    String label,
    void Function() callback, {
    TaleweaverEditorIcon? icon,
    bool large = false,
  }) {
    final button = _commandCallback(id, label, callback, large: large);
    if (icon != null) {
      final glyph = button.querySelector('.tw-editor__icon');
      glyph?.textContent = options.assets.iconResolver(icon);
      glyph?.setAttribute('data-tw-icon', icon.name);
    }
    if (!large) {
      button.classList.add('tw-editor__command--labeled');
      button.appendChild(_element('span', null, label));
    }
    return button;
  }

  web.HTMLElement _rows(List<web.HTMLElement> children) {
    final rows = _element('div', 'tw-editor__ribbon-rows');
    for (final child in children) {
      rows.appendChild(
          _element('div', 'tw-editor__ribbon-row')..appendChild(child));
    }
    return rows;
  }

  web.HTMLElement _buildReviewRibbonPanel() {
    final review = _review;
    final panel = _panel('review');
    final markup = _document.createElement('select') as web.HTMLSelectElement
      ..className = 'tw-editor__markup-select'
      ..setAttribute('aria-label', 'Exibir para revisão')
      ..setAttribute('data-testid', 'tw-markup-view');
    for (final choice in const [
      (TaleweaverMarkupView.simple, 'Marcação simples'),
      (TaleweaverMarkupView.all, 'Toda a marcação'),
      (TaleweaverMarkupView.none, 'Sem marcação'),
      (TaleweaverMarkupView.original, 'Original'),
    ]) {
      markup.appendChild(_document.createElement('option')
        ..setAttribute('value', choice.$1.name)
        ..textContent = choice.$2);
    }
    markup.value = review.markup.name;
    markup.addEventListener(
        'change',
        ((web.Event _) {
          final view = TaleweaverMarkupView.values
              .firstWhere((v) => v.name == markup.value);
          review.setMarkupView(view);
        }).toJS);
    review.markupSelect = markup;

    panel
      ..appendChild(_group('Revisão de Texto', [
        _reviewCommand('spellcheck', 'Ortografia',
            () => review.setSpellcheck(!review.spellcheck),
            icon: TaleweaverEditorIcon.find, large: true),
        _reviewCommand('word-count', 'Contar palavras', _openWordCountDialog,
            icon: TaleweaverEditorIcon.listNumbered, large: true),
      ]))
      ..appendChild(_group('Idioma', [
        _reviewCommand('proof-language', 'Idioma', _openLanguageDialog,
            icon: TaleweaverEditorIcon.textBox, large: true),
      ]))
      ..appendChild(_group('Comentários', [
        _reviewCommand(
            'comment-new', 'Novo comentário', review.comments.startDraft,
            icon: TaleweaverEditorIcon.textBox, large: true),
        _rows([
          _reviewCommand(
              'comment-delete', 'Excluir', review.comments.deleteActive,
              icon: TaleweaverEditorIcon.cut),
          _reviewCommand(
              'comment-delete-all', 'Excluir todos', review.comments.deleteAll,
              icon: TaleweaverEditorIcon.cut),
        ]),
        _rows([
          _reviewCommand(
              'comment-prev', 'Anterior', () => review.navigateComment(-1),
              icon: TaleweaverEditorIcon.undo),
          _reviewCommand(
              'comment-next', 'Próximo', () => review.navigateComment(1),
              icon: TaleweaverEditorIcon.redo),
        ]),
        _reviewCommand('comments-show', 'Mostrar comentários',
            () => review.setShowComments(!review.showComments),
            icon: TaleweaverEditorIcon.listBullets, large: true),
      ]))
      ..appendChild(_group('Controle', [
        _reviewCommand('track-changes', 'Controlar alterações',
            () => review.setTrackChanges(!review.trackChanges),
            icon: TaleweaverEditorIcon.underline, large: true),
        _element('div', 'tw-editor__ribbon-rows')
          ..appendChild(
              _element('div', 'tw-editor__ribbon-row')..appendChild(markup))
          ..appendChild(_element('div', 'tw-editor__ribbon-row')
            ..appendChild(_reviewCommand(
                'review-pane',
                'Painel de revisão',
                () => review
                    .setLeftPane(review.leftPane == 'review' ? null : 'review'),
                icon: TaleweaverEditorIcon.listBullets)))
          ..appendChild(_element('div', 'tw-editor__ribbon-row')
            ..appendChild(_reviewCommand(
                'user-name', 'Nome de usuário', _openUserNameDialog,
                icon: TaleweaverEditorIcon.textBox))),
      ]))
      ..appendChild(_group('Alterações', [
        _reviewCommand('accept-next', 'Aceitar e mover para a próxima',
            () => review.resolveCurrent(accept: true, moveNext: true),
            icon: TaleweaverEditorIcon.copy, large: true),
        _reviewCommand('reject-next', 'Rejeitar e mover para a próxima',
            () => review.resolveCurrent(accept: false, moveNext: true),
            icon: TaleweaverEditorIcon.cut, large: true),
        _rows([
          _reviewCommand('accept-change', 'Aceitar esta alteração',
              () => review.resolveCurrent(accept: true),
              icon: TaleweaverEditorIcon.copy),
          _reviewCommand('reject-change', 'Rejeitar esta alteração',
              () => review.resolveCurrent(accept: false),
              icon: TaleweaverEditorIcon.cut),
          _reviewCommand(
              'accept-all-stop', 'Aceitar todas e parar de controlar', () {
            dispatch(const AcceptAllSuggestionsAction());
            review.setTrackChanges(false);
          }, icon: TaleweaverEditorIcon.copy),
        ]),
        _rows([
          _command(
              'accept-all', 'Aceitar tudo', const AcceptAllSuggestionsAction())
            ..classList.add('tw-editor__command--labeled')
            ..appendChild(_element('span', null, 'Aceitar tudo')),
          _command(
              'reject-all', 'Rejeitar tudo', const RejectAllSuggestionsAction())
            ..classList.add('tw-editor__command--labeled')
            ..appendChild(_element('span', null, 'Rejeitar tudo')),
        ]),
        _rows([
          _reviewCommand(
              'change-prev', 'Anterior', () => review.navigateChange(-1),
              icon: TaleweaverEditorIcon.undo),
          _reviewCommand(
              'change-next', 'Próxima', () => review.navigateChange(1),
              icon: TaleweaverEditorIcon.redo),
        ]),
      ]));
    return panel;
  }

  web.HTMLElement _buildViewRibbonPanel() {
    final review = _review;
    final panel = _panel('view');
    panel
      ..appendChild(_group('Modos de exibição', [
        _reviewCommand('view-reading', 'Modo de leitura',
            () => review.setReadingMode(!review.readingMode),
            icon: TaleweaverEditorIcon.textBox, large: true),
        _commandCallback('view-paginated', 'Layout de impressão', () {
          review.setReadingMode(false);
          setDocumentView(TaleweaverDocumentView.paginated);
        }, large: true),
        _commandCallback('view-continuous', 'Layout web', () {
          review.setReadingMode(false);
          setDocumentView(TaleweaverDocumentView.continuous);
        }, large: true),
        _reviewCommand(
            'view-focus', 'Foco', () => review.setFocusMode(!review.focusMode),
            icon: TaleweaverEditorIcon.rectangle, large: true),
      ]))
      ..appendChild(_group('Mostrar', [
        _rows([
          _reviewCommand('rulers', 'Régua', () {
            final isHidden = root.classList.contains('tw-editor--no-rulers');
            setRulersVisible(isHidden);
          }, icon: TaleweaverEditorIcon.line),
          _reviewCommand('gridlines', 'Linhas de grade',
              () => review.setGridlines(!review.gridlines),
              icon: TaleweaverEditorIcon.table),
          _reviewCommand(
              'navigation-pane',
              'Painel de navegação',
              () => review.setLeftPane(
                  review.leftPane == 'navigation' ? null : 'navigation'),
              icon: TaleweaverEditorIcon.find),
        ]),
      ]))
      ..appendChild(_group('Zoom', [
        _reviewCommand('zoom-dialog', 'Zoom', _openZoomDialog,
            icon: TaleweaverEditorIcon.find, large: true),
        _reviewCommand('zoom-100', '100%', () => setZoom(1),
            icon: TaleweaverEditorIcon.rectangle, large: true),
        _rows([
          _reviewCommand(
              'zoom-one-page', 'Uma página', () => review.zoomToFit('one-page'),
              icon: TaleweaverEditorIcon.rectangle),
          _reviewCommand('zoom-multi-page', 'Várias páginas',
              () => review.zoomToFit('multi-page'),
              icon: TaleweaverEditorIcon.table),
          _reviewCommand('zoom-page-width', 'Largura da página',
              () => review.zoomToFit('page-width'),
              icon: TaleweaverEditorIcon.alignJustify),
        ]),
      ]))
      ..appendChild(_group('Modo', [
        _commandCallback('viewer', 'Somente leitura',
            () => setMode(TaleweaverEditorMode.viewer),
            large: true),
        _commandCallback(
            'editor', 'Editar', () => setMode(TaleweaverEditorMode.editor),
            large: true),
      ]));
    return panel;
  }

  // -----------------------------------------------------------------------
  // Dialog scaffold
  // -----------------------------------------------------------------------

  ({web.HTMLElement backdrop, web.HTMLElement dialog}) _reviewDialog(
      String title, String testId,
      {String? hint, String? modifier}) {
    _closeDialog();
    final backdrop = _element('div', 'tw-editor__dialog-backdrop')
      ..setAttribute('data-testid', '$testId-backdrop');
    final dialog = _element(
        'section', 'tw-editor__dialog${modifier == null ? '' : ' $modifier'}')
      ..setAttribute('role', 'dialog')
      ..setAttribute('aria-modal', 'true')
      ..setAttribute('aria-labelledby', '$testId-title')
      ..setAttribute('data-testid', testId);
    dialog.appendChild(_element('h2', null, title)..id = '$testId-title');
    if (hint != null) dialog.appendChild(_element('p', null, hint));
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
            key.stopPropagation();
            _closeDialog();
            focus();
          }
        }).toJS);
    backdrop.appendChild(dialog);
    root.appendChild(backdrop);
    _dialog = backdrop;
    return (backdrop: backdrop, dialog: dialog);
  }

  web.HTMLInputElement _checkbox(String testId, bool checked) =>
      _document.createElement('input') as web.HTMLInputElement
        ..type = 'checkbox'
        ..checked = checked
        ..setAttribute('data-testid', testId);

  // -----------------------------------------------------------------------
  // Contar palavras
  // -----------------------------------------------------------------------

  /// Word's statistics. With a non-collapsed selection, only the selection.
  Map<String, int> _documentStatistics({bool includeNotes = false}) {
    final editor = editorState;
    final state = editor.state;
    final selection = editor.selection;
    final selectionOnly = !isCollapsed(selection);
    final ids = <BlockId>[];
    bool hasText(Block block) {
      final content = block.inlineContent;
      if (content == null) return false;
      return content.items
          .any((item) => item is TextItem && item.text.trim().isNotEmpty);
    }

    void collect(BlockId? rootId) {
      for (final block in iterateLeafBlocksInDocumentOrder(state, rootId)) {
        if (block.inlineContent != null) ids.add(block.id);
      }
    }

    collect(null);
    if (includeNotes && !selectionOnly) {
      for (final rootId in getEmbedContentIds(state)) {
        collect(rootId);
      }
    }

    int countLines(List<web.DOMRect> rects) {
      final sorted = rects.where((r) => r.height > 0 && r.width > 0).toList()
        ..sort((a, b) => a.top.compareTo(b.top));
      var lines = 0;
      var bottom = double.negativeInfinity;
      for (final rect in sorted) {
        if (rect.top >= bottom - 1) {
          lines++;
          bottom = rect.bottom;
        } else if (rect.bottom > bottom) {
          bottom = rect.bottom;
        }
      }
      return lines;
    }

    List<web.DOMRect> rectsOf(web.Range range) {
      final list = range.getClientRects();
      return [
        for (var i = 0; i < list.length; i++)
          if (list.item(i) != null) list.item(i)!,
      ];
    }

    if (selectionOnly) {
      final counts = getSelectionWordCount(state, selection);
      final start = spanStart(state, selection);
      final end = spanEnd(state, selection);
      var paragraphs = 0;
      var inside = false;
      for (final id in ids) {
        if (id == start.blockId) inside = true;
        if (inside) {
          final block = getBlock(state, id);
          if (block != null && hasText(block)) paragraphs++;
        }
        if (id == end.blockId) break;
      }
      var lines = 0;
      final domSelection = _documentHost.selectionBridge.window.getSelection();
      if (domSelection != null && domSelection.rangeCount > 0) {
        lines = countLines(rectsOf(domSelection.getRangeAt(0)));
      }
      return {
        'pages': _physicalPageCount,
        'words': counts.words,
        'characters': counts.characters,
        'charactersExcludingSpaces': counts.charactersExcludingSpaces,
        'paragraphs': paragraphs,
        'lines': lines,
      };
    }

    final counts = getWordCount(state, WordCountOptions(blockIds: ids));
    var paragraphs = 0;
    var lines = 0;
    for (final id in ids) {
      final block = getBlock(state, id) ?? resolveBlock(state, id)?.block;
      if (block == null || !hasText(block)) continue;
      paragraphs++;
      final element = _documentHost.blockElement(id);
      if (element == null) {
        lines++;
        continue;
      }
      final range = _document.createRange()..selectNodeContents(element);
      lines += countLines(rectsOf(range)).clamp(1, 1 << 30);
    }
    return {
      'pages': _documentView == TaleweaverDocumentView.paginated
          ? _physicalPageCount
          : 1,
      'words': counts.words,
      'characters': counts.characters,
      'charactersExcludingSpaces': counts.charactersExcludingSpaces,
      'paragraphs': paragraphs,
      'lines': lines,
    };
  }

  void _openWordCountDialog() {
    if (_destroyed) return;
    final selectionOnly = !isCollapsed(editorState.selection);
    final parts = _reviewDialog('Contar palavras', 'tw-word-count-dialog',
        hint: selectionOnly
            ? 'Estatísticas da seleção atual.'
            : 'Estatísticas do documento.');
    final table = _element('table', 'tw-editor__stats-table')
      ..setAttribute('data-testid', 'tw-word-count-table');
    final notes = _checkbox('tw-word-count-notes', false)
      ..disabled = selectionOnly;
    void fill() {
      while (table.firstChild != null) {
        table.removeChild(table.firstChild!);
      }
      final stats = _documentStatistics(includeNotes: notes.checked);
      for (final row in const [
        ('pages', 'Páginas'),
        ('words', 'Palavras'),
        ('charactersExcludingSpaces', 'Caracteres (sem espaços)'),
        ('characters', 'Caracteres (com espaços)'),
        ('paragraphs', 'Parágrafos'),
        ('lines', 'Linhas'),
      ]) {
        table.appendChild(_element('tr')
          ..setAttribute('data-stat', row.$1)
          ..appendChild(_element('th', null, row.$2))
          ..appendChild(_element('td', null, '${stats[row.$1] ?? 0}')
            ..setAttribute('data-testid', 'tw-word-count-${row.$1}')));
      }
    }

    notes.addEventListener('change', ((web.Event _) => fill()).toJS);
    final close = _dialogButton('Fechar')
      ..setAttribute('data-testid', 'tw-word-count-close');
    close.addEventListener(
        'click',
        ((web.Event _) {
          _closeDialog();
          focus();
        }).toJS);
    fill();
    parts.dialog
      ..appendChild(table)
      ..appendChild(_findOption(
          notes, 'Incluir caixas de texto, notas de rodapé e notas de fim'))
      ..appendChild(
          _element('div', 'tw-editor__dialog-actions')..appendChild(close));
    close.focus();
  }

  // -----------------------------------------------------------------------
  // Idioma
  // -----------------------------------------------------------------------

  void _openLanguageDialog() {
    if (_destroyed) return;
    final review = _review;
    final current = review.languageAtCaret(editorState);
    final parts = _reviewDialog('Idioma', 'tw-language-dialog',
        hint: 'Marcar o texto selecionado como (o corretor ortográfico do '
            'navegador usa os dicionários do idioma escolhido):');
    final select = _document.createElement('select') as web.HTMLSelectElement
      ..size = 7
      ..className = 'tw-editor__language-list'
      ..setAttribute('aria-label', 'Idioma de revisão')
      ..setAttribute('data-testid', 'tw-language-select');
    var known = false;
    for (final entry in _proofLanguages) {
      if (entry.$1.toLowerCase() == current.toLowerCase()) known = true;
      select.appendChild(_document.createElement('option')
        ..setAttribute('value', entry.$1)
        ..textContent = entry.$2);
    }
    if (!known) {
      select.appendChild(_document.createElement('option')
        ..setAttribute('value', current)
        ..textContent = current);
    }
    select.value = known
        ? _proofLanguages
            .firstWhere((l) => l.$1.toLowerCase() == current.toLowerCase())
            .$1
        : current;
    final noProof = _checkbox('tw-language-no-proof', !review.spellcheck);
    final setDefault = _dialogButton('Definir como padrão', secondary: true)
      ..setAttribute('data-testid', 'tw-language-default');
    final cancel = _dialogButton('Cancelar', secondary: true);
    final apply = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-language-apply');
    final editable = review.canEdit;
    apply.disabled = false;
    void close() {
      _closeDialog();
      focus();
    }

    setDefault.addEventListener(
        'click',
        ((web.Event _) {
          final code = select.value;
          review.setDefaultLanguage(code);
          if (editable) {
            final rootId = editorState.state.rootId;
            dispatch(ApplyOperationAction(
                (state) => setBlockAttrs(state, rootId, {'lang': code})));
          }
          review.setSpellcheck(!noProof.checked);
          close();
        }).toJS);
    cancel.addEventListener('click', ((web.Event _) => close()).toJS);
    apply.addEventListener(
        'click',
        ((web.Event _) {
          if (editable) review.applyLanguage(select.value);
          review.setSpellcheck(!noProof.checked);
          close();
        }).toJS);
    parts.dialog
      ..appendChild(select)
      ..appendChild(
          _findOption(noProof, 'Não verificar ortografia ou gramática'))
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(setDefault)
        ..appendChild(cancel)
        ..appendChild(apply));
    select.focus();
  }

  // -----------------------------------------------------------------------
  // Nome de usuário
  // -----------------------------------------------------------------------

  void _openUserNameDialog() {
    if (_destroyed) return;
    final review = _review;
    final parts =
        _reviewDialog('Opções — nome de usuário', 'tw-user-name-dialog',
            hint: 'Nome registrado em comentários, respostas e alterações '
                'controladas.');
    final input = _document.createElement('input') as web.HTMLInputElement
      ..type = 'text'
      ..value = review.userName
      ..setAttribute('aria-label', 'Nome de usuário')
      ..setAttribute('data-testid', 'tw-user-name-input');
    final error = _element('p', 'tw-editor__dialog-error')
      ..setAttribute('aria-live', 'polite');
    final cancel = _dialogButton('Cancelar', secondary: true);
    final apply = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-user-name-apply');
    void submit() {
      if (input.value.trim().isEmpty) {
        error.textContent = 'Informe um nome.';
        return;
      }
      review.setUserName(input.value);
      _closeDialog();
      focus();
    }

    input.addEventListener(
        'keydown',
        ((web.Event event) {
          if ((event as web.KeyboardEvent).key == 'Enter') {
            event.preventDefault();
            submit();
          }
        }).toJS);
    cancel.addEventListener(
        'click',
        ((web.Event _) {
          _closeDialog();
          focus();
        }).toJS);
    apply.addEventListener('click', ((web.Event _) => submit()).toJS);
    parts.dialog
      ..appendChild(_dialogField('Nome de usuário', input))
      ..appendChild(error)
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(cancel)
        ..appendChild(apply));
    input
      ..focus()
      ..select();
  }

  // -----------------------------------------------------------------------
  // Zoom
  // -----------------------------------------------------------------------

  void _openZoomDialog() {
    if (_destroyed) return;
    final review = _review;
    final parts = _reviewDialog('Zoom', 'tw-zoom-dialog');
    final choices = _element('div', 'tw-editor__zoom-choices')
      ..setAttribute('role', 'radiogroup');
    final percent = _document.createElement('input') as web.HTMLInputElement
      ..type = 'number'
      ..min = '20'
      ..max = '500'
      ..step = '1'
      ..value = '${(_zoom * 100).round()}'
      ..setAttribute('aria-label', 'Porcentagem')
      ..setAttribute('data-testid', 'tw-zoom-percent');
    String selected = 'percent';
    for (final choice in const [
      ('200', '200%'),
      ('100', '100%'),
      ('75', '75%'),
      ('page-width', 'Largura da página'),
      ('text-width', 'Largura do texto'),
      ('one-page', 'Página inteira'),
      ('multi-page', 'Várias páginas'),
    ]) {
      final radio = _document.createElement('input') as web.HTMLInputElement
        ..type = 'radio'
        ..name = 'tw-zoom-choice'
        ..value = choice.$1
        ..setAttribute('data-testid', 'tw-zoom-choice-${choice.$1}');
      radio.addEventListener(
          'change',
          ((web.Event _) {
            selected = choice.$1;
            final value = int.tryParse(choice.$1);
            if (value != null) percent.value = '$value';
          }).toJS);
      choices.appendChild(_findOption(radio, choice.$2));
    }
    percent.addEventListener(
        'input', ((web.Event _) => selected = 'percent').toJS);
    final cancel = _dialogButton('Cancelar', secondary: true);
    final apply = _dialogButton('OK')
      ..setAttribute('data-testid', 'tw-zoom-apply');
    void submit() {
      _closeDialog();
      final fixed = int.tryParse(selected);
      if (selected == 'percent' || fixed != null) {
        final value = double.tryParse(percent.value.replaceAll(',', '.'));
        if (value != null && value > 0) setZoom(value / 100);
      } else {
        review.zoomToFit(selected);
      }
      focus();
    }

    percent.addEventListener(
        'keydown',
        ((web.Event event) {
          if ((event as web.KeyboardEvent).key == 'Enter') {
            event.preventDefault();
            submit();
          }
        }).toJS);
    cancel.addEventListener(
        'click',
        ((web.Event _) {
          _closeDialog();
          focus();
        }).toJS);
    apply.addEventListener('click', ((web.Event _) => submit()).toJS);
    parts.dialog
      ..appendChild(choices)
      ..appendChild(_dialogField('Porcentagem', percent))
      ..appendChild(_element('div', 'tw-editor__dialog-actions')
        ..appendChild(cancel)
        ..appendChild(apply));
    percent.focus();
  }
}
