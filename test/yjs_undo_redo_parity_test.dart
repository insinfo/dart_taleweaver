// Port of referencias/yjs-main/tests/undo-redo.tests.js.
//
// The v14 unified `Y.Type` is mapped to YMap (attrs), YArray (children) or
// YText (text children); `toDeltaDeep`/`toString` are compared through JSON
// or delta projections.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

YUndoManager undoManagerFor(List<YType> scope,
        {int captureTimeout = 500, Set<Object?>? trackedOrigins}) =>
    YUndoManager(scope.first.doc!,
        scope: scope,
        captureTimeout: captureTimeout,
        trackedOrigins: trackedOrigins);

/// `a.on('update', u => applyUpdate(b, u, a))` in both directions.
void linkDocs(YDoc a, YDoc b) {
  a.onUpdateV1((update, _, __) => applyUpdate(b, update, a));
  b.onUpdateV1((update, _, __) => applyUpdate(a, update, b));
}

/// `toDeltaDeep` projection for the YArray/YText trees used below.
dynamic deep(dynamic value) {
  if (value is YArray) return value.toArray().map(deep).toList();
  if (value is YMap) {
    return {for (final e in value.toJson().keys) e: deep(value.get(e))};
  }
  if (value is YText) {
    return [
      for (final op in value.toDelta())
        {
          ...op,
          if (op['insert'] is YType) 'insert': deep(op['insert']),
        }
    ];
  }
  return value;
}

