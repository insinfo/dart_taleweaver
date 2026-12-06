part of taleweaver_word_editor;

/// Word's *Exibir para revisão* choices (Revisão › Controle).
///
/// [simple] and [all] keep the document editable: both draw the suggesting
/// projection, [simple] then hides deletions and the author tint of
/// insertions with view-only decorations and shows change bars in the left
/// margin. [none] (final text) and [original] redraw the document in the
/// corresponding [SuggestionView]; because the hidden runs are absent from
/// the DOM those two views are read-only, like a print preview.
enum TaleweaverMarkupView { simple, all, none, original }

/// Public review / view API of [TaleweaverEditor] (comments, tracked
/// changes, proofing language, panes and zoom presets).
extension TaleweaverEditorReviewApi on TaleweaverEditor {
  /// Name recorded on new comments, replies and tracked changes.
  String get userName => _review.userName;

  /// Changes the reviewer name (Word: *Opções › Nome de usuário*).
  void setUserName(String name) {
    _assertAlive();
    _review.setUserName(name);
  }

  /// Whether new edits are recorded as tracked changes (suggesting mode).
  bool get trackChanges => _review.trackChanges;

  /// Turns *Controlar alterações* on or off (Ctrl+Shift+E).
  void setTrackChanges(bool value) {
    _assertAlive();
    _review.setTrackChanges(value);
  }

  TaleweaverMarkupView get markupView => _review.markup;

  void setMarkupView(TaleweaverMarkupView view) {
    _assertAlive();
    _review.setMarkupView(view);
  }

  /// Opens the comment composer for the current selection (Ctrl+Alt+M).
  void newComment() {
    _assertAlive();
    _review.comments.startDraft();
  }

  /// Whether the browser's native spellcheck is enabled on the document.
  bool get spellcheck => _review.spellcheck;

  void setSpellcheck(bool value) {
    _assertAlive();
    _review.setSpellcheck(value);
  }

  /// Default proofing language (BCP-47) of the document surface.
  String get proofingLanguage => _review.proofLanguage;

  /// Shows or hides the navigation pane (Ctrl+F).
  void setNavigationPaneVisible(bool visible) {
    _assertAlive();
    _review.setLeftPane(visible ? 'navigation' : null);
  }

  /// Shows or hides the vertical *Painel de revisão*.
  void setReviewPaneVisible(bool visible) {
    _assertAlive();
    _review.setLeftPane(visible ? 'review' : null);
  }

  /// Word's *Modo de leitura*: chrome hidden, document read-only.
  void setReadingMode(bool value) {
    _assertAlive();
    _review.setReadingMode(value);
  }

  /// Word's *Foco*: only the document stays visible; editing continues.
  void setFocusMode(bool value) {
    _assertAlive();
    _review.setFocusMode(value);
  }

  /// Applies a zoom preset: `page-width`, `text-width`, `one-page` or
  /// `multi-page`.
  void zoomToFit(String preset) {
    _assertAlive();
    _review.zoomToFit(preset);
  }
}

/// Commands that stay available in reader (viewer) mode.
const Set<String> _reviewViewerSafeCommands = {
  'word-count',
  'comment-prev',
  'comment-next',
  'comments-show',
  'review-pane',
  'navigation-pane',
  'view-reading',
  'view-focus',
  'gridlines',
  'zoom-dialog',
  'zoom-100',
  'zoom-one-page',
  'zoom-multi-page',
  'zoom-page-width',
  'change-prev',
  'change-next',
  'spellcheck',
};

/// Languages offered by *Definir idioma de revisão*.
const List<(String, String)> _proofLanguages = [
  ('pt-BR', 'Português (Brasil)'),
  ('pt-PT', 'Português (Portugal)'),
  ('en-US', 'Inglês (Estados Unidos)'),
  ('en-GB', 'Inglês (Reino Unido)'),
  ('es-ES', 'Espanhol (Espanha)'),
  ('es-MX', 'Espanhol (México)'),
  ('fr-FR', 'Francês (França)'),
  ('de-DE', 'Alemão (Alemanha)'),
  ('it-IT', 'Italiano (Itália)'),
];

String _languageLabel(String code) {
  for (final entry in _proofLanguages) {
    if (entry.$1.toLowerCase() == code.toLowerCase()) return entry.$2;
  }
  return code;
}

/// `dd/mm/aaaa hh:mm` for a millisecond epoch timestamp.
String _reviewDate(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  final letters = parts.take(2).map((p) => p.substring(0, 1).toUpperCase());
  return letters.join();
}

String _authorColor(String name) {
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return 'hsl(${hash % 360} 55% 42%)';
}

/// One review item (comment or tracked change) anchored in the document.
class _ReviewItem {
  final String id;
  final bool isComment;

  /// `insertion`, `deletion`, `formatting` or `comment`.
  final String kind;
  final String author;
  final int createdAt;
  final Position start;
  final Position end;
  final String excerpt;
  final Map<String, dynamic>? proposedAttrs;
  final ResolvedComment? comment;

