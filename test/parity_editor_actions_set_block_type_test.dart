// Port of `editor/actions/set-block-type.test.ts` (SET_BLOCK_TYPE).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

void main() {
  group('handleSetBlockType — same-kind transitions succeed (regression #155)',
      () {
    test('converts paragraph → heading without throwing', () {
      final initial = newEditor();
      final paraId = firstChildId(initial.document)!;
      initial.dispatch(
          const SetBlockTypeAction('heading', properties: {'level': 1}));
      expect(getBlock(initial.document, paraId)!.type, 'heading');
      expect(getBlock(initial.document, paraId)!.attrs, {'level': 1});
    });

    test('converts paragraph → list-item without throwing', () {
      final initial = newEditor();
      final paraId = firstChildId(initial.document)!;
      initial.dispatch(const SetBlockTypeAction('list-item',
          properties: {'listType': 'unordered'}));
      expect(getBlock(initial.document, paraId)!.type, 'list-item');
      expect(
          getBlock(initial.document, paraId)!.attrs, {'listType': 'unordered'});
    });

    test('E-A13: cursor inside a list-item retypes the list-item', () {
      final doc = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1', 'listLevel': 0, 'listType': 'unordered'},
            inlineContent: inlineContent([text('hello')])),
      ]);
      final Editor initial = createEditor(config,
          document: doc, selection: caret(const BlockId('li'), 0));
      initial.dispatch(
          const SetBlockTypeAction('heading', properties: {'level': 1}));
      expect(getBlock(initial.document, const BlockId('li'))!.type, 'heading');
    });

    test('re-invoking with the same block type reverts to paragraph', () {
      final s = newEditor();
      final paraId = firstChildId(s.document)!;
      s.dispatch(const SetBlockTypeAction('heading', properties: {'level': 2}));
      expect(getBlock(s.document, paraId)!.type, 'heading');
      s.dispatch(const SetBlockTypeAction('heading', properties: {'level': 2}));
      expect(getBlock(s.document, paraId)!.type, 'paragraph');
      expect(getBlock(s.document, paraId)!.attrs, isEmpty);
    });
  });
}
