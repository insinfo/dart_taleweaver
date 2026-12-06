part of taleweaver_word_editor;

/// Word's *Painel de navegação* (Ctrl+F): a clickable heading outline and a
/// live search whose results are listed with context and highlighted in the
/// document.
class _NavigationPane {
  _NavigationPane(this.r);

  final _WordReview r;
  TaleweaverEditor get e => r.e;

  web.HTMLInputElement? _search;
  web.HTMLElement? _count;
  web.HTMLElement? _headings;
  web.HTMLElement? _results;
  final Map<String, web.HTMLButtonElement> _tabs = {};
  String tab = 'headings';
  String query = '';
  List<TextMatch> matches = const [];
  int activeMatch = -1;
  State? _outlineState;
  State? _searchState;
  String _searchKey = '';
  String? _currentHeading;
  List<OutlineEntry> _outline = const [];

  web.HTMLElement build() {
    _outlineState = null;
    _searchState = null;
    final pane =
        e._element('section', 'tw-editor__pane tw-editor__navigation-pane')
          ..setAttribute('data-testid', 'tw-navigation-pane')
          ..setAttribute('aria-label', 'Navegação');
    final close = e._document.createElement('button') as web.HTMLButtonElement
      ..type = 'button'
      ..className = 'tw-editor__pane-close'
      ..textContent = '×'
      ..title = 'Fechar'
      ..setAttribute('aria-label', 'Fechar painel')
      ..setAttribute('data-testid', 'tw-pane-close');
    close.addEventListener(
        'click',
        ((web.Event _) {
          r.setLeftPane(null);
          e.focus();
        }).toJS);
    final header = e._element('header', 'tw-editor__pane-header')
      ..appendChild(e._element('h2', null, 'Navegação'))
      ..appendChild(close);

    final search = e._document.createElement('input') as web.HTMLInputElement
      ..type = 'search'
      ..value = query
      ..placeholder = 'Pesquisar no documento'
      ..className = 'tw-editor__nav-search'
      ..setAttribute('aria-label', 'Pesquisar no documento')
      ..setAttribute('data-testid', 'tw-nav-search');
    search.addEventListener(
        'input',
        ((web.Event _) {
          setQuery(search.value);
        }).toJS);
    search.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          key.stopPropagation();
          if (key.key == 'Enter') {
            key.preventDefault();
            move(key.shiftKey ? -1 : 1);
          } else if (key.key == 'Escape') {
            key.preventDefault();
            r.setLeftPane(null);
            e.focus();
          }
        }).toJS);
    _search = search;
    web.HTMLButtonElement arrow(String label, String testId, int delta) {
      final button =
          e._document.createElement('button') as web.HTMLButtonElement
            ..type = 'button'
            ..className = 'tw-editor__nav-arrow'
            ..textContent = delta < 0 ? '▲' : '▼'
            ..title = label
            ..setAttribute('aria-label', label)
            ..setAttribute('data-testid', testId);
      button.addEventListener('click', ((web.Event _) => move(delta)).toJS);
      return button;
    }

    _count = e._element('span', 'tw-editor__nav-count')
      ..setAttribute('data-testid', 'tw-nav-count')
      ..setAttribute('aria-live', 'polite');
    final searchRow = e._element('div', 'tw-editor__nav-search-row')
      ..appendChild(search)
      ..appendChild(arrow('Resultado anterior', 'tw-nav-prev', -1))
      ..appendChild(arrow('Próximo resultado', 'tw-nav-next', 1));

    final tabs = e._element('div', 'tw-editor__nav-tabs')
      ..setAttribute('role', 'tablist');
    _tabs.clear();
    for (final entry in const [
      ('headings', 'Títulos'),
      ('results', 'Resultados'),
    ]) {
      final button =
          e._document.createElement('button') as web.HTMLButtonElement
            ..type = 'button'
            ..className = 'tw-editor__nav-tab'
            ..textContent = entry.$2
            ..setAttribute('role', 'tab')
            ..setAttribute('data-testid', 'tw-nav-tab-${entry.$1}');
      button.addEventListener(
          'click', ((web.Event _) => showTab(entry.$1)).toJS);
      _tabs[entry.$1] = button;
      tabs.appendChild(button);
    }
    _headings = e._element('ol', 'tw-editor__nav-headings')
      ..setAttribute('data-testid', 'tw-nav-headings');
    _results = e._element('ol', 'tw-editor__nav-results')
      ..setAttribute('data-testid', 'tw-nav-results');
    pane
      ..appendChild(header)
      ..appendChild(searchRow)
      ..appendChild(_count!)
      ..appendChild(tabs)
      ..appendChild(_headings!)
      ..appendChild(_results!);
    showTab(tab);
    return pane;
  }

  void showTab(String id) {
    tab = id;
    for (final entry in _tabs.entries) {
      entry.value.setAttribute('aria-selected', '${entry.key == id}');
    }
    _headings?.toggleAttribute('hidden', id != 'headings');
    _results?.toggleAttribute('hidden', id != 'results');
  }

  void focusSearch() {
    final search = _search;
    if (search == null) return;
    search
      ..focus()
      ..select();
  }

  /// Ctrl+F with a short single-block selection searches for it (Word).
  void prefillFromSelection() {
    final editor = e.editorState;
    final selection = editor.selection;
    if (isCollapsed(selection) ||
        selection.anchor.blockId != selection.focus.blockId) {
      return;
    }
    final text = extractText(editor.state, selection, builtinEmbedSerializer,
            SuggestionView.suggesting)
        .trim();
    if (text.isEmpty || text.length > 80) return;
    _search?.value = text;
    setQuery(text);
  }

  void setQuery(String value) {
    query = value;
    activeMatch = -1;
    _searchState = null;
    _runSearch(e.editorState);
    if (value.trim().isNotEmpty) showTab('results');
    if (matches.isNotEmpty) {
      // While typing, only highlight and reveal: moving the document
      // selection would pull focus out of the search box.
      activeMatch = 0;
      e._documentHost.setFindHighlights(matches, 0);
      e._documentHost.blockElement(matches.first.blockId)?.scrollIntoView(
          web.ScrollIntoViewOptions(block: 'center', inline: 'nearest'));
      _renderResults();
    }
  }

  void move(int delta) {
    if (matches.isEmpty) return;
    activeMatch = activeMatch < 0
        ? (delta > 0 ? 0 : matches.length - 1)
        : (activeMatch + delta) % matches.length;
    if (activeMatch < 0) activeMatch += matches.length;
    _select(activeMatch);
  }

  void _select(int index) {
    final match = matches[index];
    final search = _search;
    final keepFocus = search != null && e._document.activeElement == search;
    e._documentHost.setFindHighlights(matches, index);
    r.selectRange(
      Position(blockId: match.blockId, offset: match.start),
      Position(blockId: match.blockId, offset: match.end),
      focusDocument: false,
    );
    _renderResults();
    if (keepFocus) search.focus();
  }

  void close() {
    query = '';
    matches = const [];
    activeMatch = -1;
    _search = null;
    _headings = null;
    _results = null;
    _count = null;
    e._documentHost.clearFindHighlights();
  }

  void refresh(EditorState editor) {
    _refreshOutline(editor);
    _runSearch(editor);
  }

  void _refreshOutline(EditorState editor) {
    final list = _headings;
    if (list == null) return;
    final state = editor.state;
    if (!identical(state, _outlineState)) {
      _outlineState = state;
      _outline = getOutline(state);
      _currentHeading = null;
      while (list.firstChild != null) {
        list.removeChild(list.firstChild!);
      }
      if (_outline.isEmpty) {
        list.appendChild(e._element('li', 'tw-editor__nav-empty',
            'Crie um sumário interativo do documento aplicando estilos de Título ao texto.'));
      }
      for (final entry in _outline) {
        final button =
            e._document.createElement('button') as web.HTMLButtonElement
              ..type = 'button'
              ..className = 'tw-editor__nav-heading'
              ..textContent =
                  entry.text.trim().isEmpty ? '(Título vazio)' : entry.text
              ..title = entry.text
              ..setAttribute('data-level', '${entry.level}')
              ..setAttribute('data-block-id', entry.blockId.value)
              ..setAttribute('data-testid', 'tw-nav-heading');
        button.style.paddingInlineStart = '${8 + (entry.level - 1) * 14}px';
        button.addEventListener(
            'click',
            ((web.Event _) {
              final start = Position(blockId: entry.blockId, offset: 0);
              r.selectRange(start, start);
            }).toJS);
        list.appendChild(e._element('li')..appendChild(button));
      }
    }
    // The heading containing the caret is highlighted.
    String? current;
    for (final entry in _outline) {
      try {
        if (comparePositions(state, Position(blockId: entry.blockId, offset: 0),
                editor.selection.focus) <=
            0) {
          current = entry.blockId.value;
        }
      } catch (_) {}
    }
    if (current != _currentHeading) {
      _currentHeading = current;
      final buttons = list.querySelectorAll('.tw-editor__nav-heading');
      for (var i = 0; i < buttons.length; i++) {
        final button = buttons.item(i) as web.Element;
        final on = button.getAttribute('data-block-id') == current;
        button.classList.toggle('tw-editor__nav-heading--current', on);
        if (on) {
          button.setAttribute('aria-current', 'location');
        } else {
          button.removeAttribute('aria-current');
        }
      }
    }
  }

  void _runSearch(EditorState editor) {
    final state = editor.state;
    if (identical(state, _searchState) && _searchKey == query) return;
    _searchState = state;
    _searchKey = query;
    if (query.trim().isEmpty) {
      matches = const [];
      activeMatch = -1;
      e._documentHost.clearFindHighlights();
    } else {
      matches = findMatches(state, query, const FindMatchesOptions());
      if (activeMatch >= matches.length) activeMatch = matches.length - 1;
      e._documentHost.setFindHighlights(matches, activeMatch);
    }
    _renderResults();
  }

  String _blockText(State state, BlockId id) {
    final content = resolveBlock(state, id)?.block.inlineContent;
    if (content == null) return '';
    final buffer = StringBuffer();
    for (final item in content.items) {
      buffer.write(item is TextItem ? item.text : '￼');
    }
    return buffer.toString();
  }

  void _renderResults() {
    final list = _results;
    final count = _count;
    if (list == null || count == null) return;
    count.textContent = query.trim().isEmpty
        ? ''
        : matches.isEmpty
            ? 'Nenhum resultado'
            : activeMatch >= 0
                ? 'Resultado ${activeMatch + 1} de ${matches.length}'
                : '${matches.length} resultado${matches.length == 1 ? '' : 's'}';
    while (list.firstChild != null) {
      list.removeChild(list.firstChild!);
    }
    final state = e.editorState.state;
    const limit = 200;
    for (var i = 0; i < matches.length && i < limit; i++) {
      final match = matches[i];
      final text = _blockText(state, match.blockId).replaceAll('￼', ' ');
      final from = (match.start - 30).clamp(0, text.length).toInt();
      final to = (match.end + 40).clamp(0, text.length).toInt();
      final start = match.start.clamp(0, text.length).toInt();
      final end = match.end.clamp(start, text.length).toInt();
      final button = e._document.createElement('button')
          as web.HTMLButtonElement
        ..type = 'button'
        ..className =
            'tw-editor__nav-result${i == activeMatch ? ' tw-editor__nav-result--active' : ''}'
        ..setAttribute('data-testid', 'tw-nav-result')
        ..appendChild(e._document.createTextNode(
            '${from > 0 ? '…' : ''}${text.substring(from, start)}'))
        ..appendChild(e._element('mark', null, text.substring(start, end)))
        ..appendChild(e._document.createTextNode(
            '${text.substring(end, to)}${to < text.length ? '…' : ''}'));
      final index = i;
      button.addEventListener(
          'click',
          ((web.Event _) {
            activeMatch = index;
            _select(index);
          }).toJS);
      list.appendChild(e._element('li')..appendChild(button));
    }
  }
}