  const _ReviewItem({
    required this.id,
    required this.isComment,
    required this.kind,
    required this.author,
    required this.createdAt,
    required this.start,
    required this.end,
    required this.excerpt,
    this.proposedAttrs,
    this.comment,
  });
}

/// Review / view state of one [TaleweaverEditor]. Lives in the shell only:
/// every document change still goes through [TaleweaverEditor.dispatch].
class _WordReview {
  _WordReview(this.e);

  final TaleweaverEditor e;
  late final _CommentsPane comments = _CommentsPane(this);
  late final _ReviewPane reviewPane = _ReviewPane(this);
  late final _NavigationPane navigation = _NavigationPane(this);

  bool installed = false;
  bool destroyed = false;
  String userName = 'Usuário';
  bool trackChanges = false;
  TaleweaverMarkupView markup = TaleweaverMarkupView.all;
  bool showComments = true;
  bool spellcheck = true;
  String proofLanguage = 'pt-BR';
  bool readingMode = false;
  bool focusMode = false;
  bool gridlines = false;
  TaleweaverDocumentView? _viewBeforeReading;

  /// `navigation`, `review` or null.
  String? leftPane;

  String? activeCommentId;
  String? activeSuggestionId;

  late web.HTMLElement body;
  late web.HTMLElement leftDock;
  late web.HTMLElement markupLayer;
  late web.HTMLElement statusLanguage;
  late web.HTMLElement statusTrack;
  web.HTMLSelectElement? markupSelect;
  final List<web.HTMLButtonElement> statusViewButtons = [];
  final List<
          ({web.EventTarget target, String type, JSFunction cb, bool capture})>
      _listeners = [];
  web.ResizeObserver? _resizeObserver;
  int? _layoutFrame;

  // Caches keyed on the document snapshot.
  State? _itemsState;
  List<_ReviewItem> _comments = const [];
  List<_ReviewItem> _changes = const [];
  State? _decoState;
  TaleweaverMarkupView? _decoMarkup;
  String _commentHighlightKey = '';
  String _suggestionHighlightKey = '';
  String _decorationKey = '';
  State? _wordsState;
  int _wordsTotal = 0;

  /// Whether the review view forces the document surface read-only.
  bool get forcesReadOnly =>
      readingMode ||
      markup == TaleweaverMarkupView.none ||
      markup == TaleweaverMarkupView.original;

  bool get canEdit => e._mode == TaleweaverEditorMode.editor && !forcesReadOnly;

  bool get balloonsVisible =>
      showComments &&
      !readingMode &&
      (markup == TaleweaverMarkupView.all ||
          markup == TaleweaverMarkupView.simple);

  int now() =>
      e._controller.config.now?.call() ?? DateTime.now().millisecondsSinceEpoch;

  // ---------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------

  void install() {
    if (installed) return;
    installed = true;
    final config = e._controller.config;
    final author =
        e.options.editorConfig.suggestingAuthor ?? config.suggestingAuthor;
    trackChanges = config.suggestingAuthor != null;
    if (author != null && author.trim().isNotEmpty) userName = author;
    proofLanguage = e.options.locale;
    markup = switch (e.options.suggestionView) {
      SuggestionView.suggesting => TaleweaverMarkupView.all,
      SuggestionView.finalView => TaleweaverMarkupView.none,
      SuggestionView.originalView => TaleweaverMarkupView.original,
    };

    // Side panes sit beside the scrolling workspace in one row.
    final workspace = e._workspace;
    body = e._element('div', 'tw-editor__body')
      ..setAttribute('data-testid', 'tw-editor-body');
    leftDock = e._element('aside', 'tw-editor__side-pane')
      ..setAttribute('data-testid', 'tw-side-pane')
      ..toggleAttribute('hidden', true);
    workspace.parentNode?.insertBefore(body, workspace);
    body
      ..appendChild(leftDock)
      ..appendChild(workspace);
    // Re-parenting the workspace dropped the DOM selection inside it.
    e._documentHost.restoreSelection();

    // Balloons scroll with the pages: they live in the page stack.
    markupLayer = e._element('div', 'tw-editor__markup')
      ..setAttribute('data-testid', 'tw-markup-area')
      ..setAttribute('aria-label', 'Comentários e alterações');
    e._page.parentElement?.appendChild(markupLayer);

    _installStatusBar();
    _applySurfaceProofing();

    _listen(e.root, 'keydown', _onKeyDown, capture: true);
    _listen(workspace, 'wheel', _onWheel, passive: false);
    _resizeObserver = web.ResizeObserver(
      ((JSArray<web.ResizeObserverEntry> _, web.ResizeObserver __) =>
          scheduleLayout()).toJS,
    )
      ..observe(e._page)
      ..observe(workspace);

    e._zoomInput
      ..min = '20'
      ..max = '500';
    if (markup != TaleweaverMarkupView.all) _applyMarkupView();
    sync(e.editorState);
  }

