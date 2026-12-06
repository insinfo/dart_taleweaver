// Port of `editor/actions/toggle-list.test.ts` (TOGGLE_LIST, flat model).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/set_list_type.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

Editor _makeEditor(State document, Selection selection) =>
    createEditor(config, document: document, selection: selection);

String? _listKindOf(State document, String listId) {
  final def = getListDefsForDocument(document)[listId];
  if (def == null || def.levels.isEmpty) return null;
  final style = def.levels[0].style;
  return style == 'disc' || style == 'circle' || style == 'square'
      ? 'unordered'
      : 'ordered';
}

const _li = BlockId('li');
const _p = BlockId('p');

void main() {
  group('handleToggleList — flat list model (#L14)', () {
    test(
        '(a) paragraph → list-item: assigns a listId at level 0 + writes a list def',
        () {
      final initial = newEditor();
      final paraId = firstChildId(initial.document)!;
      expect(getBlock(initial.document, paraId)!.type, 'paragraph');
      initial.dispatch(const ToggleListAction('unordered'));
      final block = getBlock(initial.document, paraId)!;
      expect(block.type, 'list-item');
      final listId = block.attrs['listId'];
      expect(listId, isA<String>());
      expect(block.attrs.containsKey('listLevel'), isFalse);
      expect(block.attrs.containsKey('listType'), isFalse);
      expect(_listKindOf(initial.document, listId as String), 'unordered');
    });

    test(
        '(b) toggling a paragraph adjacent to a same-type list JOINS it (shared listId)',
        () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'p'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'p',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'li',
            inlineContent: inlineContent([text('two')])),
      ]);
      document = setListType(document, 'L1', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_p, 0));
      editor.dispatch(const ToggleListAction('unordered'));
      final p = getBlock(editor.document, _p)!;
      expect(p.type, 'list-item');
      expect(p.attrs['listId'], 'L1');
    });

    test('(c) list-item → paragraph: clears listId/listLevel', () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1', 'listLevel': 2},
            inlineContent: inlineContent([text('hello')])),
      ]);
      document = setListType(document, 'L1', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_li, 0));
      editor.dispatch(const ToggleListAction('unordered'));
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'paragraph');
      expect(block.attrs.containsKey('listId'), isFalse);
      expect(block.attrs.containsKey('listLevel'), isFalse);
    });

    test('(d) multi-block selection toggles every eligible block into one list',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p1'),
        buildBlock(
            id: 'p0',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p1',
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p0',
            inlineContent: inlineContent([text('two')])),
      ]);
      final editor = _makeEditor(
          document, span(const BlockId('p0'), 0, const BlockId('p1'), 3));
      editor.dispatch(const ToggleListAction('ordered'));
      final b0 = getBlock(editor.document, const BlockId('p0'))!;
      final b1 = getBlock(editor.document, const BlockId('p1'))!;
      expect(b0.type, 'list-item');
      expect(b1.type, 'list-item');
      expect(b0.attrs['listId'], isA<String>());
      expect(b0.attrs['listId'], b1.attrs['listId']);
      expect(_listKindOf(editor.document, b0.attrs['listId'] as String),
          'ordered');
    });

    test(
        'cross-type: clicking ordered on an unordered item converts it (new ordered list)',
        () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('hello')])),
      ]);
      document = setListType(document, 'L1', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_li, 0));
      editor.dispatch(const ToggleListAction('ordered'));
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'list-item');
      final newId = block.attrs['listId'] as String;
      expect(newId, isNot('L1'));
      expect(_listKindOf(editor.document, newId), 'ordered');
    });

    test(
        'cross-type adjacent to a same-(requested-)type list joins it (reuses neighbour id)',
        () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'ord',
            lastChildId: 'li'),
        buildBlock(
            id: 'ord',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'li',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'ord',
            attrs: {'listId': 'L2'},
            inlineContent: inlineContent([text('two')])),
      ]);
      document = setListType(document, 'L1', ListType.ordered).state;
      document = setListType(document, 'L2', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_li, 0));
      editor.dispatch(const ToggleListAction('ordered'));
      expect(getBlock(editor.document, _li)!.attrs['listId'], 'L1');
    });

    test(
        'tie-break: a paragraph between two same-type but different lists joins the BEFORE one',
        () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'a', lastChildId: 'b'),
        buildBlock(
            id: 'a',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'p',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'a',
            nextSiblingId: 'b',
            inlineContent: inlineContent([text('p')])),
        buildBlock(
            id: 'b',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'p',
            attrs: {'listId': 'L2'},
            inlineContent: inlineContent([text('b')])),
      ]);
      document = setListType(document, 'L1', ListType.unordered).state;
      document = setListType(document, 'L2', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_p, 0));
      editor.dispatch(const ToggleListAction('unordered'));
      expect(getBlock(editor.document, _p)!.attrs['listId'], 'L1');
    });

    test('cross-type conversion preserves an existing nesting level', () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1', 'listLevel': 2},
            inlineContent: inlineContent([text('nested')])),
      ]);
      document = setListType(document, 'L1', ListType.unordered).state;
      final editor = _makeEditor(document, caret(_li, 0));
      editor.dispatch(const ToggleListAction('ordered'));
      final block = getBlock(editor.document, _li)!;
      expect(block.type, 'list-item');
      expect(_listKindOf(editor.document, block.attrs['listId'] as String),
          'ordered');
      expect(block.attrs['listLevel'], 2);
    });

    test('preserves the block id and inlineContent across the toggle', () {
      final s = newEditor();
      s.dispatch(const InsertTextAction('hello'));
      final paraId = firstChildId(s.document)!;
      s.dispatch(const ToggleListAction('unordered'));
      final after = getBlock(s.document, paraId)!;
      expect(after.id, paraId);
      expect(after.type, 'list-item');
      expect((after.inlineContent!.items[0] as TextItem).text, 'hello');
    });

    test('round-trip: toggling twice with the same type returns to paragraph',
        () {
      final s = newEditor();
      final paraId = firstChildId(s.document)!;
      s.dispatch(const ToggleListAction('ordered'));
      expect(getBlock(s.document, paraId)!.type, 'list-item');
      s.dispatch(const ToggleListAction('ordered'));
      expect(getBlock(s.document, paraId)!.type, 'paragraph');
      expect(getBlock(s.document, paraId)!.attrs, isEmpty);
    });
  });
}
