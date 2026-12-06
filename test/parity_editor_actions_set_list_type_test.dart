// Port of `editor/actions/set-list-type.test.ts` (SET_LIST_TYPE /
// SET_LIST_RESTART, #L15).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/numbering/compute_counters.dart';
import 'package:taleweaver/src/core/numbering/list_collector.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/set_list_type.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

Editor _makeEditor(State document, Selection selection) =>
    createEditor(config, document: document, selection: selection);

String? _listKind(State document, String listId) {
  final def = getListDefsForDocument(document)[listId];
  return def == null ? null : classifyListDef(def);
}

int? _counter(State document, String blockId) => computeCounters(
        collectListEvents(document),
        getListDefsForDocument(document))[BlockId(blockId)]
    ?.value;

State _orderedList() => setListType(
        buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'i0',
              lastChildId: 'i2'),
          buildBlock(
              id: 'i0',
              type: 'list-item',
              parentId: 'doc',
              nextSiblingId: 'i1',
              attrs: {'listId': 'L1'},
              inlineContent: inlineContent([text('a')])),
          buildBlock(
              id: 'i1',
              type: 'list-item',
              parentId: 'doc',
              prevSiblingId: 'i0',
              nextSiblingId: 'i2',
              attrs: {'listId': 'L1'},
              inlineContent: inlineContent([text('b')])),
          buildBlock(
              id: 'i2',
              type: 'list-item',
              parentId: 'doc',
              prevSiblingId: 'i1',
              attrs: {'listId': 'L1'},
              inlineContent: inlineContent([text('c')])),
        ]),
        'L1',
        ListType.ordered)
    .state;

State _plain() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('plain')])),
    ]);

const _i0 = BlockId('i0');
const _i1 = BlockId('i1');

void _expectNoOp(Editor editor, EditorAction action) {
  final before = editor.snapshot();
  editor.dispatch(action);
  expect(identical(editor.document, before.document), isTrue);
  expect(editor.selection, before.selection);
}

void main() {
  group('handleSetListType — SET_LIST_TYPE (#L15)', () {
    test("changes the whole list's type (def rewritten to unordered)", () {
      final document = _orderedList();
      expect(_listKind(document, 'L1'), 'ordered');
      final editor = _makeEditor(document, caret(_i1, 0));
      editor.dispatch(const SetListTypeAction('unordered'));
      expect(_listKind(editor.document, 'L1'), 'unordered');
    });

    test(
        'no-op when the list is already the requested type (same editor reference)',
        () {
      _expectNoOp(_makeEditor(_orderedList(), caret(_i0, 0)),
          const SetListTypeAction('ordered'));
    });

    test('no-op when the caret is not in a list-item', () {
      _expectNoOp(_makeEditor(_plain(), caret(const BlockId('p'), 0)),
          const SetListTypeAction('ordered'));
    });

    test('undo restores the prior list type', () {
      final editor = _makeEditor(_orderedList(), caret(_i1, 0));
      editor.dispatch(const SetListTypeAction('unordered'));
      expect(_listKind(editor.document, 'L1'), 'unordered');
      editor.dispatch(const UndoAction());
      expect(_listKind(editor.document, 'L1'), 'ordered');
    });

    test("range selection spanning two lists changes BOTH lists' types", () {
      var document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'i0', lastChildId: 'j0'),
        buildBlock(
            id: 'i0',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'i1',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'i1',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'i0',
            nextSiblingId: 'j0',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('b')])),
        buildBlock(
            id: 'j0',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'i1',
            attrs: {'listId': 'L2'},
            inlineContent: inlineContent([text('c')])),
      ]);
      document = setListType(document, 'L1', ListType.ordered).state;
      document = setListType(document, 'L2', ListType.ordered).state;
      final editor =
          _makeEditor(document, span(_i0, 0, const BlockId('j0'), 1));
      editor.dispatch(const SetListTypeAction('unordered'));
      expect(_listKind(editor.document, 'L1'), 'unordered');
      expect(_listKind(editor.document, 'L2'), 'unordered');
    });
  });

  group('handleSetListRestart — SET_LIST_RESTART (#L15)', () {
    test(
        'sets the override on the focus item and the following item renumbers from it',
        () {
      final document = _orderedList();
      expect(_counter(document, 'i1'), 2);
      expect(_counter(document, 'i2'), 3);
      final editor = _makeEditor(document, caret(_i1, 0));
      editor.dispatch(const SetListRestartAction(5));
      expect(getBlock(editor.document, _i1)!.attrs['listCounterOverride'], 5);
      expect(_counter(editor.document, 'i1'), 5);
      expect(_counter(editor.document, 'i2'), 6);
    });

    test('value null clears the override (item resumes the natural sequence)',
        () {
      final seed = _makeEditor(_orderedList(), caret(_i1, 0));
      seed.dispatch(const SetListRestartAction(5));
      final document = seed.document;
      expect(_counter(document, 'i1'), 5);
      final editor = _makeEditor(document, caret(_i1, 0));
      editor.dispatch(const SetListRestartAction(null));
      expect(
          getBlock(editor.document, _i1)!
              .attrs
              .containsKey('listCounterOverride'),
          isFalse);
      expect(_counter(editor.document, 'i1'), 2);
      expect(_counter(editor.document, 'i2'), 3);
    });

    test('no-op when the caret is not in a list-item', () {
      _expectNoOp(_makeEditor(_plain(), caret(const BlockId('p'), 0)),
          const SetListRestartAction(3));
    });

    test(
        'no-op when the override is already the requested value (same editor reference)',
        () {
      final seed = _makeEditor(_orderedList(), caret(_i1, 0));
      seed.dispatch(const SetListRestartAction(5));
      _expectNoOp(_makeEditor(seed.document, caret(_i1, 0)),
          const SetListRestartAction(5));
    });
  });
}
