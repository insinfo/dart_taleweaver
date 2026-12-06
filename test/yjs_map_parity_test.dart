// Port of referencias/yjs-main/tests/y-map.tests.js.
//
// Yjs v14 `setAttr/getAttr/deleteAttr/clearAttrs/attrSize` map to the Dart
// [YMap] `set/get/delete/clear/size`.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/events.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

void main() {
  test('testIterators', () {
    final ymap = YDoc().getMap('');
    expect(ymap.values.toList(), isEmpty);
    expect(ymap.entries.toList(), isEmpty);
    expect(ymap.keys.toList(), isEmpty);
  });

  test('testNestedMapEvent', () {
    final ymap = YDoc().getMap('');
    final nested = ymap.set('nested', YMap()) as YMap;
    var called = 0;
    ymap.observeDeep((events) {
      called++;
      expect(events, hasLength(1));
      expect(identical(events.single.target, nested), isTrue);
      expect(events.single.path, ['nested']);
      expect(events.single.keys, {'k': const YKeyChange(action: 'add')});
    });
    nested.set('k', 'v');
    expect(called, 1);
  });

  test('testNestedMapEvent2', () {
    final yarr = YDoc().getArray('');
    final nested = YMap();
    yarr.insert(0, [nested]);
    var called = 0;
    yarr.observeDeep((events) {
      called++;
      expect(events, hasLength(1));
      expect(events.single.path, [0]);
      expect(events.single.keys, {'k': const YKeyChange(action: 'add')});
    });
    nested.set('k', 'v');
    expect(called, 1);
  });

  test('testMapHavingIterableAsConstructorParamTests', () {
    final r = init(users: 1);
    final m1 = YMap()
      ..set('number', 1)
      ..set('string', 'hello');
    r.map0.set('m1', m1);
    expect(m1.get('number'), 1);
    expect(m1.get('string'), 'hello');
    final m2 = YMap()
      ..set('object', {'x': 1})
      ..set('boolean', true);
    r.map0.set('m2', m2);
    expect((m2.get('object') as Map)['x'], 1);
    expect(m2.get('boolean'), isTrue);
    final m3 = YMap();
    for (final e in [...m1.entries, ...m2.entries]) {
      m3.set(e.key, e.value);
    }
    r.map0.set('m3', m3);
    expect(m3.get('number'), 1);
    expect(m3.get('string'), 'hello');
    expect((m3.get('object') as Map)['x'], 1);
    expect(m3.get('boolean'), isTrue);
  });

  test('testBasicMapTests', () {
    final r = init(users: 3);
    final map0 = r.map0, map1 = r.map1, map2 = r.map2;
    r.users[2].disconnect();
    map0.set('null', null);
    map0.set('number', 1);
    map0.set('string', 'hello Y');
    map0.set('object', {
      'key': {'key2': 'value'}
    });
    map0.set('y-map', YMap());
    map0.set('boolean1', true);
    map0.set('boolean0', false);
    final map = map0.get('y-map') as YMap;
    map.set('y-array', YArray());
    final array = map.get('y-array') as YArray;
    array.insert(0, [0]);
    array.insert(0, [-1]);

    void check(YMap m, {bool checkSize = true}) {
      expect(m.has('null'), isTrue);
      expect(m.get('null'), isNull);
      expect(m.get('number'), 1);
      expect(m.get('string'), 'hello Y');
      expect(m.get('boolean0'), isFalse);
      expect(m.get('boolean1'), isTrue);
      expect(m.get('object'), {
        'key': {'key2': 'value'}
      });
      expect(((m.get('y-map') as YMap).get('y-array') as YArray).get(0), -1);
      if (checkSize) expect(m.size, 7);
    }

    check(map0);
    r.users[2].connect();
    r.testConnector.flushAllMessages();
    check(map1);
    check(map2, checkSize: false);
    compare(r.users);
  });

  test('testGetAndSetOfMapProperty', () {
    final r = init(users: 2);
    r.map0.set('stuff', 'stuffy');
    // `undefined` has no Dart counterpart; the key is simply absent.
    r.map0.set('null', null);
    expect(r.map0.get('stuff'), 'stuffy');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      final u = user.map;
      expect(u.get('stuff'), 'stuffy');
      expect(u.has('undefined'), isFalse);
      expect(u.has('null'), isTrue);
      expect(u.get('null'), isNull);
    }
    compare(r.users);
  });

  test('testYmapSetsYmap', () {
    final r = init(users: 2);
    final map = r.map0.set('Map', YMap()) as YMap;
    expect(identical(r.map0.get('Map'), map), isTrue);
    map.set('one', 1);
    expect(map.get('one'), 1);
    compare(r.users);
  });

  test('testYmapSetsYarray', () {
    final r = init(users: 2);
    final array = r.map0.set('Array', YArray()) as YArray;
    expect(identical(array, r.map0.get('Array')), isTrue);
    array.insert(0, [1, 2, 3]);
    expect(r.map0.toJson(), {
      'Array': [1, 2, 3]
    });
    compare(r.users);
  });

  test('testGetAndSetOfMapPropertySyncs', () {
    final r = init(users: 2);
    r.map0.set('stuff', 'stuffy');
    expect(r.map0.get('stuff'), 'stuffy');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.get('stuff'), 'stuffy');
    }
    compare(r.users);
  });

  test('testGetAndSetOfMapPropertyWithConflict', () {
    final r = init(users: 3);
    r.map0.set('stuff', 'c0');
    r.map1.set('stuff', 'c1');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.get('stuff'), 'c1');
    }
    compare(r.users);
  });

  test('testSizeAndDeleteOfMapProperty', () {
    final r = init(users: 1);
    r.map0.set('stuff', 'c0');
    r.map0.set('otherstuff', 'c1');
    expect(r.map0.size, 2);
    r.map0.delete('stuff');
    expect(r.map0.size, 1);
    r.map0.delete('otherstuff');
    expect(r.map0.size, 0);
  });

  test('testGetAndSetAndDeleteOfMapProperty', () {
    final r = init(users: 3);
    r.map0.set('stuff', 'c0');
    r.map1.set('stuff', 'c1');
    r.map1.delete('stuff');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.has('stuff'), isFalse);
    }
    compare(r.users);
  });

  test('testSetAndClearOfMapProperties', () {
    final r = init(users: 1);
    r.map0.set('stuff', 'c0');
    r.map0.set('otherstuff', 'c1');
    r.map0.clear();
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.has('stuff'), isFalse);
      expect(user.map.has('otherstuff'), isFalse);
      expect(user.map.size, 0);
    }
    compare(r.users);
  });

  test('testSetAndClearOfMapPropertiesWithConflicts', () {
    final r = init(users: 4);
    r.map0.set('stuff', 'c0');
    r.map1.set('stuff', 'c1');
    r.map1.set('stuff', 'c2');
    r.map2.set('stuff', 'c3');
    r.testConnector.flushAllMessages();
    r.map0.set('otherstuff', 'c0');
    r.map1.set('otherstuff', 'c1');
    r.map2.set('otherstuff', 'c2');
    r.map3.set('otherstuff', 'c3');
    r.map3.clear();
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.has('stuff'), isFalse);
      expect(user.map.has('otherstuff'), isFalse);
      expect(user.map.size, 0);
    }
    compare(r.users);
  });

  test('testGetAndSetOfMapPropertyWithThreeConflicts', () {
    final r = init(users: 3);
    r.map0.set('stuff', 'c0');
    r.map1.set('stuff', 'c1');
    r.map1.set('stuff', 'c2');
    r.map2.set('stuff', 'c3');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.get('stuff'), 'c3');
    }
    compare(r.users);
  });

  test('testGetAndSetAndDeleteOfMapPropertyWithThreeConflicts', () {
    final r = init(users: 4);
    r.map0.set('stuff', 'c0');
    r.map1.set('stuff', 'c1');
    r.map1.set('stuff', 'c2');
    r.map2.set('stuff', 'c3');
    r.testConnector.flushAllMessages();
    r.map0.set('stuff', 'deleteme');
    r.map1.set('stuff', 'c1');
    r.map2.set('stuff', 'c2');
    r.map3.set('stuff', 'c3');
    r.map3.delete('stuff');
    r.testConnector.flushAllMessages();
    for (final user in r.users) {
      expect(user.map.has('stuff'), isFalse);
    }
    compare(r.users);
  });

  test('testThrowsAddAndUpdateAndDeleteEvents', () {
    final r = init(users: 2);
    YEvent? event;
    r.map0.observe((e) => event = e);
    r.map0.set('stuff', 4);
    expect(identical(event!.target, r.map0), isTrue);
    expect(event!.keysChanged, {'stuff'});
    r.map0.set('stuff', YArray());
    expect(identical(event!.target, r.map0), isTrue);
    expect(event!.keysChanged, {'stuff'});
    r.map0.set('stuff', 5);
    r.map0.delete('stuff');
    expect(event!.keysChanged, {'stuff'});
    expect(identical(event!.target, r.map0), isTrue);
    compare(r.users);
  });

  test('testThrowsDeleteEventsOnClear', () {
    final r = init(users: 2);
    YEvent? event;
    r.map0.observe((e) => event = e);
    r.map0.set('stuff', 4);
    r.map0.set('otherstuff', YArray());
    r.map0.clear();
    expect(event!.keysChanged, {'stuff', 'otherstuff'});
    expect(identical(event!.target, r.map0), isTrue);
    compare(r.users);
  });

  test('testChangeEvent', () {
    final r = init(users: 2);
    final map0 = r.map0;
    Map<String, YKeyChange> changes = {};
    map0.observe((e) => changes = e.keys);
    map0.set('a', 1);
    expect(changes['a']?.action, 'add');
    expect(map0.get('a'), 1);
    map0.set('a', 2);
    expect(changes['a'], const YKeyChange(action: 'update', oldValue: 1));
    r.users[0].doc.transact(() {
      map0.set('a', 3);
      map0.set('a', 4);
    });
    expect(changes['a'], const YKeyChange(action: 'update', oldValue: 2));
    expect(map0.get('a'), 4);
    r.users[0].doc.transact(() {
      map0.set('b', 1);
      map0.set('b', 2);
    });
    expect(changes['b'], const YKeyChange(action: 'add'));
    expect(map0.get('b'), 2);
    r.users[0].doc.transact(() {
      map0.set('c', 1);
      map0.delete('c');
    });
    expect(changes, isEmpty);
    r.users[0].doc.transact(() {
      map0.set('d', 1);
      map0.set('d', 2);
    });
    expect(changes['d'], const YKeyChange(action: 'add'));
    expect(map0.get('d'), 2);
    compare(r.users);
  });

  test('testYmapEventExceptionsShouldCompleteTransaction', () {
    final doc = YDoc();
    final map = doc.getMap('map');
    var updateCalled = false;
    var throwingObserverCalled = false;
    var throwingDeepObserverCalled = false;
    doc.onUpdate((_, __) => updateCalled = true);
    map.observe((_) {
      throwingObserverCalled = true;
      throw StateError('Failure');
    });
    map.observeDeep((_) {
      throwingDeepObserverCalled = true;
      throw StateError('Failure');
    });
    expect(() => map.set('y', '2'), throwsStateError);
    expect(updateCalled, isTrue);
    expect(throwingObserverCalled, isTrue);
    expect(throwingDeepObserverCalled, isTrue);

    updateCalled = false;
    throwingObserverCalled = false;
    throwingDeepObserverCalled = false;
    expect(() => map.set('z', '3'), throwsStateError);
    expect(updateCalled, isTrue);
    expect(throwingObserverCalled, isTrue);
    expect(throwingDeepObserverCalled, isTrue);
    expect(map.get('z'), '3');
  });

  test('testYmapEventHasCorrectValueWhenSettingAPrimitive', () {
    final r = init(users: 3);
    YEvent? event;
    r.map0.observe((e) => event = e);
    r.map0.set('stuff', 2);
    final key = event!.keysChanged.single;
    expect((event!.target as YMap).get(key), 2);
    compare(r.users);
  });

  test('testYmapEventHasCorrectValueWhenSettingAPrimitiveFromOtherUser', () {
    final r = init(users: 3);
    YEvent? event;
    r.map0.observe((e) => event = e);
    r.map1.set('stuff', 2);
    r.testConnector.flushAllMessages();
    final key = event!.keysChanged.single;
    expect((event!.target as YMap).get(key), 2);
    compare(r.users);
  });

  group('random', () {
    final mapTransactions = <RandomMod>[
      (user, gen) {
        final key = gen.oneOf(['one', 'two']);
        user.map.set(key, gen.utf16String());
      },
      (user, gen) {
        final key = gen.oneOf(['one', 'two']);
        if (gen.boolean()) {
          final type = YArray();
          user.map.set(key, type);
          type.insert(0, [1, 2, 3, 4]);
        } else {
          final type = YMap();
          user.map.set(key, type);
          type.set('deepkey', 'deepvalue');
        }
      },
      (user, gen) {
        user.map.delete(gen.oneOf(['one', 'two']));
      },
    ];
    // TS counts; testRepeatGeneratingYmapTests10 runs 3 iterations in TS.
    // 5000/10000/100000 only run in TS production mode: reduced here.
    const counts = {
      10: 3, 40: 40, 42: 42, 43: 43, 44: 44, 45: 45, 46: 46, 300: 300, //
      400: 400, 500: 500, 600: 600, 1000: 1000, 1800: 1800, 5000: 600,
      10000: 600, 100000: 600,
    };
    for (final entry in counts.entries) {
      test('testRepeatGeneratingYmapTests${entry.key}', () {
        applyRandomTests(mapTransactions, entry.value, seed: entry.key);
      });
    }
  });

  test('testMapEventError', () {
    final doc = YDoc();
    final ymap = doc.getMap('');
    YEvent? event;
    ymap.observe((e) {
      event = e;
    });
    // no change happened, so the observer never fired: reading the event
    // fails (twice), like `event.keys` on `null` in JS
    expect(() => event!.keys, throwsA(isA<TypeError>()));
    expect(() => event!.keys, throwsA(isA<TypeError>()));
  });

  test('testAttributedContent', () {
    final ydoc = YDoc(); // the Dart port never garbage-collects (gc: false)
    final ymap = ydoc.getMap('');
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) {
      renderer = YAttributionsRenderer(createContentMap<dynamic>(
          createIdMapFromIdSet<dynamic>(tr.insertSet, []),
          createIdMapFromIdSet<dynamic>(tr.deleteSet, [])));
    });
    // initial value
    ymap.set('test', 42);
    expect(ymap.toDelta(renderer: renderer), {
      'test': {
        'type': 'insert',
        'value': 42,
        'attribution': {'insert': []}
      }
    });
    // overwrite value
    ymap.set('test', 'fourtytwo');
    expect(ymap.toDelta(renderer: renderer), {
      'test': {
        'type': 'insert',
        'value': 'fourtytwo',
        'attribution': {'insert': []}
      }
    });
    // delete value: an attribute deleted under attribution is still
    // observable in the rendered state with its prior value and a `delete`
    // attribution marker
    ymap.delete('test');
    expect(ymap.toDelta(renderer: renderer), {
      'test': {
        'type': 'insert',
        'value': 'fourtytwo',
        'attribution': {'delete': []}
      }
    });
    // without a renderer a deleted attribute is simply omitted
    expect(ymap.toDelta(), isEmpty);
  });
}
