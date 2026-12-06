// Parity port of packages/core/src/editor/actions/paste.test.ts.
//
// The TS suite ships a tiny DOM-free `<p>`-only HtmlParser; the Dart port uses
// the package:html-backed `dartHtmlParser` (same HtmlNode seam).
library;

import 'package:taleweaver/src/core/digital/html_parser.dart'
    show dartHtmlParser;
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

List<BlockId> _rootChildren(Editor e) => topLevelBlockIds(e.document);

Editor _paste(Editor editor, String t) {
  editor.dispatch(PasteAction(text: t));
  return editor;
}

EditorConfig _with({bool html = false, String? author}) => EditorConfig(
      componentRegistry: config.componentRegistry,
      attrRegistry: config.attrRegistry,
      containerWidth: config.containerWidth,
      htmlParser: html ? dartHtmlParser : null,
      suggestingAuthor: author,
    );

final _richConfig = _with(html: true);
final _suggestingConfig = _with(author: 'alice');
final _richSuggestingConfig = _with(html: true, author: 'alice');

State _clipFragment(String t, [Map<String, dynamic> attrs = const {}]) =>
    buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
          type: 'paragraph',
          inlineContent: InlineContent([TextItem(text: t, attrs: attrs)]),
        ),
      ]),
      const {},
      createTestAllocator('clip'),
    );

Set<String> _idsOf(State d, BlockId id, String attr) => {
      for (final item in resolveBlock(d, id)?.block.inlineContent?.items ??
          const <InlineItem>[])
        if (item is TextItem && item.attrs[attr] is String)
          item.attrs[attr] as String,
    };

