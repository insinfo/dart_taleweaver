import 'package:test/test.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';

List<List<T>> _permutations<T>(List<T> items) {
  if (items.length <= 1) return [List<T>.of(items)];
  final result = <List<T>>[];
  for (var i = 0; i < items.length; i++) {
    final rest = [...items.sublist(0, i), ...items.sublist(i + 1)];
    for (final perm in _permutations(rest)) {
      result.add([items[i], ...perm]);
    }
  }
  return result;
}

void main() {
  test(
      '3 concurrent peers inserting at same position with different origins converge in all 6 delivery orders (YText)',
      () {
    // Peer 1 inserts 'a', then 'b' after 'a'.
    // Peer 2 concurrently inserts 'x' at 0.
    // Peer 3 sees 'a' and 'x', and inserts 'm' between them.
    final p1 = YDoc(clientId: 1);
    final p2 = YDoc(clientId: 2);
    final p3 = YDoc(clientId: 3);

    p1.getText('t').insert(0, 'a');
    final u1a = encodeStateAsUpdate(p1);
    p1.getText('t').insert(1, 'b');
    final u1b = encodeStateAsUpdate(p1);

    p2.getText('t').insert(0, 'x');
    final u2 = encodeStateAsUpdate(p2);

    applyUpdate(p3, u1a);
    applyUpdate(p3, u2);
    // On p3, text is 'ax' (client 1 < client 2). Insert 'm' between 'a' and 'x'.
    expect(p3.getText('t').text, 'ax');
    p3.getText('t').insert(1, 'm');
    final u3 = encodeStateAsUpdate(p3);

    final updates = [u1b, u2, u3];
    final results = <String>{};
    for (final order in _permutations(updates)) {
      final peer = YDoc(clientId: 100);
      for (final u in order) {
        applyUpdate(peer, u);
      }
      results.add(peer.getText('t').text);
    }
    expect(results, hasLength(1),
        reason: 'All 6 delivery orders must converge');
    expect(results.single, 'abmx');
  });

  test(
      '3 concurrent peers inserting into YArray with mid-run splits converge in all 6 permutations',
      () {
    final base = YDoc(clientId: 1);
    base.getArray('arr').push(['a', 'b', 'c', 'd']);
    final baseUpdate = encodeStateAsUpdate(base);

    final p1 = YDoc(clientId: 10);
    final p2 = YDoc(clientId: 20);
    final p3 = YDoc(clientId: 30);
    for (final p in [p1, p2, p3]) {
      applyUpdate(p, baseUpdate);
    }

    p1.getArray('arr').insert(2, ['P1']);
    p2.getArray('arr').insert(2, ['P2']);
    p3.getArray('arr').insert(1, ['P3a']);
    p3.getArray('arr').insert(3, ['P3b']);

    final updates = [
      encodeStateAsUpdate(p1),
      encodeStateAsUpdate(p2),
      encodeStateAsUpdate(p3),
    ];

    final results = <String>{};
    for (final order in _permutations(updates)) {
      final peer = YDoc(clientId: 200);
      applyUpdate(peer, baseUpdate);
      for (final u in order) {
        applyUpdate(peer, u);
      }
      results.add(peer.getArray('arr').toArray().join(','));
    }
    expect(results, hasLength(1),
        reason: 'All 6 YArray delivery orders must converge');
    expect(results.single, 'a,P3a,b,P1,P2,P3b,c,d');
  });

  test(
      'concurrent overlapping format ranges with null unformat markers converge in all permutations',
      () {
    final base = YDoc(clientId: 1);
    base.getText('t').insert(0, 'abcdef');
    base.getText('t').format(0, 6, {'bold': true});
    final baseUpdate = encodeStateAsUpdate(base);

    final p1 = YDoc(clientId: 10);
    final p2 = YDoc(clientId: 20);
    final p3 = YDoc(clientId: 30);
    for (final p in [p1, p2, p3]) {
      applyUpdate(p, baseUpdate);
    }

    // Peer 1 unbolds [1, 4) ('bcd').
    p1.getText('t').format(1, 3, {'bold': null});
    // Peer 2 italicizes [2, 5) ('cde').
    p2.getText('t').format(2, 3, {'italic': true});
    // Peer 3 sets color on [0, 3) ('abc').
    p3.getText('t').format(0, 3, {'color': 'red'});

    final updatesV1 = [
      encodeStateAsUpdate(p1),
      encodeStateAsUpdate(p2),
      encodeStateAsUpdate(p3),
    ];
    final updatesV2 = [
      encodeStateAsUpdateV2(p1),
      encodeStateAsUpdateV2(p2),
      encodeStateAsUpdateV2(p3),
    ];

    List<Map<String, dynamic>>? expected;
    for (final order in _permutations(updatesV1)) {
      final peer = YDoc(clientId: 300);
      applyUpdate(peer, baseUpdate);
      for (final u in order) {
        applyUpdate(peer, u);
      }
      final delta = peer.getText('t').toDelta();
      expected ??= delta;
      expect(delta, expected);
    }

    for (final order in _permutations(updatesV2)) {
      final peer = YDoc(clientId: 301);
      applyUpdate(peer, baseUpdate);
      for (final u in order) {
        applyUpdateV2(peer, u);
      }
      expect(peer.getText('t').toDelta(), expected);
    }
  });

  test('YMap causally-later overwrite by lower clientId converges across peers',
      () {
    final p1 = YDoc(clientId: 1);
    final p2 = YDoc(clientId: 2);

    p2.getMap('m').set('k', 'from-2');
    applyUpdate(p1, encodeStateAsUpdate(p2));
    expect(p1.getMap('m').get('k'), 'from-2');

    // Client 1 (lower clientId!) overwrites 'k' causally after seeing 'from-2'.
    p1.getMap('m').set('k', 'from-1-later');
    applyUpdate(p2, encodeStateAsUpdate(p1, p2.store.stateVector));

    expect(p1.getMap('m').get('k'), 'from-1-later');
    expect(p2.getMap('m').get('k'), 'from-1-later');
  });

  test('concurrent YMap set and delete converge across all delivery orders',
      () {
    final base = YDoc(clientId: 1);
    base.getMap('m').set('k', 'init');
    final baseUpdate = encodeStateAsUpdate(base);

    final p1 = YDoc(clientId: 10);
    final p2 = YDoc(clientId: 20);
    final p3 = YDoc(clientId: 30);
    for (final p in [p1, p2, p3]) {
      applyUpdate(p, baseUpdate);
    }

    p1.getMap('m').delete('k');
    p2.getMap('m').set('k', 'v2');
    p3.getMap('m').set('k', 'v3');
    p3.getMap('m').delete('k');

    final updates = [
      encodeStateAsUpdate(p1),
      encodeStateAsUpdate(p2),
      encodeStateAsUpdate(p3),
    ];

    final results = <Object?>[];
    for (final order in _permutations(updates)) {
      final peer = YDoc(clientId: 400);
      applyUpdate(peer, baseUpdate);
      for (final u in order) {
        applyUpdate(peer, u);
      }
      results.add(peer.getMap('m').get('k'));
    }
    expect(results.toSet(), hasLength(1));
    // Client 30 had the highest clientId and deleted 'k', so 'k' is absent.
    expect(results.first, isNull);
  });

  test('nested YMap/YArray/YText deleted concurrently while edited converges',
      () {
    final base = YDoc(clientId: 1);
    final root = base.getMap('root');
    root.set('nestedMap', YMap()..set('x', 1));
    root.set('nestedArr', YArray()..push([10]));
    root.set('nestedTxt', YText()..insert(0, 'hi'));
    final baseUpdate = encodeStateAsUpdate(base);

    final p1 = YDoc(clientId: 10);
    final p2 = YDoc(clientId: 20);
    applyUpdate(p1, baseUpdate);
    applyUpdate(p2, baseUpdate);

    // Peer 1 deletes all three nested types.
    p1.getMap('root').delete('nestedMap');
    p1.getMap('root').delete('nestedArr');
    p1.getMap('root').delete('nestedTxt');

    // Peer 2 concurrently edits all three nested types.
    (p2.getMap('root').get('nestedMap') as YMap).set('x', 2);
    (p2.getMap('root').get('nestedArr') as YArray).push([20]);
    (p2.getMap('root').get('nestedTxt') as YText).insert(2, '!');

    final u1 = encodeStateAsUpdate(p1);
    final u2 = encodeStateAsUpdate(p2);

    // Order A: delete then edit.
    final peerA = YDoc(clientId: 30);
    applyUpdate(peerA, baseUpdate);
    applyUpdate(peerA, u1);
    applyUpdate(peerA, u2);

    // Order B: edit then delete.
    final peerB = YDoc(clientId: 31);
    applyUpdate(peerB, baseUpdate);
    applyUpdate(peerB, u2);
    applyUpdate(peerB, u1);

    expect(peerA.toJson(), {'root': {}});
    expect(peerB.toJson(), {'root': {}});
  });

  test('YArray push, unshift, slice, map, forEach, and clone', () {
    final doc = YDoc(clientId: 50);
    final arr = doc.getArray('arr');
    arr.push([2, 3]);
    arr.unshift([0, 1]);
    expect(arr.toArray(), [0, 1, 2, 3]);
    expect(arr.slice(1, 3), [1, 2]);
    expect(arr.slice(-2), [2, 3]);
    expect(arr.map((v) => (v as int) * 10), [0, 10, 20, 30]);

    final seen = <dynamic>[];
    arr.forEach(seen.add);
    expect(seen, [0, 1, 2, 3]);

    final cloned = arr.clone();
    expect(cloned.doc, isNull);
    expect(cloned.toArray(), [0, 1, 2, 3]);
    cloned.push([4]);
    expect(arr.length, 4);
  });

  test('YMap entries, keys, values, forEach, has, delete, size, and clone', () {
    final doc = YDoc(clientId: 51);
    final map = doc.getMap('m');
    map.set('a', 1);
    map.set('b', YText()..insert(0, 'hello'));

    expect(map.size, 2);
    expect(map.has('a'), isTrue);
    expect(map.keys.toSet(), {'a', 'b'});
    expect(map.values.length, 2);
    expect(map.entries.length, 2);

    final collected = <String, dynamic>{};
    map.forEach((k, v) => collected[k] = v);
    expect(collected.keys.toSet(), {'a', 'b'});

    final cloned = map.clone();
    expect(cloned.doc, isNull);
    expect(cloned.get('a'), 1);
    expect(cloned.get('b'), isA<YText>());
    expect((cloned.get('b') as YText).text, 'hello');
    expect(identical(cloned.get('b'), map.get('b')), isFalse);

    map.delete('a');
    expect(map.has('a'), isFalse);
    expect(map.size, 1);
  });

  test('YDoc subdocs lifecycle: add, load, sync, remove, and destroy', () {
    final parentA = YDoc(clientId: 60);
    final parentB = YDoc(clientId: 61);

    final addedLog = <String>[];
    final removedLog = <String>[];
    final loadedLog = <String>[];
    parentA.onSubdocs(({required added, required removed, required loaded}) {
      addedLog.addAll(added.map((d) => d.guid));
      removedLog.addAll(removed.map((d) => d.guid));
      loadedLog.addAll(loaded.map((d) => d.guid));
    });

    final sub1 = YDoc(clientId: 62, guid: 'sub-1', autoLoad: true);
    final sub2 = YDoc(clientId: 63, guid: 'sub-2', autoLoad: false);
    var sub2LoadCalls = 0;
    sub2.onLoad(() => sub2LoadCalls++);

    parentA.getMap('docs').set('first', sub1);
    parentA.getArray('list').push([sub2]);

    expect(parentA.getSubdocGuids(), {'sub-1', 'sub-2'});
    expect(addedLog, ['sub-1', 'sub-2']);
    expect(loadedLog, ['sub-1']);
    expect(sub1.isLoaded, isTrue);
    expect(sub2.isLoaded, isFalse);

    sub2.load();
    expect(sub2.isLoaded, isTrue);
    expect(sub2LoadCalls, 1);
    expect(loadedLog, ['sub-1', 'sub-2']);

    // Sync parentA -> parentB via V1 update.
    final remoteAdded = <String>[];
    parentB.onSubdocs(({required added, required removed, required loaded}) {
      remoteAdded.addAll(added.map((d) => d.guid));
    });
    applyUpdate(parentB, encodeStateAsUpdate(parentA));
    expect(parentB.getSubdocGuids(), {'sub-1', 'sub-2'});
    expect(remoteAdded.toSet(), {'sub-1', 'sub-2'});
    expect((parentB.getMap('docs').get('first') as YDoc).guid, 'sub-1');

    // Remove sub1 from parentA and verify removal event.
    parentA.getMap('docs').delete('first');
    expect(parentA.getSubdocGuids(), {'sub-2'});
    expect(removedLog, ['sub-1']);

    // Destroy parentA cascades to remaining subdocs.
    var sub2Destroyed = false;
    sub2.onDestroy(() => sub2Destroyed = true);
    parentA.destroy();
    expect(parentA.isDestroyed, isTrue);
    expect(sub2.isDestroyed, isTrue);
    expect(sub2Destroyed, isTrue);
  });
}
