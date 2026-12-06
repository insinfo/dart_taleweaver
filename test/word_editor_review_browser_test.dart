@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/taleweaver.dart';

void main() {
  group('Revisão › Comentários', () {
    test('Ctrl+Alt+M composes, publishes, replies, edits, resolves, deletes',
        () async {
      final editor = _mount('Primeira frase do contrato. Segunda frase final.');
      editor.setUserName('Ana Revisora');
      final block = editor.editorState.selection.focus.blockId;
      _select(editor, block, 0, 8);

      _key(editor.surface, code: 'KeyM', key: 'm', ctrl: true, alt: true);
      final draft =
          _q(editor, 'tw-comment-draft-input') as web.HTMLTextAreaElement;
      expect(web.document.activeElement, draft);
      _type(draft, 'Rever este termo');
      _click(editor, 'tw-comment-draft-post');

      var comments = getComments(editor.editorState.state);
      expect(comments, hasLength(1));
      expect(comments.single.author, 'Ana Revisora');
      expect(comments.single.body, 'Rever este termo');
      expect(_q(editor, 'tw-comment-draft'), isNull);

      final balloon = _q(editor, 'tw-comment-balloon')!;
      expect(
          balloon
              .querySelector('[data-testid="tw-balloon-author"]')!
              .textContent,
          'Ana Revisora');
      expect(_q(editor, 'tw-comment-body')!.textContent, 'Rever este termo');
      expect(editor.surface.querySelector('.tw-comment'), isNotNull,
          reason: 'O intervalo comentado deve ficar realçado.');

      await _frames();
      expect(editor.root.classList.contains('tw-editor--markup-area'), isTrue);
      final anchorTop = editor.surface
          .querySelector('.tw-comment')!
          .getBoundingClientRect()
          .top;
      final page = editor.root.querySelector('.tw-editor__page')!;
      final balloonRect = balloon.getBoundingClientRect();
      expect((balloonRect.top - anchorTop).abs(), lessThan(24),
          reason: 'O balão acompanha a linha do texto comentado.');
      expect(balloonRect.left, greaterThan(page.getBoundingClientRect().right));

      // Reply.
      _click(editor, 'tw-comment-reply');
      _type(_q(editor, 'tw-comment-reply-input') as web.HTMLTextAreaElement,
          'Concordo');
      _click(editor, 'tw-comment-reply-submit');
      comments = getComments(editor.editorState.state);
      expect(comments.single.replies.single.body, 'Concordo');
      expect(comments.single.replies.single.author, 'Ana Revisora');

      // Edit.
      _click(editor, 'tw-comment-edit');
      final edit =
          _q(editor, 'tw-comment-edit-input') as web.HTMLTextAreaElement;
      expect(edit.value, 'Rever este termo');
      _type(edit, 'Termo revisto');
      _click(editor, 'tw-comment-edit-save');
      expect(
          getComments(editor.editorState.state).single.body, 'Termo revisto');

      // Resolve / reopen.
      _click(editor, 'tw-comment-resolve');
      expect(getComments(editor.editorState.state).single.resolved, isTrue);
      expect(
          _q(editor, 'tw-comment-balloon')!
              .classList
              .contains('tw-editor__balloon--resolved'),
          isTrue);
      _click(editor, 'tw-comment-resolve');
      expect(getComments(editor.editorState.state).single.resolved, isFalse);

      // Clicking a balloon selects the commented range.
      _caret(editor, block, 30);
      _click(editor, 'tw-comment-balloon');
      final range = getComments(editor.editorState.state).single.range;
      expect(editor.editorState.selection.anchor, range.start);
      expect(editor.editorState.selection.focus, range.end);

      // Delete.
      _click(editor, 'tw-comment-delete');
      expect(getComments(editor.editorState.state), isEmpty);
      expect(_q(editor, 'tw-comment-balloon'), isNull);
      await _frames();
      expect(editor.root.classList.contains('tw-editor--markup-area'), isFalse);
    });

    test('a caret comments its word; previous/next and delete all', () {
      final editor = _mount('alfa beta gama delta');
      final block = editor.editorState.selection.focus.blockId;
      _caret(editor, block, 6);
      editor.newComment();
      expect(_text(editor), 'beta');
      _type(_q(editor, 'tw-comment-draft-input') as web.HTMLTextAreaElement,
          'Primeiro');
      _click(editor, 'tw-comment-draft-post');

      // The first comment's two zero-width markers shift later offsets.
      _select(editor, block, 17, 22);
      expect(_text(editor), 'delta');
      editor.newComment();
      _type(_q(editor, 'tw-comment-draft-input') as web.HTMLTextAreaElement,
          'Segundo');
      _click(editor, 'tw-comment-draft-post');
      expect(getComments(editor.editorState.state), hasLength(2));
      expect(
          editor.root
              .querySelectorAll('[data-testid="tw-comment-balloon"]')
              .length,
          2);

      _caret(editor, block, 0);
      _command(editor, 'comment-next').click();
      expect(_text(editor), 'beta');
      _command(editor, 'comment-next').click();
      expect(_text(editor), 'delta');
      _command(editor, 'comment-prev').click();
      expect(_text(editor), 'beta');

      _command(editor, 'comment-delete-all').click();
      expect(getComments(editor.editorState.state), isEmpty);
      editor.dispatch(const UndoAction());
      expect(getComments(editor.editorState.state), hasLength(2),
          reason: 'Excluir todos é uma única etapa de desfazer.');
    });
  });

  group('Revisão › Controlar alterações', () {
    test('Ctrl+Shift+E, review pane, navigation and accept/reject', () async {
      final editor = _mount('Texto base do documento');
      editor.setUserName('Bruno');
      final block = editor.editorState.selection.focus.blockId;
      expect(editor.trackChanges, isFalse);

      _key(editor.surface, code: 'KeyE', key: 'E', ctrl: true, shift: true);
      expect(editor.trackChanges, isTrue);
      expect(editor.controller.config.suggestingAuthor, 'Bruno');
      expect(_q(editor, 'tw-status-track')!.textContent, contains('Ativado'));

      _caret(editor, block, 23);
      editor.dispatch(const InsertTextAction(' novo'));
      _select(editor, block, 0, 6);
      editor.dispatch(const DeleteBackwardAction());
      final kinds =
          getSuggestions(editor.editorState.state).map((s) => s.kind).toSet();
      expect(kinds, {'insertion', 'deletion'});
      expect(
          getSuggestions(editor.editorState.state)
              .every((s) => s.author == 'Bruno'),
          isTrue);

      // Toda a marcação: a balloon for the deletion only.
      final balloons =
          editor.root.querySelectorAll('[data-testid="tw-change-balloon"]');
      expect(balloons.length, 1);
      expect(balloons.item(0)!.textContent, contains('Excluído'));

      // Painel de revisão.
      _command(editor, 'review-pane').click();
      final pane = _q(editor, 'tw-review-pane')!;
      final items = pane.querySelectorAll('[data-testid="tw-review-item"]');
      expect(items.length, 2);
      expect(
          _q(editor, 'tw-review-summary')!.textContent, contains('2 revisões'));
      expect(pane.textContent, contains('Bruno'));

      // Próxima alteração, then accept it and move to the next.
      _caret(editor, block, 0);
      _command(editor, 'change-next').click();
      final first = getResolvedSuggestions(editor.editorState.state)
          .firstWhere((s) => s.kind == 'deletion');
      expect(editor.editorState.selection.anchor, first.range.start);
      _command(editor, 'accept-next').click();
      expect(
          getResolvedSuggestions(editor.editorState.state)
              .map((s) => s.kind)
              .toList(),
          ['insertion']);
      expect(editor.surface.textContent, isNot(contains('Texto ')));
      final insertion = getResolvedSuggestions(editor.editorState.state).single;
      expect(editor.editorState.selection.anchor, insertion.range.start,
          reason: 'Aceitar e mover seleciona a próxima alteração.');

      _command(editor, 'reject-change').click();
      expect(getResolvedSuggestions(editor.editorState.state), isEmpty);
      expect(editor.surface.textContent, isNot(contains('novo')));
      expect(
          _q(editor, 'tw-review-pane')!
              .querySelectorAll('[data-testid="tw-review-item"]')
              .length,
          0);

      _key(editor.surface, code: 'KeyE', key: 'E', ctrl: true, shift: true);
      expect(editor.trackChanges, isFalse);
      expect(editor.controller.config.suggestingAuthor, isNull);
    });

    test('markup views: simple hides deletions, none/original are read-only',
        () {
      final editor = _mount('um dois tres');
      final block = editor.editorState.selection.focus.blockId;
      editor.setTrackChanges(true);
      _select(editor, block, 3, 7);
      editor.dispatch(const DeleteBackwardAction());
      _caret(editor, block, 12);
      editor.dispatch(const InsertTextAction(' quatro'));

      final select = _q(editor, 'tw-markup-view') as web.HTMLSelectElement;
      select.value = 'simple';
      select.dispatchEvent(web.Event('change'));
      expect(editor.markupView, TaleweaverMarkupView.simple);
      expect(
          editor.root.classList.contains('tw-editor--markup-simple'), isTrue);
      final deleted = editor.surface.querySelector('.tw-rev--del')!;
      expect(web.window.getComputedStyle(deleted).display, 'none');
      expect(editor.surface.querySelector('.tw-rev--ins'), isNotNull);
      expect(editor.surface.querySelector('.tw-rev-changed'), isNotNull,
          reason: 'Barra de alteração na margem.');
      expect(_q(editor, 'tw-change-balloon'), isNull);
      expect(editor.surface.getAttribute('contenteditable'), 'true');

      editor.setMarkupView(TaleweaverMarkupView.none);
      expect(editor.surface.getAttribute('contenteditable'), 'false');
      expect(editor.surface.textContent, contains('um  tres quatro'));
      editor.setMarkupView(TaleweaverMarkupView.original);
      expect(editor.surface.textContent, contains('um dois tres'));
      expect(editor.surface.textContent, isNot(contains('quatro')));
      editor.setMarkupView(TaleweaverMarkupView.all);
      expect(editor.surface.getAttribute('contenteditable'), 'true');
      expect(editor.surface.textContent, contains('dois'));
      expect(editor.surface.textContent, contains('quatro'));
    });

    test('user name dialog renames the reviewing author', () {
      final editor = _mount('abc');
      editor.setTrackChanges(true);
      _command(editor, 'user-name').click();
      final input = _q(editor, 'tw-user-name-input') as web.HTMLInputElement;
      input.value = 'Carla Souza';
      _click(editor, 'tw-user-name-apply');
      expect(editor.userName, 'Carla Souza');
      expect(editor.controller.config.suggestingAuthor, 'Carla Souza');
    });
  });

  group('Revisão de texto', () {
    test('spellcheck toggle and proofing language dialog', () {
      final editor = _mount('Hello world e texto');
      final block = editor.editorState.selection.focus.blockId;
      expect(editor.surface.getAttribute('spellcheck'), 'true');
      expect(editor.surface.getAttribute('lang'), 'pt-BR');
      expect(
          _q(editor, 'tw-status-language')!.textContent, 'Português (Brasil)');

      _command(editor, 'spellcheck').click();
      expect(editor.surface.getAttribute('spellcheck'), 'false');
      _command(editor, 'spellcheck').click();
      expect(editor.surface.getAttribute('spellcheck'), 'true');

      _select(editor, block, 0, 11);
      _click(editor, 'tw-status-language');
      final select = _q(editor, 'tw-language-select') as web.HTMLSelectElement;
      select.value = 'en-US';
      _click(editor, 'tw-language-apply');
      expect(editor.surface.querySelector('span[lang="en-US"]')!.textContent,
          'Hello world');
      _caret(editor, block, 3);
      expect(_q(editor, 'tw-status-language')!.textContent,
          'Inglês (Estados Unidos)');

      // A caret applies the language to the whole paragraph.
      _caret(editor, block, 15);
      _command(editor, 'proof-language').click();
      (_q(editor, 'tw-language-select') as web.HTMLSelectElement).value =
          'es-ES';
      _click(editor, 'tw-language-apply');
      expect(getBlock(editor.editorState.state, block)!.attrs['lang'], 'es-ES');
      expect(editor.surface.querySelector('span[lang="es-ES"]'), isNotNull);
    });

    test('word count dialog and live selection count', () {
      final editor = _mount('Um dois três.\nQuatro cinco');
      expect(_q(editor, 'tw-status-words')!.textContent, '5 palavras');
      final first = firstLeafBlock(
              editor.editorState.state,
              getBlock(
                  editor.editorState.state, editor.editorState.state.rootId)!)
          .id;
      _select(editor, first, 0, 7);
      expect(_q(editor, 'tw-status-words')!.textContent, '2 de 5 palavras');

      final last = editor.editorState.selection.focus.blockId;
      _caret(editor, last, 0);
      _click(editor, 'tw-status-words');
      expect(_q(editor, 'tw-word-count-dialog'), isNotNull);
      String stat(String id) => _q(editor, 'tw-word-count-$id')!.textContent!;
      expect(stat('words'), '5');
      expect(stat('paragraphs'), '2');
      expect(stat('characters'),
          '${'Um dois três.'.length + 'Quatro cinco'.length}');
      expect(stat('charactersExcludingSpaces'),
          '${'Umdoistrês.Quatrocinco'.length}');
      expect(int.parse(stat('lines')), greaterThanOrEqualTo(2));
      expect(int.parse(stat('pages')), greaterThanOrEqualTo(1));
      _click(editor, 'tw-word-count-close');
      expect(_q(editor, 'tw-word-count-dialog'), isNull);
    });
  });

  group('Exibir', () {
    test('Ctrl+F opens the navigation pane with headings and results',
        () async {
      final editor =
          _mount('Introdução\nTexto de apoio\nConclusão\nTexto final');
      final state = editor.editorState.state;
      final blocks = [
        for (final b in iterateLeafBlocksInDocumentOrder(state)) b.id,
      ];
      _caret(editor, blocks[0], 0);
      editor.dispatch(const SetHeadingLevelAction(1));
      _caret(editor, blocks[2], 0);
      editor.dispatch(const SetHeadingLevelAction(2));
      _caret(editor, blocks[3], 2);

      _key(editor.surface, code: 'KeyF', key: 'f', ctrl: true);
      final pane = _q(editor, 'tw-navigation-pane');
      expect(pane, isNotNull);
      expect(editor.root.classList.contains('tw-editor--side-pane'), isTrue);
      final search = _q(editor, 'tw-nav-search') as web.HTMLInputElement;
      expect(web.document.activeElement, search);
      expect(_q(editor, 'tw-find-dialog'), isNull,
          reason: 'Ctrl+F abre o painel, não a caixa de diálogo.');

      final headings = pane!.querySelectorAll('[data-testid="tw-nav-heading"]');
      expect(headings.length, 2);
      expect(headings.item(1)!.textContent, 'Conclusão');
      expect(
          (headings.item(1) as web.Element)
              .classList
              .contains('tw-editor__nav-heading--current'),
          isTrue);
      (headings.item(0) as web.HTMLElement).click();
      expect(editor.editorState.selection.focus.blockId, blocks[0]);

      search.value = 'Texto';
      search.dispatchEvent(web.Event('input'));
      final results = pane.querySelectorAll('[data-testid="tw-nav-result"]');
      expect(results.length, 2);
      expect(_q(editor, 'tw-nav-count')!.textContent, contains('2'));
      expect(editor.surface.querySelectorAll('.tw-find').length, 2);
      (results.item(1) as web.HTMLElement).click();
      expect(editor.editorState.selection.anchor,
          Position(blockId: blocks[3], offset: 0));
      expect(editor.editorState.selection.focus,
          Position(blockId: blocks[3], offset: 5));

      _click(editor, 'tw-pane-close');
      expect(_q(editor, 'tw-navigation-pane'), isNull);
      expect(editor.surface.querySelector('.tw-find'), isNull);
    });

    test('zoom: Ctrl+wheel, presets and the zoom dialog', () async {
      final editor = _mount('Zoom');
      final workspace = _q(editor, 'tw-editor-workspace')!;
      final event = web.WheelEvent(
          'wheel',
          web.WheelEventInit(
              deltaY: -120, ctrlKey: true, bubbles: true, cancelable: true));
      workspace.dispatchEvent(event);
      expect(event.defaultPrevented, isTrue);
      expect(editor.zoom, closeTo(1.1, .001));

      _command(editor, 'zoom-100').click();
      expect(editor.zoom, 1);
      editor.zoomToFit('page-width');
      final pageWidth = editor.root
          .querySelector('.tw-editor__page')!
          .getBoundingClientRect()
          .width;
      expect(
          pageWidth, lessThanOrEqualTo(workspace.clientWidth.toDouble() + 1));
      editor.zoomToFit('multi-page');
      expect(editor.zoom, lessThan(1));

      _click(editor, 'tw-status-zoom');
      final percent = _q(editor, 'tw-zoom-percent') as web.HTMLInputElement;
      percent.value = '150';
      percent.dispatchEvent(web.Event('input'));
      _click(editor, 'tw-zoom-apply');
      expect(editor.zoom, 1.5);
      expect(editor.root.querySelector('.tw-editor__zoom-percent')!.textContent,
          '150%');
    });

    test('reading mode, focus mode and gridlines', () {
      final editor = _mount('Leitura');
      expect(editor.documentView, TaleweaverDocumentView.paginated);
      _command(editor, 'view-reading').click();
      expect(editor.root.classList.contains('tw-editor--reading'), isTrue);
      expect(editor.surface.getAttribute('contenteditable'), 'false');
      expect(editor.documentView, TaleweaverDocumentView.continuous);
      expect(_q(editor, 'tw-mode-exit'), isNotNull);
      _key(editor.surface, key: 'Escape', code: 'Escape');
      expect(editor.root.classList.contains('tw-editor--reading'), isFalse);
      expect(editor.surface.getAttribute('contenteditable'), 'true');
      expect(editor.documentView, TaleweaverDocumentView.paginated);

      _click(editor, 'tw-status-view-reading');
      expect(editor.root.classList.contains('tw-editor--reading'), isTrue);
      _click(editor, 'tw-mode-exit');
      expect(editor.root.classList.contains('tw-editor--reading'), isFalse);

      _command(editor, 'view-focus').click();
      expect(editor.root.classList.contains('tw-editor--focus'), isTrue);
      expect(editor.surface.getAttribute('contenteditable'), 'true');
      final ribbon = editor.root.querySelector('.tw-editor__ribbon')!;
      expect(web.window.getComputedStyle(ribbon).display, 'none');
      _key(editor.surface, key: 'Escape', code: 'Escape');
      expect(editor.root.classList.contains('tw-editor--focus'), isFalse);

      _command(editor, 'gridlines').click();
      expect(editor.root.classList.contains('tw-editor--gridlines'), isTrue);
      expect(
          _command(editor, 'gridlines').getAttribute('aria-pressed'), 'true');
    });

    test('viewer mode keeps view and navigation commands available', () {
      final editor = _mount('Somente leitura');
      editor.setMode(TaleweaverEditorMode.viewer);
      expect(_command(editor, 'navigation-pane').disabled, isFalse);
      expect(_command(editor, 'word-count').disabled, isFalse);
      expect(_command(editor, 'comment-new').disabled, isTrue);
      expect(_command(editor, 'track-changes').disabled, isTrue);
      _command(editor, 'navigation-pane').click();
      expect(_q(editor, 'tw-navigation-pane'), isNotNull);
    });
  });
}

