// Port of `editor/actions/list-indent.test.ts` (LIST_INDENT / LIST_OUTDENT)
// and `editor/actions/list-enter-backspace.test.ts` (#L16).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/set_list_type.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

const _maxListLevel = 8;
const _l0 = BlockId('l0');
const _l1 = BlockId('l1');
const _p = BlockId('p');
const _li = BlockId('li');
const _p0 = BlockId('p0');

Editor _makeEditor(State document, Selection selection) =>
    createEditor(config, document: document, selection: selection);

Object? _level(Editor e, BlockId id) =>
    getBlock(e.document, id)!.attrs['listLevel'];

State _listDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'l0', lastChildId: 'p'),
      buildBlock(
          id: 'l0',
          type: 'list-item',
          parentId: 'doc',
          nextSiblingId: 'l1',
          attrs: {'listId': 'L1'},
          inlineContent: inlineContent([text('one')])),
      buildBlock(
          id: 'l1',
          type: 'list-item',
          parentId: 'doc',
          prevSiblingId: 'l0',
          nextSiblingId: 'p',
          attrs: {'listId': 'L1'},
          inlineContent: inlineContent([text('two')])),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'l1',
          inlineContent: inlineContent([text('para')])),
    ]);

State _loneItemDoc(String content) => setListType(
        buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'li',
              lastChildId: 'li'),
          buildBlock(
              id: 'li',
              type: 'list-item',
              parentId: 'doc',
              attrs: {'listId': 'L1'},
              inlineContent:
                  inlineContent(content.isEmpty ? [] : [text(content)])),
        ]),
        'L1',
        ListType.unordered)
    .state;

State _doc({int? level, required String content}) => setListType(
        buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'p0',
              lastChildId: 'li'),
          buildBlock(
              id: 'p0',
              type: 'paragraph',
              parentId: 'doc',
              nextSiblingId: 'li',
              inlineContent: inlineContent([text('before')])),
          buildBlock(
              id: 'li',
              type: 'list-item',
              parentId: 'doc',
              prevSiblingId: 'p0',
              attrs: level != null && level > 0
                  ? {'listId': 'L1', 'listLevel': level}
                  : {'listId': 'L1'},
              inlineContent:
                  inlineContent(content.isEmpty ? [] : [text(content)])),
        ]),
        'L1',
        ListType.unordered)
    .state;

