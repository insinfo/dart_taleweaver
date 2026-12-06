part of taleweaver_word_editor;

/// Margin balloons (Word's *markup area*): comment threads in every markup
/// view that shows comments, plus deletion / formatting balloons in *Toda a
/// marcação*. Each balloon is aligned with its anchor and stacked so that
/// balloons never overlap.
class _CommentsPane {
  _CommentsPane(this.r);

  final _WordReview r;
  TaleweaverEditor get e => r.e;

  /// Pending *Novo comentário* (not yet in the model).
  Selection? draftRange;
  String draftText = '';
  String? editingId;
  String editText = '';
  String? replyingId;
  String replyText = '';
  String? editingReply;

  String _renderKey = '';
  final List<({Position anchor, web.HTMLElement element})> _placed = [];

  // -------------------------------------------------------------------
  // Commands
  // -------------------------------------------------------------------

  /// Opens the composer for the selection; a caret selects its word first.
  void startDraft() {
    if (!r.canEdit) return;
    var editor = e.editorState;
    var selection = editor.selection;
    if (isCollapsed(selection)) {
      final word = _wordAround(editor.state, selection.focus);
      if (word == null) {
        e._statusState.textContent =
            'Selecione o texto que receberá o comentário.';
        return;
      }
      e.dispatch(SetSelectionAction(word));
      editor = e.editorState;
      selection = editor.selection;
    }
    final state = editor.state;
    try {
      if (selectionContextOf(state, selection.anchor) != state.rootId ||
          selectionContextOf(state, selection.focus) != state.rootId) {
        e._statusState.textContent =
            'Comentários só podem ser inseridos no corpo do documento.';
        return;
      }
    } catch (_) {
      return;
    }
    draftRange = selection;
    draftText = '';
    editingId = null;
    replyingId = null;
    r.showComments = true;
    if (r.markup != TaleweaverMarkupView.all &&
        r.markup != TaleweaverMarkupView.simple) {
      r.setMarkupView(TaleweaverMarkupView.all);
    }
    r.sync(e.editorState);
    r.comments.layout();
    _focusField('draft');
  }

  Selection? _wordAround(State state, Position caret) {
    final block = resolveBlock(state, caret.blockId)?.block;
    final content = block?.inlineContent;
    if (content == null) return null;
    final buffer = StringBuffer();
    for (final item in content.items) {
      buffer.write(item is TextItem ? item.text : '￼');
    }
    final text = buffer.toString();
    final word = RegExp(r'[\p{L}\p{N}_]', unicode: true);
    bool isWord(int i) => i >= 0 && i < text.length && word.hasMatch(text[i]);
    var start = caret.offset.clamp(0, text.length).toInt();
    var end = start;
    if (!isWord(start) && isWord(start - 1)) {
      start--;
      end = start;
    }
    if (!isWord(start)) return null;
    while (isWord(start - 1)) {
      start--;
    }
    while (isWord(end)) {
      end++;
    }
    return Selection(
      anchor: Position(blockId: caret.blockId, offset: start),
      focus: Position(blockId: caret.blockId, offset: end),
    );
  }

  void cancelDraft() {
    draftRange = null;
    draftText = '';
    r.sync(e.editorState);
    e.focus();
  }

  void postDraft() {
    final range = draftRange;
    final body = draftText.trim();
    if (range == null) return;
    if (body.isEmpty) {
      _focusField('draft');
      return;
    }
    final now = r.now();
    final id = 'c$now-${e.editorState.state.doc.comments.length + 1}';
    e.dispatch(SetSelectionAction(range));
    final before = e.editorState.state;
    e.dispatch(AddCommentAction(id, r.userName, body, now));
    draftRange = null;
    draftText = '';
    if (identical(before, e.editorState.state)) {
      e._statusState.textContent = 'Não foi possível comentar esta seleção.';
    } else {
      r.activeCommentId = id;
    }
    r.sync(e.editorState);
  }

  void deleteComment(String id) {
    if (!r.canEdit) return;
    e.dispatch(DeleteCommentAction(id));
    if (r.activeCommentId == id) r.activeCommentId = null;
  }