void main() {
  test('testInconsistentFormat', () {
    void testYjsMerge(YDoc ydoc) {
      final content = ydoc.getText('text');
      content.format(0, 6, {'bold': null});
      content.format(6, 4, {'type': 'text'});
      expect(content.toDelta(), [
        {
          'insert': 'Merge Test',
          'attributes': {'type': 'text'}
        },
        {
          'insert': ' After',
          'attributes': {'type': 'text', 'italic': true}
        },
      ]);
    }

    YDoc initializeYDoc() {
      final yDoc = YDoc();
      final content = yDoc.getText('text');
      content.insert(0, ' After', {'type': 'text', 'italic': true});
      content.insert(0, 'Test', {'type': 'text'});
      content.insert(0, 'Merge ', {'type': 'text', 'bold': true});
      return yDoc;
    }

    testYjsMerge(initializeYDoc());
    final initial = initializeYDoc();
    final yDoc = YDoc();
    yDoc.getText('text');
    applyUpdate(yDoc, encodeStateAsUpdate(initial));
    testYjsMerge(yDoc);
  });

  test('testInfiniteCaptureTimeout', () {
    final r = init(users: 3);
    final undoManager = undoManagerFor([r.array0], captureTimeout: 1 << 52);
    r.array0.push([1, 2, 3]);
    undoManager.stopCapturing();
    r.array0.push([4, 5, 6]);
    undoManager.undo();
    expect(r.array0.toArray(), [1, 2, 3]);
  });

  test('testUndoText', () {
    final r = init(users: 3);
    final text0 = r.text0, text1 = r.text1;
    final undoManager = undoManagerFor([text0]);

    // items that are added & deleted in the same transaction won't be undo
    text0.insert(0, 'test');
    text0.delete(0, 4);
    undoManager.undo();
    expect(text0.toString(), '');

    // follow redone items
    text0.insert(0, 'a');
    undoManager.stopCapturing();
    text0.delete(0, 1);
    undoManager.stopCapturing();
    undoManager.undo();
    expect(text0.toString(), 'a');
    undoManager.undo();
    expect(text0.toString(), '');

    text0.insert(0, 'abc');
    text1.insert(0, 'xyz');
    r.testConnector.syncAll();
    undoManager.undo();
    expect(text0.toString(), 'xyz');
    undoManager.redo();
    expect(text0.toString(), 'abcxyz');
    r.testConnector.syncAll();
    text1.delete(0, 1);
    r.testConnector.syncAll();
    undoManager.undo();
    expect(text0.toString(), 'xyz');
    undoManager.redo();
    expect(text0.toString(), 'bcxyz');
    // test marks
    text0.format(1, 3, {'bold': true});
    final bold = [
      {'insert': 'b'},
      {
        'insert': 'cxy',
        'attributes': {'bold': true}
      },
      {'insert': 'z'},
    ];
    expect(text0.toDelta(), bold);
    undoManager.undo();
    expect(text0.toDelta(), [
      {'insert': 'bcxyz'}
    ]);
    undoManager.redo();
    expect(text0.toDelta(), bold);
  });

  test('testEmptyTypeScope', () {
    // `um.addToScope(yarray)` maps to growing the scope list.
    final ydoc = YDoc();
    final scope = <YType>[];
    final um = YUndoManager(ydoc, scope: scope);
    final yarray = ydoc.getArray('');
    scope.add(yarray);
    yarray.insert(0, [1]);
    um.undo();
    expect(yarray.length, 0);
  });

  test('testRejectUpdateExample', () {
    final tmpydoc1 = YDoc();
    tmpydoc1.getArray('restricted').insert(0, [1]);
    tmpydoc1.getArray('public').insert(0, [1]);
    final update1 = encodeStateAsUpdate(tmpydoc1);
    final tmpydoc2 = YDoc();
    tmpydoc2.getArray('public').insert(0, [2]);
    final update2 = encodeStateAsUpdate(tmpydoc2);

    final ydoc = YDoc();
    final restrictedType = ydoc.getArray('restricted');
    ydoc.getArray('public');

    void updateHandler(List<int> update) {
      final um = YUndoManager(ydoc,
          scope: [restrictedType], trackedOrigins: {'remote change'});
      // No pending structs/deletes are involved in this scenario, so the
      // Yjs pendingDs/pendingStructs bookkeeping is not needed.
      try {
        applyUpdate(ydoc, update, 'remote change');
      } finally {
        while (um.undoStack.isNotEmpty) {
          um.undo();
        }
        um.dispose();
      }
    }

    updateHandler(update1);
    updateHandler(update2);
    expect(restrictedType.length, 0);
    expect(ydoc.getArray('public').length, 2);
  });

  test('testGlobalScope', () {
    final ydoc = YDoc();
    final um = YUndoManager(ydoc);
    final yarray = ydoc.getArray('');
    yarray.insert(0, [1]);
    um.undo();
    expect(yarray.length, 0);
  });

  test('testDoubleUndo', () {
    final doc = YDoc();
    final text = doc.getText('');
    text.insert(0, '1221');
    final manager = undoManagerFor([text]);
    text.insert(2, '3');
    text.insert(3, '3');
    manager.undo();
    manager.undo();
    text.insert(2, '3');
    expect(text.toString(), '12321');
  });

  test('testUndoMap', () {
    final r = init(users: 2);
    final map0 = r.map0, map1 = r.map1;
    map0.set('a', 0);
    final undoManager = undoManagerFor([map0]);
    map0.set('a', 1);
    undoManager.undo();
    expect(map0.get('a'), 0);
    undoManager.redo();
    expect(map0.get('a'), 1);
    // testing sub-types and if it can restore a whole type
    final subType = YMap();
    map0.set('a', subType);
    subType.set('x', 42);
    expect(map0.toJson(), {
      'a': {'x': 42}
    });
    undoManager.undo();
    expect(map0.get('a'), 1);
    undoManager.redo();
    expect(map0.toJson(), {
      'a': {'x': 42}
    });
    r.testConnector.syncAll();
    // if content is overwritten by another user, undo operations should be
    // skipped
    map1.set('a', 44);
    r.testConnector.syncAll();
    undoManager.undo();
    expect(map0.get('a'), 44);
    undoManager.redo();
    expect(map0.get('a'), 44);

    // test setting value multiple times
    map0.set('b', 'initial');
    undoManager.stopCapturing();
    map0.set('b', 'val1');
    map0.set('b', 'val2');
    undoManager.stopCapturing();
    undoManager.undo();
    expect(map0.get('b'), 'initial');
  });

  test('testUndoEmbeddedTypeAttribute', () {
    final r = init(users: 2);
    final text0 = r.text0, text1 = r.text1;
    // The v14 button also has text children ('Click me'); a YMap embed only
    // carries the attributes, which is what the regression is about.
    final button = YMap()
      ..set('type', 'button')
      ..set('test', true);
    text0.insertEmbed(0, button);
    r.testConnector.syncAll();

    final undoManager = undoManagerFor([text0]);
    undoManager.stopCapturing();
    button.set('type', 'paragraph');
    text0.delete(0, 1);
    undoManager.undo();

    const expected = {'type': 'button', 'test': true};
    expect((text0.toDelta()[0]['insert'] as YMap).toJson(), expected);
    r.testConnector.syncAll();
    expect((text1.toDelta()[0]['insert'] as YMap).toJson(), expected);
  });

  test('testUndoArray', () {
    final r = init(users: 3);
    final array0 = r.array0, array1 = r.array1;
    final undoManager = undoManagerFor([array0]);
    array0.insert(0, [1, 2, 3]);
    array1.insert(0, [4, 5, 6]);
    r.testConnector.syncAll();
    expect(array0.toArray(), [1, 2, 3, 4, 5, 6]);
    undoManager.undo();
    expect(array0.toArray(), [4, 5, 6]);
    undoManager.redo();
    expect(array0.toArray(), [1, 2, 3, 4, 5, 6]);
    r.testConnector.syncAll();
    array1.delete(0, 1); // user1 deletes [1]
    r.testConnector.syncAll();
    undoManager.undo();
    expect(array0.toArray(), [4, 5, 6]);
    undoManager.redo();
    expect(array0.toArray(), [2, 3, 4, 5, 6]);
    array0.delete(0, 5);
    // test nested structure
    final ymap = YMap();
    array0.insert(0, [ymap]);
    expect(array0.toJson(), [{}]);
    undoManager.stopCapturing();
    ymap.set('a', 1);
    expect(array0.toJson(), [
      {'a': 1}
    ]);
    undoManager.undo();
    expect(array0.toJson(), [{}]);
    undoManager.undo();
    expect(array0.toJson(), [2, 3, 4, 5, 6]);
    undoManager.redo();
    expect(array0.toJson(), [{}]);
    undoManager.redo();
    expect(array0.toJson(), [
      {'a': 1}
    ]);
    r.testConnector.syncAll();
    (array1.get(0) as YMap).set('b', 2);
    r.testConnector.syncAll();
    expect(array0.toJson(), [
      {'a': 1, 'b': 2}
    ]);
    undoManager.undo();
    expect(array0.toJson(), [
      {'b': 2}
    ]);
    undoManager.undo();
    expect(array0.toJson(), [2, 3, 4, 5, 6]);
    undoManager.redo();
    expect(array0.toJson(), [
      {'b': 2}
    ]);
    undoManager.redo();
    expect(array0.toJson(), [
      {'a': 1, 'b': 2}
    ]);
  });

  test('testUndoXml', () {
    // xml0 -> YArray; element 'p' -> YArray child holding a YText.
    final r = init(users: 3);
    final xml0 = r.array0;
    final undoManager = undoManagerFor([xml0]);
    final child = YArray();
    xml0.insert(0, [child]);
    final textchild = YText()..insert(0, 'content');
    child.insert(0, [textchild]);
    undoManager.stopCapturing();
    textchild.format(3, 4, {'bold': true});
    final v1 = [
      [
        [
          {'insert': 'con'},
          {
            'insert': 'tent',
            'attributes': {'bold': true}
          },
        ]
      ]
    ];
    final v2 = [
      [
        [
          {'insert': 'content'}
        ]
      ]
    ];
    expect(deep(xml0), v1);
    undoManager.undo();
    expect(deep(xml0), v2);
    undoManager.redo();
    expect(deep(xml0), v1);
    xml0.delete(0, 1);
    expect(deep(xml0), isEmpty);
    undoManager.undo();
    expect(deep(xml0), v1);
  });

  test('testUndoEvents', () {
    final r = init(users: 3);
    final text0 = r.text0;
    final undoManager = undoManagerFor([text0]);
    var counter = 0;
    Object? receivedMetadata = -1;
    undoManager.onStackItemAdded((event, _) {
      expect(event.type, anyOf('undo', 'redo'));
      expect(event.changedParentTypes.containsKey(text0), isTrue);
      event.stackItem.meta['test'] = counter++;
    });
    undoManager.onStackItemPopped((event, _) {
      expect(event.type, anyOf('undo', 'redo'));
      expect(event.changedParentTypes.containsKey(text0), isTrue);
      receivedMetadata = event.stackItem.meta['test'];
    });
    text0.insert(0, 'abc');
    undoManager.undo();
    expect(receivedMetadata, 0);
    undoManager.redo();
    expect(receivedMetadata, 1);
  });

  test('testTrackClass', () {
    final r = init(users: 3);
    final text0 = r.text0;
    // only track origins that are numbers (`new Set([Number])`)
    final undoManager = undoManagerFor([text0], trackedOrigins: {int});
    r.users[0].doc.transact(() {
      text0.insert(0, 'abc');
    }, origin: 42);
    expect(text0.toString(), 'abc');
    undoManager.undo();
    expect(text0.toString(), '');
  });

  test('testTypeScope', () {
    final r = init(users: 3);
    final text0 = YText();
    final text1 = YText();
    r.array0.insert(0, [text0, text1]);
    final undoManager = undoManagerFor([text0]);
    final undoManagerBoth = undoManagerFor([text0, text1]);
    text1.insert(0, 'abc');
    expect(undoManager.undoStack, isEmpty);
    expect(undoManagerBoth.undoStack, hasLength(1));
    expect(text1.toString(), 'abc');
    undoManager.undo();
    expect(text1.toString(), 'abc');
    undoManagerBoth.undo();
    expect(text1.toString(), '');
  });

  test('testUndoInEmbed', () {
    final r = init(users: 3);
    final text0 = r.text0;
    final undoManager = undoManagerFor([text0]);
    final nestedText = YText()..insert(0, 'initial text');
    undoManager.stopCapturing();
    text0.insertEmbed(0, nestedText, {'bold': true});
    expect(nestedText.toString(), 'initial text');
    undoManager.stopCapturing();
    nestedText.delete(0, nestedText.length);
    nestedText.insert(0, 'other text');
    expect(nestedText.toString(), 'other text');
    undoManager.undo();
    expect(nestedText.toString(), 'initial text');
    undoManager.undo();
    expect(text0.length, 0);
  });

  test('testUndoDeleteFilter', () {
    final array0 = init(users: 3).array0;
    final doc = array0.doc!;
    final undoManager = YUndoManager(doc,
        scope: [array0],
        // `!(item instanceof Item) || (item.content instanceof ContentType &&
        // item.content.type._map.size === 0)`: every Dart struct passed to
        // the filter is an item.
        deleteFilter: (item) =>
            item.content is YTypeContent &&
            (doc.typeForItemId(item.id) as YMap).size == 0);
    final map0 = YMap()..set('hi', 1);
    final map1 = YMap();
    array0.insert(0, [map0, map1]);
    undoManager.undo();
    expect(array0.length, 1);
    expect((array0.get(0) as YMap).keys.toList(), hasLength(1));
  });

  test('testUndoUntilChangePerformed', () {
    final doc = YDoc();
    final doc2 = YDoc();
    doc2.getArray('array');
    linkDocs(doc, doc2);

    final yArray = doc.getArray('array');
    final yArray2 = doc2.getArray('array');
    final yMap = YMap()..set('hello', 'world');
    yArray.push([yMap]);
    final yMap2 = YMap()..set('key', 'value');
    yArray.push([yMap2]);

    final undoManager =
        YUndoManager(doc, scope: [yArray], trackedOrigins: {doc.clientId});
    final undoManager2 = YUndoManager(doc2,
        scope: [doc2.getArray('array')], trackedOrigins: {doc2.clientId});

    doc.transact(() => yMap2.set('key', 'value modified'),
        origin: doc.clientId);
    undoManager.stopCapturing();
    doc.transact(() => yMap.set('hello', 'world modified'),
        origin: doc.clientId);
    doc2.transact(() => yArray2.delete(0), origin: doc2.clientId);
    undoManager2.undo();
    undoManager.undo();
    expect(yMap2.get('key'), 'value');
  });

  test('testUndoNestedUndoIssue', () {
    final doc = YDoc();
    final design = doc.getMap('');
    final undoManager = undoManagerFor([design], captureTimeout: 0);

    final text = YMap();
    final blocks1 = YArray();
    final blocks1block = YMap();
    doc.transact(() {
      blocks1block.set('text', 'Type Something');
      blocks1.push([blocks1block]);
      text.set('blocks', blocks1block);
      design.set('text', text);
    });

    final blocks2 = YArray();
    final blocks2block = YMap();
    doc.transact(() {
      blocks2block.set('text', 'Something');
      blocks2.push([blocks2block]);
      text.set('blocks', blocks2block);
    });

    final blocks3 = YArray();
    final blocks3block = YMap();
    doc.transact(() {
      blocks3block.set('text', 'Something Else');
      blocks3.push([blocks3block]);
      text.set('blocks', blocks3block);
    });

    Map<String, dynamic> state(String value) => {
          'text': {
            'blocks': {'text': value}
          }
        };
    expect(design.toJson(), state('Something Else'));
    undoManager.undo();
    expect(design.toJson(), state('Something'));
    undoManager.undo();
    expect(design.toJson(), state('Type Something'));
    undoManager.undo();
    expect(design.toJson(), isEmpty);
    undoManager.redo();
    expect(design.toJson(), state('Type Something'));
    undoManager.redo();
    expect(design.toJson(), state('Something'));
    undoManager.redo();
    expect(design.toJson(), state('Something Else'));
  });

  test('testConsecutiveRedoBug', () {
    final doc = YDoc();
    final yRoot = doc.getMap('');
    final undoMgr = undoManagerFor([yRoot]);

    var yPoint = YMap()
      ..set('x', 0)
      ..set('y', 0);
    yRoot.set('a', yPoint);
    undoMgr.stopCapturing();

    yPoint.set('x', 100);
    yPoint.set('y', 100);
    undoMgr.stopCapturing();

    yPoint.set('x', 200);
    yPoint.set('y', 200);
    undoMgr.stopCapturing();

    yPoint.set('x', 300);
    yPoint.set('y', 300);
    undoMgr.stopCapturing();

    expect(yPoint.toJson(), {'x': 300, 'y': 300});

    undoMgr.undo();
    expect(yPoint.toJson(), {'x': 200, 'y': 200});
    undoMgr.undo();
    expect(yPoint.toJson(), {'x': 100, 'y': 100});
    undoMgr.undo();
    expect(yPoint.toJson(), {'x': 0, 'y': 0});
    undoMgr.undo();
    expect(yRoot.get('a'), isNull);

    undoMgr.redo();
    yPoint = yRoot.get('a') as YMap;
    expect(yPoint.toJson(), {'x': 0, 'y': 0});
    undoMgr.redo();
    expect(yPoint.toJson(), {'x': 100, 'y': 100});
    undoMgr.redo();
    expect(yPoint.toJson(), {'x': 200, 'y': 200});
    undoMgr.redo();
    expect(yPoint.toJson(), {'x': 300, 'y': 300});
  });

  test('testUndoXmlBug', () {
    const origin = 'origin';
    final doc = YDoc();
    final fragment = doc.getArray('t');
    final undoManager =
        undoManagerFor([fragment], captureTimeout: 0, trackedOrigins: {origin});

    doc.transact(() {
      final e = YMap()
        ..set('a', '100')
        ..set('b', '0');
      fragment.insert(fragment.length, [e]);
    }, origin: origin);

    doc.transact(() {
      (fragment.get(0) as YMap).set('a', '200');
    }, origin: origin);

    doc.transact(() {
      final e = fragment.get(0) as YMap;
      e.set('a', '180');
      e.set('b', '50');
    }, origin: origin);

    undoManager.undo();
    undoManager.undo();
    undoManager.undo();

    undoManager.redo();
    undoManager.redo();
    undoManager.redo();
    expect(fragment.toJson(), [
      {'a': '180', 'b': '50'}
    ]);
  });

  test('testUndoBlockBug', () {
    final doc = YDoc();
    final design = doc.getMap('');
    final undoManager = undoManagerFor([design], captureTimeout: 0);

    final text = YMap();
    for (final value in ['1', '2', '3', '4']) {
      final blocks = YArray();
      final block = YMap();
      doc.transact(() {
        block.set('text', value);
        blocks.push([block]);
        text.set('blocks', block);
        if (value == '1') design.set('text', text);
      });
    }

    for (var i = 0; i < 4; i++) {
      undoManager.undo();
    }
    for (var i = 0; i < 4; i++) {
      undoManager.redo();
    }
    expect(design.toJson(), {
      'text': {
        'blocks': {'text': '4'}
      }
    });
  });

  test('testUndoDeleteTextFormat', () {
    final doc = YDoc();
    final text = doc.getText('');
    text.insert(0, 'Attack ships on fire off the shoulder of Orion.');
    final doc2 = YDoc();
    final text2 = doc2.getText('');
    applyUpdate(doc2, encodeStateAsUpdate(doc));
    final undoManager = undoManagerFor([text]);

    text.format(13, 7, {'bold': true});
    undoManager.stopCapturing();
    applyUpdate(doc2, encodeStateAsUpdate(doc));

    text.format(16, 4, {'bold': null});
    undoManager.stopCapturing();
    applyUpdate(doc2, encodeStateAsUpdate(doc));

    undoManager.undo();
    applyUpdate(doc2, encodeStateAsUpdate(doc));

    final expected = [
      {'insert': 'Attack ships '},
      {
        'insert': 'on fire',
        'attributes': {'bold': true}
      },
      {'insert': ' off the shoulder of Orion.'},
    ];
    expect(text.toDelta(), expected);
    expect(text2.toDelta(), expected);
  });

  test('testBehaviorOfIgnoreRemoteAttributeChangesProperty', () {
    final doc = YDoc();
    final doc2 = YDoc();
    linkDocs(doc, doc2);
    final map1 = doc.getMap('');
    final map2 = doc2.getMap('');
    final um1 =
        YUndoManager(doc, scope: [map1], ignoreRemoteAttributeChanges: true);
    map1.set('x', 1);
    map2.set('x', 2);
    map1.set('x', 3);
    map2.set('x', 4);
    um1.undo();
    expect(map1.get('x'), 2);
    expect(map2.get('x'), 2);
  });

  test('ignoreRemoteAttributeChanges = false keeps the remote value', () {
    // Counterpart of the test above with the default option: the undo
    // conflicts with the remote overwrite and is skipped.
    final doc = YDoc();
    final doc2 = YDoc();
    linkDocs(doc, doc2);
    final map1 = doc.getMap('');
    final map2 = doc2.getMap('');
    final um1 = YUndoManager(doc, scope: [map1]);
    map1.set('x', 1);
    map2.set('x', 2);
    map1.set('x', 3);
    map2.set('x', 4);
    um1.undo();
    expect(map1.get('x'), 4);
    expect(map2.get('x'), 4);
  });

  test('testSpecialDeletionCase', () {
    const origin = 'undoable';
    final doc = YDoc();
    final fragment = doc.getArray('');
    final undoManager = undoManagerFor([fragment], trackedOrigins: {origin});
    doc.transact(() {
      final e = YMap()
        ..set('a', '1')
        ..set('b', '2');
      fragment.insert(0, [e]);
    });
    expect(fragment.toJson(), [
      {'a': '1', 'b': '2'}
    ]);
    doc.transact(() {
      // change attribute "b" and delete test-node
      final e = fragment.get(0) as YMap;
      e.set('b', '3');
      fragment.delete(0);
    }, origin: origin);
    expect(fragment.toJson(), isEmpty);
    undoManager.undo();
    expect(fragment.toJson(), [
      {'a': '1', 'b': '2'}
    ]);
  });

  test('testUndoDeleteInMap', () {
    final r = init(users: 3);
    final map0 = r.map0;
    final undoManager = undoManagerFor([map0], captureTimeout: 0);
    map0.set('a', 'a');
    map0.delete('a');
    map0.set('a', 'b');
    map0.delete('a');
    map0.set('a', 'c');
    map0.delete('a');
    map0.set('a', 'd');
    expect(map0.toJson(), {'a': 'd'});
    undoManager.undo();
    expect(map0.toJson(), isEmpty);
    undoManager.undo();
    expect(map0.toJson(), {'a': 'c'});
    undoManager.undo();
    expect(map0.toJson(), isEmpty);
    undoManager.undo();
    expect(map0.toJson(), {'a': 'b'});
    undoManager.undo();
    expect(map0.toJson(), isEmpty);
    undoManager.undo();
    expect(map0.toJson(), {'a': 'a'});
  });

  test('testUndoDoingStackItem', () {
    final doc = YDoc();
    final text = doc.getText('text');
    final undoManager = YUndoManager(doc, scope: [text]);
    undoManager.onStackItemAdded((event, _) {
      event.stackItem.meta['str'] = '42';
    });
    Object? metaUndo;
    Object? metaRedo;
    text.observe((event) {
      final origin = event.transaction?.origin;
      if (identical(origin, undoManager) && undoManager.undoing) {
        metaUndo = undoManager.currStackItem?.meta['str'];
      } else if (identical(origin, undoManager) && undoManager.redoing) {
        metaRedo = undoManager.currStackItem?.meta['str'];
      }
    });
    text.insert(0, 'abc');
    undoManager.undo();
    undoManager.redo();
    expect(metaUndo, '42', reason: 'currStackItem is accessible while undoing');
    expect(metaRedo, '42', reason: 'currStackItem is accessible while redoing');
    expect(undoManager.currStackItem, isNull,
        reason: 'currStackItem is null after observe/transaction');
  });
}
