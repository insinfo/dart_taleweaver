@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:taleweaver/taleweaver.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'docx_test_support.dart';

/// A small Word-authored style package: a heading, formatted text (with a
/// superscript), a table and one feature outside the model (an outline text
/// effect) that must be reported.
Uint8List _sampleDocx() => fixture(
      '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Relatório anual</w:t></w:r></w:p>'
      '<w:p><w:r><w:t xml:space="preserve">Texto </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>importante</w:t></w:r>'
      '<w:r><w:rPr><w:outline/><w:vertAlign w:val="superscript"/></w:rPr><w:t>2</w:t></w:r></w:p>'
      '<w:tbl><w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="2000"/></w:tblGrid>'
      '<w:tr><w:tc><w:p><w:r><w:t>A1</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B1</w:t></w:r></w:p></w:tc></w:tr>'
      '</w:tbl><w:p><w:r><w:t>Fim</w:t></w:r></w:p>',
      parts: {
        'styles.xml': part(
            'styles',
            '<w:style w:type="paragraph" w:styleId="Heading1">'
                '<w:name w:val="heading 1"/></w:style>'),
      },
      rels: {'styles.xml': 'styles'},
    );

String _plainText(State state) => [
      for (final block in iterateLeafBlocksInDocumentOrder(state))
        if (block.inlineContent != null)
          block.inlineContent!.items
              .whereType<TextItem>()
              .map((i) => i.text)
              .join(),
    ].join('\n');

Future<void> _until(bool Function() condition, String what) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for $what');
}

void main() {
  test('Arquivo ribbon opens a DOCX and saves it back as DOCX', () async {
    final container = web.document.createElement('div') as web.HTMLElement;
    web.document.body!.appendChild(container);
    final editor = TaleweaverEditor.mount(
      container,
      options: const TaleweaverEditorOptions(initialText: 'Rascunho'),
    );
    addTearDown(() {
      editor.destroy();
      container.remove();
    });
    final status = editor.root.querySelector('[data-testid="tw-save-state"]')
        as web.HTMLElement;

    (editor.root.querySelector('[data-testid="tw-ribbon-tab-file"]')
            as web.HTMLButtonElement)
        .click();
    final save = editor.root.querySelector('[data-command="save-docx"]')
        as web.HTMLButtonElement?;
    expect(save, isNotNull);
    expect(save!.getAttribute('aria-label'), 'Salvar como DOCX');

    // Open: the command creates a native file input; feed it a file.
    (editor.root.querySelector('[data-command="open-docx"]')
            as web.HTMLButtonElement)
        .click();
    final input = editor.root.querySelector('.tw-editor__file-input')
        as web.HTMLInputElement?;
    expect(input, isNotNull);
    final transfer = web.DataTransfer();
    transfer.items.add(web.File(
      <JSAny>[_sampleDocx().toJS].toJS,
      'Relatorio.docx',
      web.FilePropertyBag(type: docxMediaType),
    ));
    input!.files = transfer.files;
    input.dispatchEvent(web.Event('change'));

    await _until(() => (status.textContent ?? '').startsWith('Carregado'),
        'the DOCX import');
    expect(status.textContent, 'Carregado com 1 aviso');
    expect(status.getAttribute('title'), docxFeatureMessages['text-effects']);
    expect(editor.documentTitle, 'Relatorio');
    final imported = editor.editorState.state;
    expect(_plainText(imported),
        'Relatório anual\nTexto importante2\nA1\nB1\nFim');
    final types = [
      for (final block in iterateLeafBlocksInDocumentOrder(imported)) block.type
    ];
    expect(types.first, 'heading');
    final superscript = [
      for (final block in iterateLeafBlocksInDocumentOrder(imported))
        ...?block.inlineContent?.items.whereType<TextItem>(),
    ].firstWhere((item) => item.text == '2');
    expect(superscript.attrs['verticalAlign'], 'super');

    // Save: intercept the download anchor and read the produced package.
    String? href;
    String? fileName;
    final listener = ((web.Event event) {
      final target = event.target;
      if (target != null && target.isA<web.HTMLAnchorElement>()) {
        final anchor = target as web.HTMLAnchorElement;
        href = anchor.href;
        fileName = anchor.download;
        event.preventDefault();
      }
    }).toJS;
    editor.root.addEventListener('click', listener, true.toJS);
    addTearDown(
        () => editor.root.removeEventListener('click', listener, true.toJS));
    save.click();

    expect(fileName, 'Relatorio.docx');
    expect(href, startsWith('blob:'));
    expect(status.textContent, 'DOCX salvo');
    final response = await web.window.fetch(href!.toJS).toDart;
    expect(response.headers.get('content-type'), docxMediaType);
    final bytes = (await response.arrayBuffer().toDart).toDart.asUint8List();
    expect(validateDocxPackage(bytes), isEmpty);
    final reopened = decodeDocx(bytes);
    expect(_plainText(reopened), _plainText(imported));
    expect(canonical(reopened)['tree'], canonical(imported)['tree']);
  });
}
