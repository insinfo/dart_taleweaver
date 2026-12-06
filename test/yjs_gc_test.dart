/// Garbage collection (`doc.gc`, `gcFilter`) and struct merging (Yjs
/// `tryGcDeleteSet` / `tryMerge` / `tryToMergeWithLefts`) of the Yjs port.
library;

import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/snapshot.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

List<YStruct> _structs(YDoc doc, int client) =>
    doc.store.clients[client] ?? const [];

YStruct _structAt(YDoc doc, int client, int clock) =>
    doc.store.get(YId(client, clock));

void _sync(YDoc a, YDoc b) {
  applyUpdate(b, encodeStateAsUpdate(a, b.store.stateVector));
  applyUpdate(a, encodeStateAsUpdate(b, a.store.stateVector));
}

void main() {
  test('gc is enabled by default and replaces deleted content', () {
    final doc = YDoc(clientId: 1);
    expect(doc.gc, isTrue);
    final text = doc.getText('t');
    text.insert(0, 'hello world');
    text.delete(5, 6);
    expect(text.text, 'hello');
    final deleted = _structAt(doc, 1, 5) as YItem;
    expect(deleted.deleted, isTrue);
    expect(deleted.content, isA<YDeletedContent>());
    expect(deleted.length, 6);
    // a fresh peer converges and keeps the tombstone length
    final peer = YDoc(clientId: 2);
    applyUpdate(peer, encodeStateAsUpdate(doc));
    expect(peer.getText('t').text, 'hello');
    expect(peer.store.deleteSet.covers(1, 5, 6), isTrue);
  });

  test('gc: false keeps the deleted content', () {
    final doc = YDoc(clientId: 1, gc: false);
    final array = doc.getArray('a');
    array.insert(0, [1, 2, 3]);
    array.delete(1, 1);
    final deleted = _structAt(doc, 1, 1) as YItem;
    expect(deleted.deleted, isTrue);
    expect(deleted.content, [2]);
  });

  test('gcFilter keeps the items it rejects', () {
    final doc = YDoc(
        clientId: 1, gcFilter: (item) => (item.content as List).first != 2);
    final array = doc.getArray('a');
    doc.transact(() {
      array.insert(0, [1]);
      array.insert(1, [2]);
      array.insert(2, [3]);
    });
    array.delete(0, 3);
    expect((_structAt(doc, 1, 0) as YItem).content, isA<YDeletedContent>());
    expect((_structAt(doc, 1, 1) as YItem).content, [2]);
    expect((_structAt(doc, 1, 2) as YItem).content, isA<YDeletedContent>());
  });

  test('consecutive inserts of one client are merged into one struct', () {
    final doc = YDoc(clientId: 1);
    final text = doc.getText('t');
    text.insert(0, 'a');
    text.insert(1, 'b');
    text.insert(2, 'c');
    expect(_structs(doc, 1), hasLength(1));
    final item = _structs(doc, 1).single as YItem;
    expect(item.content, 'abc');
    expect(item.length, 3);
    final decoded = YStructUpdateCodec.decode(encodeStateAsUpdate(doc));
    expect(decoded.structs, hasLength(1));
    // arrays merge their values too (without mutating the type's lists)
    final array = doc.getArray('a');
    array.insert(0, [1]);
    array.insert(1, [2]);
    expect((_structAt(doc, 1, 3) as YItem).content, [1, 2]);
    expect(array.toArray(), [1, 2]);
  });

  test('an insertion between two items splits and keeps them apart', () {
    final doc = YDoc(clientId: 1);
    final text = doc.getText('t');
    text.insert(0, 'ac');
    text.insert(1, 'b');
    // 'ac' is split at the insertion point ('a' | 'b' | 'c'): the halves
    // are not adjacent anymore, so they are not merged back
    expect(_structs(doc, 1).map((s) => (s as YItem).content), ['a', 'c', 'b']);
    final peer = YDoc(clientId: 2);
    applyUpdate(peer, encodeStateAsUpdate(doc));
    expect(peer.getText('t').text, 'abc');
  });

  test('items with a concurrent item between them are not merged', () {
    final a = YDoc(clientId: 2);
    final b = YDoc(clientId: 1);
    a.getText('t').insert(0, 'a');
    _sync(a, b);
    b.getText('t').insert(1, 'x'); // origin 'a', not synced yet
    a.getText('t').insert(1, 'b'); // origin 'a' too: merged with 'a' locally
    expect(_structs(a, 2), hasLength(1));
    _sync(a, b);
    // client 1 sorts first: a x b
    expect(a.getText('t').text, 'axb');
    expect(b.getText('t').text, 'axb');
    // the store of `a` was split by the concurrent item and stays split
    expect(_structs(a, 2), hasLength(2));
    // b's insertion was in its own transaction: merged after integration
    expect(_structs(b, 2), hasLength(2));
  });

  test('deleted map entries are merged and round-trip', () {
    final doc = YDoc(clientId: 1);
    final map = doc.getMap('m');
    map.set('k', 1);
    map.set('k', 2);
    map.set('k', 3);
    // the two overwritten (collected) values form one deleted struct
    final first = _structAt(doc, 1, 0) as YItem;
    expect(first.length, 2);
    expect(first.content, isA<YDeletedContent>());
    expect(first.parentSub, 'k');
    final peer = YDoc(clientId: 2);
    applyUpdate(peer, encodeStateAsUpdate(doc));
    expect(peer.getMap('m').get('k'), 3);
    peer.getMap('m').set('k', 4);
    applyUpdate(doc, encodeStateAsUpdate(peer, doc.store.stateVector));
    expect(doc.getMap('m').get('k'), 4);
  });

  test('a deleted nested type collects its children as GC structs', () {
    final doc = YDoc(clientId: 1);
    final root = doc.getArray('root');
    final nested = YArray();
    root.insert(0, [nested]);
    nested.insert(0, [1, 2]);
    nested.insert(2, [3]);
    final inner = YText();
    nested.insert(3, [inner]);
    inner.insert(0, 'abc');
    root.delete(0, 1);
    expect(root.length, 0);
    final typeItem = _structAt(doc, 1, 0) as YItem;
    expect(typeItem.deleted, isTrue);
    expect(typeItem.content, isA<YDeletedContent>());
    // every child (also the grandchildren) became one merged GC struct
    final rest = _structs(doc, 1).skip(1).toList();
    expect(rest, hasLength(1));
    expect(rest.single, isA<YGC>());
    expect(rest.single.length, 7);
    final decoded = YStructUpdateCodec.decode(encodeStateAsUpdate(doc));
    expect(decoded.structs.whereType<YGC>(), hasLength(1));
    final peer = YDoc(clientId: 2);
    applyUpdate(peer, encodeStateAsUpdate(doc));
    expect(peer.getArray('root').length, 0);
    expect(idSetsEqual(peer.store.deleteSet, doc.store.deleteSet), isTrue);
  });

  test('items integrated into a garbage-collected type become GC structs', () {
    final a = YDoc(clientId: 1);
    final b = YDoc(clientId: 2);
    final nested = YArray();
    a.getMap('m').set('list', nested);
    nested.insert(0, ['x']);
    _sync(a, b);
    // concurrently: `a` deletes the type (collecting its children) while
    // `b` appends to it
    a.getMap('m').remove('list');
    (b.getMap('m').get('list') as YArray).insert(1, ['y']);
    _sync(a, b);
    expect(a.getMap('m').toJson(), <String, dynamic>{});
    expect(b.getMap('m').toJson(), <String, dynamic>{});
    // b's item references a GC struct in `a`: integrated as GC
    expect(_structAt(a, 2, 0), isA<YGC>());
    expect(idSetsEqual(a.store.deleteSet, b.store.deleteSet), isTrue);
    expect(a.store.stateVector, b.store.stateVector);
  });

  test('the undo manager keeps the items it can restore', () {
    final doc = YDoc(clientId: 1);
    final text = doc.getText('t');
    final undo = YUndoManager(doc, scope: [text], captureTimeout: 0);
    text.insert(0, 'abc');
    undo.stopCapturing();
    text.delete(0, 2);
    final deleted = _structAt(doc, 1, 0) as YItem;
    expect(deleted.keep, isTrue);
    expect(deleted.content, 'ab');
    undo.undo();
    expect(text.text, 'abc');
    // content deleted outside of the undo manager's scope is collected
    final other = doc.getText('other');
    other.insert(0, 'zz');
    other.delete(0, 2);
    final otherItem = doc.store.clients[1]!.last as YItem;
    expect(otherItem.content, isA<YDeletedContent>());
  });

  test('gcIdSet collects type and subdocument items like Yjs', () {
    final doc = YDoc(clientId: 1, gc: false);
    final map = doc.getMap('m');
    final nested = YMap()..set('a', 1);
    map.set('n', nested);
    map.remove('n');
    gcIdSet(doc, createDeleteSetFromStructStore(doc.store));
    final typeItem = _structAt(doc, 1, 0) as YItem;
    expect(typeItem.content, isA<YDeletedContent>());
    expect(_structAt(doc, 1, 1), isA<YGC>());
  });

  test('createDocFromSnapshot requires gc to be disabled', () {
    final doc = YDoc(clientId: 1);
    doc.getText('t').insert(0, 'a');
    final snap = createSnapshot(doc);
    expect(() => createDocFromSnapshot(doc, snap), throwsStateError);
    doc.gc = false;
    expect(createDocFromSnapshot(doc, snap).getText('t').text, 'a');
  });

  test('V2 updates of a garbage-collected document converge', () {
    final a = YDoc(clientId: 1);
    final text = a.getText('t');
    text.insert(0, 'abcdef');
    text.delete(1, 3);
    text.insert(1, 'X');
    final b = YDoc(clientId: 2);
    applyUpdateV2(b, encodeStateAsUpdateV2(a));
    expect(b.getText('t').text, 'aXef');
    expect(encodeStateAsUpdate(b), encodeStateAsUpdate(a));
  });
}

bool idSetsEqual(YIdSet a, YIdSet b) => equalIdSets(a, b);
