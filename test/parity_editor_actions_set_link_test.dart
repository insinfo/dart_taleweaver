// Parity port of (packages/core/src/editor/actions/):
//   set-link.test.ts, select-all.test.ts.
library;

import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart'
    show buildDocument, buildBlock, inlineContent, text;
import 'support/editor_actions_f1_helpers.dart';

TextItem? _first(Editor editor) {
  final p = getBlock(editor.document, firstChildId(editor.document)!);
  final items = p?.inlineContent?.items ?? const <InlineItem>[];
  if (items.isEmpty || items.first is! TextItem) return null;
  return items.first as TextItem;
}

Editor _clickHere({bool backward = false}) {
  final editor = createEditor(makeConfig());
  editor.dispatch(const InsertTextAction('click here'));
  final pId = firstChildId(editor.document)!;
  editor.dispatch(SetSelectionAction(
      backward ? span(pId, 10, pId, 0) : span(pId, 0, pId, 10)));
  return editor;
}

const _bodyP1 = BlockId('bp0');
const _bodyP2 = BlockId('bp1');
const _hdrRoot = BlockId('hdr-root');
const _hdrP1 = BlockId('hdr-c1');
const _hdrP2 = BlockId('hdr-c2');
const _ftrRoot = BlockId('ftr-root');
const _ftrP1 = BlockId('ftr-c1');

List<Block> _body() => [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'bp0', lastChildId: 'bp1'),
      buildBlock(
        id: 'bp0',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: 'bp1',
        inlineContent: inlineContent([text('body one')]),
      ),
      buildBlock(
        id: 'bp1',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'bp0',
        inlineContent: inlineContent([text('body two')]),
      ),
    ];

State _docWithHeaderFooter() => buildDocument(
      rootId: 'doc',
      blocks: _body(),
      templateContents: [
        buildBlock(
            id: 'hdr-root',
            type: 'document',
            firstChildId: 'hdr-c1',
            lastChildId: 'hdr-c2'),
        buildBlock(
          id: 'hdr-c1',
          type: 'paragraph',
          parentId: 'hdr-root',
          nextSiblingId: 'hdr-c2',
          inlineContent: inlineContent([text('alpha')]),
        ),
        buildBlock(
          id: 'hdr-c2',
          type: 'paragraph',
          parentId: 'hdr-root',
          prevSiblingId: 'hdr-c1',
          inlineContent: inlineContent([text('beta')]),
        ),
        buildBlock(
            id: 'ftr-root',
            type: 'document',
            firstChildId: 'ftr-c1',
            lastChildId: 'ftr-c1'),
        buildBlock(
          id: 'ftr-c1',
          type: 'paragraph',
          parentId: 'ftr-root',
          inlineContent: inlineContent([text('footer text')]),
        ),
      ],
    );

Editor _buildEditor(State document, BlockId id, int offset) => createEditor(
      EditorConfig(
        componentRegistry: componentRegistry,
        attrRegistry: testAttrRegistry,
        containerWidth: 600,
      ),
      document: document,
      selection: caret(id, offset),
    );

