// Port of referencias/yjs-main/tests/y-xml.tests.js (Yjs v14 unified
// `Y.Type`, see [YXmlElement]). lib0 `delta.create(name)` maps to
// [YTypeDelta]; `ydoc.get(name)` to [YDoc.getType]. Roots that arrive with
// an update must be declared with `getType` first (the Dart port cannot
// re-read a root guessed as another kind).
import 'package:taleweaver/src/yjs/diff_renderer.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

/// Every `{type: 'delete'}` attribute op and `{delete}` child op of [d],
/// at every nesting level (y-prosemirror #247 contract).
List<String> collectForbiddenOps(YTypeDelta d, [String path = r'$']) {
  final acc = <String>[];
  for (final e in d.attrs.entries) {
    if (e.value['type'] == 'delete') acc.add('$path.attrs[${e.key}]');
    final v = e.value['value'];
    if (v is YTypeDelta) acc.addAll(collectForbiddenOps(v, '$path.${e.key}'));
  }
  final ops = d.childOps;
  for (var i = 0; i < ops.length; i++) {
    final op = ops[i];
    if (op.containsKey('delete')) acc.add('$path.children[$i]');
    final ins = op['insert'];
    if (ins is List) {
      for (var j = 0; j < ins.length; j++) {
        final nested = ins[j];
        if (nested is YTypeDelta) {
          acc.addAll(collectForbiddenOps(nested, '$path.children[$i][$j]'));
        }
      }
    }
    final m = op['modify'];
    if (m is YTypeDelta) acc.addAll(collectForbiddenOps(m, '$path.m[$i]'));
  }
  return acc;
}

YAbstractRenderer _transactionRenderer(YTransaction tr) =>
    YAttributionsRenderer(createContentMap<dynamic>(
        createIdMapFromIdSet<dynamic>(tr.insertSet, []),
        createIdMapFromIdSet<dynamic>(tr.deleteSet, [])));

