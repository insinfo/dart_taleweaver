// Port of referencias/yjs-main/tests/IdMap.tests.js.
//
// `testRepeat*` cases run with several deterministic seeds (lib0 repeats them
// with random seeds).
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

const _repetitions = 50;

YIdMap<T> simpleConstructAttrs<T>(List<(int, int, int, List<T>)> ops) {
  final attrs = createIdMap<T>();
  for (final op in ops) {
    attrs.add(op.$1, op.$2, op.$3,
        [for (final v in op.$4) createContentAttribute<T>('', v)]);
  }
  return attrs;
}

void repeat(String name, void Function(Prng gen) body) {
  test(name, () {
    for (var seed = 0; seed < _repetitions; seed++) {
      body(Prng(seed));
    }
  });
}

void main() {
  group('testAmMerge', () {
    const attrs = [42];
    test('filter out empty items (1))', () {
      compareIdMaps(simpleConstructAttrs([(0, 1, 0, attrs)]),
          simpleConstructAttrs<int>([]));
    });
    test('filter out empty items (2))', () {
      compareIdMaps(simpleConstructAttrs([(0, 1, 0, attrs), (0, 2, 0, attrs)]),
          simpleConstructAttrs<int>([]));
    });
    test('filter out empty items (3 - end))', () {
      compareIdMaps(simpleConstructAttrs([(0, 1, 1, attrs), (0, 2, 0, attrs)]),
          simpleConstructAttrs([(0, 1, 1, attrs)]));
    });
    test('filter out empty items (4 - middle))', () {
      compareIdMaps(
          simpleConstructAttrs(
              [(0, 1, 1, attrs), (0, 2, 0, attrs), (0, 3, 1, attrs)]),
          simpleConstructAttrs([(0, 1, 1, attrs), (0, 3, 1, attrs)]));
    });
    test('filter out empty items (5 - beginning))', () {
      compareIdMaps(
          simpleConstructAttrs(
              [(0, 1, 0, attrs), (0, 2, 1, attrs), (0, 3, 1, attrs)]),
          simpleConstructAttrs([(0, 2, 1, attrs), (0, 3, 1, attrs)]));
    });
    test('merge of overlapping id ranges', () {
      compareIdMaps(simpleConstructAttrs([(0, 1, 2, attrs), (0, 0, 2, attrs)]),
          simpleConstructAttrs([(0, 0, 3, attrs)]));
    });
    test('construct without hole', () {
      compareIdMaps(simpleConstructAttrs([(0, 1, 2, attrs), (0, 3, 1, attrs)]),
          simpleConstructAttrs([(0, 1, 3, attrs)]));
    });
    test('no merge of overlapping id ranges with different attributes', () {
      compareIdMaps(
          simpleConstructAttrs([
            (0, 1, 2, [1]),
            (0, 0, 2, [2])
          ]),
          simpleConstructAttrs([
            (0, 0, 1, [2]),
            (0, 1, 1, [1, 2]),
            (0, 2, 1, [1])
          ]));
    });
  });

  repeat('testRepeatMergingMultipleIdMaps', (gen) {
    const clients = 4;
    const clockRange = 5;
    final sets = <YIdMap<int>>[
      for (var i = 0; i < 3; i++)
        createRandomIdMap(gen, clients, clockRange, [1, 2, 3])
    ];
    final merged = mergeIdMaps(sets);
    final mergedReverse = mergeIdMaps(sets.reversed.toList());
    compareIdMaps(merged, mergedReverse);
    final composed = createIdMap<int>();
    for (var iclient = 0; iclient < clients; iclient++) {
      for (var iclock = 0; iclock < clockRange + 42; iclock++) {
        final mergedHas = merged.hasId(YId(iclient, iclock));
        final oneHas = sets.any((ids) => ids.hasId(YId(iclient, iclock)));
        expect(mergedHas, oneHas);
        final mergedAttrs = merged.sliceId(YId(iclient, iclock), 1);
        for (final a in mergedAttrs) {
          if (a.attrs != null)
            composed.add(iclient, a.clock, a.length, a.attrs!);
        }
      }
    }
    compareIdMaps(merged, composed);
  });

  repeat('testRepeatRandomDiffing', (gen) {
    const clients = 4;
    const clockRange = 100;
    const attrs = [1, 2, 3];
    final idset1 = createRandomIdMap(gen, clients, clockRange, attrs);
    final idset2 = createRandomIdMap(gen, clients, clockRange, attrs);
    final merged = mergeIdMaps([idset1, idset2]);
    final e1 = diffIdMap(idset1, idset2);
    final e2 = diffIdMap(merged, idset2);
    compareIdMaps(e1, e2);
    final copy = decodeIdMap(encodeIdMap(e1));
    compareIdMaps<dynamic>(e1, copy);
  });

  repeat('testRepeatRandomDiffing2', (gen) {
    const clients = 4;
    const clockRange = 100;
    const attrs = [1, 2, 3];
    final idmap1 = createRandomIdMap(gen, clients, clockRange, attrs);
    final idmap2 = createRandomIdMap(gen, clients, clockRange, attrs);
    final idsExclude = createRandomIdSet(gen, clients, clockRange);
    final merged = mergeIdMaps([idmap1, idmap2]);
    final mergedExcluded = diffIdMap(merged, idsExclude);
    final e1 = diffIdMap(idmap1, idsExclude);
    final e2 = diffIdMap(idmap2, idsExclude);
    final excludedMerged = mergeIdMaps([e1, e2]);
    compareIdMaps(mergedExcluded, excludedMerged);
    final copy = decodeIdMap(encodeIdMap(mergedExcluded));
    compareIdMaps<dynamic>(mergedExcluded, copy);
  });

  repeat('testRepeatRandomDeletes', (gen) {
    const clients = 1;
    const clockRange = 100;
    final idset = createRandomIdMap<dynamic>(gen, clients, clockRange, []);
    if (idset.clients.isEmpty) return;
    final client = idset.clients.keys.first;
    final clock = gen.int32(0, clockRange);
    // allow exceeding range to cover more edge cases
    final len = gen.int32(0, ((clockRange - clock) * 1.2).round());
    final idsetOfDeletes = createIdMap<dynamic>()..add(client, clock, len, []);
    final diffed = diffIdMap(idset, idsetOfDeletes);
    idset.delete(client, clock, len);
    for (var i = 0; i < len; i++) {
      expect(idset.has(client, clock + i), isFalse);
    }
    compareIdMaps(idset, diffed);
  });

  repeat('testRepeatRandomIntersects', (gen) {
    const clients = 4;
    const clockRange = 100;
    final ids1 = createRandomIdMap<Object>(gen, clients, clockRange, [1]);
    final ids2 = createRandomIdMap<Object>(gen, clients, clockRange, ['two']);
    final intersected = intersectMaps(ids1, ids2);
    for (var client = 0; client < clients; client++) {
      for (var clock = 0; clock < clockRange; clock++) {
        expect(ids1.has(client, clock) && ids2.has(client, clock),
            intersected.has(client, clock));
        final slice1 = ids1.slice(client, clock, 1)[0].attrs;
        final slice2 = ids2.slice(client, clock, 1)[0].attrs;
        final expectedAttrs =
            (slice1 != null && slice2 != null) ? [...slice1, ...slice2] : null;
        final attrs = intersected.slice(client, clock, 1)[0].attrs;
        expect(attrs?.length, expectedAttrs?.length);
      }
    }
    final diffed1 = diffIdMap(ids1, ids2);
    final altDiffed1 = diffIdMap(ids1, intersected);
    compareIdMaps(diffed1, altDiffed1);
  });

  test('testUserAttributionEncodingBenchmark', () {
    final gen = Prng(42);
    final attributions = createIdMap<Object>();
    final currentTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ydoc = YDoc();
    ydoc.onAfterTransaction((tr) {
      insertIntoIdMap(
          attributions,
          createIdMapFromIdSet<Object>(tr.insertSet, [
            createContentAttribute<Object>('insert', 'userX'),
            createContentAttribute<Object>('insertAt', currentTime)
          ]));
      insertIntoIdMap(
          attributions,
          createIdMapFromIdSet<Object>(tr.deleteSet, [
            createContentAttribute<Object>('delete', 'userX'),
            createContentAttribute<Object>('deleteAt', currentTime)
          ]));
    });
    final ytext = ydoc.getText('');
    const n = 10000;
    final sw = Stopwatch()..start();
    for (var i = 0; i < n; i++) {
      if (i % 2 > 0 && ytext.length > 0) {
        final pos = gen.int32(0, ytext.length);
        final delLen = gen.int32(0, ytext.length - pos);
        ytext.delete(pos, delLen);
      } else {
        ytext.insert(gen.int32(0, ytext.length), gen.word());
      }
    }
    print(
        'time to attribute ${n / 1000}k changes: ${sw.elapsedMilliseconds}ms');
    sw.reset();
    final encAttributions = encodeIdMap(attributions);
    print('time to encode attributions map: ${sw.elapsedMilliseconds}ms');
    print('encoded size: ${encAttributions.length}');
    print('size per change: '
        '${(encAttributions.length / n * 100).floor() / 100} bytes');
    // the encoding round-trips
    final decoded = decodeIdMap(encAttributions);
    for (final entry in attributions.clients.entries) {
      final ranges = entry.value.getIds();
      final decodedRanges = decoded.clients[entry.key]!.getIds();
      expect(decodedRanges.map((r) => [r.clock, r.length]),
          ranges.map((r) => [r.clock, r.length]));
    }
  });

  test('IdMap V2 encoding matches the Yjs byte layout', () {
    // client 3: [1,2) {name: 'a'}; client 5: [0,2) {name: 'a'}, {n2: 7}
    final idmap = createIdMap<Object>()
      ..add(3, 1, 1, [createContentAttribute<Object>('name', 'a')])
      ..add(5, 0, 2, [
        createContentAttribute<Object>('name', 'a'),
        createContentAttribute<Object>('n2', 7)
      ]);
    expect(encodeIdMap(idmap), [
      2, // clients
      3, 1, // client diff 3, one range
      1, 0, // clock 1 (diff), len-1 = 0
      1, 0, 0, 4, ...'name'.codeUnits, 119, 1, ...'a'.codeUnits, // attr #0
      2, 1, // client diff 2, one range
      0, 1, // clock 0, len-1 = 1
      2, 0, // two attrs: ref #0
      1, 1, 2, ...'n2'.codeUnits, 125, 7, // attr #1 (new name #1)
    ]);
  });
}
