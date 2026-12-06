// Port of packages/core/src/numbering/{compute-counters,list-collector}.test.ts.
//
// Dart idioms: TS `CounterDef` / `CounterLevelDef` are `ListDef` /
// `ListLevelConfig`.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/numbering/compute_counters.dart';
import 'package:taleweaver/src/core/numbering/list_collector.dart';
import 'package:taleweaver/src/core/numbering/types.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';

CounterEvent _ev(String blockId, String scopeKey, int level,
        [bool breakBefore = false, int? override]) =>
    CounterEvent(
      blockId: BlockId(blockId),
      scopeKey: scopeKey,
      level: level,
      breakBefore: breakBefore,
      override: override,
    );

final _ordered = ListDef(levels: [
  for (var i = 0; i < 9; i++)
    ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
]);

(int, String)? _v(Map<BlockId, CounterValue> r, String id) {
  final c = r[BlockId(id)];
  return c == null ? null : (c.value, c.formatted);
}

State _flatDoc(List<(String, String, Map<String, dynamic>?)> children) {
  final blocks = <Block>[
    buildBlock(
      id: 'root',
      type: 'doc',
      firstChildId: children.isEmpty ? null : children.first.$1,
      lastChildId: children.isEmpty ? null : children.last.$1,
    ),
  ];
  for (var i = 0; i < children.length; i++) {
    final c = children[i];
    blocks.add(buildBlock(
      id: c.$1,
      type: c.$2,
      attrs: c.$3,
      parentId: 'root',
      prevSiblingId: i > 0 ? children[i - 1].$1 : null,
      nextSiblingId: i < children.length - 1 ? children[i + 1].$1 : null,
      inlineContent: inlineContent(const []),
    ));
  }
  return buildDocument(rootId: 'root', blocks: blocks);
}