  void deleteActive() {
    final id = r.activeCommentId;
    if (id != null) deleteComment(id);
  }

  void deleteAll() {
    if (!r.canEdit) return;
    final ids = [for (final c in r.commentItems) c.id];
    final orphaned = [
      for (final c in getComments(e.editorState.state))
        if (c.range.orphaned) c.id.value,
    ];
    final all = [...ids, ...orphaned];
    if (all.isEmpty) return;
    e.dispatch(TransactionAction((tx) {
      for (final id in all) {
        tx.dispatch(DeleteCommentAction(id));
      }
    }));
    r.activeCommentId = null;
  }

  void toggleResolved(_ReviewItem item) {
    if (!r.canEdit) return;
    final resolved = item.comment?.resolved == true;
    e.dispatch(resolved
        ? ReopenCommentAction(item.id)
        : ResolveCommentAction(item.id));
  }

  void saveEdit(String id) {
    final body = editText.trim();
    final replyId = editingReply;
    editingId = null;
    editingReply = null;
    if (body.isNotEmpty && r.canEdit) {
      e.dispatch(ApplyOperationAction((state) => replyId == null
          ? editComment(state, CommentId(id), body)
          : editReply(state, CommentId(id), replyId, body)));
    }
    r.sync(e.editorState);
  }

  void submitReply(String id) {
    final body = replyText.trim();
    if (body.isEmpty) {
      _focusField('reply');
      return;
    }
    replyingId = null;
    replyText = '';
    if (r.canEdit) {
      final now = r.now();
      e.dispatch(AddReplyAction(id, 'r$now', r.userName, body, now));
    }
    r.activeCommentId = id;
    r.sync(e.editorState);
  }

  void deleteReplyOf(String id, String replyId) {
    if (!r.canEdit) return;
    e.dispatch(
        ApplyOperationAction((s) => deleteReply(s, CommentId(id), replyId)));
  }

  // -------------------------------------------------------------------
  // Rendering
  // -------------------------------------------------------------------

  void render() {
    final visible = r.balloonsVisible;
    final showChanges = visible && r.markup == TaleweaverMarkupView.all;
    final comments = visible ? r.commentItems : const <_ReviewItem>[];
    final changes = showChanges
        ? [
            for (final c in r.changeItems)
              if (c.kind != 'insertion') c,
          ]
        : const <_ReviewItem>[];
    final key = [
      visible,
      r.canEdit,
      r.activeCommentId,
      r.activeSuggestionId,
      draftRange == null ? '' : 'draft',
      editingId,
      editingReply,
      replyingId,
      for (final c in comments)
        '${c.id}:${c.comment!.body}:${c.comment!.resolved}:'
            '${c.comment!.replies.map((reply) => '${reply.id}=${reply.body}').join(';')}',
      for (final c in changes) '${c.id}:${c.kind}:${c.excerpt}',
    ].join('|');
    if (key == _renderKey) return;
    _renderKey = key;

    final active = e._document.activeElement;
    final focusedRole = active != null && r.markupLayer.contains(active)
        ? active.getAttribute('data-role')
        : null;

    final layer = r.markupLayer;
    while (layer.firstChild != null) {
      layer.removeChild(layer.firstChild!);
    }
    _placed.clear();

    final state = e.editorState.state;
    final entries = <({Position anchor, web.HTMLElement element})>[
      for (final c in comments) (anchor: c.start, element: _commentBalloon(c)),
      for (final c in changes) (anchor: c.start, element: _changeBalloon(c)),
      if (draftRange case final Selection range)
        (anchor: _startOf(state, range), element: _draftBalloon()),
    ];
    entries.sort((a, b) {
      try {
        return comparePositions(state, a.anchor, b.anchor);
      } catch (_) {
        return 0;
      }
    });
    for (final entry in entries) {
      layer.appendChild(entry.element);
      _placed.add(entry);
    }
    if (focusedRole != null) _focusField(focusedRole);
  }

  Position _startOf(State state, Selection range) {
    try {
      return spanStart(state, range);
    } catch (_) {
      return range.anchor;
    }
  }