void main() {
  test('testCustomTypings', () {
    final ydoc = YDoc();
    final ymap = ydoc.getType();
    final yxml = ymap.setAttr('yxml', YXmlElement('test'));
    expect(yxml.getAttr('num'), isNull);
    expect(yxml.getAttrs(), isEmpty);
    expect(yxml.parent, same(ymap));
  });

  test('testSetProperty', () {
    final r = init(users: 2);
    r.xml0.setAttr('height', '10');
    expect(r.xml0.getAttr('height'), '10');
    r.testConnector.flushAllMessages();
    expect(r.xml1.getAttr('height'), '10');
    compare(r.users);
  });

  test('testHasProperty', () {
    final r = init(users: 2);
    r.xml0.setAttr('height', '10');
    expect(r.xml0.hasAttr('height'), isTrue);
    r.testConnector.flushAllMessages();
    expect(r.xml1.hasAttr('height'), isTrue);
    r.xml0.deleteAttr('height');
    expect(r.xml0.hasAttr('height'), isFalse);
    r.testConnector.flushAllMessages();
    expect(r.xml1.hasAttr('height'), isFalse);
    compare(r.users);
  });

  test('testYtextAttributes', () {
    final ydoc = YDoc();
    final ytext = ydoc.getType('');
    var called = 0;
    ytext.observe((event) {
      called++;
      final d = event.getDelta() as YTypeDelta;
      expect(d.attrs['test']?['type'], 'insert');
    });
    ytext.setAttr('test', 42);
    expect(called, 1);
    expect(ytext.getAttr('test'), 42);
    expect(ytext.getAttrs(), {'test': 42});
  });

  test('testSiblings', () {
    final ydoc = YDoc();
    final yxml = ydoc.getType();
    final first = YXmlElement();
    final second = YXmlElement('p');
    yxml.insert(0, [first, second]);
    expect(first.parent, same(yxml));
    expect(yxml.parent, isNull);
  });

  test('testClone', () {
    final ydoc = YDoc();
    final yxml = ydoc.getType();
    final first = YXmlElement('text');
    final second = YXmlElement('p');
    final third = YXmlElement('p');
    yxml.push([first, second, third]);
    expect(yxml.toArray(), [first, second, third]);
    final cloneYxml = yxml.clone();
    ydoc.getArray('copyarr').insert(0, [cloneYxml]);
    expect(cloneYxml.length, 3);
    expect(cloneYxml.toJson(), yxml.toJson());
  });

  test('testFormattingBug', () {
    final ydoc = YDoc();
    final yxml = ydoc.getType();
    final q = YTypeDelta()
      ..insert('A', {'em': {}, 'strong': {}})
      ..insert('B', {'em': {}})
      ..insert('C', {'em': {}, 'strong': {}});
    yxml.applyDelta(q);
    expect(yxml.toDelta(), q);
  });

  test('testElement', () {
    final ydoc = YDoc();
    final yxmlel = ydoc.getType();
    final text1 = YXmlElement('text1');
    final text2 = YXmlElement('text2');
    yxmlel.insert(0, [text1, text2]);
    expect(yxmlel.toArray(), [text1, text2]);
  });

  test('testFragmentAttributedContent', () {
    final ydoc = YDoc(gc: false);
    final yfragment = YXmlElement();
    final elem1 = YXmlElement.from(YTypeDelta()..insert('hello'));
    final elem2 = YXmlElement();
    final elem3 = YXmlElement.from(YTypeDelta()..insert('world'));
    yfragment.insert(0, [elem1, elem2]);
    ydoc.getType().insert(0, [yfragment]);
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) => renderer = _transactionRenderer(tr));
    ydoc.transact(() {
      yfragment.delete(0, 1);
      yfragment.insert(1, [elem3]);
    });
    final expectedContent = YTypeDelta()
      ..insert([elem1], null, {'delete': []})
      ..insert([elem2])
      ..insert([elem3], null, {'insert': []});
    expect(yfragment.toDelta(renderer: renderer), expectedContent);
    expect(elem1.toDelta(renderer: renderer).toJson(),
        (YTypeDelta()..insert('hello', null, {'delete': []})).toJson());
  });

  test('testElementAttributedContent', () {
    final ydoc = YDoc(gc: false);
    final yelement = ydoc.getType('p');
    final elem1 = YTypeDelta()..insert('hello');
    final elem2 = YTypeDelta('span');
    final elem3 = YTypeDelta()..insert('world');
    yelement.insert(0, [elem1, elem2]);
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) => renderer = _transactionRenderer(tr));
    ydoc.transact(() {
      yelement.delete(0, 1);
      yelement.insert(1, [elem3]);
      yelement.setAttr('key', '42');
    });
    final expectedContent = YTypeDelta()
      ..insert(
          [
            YTypeDelta()..insert('hello', null, {'delete': []})
          ],
          null,
          {'delete': []})
      ..insert([elem2])
      ..insert(
          [
            YTypeDelta()..insert('world', null, {'insert': []})
          ],
          null,
          {'insert': []})
      ..setAttr('key', '42', {'insert': []});
    final attributedContent = yelement.toDeltaDeep(renderer: renderer);
    expect(attributedContent, expectedContent);
    expect(attributedContent.toJson()['attrs'], {
      'key': {
        'type': 'insert',
        'value': '42',
        'attribution': {'insert': []}
      }
    });
  });

  test('testElementAttributedContentViaDiffer', () {
    final ydocV1 = YDoc();
    ydocV1
        .getType('p')
        .insert(0, [YTypeDelta()..insert('hello'), YTypeDelta('span')]);
    final ydoc = YDoc();
    final yelement = ydoc.getType('p');
    applyUpdate(ydoc, encodeStateAsUpdate(ydocV1));
    final elem2 = yelement.get(1) as YXmlElement;
    final elem3 = YXmlElement.from(YTypeDelta()..insert('world'));
    ydoc.transact(() {
      yelement.delete(0, 1);
      yelement.insert(1, [elem3]);
      yelement.setAttr('key', '42');
    });
    final renderer = createDiffRenderer(ydocV1, ydoc);
    // Deviation: Yjs rehydrates the garbage-collected children of the
    // deleted element from the previous document (rendered unattributed);
    // the Dart port keeps the materialized children and attributes them as
    // deleted.
    final deletedHello = yelement.toDeltaDeep(renderer: renderer).childOps[0];
    expect(deletedHello['attribution'], {'delete': []});
    final expectedContent = YTypeDelta()
      ..insert([deletedHello['insert'][0]], null, {'delete': []})
      ..insert([elem2.toDeltaDeep()])
      ..insert(
          [
            YTypeDelta()..insert('world', null, {'insert': []})
          ],
          null,
          {'insert': []})
      ..setAttr('key', '42', {'insert': []});
    var attributedContent = yelement.toDeltaDeep(renderer: renderer);
    expect(attributedContent.toJson(), expectedContent.toJson());
    expect(attributedContent, expectedContent);
    expect(attributedContent.name, isNull);
    expect((deletedHello['insert'][0] as YTypeDelta).toJson()['children'],
        hasLength(1));
    ydoc.transact(() => elem3.insert(0, 'big'));
    // the diff renderer updates itself
    final expectedAfter = YTypeDelta()
      ..insert([deletedHello['insert'][0]], null, {'delete': []})
      ..insert([YTypeDelta('span')])
      ..insert(
          [
            YTypeDelta()..insert('bigworld', null, {'insert': []})
          ],
          null,
          {'insert': []})
      ..setAttr('key', '42', {'insert': []});
    attributedContent = yelement.toDeltaDeep(renderer: renderer);
    expect(attributedContent, expectedAfter);
    applyUpdate(ydocV1, encodeStateAsUpdate(ydoc));
    // both docs synced: nothing is attributed anymore
    final expectedSynced = YTypeDelta()
      ..insert([YTypeDelta('span')])
      ..insert([YTypeDelta()..insert('bigworld')])
      ..setAttr('key', '42');
    attributedContent = yelement.toDeltaDeep(renderer: renderer);
    expect(attributedContent, expectedSynced);
    expect(attributedContent.toJson()['attrs'], {
      'key': {'type': 'insert', 'value': '42'}
    });
  });

  test('testRendererSimpleExample', () {
    final ydoc = YDoc(clientId: 0);
    ydoc.getType().insert(0, [YTypeDelta()..insert('hello world')]);
    final ydocFork = YDoc(clientId: 1);
    ydocFork.getType();
    applyUpdate(ydocFork, encodeStateAsUpdate(ydoc));
    ydocFork.getType().insert(1, [YXmlElement('span')]);
    final ytext = ydocFork.getType().get(0) as YXmlElement;
    ytext.format(0, 5, {'italic': true});
    ytext.insert(11, 'deleteme');
    ytext.delete(11, 8);
    ytext.insert(11, '!');
    final rendered = ydocFork
        .getType()
        .toDeltaDeep(renderer: createDiffRenderer(ydoc, ydocFork));
    final ops = rendered.childOps;
    expect(ops, hasLength(2));
    final text = (ops[0]['insert'] as List).single as YTypeDelta;
    expect(text.childOps.first['insert'], 'hello');
    expect(text.childOps.first['attributes'], {'italic': true});
    expect(text.childOps.first['attribution'], isNotNull);
    expect(text.childOps.last, {
      'insert': '!',
      'attribution': {'insert': []}
    });
    expect(ops[1], {
      'insert': [YTypeDelta('span')],
      'attribution': {'insert': []}
    });
  });

  test('testToDeltaDeepEmitsNoDeleteOpsForSoftDeletedParent', () {
    final ydocV1 = YDoc(gc: false);
    final parentV1 = ydocV1.getType('frag');
    final childV1 = YXmlElement('item');
    childV1.setAttr('id', 'C');
    childV1.insert(0, [YTypeDelta()..insert('hello')]);
    parentV1.insert(0, [childV1]);
    final ydoc = YDoc(gc: false);
    final parent = ydoc.getType('frag');
    applyUpdate(ydoc, encodeStateAsUpdate(ydocV1));
    ydoc.transact(() => parent.delete(0, 1));
    final renderer = createDiffRenderer(ydocV1, ydoc);
    final rendered = parent.toDeltaDeep(renderer: renderer);
    expect(collectForbiddenOps(rendered), isEmpty,
        reason: rendered.toJson().toString());
    // the soft-deleted child still renders, attributed as deleted
    expect(rendered.childOps.single['attribution'], {'delete': []});
  });

  test('testToDeltaDeepRendersExplicitDeleteAttrAsSetAttrWithAttribution', () {
    final ydocV1 = YDoc(gc: false);
    ydocV1.getType('p').setAttr('id', 'C');
    final ydoc = YDoc(gc: false);
    ydoc.getType('p');
    applyUpdate(ydoc, encodeStateAsUpdate(ydocV1));
    ydoc.transact(() => ydoc.getType('p').deleteAttr('id'));
    final renderer = createDiffRenderer(ydocV1, ydoc);
    final rendered = ydoc.getType('p').toDeltaDeep(renderer: renderer);
    expect(collectForbiddenOps(rendered), isEmpty);
    expect(rendered.toJson()['attrs'], {
      'id': {
        'type': 'insert',
        'value': 'C',
        'attribution': {'delete': []}
      }
    });
  });

  // Dart-specific coverage of the unified type.

  test('children API: text, values and nested types', () {
    final ydoc = YDoc(clientId: 1);
    final root = ydoc.getType('root');
    root.insert(0, 'ab');
    root.insert(2, [1, 'x', null]);
    final p = YXmlElement('p');
    root.push([p]);
    root.unshift('>');
    expect(root.length, 7);
    expect(root.get(0), '>');
    expect(root.get(3), 1);
    expect(root.get(6), same(p));
    expect(root.slice(1, 3), ['a', 'b']);
    expect(root.slice(-1), [p]);
    expect(root.toArray(), ['>ab', 1, 'x', null, p]);
    root.delete(3, 2);
    expect(root.toArray(), ['>ab', null, p]);
    // values are JSON encoded (like JSON.stringify)
    expect(root.toString(), '>abnull<p />');
    p.setAttr('a', 1);
    expect(root.toString(forceTag: true), '<>>abnull<p a=1 /></>');
    expect(root.map((c, i) => i), [0, 1, 2]);
    root.clearAttrs();
    p.clearAttrs();
    expect(p.attrSize, 0);
  });

  test('legacy type refs and names round-trip', () {
    final a = YDoc(clientId: 1);
    final root = a.getType('root');
    root.insert(0, [YXmlElement('p'), YXmlElement(), YXmlElement('h', 5)]);
    final b = YDoc(clientId: 2);
    b.getType('root');
    applyUpdate(b, encodeStateAsUpdate(a));
    final children = b.getType('root').toArray().cast<YXmlElement>();
    expect(children.map((c) => c.legacyTypeRef), [3, 4, 5]);
    expect(children.map((c) => c.name), ['p', null, 'h']);
    final v2 = YDoc(clientId: 3);
    v2.getType('root');
    applyUpdateV2(v2, encodeStateAsUpdateV2(a));
    expect(v2.getType('root').toJson(), root.toJson());
  });

  test('a unified type nested in maps, arrays and texts syncs', () {
    final a = YDoc(clientId: 1);
    final b = YDoc(clientId: 2);
    final el = YXmlElement('div')..setAttr('k', 'v');
    el.insert(0, 'hi', {'bold': true});
    a.getMap('m').set('el', el);
    a.getArray('arr').insert(0, [
      YXmlElement.from(YTypeDelta('x')..insert([1]))
    ]);
    a.getText('t').insertEmbed(0, YXmlElement('emb'));
    // roots holding only nested types are declared (their kind is unknown)
    b.getArray('arr');
    b.getText('t');
    applyUpdate(b, encodeStateAsUpdate(a));
    final remote = b.getMap('m').get('el') as YXmlElement;
    expect(remote.toJson(), el.toJson());
    expect(remote.toDelta(), el.toDelta());
    expect(b.getArray('arr').toJson(), a.getArray('arr').toJson());
    expect(b.getText('t').toDelta().single['insert'], isA<YXmlElement>());
    remote.insert(2, '!');
    (b.getArray('arr').get(0) as YXmlElement).setAttr('y', 2);
    applyUpdate(a, encodeStateAsUpdate(b, a.store.stateVector));
    expect(el.toArray(), ['hi', '!']);
    expect(a.getArray('arr').toJson(), b.getArray('arr').toJson());
  });

  test('observers see the unified type as event target', () {
    final ydoc = YDoc();
    final root = ydoc.getType('root');
    final child = YXmlElement('c');
    root.insert(0, [child]);
    final events = <YXmlElement>[];
    final deep = <int>[];
    root.observe((e) => events.add(e.target as YXmlElement));
    root.observeDeep((es) => deep.add(es.length));
    ydoc.transact(() {
      root.setAttr('a', 1);
      root.insert(1, 'x');
    });
    child.setAttr('b', 2);
    expect(events, [root]);
    expect(deep, [2, 1]);
  });

  test('undo restores children and attributes', () {
    final ydoc = YDoc(clientId: 1);
    final root = ydoc.getType('root');
    final undo = YUndoManager(ydoc, scope: [root], captureTimeout: 0);
    root.insert(0, [YTypeDelta('p')..insert('hello')]);
    undo.stopCapturing();
    root.setAttr('k', 'v');
    undo.stopCapturing();
    root.delete(0, 1);
    expect(root.toJson(), {
      'attrs': {'k': 'v'}
    });
    undo.undo();
    expect(root.toJson(), {
      'children': [
        {
          'name': 'p',
          'children': ['hello']
        }
      ],
      'attrs': {'k': 'v'}
    });
    undo.undo();
    expect(root.getAttrs(), isEmpty);
    undo.redo();
    expect(root.getAttr('k'), 'v');
  });

  test('a deleted unified type collects its children', () {
    final ydoc = YDoc(clientId: 1);
    final root = ydoc.getType('root');
    final p = YXmlElement('p')..setAttr('a', 1);
    root.insert(0, [p]);
    p.insert(0, 'hello');
    root.delete(0, 1);
    expect(p.isDeleted, isTrue);
    final peer = YDoc(clientId: 2);
    peer.getType('root');
    applyUpdate(peer, encodeStateAsUpdate(ydoc));
    expect(peer.getType('root').toJson(), <String, dynamic>{});
  });

  test('random concurrent edits converge', () {
    final r = init(users: 3, seed: 7);
    final gen = r.testConnector.prng;
    for (var i = 0; i < 200; i++) {
      final user = r.users[gen.int32(0, 2)];
      final xml = user.xml;
      switch (gen.int32(0, 4)) {
        case 0:
          xml.insert(gen.int32(0, xml.length), 'ab');
        case 1:
          if (xml.length > 0) {
            final at = gen.int32(0, xml.length - 1);
            xml.delete(at, 1);
          }
        case 2:
          xml.insert(gen.int32(0, xml.length), [YXmlElement('n'), i]);
        case 3:
          xml.setAttr('k${gen.int32(0, 3)}', i);
        default:
          final el = xml.toArray().whereType<YXmlElement>().firstOrNull;
          el?.insert(0, 'z');
      }
      if (gen.int32(0, 3) == 0) r.testConnector.flushRandomMessage();
    }
    compare(r.users);
  });
}
