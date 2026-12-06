// Port of referencias/yjs-main/tests/y-array.tests.js.
//
// Yjs v14 uses a single `Y.Type` with attrs + children; here the children
// view maps to [YArray] and the attrs view to [YMap].
import 'dart:math' as math;

import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/events.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

void main() {
  test('testBasicUpdate', () {
    final doc1 = YDoc();
    final doc2 = YDoc();
    doc1.getArray('array').insert(0, ['hi']);
    applyUpdate(doc2, encodeStateAsUpdate(doc1));
    expect(doc2.getArray('array').toArray(), ['hi']);
  });

  test('testSlice', () {
    final arr = YDoc().getArray('array');
    arr.insert(0, [1, 2, 3]);
    expect(arr.slice(0), [1, 2, 3]);
    expect(arr.slice(1), [2, 3]);
    expect(arr.slice(0, -1), [1, 2]);
    arr.insert(0, [0]);
    expect(arr.slice(0), [0, 1, 2, 3]);
    expect(arr.slice(0, 2), [0, 1]);
  });

  test('testArrayFrom', () {
    final doc1 = YDoc();
    final db1 = doc1.getMap('root');
    final nested = YArray()..insert(0, [0, 1, 2]);
    db1.set('array', nested);
    expect(nested.toArray(), [0, 1, 2]);
    expect((db1.get('array') as YArray).toArray(), [0, 1, 2]);
  });

  test('testLengthIssue', () {
    final doc1 = YDoc();
    final arr = doc1.getArray('array');
    arr.push([0, 1, 2, 3]);
    arr.delete(0);
    arr.insert(0, [0]);
    expect(arr.length, arr.toArray().length);
    doc1.transact(() {
      arr.delete(1);
      expect(arr.length, arr.toArray().length);
      arr.insert(1, [1]);
      expect(arr.length, arr.toArray().length);
      arr.delete(2);
      expect(arr.length, arr.toArray().length);
      arr.insert(2, [2]);
      expect(arr.length, arr.toArray().length);
    });
    expect(arr.length, arr.toArray().length);
    arr.delete(1);
    expect(arr.length, arr.toArray().length);
    arr.insert(1, [1]);
    expect(arr.length, arr.toArray().length);
  });

  test('testLengthIssue2', () {
    final doc = YDoc();
    final next = doc.getArray('');
    doc.transact(() => next.insert(0, ['group2']));
    doc.transact(() => next.insert(1, ['rectangle3']));
    doc.transact(() {
      next.delete(0);
      next.insert(0, ['rectangle3']);
    });
    next.delete(1);
    doc.transact(() => next.insert(1, ['ellipse4']));
    doc.transact(() => next.insert(2, ['ellipse3']));
    doc.transact(() => next.insert(3, ['ellipse2']));
    doc.transact(() {
      doc.transact(() {
        expect(() => next.insert(5, ['rectangle2']), throwsA(anything));
        next.insert(4, ['rectangle2']);
      });
      doc.transact(() => next.delete(4));
    });
    expect(next.toArray(), ['rectangle3', 'ellipse4', 'ellipse3', 'ellipse2']);
  });

  test('testDeleteInsert', () {
    final r = init(users: 2);
    r.array0.delete(0, 0);
    expect(() => r.array0.delete(1, 1), throwsA(anything));
    r.array0.insert(0, ['A']);
    r.array0.delete(1, 0);
    compare(r.users);
  });

  test('testInsertThreeElementsTryRegetProperty', () {
    final r = init(users: 2);
    r.array0.insert(0, [1, true, false]);
    expect(r.array0.toJson(), [1, true, false]);
    r.testConnector.flushAllMessages();
    expect(r.array1.toJson(), [1, true, false]);
    compare(r.users);
  });

  test('testConcurrentInsertWithThreeConflicts', () {
    final r = init(users: 3);
    r.array0.insert(0, [0]);
    r.array1.insert(0, [1]);
    r.array2.insert(0, [2]);
    compare(r.users);
  });

  test('testConcurrentInsertDeleteWithThreeConflicts', () {
    final r = init(users: 3);
    r.array0.insert(0, ['x', 'y', 'z']);
    r.testConnector.flushAllMessages();
    r.array0.insert(1, [0]);
    r.array1.delete(0);
    r.array1.delete(1, 1);
    r.array2.insert(1, [2]);
    compare(r.users);
  });

  test('testInsertionsInLateSync', () {
    final r = init(users: 3);
    r.array0.insert(0, ['x', 'y']);
    r.testConnector.flushAllMessages();
    r.users[1].disconnect();
    r.users[2].disconnect();
    r.array0.insert(1, ['user0']);
    r.array1.insert(1, ['user1']);
    r.array2.insert(1, ['user2']);
    r.users[1].connect();
    r.users[2].connect();
    r.testConnector.flushAllMessages();
    compare(r.users);
  });

  test('testDisconnectReallyPreventsSendingMessages', () {
    final r = init(users: 3);
    r.array0.insert(0, ['x', 'y']);
    r.testConnector.flushAllMessages();
    r.users[1].disconnect();
    r.users[2].disconnect();
    r.array0.insert(1, ['user0']);
    r.array1.insert(1, ['user1']);
    expect(r.array0.toJson(), ['x', 'user0', 'y']);
    expect(r.array1.toJson(), ['x', 'user1', 'y']);
    r.users[1].connect();
    r.users[2].connect();
    compare(r.users);
  });

  test('testDeletionsInLateSync', () {
    final r = init(users: 2);
    r.array0.insert(0, ['x', 'y']);
    r.testConnector.flushAllMessages();
    r.users[1].disconnect();
    r.array1.delete(1, 1);
    r.array0.delete(0, 2);
    r.users[1].connect();
    compare(r.users);
  });

  test('testInsertThenMergeDeleteOnSync', () {
    final r = init(users: 2);
    r.array0.insert(0, ['x', 'y', 'z']);
    r.testConnector.flushAllMessages();
    r.users[0].disconnect();
    r.array1.delete(0, 3);
    r.users[0].connect();
    compare(r.users);
  });

  test('testInsertAndDeleteEvents', () {
    final r = init(users: 2);
    YEvent? event;
    r.array0.observe((e) => event = e);
    r.array0.insert(0, [0, 1, 2]);
    expect(event, isNotNull);
    event = null;
    r.array0.delete(0);
    expect(event, isNotNull);
    event = null;
    r.array0.delete(0, 2);
    expect(event, isNotNull);
    compare(r.users);
  });

  test('testNestedObserverEvents', () {
    final r = init(users: 2);
    final vals = <int>[];
    r.array0.observe((_) {
      if (r.array0.length == 1) {
        r.array0.insert(1, [1]);
        vals.add(0);
      } else {
        vals.add(1);
      }
    });
    r.array0.insert(0, [0]);
    expect(vals, [0, 1]);
    expect(r.array0.toArray(), [0, 1]);
    compare(r.users);
  });

  test('testInsertAndDeleteEventsForTypes', () {
    final r = init(users: 2);
    YEvent? event;
    r.array0.observe((e) => event = e);
    r.array0.insert(0, [YArray()]);
    expect(event, isNotNull);
    event = null;
    r.array0.delete(0);
    expect(event, isNotNull);
    compare(r.users);
  });

  test('testChangeEvent', () {
    final r = init(users: 2);
    List<Map<String, dynamic>>? d;
    r.array0.observe((e) => d = e.delta);
    final newArr = YArray();
    r.array0.insert(0, [newArr, 4, 'dtrn']);
    expect(d, hasLength(1));
    expect(d![0]['insert'], [newArr, 4, 'dtrn']);
    r.array0.delete(0, 2);
    expect(d, [
      {'delete': 2}
    ]);
    r.array0.insert(1, [0.1]);
    expect(d, [
      {'retain': 1},
      {
        'insert': [0.1]
      }
    ]);
    compare(r.users);
  });

  test('testInsertAndDeleteEventsForTypes2', () {
    final r = init(users: 2);
    final events = <YEvent>[];
    r.array0.observe(events.add);
    r.array0.insert(0, ['hi', YMap()]);
    expect(events, hasLength(1));
    r.array0.delete(1);
    expect(events, hasLength(2));
    compare(r.users);
  });

  test('testNewChildDoesNotEmitEventInTransaction', () {
    final r = init(users: 2);
    var fired = false;
    r.users[0].doc.transact(() {
      final newMap = YMap();
      newMap.observe((_) => fired = true);
      r.array0.insert(0, [newMap]);
      newMap.set('tst', 42);
    });
    expect(fired, isFalse);
  });

  test('testGarbageCollector', () {
    final r = init(users: 3);
    r.array0.insert(0, ['x', 'y', 'z']);
    r.testConnector.flushAllMessages();
    r.users[0].disconnect();
    r.array0.delete(0, 3);
    r.users[0].connect();
    r.testConnector.flushAllMessages();
    compare(r.users);
  });

  test('testEventTargetIsSetCorrectlyOnLocal', () {
    final r = init(users: 3);
    YEvent? event;
    r.array0.observe((e) => event = e);
    r.array0.insert(0, ['stuff']);
    expect(identical(event!.target, r.array0), isTrue);
    compare(r.users);
  });

  test('testEventTargetIsSetCorrectlyOnRemote', () {
    final r = init(users: 3);
    YEvent? event;
    r.array0.observe((e) => event = e);
    r.array1.insert(0, ['stuff']);
    r.testConnector.flushAllMessages();
    expect(identical(event!.target, r.array0), isTrue);
    compare(r.users);
  });

  test('testIteratingArrayContainingTypes', () {
    final y = YDoc();
    final arr = y.getArray('arr');
    const numItems = 10;
    for (var i = 0; i < numItems; i++) {
      final map = YMap()..set('value', i);
      arr.push([map]);
    }
    var cnt = 0;
    for (final item in arr.toArray()) {
      expect((item as YMap).get('value'), cnt++);
    }
    y.destroy();
  });

  group('random', () {
    var uniqueNumber = 0;
    final arrayTransactions = <RandomMod>[
      (user, gen) {
        final yarray = user.array;
        final n = uniqueNumber++;
        final len = gen.int32(1, 4);
        final content = List.filled(len, n);
        final pos = gen.int32(0, yarray.length);
        final oldContent = List<dynamic>.of(yarray.toArray());
        yarray.insert(pos, content);
        oldContent.insertAll(pos, content);
        expect(yarray.toArray(), oldContent);
      },
      (user, gen) {
        final yarray = user.array;
        final pos = gen.int32(0, yarray.length);
        yarray.insert(pos, [YArray()]);
        (yarray.get(pos) as YArray).insert(0, [1, 2, 3, 4]);
      },
      (user, gen) {
        final yarray = user.array;
        final pos = gen.int32(0, yarray.length);
        yarray.insert(pos, [YMap()]);
        final map = yarray.get(pos) as YMap;
        map.set('someprop', 42);
        map.set('someprop', 43);
        map.set('someprop', 44);
      },
      (user, gen) {
        final yarray = user.array;
        yarray.insert(gen.int32(0, yarray.length), [null]);
      },
      (user, gen) {
        final yarray = user.array;
        final length = yarray.length;
        if (length == 0) return;
        var somePos = gen.int32(0, length - 1);
        var delLength = gen.int32(1, math.min(2, length - somePos));
        if (gen.boolean()) {
          final type = yarray.get(somePos);
          if (type is YArray && type.length > 0) {
            somePos = gen.int32(0, type.length - 1);
            delLength = gen.int32(0, math.min(2, type.length - somePos));
            type.delete(somePos, delLength);
          }
        } else {
          final oldContent = List<dynamic>.of(yarray.toArray());
          yarray.delete(somePos, delLength);
          oldContent.removeRange(somePos, somePos + delLength);
          expect(yarray.toArray(), oldContent);
        }
      },
    ];
    // TS iteration counts; 3000/5000/30000 only run in TS production mode,
    // ported with a reduced count to stay fast.
    const counts = {
      6: 6, 40: 40, 42: 42, 43: 43, 44: 44, 45: 45, 46: 46, 300: 300, //
      400: 400, 500: 500, 600: 600, 1000: 1000, 1800: 1800, 3000: 600,
      5000: 600, 30000: 600,
    };
    for (final entry in counts.entries) {
      test('testRepeatGeneratingYarrayTests${entry.key}', () {
        applyRandomTests(arrayTransactions, entry.value, seed: entry.key);
      });
    }
  });

  test('testAttributedContent', () {
    final ydoc = YDoc(); // the Dart port never garbage-collects (gc: false)
    final yarray = ydoc.getArray('');
    yarray.insert(0, [1, 2]);
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) {
      renderer = YAttributionsRenderer(createContentMap<dynamic>(
          createIdMapFromIdSet<dynamic>(tr.insertSet, []),
          createIdMapFromIdSet<dynamic>(tr.deleteSet, [])));
    });
    // insert / delete
    ydoc.transact(() {
      yarray.delete(0, 1);
      yarray.insert(1, [42]);
    });
    final expectedContent = YDeltaBuilder()
      ..insert([1], null, {'delete': []})
      ..insert([2])
      ..insert([42], null, {'insert': []});
    final attributedContent = yarray.toDelta(renderer: renderer);
    expect(attributedContent, expectedContent.done());
  });

  registerNotPortable({
    'testFailsObjectManipulationInDevMode':
        'JS dev-mode Object.freeze of inserted values has no Dart equivalent',
  });
}
