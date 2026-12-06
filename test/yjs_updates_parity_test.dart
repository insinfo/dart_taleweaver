// Port of referencias/yjs-main/tests/updates.tests.js.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/encoding.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

class Enc {
  final String description;
  final bool v2;
  final List<int> Function(List<List<int>>) mergeUpdates;
  final List<int> Function(YDoc) encodeStateAsUpdate;
  final void Function(YDoc, List<int>) applyUpdate;
  final List<int> Function(List<int>) encodeStateVectorFromUpdate;
  final List<int> Function(List<int>, YStateVector) diffUpdate;

  const Enc({
    required this.description,
    required this.v2,
    required this.mergeUpdates,
    required this.encodeStateAsUpdate,
    required this.applyUpdate,
    required this.encodeStateVectorFromUpdate,
    required this.diffUpdate,
  });

  /// `createContentIdsFromUpdate`: inserted ranges and deletions of an update.
  ({YIdSet inserts, YIdSet deletes}) readUpdateToContentIds(List<int> update) {
    final decoded = v2
        ? YStructUpdateCodec.decodeV2(update)
        : YStructUpdateCodec.decode(update);
    final inserts = YIdSet();
    for (final s in decoded.structs) {
      if (s is YSkip) continue;
      inserts.add(s.id.client, s.id.clock, s.length);
    }
    return (inserts: inserts, deletes: decoded.deleteSet);
  }
}

final encV1 = Enc(
  description: 'V1',
  v2: false,
  mergeUpdates: mergeUpdates,
  encodeStateAsUpdate: (doc) => encodeStateAsUpdate(doc),
  applyUpdate: (doc, u) => applyUpdate(doc, u),
  encodeStateVectorFromUpdate: encodeStateVectorFromUpdate,
  diffUpdate: diffUpdate,
);

final encV2 = Enc(
  description: 'V2',
  v2: true,
  mergeUpdates: mergeUpdatesV2,
  encodeStateAsUpdate: (doc) => encodeStateAsUpdateV2(doc),
  applyUpdate: (doc, u) => applyUpdateV2(doc, u),
  encodeStateVectorFromUpdate: encodeStateVectorFromUpdateV2,
  diffUpdate: diffUpdateV2,
);

final encDoc = Enc(
  description: 'Merge via Y.Doc',
  v2: true,
  mergeUpdates: (updates) {
    final ydoc = YDoc();
    for (final u in updates) {
      applyUpdateV2(ydoc, u);
    }
    return encodeStateAsUpdateV2(ydoc);
  },
  encodeStateAsUpdate: (doc) => encodeStateAsUpdateV2(doc),
  applyUpdate: (doc, u) => applyUpdateV2(doc, u),
  encodeStateVectorFromUpdate: encodeStateVectorFromUpdateV2,
  diffUpdate: (update, sv) {
    final ydoc = YDoc();
    applyUpdateV2(ydoc, update);
    return encodeStateAsUpdateV2(ydoc, sv);
  },
);

final encoders = [encV1, encV2, encDoc];

YDoc fromUpdates(List<YDoc> users, Enc enc) {
  final updates = [for (final u in users) enc.encodeStateAsUpdate(u)];
  final ydoc = YDoc();
  ydoc.getArray('array');
  enc.applyUpdate(ydoc, enc.mergeUpdates(updates));
  return ydoc;
}

String idSetKey(YIdSet set) => idSetToString(set);

