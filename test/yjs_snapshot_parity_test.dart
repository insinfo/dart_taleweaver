// Port of referencias/yjs-main/tests/snapshot.tests.js.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/snapshot.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

void main() {
  test('testBasic', () {
    final ydoc = YDoc(gc: false);
    ydoc.getText('').insert(0, 'world!');
    final snapshot = createSnapshot(ydoc);
    ydoc.getText('').insert(0, 'hello ');
    final restored = createDocFromSnapshot(ydoc, snapshot);
    expect(restored.getText('').toDelta(), [
      {'insert': 'world!'}
    ]);
  });

  test('testBasicXmlAttributes', () {
    // v14 `getAttrs(snapshot)` is read through createDocFromSnapshot.
    final ydoc = YDoc(gc: false);
    final yxml = ydoc.getMap('').set('el', YMap()) as YMap;
    final snapshot1 = createSnapshot(ydoc);
    yxml.set('a', '1');
    final snapshot2 = createSnapshot(ydoc);
    yxml.set('a', '2');
    Map<String, dynamic> attrsAt(YSnapshot s) =>
        (createDocFromSnapshot(ydoc, s).getMap('').get('el') as YMap).toJson();
    expect(yxml.toJson(), {'a': '2'});
    expect(attrsAt(snapshot2), {'a': '1'});
    expect(attrsAt(snapshot1), isEmpty);
  });

  test('testBasicRestoreSnapshot', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, ['hello']);
    final snap = createSnapshot(doc);
    doc.getArray('array').insert(1, ['world']);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toArray(), ['hello']);
    expect(doc.getArray('array').toJson(), ['hello', 'world']);
  });

  test('testEmptyRestoreSnapshot', () {
    final doc = YDoc(gc: false);
    doc.getArray('');
    final snap = createSnapshot(doc);
    snap.stateVector[9999] = 0;
    doc.getArray('').insert(0, ['world']);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('').toArray(), isEmpty);
    expect(doc.getArray('').toArray(), ['world']);
    final snap2 = createSnapshot(doc);
    final docRestored2 = createDocFromSnapshot(doc, snap2);
    expect(docRestored2.getArray('').toArray(), ['world']);
  });

  test('testRestoreSnapshotWithSubType', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, [YMap()]);
    final subMap = doc.getArray('array').get(0) as YMap;
    subMap.set('key1', 'value1');
    final snap = createSnapshot(doc);
    subMap.set('key2', 'value2');
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toJson(), [
      {'key1': 'value1'}
    ]);
    expect(doc.getArray('array').toJson(), [
      {'key1': 'value1', 'key2': 'value2'}
    ]);
  });

  test('testRestoreDeletedItem1', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, ['item1', 'item2']);
    final snap = createSnapshot(doc);
    doc.getArray('array').delete(0);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toArray(), ['item1', 'item2']);
    expect(doc.getArray('array').toArray(), ['item2']);
  });

  test('testRestoreLeftItem', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, ['item1']);
    doc.getMap('map').set('test', 1);
    doc.getArray('array').insert(0, ['item0']);
    final snap = createSnapshot(doc);
    doc.getArray('array').delete(1);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toArray(), ['item0', 'item1']);
    expect(doc.getArray('array').toArray(), ['item0']);
  });

  test('testDeletedItemsBase', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, ['item1']);
    doc.getArray('array').delete(0);
    final snap = createSnapshot(doc);
    doc.getArray('array').insert(0, ['item0']);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toArray(), isEmpty);
    expect(doc.getArray('array').toArray(), ['item0']);
  });

  test('testDeletedItems2', () {
    final doc = YDoc(gc: false);
    doc.getArray('array').insert(0, ['item1', 'item2', 'item3']);
    doc.getArray('array').delete(1);
    final snap = createSnapshot(doc);
    doc.getArray('array').insert(0, ['item0']);
    final docRestored = createDocFromSnapshot(doc, snap);
    expect(docRestored.getArray('array').toArray(), ['item1', 'item3']);
    expect(doc.getArray('array').toArray(), ['item0', 'item1', 'item3']);
  });

  test('testDependentChanges', () {
    final r = init(users: 2);
    final doc0 = r.users[0].doc, doc1 = r.users[1].doc;
    doc0.gc = false;
    doc1.gc = false;
    r.array0.insert(0, ['user1item1']);
    r.testConnector.syncAll();
    r.array1.insert(1, ['user2item1']);
    r.testConnector.syncAll();
    final snap = createSnapshot(doc0);
    r.array0.insert(2, ['user1item2']);
    r.testConnector.syncAll();
    r.array1.insert(3, ['user2item2']);
    r.testConnector.syncAll();
    expect(createDocFromSnapshot(doc0, snap).getArray('array').toArray(),
        ['user1item1', 'user2item1']);
    expect(createDocFromSnapshot(doc1, snap).getArray('array').toArray(),
        ['user1item1', 'user2item1']);
  });

  test('testContainsUpdate', () {
    final ydoc = YDoc();
    final updates = recordTransactionUpdates(ydoc);
    final yarr = ydoc.getArray('');
    final snapshot1 = createSnapshot(ydoc);
    yarr.insert(0, [1]);
    final snapshot2 = createSnapshot(ydoc);
    yarr.delete(0, 1);
    final snapshotFinal = createSnapshot(ydoc);
    expect(snapshotContainsUpdate(snapshot1, updates[0]), isFalse);
    expect(snapshotContainsUpdate(snapshot2, updates[1]), isFalse);
    expect(snapshotContainsUpdate(snapshot2, updates[0]), isTrue);
    expect(snapshotContainsUpdate(snapshotFinal, updates[0]), isTrue);
    expect(snapshotContainsUpdate(snapshotFinal, updates[1]), isTrue);
  });

  test('testContainsUpdate2', () {
    final local = YDoc();
    final remote = YDoc();
    local.getText('t').insert(0, 'abcdefghij');
    local.getText('t').delete(0, 3);
    applyUpdate(remote, encodeStateAsUpdate(local));
    final snap = createSnapshot(remote);
    local.getText('t').delete(0, 3);
    final update = encodeStateAsUpdate(local);
    expect(snapshotContainsUpdate(snap, update), isFalse);
  });
}
