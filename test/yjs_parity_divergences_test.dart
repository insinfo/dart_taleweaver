// Regression tests for behaviours where the Dart port used to diverge from
// Yjs: update events of delete-only transactions, the local view of deleted
// shared types and the ContentJSON (ref 2) round-trip.
import 'package:taleweaver/src/yjs/collaboration.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/events.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

void main() {
  group('update events', () {
    test('fire for delete-only transactions (update, updateV2)', () {
      final doc = YDoc(clientId: 1);
      final text = doc.getText('t');
      text.insert(0, 'abc');
      final structs = <List<YStruct>>[];
      final v1 = <List<int>>[];
      final v2 = <List<int>>[];
      final origins = <Object?>[];
      doc.onUpdate((s, origin) => structs.add(s));
      doc.onUpdateV1((update, origin, tr) {
        v1.add(update);
        origins.add(origin);
        expect(tr.deleteSet.covers(1, 1, 1), isTrue);
      });
      doc.onUpdateV2((update, _, __) => v2.add(update));

      doc.transact(() => text.delete(1, 1), origin: 'local');

      expect(structs, hasLength(1));
      expect(structs.single, isEmpty);
      expect(origins, ['local']);
      // Yjs `writeUpdateMessageFromTransaction`: no structs, delete set
      // {client 1: [clock 1, len 1]}.
      expect(v1.single, [0, 1, 1, 1, 1, 1]);
      expect(v2, hasLength(1));
      final decoded = YStructUpdateCodec.decodeV2(v2.single);
      expect(decoded.structs, isEmpty);
      expect(decoded.deleteSet.covers(1, 1, 1), isTrue);
    });

    test('fire for remote delete-only updates with the remote origin', () {
      final a = YDoc(clientId: 1);
      final b = YDoc(clientId: 2);
      a.getArray('a').push([1, 2, 3]);
      b.getArray('a');
      applyUpdate(b, encodeStateAsUpdate(a));
      final received = <(List<int>, Object?)>[];
      b.onUpdateV1((update, origin, _) => received.add((update, origin)));
      final updates = <List<int>>[];
      a.onUpdateV1((update, _, __) => updates.add(update));
      a.getArray('a').delete(0, 2);
      applyUpdate(b, updates.single, 'peer');
      expect(b.getArray('a').toArray(), [3]);
      expect(received, hasLength(1));
      expect(received.single.$1, updates.single);
      expect(received.single.$2, 'peer');
      // Applying the same update again changes nothing: no event.
      applyUpdate(b, updates.single, 'peer');
      expect(received, hasLength(1));
    });

    test('carry the structs integrated by remote transactions', () {
      final a = YDoc(clientId: 1);
      final b = YDoc(clientId: 2);
      b.getText('t');
      final structs = <List<YStruct>>[];
      b.onUpdate((s, _) => structs.add(s));
      a.getText('t').insert(0, 'hi');
      applyUpdate(b, encodeStateAsUpdate(a));
      expect(structs, hasLength(1));
      expect(structs.single.single.id, YId(1, 0));
    });

    test('transaction update equals the Yjs struct diff + delete set', () {
      final doc = YDoc(clientId: 7);
      final arr = doc.getArray('a');
      arr.push(['x', 'y', 'z']);
      final updates = <List<int>>[];
      doc.onUpdateV1((update, _, __) => updates.add(update));
      final before = doc.store.stateVector;
      doc.transact(() {
        arr.delete(0, 1);
        arr.push(['w']);
      });
      final structs =
          YStructUpdateCodec.decode(encodeStateAsUpdate(doc, before)).structs;
      expect(
          updates.single,
          YStructUpdateCodec.encode(YStructUpdate(
              structs: structs, deleteSet: YIdSet()..add(7, 0, 1))));
    });

    test('YDocProvider forwards delete-only transactions', () {
      final hub = InMemoryYDocHub();
      final left = YDoc(clientId: 11);
      final right = YDoc(clientId: 12);
      late YDocProvider leftProvider;
      late YDocProvider rightProvider;
      leftProvider = YDocProvider(
          doc: left,
          send: (u) => hub.broadcast(leftProvider, u),
          origin: 'left');
      rightProvider = YDocProvider(
          doc: right,
          send: (u) => hub.broadcast(rightProvider, u),
          origin: 'right');
      hub.connect(leftProvider);
      hub.connect(rightProvider);
      left.getText('t').insert(0, 'hello');
      expect(right.getText('t').text, 'hello');
      left.getText('t').delete(0, 2);
      expect(right.getText('t').text, 'llo');
      right.getText('t').delete(2, 1);
      expect(left.getText('t').text, 'll');
      leftProvider.dispose();
      rightProvider.dispose();
    });
  });

  group('deleted shared types', () {
    test('read as empty locally, like Yjs and like remote peers', () {
      final doc = YDoc(clientId: 1);
      final remote = YDoc(clientId: 2);
      remote.getArray('a');
      final arr = doc.getArray('a');
      final map = YMap()..set('x', 1);
      final text = YText()..insert(0, 'hello');
      final list = YArray()..push([1, 2, 3]);
      arr.push([map, text, list]);
      applyUpdate(remote, encodeStateAsUpdate(doc));
      final remoteTypes = remote.getArray('a').toArray();

      arr.delete(0, 3);
      expect(map.toJson(), isEmpty);
      expect(map.size, 0);
      expect(text.toString(), '');
      expect(text.length, 0);
      expect(text.toDelta(), isEmpty);
      expect(list.toJson(), isEmpty);
      expect(list.length, 0);
      expect([map, text, list].every((t) => t.isDeleted), isTrue);

      applyUpdate(remote, encodeStateAsUpdate(doc));
      expect((remoteTypes[0] as YMap).toJson(), isEmpty);
      expect((remoteTypes[1] as YText).toString(), '');
      expect((remoteTypes[2] as YArray).toJson(), isEmpty);
    });

    test('nested types inside a deleted type are emptied too', () {
      final doc = YDoc(clientId: 1);
      final root = doc.getMap('m');
      final outer = YMap();
      final inner = YText()..insert(0, 'deep');
      outer.set('inner', inner);
      root.set('outer', outer);
      root.delete('outer');
      expect(outer.toJson(), isEmpty);
      expect(inner.toString(), '');
      expect(inner.isDeleted, isTrue);
    });

    test('an overwritten map value type is emptied', () {
      final doc = YDoc(clientId: 1);
      final root = doc.getMap('m');
      final sub = YMap()..set('x', 42);
      root.set('a', sub);
      root.set('a', 1);
      expect(sub.toJson(), isEmpty);
      expect(root.toJson(), {'a': 1});
    });

    test('emit no events on the deleted type itself', () {
      final doc = YDoc(clientId: 1);
      final arr = doc.getArray('a');
      final map = YMap()..set('x', 1);
      arr.push([map]);
      final mapEvents = <YEvent>[];
      final arrayEvents = <YEvent>[];
      final deepEvents = <List<YEvent>>[];
      map.observe(mapEvents.add);
      arr.observe(arrayEvents.add);
      arr.observeDeep(deepEvents.add);
      arr.delete(0);
      expect(mapEvents, isEmpty);
      expect(arrayEvents, hasLength(1));
      expect(deepEvents.single.map((e) => e.target), [arr]);
    });
  });

  group('ContentJSON (ref 2)', () {
    // Hand-written Yjs V1 update: client 1, clock 0, ContentJSON with
    // parent "r" and the elements 1, "a", {"k":null}, undefined.
    final v1 = <int>[
      1, 1, 1, 0, 2, 1, 1, 0x72, //
      4,
      1, 0x31, // 1
      3, 0x22, 0x61, 0x22, // "a"
      10, ...'{"k":null}'.codeUnits,
      9, ...'undefined'.codeUnits,
      0,
    ];

    test('round-trips byte for byte through a document (V1)', () {
      final doc = YDoc(clientId: 5);
      final arr = doc.getArray('r');
      applyUpdate(doc, v1);
      expect(arr.toArray(), [
        1,
        'a',
        {'k': null},
        null
      ]);
      expect(encodeStateAsUpdate(doc), v1);
      expect(mergeUpdates([v1]), v1);
      final item = YStructUpdateCodec.decode(v1).structs.single as YItem;
      expect(item.content, isA<YJsonContent>());
      expect((item.content as YJsonContent).encoded,
          ['1', '"a"', '{"k":null}', 'undefined']);
    });

    test('is written as ref 2 through the V2 string channel', () {
      final doc = YDoc(clientId: 5);
      doc.getArray('r');
      // Yjs V2 for ContentJSON ['"a"'] under root "r" (client 1).
      final v2 = <int>[
        0, // feature flag
        0, // keyClock
        1, 1, // client
        0, // leftClock
        0, // rightClock
        1, 2, // info: ref 2
        7, 4, 0x72, 0x22, 0x61, 0x22, 1, 3, // strings "r" + '"a"'
        1, 1, // parentInfo
        0, // typeRef
        1, 1, // length
        1, 1, 0, // rest: 1 client, 1 struct, clock 0
        0, // delete set
      ];
      applyUpdateV2(doc, v2);
      expect(doc.getArray('r').toArray(), ['a']);
      expect(encodeStateAsUpdateV2(doc), v2);
      expect(encodeStateAsUpdate(doc),
          [1, 1, 1, 0, 2, 1, 1, 0x72, 1, 3, 0x22, 0x61, 0x22, 0]);
      expect(mergeUpdatesV2([v2]), v2);
    });

    test('stays ContentJSON when sliced by a state-vector diff', () {
      final doc = YDoc(clientId: 5);
      doc.getArray('r');
      applyUpdate(doc, v1);
      final diff = encodeStateAsUpdate(doc, YStateVector({1: 2}));
      final item = YStructUpdateCodec.decode(diff).structs.single as YItem;
      expect(item.id, YId(1, 2));
      expect(
          (item.content as YJsonContent).encoded, ['{"k":null}', 'undefined']);
      expect(diff[4] & 0x1f, 2);
    });
  });
}
