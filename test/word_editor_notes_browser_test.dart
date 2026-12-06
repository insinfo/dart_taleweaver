@TestOn('browser')
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/taleweaver.dart';

/// Word shell: notas de rodapé e de fim editáveis no Layout de impressão
/// (área no pé da página, abaixo do separador) e no Layout web (no fim).
void main() {
  var containers = 0;

  const smallPage = EditorConfig(
    pageConfig: PageConfig(
      width: 320,
      height: 300,
      margins: PageMargins(top: 24, right: 24, bottom: 24, left: 24),
    ),
  );

  TaleweaverEditor mountEditor({
    String initialText = 'Texto com referência',
    TaleweaverDocumentView view = TaleweaverDocumentView.paginated,
  }) {
    final container = web.document.createElement('div') as web.HTMLElement
      ..id = 'tw-notes-${containers++}'
      ..style.setProperty('width', '760px')
      ..style.setProperty('height', '700px');
    web.document.body!.appendChild(container);
    final editor = TaleweaverEditor.mount(
      container,
      options: TaleweaverEditorOptions(
        initialText: initialText,
        editorConfig: smallPage,
        documentView: view,
        mac: false,
      ),
    );
    addTearDown(() {
      if (!editor.isDestroyed) {
        editor.clearAutosave();
        editor.destroy();
      }
      container.remove();
    });
    return editor;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 400));

  web.HTMLElement surface(TaleweaverEditor editor) =>
      editor.root.querySelector('[data-testid="tw-editor-surface"]')
          as web.HTMLElement;

  List<web.HTMLElement> notes(TaleweaverEditor editor) {
    final list = editor.root.querySelectorAll('[data-testid="tw-note"]');
    return [
      for (var i = 0; i < list.length; i++) list.item(i)! as web.HTMLElement,
    ];
  }

  web.HTMLElement noteSurface(web.HTMLElement note) =>
      note.querySelector('[data-testid="tw-note-surface"]') as web.HTMLElement;

  void caretAfter(TaleweaverEditor editor, String needle) {
    for (final block
        in iterateLeafBlocksInDocumentOrder(editor.editorState.state)) {
      final content = block.inlineContent;
      if (content == null) continue;
      final text = content.items.whereType<TextItem>().map((t) => t.text);
      final at = text.join().indexOf(needle);
      if (at < 0) continue;
      final p = Position(blockId: block.id, offset: at + needle.length);
      editor.dispatch(SetSelectionAction(Selection(anchor: p, focus: p)));
      return;
    }
    fail('"$needle" não encontrado');
  }

  web.DOMRect pageRect(TaleweaverEditor editor, String region, int page) =>
      (surface(editor).querySelector(
                  '.tw-editor__page-$region[data-page-number="$page"]')
              as web.HTMLElement)
          .getBoundingClientRect();

  String noteText(web.HTMLElement note) => noteSurface(note).textContent ?? '';

  test('inserir nota de rodapé leva o cursor à nota no pé da página', () async {
    final editor = mountEditor();
    caretAfter(editor, 'Texto');
    editor.dispatch(const InsertFootnoteAction());
    await settle();

    final all = notes(editor);
    expect(all, hasLength(1));
    final note = all.single;
    expect(note.getAttribute('data-note-kind'), 'footnote');
    expect(
        note.querySelector('[data-testid="tw-note-number"]')!.textContent, '1');
    // The caret (model and browser focus) is inside the note body.
    final focus = editor.editorState.selection.focus.blockId;
    expect(getEmbedContent(editor.editorState.state, focus), isNotNull);
    expect(noteSurface(note).contains(web.document.activeElement), isTrue);

    // Typing goes into the note, never into the paragraph.
    editor.dispatch(const InsertTextAction('Texto da nota'));
    expect(noteText(note), 'Texto da nota');
    expect(surface(editor).textContent, isNot(contains('Texto da nota')));

    // The note sits at the foot of page 1: below the text, above the footer.
    await settle();
    expect(note.hasAttribute('data-tw-note-pending'), isFalse);
    expect(note.getAttribute('data-page-number'), '1');
    final rect = note.getBoundingClientRect();
    final reference = surface(editor)
        .querySelector('[data-tw-note-ref]')!
        .getBoundingClientRect();
    expect(rect.top, greaterThan(reference.bottom));
    expect(
        rect.bottom, lessThanOrEqualTo(pageRect(editor, 'footer', 1).top + 1));
    expect(rect.top, greaterThan(pageRect(editor, 'footer', 1).top - 80));
    // A separator rule is drawn above the note area.
    expect(
        surface(editor).querySelector(
            '[data-tw-note-area][data-page-number="1"] .tw-editor__note-separator'),
        isNotNull);
  });

  test('digitação real (beforeinput) e desfazer dentro da nota', () async {
    final editor = mountEditor();
    caretAfter(editor, 'Texto');
    editor.dispatch(const InsertFootnoteAction());
    await settle();
    final note = notes(editor).single;
    final target = noteSurface(note);
    for (final ch in 'abc'.split('')) {
      target.dispatchEvent(web.InputEvent(
        'beforeinput',
        web.InputEventInit(
            inputType: 'insertText', data: ch, bubbles: true, cancelable: true),
      ));
    }
    expect(noteText(note), 'abc');
    editor.dispatch(const UndoAction());
    expect(noteText(notes(editor).single), isNot('abc'));
  });

  test('a nota acompanha a página da referência e sai quando ela é apagada',
      () async {
    final editor = mountEditor(initialText: 'Primeira página');
    caretAfter(editor, 'página');
    editor.dispatch(const PageBreakAction());
    editor.dispatch(const InsertTextAction('Segunda página'));
    editor.dispatch(const InsertFootnoteAction());
    editor.dispatch(const InsertTextAction('Nota da segunda'));
    await settle();
    await settle();
    final note = notes(editor).single;
    expect(note.getAttribute('data-page-number'), '2');
    final rect = note.getBoundingClientRect();
    expect(rect.top, greaterThan(pageRect(editor, 'header', 2).bottom));
    expect(
        rect.bottom, lessThanOrEqualTo(pageRect(editor, 'footer', 2).top + 1));

    // Deleting the reference deletes the note.
    caretAfter(editor, 'Segunda página');
    final at = editor.editorState.selection.focus;
    final after = Position(blockId: at.blockId, offset: at.offset + 1);
    editor.dispatch(SetSelectionAction(Selection(anchor: after, focus: after)));
    editor.dispatch(const DeleteBackwardAction());
    await settle();
    expect(notes(editor), isEmpty);
    expect(surface(editor).querySelector('[data-tw-note-ref]'), isNull);
    expect(getEmbedContentIds(editor.editorState.state), isEmpty);
  });

  test('numeração viva e duplo clique no número volta à referência', () async {
    final editor = mountEditor(initialText: 'Alfa beta gama');
    caretAfter(editor, 'gama');
    editor.dispatch(const InsertFootnoteAction());
    editor.dispatch(const InsertTextAction('Segunda nota'));
    caretAfter(editor, 'Alfa');
    editor.dispatch(const InsertFootnoteAction());
    editor.dispatch(const InsertTextAction('Primeira nota'));
    await settle();
    final all = notes(editor);
    expect(all.map(noteText), ['Primeira nota', 'Segunda nota']);
    expect(
        all.map((n) =>
            n.querySelector('[data-testid="tw-note-number"]')!.textContent),
        ['1', '2']);

    final number = all[1].querySelector('[data-testid="tw-note-number"]')!;
    number.dispatchEvent(web.MouseEvent(
        'dblclick', web.MouseEventInit(bubbles: true, cancelable: true)));
    final focus = editor.editorState.selection.focus;
    final host = getBlock(editor.editorState.state, focus.blockId);
    expect(host, isNotNull, reason: 'o cursor volta ao texto principal');
    final items = host!.inlineContent!.items;
    // The caret is right after the second call marker ("gama|²").
    var offset = 0;
    var markers = 0;
    for (final item in items) {
      offset += item is TextItem ? item.text.length : 1;
      if (item is EmbedItem) markers++;
      if (markers == 2) break;
    }
    expect(focus.offset, offset);
    expect(surface(editor).contains(web.document.activeElement), isTrue);

    // Double-clicking the reference mark opens its note.
    final ref = surface(editor).querySelectorAll('[data-tw-note-ref]').item(0)!
        as web.HTMLElement;
    ref.dispatchEvent(web.MouseEvent(
        'dblclick', web.MouseEventInit(bubbles: true, cancelable: true)));
    expect(
        getEmbedContent(editor.editorState.state,
            editor.editorState.selection.focus.blockId),
        isNotNull);
    expect(noteSurface(notes(editor)[0]).contains(web.document.activeElement),
        isTrue);
  });

  test('uma nota longa empurra o texto da página para a seguinte', () async {
    final editor = mountEditor(
        initialText: List.filled(12, 'linha de texto do corpo').join(' '));
    await settle();
    final before = int.parse(surface(editor).getAttribute('data-page-count')!);
    caretAfter(editor, 'linha');
    editor.dispatch(const InsertFootnoteAction());
    for (var i = 0; i < 8; i++) {
      editor.dispatch(InsertTextAction('Parágrafo $i da nota longa'));
      editor.dispatch(const SplitNodeAction());
    }
    await settle();
    await settle();
    final after = int.parse(surface(editor).getAttribute('data-page-count')!);
    expect(after, greaterThan(before));
    final note = notes(editor).single;
    expect(note.getAttribute('data-page-number'), '1');
    final rect = note.getBoundingClientRect();
    expect(
        rect.bottom, lessThanOrEqualTo(pageRect(editor, 'footer', 1).top + 1));
    // No body line is drawn under the note area.
    final area = surface(editor)
        .querySelector('[data-tw-note-area][data-page-number="1"]')!
        .getBoundingClientRect();
    final leaf = iterateLeafBlocksInDocumentOrder(editor.editorState.state)
        .firstWhere((b) => b.inlineContent != null);
    final paragraph =
        surface(editor).querySelector('[data-block-id="${leaf.id.value}"]')!;
    final rects = (web.document.createRange()..selectNodeContents(paragraph))
        .getClientRects();
    for (var i = 0; i < rects.length; i++) {
      final line = rects.item(i)!;
      expect(line.bottom <= area.top + 1 || line.top >= area.bottom - 1, isTrue,
          reason: 'linha do corpo sobreposta à área de notas');
    }
  });

  test('nota de fim aparece depois do texto, com numeração romana', () async {
    final editor = mountEditor();
    caretAfter(editor, 'Texto');
    editor.dispatch(const InsertEndnoteAction());
    editor.dispatch(const InsertTextAction('Fim'));
    await settle();
    await settle();
    final note = notes(editor).single;
    expect(note.getAttribute('data-note-kind'), 'endnote');
    expect(
        note.querySelector('[data-testid="tw-note-number"]')!.textContent, 'i');
    expect(noteText(note), 'Fim');
    expect(note.hasAttribute('data-tw-note-pending'), isFalse);
    final last = surface(editor)
        .querySelector('[data-tw-note-ref]')!
        .getBoundingClientRect();
    expect(note.getBoundingClientRect().top, greaterThan(last.bottom));
  });

  test('Layout web mostra as notas no fim do documento', () async {
    final editor = mountEditor(view: TaleweaverDocumentView.continuous);
    caretAfter(editor, 'Texto');
    editor.dispatch(const InsertFootnoteAction());
    editor.dispatch(const InsertTextAction('Nota web'));
    await settle();
    final note = notes(editor).single;
    expect(noteText(note), 'Nota web');
    expect(note.getBoundingClientRect().height, greaterThan(0));
    expect(note.getBoundingClientRect().top,
        greaterThan(surface(editor).getBoundingClientRect().bottom - 1));
    // Switching to print layout keeps the same note surface (and caret).
    final host = noteSurface(note);
    editor.setDocumentView(TaleweaverDocumentView.paginated);
    await settle();
    expect(identical(noteSurface(notes(editor).single), host), isTrue);
    expect(notes(editor).single.getAttribute('data-page-number'), '1');
  });

  test('desfazer a inserção remove a nota e devolve o foco ao texto', () async {
    final editor = mountEditor();
    caretAfter(editor, 'Texto');
    editor.dispatch(const InsertFootnoteAction());
    await settle();
    expect(notes(editor), hasLength(1));
    editor.dispatch(const UndoAction());
    await settle();
    expect(notes(editor), isEmpty);
    expect(
        getBlock(editor.editorState.state,
            editor.editorState.selection.focus.blockId),
        isNotNull);
    expect(surface(editor).contains(web.document.activeElement), isTrue);
  });
}