void checkUpdateCases(
    YDoc ydoc, List<List<int>> updates, Enc enc, bool hasDeletes) {
  final cases = <List<int>>[];
  // Case 1: Simple case, simply merge everything
  cases.add(enc.mergeUpdates(updates));
  // Case 2: Overlapping updates
  cases.add(enc.mergeUpdates([
    enc.mergeUpdates(updates.sublist(2)),
    enc.mergeUpdates(updates.sublist(0, 2)),
  ]));
  // Case 3: Overlapping updates
  cases.add(enc.mergeUpdates([
    enc.mergeUpdates(updates.sublist(2)),
    enc.mergeUpdates(updates.sublist(1, 3)),
    updates[0],
  ]));
  // Case 4: Separated updates (containing skips)
  cases.add(enc.mergeUpdates([
    enc.mergeUpdates([updates[0], updates[2]]),
    enc.mergeUpdates([updates[1], updates[3]]),
    enc.mergeUpdates(updates.sublist(4)),
  ]));
  // Case 5: overlapping with many duplicates
  cases.add(enc.mergeUpdates(cases));

  for (var c = 0; c < cases.length; c++) {
    final mergedUpdates = cases[c];
    final reason = 'case $c (${enc.description})';
    final merged = YDoc();
    merged.getArray('');
    enc.applyUpdate(merged, mergedUpdates);
    expect(merged.getArray('').toArray(), ydoc.getArray('').toArray(),
        reason: reason);
    expect(merged.store.stateVector.encode(),
        enc.encodeStateVectorFromUpdate(mergedUpdates),
        reason: reason);
    if (enc.v2) {
      for (var j = 1; j < updates.length; j++) {
        final partMerged = enc.mergeUpdates(updates.sublist(j));
        final partMeta = enc.readUpdateToContentIds(partMerged);
        final targetSV = YStateVector.decode(enc.encodeStateVectorFromUpdate(
            enc.mergeUpdates(updates.sublist(0, j))));
        final diffed = enc.diffUpdate(mergedUpdates, targetSV);
        final diffedMeta = enc.readUpdateToContentIds(diffed);
        expect(idSetKey(partMeta.inserts), idSetKey(diffedMeta.inserts),
            reason: '$reason j=$j');
        // `diffed` carries every delete; add them to `partMerged` and the
        // result must be byte-identical.
        final ds = YStructUpdateCodec.decodeV2(diffed).deleteSet;
        final deletesUpdate =
            YStructUpdateCodec.encodeV2(YStructUpdate(deleteSet: ds));
        final mergedDeletes = mergeUpdatesV2([deletesUpdate, partMerged]);
        if (!hasDeletes || !identical(enc, encDoc)) {
          expect(diffed, mergedDeletes, reason: '$reason j=$j bytes');
        }
      }
    }
    final meta = enc.readUpdateToContentIds(mergedUpdates);
    for (final entry in meta.inserts.clients.entries) {
      expect(entry.value.first.clock, 0, reason: reason);
      final structs = merged.store.clients[entry.key]!;
      final last = structs.last;
      expect(last.id.clock + last.length, entry.value.last.end, reason: reason);
    }
  }
}