void main() {
  group('handlePaste — multi-line plain-text paste', () {
    test('(1) single line into empty paragraph', () {
      final initial = createEditor(config);
      final paraId = firstChildId(initial.document)!;
      final next = _paste(initial, 'abc');
      final blocks = _rootChildren(next);
      expect(blocks, [paraId]);
      expect(getTextOf(next.document, paraId), 'abc');
      expect(next.selection, caret(paraId, 3));
    });

    test('(2) three lines into empty doc: 3 paragraphs', () {
      final next = _paste(createEditor(config), 'a\nb\nc');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['a', 'b', 'c']);
      expect(next.selection, caret(blocks[2], 1));
    });

    test('(3) two lines into the MIDDLE of helloworld at offset 5', () {
      final s = createEditor(config);
      final paraId = firstChildId(s.document)!;
      s.dispatch(const InsertTextAction('helloworld'));
      s.dispatch(SetSelectionAction(caret(paraId, 5)));
      final next = _paste(s, 'X\nY');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['helloX', 'Yworld']);
      expect(next.selection, caret(blocks[1], 1));
    });

    test("(4) trailing empty line a\\n: 'a' then an empty paragraph", () {
      final next = _paste(createEditor(config), 'a\n');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)], ['a', '']);
      expect(next.selection, caret(blocks[1], 0));
    });

    test("(5) empty MIDDLE line a\\n\\nb: 'a', empty para, 'b'", () {
      final next = _paste(createEditor(config), 'a\n\nb');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['a', '', 'b']);
      expect(next.selection, caret(blocks[2], 1));
    });

    test('(5b) leading empty line \\nY into a non-empty block', () {
      final s = createEditor(config);
      final paraId = firstChildId(s.document)!;
      s.dispatch(const InsertTextAction('world'));
      s.dispatch(SetSelectionAction(caret(paraId, 0)));
      final next = _paste(s, '\nY');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['', 'Yworld']);
      expect(next.selection, caret(blocks[1], 1));
    });

    test('(6) paste into an EXPANDED selection replaces it then inserts', () {
      final s = createEditor(config);
      final paraId = firstChildId(s.document)!;
      s.dispatch(const InsertTextAction('helloworld'));
      s.dispatch(SetSelectionAction(span(paraId, 5, paraId, 10)));
      final next = _paste(s, 'X\nY');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['helloX', 'Y']);
      expect(next.selection, caret(blocks[1], 1));
    });

    test("(7) new blocks inherit the target block's type (heading)", () {
      final s = createEditor(config);
      final paraId = firstChildId(s.document)!;
      s.dispatch(const SetHeadingLevelAction(1));
      expect(getBlock(s.document, paraId)?.type, 'heading');
      final next = _paste(s, 'a\nb');
      final blocks = _rootChildren(next);
      expect(blocks, hasLength(2));
      for (final id in blocks) {
        expect(getBlock(next.document, id)?.type, 'heading');
      }
      expect(getBlock(next.document, blocks[1])?.attrs, {'level': 1});
    });

    test('(8) k=4 lines into the middle of a non-empty block', () {
      final s = createEditor(config);
      final paraId = firstChildId(s.document)!;
      s.dispatch(const InsertTextAction('PREsuf'));
      s.dispatch(SetSelectionAction(caret(paraId, 3)));
      late Editor next;
      expect(() => next = _paste(s, 'L0\nL1\nL2\nL3'), returnsNormally);
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)],
          ['PREL0', 'L1', 'L2', 'L3suf']);
      expect(next.selection, caret(blocks[3], 2));
    });

    test('empty rawText is a no-op (same document)', () {
      final initial = createEditor(config);
      final before = initial.snapshot();
      _paste(initial, '');
      expect(identical(initial.document, before.document), isTrue);
    });

    test('\\r\\n line endings normalize to \\n', () {
      final next = _paste(createEditor(config), 'a\r\nb');
      final blocks = _rootChildren(next);
      expect([for (final b in blocks) getTextOf(next.document, b)], ['a', 'b']);
    });
  });

  group('handlePaste — plain text over a selection in a footnote body', () {
    test('replaces the selection (the delete guard resolves body blocks)', () {
      final typed = createEditor(config);
      typed.dispatch(const InsertTextAction('abc'));
      typed.dispatch(const InsertFootnoteAction());
      typed.dispatch(const InsertTextAction('hello'));
      final bodyId = typed.selection.focus.blockId;
      typed.dispatch(SetSelectionAction(span(bodyId, 1, bodyId, 4)));
      final next = _paste(typed, 'X');
      final items =
          resolveBlock(next.document, bodyId)!.block.inlineContent!.items;
      expect(items.map((it) => it is TextItem ? it.text : '').join(), 'hXo');
      expect(next.selection.focus, createPosition(bodyId, 2));
    });
  });

  group('handlePaste — paste-then-select-all preserves content (regression)',
      () {
    test('rapid sequential pastes then SELECT_ALL keeps all content', () {
      final initial = createEditor(config);
      final first = _paste(initial, 'one\ntwo');
      final second = _paste(first, 'three\nfour');
      second.dispatch(const SelectAllAction());
      final blocks = _rootChildren(second);
      expect([for (final b in blocks) getTextOf(second.document, b)],
          ['one', 'twothree', 'four']);
      expect(second.selection.anchor, createPosition(blocks[0], 0));
      expect(second.selection.focus, createPosition(blocks[2], 4));
    });
  });

  group('handlePaste — T10 rich routing: priority clip→html→text', () {
    test('prefers clip over html and text', () {
      final initial = createEditor(_richConfig);
      final clip = encodeFragmentClip(_clipFragment('FROM_CLIP'));
      initial.dispatch(
          PasteAction(clip: clip, html: '<p>FROM_HTML</p>', text: 'FROM_TEXT'));
      expect(
          getTextOf(initial.document, _rootChildren(initial)[0]), 'FROM_CLIP');
    });

    test('falls back to html when no clip present and parser is configured',
        () {
      final initial = createEditor(_richConfig);
      initial.dispatch(
          const PasteAction(html: '<p>FROM_HTML</p>', text: 'FROM_TEXT'));
      expect(
          getTextOf(initial.document, _rootChildren(initial)[0]), 'FROM_HTML');
    });

    test('falls back to text when no parser is configured', () {
      final initial = createEditor(config);
      initial.dispatch(
          const PasteAction(html: '<p>FROM_HTML</p>', text: 'FROM_TEXT'));
      expect(
          getTextOf(initial.document, _rootChildren(initial)[0]), 'FROM_TEXT');
    });

    test("malformed clip falls through to html (clip:'@@@')", () {
      final initial = createEditor(_richConfig);
      expect(decodeFragmentClip('@@@'), isNull);
      initial.dispatch(const PasteAction(
          clip: '@@@', html: '<p>FROM_HTML</p>', text: 'FROM_TEXT'));
      expect(
          getTextOf(initial.document, _rootChildren(initial)[0]), 'FROM_HTML');
    });

    test('plain {text} path — no regression on multi-line', () {
      final initial = createEditor(_richConfig);
      initial.dispatch(const PasteAction(text: 'a\nb\nc'));
      final blocks = _rootChildren(initial);
      expect([for (final b in blocks) getTextOf(initial.document, b)],
          ['a', 'b', 'c']);
      expect(initial.selection.focus, createPosition(blocks[2], 1));
    });

    test('no usable payload → no-op', () {
      final initial = createEditor(_richConfig);
      final before = initial.snapshot();
      initial.dispatch(const PasteAction());
      expect(identical(initial.document, before.document), isTrue);
      expect(initial.selection, before.selection);
    });
  });

  group('handlePaste — T10 suggesting mode with rich routing', () {
    test('rich html paste tracks ALL pasted text as ONE insertion id', () {
      final initial = createEditor(_richSuggestingConfig);
      initial.dispatch(const PasteAction(
          html: '<p>Hello</p><p>World</p>', text: 'Hello\nWorld'));
      final blocks = _rootChildren(initial);
      expect(blocks.length, greaterThanOrEqualTo(2));
      final all = {
        for (final id in blocks)
          ..._idsOf(initial.document, id, insertionSuggestionAttr),
      };
      expect(all, hasLength(1));
    });

    test('table in fragment is flattened to leaf paragraphs', () {
      final initial = createEditor(_richSuggestingConfig);
      initial.dispatch(const PasteAction(
          html: '<table><tbody><tr><td><p>Cell A</p></td><td><p>Cell B</p>'
              '</td></tr></tbody></table>',
          text: 'Cell A\tCell B'));
      final blocks = _rootChildren(initial);
      final allText =
          [for (final id in blocks) getTextOf(initial.document, id)].join('|');
      expect(allText, contains('Cell A'));
      expect(allText, contains('Cell B'));
      final all = {
        for (final id in blocks)
          ..._idsOf(initial.document, id, insertionSuggestionAttr),
      };
      expect(all.length, greaterThanOrEqualTo(1));
    });

    test('clip carrying a foreign INSERTION id re-tracks under a FRESH id', () {
      const carried = 'foreign-insertion-id-123';
      final clip = encodeFragmentClip(
          _clipFragment('CLIP_TEXT', {insertionSuggestionAttr: carried}));
      final e = createEditor(_suggestingConfig);
      e.dispatch(PasteAction(clip: clip, text: 'CLIP_TEXT'));
      final blocks = _rootChildren(e);
      expect(getTextOf(e.document, blocks[0]), 'CLIP_TEXT');
      final all = {
        for (final id in blocks)
          ..._idsOf(e.document, id, insertionSuggestionAttr),
      };
      expect(all, hasLength(1));
      expect(all.contains(carried), isFalse);
    });

    test(
        'clip carrying a foreign DELETION id + two stacked formatting tags is '
        'stripped — no provenance leaks', () {
      const carried = 'foreign-deletion-id-456';
      final clip = encodeFragmentClip(_clipFragment('CLIP_TEXT', {
        deletionSuggestionAttr: carried,
        'formattingSuggestionId:f1': true,
        'formattingSuggestionId:f2': '["color"]',
      }));
      final e = createEditor(_suggestingConfig);
      e.dispatch(PasteAction(clip: clip, text: 'CLIP_TEXT'));
      final blocks = _rootChildren(e);
      expect(getTextOf(e.document, blocks[0]), 'CLIP_TEXT');
      final del = {
        for (final id in blocks)
          ..._idsOf(e.document, id, deletionSuggestionAttr),
      };
      expect(del, isEmpty);
      final ins = {
        for (final id in blocks)
          ..._idsOf(e.document, id, insertionSuggestionAttr),
      };
      expect(ins, hasLength(1));
      for (final id in blocks) {
        for (final it in getBlock(e.document, id)!.inlineContent!.items) {
          expect(
              it.attrs.keys
                  .where((k) => k.startsWith('formattingSuggestionId')),
              isEmpty);
        }
      }
    });
  });
}
