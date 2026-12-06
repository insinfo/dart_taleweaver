// Port of `editor/actions/insert-node.test.ts`,
// `insert-inline-image-action.test.ts` and `insert-page-field-action.test.ts`.
//
// Divergence: no implicit final section — INSERT_NODE appends under the
// document root (the body root).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/page_field.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart' hide config;
import 'support/editor_actions_helpers.dart' as h show config;

BlockId _lastChildOf(State document, BlockId parentId) {
  final parent = getBlock(document, parentId);
  if (parent == null) throw StateError('lastChildOf: parent not found');
  return parent.lastChildId!;
}

final _config600 = EditorConfig(
  componentRegistry: componentRegistry,
  attrRegistry: testAttrRegistry,
  containerWidth: 600,
);

const _bodyP = BlockId('p');
const _hdrP1 = BlockId('hdr-c1');
const _fnP = BlockId('fn-c1');

State _docWithBody() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('ab')])),
    ]);

State _docWithHeaderBody([List<InlineItem>? headerItems]) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('body text')])),
    ], templateContents: [
      buildBlock(
          id: 'hdr-root',
          type: 'document',
          firstChildId: 'hdr-c1',
          lastChildId: 'hdr-c1'),
      buildBlock(
          id: 'hdr-c1',
          type: 'paragraph',
          parentId: 'hdr-root',
          inlineContent: inlineContent(headerItems ?? [text('Page ')])),
    ], embedContents: [
      buildBlock(
          id: 'fn-root',
          type: 'document',
          firstChildId: 'fn-c1',
          lastChildId: 'fn-c1'),
      buildBlock(
          id: 'fn-c1',
          type: 'paragraph',
          parentId: 'fn-root',
          inlineContent: inlineContent([text('note')])),
    ]);

Editor _buildEditor(State document, BlockId id, int offset,
        [EditorConfig? c]) =>
    createEditor(c ?? _config600,
        document: document, selection: caret(id, offset));

List<EmbedItem> _embedsOf(List<InlineItem>? items, String type) => [
      for (final it in items ?? const <InlineItem>[])
        if (it is EmbedItem && it.embedType == type) it
    ];

List<EmbedItem> _bodyImages(State d, BlockId id) =>
    _embedsOf(getBlock(d, id)?.inlineContent?.items, inlineImageEmbedType);

String _flat(List<InlineItem> items) =>
    items.map((it) => it is TextItem ? it.text : '<embed>').join();