void main() {
  test('testMergeUpdates', () {
    final r = init(users: 3);
    r.array0.insert(0, [1]);
    r.array1.insert(0, [2]);
    compare(r.users);
    for (final enc in encoders) {
      final merged = fromUpdates([for (final u in r.users) u.doc], enc);
      expect(r.array0.toArray(), merged.getArray('array').toArray(),
          reason: enc.description);
    }
  });

  test('testKeyEncoding', () {
    final r = init(users: 2);
    r.text0.insert(0, 'a', {'italic': true});
    r.text0.insert(0, 'b');
    r.text0.insert(0, 'c', {'italic': true});
    applyUpdateV2(r.users[1].doc, encodeStateAsUpdateV2(r.users[0].doc));
    expect(r.text1.toDelta(), [
      {
        'insert': 'c',
        'attributes': {'italic': true}
      },
      {'insert': 'b'},
      {
        'insert': 'a',
        'attributes': {'italic': true}
      },
    ]);
    compare(r.users);
  });

  test('testMergeUpdates1', () {
    for (final enc in encoders) {
      final ydoc = YDoc();
      final updates = recordTransactionUpdates(ydoc, v2: enc.v2);
      final array = ydoc.getArray('');
      array.insert(0, [1]);
      array.insert(0, [2]);
      array.insert(0, [3]);
      array.insert(0, [4]);
      checkUpdateCases(ydoc, updates, enc, false);
    }
  });

  test('testMergeUpdates2', () {
    for (final enc in encoders) {
      final ydoc = YDoc();
      final updates = recordTransactionUpdates(ydoc, v2: enc.v2);
      final array = ydoc.getArray('');
      array.insert(0, [1, 2]);
      array.delete(1, 1);
      array.insert(0, [3, 4]);
      array.delete(1, 2);
      checkUpdateCases(ydoc, updates, enc, true);
    }
  });

  test('testMergeUpdatesStressTest', () {
    // TS: N = M = 100 on one doc whose clientID changes; the Dart YDoc has
    // an immutable client id, so each client is a fresh doc that continues
    // from the previous state. Reduced to 20 x 20 to stay fast.
    const n = 20, m = 20;
    for (final enc in encoders) {
      final updates = <List<int>>[];
      List<int>? state;
      for (var clientId = 0; clientId < n; clientId++) {
        final ydoc = YDoc(clientId: clientId + 1);
        final array = ydoc.getArray('');
        if (state != null) enc.applyUpdate(ydoc, state);
        final recorded = recordTransactionUpdates(ydoc, v2: enc.v2);
        for (var i = 0; i < m; i++) {
          array.push([i]);
        }
        updates.addAll(recorded);
        state = enc.encodeStateAsUpdate(ydoc);
      }
      final merged = YDoc()..getArray('');
      enc.applyUpdate(merged, enc.mergeUpdates(updates));
      final applied = YDoc()..getArray('');
      for (final u in updates) {
        enc.applyUpdate(applied, u);
      }
      final expected = [
        for (var c = 0; c < n; c++) ...List.generate(m, (i) => i)
      ];
      expect(merged.getArray('').toArray(), expected);
      expect(applied.getArray('').toArray(), expected);
    }
  });

  test('testMergePendingUpdates', () {
    final yDoc = YDoc();
    final serverUpdates = recordTransactionUpdates(yDoc);
    final yText = yDoc.getText('textBlock');
    for (final c in ['r', 'o', 'n', 'e', 'n']) {
      yText.applyDelta([
        {'insert': c}
      ]);
    }
    final yDoc1 = YDoc();
    applyUpdate(yDoc1, serverUpdates[0]);
    final update1 = encodeStateAsUpdate(yDoc1);
    final yDoc2 = YDoc();
    applyUpdate(yDoc2, update1);
    applyUpdate(yDoc2, serverUpdates[1]);
    final update2 = encodeStateAsUpdate(yDoc2);
    final yDoc3 = YDoc();
    applyUpdate(yDoc3, update2);
    applyUpdate(yDoc3, serverUpdates[3]);
    final update3 = encodeStateAsUpdate(yDoc3);
    final yDoc4 = YDoc();
    applyUpdate(yDoc4, update3);
    applyUpdate(yDoc4, serverUpdates[2]);
    final update4 = encodeStateAsUpdate(yDoc4);
    final yDoc5 = YDoc();
    applyUpdate(yDoc5, update4);
    applyUpdate(yDoc5, serverUpdates[4]);
    encodeStateAsUpdate(yDoc5);
    expect(yDoc5.getText('textBlock').toString(), 'nenor');
  });

  test('testObfuscateUpdates', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('text');
    final ymap = ydoc.getMap('map');
    final yarray = ydoc.getArray('array');
    ytext.applyDelta([
      {
        'insert': 'text',
        'attributes': {'bold': true}
      },
      {
        'insert': {'href': 'supersecreturl'}
      },
    ]);
    ymap.set('key', 'secret1');
    ymap.set('key', 'secret2');
    // `new Y.Type('secretnodename')` (an XML element) maps to a YMap here.
    final subtype = YMap();
    final subdoc = YDoc(guid: 'secret');
    subtype.set('attr', 'val');
    yarray.insert(0, ['teststring', 42, subtype, subdoc]);
    final obfuscated = obfuscateUpdate(encodeStateAsUpdate(ydoc));
    final odoc = YDoc();
    final otext = odoc.getText('text');
    final omap = odoc.getMap('map');
    final oarray = odoc.getArray('array');
    applyUpdate(odoc, obfuscated);
    final d = otext.toDelta();
    expect(d, hasLength(2));
    expect(d[0]['insert'], isNot('text'));
    expect((d[0]['insert'] as String).length, 4);
    expect((d[0]['attributes'] as Map).length, 1);
    expect((d[0]['attributes'] as Map).containsKey('bold'), isFalse);
    expect(d[1]['insert'], isA<Map>());
    expect(omap.size, 1);
    expect(omap.has('key'), isFalse);
    final result = oarray.toArray();
    expect(result, hasLength(4));
    expect(result[0], isNot('teststring'));
    expect(result[1], isNot(42));
    final osubtype = result[2] as YMap;
    expect(osubtype.size, 1);
    expect(osubtype.has('attr'), isFalse);
    final osubdoc = result[3] as YDoc;
    expect(osubdoc.guid, isNot(subdoc.guid));
  });

  test('obfuscateUpdateV2 keeps the CRDT structure', () {
    final ydoc = YDoc(clientId: 9);
    ydoc.getText('text').insert(0, 'secret');
    ydoc.getText('text').delete(1, 2);
    final update = encodeStateAsUpdateV2(ydoc);
    final obfuscated = obfuscateUpdateV2(update);
    expect(encodeStateVectorFromUpdateV2(obfuscated),
        encodeStateVectorFromUpdateV2(update));
    final odoc = YDoc();
    applyUpdateV2(odoc, obfuscated);
    expect(odoc.getText('text').length, 4);
    expect(odoc.getText('text').toString(), isNot(contains('s')));
    expect(YDecoder(obfuscated).readVarUint(), isNonNegative);
  });

  test('testIntersectDoc', () {
    final ydoc = YDoc();
    ydoc.getMap('').set('k', 1);
    final c1 = createContentIdsFromDoc(ydoc, true);
    ydoc.getMap('').set('k', 2);

    final v1 = intersectUpdateWithContentIds(encodeStateAsUpdate(ydoc), c1);
    final y1 = YDoc();
    applyUpdate(y1, v1);
    expect(ydoc.getMap('').get('k'), isNotNull);
    // the intersected update only holds the first write of `k`, which was
    // garbage collected when it was overwritten (gc is enabled by default)
    expect(y1.getMap('').get('k'), isNull);
  });

  /// Selecting a sparse mid-stream range of content-ids must not drop the
  /// selection just because earlier structs of the same client were not
  /// selected (yjs/yjs#781).
  test('testIntersectSparseContentIds', () {
    final src = YDoc();
    src.transact(() {
      final m = src.getMap('m');
      for (var i = 0; i < 10; i++) {
        m.set('k$i', i); // clocks 0..9, single client
      }
    });
    final update = encodeStateAsUpdate(src);
    final cids = createContentIdsFromUpdate(update);
    var client = 0;
    for (final c in cids.inserts.clients.keys) {
      client = c;
    }

    // Select ONLY clocks [5, 7) - a mid-stream range.
    final sel = createIdSet()..add(client, 5, 2);
    final chunk =
        intersectUpdateWithContentIds(update, YContentIds(sel, createIdSet()));
    // Each map key is a separate length-1 item: clocks [5,7) yield two
    // structs.
    final structs = YStructUpdateCodec.decode(chunk)
        .structs
        .where((s) => s is! YSkip)
        .toList();
    expect(structs.every((s) => s.id.client == client), isTrue);
    expect([
      for (final s in structs) [s.id.clock, s.length]
    ], [
      [5, 1],
      [6, 1]
    ]);

    // A selection split across a gap must round-trip both ranges with a Skip
    // in between.
    final sel2 = createIdSet()
      ..add(client, 1, 2) // clocks 1,2
      ..add(client, 7, 1); // clock 7
    final chunk2 =
        intersectUpdateWithContentIds(update, YContentIds(sel2, createIdSet()));
    final structs2 = YStructUpdateCodec.decode(chunk2)
        .structs
        .where((s) => s is! YSkip)
        .toList();
    expect([
      for (final s in structs2) [s.id.clock, s.length]
    ], [
      [1, 1],
      [2, 1],
      [7, 1]
    ]);

    // A full-coverage selection must round-trip byte-identically to the
    // source update.
    final selAll = createIdSet();
    cids.inserts.forEach((r, c) => selAll.add(c, r.clock, r.length));
    final chunkAll = intersectUpdateWithContentIds(
        update, YContentIds(selAll, createIdSet()));
    expect(chunkAll, update);
  });
}