void main() {
  group('handleSetLink', () {
    test('no-op on collapsed selection (no link can target a single cursor)',
        () {
      final editor = createEditor(makeConfig());
      editor.dispatch(const InsertTextAction('hello'));
      final before = editor.snapshot();
      final storedBefore = editor.storedAttrs;
      editor.dispatch(const SetLinkAction('https://example.com'));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.storedAttrs?['link'], storedBefore?['link']);
    });

    test('sets link attr on selected text', () {
      final editor = _clickHere();
      editor.dispatch(const SetLinkAction('https://example.com'));
      final item = _first(editor);
      expect(item, isNotNull);
      expect(item!.text, 'click here');
      expect(item.attrs['link'], 'https://example.com');
    });

    test('clears link attr when given null (link removed)', () {
      final editor = _clickHere();
      editor.dispatch(const SetLinkAction('https://example.com'));
      expect(_first(editor)?.attrs['link'], 'https://example.com');
      editor.dispatch(const SetLinkAction(null));
      expect(_first(editor)?.attrs.containsKey('link'), isFalse);
    });

    test('clears link attr when given empty string', () {
      final editor = _clickHere();
      editor.dispatch(const SetLinkAction('https://example.com'));
      expect(_first(editor)?.attrs['link'], 'https://example.com');
      editor.dispatch(const SetLinkAction(''));
      expect(_first(editor)?.attrs.containsKey('link'), isFalse);
    });

    test('clearing a link that never existed leaves the content unchanged', () {
      final editor = _clickHere();
      final beforeText = _first(editor)?.text;
      final beforeLink = _first(editor)?.attrs['link'];
      editor.dispatch(const SetLinkAction(null));
      expect(_first(editor)?.text, beforeText);
      expect(_first(editor)?.attrs['link'], beforeLink);
    });

    test('preserves selection DIRECTION (a backward selection stays backward)',
        () {
      final editor = _clickHere(backward: true);
      editor.dispatch(const SetLinkAction('https://example.com'));
      expect(_first(editor)?.attrs['link'], 'https://example.com');
      expect(editor.selection.anchor.offset, 10);
      expect(editor.selection.focus.offset, 0);
    });

    test('undo restores the pre-link state', () {
      final editor = _clickHere();
      editor.dispatch(const SetLinkAction('https://example.com'));
      expect(_first(editor)?.attrs['link'], 'https://example.com');
      editor.dispatch(const UndoAction());
      expect(_first(editor)?.attrs.containsKey('link'), isFalse);
    });
  });

  group('SELECT_ALL — context-aware span', () {
    test('caret in the MAIN body selects the whole main tree', () {
      final editor = _buildEditor(_docWithHeaderFooter(), _bodyP1, 2);
      editor.dispatch(const SelectAllAction());
      final Selection(:anchor, :focus) = editor.selection;
      expect(anchor.blockId, _bodyP1);
      expect(anchor.offset, 0);
      expect(focus.blockId, _bodyP2);
      expect(focus.offset, 'body two'.length);
      expect(selectionContextOf(editor.document, anchor.blockId),
          editor.document.rootId);
      expect(selectionContextOf(editor.document, focus.blockId),
          editor.document.rootId);
      expect(anchor.blockId, isNot(_hdrP1));
      expect(focus.blockId, isNot(_hdrP2));
      expect(focus.blockId, isNot(_ftrP1));
    });

    test('caret in a HEADER body selects ONLY that header', () {
      final editor = _buildEditor(_docWithHeaderFooter(), _hdrP1, 1);
      editor.dispatch(const SelectAllAction());
      final Selection(:anchor, :focus) = editor.selection;
      expect(anchor.blockId, _hdrP1);
      expect(anchor.offset, 0);
      expect(focus.blockId, _hdrP2);
      expect(focus.offset, 'beta'.length);
      expect(selectionContextOf(editor.document, anchor.blockId), _hdrRoot);
      expect(selectionContextOf(editor.document, focus.blockId), _hdrRoot);
      expect(anchor.blockId, isNot(_bodyP1));
      expect(focus.blockId, isNot(_bodyP2));
      expect(focus.blockId, isNot(_ftrP1));
    });

    test('caret in a FOOTER body selects ONLY that footer', () {
      final editor = _buildEditor(_docWithHeaderFooter(), _ftrP1, 3);
      editor.dispatch(const SelectAllAction());
      final Selection(:anchor, :focus) = editor.selection;
      expect(anchor.blockId, _ftrP1);
      expect(anchor.offset, 0);
      expect(focus.blockId, _ftrP1);
      expect(focus.offset, 'footer text'.length);
      expect(selectionContextOf(editor.document, anchor.blockId), _ftrRoot);
      expect(selectionContextOf(editor.document, focus.blockId), _ftrRoot);
    });

    test('NO-REGRESSION: main-only doc spans the whole main tree', () {
      final editor = _buildEditor(
          buildDocument(rootId: 'doc', blocks: _body()), _bodyP1, 1);
      editor.dispatch(const SelectAllAction());
      final Selection(:anchor, :focus) = editor.selection;
      expect(anchor.blockId, _bodyP1);
      expect(anchor.offset, 0);
      expect(focus.blockId, _bodyP2);
      expect(focus.offset, 'body two'.length);
    });
  });
}