  void destroy() {
    if (destroyed) return;
    destroyed = true;
    for (final l in _listeners) {
      l.target.removeEventListener(l.type, l.cb, l.capture.toJS);
    }
    _listeners.clear();
    _resizeObserver?.disconnect();
    _resizeObserver = null;
    final frame = _layoutFrame;
    if (frame != null) web.window.cancelAnimationFrame(frame);
    _layoutFrame = null;
  }

  void _listen(web.EventTarget target, String type, void Function(web.Event) fn,
      {bool capture = false, bool? passive}) {
    final cb = fn.toJS;
    if (passive != null) {
      target.addEventListener(type, cb,
          web.AddEventListenerOptions(capture: capture, passive: passive));
    } else {
      target.addEventListener(type, cb, capture.toJS);
    }
    _listeners.add((target: target, type: type, cb: cb, capture: capture));
  }

  // ---------------------------------------------------------------------
  // State synchronisation
  // ---------------------------------------------------------------------

  /// Called at the end of every shell chrome sync.
  void sync(EditorState state) {
    if (!installed || destroyed) return;
    _refreshItems(state);
    _syncActiveFromCaret(state);
    _syncDecorations(state);
    _syncHighlights();
    _syncStatus(state);
    _syncCommands(state);
    comments.render();
    if (leftPane == 'review') reviewPane.render();
    if (leftPane == 'navigation') navigation.refresh(state);
    scheduleLayout();
  }

  List<_ReviewItem> get commentItems => _comments;
  List<_ReviewItem> get changeItems => _changes;

  void _refreshItems(EditorState editor) {
    final state = editor.state;
    if (identical(state, _itemsState)) return;
    _itemsState = state;

    int order(Position a, Position b) {
      try {
        return comparePositions(state, a, b);
      } catch (_) {
        return 0;
      }
    }

    final commentItems = <_ReviewItem>[];
    for (final c in getComments(state)) {
      if (c.range.orphaned) continue;
      commentItems.add(_ReviewItem(
        id: c.id.value,
        isComment: true,
        kind: 'comment',
        author: c.author,
        createdAt: c.createdAt,
        start: c.range.start,
        end: c.range.end,
        excerpt: _excerpt(state, c.range.start, c.range.end),
        comment: c,
      ));
    }
    commentItems.sort((a, b) => order(a.start, b.start));
    _comments = List.unmodifiable(commentItems);

    final texts = <String, StringBuffer>{};
    if (state.doc.suggestions.isNotEmpty) {
      for (final block in iterateAllBlocksInDocumentOrder(state)) {
        final content = block.inlineContent;
        if (content == null) continue;
        for (final item in content.items) {
          for (final id in suggestionIdsOnInlineItem(item)) {
            final buffer = texts.putIfAbsent(id.value, StringBuffer.new);
            if (item is TextItem) {
              buffer.write(item.text);
            } else if (item is EmbedItem &&
                (item.embedType == blockSplitSuggestionEmbedType ||
                    item.embedType == blockJoinSuggestionEmbedType)) {
              buffer.write('¶');
            }
          }
        }
      }
    }
    final changeItems = <_ReviewItem>[];
    for (final s in getResolvedSuggestions(state)) {
      final text = (texts[s.id.value]?.toString() ?? '').trim();
      changeItems.add(_ReviewItem(
        id: s.id.value,
        isComment: false,
        kind: s.kind,
        author: s.author,
        createdAt: s.createdAt,
        start: s.range.start,
        end: s.range.end,
        excerpt: text.length > 120 ? '${text.substring(0, 117)}…' : text,
        proposedAttrs: s.proposedAttrs,
      ));
    }
    changeItems.sort((a, b) => order(a.start, b.start));
    _changes = List.unmodifiable(changeItems);
    if (activeCommentId != null &&
        !_comments.any((c) => c.id == activeCommentId)) {
      activeCommentId = null;
    }
    if (activeSuggestionId != null &&
        !_changes.any((c) => c.id == activeSuggestionId)) {
      activeSuggestionId = null;
    }
  }

  String _excerpt(State state, Position start, Position end) {
    try {
      final text = extractText(state, Selection(anchor: start, focus: end),
              builtinEmbedSerializer, SuggestionView.suggesting)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return text.length > 120 ? '${text.substring(0, 117)}…' : text;
    } catch (_) {
      return '';
    }
  }

  bool _contains(State state, _ReviewItem item, Position p) {
    try {
      return comparePositions(state, item.start, p) <= 0 &&
          comparePositions(state, p, item.end) <= 0;
    } catch (_) {
      return false;
    }
  }

  /// The comment / change under the caret becomes the active balloon.
  void _syncActiveFromCaret(EditorState editor) {
    final focus = editor.selection.focus;
    final state = editor.state;
    String? comment;
    for (final c in _comments) {
      if (c.comment?.resolved == true) continue;
      if (_contains(state, c, focus)) comment = c.id;
    }
    if (comment != null) activeCommentId = comment;
    String? change;
    for (final c in _changes) {
      if (_contains(state, c, focus)) {
        change = c.id;
        break;
      }
    }
    activeSuggestionId = change;
  }

