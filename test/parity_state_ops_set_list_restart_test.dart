// Port of `state/ops/set-list-restart.test.ts` and
// `state/ops/set-list-type.test.ts`.
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/set_list_restart.dart';
import 'package:taleweaver/src/core/state/ops/set_list_type.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';

const _i1 = BlockId('i1');
const _i2 = BlockId('i2');

State _oneItem() => buildDocument(rootId: 'root', blocks: [
      buildBlock(
          id: 'root', type: 'document', firstChildId: 'i1', lastChildId: 'i1'),
      buildBlock(
          id: 'i1',
          type: 'list-item',
          parentId: 'root',
          attrs: {'listId': 'L1', 'listLevel': 0},
          inlineContent: inlineContent(const [])),
    ]);

State _twoItemList([String secondList = 'L1']) =>
    buildDocument(rootId: 'root', blocks: [
      buildBlock(
          id: 'root', type: 'document', firstChildId: 'i1', lastChildId: 'i2'),
      buildBlock(
          id: 'i1',
          type: 'list-item',
          parentId: 'root',
          nextSiblingId: 'i2',
          attrs: {'listId': 'L1', 'listLevel': 0},
          inlineContent: inlineContent(const [])),
      buildBlock(
          id: 'i2',
          type: 'list-item',
          parentId: 'root',
          prevSiblingId: 'i1',
          attrs: {'listId': secondList, 'listLevel': 0},
          inlineContent: inlineContent(const [])),
    ]);

void main() {
  group('setListRestart', () {
    test('sets listCounterOverride on the item and marks it dirty', () {
      final r = setListRestart(_oneItem(), _i1, 1);
      expect(getBlock(r.document, _i1)!.attrs['listCounterOverride'], 1);
      expect(r.dirtyIds.contains(_i1), isTrue);
    });

    test('clears the override when given undefined (continue numbering)', () {
      final set = setListRestart(_oneItem(), _i1, 1).document;
      final cleared = setListRestart(set, _i1, null);
      expect(getBlock(cleared.document, _i1)!.attrs['listCounterOverride'],
          isNull);
      expect(
          getBlock(cleared.document, _i1)!
              .attrs
              .containsKey('listCounterOverride'),
          isFalse);
    });
  });

  group('setListType', () {
    test('marks all items of the list dirty and does not short-circuit', () {
      final d = _twoItemList();
      final r = setListType(d, 'L1', ListType.unordered);
      expect(r.dirtyIds.contains(_i1), isTrue);
      expect(r.dirtyIds.contains(_i2), isTrue);
      expect(identical(r.document, d), isFalse);
    });

    test(
        'writes a bullet-style ListDef for unordered and a numbered ListDef for ordered',
        () {
      final unordered = setListType(_twoItemList(), 'L1', ListType.unordered);
      expect(getListDefsForState(unordered.document)['L1']?.levels[0].style,
          'disc');
      final ordered = setListType(_twoItemList(), 'L1', ListType.ordered);
      expect(getListDefsForState(ordered.document)['L1']?.levels[0].style,
          'decimal');
    });

    test('only dirties items of the MATCHING listId', () {
      final r = setListType(_twoItemList('L2'), 'L1', ListType.ordered);
      expect(r.dirtyIds.contains(_i1), isTrue);
      expect(r.dirtyIds.contains(_i2), isFalse);
    });
  });
}