void main() {
  group('handleInsertNode — BlockInit shape (T31)', () {
    test('inserts an inline-bearing-leaf paragraph with inlineContent items',
        () {
      final initial = newEditor(h.config);
      final body = bodyRootOf(initial.document);
      final beforeLastId = getBlock(initial.document, body)!.lastChildId;
      initial.dispatch(const InsertNodeAction(BlockInit(
        type: 'paragraph',
        attrs: {},
        inlineContent: InlineContent([
          TextItem(text: 'hello', attrs: {'bold': true})
        ]),
      )));
      final newId = _lastChildOf(initial.document, body);
      expect(newId, isNot(beforeLastId));
      final inserted = getBlock(initial.document, newId)!;
      expect(inserted.type, 'paragraph');
      expect(inserted.inlineContent!.items.length, 1);
      final first = inserted.inlineContent!.items[0] as TextItem;
      expect(first.text, 'hello');
      expect(first.attrs, {'bold': true});
    });

    test('inserts a list-item with inlineContent and block-level attrs', () {
      final initial = newEditor(h.config);
      initial.dispatch(const InsertNodeAction(BlockInit(
        type: 'list-item',
        attrs: {'listType': 'unordered'},
        inlineContent: InlineContent([TextItem(text: 'item')]),
      )));
      final inserted = getBlock(initial.document,
          _lastChildOf(initial.document, bodyRootOf(initial.document)))!;
      expect(inserted.type, 'list-item');
      expect(inserted.attrs, {'listType': 'unordered'});
      expect(inserted.inlineContent!.items.length, 1);
    });

    test('inserts an atomic-leaf image with no inlineContent', () {
      final initial = newEditor(h.config);
      initial.dispatch(const InsertNodeAction(
          BlockInit(type: 'image', attrs: {'src': 'x.png'})));
      // Invariant I: a paragraph always follows an object.
      final trailing = getBlock(initial.document,
          _lastChildOf(initial.document, bodyRootOf(initial.document)))!;
      expect(trailing.type, 'paragraph');
      final inserted = getBlock(initial.document, trailing.prevSiblingId!)!;
      expect(inserted.type, 'image');
      expect(inserted.attrs, {'src': 'x.png'});
      expect(inserted.inlineContent, isNull);
      expect(inserted.firstChildId, isNull);
    });

    test(
        'inserts a container with recursive children (table with table-row child)',
        () {
      final initial = newEditor(h.config);
      initial
          .dispatch(const InsertNodeAction(BlockInit(type: 'table', children: [
        BlockInit(type: 'table-row', children: [
          BlockInit(type: 'table-cell', children: [
            BlockInit(
                type: 'paragraph',
                inlineContent: InlineContent([TextItem(text: 'a')])),
          ]),
        ]),
      ])));
      final tableId = getBlock(initial.document,
              _lastChildOf(initial.document, bodyRootOf(initial.document)))!
          .prevSiblingId!;
      final table = getBlock(initial.document, tableId)!;
      expect(table.type, 'table');
      expect(table.inlineContent, isNull);
      final rowId = _lastChildOf(initial.document, tableId);
      final row = getBlock(initial.document, rowId)!;
      expect(row.type, 'table-row');
      expect(row.parentId, tableId);
      final cellId = _lastChildOf(initial.document, rowId);
      expect(getBlock(initial.document, cellId)!.type, 'table-cell');
      final para =
          getBlock(initial.document, _lastChildOf(initial.document, cellId))!;
      expect(para.type, 'paragraph');
      expect((para.inlineContent!.items[0] as TextItem).text, 'a');
    });

    test('throws when an inline-bearing-leaf BlockInit carries children', () {
      final initial = newEditor(h.config);
      expect(
          () => initial.dispatch(const InsertNodeAction(BlockInit(
                type: 'paragraph',
                inlineContent: InlineContent([]),
                children: [
                  BlockInit(type: 'paragraph', inlineContent: InlineContent([]))
                ],
              ))),
          throwsA(anything));
    });

    test(
        'throws when an atomic-leaf BlockInit carries inlineContent or children',
        () {
      final initial = newEditor(h.config);
      expect(
          () => initial.dispatch(const InsertNodeAction(BlockInit(
              type: 'image',
              inlineContent: InlineContent([TextItem(text: 'x')])))),
          throwsA(anything));
      expect(
          () => initial.dispatch(const InsertNodeAction(
                  BlockInit(type: 'image', children: [
                BlockInit(type: 'paragraph', inlineContent: InlineContent([]))
              ]))),
          throwsA(anything));
    });
  });

  group('handleInsertInlineImage — INSERT_INLINE_IMAGE', () {
    const img = InsertInlineImageAction('blob:img-1', 120, 80, 'a kitten');

    test(
        'splices an inline-image EmbedItem at a collapsed caret and advances the caret by 1 (one embed = one offset)',
        () {
      final editor = _buildEditor(_docWithBody(), _bodyP, 1);
      final before = editor.snapshot();
      editor.dispatch(img);
      final images = _bodyImages(editor.document, _bodyP);
      expect(images.length, 1);
      expect(images[0].properties, {
        'src': 'blob:img-1',
        'width': 120,
        'height': 80,
        'alt': 'a kitten',
      });
      final items = getBlock(editor.document, _bodyP)!.inlineContent!.items;
      expect(items.length, 3);
      expect((items[0] as TextItem).text, 'a');
      expect(items[1], isA<EmbedItem>());
      expect((items[2] as TextItem).text, 'b');
      expect(editor.selection.focus.blockId, _bodyP);
      expect(editor.selection.focus.offset, 2);
      expect(editor.selection.anchor, editor.selection.focus);
      expect(identical(editor.document, before.document), isFalse);
    });

    test('removes the whole embed in ONE DELETE_BACKWARD step (atomic, #407)',
        () {
      final editor = _buildEditor(_docWithBody(), _bodyP, 1);
      editor.dispatch(img);
      expect(_bodyImages(editor.document, _bodyP).length, 1);
      editor.dispatch(const DeleteBackwardAction());
      expect(_bodyImages(editor.document, _bodyP).length, 0);
      expect(
          _flat(getBlock(editor.document, _bodyP)!.inlineContent!.items), 'ab');
      expect(editor.selection.focus.offset, 1);
    });

    test(
        'inserts directly (no throw) even when suggesting mode is configured — direct-mode v1',
        () {
      final editor = _buildEditor(_docWithBody(), _bodyP, 1);
      editor.setConfig(EditorConfig(
        componentRegistry: componentRegistry,
        attrRegistry: testAttrRegistry,
        containerWidth: 600,
        suggestingAuthor: 'alice',
      ));
      editor.dispatch(img);
      expect(_bodyImages(editor.document, _bodyP).length, 1);
    });

    test('is its own undo unit — UNDO removes the inserted image', () {
      final editor = _buildEditor(_docWithBody(), _bodyP, 1);
      editor.dispatch(img);
      expect(_bodyImages(editor.document, _bodyP).length, 1);
      editor.dispatch(const UndoAction());
      expect(_bodyImages(editor.document, _bodyP).length, 0);
    });

    test(
        'REPLACES an expanded selection (delete-then-insert, one undo step) — Google Docs field behavior',
        () {
      final editor = _buildEditor(_docWithBody(), _bodyP, 0);
      editor.dispatch(SetSelectionAction(span(_bodyP, 0, _bodyP, 2)));
      editor.dispatch(img);
      expect(_bodyImages(editor.document, _bodyP).length, 1);
      final items = getBlock(editor.document, _bodyP)!.inlineContent!.items;
      expect(items.length, 1);
      expect(items[0], isA<EmbedItem>());
      expect(editor.selection.focus.offset, 1);
      editor.dispatch(const UndoAction());
      expect(
          _flat(getBlock(editor.document, _bodyP)!.inlineContent!.items), 'ab');
    });
  });

  group(
      'handleInsertPageField — INSERT_PAGE_NUMBER / INSERT_PAGE_COUNT (header/footer only)',
      () {
    List<EmbedItem> headerFields(State d) => _embedsOf(
        getTemplateContent(d, _hdrP1)?.inlineContent?.items,
        pageFieldEmbedType);

    test(
        'INSERT_PAGE_NUMBER in a header inserts a page-field at the caret and advances the caret by 1',
        () {
      final editor = _buildEditor(_docWithHeaderBody(), _hdrP1, 5);
      final before = editor.snapshot();
      editor.dispatch(const InsertPageNumberAction());
      final fields = headerFields(editor.document);
      expect(fields.length, 1);
      expect(fields[0].properties['fieldKind'], 'page-number');
      expect(editor.selection.focus.blockId, _hdrP1);
      expect(editor.selection.focus.offset, 6);
      expect(editor.selection.anchor, editor.selection.focus);
      expect(identical(editor.document, before.document), isFalse);
    });

    test(
        'a caret before a marker inserts after it (inside a bookmark at its start), as typing',
        () {
      for (final action in const [
        InsertPageNumberAction(),
        InsertPageCountAction()
      ]) {
        final marked = _buildEditor(
            _docWithHeaderBody([
              embed('bookmark-start', {'bookmarkId': 'b'}),
              text('Page ')
            ]),
            _hdrP1,
            0);
        marked.dispatch(action);
        final items =
            getTemplateContent(marked.document, _hdrP1)!.inlineContent!.items;
        expect(
            items
                .map((i) => i is EmbedItem ? i.embedType : (i as TextItem).text)
                .toList(),
            ['bookmark-start', pageFieldEmbedType, 'Page ']);
      }
    });

    test(
        'INSERT_PAGE_COUNT in a header inserts a page-count field; UNDO removes it (its own undo unit)',
        () {
      final editor = _buildEditor(_docWithHeaderBody(), _hdrP1, 5);
      editor.dispatch(const InsertPageCountAction());
      final fields = headerFields(editor.document);
      expect(fields.length, 1);
      expect(fields[0].properties['fieldKind'], 'page-count');
      editor.dispatch(const UndoAction());
      expect(headerFields(editor.document).length, 0);
    });

    test('threads a non-default numberStyle through to the inserted field', () {
      final editor = _buildEditor(_docWithHeaderBody(), _hdrP1, 5);
      editor.dispatch(const InsertPageNumberAction(numberStyle: 'lower-roman'));
      final fields = headerFields(editor.document);
      expect(fields.length, 1);
      expect(fields[0].properties['numberStyle'], 'lower-roman');
    });

    test('is a NO-OP in the main body (main-body page-fields are OUT of scope)',
        () {
      final editor = _buildEditor(_docWithHeaderBody(), _bodyP, 4);
      final before = editor.snapshot();
      editor.dispatch(const InsertPageNumberAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(identical(editor.selection, before.selection), isTrue);
      expect(
          _embedsOf(getBlock(editor.document, _bodyP)?.inlineContent?.items,
              pageFieldEmbedType),
          isEmpty);
    });

    test(
        'is a NO-OP in a footnote body (embedContent context — only the template host is allowed)',
        () {
      final editor = _buildEditor(_docWithHeaderBody(), _fnP, 2);
      final before = editor.snapshot();
      editor.dispatch(const InsertPageCountAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(identical(editor.selection, before.selection), isTrue);
    });
  });
}