void main() {
  group('handleListIndent — LIST_INDENT / LIST_OUTDENT actions', () {
    test('LIST_INDENT on a level-0 list-item: sets listLevel to 1', () {
      final editor = _makeEditor(_listDoc(), caret(_l0, 0));
      expect(_level(editor, _l0), isNull);
      final before = editor.snapshot();
      editor.dispatch(const ListIndentAction());
      expect(_level(editor, _l0), 1);
      expect(identical(editor.document, before.document), isFalse);
    });

    test('LIST_INDENT caps at MAX_LIST_LEVEL (8)', () {
      final editor = _makeEditor(_listDoc(), caret(_l0, 0));
      for (var i = 0; i < 12; i++) {
        editor.dispatch(const ListIndentAction());
      }
      expect(_level(editor, _l0), _maxListLevel);
    });

    test('LIST_OUTDENT from level 1: clears the attr (back to undefined)', () {
      final editor = _makeEditor(_listDoc(), caret(_l0, 0));
      editor.dispatch(const ListIndentAction());
      expect(_level(editor, _l0), 1);
      editor.dispatch(const ListOutdentAction());
      expect(getBlock(editor.document, _l0)!.attrs.containsKey('listLevel'),
          isFalse);
    });

    test('LIST_OUTDENT from level 0: no-op (clamped — same editor reference)',
        () {
      final editor = _makeEditor(_listDoc(), caret(_l0, 0));
      final before = editor.snapshot();
      editor.dispatch(const ListOutdentAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });

    test('collapsed caret in a non-list-item paragraph: no-op', () {
      final editor = _makeEditor(_listDoc(), caret(_p, 0));
      final before = editor.snapshot();
      editor.dispatch(const ListIndentAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
      expect(_level(editor, _p), isNull);
    });

    test(
        'range selection over only non-list-items: no-op (same editor reference)',
        () {
      final editor = _makeEditor(_listDoc(), span(_p, 0, _p, 4));
      final before = editor.snapshot();
      editor.dispatch(const ListIndentAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
    });

    test(
        'range selection over both list-items: each list-item indents (paragraph untouched)',
        () {
      final editor = _makeEditor(_listDoc(), span(_l0, 0, _p, 4));
      editor.dispatch(const ListIndentAction());
      expect(_level(editor, _l0), 1);
      expect(_level(editor, _l1), 1);
      expect(_level(editor, _p), isNull);
    });

    test('preserves the selection (level change does not move the caret)', () {
      final selection = span(_l0, 0, _l0, 3);
      final editor = _makeEditor(_listDoc(), selection);
      editor.dispatch(const ListIndentAction());
      expect(editor.selection, selection);
    });

    test('undo restores the prior level', () {
      final editor = _makeEditor(_listDoc(), caret(_l0, 0));
      editor.dispatch(const ListIndentAction());
      editor.dispatch(const ListIndentAction());
      expect(_level(editor, _l0), 2);
      editor.dispatch(const UndoAction());
      expect(_level(editor, _l0), 1);
    });
  });

  group('Enter-exit on an empty list-item (#L16)', () {
    test(
        '(a) Enter on an EMPTY level-0 list-item → becomes a paragraph (list attrs cleared)',
        () {
      final editor = _makeEditor(_doc(content: ''), caret(_li, 0));
      editor.dispatch(const SplitNodeAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('listId'), isFalse);
      expect(block.attrs.containsKey('listLevel'), isFalse);
      expect(block.nextSiblingId, isNull);
    });

    test(
        '(b) Enter on an EMPTY level>0 list-item → outdents one level, stays a list-item',
        () {
      final editor = _makeEditor(_doc(level: 2, content: ''), caret(_li, 0));
      editor.dispatch(const SplitNodeAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'list-item');
      expect(block.attrs['listLevel'], 1);
      expect(block.attrs['listId'], 'L1');
    });

    test(
        "(a') Enter on an empty level-0 list-item that is the doc's ONLY block → paragraph",
        () {
      final editor = _makeEditor(_loneItemDoc(''), caret(_li, 0));
      editor.dispatch(const SplitNodeAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('listId'), isFalse);
      expect(block.nextSiblingId, isNull);
      expect(block.prevSiblingId, isNull);
    });

    test(
        '(c) Enter on a NON-empty list-item → splits; new item inherits listId + level',
        () {
      final editor =
          _makeEditor(_doc(level: 1, content: 'hello'), caret(_li, 3));
      editor.dispatch(const SplitNodeAction());
      final original = getBlock(editor.document, _li)!;
      expect(original.type, 'list-item');
      final newId = original.prevSiblingId;
      expect(newId, isNotNull);
      final newBlock = getBlock(editor.document, newId!)!;
      expect(newBlock.type, 'list-item');
      expect(newBlock.attrs['listId'], 'L1');
      expect(newBlock.attrs['listLevel'], 1);
    });
  });

  group('Backspace-outdent at the start of a list-item (#L16)', () {
    test(
        '(d) Backspace at offset 0 of a level>0 list-item → outdents (no merge)',
        () {
      final editor =
          _makeEditor(_doc(level: 2, content: 'item'), caret(_li, 0));
      editor.dispatch(const DeleteBackwardAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'list-item');
      expect(block.attrs['listLevel'], 1);
      expect(getBlock(editor.document, _p0)!.type, 'paragraph');
    });

    test(
        '(e) Backspace at offset 0 of a level-0 list-item → un-lists to a paragraph (no merge)',
        () {
      final editor = _makeEditor(_doc(content: 'item'), caret(_li, 0));
      editor.dispatch(const DeleteBackwardAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('listId'), isFalse);
      expect(block.attrs.containsKey('listLevel'), isFalse);
      expect((block.inlineContent!.items[0] as TextItem).text, 'item');
      expect(getBlock(editor.document, _p0)!.type, 'paragraph');
    });

    test(
        "(e') Backspace at start of a level-0 list-item that is the doc's ONLY block → paragraph",
        () {
      final editor = _makeEditor(_loneItemDoc('item'), caret(_li, 0));
      editor.dispatch(const DeleteBackwardAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('listId'), isFalse);
      expect((block.inlineContent!.items[0] as TextItem).text, 'item');
    });

    test(
        'Backspace mid-item (offset>0) is a normal grapheme delete, not an outdent',
        () {
      final editor = _makeEditor(_doc(level: 2, content: 'ab'), caret(_li, 2));
      editor.dispatch(const DeleteBackwardAction());
      final block = getBlock(editor.document, _li)!;
      expect(block.attrs['listLevel'], 2);
      expect((block.inlineContent!.items[0] as TextItem).text, 'a');
    });
  });
}