  _ReviewItem? changeAtCaret([EditorState? editor]) {
    final state = editor ?? e.editorState;
    for (final c in _changes) {
      if (_contains(state.state, c, state.selection.focus)) return c;
    }
    final active = activeSuggestionId;
    if (active == null) return null;
    for (final c in _changes) {
      if (c.id == active) return c;
    }
    return null;
  }

  /// View-only decorations: change bars, and for *Marcação simples* the
  /// classes that hide deletions / plain insertions.
  void _syncDecorations(EditorState editor) {
    final state = editor.state;
    if (identical(state, _decoState) && _decoMarkup == markup) return;
    _decoState = state;
    _decoMarkup = markup;
    final decorations = <Decoration>[];
    final editable = markup == TaleweaverMarkupView.simple ||
        markup == TaleweaverMarkupView.all;
    if (editable && state.doc.suggestions.isNotEmpty) {
      final simple = markup == TaleweaverMarkupView.simple;
      var n = 0;
      for (final block in iterateBlocksInDocumentOrder(state)) {
        final content = block.inlineContent;
        if (content == null) continue;
        var offset = 0;
        var changed = false;
        int? runStart;
        String? runKind;
        void flush(int at) {
          final start = runStart;
          final kind = runKind;
          if (start != null && kind != null && simple && at > start) {
            decorations.add(InlineDecoration(
              id: 'tw-rev:${n++}',
              from: Position(blockId: block.id, offset: start),
              to: Position(blockId: block.id, offset: at),
              cssClass: 'tw-rev tw-rev--$kind',
            ));
          }
          runStart = null;
          runKind = null;
        }

        for (final item in content.items) {
          final length = item is TextItem ? item.text.length : 1;
          final ids = suggestionIdsOnInlineItem(item);
          if (ids.isNotEmpty) changed = true;
          final kind = item.attrs[deletionSuggestionAttr] is String
              ? 'del'
              : item.attrs[insertionSuggestionAttr] is String
                  ? 'ins'
                  : null;
          if (kind != runKind) {
            flush(offset);
            if (kind != null) {
              runStart = offset;
              runKind = kind;
            }
          }
          offset += length;
        }
        flush(offset);
        if (changed) {
          decorations.add(BlockDecoration(
            id: 'tw-rev-bar:${block.id.value}',
            blockId: block.id,
            cssClass: 'tw-rev-changed',
          ));
        }
      }
    }
    // A host decoration change redraws the whole surface: skip no-ops.
    final key = decorations.map((d) {
      if (d is InlineDecoration) {
        return '${d.id}@${d.from.blockId.value}:${d.from.offset}-${d.to.offset}';
      }
      return d.id;
    }).join('|');
    if (key == _decorationKey) return;
    _decorationKey = key;
    e._documentHost.setDecorations(decorations);
  }

  void _syncHighlights() {
    final visible = balloonsVisible;
    final commentKey = visible
        ? '${_comments.where((c) => c.comment?.resolved != true).map((c) => c.id).join(',')}|$activeCommentId'
        : '';
    if (commentKey != _commentHighlightKey) {
      _commentHighlightKey = commentKey;
      if (commentKey.isEmpty) {
        e._documentHost.clearCommentHighlights();
      } else {
        e._documentHost.setCommentHighlights([
          for (final c in _comments)
            if (c.comment?.resolved != true)
              CommentHighlight(
                commentId: CommentId(c.id),
                active: c.id == activeCommentId,
              ),
        ]);
      }
    }
    final active = activeSuggestionId;
    final suggestionKey =
        active != null && markup == TaleweaverMarkupView.all ? active : '';
    if (suggestionKey != _suggestionHighlightKey) {
      _suggestionHighlightKey = suggestionKey;
      if (suggestionKey.isEmpty) {
        e._documentHost.clearSuggestionHighlights();
      } else {
        e._documentHost.setSuggestionHighlights([
          SuggestionHighlight(
              suggestionId: SuggestionId(suggestionKey), active: true),
        ]);
      }
    }
  }

  // ---------------------------------------------------------------------
  // Layout of the balloon column
  // ---------------------------------------------------------------------

  void scheduleLayout() {
    if (destroyed || _layoutFrame != null) return;
    _layoutFrame = web.window.requestAnimationFrame(((double _) {
      _layoutFrame = null;
      if (!destroyed) comments.layout();
    }).toJS);
  }

  /// Client rect of a model position in the main document surface.
  web.DOMRect? rectAt(Position position) {
    final point = e._documentHost.selectionBridge.pointAt(position);
    if (point != null) {
      final range = e._document.createRange();
      try {
        range
          ..setStart(point.node, point.offset)
          ..setEnd(point.node, point.offset);
        final rects = range.getClientRects();
        for (var i = 0; i < rects.length; i++) {
          final rect = rects.item(i);
          if (rect != null && rect.height > 0) return rect;
        }
        final bounds = range.getBoundingClientRect();
        if (bounds.height > 0) return bounds;
      } catch (_) {}
    }
    return e._documentHost
        .blockElement(position.blockId)
        ?.getBoundingClientRect();
  }

