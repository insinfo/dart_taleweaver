// Port of referencias/yjs-main/tests/IdSet.tests.js.
//
// `testRepeat*` cases run with several deterministic seeds (lib0 repeats them
// with random seeds).
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

const _repetitions = 50;

YIdSet simpleConstructIdSet(List<List<int>> ops) {
  final idset = createIdSet();
  for (final op in ops) {
    idset.add(op[0], op[1], op[2]);
  }
  return idset;
}

void repeat(String name, void Function(Prng gen) body) {
  test(name, () {
    for (var seed = 0; seed < _repetitions; seed++) {
      body(Prng(seed));
    }
  });
}

/// The struct that covers [clock] for the document's local client.
YItem structAt(YDoc doc, int clock) =>
    doc.store.get(YId(doc.clientId, clock)) as YItem;

void main() {
  group('testIdsetMerge', () {
    test('filter out empty items (1))', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 0]
          ]),
          simpleConstructIdSet([]));
    });
    test('filter out empty items (2))', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 0],
            [0, 2, 0]
          ]),
          simpleConstructIdSet([]));
    });
    test('filter out empty items (3 - end))', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 1],
            [0, 2, 0]
          ]),
          simpleConstructIdSet([
            [0, 1, 1]
          ]));
    });
    test('filter out empty items (4 - middle))', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 1],
            [0, 2, 0],
            [0, 3, 1]
          ]),
          simpleConstructIdSet([
            [0, 1, 1],
            [0, 3, 1]
          ]));
    });
    test('filter out empty items (5 - beginning))', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 0],
            [0, 2, 1],
            [0, 3, 1]
          ]),
          simpleConstructIdSet([
            [0, 2, 1],
            [0, 3, 1]
          ]));
    });
    test('merge of overlapping id ranges', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 2],
            [0, 0, 2]
          ]),
          simpleConstructIdSet([
            [0, 0, 3]
          ]));
    });
    test('construct without hole', () {
      compareIdSets(
          simpleConstructIdSet([
            [0, 1, 2],
            [0, 3, 1]
          ]),
          simpleConstructIdSet([
            [0, 1, 3]
          ]));
    });
  });

  group('testDiffing', () {
    void check(List<List<int>> set, List<List<int>> exclude,
        List<List<int>> expected) {
      compareIdSets(
          diffIdSet(simpleConstructIdSet(set), simpleConstructIdSet(exclude)),
          simpleConstructIdSet(expected));
    }

    test('simple case (1))', () {
      check([
        [0, 1, 1],
        [0, 3, 1]
      ], [
        [0, 3, 1]
      ], [
        [0, 1, 1]
      ]);
    });
    test('subset left', () {
      check([
        [0, 1, 3]
      ], [
        [0, 1, 1]
      ], [
        [0, 2, 2]
      ]);
    });
    test('subset right', () {
      check([
        [0, 1, 3]
      ], [
        [0, 3, 1]
      ], [
        [0, 1, 2]
      ]);
    });
    test('subset middle', () {
      check([
        [0, 1, 3]
      ], [
        [0, 2, 1]
      ], [
        [0, 1, 1],
        [0, 3, 1]
      ]);
    });
    test('overlapping left', () {
      check([
        [0, 1, 3]
      ], [
        [0, 0, 2]
      ], [
        [0, 2, 2]
      ]);
    });
    test('overlapping right', () {
      check([
        [0, 1, 3]
      ], [
        [0, 3, 5]
      ], [
        [0, 1, 2]
      ]);
    });
    test('overlapping completely', () {
      check([
        [0, 1, 3]
      ], [
        [0, 0, 5]
      ], []);
    });
    test('overlapping into new range', () {
      check([
        [0, 1, 3],
        [0, 5, 2]
      ], [
        [0, 0, 6]
      ], [
        [0, 6, 1]
      ]);
    });
  });

  repeat('testRepeatRandomDiffing', (gen) {
    const clients = 4;
    const clockRange = 100;
    final ds1 = createRandomIdSet(gen, clients, clockRange);
    final ds2 = createRandomIdSet(gen, clients, clockRange);
    final merged = mergeIdSets([ds1, ds2]);
    final e1 = diffIdSet(ds1, ds2);
    final e2 = diffIdSet(merged, ds2);
    compareIdSets(e1, e2);
  });

  repeat('testRepeatRandomDeletes', (gen) {
    const clients = 1;
    const clockRange = 100;
    final idset = createRandomIdSet(gen, clients, clockRange);
    if (idset.clients.isEmpty) return;
    final client = idset.clients.keys.first;
    final clock = gen.int32(0, clockRange);
    // allow exceeding range to cover more edge cases
    final len = gen.int32(0, ((clockRange - clock) * 1.2).round());
    final idsetOfDeletes = createIdSet()..add(client, clock, len);
    final diffed = diffIdSet(idset, idsetOfDeletes);
    idset.delete(client, clock, len);
    for (var i = 0; i < len; i++) {
      expect(idset.has(client, clock + i), isFalse);
    }
    compareIdSets(idset, diffed);
  });

  repeat('testRepeatMergingMultipleIdsets', (gen) {
    const clients = 4;
    const clockRange = 100;
    final idss = <YIdSet>[
      for (var i = 0; i < 3; i++) createRandomIdSet(gen, clients, clockRange)
    ];
    final merged = mergeIdSets(idss);
    final mergedReverse = mergeIdSets(idss.reversed.toList());
    compareIdSets(merged, mergedReverse);
    final composed = createIdSet();
    for (var iclient = 0; iclient < clients; iclient++) {
      for (var iclock = 0; iclock < clockRange + 42; iclock++) {
        final mergedHas = merged.hasId(YId(iclient, iclock));
        final oneHas = idss.any((ids) => ids.hasId(YId(iclient, iclock)));
        expect(mergedHas, oneHas);
        if (oneHas) composed.add(iclient, iclock, 1);
      }
    }
    compareIdSets(merged, composed);
  });

  repeat('testRepeatRandomDiffing2', (gen) {
    const clients = 4;
    const clockRange = 100;
    final ids1 = createRandomIdSet(gen, clients, clockRange);
    final ids2 = createRandomIdSet(gen, clients, clockRange);
    final idsExclude = createRandomIdSet(gen, clients, clockRange);
    final merged = mergeIdSets([ids1, ids2]);
    final mergedExcluded = diffIdSet(merged, idsExclude);
    final e1 = diffIdSet(ids1, idsExclude);
    final e2 = diffIdSet(ids2, idsExclude);
    final excludedMerged = mergeIdSets([e1, e2]);
    compareIdSets(mergedExcluded, excludedMerged);
  });

  repeat('testRepeatRandomIntersects', (gen) {
    const clients = 4;
    const clockRange = 100;
    final ids1 = createRandomIdSet(gen, clients, clockRange);
    final ids2 = createRandomIdSet(gen, clients, clockRange);
    final intersected = intersectSets(ids1, ids2);
    for (var client = 0; client < clients; client++) {
      for (var clock = 0; clock < clockRange; clock++) {
        expect(ids1.has(client, clock) && ids2.has(client, clock),
            intersected.has(client, clock));
      }
    }
    final diffed1 = diffIdSet(ids1, ids2);
    final altDiffed1 = diffIdSet(ids1, intersected);
    compareIdSets(diffed1, altDiffed1);
  });

  repeat('testRepeatRandomCoversAndCoveredLength', (gen) {
    const clients = 4;
    const clockRange = 100;
    final ids = createRandomIdSet(gen, clients, clockRange);
    for (var iter = 0; iter < 300; iter++) {
      final client = gen.int32(0, clients - 1);
      final clock = gen.int32(0, clockRange);
      // may exceed the range to cover edges
      final len = gen.int32(1, clockRange - clock + 5);
      var refCovered = 0;
      var refCovers = true;
      for (var c = clock; c < clock + len; c++) {
        if (ids.has(client, c)) {
          refCovered++;
        } else {
          refCovers = false;
        }
      }
      expect(ids.covers(client, clock, len), refCovers);
      expect(ids.coveredLength(client, clock, len), refCovered);
      final sliceCovered = ids
          .slice(client, clock, len)
          .fold<int>(0, (s, r) => r.exists ? s + r.length : s);
      expect(ids.coveredLength(client, clock, len), sliceCovered);
    }
  });

  test('IdSet encoding round-trips (encodeIdSet / decodeIdSet)', () {
    for (var seed = 0; seed < _repetitions; seed++) {
      final ids = createRandomIdSet(Prng(seed), 4, 100);
      compareIdSets(decodeIdSet(encodeIdSet(ids)), ids);
      // V1 delete-set framing equals the update codec's delete set.
      final encoder = IdSetEncoderV1();
      writeIdSet(encoder, ids);
      final update = YStructUpdateCodec.encode(YStructUpdate(deleteSet: ids));
      expect([0, ...encoder.toBytes()], update);
    }
  });

  test('testGcIdSetBasic', () {
    final doc = YDoc(gc: false);
    final yarr = doc.getArray('array');
    yarr.insert(0, ['a', 'b', 'c', 'd']);
    yarr.delete(1, 2); // delete 'b' (clock 1) and 'c' (clock 2)
    // gc is disabled, so the deleted content is retained
    expect(structAt(doc, 1).content, isA<List<dynamic>>());

    gcIdSet(doc, createDeleteSetFromStructStore(doc.store));

    // observable state is unchanged
    expect(yarr.toArray(), ['a', 'd']);
    // every collectible deleted item is now collected
    for (final structs in doc.store.clients.values) {
      for (final struct in structs) {
        if (struct is YItem && struct.deleted && !struct.keep) {
          expect(struct.content, isA<YDeletedContent>());
        }
      }
    }
    // still converges with a fresh peer
    final peer = YDoc();
    applyUpdate(peer, encodeStateAsUpdate(doc));
    expect(peer.getArray('array').toArray(), ['a', 'd']);
  });

  test('testGcIdSetPartialRange', () {
    final doc = YDoc(gc: false);
    final yarr = doc.getArray('array');
    yarr.insert(0, ['a', 'b', 'c', 'd', 'e']);
    yarr.delete(1, 4); // clocks 1..4, retained because gc is off

    // collect only the middle of the deleted run: clocks 2..3 ('c', 'd')
    final ids = createIdSet()..add(doc.clientId, 2, 2);
    gcIdSet(doc, ids);

    expect(yarr.toArray(), ['a']);
    // 'b' (clock 1) and 'e' (clock 4) are outside the IdSet -> retained
    expect(structAt(doc, 1).deleted, isTrue);
    expect(structAt(doc, 1).content, isA<List<dynamic>>());
    expect(structAt(doc, 4).deleted, isTrue);
    expect(structAt(doc, 4).content, isA<List<dynamic>>());
    // 'c','d' (clocks 2..3) were inside the IdSet -> collected
    expect(structAt(doc, 2).content, isA<YDeletedContent>());
  });

  test('testGcIdSetSkipsLiveContent', () {
    final doc = YDoc(gc: false);
    final yarr = doc.getArray('array');
    yarr.insert(0, ['a', 'b', 'c']);
    yarr.delete(1, 1); // delete only 'b'

    // pass *all* ids (live + deleted); only the deleted one is collectible
    gcIdSet(doc, createInsertSetFromStructStore(doc.store, false));

    expect(yarr.toArray(), ['a', 'c']);
    expect(structAt(doc, 0).content, isA<List<dynamic>>()); // live
    expect(structAt(doc, 2).content, isA<List<dynamic>>()); // live
    expect(structAt(doc, 1).content, isA<YDeletedContent>()); // collected
  });

  test('testGcIdSetIdempotent', () {
    final doc = YDoc(gc: false);
    final yarr = doc.getArray('array');
    yarr.insert(0, ['a', 'b', 'c']);
    yarr.delete(0, 2);
    final ds = createDeleteSetFromStructStore(doc.store);
    gcIdSet(doc, ds);
    final encoded = encodeStateAsUpdate(doc);
    gcIdSet(doc, ds); // second pass changes nothing
    expect(yarr.toArray(), ['c']);
    expect(encodeStateAsUpdate(doc), encoded);
  });

  test('testGcIdSetRespectsKeep', () {
    final doc = YDoc(gc: false);
    final yarr = doc.getArray('array');
    yarr.insert(0, ['a', 'b', 'c']);
    yarr.delete(1, 1); // delete 'b' (clock 1)
    structAt(doc, 1).keep = true; // protect it from gc

    gcIdSet(doc, createDeleteSetFromStructStore(doc.store));

    // 'b' was kept -> still retained, not collected
    expect(structAt(doc, 1).deleted, isTrue);
    expect(structAt(doc, 1).content, isA<List<dynamic>>());
  });
}
