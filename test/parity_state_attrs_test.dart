// Port of `packages/core/src/state/attrs.test.ts`, `block-id.test.ts` and
// `block-position.test.ts`.
//
// Dart divergences: there is no `undefined` (a `null` incoming value deletes
// a key in `mergeAttrs`; `deepValueEqual(null, undefined)` has no analogue)
// and `attrsEqual` takes the per-key `customEquals` map an `AttrRegistry`
// contributes instead of the registry itself. "Frozen" = unmodifiable.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

class _Interp extends AttrInterpreter {
  @override
  final String attrKey;
  final bool Function(dynamic, dynamic)? _equals;
  _Interp(this.attrKey, [this._equals]);
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
  @override
  bool equals(dynamic a, dynamic b) =>
      _equals == null ? super.equals(a, b) : _equals(a, b);
}

/// The per-key equality an [AttrRegistry] contributes (upstream threads the
/// registry itself into `attrsEqual`).
Map<String, AttrEqualsFn> equalsOf(
        AttrRegistry registry, Iterable<String> keys) =>
    {
      for (final k in keys)
        if (registry.get(k) != null) k: registry.get(k)!.equals,
    };

bool _isCommentAttr(dynamic v) =>
    v is Map && v['id'] is String && v['timestamp'] is num;

void main() {
  group('deepValueEqual', () {
    test('compares primitives', () {
      expect(deepValueEqual(1, 1), isTrue);
      expect(deepValueEqual('a', 'a'), isTrue);
      expect(deepValueEqual(true, true), isTrue);
      expect(deepValueEqual(1, 2), isFalse);
      expect(deepValueEqual('a', 'b'), isFalse);
      expect(deepValueEqual(null, null), isTrue);
    });

    test('compares objects by value, recursively', () {
      expect(deepValueEqual({'a': 1}, {'a': 1}), isTrue);
      expect(deepValueEqual({'a': 1}, {'a': 2}), isFalse);
      expect(deepValueEqual({'a': 1}, {'a': 1, 'b': 2}), isFalse);
      expect(
          deepValueEqual({
            'a': {'b': 1}
          }, {
            'a': {'b': 1}
          }),
          isTrue);
      expect(
          deepValueEqual({
            'a': {'b': 1}
          }, {
            'a': {'b': 2}
          }),
          isFalse);
    });

    test('compares arrays by element', () {
      expect(deepValueEqual([1, 2, 3], [1, 2, 3]), isTrue);
      expect(deepValueEqual([1, 2, 3], [1, 2]), isFalse);
      expect(
          deepValueEqual([
            {'a': 1}
          ], [
            {'a': 1}
          ]),
          isTrue);
    });

    test('returns false when comparing object to array', () {
      expect(deepValueEqual(<String, dynamic>{}, []), isFalse);
    });
  });

  group('attrsEqual', () {
    test('returns true for identical attribute bags', () {
      expect(
          attrsEqual(
              {'bold': true, 'fontSize': 12}, {'bold': true, 'fontSize': 12}),
          isTrue);
    });

    test('returns false when key sets differ', () {
      expect(
          attrsEqual({'bold': true}, {'bold': true, 'italic': true}), isFalse);
    });

    test('returns false when a value differs', () {
      expect(attrsEqual({'bold': true}, {'bold': false}), isFalse);
    });

    test('returns true for two empty attribute bags', () {
      expect(attrsEqual({}, {}), isTrue);
    });

    test('compares object-valued attributes recursively', () {
      expect(
          attrsEqual({
            'comment': {'id': 'c1'}
          }, {
            'comment': {'id': 'c1'}
          }),
          isTrue);
      expect(
          attrsEqual({
            'comment': {'id': 'c1'}
          }, {
            'comment': {'id': 'c2'}
          }),
          isFalse);
    });

    group('AttrRegistry opt-in equality (T-C)', () {
      test('falls back to deep value equality when no registry is passed', () {
        final a = {
          'comment': {'id': 'c1', 'timestamp': 100}
        };
        final b = {
          'comment': {'id': 'c1', 'timestamp': 200}
        };
        expect(attrsEqual(a, b), isFalse);
      });

      test("uses the interpreter's custom equals when registry is passed", () {
        final registry = AttrRegistry()
          ..register(_Interp('comment', (x, y) {
            if (!_isCommentAttr(x) || !_isCommentAttr(y)) return false;
            return x['id'] == y['id'];
          }));
        final eq = equalsOf(registry, ['comment']);
        expect(
            attrsEqual({
              'comment': {'id': 'c1', 'timestamp': 100}
            }, {
              'comment': {'id': 'c1', 'timestamp': 200}
            }, customEquals: eq),
            isTrue);
        expect(
            attrsEqual({
              'comment': {'id': 'c1', 'timestamp': 100}
            }, {
              'comment': {'id': 'c2', 'timestamp': 100}
            }, customEquals: eq),
            isFalse);
      });

      test(
          'falls back to deep value equality for keys with no registered equals',
          () {
        final registry = AttrRegistry()..register(_Interp('bold'));
        final eq = equalsOf(registry, ['bold']);
        expect(attrsEqual({'bold': true}, {'bold': true}, customEquals: eq),
            isTrue);
        expect(attrsEqual({'bold': true}, {'bold': false}, customEquals: eq),
            isFalse);
      });

      test('falls back to deep value equality for keys not registered at all',
          () {
        final registry = AttrRegistry();
        final eq = equalsOf(registry, ['fontSize']);
        expect(attrsEqual({'fontSize': 12}, {'fontSize': 12}, customEquals: eq),
            isTrue);
        expect(attrsEqual({'fontSize': 12}, {'fontSize': 14}, customEquals: eq),
            isFalse);
      });

      test('returns false when key sets differ, regardless of custom equals',
          () {
        final registry = AttrRegistry()
          ..register(_Interp('comment', (_, __) => true));
        final eq = equalsOf(registry, ['comment']);
        expect(
            attrsEqual({
              'comment': {'id': 'c1', 'timestamp': 1}
            }, {}, customEquals: eq),
            isFalse);
        expect(
            attrsEqual({
              'comment': {'id': 'c1', 'timestamp': 1}
            }, {
              'comment': {'id': 'c1', 'timestamp': 1},
              'bold': true
            }, customEquals: eq),
            isFalse);
      });
    });
  });

  group('mergeAttrs', () {
    test('merges two non-overlapping bags into their union', () {
      expect(mergeAttrs({'bold': true}, {'italic': true}),
          {'bold': true, 'italic': true});
    });

    test('incoming values override existing values for the same key', () {
      expect(mergeAttrs({'bold': true, 'fontSize': 12}, {'fontSize': 14}),
          {'bold': true, 'fontSize': 14});
    });

    test(
        'incoming key with value === undefined DELETES the key from the result',
        () {
      final result = mergeAttrs({'bold': true, 'italic': true}, {'bold': null});
      expect(result, {'italic': true});
      expect(result.containsKey('bold'), isFalse);
    });

    test('deleting a non-existent key is a no-op', () {
      final result = mergeAttrs({'italic': true}, {'bold': null});
      expect(result, {'italic': true});
      expect(result.containsKey('bold'), isFalse);
    });

    test('can simultaneously add a key and remove another', () {
      final result = mergeAttrs({'bold': true}, {'bold': null, 'italic': true});
      expect(result, {'italic': true});
      expect(result.containsKey('bold'), isFalse);
    });

    test('merging an empty incoming bag returns the existing keys unchanged',
        () {
      expect(mergeAttrs({'bold': true, 'fontSize': 12}, {}),
          {'bold': true, 'fontSize': 12});
    });

    test('returns a frozen object for parity with other attrs producers', () {
      final r = mergeAttrs({'bold': true}, {'italic': true});
      expect(() => r['x'] = 1, throwsUnsupportedError);
    });

    test('returns a frozen object even when both inputs are empty', () {
      final r = mergeAttrs({}, {});
      expect(() => r['x'] = 1, throwsUnsupportedError);
    });
  });

  // ---- block-id.test.ts ----
  group('productionAllocator', () {
    test('produces unique ids on repeated calls', () {
      final a = productionAllocator.allocate();
      final b = productionAllocator.allocate();
      expect(a, isNot(b));
    });

    test('produces ids matching the UUID v4 shape', () {
      final id = productionAllocator.allocate();
      expect(
          id,
          matches(RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    });
  });

  group('createTestAllocator', () {
    test('produces deterministic, sequential ids with default prefix', () {
      final a = createTestAllocator();
      expect(a.allocate(), 'blk-0');
      expect(a.allocate(), 'blk-1');
      expect(a.allocate(), 'blk-2');
    });

    test('uses a custom prefix when provided', () {
      final a = createTestAllocator('para');
      expect(a.allocate(), 'para-0');
      expect(a.allocate(), 'para-1');
    });

    test('each allocator has its own counter', () {
      final a = createTestAllocator();
      final b = createTestAllocator();
      a.allocate();
      a.allocate();
      expect(b.allocate(), 'blk-0');
    });
  });

  group('asBlockId', () {
    test('returns the value, typed as a BlockId, at a validated boundary', () {
      final BlockId id = asBlockId('abc');
      expect(id, 'abc');
    });
  });

  // ---- block-position.test.ts ----
  group('createPosition', () {
    test('constructs a frozen position', () {
      final p = createPosition(const BlockId('blk-0'), 5);
      expect(p.blockId, 'blk-0');
      expect(p.offset, 5);
    });
  });

  group('createSpan', () {
    test('constructs a frozen span from anchor and focus', () {
      final a = createPosition(const BlockId('blk-0'), 0);
      final b = createPosition(const BlockId('blk-0'), 5);
      final s = createSpan(a, b);
      expect(identical(s.anchor, a), isTrue);
      expect(identical(s.focus, b), isTrue);
    });
  });

  group('positionsEqual', () {
    test('returns true for positions with equal blockId and offset', () {
      expect(
          positionsEqual(createPosition(const BlockId('blk-0'), 5),
              createPosition(const BlockId('blk-0'), 5)),
          isTrue);
    });

    test('returns false when blockId differs', () {
      expect(
          positionsEqual(createPosition(const BlockId('blk-0'), 5),
              createPosition(const BlockId('blk-1'), 5)),
          isFalse);
    });

    test('returns false when offset differs', () {
      expect(
          positionsEqual(createPosition(const BlockId('blk-0'), 5),
              createPosition(const BlockId('blk-0'), 6)),
          isFalse);
    });
  });

  group('comparePositionsWithinBlock', () {
    Position p(String id, int o) => createPosition(BlockId(id), o);

    test('returns negative when a.offset < b.offset (same block)', () {
      expect(comparePositionsWithinBlock(p('blk-0', 1), p('blk-0', 5)),
          lessThan(0));
    });

    test('returns positive when a.offset > b.offset (same block)', () {
      expect(comparePositionsWithinBlock(p('blk-0', 5), p('blk-0', 1)),
          greaterThan(0));
    });

    test('returns 0 when positions are equal (same block)', () {
      expect(comparePositionsWithinBlock(p('blk-0', 5), p('blk-0', 5)), 0);
    });

    test('throws when blockIds differ', () {
      expect(() => comparePositionsWithinBlock(p('blk-0', 5), p('blk-1', 5)),
          throwsA(predicate((e) => '$e'.contains('different blocks'))));
    });
  });
}