void main() {
  group('computeCounters', () {
    test('numbers a single ordered list 1..N at level 0', () {
      final r = computeCounters(
          [_ev('a', 'L1', 0), _ev('b', 'L1', 0), _ev('c', 'L1', 0)],
          {'L1': _ordered});
      expect(_v(r, 'a'), (1, '1'));
      expect(_v(r, 'b'), (2, '2'));
      expect(_v(r, 'c'), (3, '3'));
    });

    test('resets a deeper level on each entry and resumes the parent', () {
      final r = computeCounters([
        _ev('a', 'L1', 0),
        _ev('b', 'L1', 1),
        _ev('c', 'L1', 1),
        _ev('d', 'L1', 0),
      ], {
        'L1': _ordered
      });
      expect([for (final id in 'abcd'.split('')) _v(r, id)!.$1], [1, 1, 2, 2]);
    });

    test('uses the level-specific style/start for levels > 0', () {
      const perLevel = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
        ListLevelConfig(style: 'lower-alpha', start: 3, restart: 'after-break'),
      ]);
      final r = computeCounters(
          [_ev('a', 'L1', 0), _ev('b', 'L1', 1), _ev('c', 'L1', 1)],
          {'L1': perLevel});
      expect(_v(r, 'a'), (1, '1'));
      expect(_v(r, 'b'), (3, 'c'));
      expect(_v(r, 'c'), (4, 'd'));
    });

    test('restarts numbering on breakBefore (the #425 run rule)', () {
      final r = computeCounters(
          [_ev('a', 'L1', 0), _ev('b', 'L1', 0), _ev('c', 'L1', 0, true)],
          {'L1': _ordered});
      expect(_v(r, 'b')!.$1, 2);
      expect(_v(r, 'c')!.$1, 1);
    });

    test('keeps distinct scopes independent', () {
      final r = computeCounters(
          [_ev('a', 'L1', 0), _ev('b', 'L2', 0), _ev('c', 'L1', 0)],
          {'L1': _ordered, 'L2': _ordered});
      expect(_v(r, 'a')!.$1, 1);
      expect(_v(r, 'b')!.$1, 1);
      expect(_v(r, 'c')!.$1, 2);
    });

    test('honors per-level start', () {
      const startsAt5 = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 5, restart: 'after-break'),
      ]);
      expect(
          _v(computeCounters([_ev('a', 'L1', 0)], {'L1': startsAt5}), 'a')!.$1,
          5);
    });

    test('applies an override and continues from it', () {
      final r = computeCounters([
        _ev('a', 'L1', 0),
        _ev('b', 'L1', 0, false, 10),
        _ev('c', 'L1', 0),
      ], {
        'L1': _ordered
      });
      expect(_v(r, 'a')!.$1, 1);
      expect(_v(r, 'b')!.$1, 10);
      expect(_v(r, 'c')!.$1, 11);
    });

    test("formats with the level's style", () {
      const alpha = ListDef(levels: [
        ListLevelConfig(style: 'lower-alpha', start: 1, restart: 'after-break'),
      ]);
      final r = computeCounters(
          [_ev('a', 'L1', 0), _ev('b', 'L1', 0)], {'L1': alpha});
      expect(_v(r, 'a')!.$2, 'a');
      expect(_v(r, 'b')!.$2, 'b');
    });

    test('falls back to decimal/start-1 when a scope has no def', () {
      expect(_v(computeCounters([_ev('a', 'MISSING', 0)], const {}), 'a'),
          (1, '1'));
    });

    test('clamps an out-of-range level to the last defined level', () {
      const oneLevel = ListDef(levels: [
        ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
      ]);
      expect(
          _v(computeCounters([_ev('a', 'L1', 5)], {'L1': oneLevel}), 'a')!.$1,
          1);
    });
  });

  group('collectListEvents', () {
    test('emits one event per list-item with listId scope + listLevel', () {
      final events = collectListEvents(_flatDoc([
        ('i1', 'list-item', {'listId': 'L1', 'listLevel': 0}),
        ('i2', 'list-item', {'listId': 'L1', 'listLevel': 0}),
      ]));
      expect(events.map((e) => e.blockId.value), ['i1', 'i2']);
      expect(events[0].scopeKey, 'L1');
      expect(events[0].level, 0);
      expect(events[0].breakBefore, isTrue);
      expect(events[1].breakBefore, isFalse);
    });

    test('sets breakBefore when a non-list block intervenes', () {
      final events = collectListEvents(_flatDoc([
        ('i1', 'list-item', {'listId': 'L1', 'listLevel': 0}),
        ('p1', 'paragraph', null),
        ('i2', 'list-item', {'listId': 'L1', 'listLevel': 0}),
      ]));
      expect(events.map((e) => e.blockId.value), ['i1', 'i2']);
      expect(events[1].breakBefore, isTrue);
    });

    test('sets breakBefore when the listId changes between adjacent items', () {
      final events = collectListEvents(_flatDoc([
        ('i1', 'list-item', {'listId': 'L1', 'listLevel': 0}),
        ('i2', 'list-item', {'listId': 'L2', 'listLevel': 0}),
      ]));
      expect(events[1].breakBefore, isTrue);
    });

    test('carries an override from listCounterOverride attr', () {
      final events = collectListEvents(_flatDoc([
        (
          'i1',
          'list-item',
          {'listId': 'L1', 'listLevel': 0, 'listCounterOverride': 7}
        ),
      ]));
      expect(events[0].override, 7);
    });
  });

  group('listCounterRenumberedBlocks', () {
    test('returns blocks whose value changed between prev and next', () {
      final prev = {
        const BlockId('a'): const CounterValue(value: 1, formatted: '1'),
        const BlockId('b'): const CounterValue(value: 2, formatted: '2'),
      };
      final next = {
        const BlockId('a'): const CounterValue(value: 1, formatted: '1'),
        const BlockId('b'): const CounterValue(value: 3, formatted: '3'),
      };
      expect(listCounterRenumberedBlocks(next, prev).toList(),
          [const BlockId('b')]);
    });

    test('includes blocks that appear or disappear', () {
      final prev = {
        const BlockId('a'): const CounterValue(value: 1, formatted: '1')
      };
      final next = {
        const BlockId('b'): const CounterValue(value: 1, formatted: '1')
      };
      expect(listCounterRenumberedBlocks(next, prev),
          {const BlockId('a'), const BlockId('b')});
    });
  });
}
