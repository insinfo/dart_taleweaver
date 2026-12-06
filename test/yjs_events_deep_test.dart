import 'package:test/test.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/events.dart';
import 'package:taleweaver/src/yjs/snapshot.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';

void _sync(YDoc a, YDoc b) {
  final uA = encodeStateAsUpdate(a, b.store.stateVector);
  final uB = encodeStateAsUpdate(b, a.store.stateVector);
  applyUpdate(b, uA);
  applyUpdate(a, uB);
}

void main() {
  group('Collaborative YUndoManager', () {
    test('Peer A undoes and redoes ONLY its own text without wiping Peer B',
        () {
      final docA = YDoc(clientId: 1);
      final docB = YDoc(clientId: 2);
      final textA = docA.getText('body');
      final textB = docB.getText('body');
      final undoA = YUndoManager(docA);

      textA.insert(0, 'Hello');
      undoA.stopCapturing();
      _sync(docA, docB);
      expect(textB.text, 'Hello');

      // Peer B appends ' World' and syncs to Peer A.
      textB.insert(5, ' World');
      _sync(docA, docB);
      expect(textA.text, 'Hello World');

      // Peer A undoes ONLY 'Hello' -> ' World' must survive!
      undoA.undo();
      expect(textA.text, ' World');
      _sync(docA, docB);
      expect(textB.text, ' World');

      // Peer A redoes 'Hello' -> 'Hello World' restored on both peers!
      undoA.redo();
      expect(textA.text, 'Hello World');
      _sync(docA, docB);
      expect(textB.text, 'Hello World');
    });

    test('Peer A undoes its formatting without wiping Peer B edits or formats',
        () {
      final docA = YDoc(clientId: 10);
      final docB = YDoc(clientId: 20);
      final textA = docA.getText('body');
      final textB = docB.getText('body');

      textA.insert(0, 'abcdef');
      _sync(docA, docB);

      final undoA = YUndoManager(docA);
      // Peer A bolds 'bcd'.
      textA.format(1, 3, {'bold': true});
      undoA.stopCapturing();
      _sync(docA, docB);

      // Peer B italicizes 'cde' and inserts '!' at the end.
      textB.format(2, 3, {'italic': true});
      textB.insert(6, '!');
      _sync(docA, docB);

      // Peer A undoes its bold format; Peer B's italic and '!' must remain!
      undoA.undo();
      _sync(docA, docB);

      final expected = [
        {'insert': 'ab'},
        {
          'insert': 'cde',
          'attributes': {'italic': true},
        },
        {'insert': 'f!'},
      ];
      expect(textA.toDelta(), expected);
      expect(textB.toDelta(), expected);

      // Peer A redoes bold.
      undoA.redo();
      _sync(docA, docB);
      expect(textA.toDelta(), textB.toDelta());
      expect(textA.toDelta()[1]['attributes'], {'bold': true});
      expect(textA.toDelta()[2]['attributes'], {'bold': true, 'italic': true});
    });

    test('Peer A undoes deletion of Peer B text while keeping Peer B new edits',
        () {
      final docA = YDoc(clientId: 30);
      final docB = YDoc(clientId: 40);
      final textA = docA.getText('body');
      final textB = docB.getText('body');

      textB.insert(0, 'alpha beta');
      _sync(docA, docB);

      final undoA = YUndoManager(docA);
      // Peer A deletes 'alpha '.
      textA.delete(0, 6);
      undoA.stopCapturing();
      _sync(docA, docB);
      expect(textB.text, 'beta');

      // Peer B appends ' gamma'.
      textB.insert(4, ' gamma');
      _sync(docA, docB);
      expect(textA.text, 'beta gamma');

      // Peer A undoes deletion -> 'alpha ' returns before 'beta gamma'.
      undoA.undo();
      _sync(docA, docB);
      expect(textA.text, 'alpha beta gamma');
      expect(textB.text, 'alpha beta gamma');
    });

    test('collaborative YMap and YArray undo preserves other peer mutations',
        () {
      final docA = YDoc(clientId: 50);
      final docB = YDoc(clientId: 60);
      final mapA = docA.getMap('m');
      final mapB = docB.getMap('m');
      final arrA = docA.getArray('a');
      final arrB = docB.getArray('a');
      final undoA = YUndoManager(docA);

      mapA.set('a', 1);
      undoA.stopCapturing();
      arrA.push(['A']);
      undoA.stopCapturing();
      _sync(docA, docB);

      mapB.set('b', 2);
      arrB.unshift(['B']);
      _sync(docA, docB);

      // Undo Peer A's array push -> Peer B's 'B' stays.
      undoA.undo();
      _sync(docA, docB);
      expect(arrA.toArray(), ['B']);
      expect(arrB.toArray(), ['B']);

      // Undo Peer A's map set -> Peer B's 'b': 2 stays.
      undoA.undo();
      _sync(docA, docB);
      expect(mapA.toJson(), {'b': 2});
      expect(mapB.toJson(), {'b': 2});
    });

    test('scoped YUndoManager tracks only its configured scope', () {
      final doc = YDoc(clientId: 70);
      final tracked = doc.getText('tracked');
      final untracked = doc.getText('untracked');
      final undo = YUndoManager(doc, scope: [tracked]);

      tracked.insert(0, 'one');
      untracked.insert(0, 'keep');

      undo.undo();
      expect(tracked.text, '');
      expect(untracked.text, 'keep');
    });
  });

  group('YEvent deltas, keys, and observeDeep path propagation', () {
    test('YMap emits add, update, and delete key changes with oldValue', () {
      final doc = YDoc(clientId: 80);
      final map = doc.getMap('m');
      final events = <YEvent>[];
      map.observe(events.add);

      map.set('k', 'v1');
      map.set('k', 'v2');
      map.delete('k');

      expect(events, hasLength(3));
      expect(events[0].keysChanged, {'k'});
      expect(events[0].changes.keys['k'],
          const YKeyChange(action: 'add', oldValue: null));
      expect(events[1].changes.keys['k'],
          const YKeyChange(action: 'update', oldValue: 'v1'));
      expect(events[2].changes.keys['k'],
          const YKeyChange(action: 'delete', oldValue: 'v2'));
    });

    test('YArray and YText events carry accurate deltas', () {
      final doc = YDoc(clientId: 81);
      final arr = doc.getArray('a');
      final text = doc.getText('t');
      final arrEvents = <YEvent>[];
      final textEvents = <YEvent>[];
      arr.observe(arrEvents.add);
      text.observe(textEvents.add);

      arr.push(['a', 'b']);
      arr.insert(1, ['x']);
      arr.delete(2, 1);

      expect(arrEvents[0].delta, [
        {
          'insert': ['a', 'b']
        },
      ]);
      expect(arrEvents[1].delta, [
        {'retain': 1},
        {
          'insert': ['x']
        },
      ]);
      expect(arrEvents[2].delta, [
        {'retain': 2},
        {'delete': 1},
      ]);

      text.insert(0, 'hello');
      text.format(1, 3, {'bold': true});
      text.delete(4, 1);

      expect(textEvents[0].changes.delta, [
        {'insert': 'hello'},
      ]);
      expect(textEvents[1].changes.delta, [
        {'retain': 1},
        {
          'retain': 3,
          'attributes': {'bold': true},
        },
      ]);
      expect(textEvents[2].changes.delta, [
        {'retain': 4},
        {'delete': 1},
      ]);
    });

    test(
        'observeDeep propagates accurate paths through nested maps, arrays, and text embeds',
        () {
      final doc = YDoc(clientId: 82);
      final root = doc.getMap('root');
      final siblingRoot = doc.getMap('other');
      final nestedMap = YMap();
      final nestedArr = YArray();
      final nestedText = YText();
      final embeddedMap = YMap();

      root.set('nested', nestedMap);
      nestedMap.set('items', nestedArr);
      nestedArr.push(['pad', nestedText]);
      nestedText.insert(0, 'hi');
      nestedText.insertEmbed(2, embeddedMap);

      final rootPaths = <List<Object>>[];
      final nestedMapPaths = <List<Object>>[];
      final nestedArrPaths = <List<Object>>[];
      final textPaths = <List<Object>>[];
      var siblingCalls = 0;

      root.observeDeep((events) {
        for (final e in events) {
          rootPaths.add(e.path);
        }
      });
      nestedMap.observeDeep((events) {
        for (final e in events) {
          nestedMapPaths.add(e.path);
        }
      });
      nestedArr.observeDeep((events) {
        for (final e in events) {
          nestedArrPaths.add(e.path);
        }
      });
      nestedText.observeDeep((events) {
        for (final e in events) {
          textPaths.add(e.path);
        }
      });
      siblingRoot.observeDeep((_) => siblingCalls++);

      embeddedMap.set('label', 'deep');

      expect(rootPaths, [
        ['nested', 'items', 1, 2],
      ]);
      expect(nestedMapPaths, [
        ['items', 1, 2],
      ]);
      expect(nestedArrPaths, [
        [1, 2],
      ]);
      expect(textPaths, [
        [2],
      ]);
      expect(siblingCalls, 0);
    });

    test('snapshots capture and reconstruct formatted text with embeds', () {
      final doc = YDoc(clientId: 83, gc: false);
      final text = doc.getText('t');
      text.applyDelta([
        {'insert': 'v1 '},
        {
          'insert': {'badge': 'ok'},
          'attributes': {'bold': true},
        },
      ]);
      final snap1 = createSnapshot(doc);
      final update1 = encodeStateAsUpdate(doc);

      text.insert(4, ' v2');
      final snap2 = createSnapshot(doc);
      final update2 = encodeStateAsUpdate(doc);

      expect(
          equalSnapshots(snap1, decodeSnapshot(encodeSnapshot(snap1))), isTrue);
      expect(equalSnapshots(snap1, decodeSnapshotV2(encodeSnapshotV2(snap1))),
          isTrue);
      expect(snapshotContainsUpdateV1(snap1, update1), isTrue);
      expect(snapshotContainsUpdateV1(snap1, update2), isFalse);
      expect(snapshotContainsUpdateV1(snap2, update2), isTrue);

      final restored = createDocFromSnapshot(doc, snap1, clientId: 84);
      expect(restored.getText('t').toDelta(), [
        {'insert': 'v1 '},
        {
          'insert': {'badge': 'ok'},
          'attributes': {'bold': true},
        },
      ]);
    });
  });
}