TaleweaverEditor _mount(String text) {
  final container = web.document.createElement('div') as web.HTMLElement;
  container.style.width = '1200px';
  web.document.body!.appendChild(container);
  final editor = TaleweaverEditor.mount(
    container,
    // Ctrl-based shortcut events: pin the Ctrl convention on a Mac host too.
    options:
        TaleweaverEditorOptions(initialText: text, height: '760px', mac: false),
  );
  addTearDown(() {
    editor.destroy();
    container.remove();
  });
  return editor;
}

extension on TaleweaverEditor {
  web.HTMLElement get surface =>
      root.querySelector('[data-testid="tw-editor-surface"]')!
          as web.HTMLElement;
}

void _select(TaleweaverEditor editor, BlockId block, int from, int to) {
  editor.dispatch(SetSelectionAction(Selection(
    anchor: Position(blockId: block, offset: from),
    focus: Position(blockId: block, offset: to),
  )));
}

void _caret(TaleweaverEditor editor, BlockId block, int offset) =>
    _select(editor, block, offset, offset);

String _text(TaleweaverEditor editor) => extractText(
    editor.editorState.state,
    editor.editorState.selection,
    builtinEmbedSerializer,
    SuggestionView.suggesting);

web.Element? _q(TaleweaverEditor editor, String testId) =>
    editor.root.querySelector('[data-testid="$testId"]');

