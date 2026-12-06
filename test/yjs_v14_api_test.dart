// Coverage of the Yjs v14 APIs ported to Dart that the TS suites only use
// indirectly: content ids / content maps (meta.js), the renderer API on
// arrays / embeds, the delta builder and the lazily declared `doc.get()`
// root.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

void main() {
  test('the root named "" can be declared after content arrived', () {
    // the deleted content is restored below: it must not be gc'd
    final a = YDoc(clientId: 1, gc: false);
    a.getText('').insert(0, 'Hello World');
    a.getText('').delete(5, 6);
    a.getText('').format(0, 2, {'bold': true});
    final b = YDoc(clientId: 2, gc: false);
    final events = <Object>[];
    b.onAfterTransaction(events.add);
    applyUpdate(b, encodeStateAsUpdate(a));
    final eventsBefore = events.length;
    expect(b.getText('').toDelta(), a.getText('').toDelta());
    // declaring the root does not produce a transaction
    expect(events.length, eventsBefore);
    // the replayed tombstones are kept (deleted content renders under a
    // renderer that restores it)
    final renderer = YAttributionsRenderer(createContentMap<dynamic>(),
        renderedContent: createInsertSetFromStructStore(b.store, false));
    expect(b.getText('').toDelta(renderer: renderer), [
      {
        'insert': 'He',
        'attributes': {'bold': true}
      },
      {'insert': 'llo World'},
    ]);
  });

  test('content ids / content maps encode and combine like meta.js', () {
    final ydoc = YDoc(clientId: 3);
    final ytext = ydoc.getText('t');
    ytext.insert(0, 'abcdef');
    final before = createContentIdsFromDoc(ydoc, true);
    ytext.delete(1, 2);
    ytext.insert(0, 'xy');
    final after = createContentIdsFromDoc(ydoc, true);
    final diff = createContentIdsFromDocDiff(ydoc, YDoc());
    compareIdSets(diff.inserts, after.inserts);

    final changes = excludeContentIds(after, before);
    compareIdSets(changes.inserts, createIdSet()..add(3, 6, 2));
    compareIdSets(changes.deletes, createIdSet()..add(3, 1, 2));
    final decoded = decodeContentIds(encodeContentIds(changes));
    compareIdSets(decoded.inserts, changes.inserts);
    compareIdSets(decoded.deletes, changes.deletes);

    final map = createContentMapFromContentIds<dynamic>(
        changes,
        [createContentAttribute<dynamic>('insert', 'alice')],
        [createContentAttribute<dynamic>('delete', 'bob')]);
    final mapCopy = decodeContentMap(encodeContentMap(map));
    compareIdMaps<dynamic>(map.inserts, mapCopy.inserts);
    compareIdMaps<dynamic>(map.deletes, mapCopy.deletes);
    final roundTrip = createContentIdsFromContentMap(mapCopy);
    compareIdSets(roundTrip.inserts, changes.inserts);

    final merged = mergeContentIds([before, changes]);
    compareIdSets(merged.inserts, after.inserts);
    final intersected = intersectContentIds(after, changes);
    compareIdSets(intersected.inserts, changes.inserts);
    final excluded = excludeContentMap(map, changes);
    expect(excluded.inserts.isEmpty, isTrue);
    expect(excluded.deletes.isEmpty, isTrue);
    final filtered = filterContentMap<dynamic>(
        map, (attrs) => attrs.any((a) => a.val == 'alice'), (_) => false);
    compareIdMaps<dynamic>(filtered.inserts, map.inserts);
    expect(filtered.deletes.isEmpty, isTrue);
  });

  test('content ids of V2 updates and V2 intersection', () {
    // the deletion is dropped below: the deleted content must not be gc'd
    final src = YDoc(clientId: 7, gc: false);
    src.getArray('a').insert(0, [1, 2, 3, 4]);
    src.getArray('a').delete(1, 1);
    final updateV2 = encodeStateAsUpdateV2(src);
    final ids = createContentIdsFromUpdateV2(updateV2);
    compareIdSets(ids.inserts, createIdSet()..add(7, 0, 4));
    compareIdSets(ids.deletes, createIdSet()..add(7, 1, 1));
    // keep everything: the update round-trips byte-identically
    expect(intersectUpdateWithContentIdsV2(updateV2, ids), updateV2);
    // drop the deletion
    final noDeletes = intersectUpdateWithContentIdsV2(
        updateV2, YContentIds(ids.inserts, createIdSet()));
    final peer = YDoc();
    applyUpdateV2(peer, noDeletes);
    expect(peer.getArray('a').toArray(), [1, 2, 3, 4]);
  });

  test('array renderer restores and attributes element ranges', () {
    final ydoc = YDoc(clientId: 1);
    final yarray = ydoc.getArray('');
    yarray.insert(0, [1, 2, 3, 4]);
    yarray.delete(1, 2);
    expect(yarray.toDelta(), [
      {
        'insert': [1, 4]
      }
    ]);
    final deletes = createIdSet()..add(1, 2, 1); // only element 3
    final renderer = YAttributionsRenderer(createContentMap<dynamic>(
        createIdMap<dynamic>(),
        createIdMapFromIdSet<dynamic>(
            deletes, [createContentAttribute<dynamic>('delete', 'eve')])));
    expect(yarray.toDelta(renderer: renderer), [
      {
        'insert': [1]
      },
      {
        'insert': [3],
        'attribution': {
          'delete': ['eve']
        }
      },
      {
        'insert': [4]
      },
    ]);
  });

  test('text embeds render as separate attributed ops', () {
    final ydoc = YDoc(clientId: 1);
    final ytext = ydoc.getText('');
    ytext.insert(0, 'ab');
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) {
      renderer = YAttributionsRenderer(createContentMap<dynamic>(
          createIdMapFromIdSet<dynamic>(
              tr.insertSet, [createContentAttribute<dynamic>('insert', 'u')])));
    });
    ytext.insertEmbed(1, {'image': 'x.png'});
    expect(ytext.toDelta(renderer: renderer), [
      {'insert': 'a'},
      {
        'insert': {'image': 'x.png'},
        'attribution': {
          'insert': ['u']
        }
      },
      {'insert': 'b'},
    ]);
    expect(rendererContentLength(renderer, ytext.renderItems().first), 1);
  });

  test('delta builder merges ops with equal formats and attribution', () {
    final d = YDeltaBuilder()
      ..insert('a')
      ..insert('b', {})
      ..insert('c', {'bold': true})
      ..useAttribution({'insert': []})
      ..insert('d', {'bold': true})
      ..useAttribution(null)
      ..insert([1])
      ..insert([2])
      ..retain(1)
      ..retain(2)
      ..delete(1)
      ..delete(1);
    expect(d.done(), [
      {'insert': 'ab'},
      {
        'insert': 'c',
        'attributes': {'bold': true}
      },
      {
        'insert': 'd',
        'attributes': {'bold': true},
        'attribution': {'insert': []}
      },
      {
        'insert': [1, 2]
      },
      {'retain': 3},
      {'delete': 2},
    ]);
    expect(d.equals(YDeltaBuilder()..insert('ab')), isFalse);
  });

  test('createAttributionFromAttributionItems keeps extra attributes', () {
    expect(
        createAttributionFromAttributionItems([
          createContentAttribute<dynamic>('insert', 'a'),
          createContentAttribute<dynamic>('delete', 'b'),
          createContentAttribute<dynamic>('insertAt', 42),
          createContentAttribute<dynamic>('_private', 1),
        ], false),
        {
          'insert': ['a'],
          'insertAt': 42
        });
    expect(createAttributionFromAttributionItems(null, true), isNull);
  });
}