  /// Selects [start]..[end], scrolls it into view and focuses the document.
  void selectRange(Position start, Position end, {bool focusDocument = true}) {
    e.dispatch(SetSelectionAction(Selection(anchor: start, focus: end)));
    final element = e._documentHost.blockElement(start.blockId);
    element?.scrollIntoView(
        web.ScrollIntoViewOptions(block: 'center', inline: 'nearest'));
    if (focusDocument) e.focus();
  }

  // ---------------------------------------------------------------------
  // Track changes, markup view, user name
  // ---------------------------------------------------------------------

  void setTrackChanges(bool value) {
    trackChanges = value;
    e._controller.config =
        e._controller.config.withSuggestingAuthor(value ? userName : null);
    e._statusState.textContent = value
        ? 'Controlar alterações ativado'
        : 'Controlar alterações desativado';
    sync(e.editorState);
  }

  void setUserName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    userName = trimmed;
    if (trackChanges) {
      e._controller.config =
          e._controller.config.withSuggestingAuthor(userName);
    }
    sync(e.editorState);
  }

  void setMarkupView(TaleweaverMarkupView view) {
    if (markup == view) return;
    markup = view;
    _applyMarkupView();
    sync(e.editorState);
  }

  void _applyMarkupView() {
    e.root.classList
      ..toggle(
          'tw-editor--markup-simple', markup == TaleweaverMarkupView.simple)
      ..toggle('tw-editor--markup-none', markup == TaleweaverMarkupView.none)
      ..toggle('tw-editor--markup-original',
          markup == TaleweaverMarkupView.original);
    e._documentHost.setSuggestionView(switch (markup) {
      TaleweaverMarkupView.none => SuggestionView.finalView,
      TaleweaverMarkupView.original => SuggestionView.originalView,
      _ => SuggestionView.suggesting,
    });
    applyReadOnly();
    markupSelect?.value = markup.name;
  }

  void applyReadOnly() {
    final readOnly = e._mode == TaleweaverEditorMode.viewer || forcesReadOnly;
    e._documentHost.setReadOnly(readOnly);
  }

  void setShowComments(bool value) {
    showComments = value;
    sync(e.editorState);
  }

  // ---------------------------------------------------------------------
  // Accept / reject / navigate changes
  // ---------------------------------------------------------------------

  List<_ReviewItem> _changesInSelection(EditorState editor) {
    final selection = editor.selection;
    if (isCollapsed(selection)) return const [];
    final state = editor.state;
    try {
      final start = spanStart(state, selection);
      final end = spanEnd(state, selection);
      return [
        for (final c in _changes)
          if (comparePositions(state, c.start, end) < 0 &&
              comparePositions(state, start, c.end) < 0)
            c,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Accepts ([accept]) or rejects the change(s) at the caret / in the
  /// selection; with [moveNext] the next change is selected afterwards.
  void resolveCurrent({required bool accept, bool moveNext = false}) {
    if (e._mode != TaleweaverEditorMode.editor) return;
    final editor = e.editorState;
    final inSelection = _changesInSelection(editor);
    final atCaret = changeAtCaret(editor);
    final targets =
        inSelection.isNotEmpty ? inSelection : [if (atCaret != null) atCaret];
    if (targets.isEmpty) {
      if (moveNext) navigateChange(1);
      e._statusState.textContent = 'Nenhuma alteração na seleção.';
      return;
    }
    if (targets.length == 1) {
      e.dispatch(accept
          ? AcceptSuggestionAction(targets.single.id)
          : RejectSuggestionAction(targets.single.id));
    } else {
      e.dispatch(TransactionAction((tx) {
        for (final t in targets) {
          tx.dispatch(accept
              ? AcceptSuggestionAction(t.id)
              : RejectSuggestionAction(t.id));
        }
      }));
    }
    activeSuggestionId = null;
    if (moveNext) navigateChange(1);
  }

  void resolveById(String id, {required bool accept}) {
    if (e._mode != TaleweaverEditorMode.editor) return;
    e.dispatch(
        accept ? AcceptSuggestionAction(id) : RejectSuggestionAction(id));
  }

  /// Selects the next ([delta] = 1) or previous (-1) tracked change.
  void navigateChange(int delta) {
    _refreshItems(e.editorState);
    if (_changes.isEmpty) {
      e._statusState.textContent = 'O documento não contém alterações.';
      return;
    }
    final target = _neighbour(_changes, delta);
    activeSuggestionId = target.id;
    selectRange(target.start, target.end);
  }

  /// Selects the next / previous comment and activates its balloon.
  void navigateComment(int delta) {
    _refreshItems(e.editorState);
    if (_comments.isEmpty) {
      e._statusState.textContent = 'O documento não contém comentários.';
      return;
    }
    final target = _neighbour(_comments, delta);
    activeCommentId = target.id;
    selectRange(target.start, target.end);
  }

  _ReviewItem _neighbour(List<_ReviewItem> items, int delta) {
    final editor = e.editorState;
    final state = editor.state;
    Position caret;
    try {
      caret = delta > 0
          ? spanEnd(state, editor.selection)
          : spanStart(state, editor.selection);
    } catch (_) {
      caret = editor.selection.focus;
    }
    int cmp(Position a, Position b) {
      try {
        return comparePositions(state, a, b);
      } catch (_) {
        return 0;
      }
    }

    if (delta > 0) {
      for (final item in items) {
        if (cmp(item.start, caret) >= 0 &&
            !(cmp(item.start, caret) == 0 && !isCollapsed(editor.selection))) {
          return item;
        }
      }
      return items.first;
    }
    for (final item in items.reversed) {
      if (cmp(item.start, caret) < 0) return item;
    }
    return items.last;
  }

  // ---------------------------------------------------------------------
  // Proofing
  // ---------------------------------------------------------------------

  void setSpellcheck(bool value) {
    spellcheck = value;
    _applySurfaceProofing();
    sync(e.editorState);
  }

  void setDefaultLanguage(String code) {
    proofLanguage = code;
    _applySurfaceProofing();
  }

  void _applySurfaceProofing() {
    final surface = e._documentHost.surface;
    surface.setAttribute('spellcheck', spellcheck ? 'true' : 'false');
    surface.setAttribute('lang', proofLanguage);
    e._headerHost?.surface.setAttribute('spellcheck', '$spellcheck');
    e._footerHost?.surface.setAttribute('spellcheck', '$spellcheck');
  }

  /// Language of the text at the caret: run → paragraph → document default.
  String languageAtCaret(EditorState state) {
    final run = e._activeAttrs(state)['lang'];
    if (run is String && run.isNotEmpty) return run;
    final block = e._focusBlock(state)?.attrs['lang'];
    if (block is String && block.isNotEmpty) return block;
    final root = getBlock(state.state, state.state.rootId)?.attrs['lang'];
    if (root is String && root.isNotEmpty) return root;
    return proofLanguage;
  }

  /// Applies [code] to the selection (or the caret paragraph).
  void applyLanguage(String code) {
    if (!canEdit) return;
    final editor = e.editorState;
    final selection = editor.selection;
    if (!isCollapsed(selection)) {
      e.dispatch(ApplyFormattingAction(selection, {'lang': code}));
      return;
    }
    final block = e._focusBlock(editor);
    if (block == null) return;
    final blockId = block.id;
    e.dispatch(ApplyOperationAction(
        (state) => setBlockAttrs(state, blockId, {'lang': code})));
  }

  // ---------------------------------------------------------------------
  // Status bar
  // ---------------------------------------------------------------------

  void _installStatusBar() {
    final words = e._statusWords;
    void clickable(web.HTMLElement el, String testId, String title,
        void Function() action) {
      el
        ..classList.add('tw-editor__status-item')
        ..setAttribute('role', 'button')
        ..setAttribute('tabindex', '0')
        ..setAttribute('title', title)
        ..setAttribute('data-testid', testId);
      el.addEventListener('click', ((web.Event _) => action()).toJS);
      el.addEventListener(
          'keydown',
          ((web.Event event) {
            final key = (event as web.KeyboardEvent).key;
            if (key == 'Enter' || key == ' ') {
              event.preventDefault();
              action();
            }
          }).toJS);
    }

    clickable(words, 'tw-status-words', 'Contar palavras',
        () => e._openWordCountDialog());
    clickable(e._statusPage, 'tw-status-page', 'Painel de navegação',
        () => setLeftPane(leftPane == 'navigation' ? null : 'navigation'));
    statusLanguage = e._element('span', null, _languageLabel(proofLanguage));
    clickable(statusLanguage, 'tw-status-language', 'Idioma de revisão',
        () => e._openLanguageDialog());
    statusTrack = e._element('span', null, '');
    clickable(statusTrack, 'tw-status-track', 'Controlar alterações', () {
      if (e._mode == TaleweaverEditorMode.editor) {
        setTrackChanges(!trackChanges);
      }
    });
    final parent = words.parentNode;
    final after = words.nextSibling;
    parent?.insertBefore(statusLanguage, after);
    parent?.insertBefore(statusTrack, statusLanguage.nextSibling);
    clickable(
        e._zoomLabel, 'tw-status-zoom', 'Zoom', () => e._openZoomDialog());

    final statusRight = e.root.querySelector('.tw-editor__status-right');
    if (statusRight != null) {
      final views = e._element('div', 'tw-editor__status-views');
      for (final view in const [
        ('reading', 'Modo de leitura'),
        ('paginated', 'Layout de impressão'),
        ('continuous', 'Layout da Web'),
      ]) {
        final button =
            e._document.createElement('button') as web.HTMLButtonElement
              ..type = 'button'
              ..className = 'tw-editor__status-view'
              ..title = view.$2
              ..setAttribute('aria-label', view.$2)
              ..setAttribute('data-view', view.$1)
              ..setAttribute('data-testid', 'tw-status-view-${view.$1}');
        button.addEventListener(
            'pointerdown', ((web.Event event) => event.preventDefault()).toJS);
        button.addEventListener(
            'click',
            ((web.Event _) {
              switch (view.$1) {
                case 'reading':
                  setReadingMode(!readingMode);
                case 'paginated':
                  setReadingMode(false);
                  e.setDocumentView(TaleweaverDocumentView.paginated);
                case 'continuous':
                  setReadingMode(false);
                  e.setDocumentView(TaleweaverDocumentView.continuous);
              }
            }).toJS);
        statusViewButtons.add(button);
        views.appendChild(button);
      }
      statusRight.insertBefore(views, statusRight.firstChild);
    }
  }

  void _syncStatus(EditorState state) {
    final selection = state.selection;
    if (!identical(state.state, _wordsState)) {
      _wordsState = state.state;
      _wordsTotal = e._wordCount(state);
    }
    final total = _wordsTotal;
    if (!isCollapsed(selection)) {
      final selected = getSelectionWordCount(state.state, selection).words;
      e._statusWords.textContent =
          '$selected de $total palavra${total == 1 ? '' : 's'}';
    } else {
      e._statusWords.textContent = '$total palavra${total == 1 ? '' : 's'}';
    }
    final language = languageAtCaret(state);
    statusLanguage
      ..textContent = _languageLabel(language)
      ..setAttribute('data-lang', language)
      ..classList.toggle('tw-editor__status-item--off', !spellcheck);
    statusTrack.textContent =
        'Controlar alterações: ${trackChanges ? 'Ativado' : 'Desativado'}';
    statusTrack.setAttribute('aria-pressed', '$trackChanges');
    for (final button in statusViewButtons) {
      final view = button.getAttribute('data-view');
      final pressed = switch (view) {
        'reading' => readingMode,
        'paginated' =>
          !readingMode && e._documentView == TaleweaverDocumentView.paginated,
        _ =>
          !readingMode && e._documentView == TaleweaverDocumentView.continuous,
      };
      button.setAttribute('aria-pressed', '$pressed');
    }
  }

  void _syncCommands(EditorState state) {
    final viewer = e._mode == TaleweaverEditorMode.viewer;
    e._setPressed('track-changes', trackChanges);
    e._setPressed('comments-show', showComments);
    e._setPressed('spellcheck', spellcheck);
    e._setPressed('navigation-pane', leftPane == 'navigation');
    e._setPressed('review-pane', leftPane == 'review');
    e._setPressed('view-reading', readingMode);
    e._setPressed('view-focus', focusMode);
    e._setPressed('gridlines', gridlines);
    final noComments = _comments.isEmpty;
    final noChanges = _changes.isEmpty;
    final editable = !viewer && !forcesReadOnly;
    void disable(String id, bool value) => e._commands[id]?.disabled = value;
    disable('comment-new', !editable);
    disable('comment-delete', !editable || activeCommentId == null);
    disable('comment-delete-all', !editable || noComments);
    disable('comment-prev', noComments);
    disable('comment-next', noComments);
    disable('change-prev', noChanges);
    disable('change-next', noChanges);
    final here =
        changeAtCaret(state) != null || _changesInSelection(state).isNotEmpty;
    for (final id in const [
      'accept-change',
      'accept-next',
      'reject-change',
      'reject-next'
    ]) {
      disable(id, viewer || noChanges || !here);
    }
    disable('accept-all', viewer || noChanges);
    disable('reject-all', viewer || noChanges);
    disable('accept-all-stop', viewer || noChanges);
    disable('track-changes', viewer);
    disable('proof-language', !editable);
    markupSelect?.disabled = false;
  }

  // ---------------------------------------------------------------------
  // Panes and view modes
  // ---------------------------------------------------------------------

  void setLeftPane(String? pane) {
    if (leftPane == pane) {
      if (pane == 'navigation') navigation.focusSearch();
      return;
    }
    if (leftPane == 'navigation') navigation.close();
    leftPane = pane;
    while (leftDock.firstChild != null) {
      leftDock.removeChild(leftDock.firstChild!);
    }
    leftDock.toggleAttribute('hidden', pane == null);
    e.root.classList.toggle('tw-editor--side-pane', pane != null);
    if (pane == 'navigation') {
      leftDock.appendChild(navigation.build());
      navigation.refresh(e.editorState);
    } else if (pane == 'review') {
      leftDock.appendChild(reviewPane.build());
      reviewPane.render();
    }
    _syncCommands(e.editorState);
    e._scheduleRulerLayout();
    scheduleLayout();
  }

  void setReadingMode(bool value) {
    if (readingMode == value) return;
    readingMode = value;
    if (value) {
      focusMode = false;
      e.root.classList.remove('tw-editor--focus');
      _viewBeforeReading = e._documentView;
      e.setDocumentView(TaleweaverDocumentView.continuous);
    } else {
      final before = _viewBeforeReading;
      _viewBeforeReading = null;
      if (before != null) e.setDocumentView(before);
    }
    e.root.classList.toggle('tw-editor--reading', value);
    _ensureExitButton();
    applyReadOnly();
    sync(e.editorState);
    e._scheduleRulerLayout();
  }

  void setFocusMode(bool value) {
    if (focusMode == value) return;
    if (value && readingMode) setReadingMode(false);
    focusMode = value;
    e.root.classList.toggle('tw-editor--focus', value);
    _ensureExitButton();
    sync(e.editorState);
    e._scheduleRulerLayout();
  }

  web.HTMLButtonElement? _exitButton;

  void _ensureExitButton() {
    final needed = readingMode || focusMode;
    if (!needed) {
      _exitButton?.remove();
      _exitButton = null;
      return;
    }
    final label = readingMode
        ? 'Sair do modo de leitura (Esc)'
        : 'Sair do modo Foco (Esc)';
    final button = _exitButton ??=
        (e._document.createElement('button') as web.HTMLButtonElement
          ..type = 'button'
          ..className = 'tw-editor__mode-exit'
          ..setAttribute('data-testid', 'tw-mode-exit')
          ..addEventListener(
              'click',
              ((web.Event _) {
                setReadingMode(false);
                setFocusMode(false);
              }).toJS));
    button.textContent = label;
    if (button.parentNode == null) e.root.appendChild(button);
  }

  void setGridlines(bool value) {
    gridlines = value;
    e.root.classList.toggle('tw-editor--gridlines', value);
    _syncCommands(e.editorState);
  }

  // ---------------------------------------------------------------------
  // Zoom
  // ---------------------------------------------------------------------

  void zoomToFit(String preset) {
    final page = e._pageConfigForState(e.editorState);
    double px(double points) => points * 96 / 72;
    final pageWidth = px(page.width);
    final pageHeight = px(page.height);
    final markupWidth =
        e.root.classList.contains('tw-editor--markup-area') ? 300.0 : 0.0;
    final availableWidth = e._workspace.clientWidth - 60.0 - markupWidth;
    final availableHeight = e._workspace.clientHeight - 60.0;
    if (availableWidth <= 0 || availableHeight <= 0) return;
    final zoom = switch (preset) {
      'page-width' => availableWidth / pageWidth,
      'text-width' => availableWidth /
          (pageWidth - px(page.margins.left) - px(page.margins.right))
              .clamp(1, double.infinity),
      'one-page' => [availableWidth / pageWidth, availableHeight / pageHeight]
          .reduce((a, b) => a < b ? a : b),
      'multi-page' => [
          availableWidth / pageWidth,
          availableHeight / (pageHeight * 2 + 24),
        ].reduce((a, b) => a < b ? a : b),
      _ => 1.0,
    };
    e.setZoom(zoom);
  }

  void _onWheel(web.Event event) {
    final wheel = event as web.WheelEvent;
    if (!wheel.ctrlKey && !wheel.metaKey) return;
    wheel.preventDefault();
    if (wheel.deltaY == 0) return;
    final step = wheel.deltaY < 0 ? .1 : -.1;
    e.setZoom(((e._zoom + step) * 10).roundToDouble() / 10);
  }

  // ---------------------------------------------------------------------
  // Keyboard
  // ---------------------------------------------------------------------

  void _onKeyDown(web.Event event) {
    final key = event as web.KeyboardEvent;
    if (key.defaultPrevented || key.isComposing) return;
    // Dialogs own their keys.
    final dialog = e._dialog;
    final target = key.target;
    if (dialog != null &&
        target != null &&
        dialog.contains(target as web.Node)) {
      return;
    }
    final primary = key.ctrlKey || key.metaKey;
    bool handled = false;
    if (primary && key.altKey && !key.shiftKey && key.code == 'KeyM') {
      if (canEdit) comments.startDraft();
      handled = true;
    } else if (primary && key.shiftKey && !key.altKey && key.code == 'KeyE') {
      if (e._mode == TaleweaverEditorMode.editor) {
        setTrackChanges(!trackChanges);
      }
      handled = true;
    } else if (primary && !key.altKey && !key.shiftKey && key.code == 'KeyF') {
      setLeftPane('navigation');
      navigation.prefillFromSelection();
      navigation.focusSearch();
      handled = true;
    } else if (key.key == 'Escape' &&
        e._dialog == null &&
        (readingMode || focusMode)) {
      setReadingMode(false);
      setFocusMode(false);
      handled = true;
    }
    if (handled) {
      key.preventDefault();
      key.stopPropagation();
    }
  }
}