void _click(TaleweaverEditor editor, String testId) {
  final element = _q(editor, testId);
  expect(element, isNotNull, reason: '$testId ausente');
  (element! as web.HTMLElement).click();
}

web.HTMLButtonElement _command(TaleweaverEditor editor, String command) {
  final element = editor.root.querySelector('[data-command="$command"]');
  expect(element, isNotNull, reason: 'Comando $command ausente');
  return element! as web.HTMLButtonElement;
}

void _type(web.HTMLTextAreaElement area, String text) {
  area.value = text;
  area.dispatchEvent(web.Event('input'));
}

void _key(web.EventTarget target,
    {required String code,
    required String key,
    bool ctrl = false,
    bool alt = false,
    bool shift = false}) {
  target.dispatchEvent(web.KeyboardEvent(
    'keydown',
    web.KeyboardEventInit(
      key: key,
      code: code,
      ctrlKey: ctrl,
      altKey: alt,
      shiftKey: shift,
      bubbles: true,
      cancelable: true,
    ),
  ));
}

Future<void> _frames() async {
  for (var i = 0; i < 3; i++) {
    final completer = Completer<void>();
    web.window.requestAnimationFrame(((double _) => completer.complete()).toJS);
    await completer.future;
  }
  await Future<void>.delayed(const Duration(milliseconds: 30));
}
