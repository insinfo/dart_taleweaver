part of taleweaver_word_editor;

/// Word's vertical *Painel de revisão*: a summary and the list of every
/// tracked change and comment (author, type, date, text) in document order.
class _ReviewPane {
  _ReviewPane(this.r);

  final _WordReview r;
  TaleweaverEditor get e => r.e;

  web.HTMLElement? _summary;
  web.HTMLElement? _list;
  String _key = '';

  web.HTMLElement build() {
    _key = '';
    final pane = e._element('section', 'tw-editor__pane tw-editor__review-pane')
      ..setAttribute('data-testid', 'tw-review-pane')
      ..setAttribute('aria-label', 'Painel de revisão');
    final header = e._element('header', 'tw-editor__pane-header')
      ..appendChild(e._element('h2', null, 'Revisões'))
      ..appendChild(_closeButton(() => r.setLeftPane(null)));
    _summary = e._element('p', 'tw-editor__pane-summary')
      ..setAttribute('data-testid', 'tw-review-summary');
    _list = e._element('ol', 'tw-editor__review-list')
      ..setAttribute('data-testid', 'tw-review-list');
    pane
      ..appendChild(header)
      ..appendChild(_summary!)
      ..appendChild(_list!);
    return pane;
  }

  web.HTMLButtonElement _closeButton(void Function() onClose) {
    final close = e._document.createElement('button') as web.HTMLButtonElement
      ..type = 'button'
      ..className = 'tw-editor__pane-close'
      ..textContent = '×'
      ..title = 'Fechar'
      ..setAttribute('aria-label', 'Fechar painel')
      ..setAttribute('data-testid', 'tw-pane-close');
    close.addEventListener('click', ((web.Event _) => onClose()).toJS);
    return close;
  }

  void render() {
    final list = _list;
    final summary = _summary;
    if (list == null || summary == null) return;
    final state = e.editorState.state;
    final items = [...r.changeItems, ...r.commentItems];
    items.sort((a, b) {
      try {
        return comparePositions(state, a.start, b.start);
      } catch (_) {
        return 0;
      }
    });
    final key = [
      r.activeCommentId,
      r.activeSuggestionId,
      e._mode,
      for (final item in items)
        '${item.id}:${item.kind}:${item.excerpt}:${item.comment?.body}:${item.comment?.resolved}:${item.comment?.replies.length}',
    ].join('|');
    if (key == _key) return;
    _key = key;

    int count(String kind) => items.where((i) => i.kind == kind).length;
    final changes = r.changeItems.length;
    summary.textContent = '$changes ${changes == 1 ? 'revisão' : 'revisões'}'
        ' · ${count('insertion')} inserções · ${count('deletion')} exclusões'
        ' · ${count('formatting')} formatações'
        ' · ${count('comment')} comentários';

    while (list.firstChild != null) {
      list.removeChild(list.firstChild!);
    }
    if (items.isEmpty) {
      list.appendChild(e._element(
          'li', 'tw-editor__review-empty', 'Não há revisões neste documento.'));
      return;
    }
    for (final item in items) {
      final active = item.isComment
          ? item.id == r.activeCommentId
          : item.id == r.activeSuggestionId;
      final row = e._element('li',
          'tw-editor__review-item${active ? ' tw-editor__review-item--active' : ''}')
        ..setAttribute('data-testid', 'tw-review-item')
        ..setAttribute('data-kind', item.kind)
        ..setAttribute('data-id', item.id)
        ..setAttribute('tabindex', '0');
      final head = e._element('div', 'tw-editor__review-item-head')
        ..appendChild(e._element(
            'span', 'tw-editor__balloon-avatar', _initials(item.author))
          ..style.background = _authorColor(item.author))
        ..appendChild(e._element('strong', null, item.author))
        ..appendChild(
            e._element('span', 'tw-editor__review-kind', _changeLabel(item)))
        ..appendChild(e._element('small', null, _reviewDate(item.createdAt)));
      row.appendChild(head);
      final text = item.isComment
          ? (item.comment!.resolved
              ? '${item.comment!.body} (resolvido)'
              : item.comment!.body)
          : _changeDetail(item);
      row.appendChild(e._element('p', 'tw-editor__review-text', text));
      if (item.isComment && item.comment!.replies.isNotEmpty) {
        final n = item.comment!.replies.length;
        row.appendChild(e._element('small', 'tw-editor__review-replies',
            '$n ${n == 1 ? 'resposta' : 'respostas'}'));
      }
      if (!item.isComment && e._mode == TaleweaverEditorMode.editor) {
        final actions = e._element('div', 'tw-editor__balloon-actions');
        for (final accept in const [true, false]) {
          final button = e._document.createElement('button')
              as web.HTMLButtonElement
            ..type = 'button'
            ..className = 'tw-editor__balloon-action'
            ..textContent = accept ? 'Aceitar' : 'Rejeitar'
            ..setAttribute('data-testid',
                accept ? 'tw-review-item-accept' : 'tw-review-item-reject');
          button.addEventListener(
              'click',
              ((web.Event event) {
                event.stopPropagation();
                r.resolveById(item.id, accept: accept);
              }).toJS);
          actions.appendChild(button);
        }
        row.appendChild(actions);
      }
      void open() {
        if (item.isComment) {
          r.activeCommentId = item.id;
        } else {
          r.activeSuggestionId = item.id;
        }
        r.selectRange(item.start, item.end);
      }

      row.addEventListener('click', ((web.Event _) => open()).toJS);
      row.addEventListener(
          'keydown',
          ((web.Event event) {
            if ((event as web.KeyboardEvent).key == 'Enter') open();
          }).toJS);
      list.appendChild(row);
    }
  }
}