  /// Stacks the balloons next to the page, aligned with their anchors.
  void layout() {
    final stack = r.markupLayer.parentElement;
    final show = _placed.isNotEmpty;
    final wasShown = e.root.classList.contains('tw-editor--markup-area');
    e.root.classList.toggle('tw-editor--markup-area', show);
    if (wasShown != show) e._scheduleRulerLayout();
    if (!show || stack == null) return;
    final stackRect = stack.getBoundingClientRect();
    final pageRect = e._page.getBoundingClientRect();
    final left = pageRect.right - stackRect.left + 16;
    var cursor = 0.0;
    for (final entry in _placed) {
      final rect = r.rectAt(entry.anchor);
      var top = rect == null ? cursor : rect.top - stackRect.top - 4;
      if (top < cursor) top = cursor;
      entry.element.style
        ..top = '${top.toStringAsFixed(1)}px'
        ..left = '${left.toStringAsFixed(1)}px';
      cursor = top + entry.element.offsetHeight + 8;
    }
  }

  web.HTMLElement _header(String author, int createdAt, {String? badge}) {
    final avatar = e._element(
        'span', 'tw-editor__balloon-avatar', _initials(author))
      ..style.background = _authorColor(author);
    final who = e._element('div', 'tw-editor__balloon-who')
      ..appendChild(e._element('strong', 'tw-editor__balloon-author', author)
        ..setAttribute('data-testid', 'tw-balloon-author'))
      ..appendChild(
          e._element('small', 'tw-editor__balloon-date', _reviewDate(createdAt))
            ..setAttribute('data-testid', 'tw-balloon-date'));
    final header = e._element('div', 'tw-editor__balloon-header')
      ..appendChild(avatar)
      ..appendChild(who);
    if (badge != null) {
      header.appendChild(e._element('span', 'tw-editor__balloon-badge', badge));
    }
    return header;
  }

  web.HTMLButtonElement _action(String label, String testId, void Function() f,
      {bool primary = false}) {
    final button = e._document.createElement('button') as web.HTMLButtonElement
      ..type = 'button'
      ..className =
          'tw-editor__balloon-action${primary ? ' tw-editor__balloon-action--primary' : ''}'
      ..textContent = label
      ..setAttribute('data-testid', testId);
    button.addEventListener(
        'click',
        ((web.Event event) {
          event.stopPropagation();
          f();
        }).toJS);
    return button;
  }

  web.HTMLTextAreaElement _field(String role, String testId, String value,
      String placeholder, void Function(String) onInput,
      {required void Function() onSubmit, required void Function() onCancel}) {
    final area =
        e._document.createElement('textarea') as web.HTMLTextAreaElement
          ..className = 'tw-editor__balloon-input'
          ..value = value
          ..placeholder = placeholder
          ..rows = 2
          ..setAttribute('data-role', role)
          ..setAttribute('data-testid', testId)
          ..setAttribute('aria-label', placeholder);
    area.addEventListener('input', ((web.Event _) => onInput(area.value)).toJS);
    area.addEventListener(
        'keydown',
        ((web.Event event) {
          final key = event as web.KeyboardEvent;
          // Keep editor shortcuts (and the document keymap) out of the box.
          key.stopPropagation();
          if (key.key == 'Enter' && e._isPrimaryModifier(key)) {
            key.preventDefault();
            onSubmit();
          } else if (key.key == 'Escape') {
            key.preventDefault();
            onCancel();
          }
        }).toJS);
    area.addEventListener(
        'click', ((web.Event event) => event.stopPropagation()).toJS);
    return area;
  }

  void _focusField(String role) {
    final found = r.markupLayer.querySelector('[data-role="$role"]');
    if (found != null) {
      final field = found as web.HTMLTextAreaElement;
      field.focus();
      final end = field.value.length;
      field.setSelectionRange(end, end);
    }
  }

  web.HTMLElement _draftBalloon() {
    final balloon = e._element('div',
        'tw-editor__balloon tw-editor__balloon--comment tw-editor__balloon--active tw-editor__balloon--draft')
      ..setAttribute('data-testid', 'tw-comment-draft');
    balloon
      ..appendChild(_header(r.userName, r.now()))
      ..appendChild(_field('draft', 'tw-comment-draft-input', draftText,
          'Comece a digitar um comentário', (v) => draftText = v,
          onSubmit: postDraft, onCancel: cancelDraft));
    final actions = e._element('div', 'tw-editor__balloon-actions')
      ..appendChild(_action('Cancelar', 'tw-comment-draft-cancel', cancelDraft))
      ..appendChild(_action('Publicar', 'tw-comment-draft-post', postDraft,
          primary: true));
    balloon.appendChild(actions);
    return balloon;
  }

  web.HTMLElement _commentBalloon(_ReviewItem item) {
    final comment = item.comment!;
    final active = item.id == r.activeCommentId;
    final balloon = e._element(
        'div',
        'tw-editor__balloon tw-editor__balloon--comment'
            '${active ? ' tw-editor__balloon--active' : ''}'
            '${comment.resolved ? ' tw-editor__balloon--resolved' : ''}')
      ..setAttribute('data-testid', 'tw-comment-balloon')
      ..setAttribute('data-comment-id', item.id)
      ..setAttribute('role', 'note')
      ..setAttribute('aria-label', 'Comentário de ${comment.author}');
    balloon.appendChild(_header(comment.author, comment.createdAt,
        badge: comment.resolved ? 'Resolvido' : null));
    final editable = r.canEdit;
    if (editingId == item.id && editingReply == null) {
      balloon.appendChild(_field('edit', 'tw-comment-edit-input', editText,
          'Editar comentário', (v) => editText = v,
          onSubmit: () => saveEdit(item.id),
          onCancel: () {
            editingId = null;
            r.sync(e.editorState);
          }));
      balloon.appendChild(e._element('div', 'tw-editor__balloon-actions')
        ..appendChild(_action('Cancelar', 'tw-comment-edit-cancel', () {
          editingId = null;
          r.sync(e.editorState);
        }))
        ..appendChild(_action(
            'Salvar', 'tw-comment-edit-save', () => saveEdit(item.id),
            primary: true)));
    } else {
      balloon.appendChild(
          e._element('p', 'tw-editor__balloon-body', comment.body)
            ..setAttribute('data-testid', 'tw-comment-body'));
    }
    for (final reply in comment.replies) {
      final node = e._element('div', 'tw-editor__balloon-reply')
        ..setAttribute('data-testid', 'tw-comment-reply-item')
        ..appendChild(_header(reply.author, reply.createdAt));
      if (editingId == item.id && editingReply == reply.id) {
        node.appendChild(_field('edit', 'tw-comment-edit-input', editText,
            'Editar resposta', (v) => editText = v,
            onSubmit: () => saveEdit(item.id),
            onCancel: () {
              editingId = null;
              editingReply = null;
              r.sync(e.editorState);
            }));
        node.appendChild(e._element('div', 'tw-editor__balloon-actions')
          ..appendChild(_action(
              'Salvar', 'tw-comment-edit-save', () => saveEdit(item.id),
              primary: true)));
      } else {
        node.appendChild(
            e._element('p', 'tw-editor__balloon-body', reply.body));
        if (editable) {
          node.appendChild(e._element('div', 'tw-editor__balloon-actions')
            ..appendChild(_action('Editar', 'tw-comment-reply-edit', () {
              editingId = item.id;
              editingReply = reply.id;
              editText = reply.body;
              replyingId = null;
              r.sync(e.editorState);
              _focusField('edit');
            }))
            ..appendChild(_action('Excluir', 'tw-comment-reply-delete',
                () => deleteReplyOf(item.id, reply.id))));
        }
      }
      balloon.appendChild(node);
    }
    if (replyingId == item.id) {
      balloon.appendChild(_field('reply', 'tw-comment-reply-input', replyText,
          'Responder', (v) => replyText = v,
          onSubmit: () => submitReply(item.id),
          onCancel: () {
            replyingId = null;
            r.sync(e.editorState);
          }));
      balloon.appendChild(e._element('div', 'tw-editor__balloon-actions')
        ..appendChild(_action('Cancelar', 'tw-comment-reply-cancel', () {
          replyingId = null;
          r.sync(e.editorState);
        }))
        ..appendChild(_action(
            'Responder', 'tw-comment-reply-submit', () => submitReply(item.id),
            primary: true)));
    } else if (editable && editingId != item.id) {
      balloon.appendChild(e._element('div', 'tw-editor__balloon-actions')
        ..appendChild(_action('Responder', 'tw-comment-reply', () {
          replyingId = item.id;
          replyText = '';
          editingId = null;
          r.activeCommentId = item.id;
          r.sync(e.editorState);
          _focusField('reply');
        }))
        ..appendChild(_action(comment.resolved ? 'Reabrir' : 'Resolver',
            'tw-comment-resolve', () => toggleResolved(item)))
        ..appendChild(_action('Editar', 'tw-comment-edit', () {
          editingId = item.id;
          editingReply = null;
          editText = comment.body;
          replyingId = null;
          r.sync(e.editorState);
          _focusField('edit');
        }))
        ..appendChild(_action(
            'Excluir', 'tw-comment-delete', () => deleteComment(item.id))));
    }
    balloon.addEventListener(
        'click',
        ((web.Event _) {
          r.activeCommentId = item.id;
          r.selectRange(item.start, item.end, focusDocument: false);
          r.sync(e.editorState);
        }).toJS);
    return balloon;
  }

  web.HTMLElement _changeBalloon(_ReviewItem item) {
    final active = item.id == r.activeSuggestionId;
    final balloon = e._element(
        'div',
        'tw-editor__balloon tw-editor__balloon--change tw-editor__balloon--${item.kind}'
            '${active ? ' tw-editor__balloon--active' : ''}')
      ..setAttribute('data-testid', 'tw-change-balloon')
      ..setAttribute('data-suggestion-id', item.id);
    balloon
      ..appendChild(_header(item.author, item.createdAt))
      ..appendChild(e._element('p', 'tw-editor__balloon-body')
        ..appendChild(e._element('strong', null, '${_changeLabel(item)}: '))
        ..appendChild(e._element('span', null, _changeDetail(item))));
    if (e._mode == TaleweaverEditorMode.editor) {
      balloon.appendChild(e._element('div', 'tw-editor__balloon-actions')
        ..appendChild(_action('Aceitar', 'tw-change-accept',
            () => r.resolveById(item.id, accept: true),
            primary: true))
        ..appendChild(_action('Rejeitar', 'tw-change-reject',
            () => r.resolveById(item.id, accept: false))));
    }
    balloon.addEventListener(
        'click',
        ((web.Event _) {
          r.activeSuggestionId = item.id;
          r.selectRange(item.start, item.end, focusDocument: false);
        }).toJS);
    return balloon;
  }
}

String _changeLabel(_ReviewItem item) => switch (item.kind) {
      'insertion' => 'Inserido',
      'deletion' => 'Excluído',
      'formatting' => 'Formatado',
      'comment' => 'Comentário',
      _ => item.kind,
    };

/// Human description of a tracked change (Word's balloon text).
String _changeDetail(_ReviewItem item) {
  if (item.kind != 'formatting') {
    return item.excerpt.isEmpty ? '¶' : item.excerpt;
  }
  final attrs = item.proposedAttrs ?? const {};
  String describe(String key, Object? value) => switch (key) {
        'bold' => value == true ? 'Negrito' : 'Sem negrito',
        'italic' => value == true ? 'Itálico' : 'Sem itálico',
        'underline' => value == true ? 'Sublinhado' : 'Sem sublinhado',
        'strikethrough' => value == true ? 'Tachado' : 'Sem tachado',
        'fontSize' => switch (fontSizeAttrToPt(value)) {
            final pt? => 'Tamanho: ${formatFontSizePtLabel(pt)} pt',
            _ => 'Tamanho',
          },
        'fontFamily' => 'Fonte: $value',
        'color' || 'textColor' => 'Cor da fonte',
        'highlight' || 'backgroundColor' => 'Realce',
        'lang' => 'Idioma: ${_languageLabel('$value')}',
        'link' => 'Link',
        _ => key,
      };
  final parts = [
    for (final entry in attrs.entries) describe(entry.key, entry.value),
  ];
  return parts.isEmpty ? 'Formatação' : parts.join(', ');
}
