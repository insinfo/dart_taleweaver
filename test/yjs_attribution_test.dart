// Port of referencias/yjs-main/tests/attribution.tests.js (Yjs v14
// renderers: DiffRenderer / AttributionsRenderer, `useRenderer`, the
// maintained `delta` cache and the RDT `'delta'` / `'destroy'` channels).
//
// The Dart port keeps separate flat YText / YArray / YMap types; the unified
// v14 `Y.Type` is [YXmlElement] with [YTypeDelta] deltas (`diffDocsToDelta`
// and `toDeltaDeep` are ported). Cases built on deep RDT delta caches
// (`modify` / `modifyAttr` ops on the `delta` channel, RDT "fix" return
// values), on `lib0/delta/rdt` (`bind`, `$rdt`) or on map attributes of text
// types are skipped with the concrete reason. `get()` / `get('t')` text roots
// map to `getText`.
import 'dart:convert';

import 'package:taleweaver/src/yjs/diff_renderer.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/relative_position.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

const _nested = 'requires deep RDT delta caches / event deltas of nested '
    'types (modify/modifyAttr ops in the `delta` channel); the Dart unified '
    'type (YXmlElement) renders deep deltas on demand only';
const _rdtFixes = 'requires lib0 RDT "fix" return values of applyDelta on '
    'suggestion-deleted nested nodes (not ported)';

Map<String, Object?> ins(Object value, [Map<String, Object?>? attrs]) =>
    {'insert': value, if (attrs != null) 'attributes': attrs};
Map<String, Object?> retain(int n, [Map<String, Object?>? attrs]) =>
    {'retain': n, if (attrs != null) 'attributes': attrs};
Map<String, Object?> del(int n) => {'delete': n};

/// `cached.equals(fresh)` with a readable failure.
void expectCacheFresh(YText type, [String? reason]) {
  expect(type.delta.done(), type.toDelta(), reason: reason);
}

/// Base doc + suggestion doc with pinned client ids and a diff renderer
/// (used by the flat-text cache-drift regressions).
({YDoc base, YDoc sugg, YDiffRenderer renderer, YText bt, YText st})
    suggestionPair(int baseClient, int suggClient) {
  final base = YDoc(clientId: baseClient);
  final sugg = YDoc(clientId: suggClient);
  final renderer =
      createDiffRenderer(base, sugg, attributions: createContentMap<dynamic>());
  renderer.suggestionMode = true;
  return (
    base: base,
    sugg: sugg,
    renderer: renderer,
    bt: base.getText('t'),
    st: sugg.getText('t')
  );
}

/// [ops] with embedded types replaced by their runtime type name.
Object? replicaIndependent(Object? ops) => switch (ops) {
      YType() => '<${ops.runtimeType}>',
      Map() => {
          for (final e in ops.entries) e.key: replicaIndependent(e.value)
        },
      List() => [for (final v in ops) replicaIndependent(v)],
      _ => ops,
    };

/// Random mutation of a flat text (adapted `applyRandomYTypeOp`: the Dart
/// YText has no map attributes, nested types are inserted as embeds and not
/// descended into).
void applyRandomTextOp(Prng gen, YText target) {
  switch (gen.int32(0, 3)) {
    case 0: // insert text
      target.insert(gen.int32(0, target.length), gen.word(1, 6));
    case 1: // insert a nested type
      target.insertEmbed(gen.int32(0, target.length), YText());
    case 2: // delete a range
      if (target.length > 0) {
        final p = gen.int32(0, target.length - 1);
        final n = gen.int32(1, (target.length - p) < 3 ? target.length - p : 3);
        target.delete(p, n);
      }
    case 3: // format a range (add or remove bold)
      if (target.length > 0) {
        final p = gen.int32(0, target.length - 1);
        final n = gen.int32(1, (target.length - p) < 3 ? target.length - p : 3);
        target.format(p, n, {'bold': gen.boolean() ? true : null});
      }
  }
}

void main() {
  test('testRelativePositions', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello world');
    final v1 = cloneDoc(ydoc);
    ytext.delete(1, 6);
    ytext.insert(1, 'x');
    final renderer = createDiffRenderer(v1, ydoc);
    // pos after "hello wo"
    final rel = createRelativePosition(ytext, 9, assoc: 1, renderer: renderer);
    final abs1 = createAbsolutePosition(rel, ydoc, renderer: renderer);
    final abs2 = createAbsolutePosition(rel, ydoc);
    expect(abs1?.offset, 9);
    expect(abs2?.offset, 3);
  });

  test('testAttributedEvents', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello world');
    final v1 = cloneDoc(ydoc);
    ydoc.transact(() {
      ytext.delete(6, 5);
    });
    final renderer = createDiffRenderer(v1, ydoc);
    final c1 = ytext.toDelta(renderer: renderer);
    expect(
        c1,
        (YDeltaBuilder()
              ..insert('hello ')
              ..insert('world', null, {'delete': []}))
            .done());
    var calledObserver = false;
    ytext.observe((event) {
      final d = event.getDelta(renderer: renderer);
      expect(
          d,
          (YDeltaBuilder()
                ..retain(11)
                ..insert('!', null, {'insert': []}))
              .done());
      calledObserver = true;
    });
    ytext.applyDelta([retain(11), ins('!')], renderer: renderer);
    expect(calledObserver, isTrue);
  });

  test('testInsertionsMindingAttributedContent', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello world');
    final v1 = cloneDoc(ydoc);
    ydoc.transact(() {
      ytext.delete(6, 5);
    });
    final renderer = createDiffRenderer(v1, ydoc);
    final c1 = ytext.toDelta(renderer: renderer);
    expect(
        c1,
        (YDeltaBuilder()
              ..insert('hello ')
              ..insert('world', null, {'delete': []}))
            .done());
    ytext.applyDelta([retain(11), ins('content')], renderer: renderer);
    expect(ytext.text, 'hello content');
  });

  test('testInsertionsIntoAttributedContent', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello ');
    final v1 = cloneDoc(ydoc);
    ydoc.transact(() {
      ytext.insert(6, 'word');
    });
    final renderer = createDiffRenderer(v1, ydoc);
    final c1 = ytext.toDelta(renderer: renderer);
    expect(
        c1,
        (YDeltaBuilder()
              ..insert('hello ')
              ..insert('word', null, {'insert': []}))
            .done());
    ytext.applyDelta([retain(9), ins('l')], renderer: renderer);
    expect(ytext.text, 'hello world');
  });

  test('testYdocDiff', () {
    final ydocStart = YDoc();
    ydocStart.getText('text').insert(0, 'hello');
    ydocStart.getArray('array').insert(0, [1, 2, 3]);
    ydocStart.getMap('map').set('k', 42);
    ydocStart.getMap('map').set('nested', YArray());
    final ydocUpdated = YDoc();
    ydocUpdated.getText('text');
    ydocUpdated.getArray('array');
    ydocUpdated.getMap('map');
    applyUpdate(ydocUpdated, encodeStateAsUpdate(ydocStart));
    ydocUpdated.getText('text').insert(5, ' world');
    ydocUpdated.getArray('array').insert(1, ['x']);
    ydocUpdated.getMap('map').set('newk', 42);
    (ydocUpdated.getMap('map').get('nested') as YArray).insert(0, [1]);
    final d = diffDocsToDelta(ydocStart, ydocUpdated).done();
    final expected = YTypeDelta()
      ..modifyAttr(
          'text',
          YTypeDelta()
            ..retain(5)
            ..insert(' world', null, {'insert': []}))
      ..modifyAttr(
          'array',
          YTypeDelta()
            ..retain(1)
            ..insert(['x'], null, {'insert': []}))
      ..modifyAttr(
          'map',
          YTypeDelta()
            ..setAttr('newk', 42, {'insert': []})
            ..modifyAttr(
                'nested', YTypeDelta()..insert([1], null, {'insert': []})));
    expect(d, expected.done());
  });

  test('testChildListContent', () {
    final ydocStart = YDoc();
    final ydocUpdated = cloneDoc(ydocStart);
    final yf = YXmlElement('test');
    yf.applyDelta(YTypeDelta()
      ..insert('test content')
      ..setAttr('k', 'v'));
    final yarray = ydocUpdated.getArray('array');
    var calledEvent = 0;
    yarray.observeDeep((events) {
      calledEvent++;
      final inserted = (events.single.delta.single['insert'] as List).single;
      expect(
          typeToDeltaDeep(inserted as YType),
          YTypeDelta('test')
            ..insert('test content')
            ..setAttr('k', 'v'));
    });
    yarray.insert(0, [yf]);
    expect(calledEvent, 1);
    final d = diffDocsToDelta(ydocStart, ydocUpdated);
    final expected = YTypeDelta()
      ..modifyAttr(
          'array',
          YTypeDelta()
            ..insert(
                [
                  YTypeDelta('test')
                    ..insert('test content', null, {'insert': []})
                    ..setAttr('k', 'v', {'insert': []})
                ],
                null,
                {'insert': []}));
    expect(d.done(), expected.done());
  });

  test('testAttributionSession1', () {
    final r = init(users: 3);
    final users = r.users.map((u) => u.doc).toList();
    users[0].gc = false;
    final text0 = r.text0;
    final text1 = r.text1;
    final globalAttributions = createContentMap<dynamic>();
    final v1 = cloneDoc(users[0]);
    for (final user in users) {
      user.onUpdateV1((update, origin, tr) {
        if (!tr.local) return;
        final userid = user.clientId.toString();
        final contentIds = createContentIdsFromUpdate(update);
        insertIntoIdMap(
            globalAttributions.inserts,
            createIdMapFromIdSet<dynamic>(contentIds.inserts,
                [createContentAttribute<dynamic>('insert', userid)]));
        insertIntoIdMap(
            globalAttributions.deletes,
            createIdMapFromIdSet<dynamic>(contentIds.deletes,
                [createContentAttribute<dynamic>('delete', userid)]));
      });
    }
    text0.insert(0, 'a');
    text1.insert(0, 'b');
    r.testConnector.flushAllMessages();
    final d1 = text0.toDelta(
        renderer:
            createDiffRenderer(v1, users[0], attributions: globalAttributions));
    expect(
        d1,
        (YDeltaBuilder()
              ..insert('a', null, {
                'insert': ['0']
              })
              ..insert('b', null, {
                'insert': ['1']
              }))
            .done());
    final v2 = cloneDoc(users[0]);
    text0.delete(1, 1);
    text1.insert(2, 'c');
    r.testConnector.flushAllMessages();
    final d2 = text0.toDelta(
        renderer:
            createDiffRenderer(v2, users[0], attributions: globalAttributions));
    expect(
        d2,
        (YDeltaBuilder()
              ..insert('a')
              ..insert('b', null, {
                'delete': ['0']
              })
              ..insert('c', null, {
                'insert': ['1']
              }))
            .done());

    final onlyUser0ChangesAttributed = createContentMap<dynamic>(
        filterIdMap<dynamic>(
            globalAttributions.inserts,
            (attrs) =>
                attrs.any((attr) => attr.name == 'insert' && attr.val == '0')),
        filterIdMap<dynamic>(
            globalAttributions.deletes,
            (attrs) =>
                attrs.any((attr) => attr.name == 'delete' && attr.val == '0')));
    final rendererUser0 = YAttributionsRenderer(onlyUser0ChangesAttributed);
    final d3 = text0.toDelta(renderer: rendererUser0);
    expect(
        d3,
        (YDeltaBuilder()
              ..insert('a', null, {
                'insert': ['0']
              })
              ..insert('b', null, {
                'delete': ['0']
              })
              ..insert('c'))
            .done());
    undoContentIds(
        users[0], createContentIdsFromContentMap(onlyUser0ChangesAttributed));
    final d4 = text0.toDelta();
    expect(d4, (YDeltaBuilder()..insert('bc')).done());
  });

  test('testAttributionEvent', () {}, skip: _nested);

  test('testAttributionChange', () {
    final ydoc = YDoc();
    final ytype = ydoc.getText('');
    ytype.applyDelta([ins('hi')]);
    final ydocClone = cloneDoc(ydoc);
    final renderer = createDiffRenderer(ydocClone, ydoc);
    ytype.applyDelta([retain(2), ins('!')]);
    var calledHandler = false;
    renderer.onChange((changes, origin, local) {
      calledHandler = true;
      final changeUpdate = ytype.toChangeDelta(
          renderer: renderer,
          itemsToRender: changes,
          retainInserts: true,
          retainDeletes: true);
      // the '!' lost its `{ insert: [] }` suggestion attribution -> the
      // change clears it (tri-state `null`)
      final expectedUpdate = YDeltaBuilder()
        ..retain(2)
        ..retain(1, null, null);
      expect(changeUpdate, expectedUpdate.done());
    });
    applyUpdate(ydocClone, encodeStateAsUpdate(ydoc));
    expect(calledHandler, isTrue);
  });

  test('testRdtBinding', () {},
      skip: 'lib0/delta/rdt `bind` is not part of the Dart port');

  test('testRdtDeltaEvent', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    Object? captured;
    ytext.onDelta((d, _) => captured = d);
    ytext.insert(0, 'hello');
    expect(captured, (YDeltaBuilder()..insert('hello')).done());
  });

  test('testRdtDeltaEventOrigin', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    Object? capturedOrigin;
    ytext.onDelta((_, origin) => capturedOrigin = origin);
    final myOrigin = Object();
    ydoc.transact(() {
      ytext.insert(0, 'hello');
    }, origin: myOrigin);
    expect(capturedOrigin, same(myOrigin));
    // without an explicit origin, `null` is emitted
    capturedOrigin = myOrigin;
    ytext.insert(5, ' world');
    expect(capturedOrigin, isNull);
    // the origin passed to `applyDelta` becomes the transaction origin
    final applyOrigin = Object();
    ytext.applyDelta([retain(11), ins('!')], origin: applyOrigin);
    expect(capturedOrigin, same(applyOrigin));
    // `applyDelta` without an explicit origin emits `null`
    capturedOrigin = applyOrigin;
    ytext.applyDelta([retain(12), ins('?')]);
    expect(capturedOrigin, isNull);
  });

  test('testUseRenderer', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello world');
    final v1 = cloneDoc(ydoc);
    ydoc.transact(() {
      ytext.delete(6, 5);
    });
    final renderer = createDiffRenderer(v1, ydoc);
    final explicit = ytext.toDelta(renderer: renderer);
    // change the default renderer; toDelta() now matches the explicit form
    ytext.useRenderer(renderer);
    final viaDefault = ytext.toDelta();
    expect(viaDefault, explicit);
    expect(
        viaDefault,
        (YDeltaBuilder()
              ..insert('hello ')
              ..insert('world', null, {'delete': []}))
            .done());
  });

  test('testRdtDestroy', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('text');
    var destroyed = 0;
    ytext.onDestroy((_) => destroyed++);
    ytext.destroy();
    expect(destroyed, 1);
    // a top-level type is torn down when its Doc is destroyed
    final ydoc2 = YDoc();
    final ytext2 = ydoc2.getText('text');
    var destroyed2 = 0;
    ytext2.onDestroy((_) => destroyed2++);
    ydoc2.destroy();
    expect(destroyed2, 1);
  });

  test('testRdtDeltaBubblesLikeObserveDeep', () {},
      skip: 'a nested child edit reaches the container only as a nested '
          '`modify` op; $_nested');

  test('testRdtDeltaCacheMaintenance', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('text');
    ytext.insert(0, 'hello');
    // first access materializes the cache
    expect(ytext.delta.equals(YDeltaBuilder()..insert('hello')), isTrue);
    // a later edit updates the live cache in place
    final live = ytext.delta;
    ytext.insert(5, ' world');
    expect(identical(live, ytext.delta), isTrue); // same maintained object
    expect(ytext.delta.equals(YDeltaBuilder()..insert('hello world')), isTrue);
    expectCacheFresh(ytext); // matches a fresh render

    // nested: the Dart port renders nested types as references (no deep
    // delta), so the container cache stays equal to a fresh render
    final yarray = ydoc.getArray('arr');
    final child = YText();
    yarray.insert(0, [child]);
    child.insert(0, 'a');
    final before = yarray.delta; // materialize under the base renderer
    child.insert(1, 'b'); // nested edit after materialization
    expect(identical(before, yarray.delta), isTrue);
    expect(yarray.delta.done(), yarray.toDelta());
  });

  test('testRdtClearCache', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('text');
    ytext.insert(0, 'hello');
    final d1 = ytext.delta;
    expect(ytext.hasDeltaCache, isTrue);
    ytext.clearCache();
    expect(ytext.hasDeltaCache, isFalse);
    final d2 = ytext.delta; // re-materialized, a fresh builder
    expect(identical(d2, d1), isFalse);
    expect(d2.equals(YDeltaBuilder()..insert('hello')), isTrue);
  });

  test('testRdtUseRendererEmitsDiff', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('text');
    ytext.insert(0, 'hello world');
    final v1 = cloneDoc(ydoc);
    ydoc.transact(() {
      ytext.delete(6, 5);
    });
    // materialize the cache under the base renderer
    expect(ytext.delta.equals(YDeltaBuilder()..insert('hello ')), isTrue);
    Object? captured;
    ytext.onDelta((d, _) => captured = d);
    ytext.useRenderer(createDiffRenderer(v1, ydoc));
    // a non-empty rendering diff was emitted only on the 'delta' channel
    expect(captured, isNotNull);
    expect(captured as List, isNotEmpty);
    // and the cache now reflects the diff-rendered state
    expect(
        ytext.delta.equals(YDeltaBuilder()
          ..insert('hello ')
          ..insert('world', null, {'delete': []})),
        isTrue);
    // applying the emitted diff to the old state yields the new state
    final old = YDeltaBuilder()..insert('hello ');
    old.apply(captured!);
    expect(old.equals(ytext.delta), isTrue);
  });

  test('testRdtConformsToRdtSchema', () {},
      skip: 'lib0 `\$rdt` schema checks are not part of the Dart port');

  test('testRdtDeltaFuzz (adapted to a flat YText)', () {
    final gen = Prng(42);
    final ydoc = YDoc();
    final root = ydoc.getText('root');
    for (var i = 0; i < 300; i++) {
      applyRandomTextOp(gen, root);
      expectCacheFresh(root, 'iter $i');
    }
  });

  test('testRdtDeltaSuggestionConvergence (adapted to a flat YText)', () {
    final r = init(users: 2, seed: 7);
    final d0 = r.users[0].doc;
    final d1 = r.users[1].doc;
    d0.getText('root').insert(0, 'shared baseline content');
    r.testConnector.flushAllMessages();
    // each replica diffs against its own fixed baseline clone
    d0.getText('root').useRenderer(createDiffRenderer(cloneDoc(d0), d0));
    d1.getText('root').useRenderer(createDiffRenderer(cloneDoc(d1), d1));
    final gen = Prng(7);
    for (var i = 0; i < 300; i++) {
      applyRandomTextOp(gen, gen.oneOf([d0, d1]).getText('root'));
      r.testConnector.flushAllMessages();
      final a = d0.getText('root').delta;
      final b = d1.getText('root').delta;
      // the suggestion view is replica-independent (embedded types are
      // distinct objects per replica: compare them by kind)
      expect(replicaIndependent(a.done()), replicaIndependent(b.done()),
          reason: 'converge iter $i');
      // and matches a fresh render
      expect(a.done(), d0.getText('root').toDelta(),
          reason: 'canonical iter $i');
    }
  });

  test('testRdtFormatRemovalDrift (adapted to a flat YText)', () {
    final gen = Prng(1); // fixed seed -> deterministic
    final docs = [YDoc(), YDoc()];
    final d0 = docs[0];
    final d1 = docs[1];
    void sync() {
      applyUpdate(d1, encodeStateAsUpdate(d0, d1.store.stateVector));
      applyUpdate(d0, encodeStateAsUpdate(d1, d0.store.stateVector));
    }

    d0.getText('root').insert(0, 'shared baseline content');
    sync();
    d0.getText('root').useRenderer(createDiffRenderer(cloneDoc(d0), d0));
    d1.getText('root').useRenderer(createDiffRenderer(cloneDoc(d1), d1));
    for (var i = 0; i < 40; i++) {
      applyRandomTextOp(gen, gen.oneOf(docs).getText('root'));
      sync();
      // read `.delta` every step so it is maintained incrementally
      expectCacheFresh(d0.getText('root'),
          'iter $i: maintained .delta drifted from a fresh render');
    }
  });

  test('testRdtFormatRebold', () {
    final doc = YDoc();
    final root = doc.getText('root');
    root.insert(0, 'abcdef');
    // diff against a baseline taken BEFORE formatting
    root.useRenderer(createDiffRenderer(cloneDoc(doc), doc));
    expect(root.delta.equals(YDeltaBuilder()..insert('abcdef')), isTrue);
    root.format(0, 6, {'bold': true}); // all bold
    root.format(2, 2, {'bold': null}); // un-bold "cd"
    root.format(2, 2, {'bold': true}); // re-bold "cd"
    expectCacheFresh(
        root, 'maintained .delta drifted from a fresh render after re-bold');
  });

  test('testRdtFormatEmbedInBold', () {
    final doc = YDoc();
    final root = doc.getText('root');
    root.insert(0, 'ab');
    root.useRenderer(createDiffRenderer(cloneDoc(doc), doc));
    expect(root.delta.equals(YDeltaBuilder()..insert('ab')), isTrue);
    root.format(0, 2, {'bold': true}); // bold "ab"
    root.insertEmbed(1, YText()); // an embed inside the bold run: "a<T>b"
    expectCacheFresh(root,
        'maintained .delta drifted from a fresh render after embed-in-bold');
  });

  test('testRdtFormatDeleteFormatted', () {
    final doc = YDoc();
    final root = doc.getText('root');
    root.insert(0, 'a');
    root.useRenderer(createDiffRenderer(cloneDoc(doc), doc));
    expect(root.delta.equals(YDeltaBuilder()..insert('a')), isTrue);
    root.format(0, 1, {'bold': true}); // bold "a"
    root.delete(0, 1); // delete "a"
    expectCacheFresh(root,
        'maintained .delta drifted from a fresh render after format+delete');
  });

  test('testRdtDeltaSanity (flat parts)', () {
    final ydoc = YDoc();
    final root = ydoc.getText('root');
    root.insert(0, 'hello');
    // (`root.setAttr('k', 'v')`: a YText has no map attributes in the port)
    expect(root.delta.equals(YDeltaBuilder()..insert('hello')), isTrue);
    expectCacheFresh(root);
    // nested child + ongoing edits keep delta == fresh render
    final child = YText();
    root.insertEmbed(5, child);
    child.insert(0, 'world');
    expectCacheFresh(root);
    child.insert(5, '!');
    root.delete(0, 1);
    expectCacheFresh(root);
    // the nested child's own cache is consistent too
    expectCacheFresh(child);
    expect(child.delta.equals(YDeltaBuilder()..insert('world!')), isTrue);
  });

  test('testRdtDeltaAttributionSanity', () {
    final ydoc = YDoc();
    final root = ydoc.getText('root');
    final v1 = cloneDoc(ydoc);
    final attributions = createContentMap<dynamic>();
    ydoc.onUpdateV1((update, origin, tr) {
      if (!tr.local) return;
      final uid = ydoc.clientId.toString();
      final cids = createContentIdsFromUpdate(update);
      insertIntoIdMap(
          attributions.inserts,
          createIdMapFromIdSet<dynamic>(
              cids.inserts, [createContentAttribute<dynamic>('insert', uid)]));
      insertIntoIdMap(
          attributions.deletes,
          createIdMapFromIdSet<dynamic>(
              cids.deletes, [createContentAttribute<dynamic>('delete', uid)]));
    });
    root.insert(0, 'hello'); // a suggestion relative to v1
    final uid = ydoc.clientId.toString();
    root.useRenderer(createDiffRenderer(v1, ydoc, attributions: attributions));
    expect(
        root.delta.equals(YDeltaBuilder()
          ..insert('hello', null, {
            'insert': [uid]
          })),
        isTrue);
    expectCacheFresh(root);
  });

  test('testRdtFormatAcrossSuggestionDeletedDrift', () {}, skip: _nested);
  test('testRdtDeltaThroughDeletedParent', () {}, skip: _nested);
  test('testRdtDeltaFreshTypeThroughDeletedParent', () {}, skip: _nested);
  test('testRdtDeltaSuggestedInsertThenDeleteInvisible', () {}, skip: _nested);

  test('testRdtDeltaFreshRangeAfterItemMerge', () {
    final doc = YDoc(clientId: 1);
    final sdoc = YDoc(clientId: 2);
    final renderer = createDiffRenderer(doc, sdoc,
        attributions: createContentMap<dynamic>());
    doc.getText('t').applyDelta([ins('XY')]);
    final ytype = sdoc.getText('t');
    ytype.useRenderer(renderer);
    expect(ytype.delta, isNotNull); // materialize the maintained cache
    var reacted = false;
    ytype.onDelta((change, _) {
      if (reacted || !jsonEncode(change).contains('"a"')) return;
      reacted = true;
      // nested transaction, cleaned up after the outer one
      sdoc.transact(() {
        ytype.applyDelta([retain(1), ins('b')]);
        ytype.applyDelta([del(2)]);
      });
    });
    // outer transaction: suggested insert 'a' at position 0
    ytype.applyDelta([ins('a')]);
    expect(reacted, isTrue);
    expectCacheFresh(ytype);
  });

  test('testRdtApplyDeltaModifyIntoTombstoneReturnsInverse', () {},
      skip: _rdtFixes);
  test('testRdtApplyDeltaDeleteInsideTombstoneInverse', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaFormatInsideTombstoneInverse', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaNodeFormatOnTombstoneInverse', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaMixedFixCoordinates', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaModifyAttrOnDeletedMapValue', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaInvisibleDeletedSilentNull', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaDirectGuardOnDeletedType', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaNestedTombstoneFixBubbles', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaPureDeleteOverTombstoneNoFix', () {}, skip: _rdtFixes);
  test('testRdtApplyDeltaDeleteMidStruckChunkKeepsCursorSync', () {},
      skip: _rdtFixes);
  test('testRdtDeltaThroughDeletedAttrValue', () {}, skip: _nested);
  test('testRdtDeltaFormatThroughDeletedParent', () {}, skip: _nested);
  test('testRdtNoDeltaThroughDeletedParentPlainDoc', () {}, skip: _nested);
  test('testRdtDeletedTypeWithOwnRendererFires', () {}, skip: _nested);
  test('testRdtDeletedSubtreeUndoScope', () {}, skip: _nested);
  test('testRdtAcceptingNodeInsertCacheDrift', () {}, skip: _nested);
  test('testRdtAcceptingNodeInsertRenderedAsSuggestion', () {}, skip: _nested);
  test('testRdtPartialAcceptKeepsPendingChildSuggestions', () {},
      skip: _nested);

  test('testRdtBaseInsertIntoOverlappingFormatRangeCacheDrift', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('abc')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull); // materialize the maintained cache
    // suggested strong on 'a'
    p.st.applyDelta([
      retain(1, {'strong': {}})
    ]);
    // base strong over all of 'abc'
    p.bt.applyDelta([
      retain(3, {'strong': {}})
    ]);
    // plain base insert between 'b' and 'c'
    p.bt.applyDelta([retain(2), ins('x')]);
    expectCacheFresh(p.st);
  });

  test('testRdtSuggestedInsertUnderTwoKeySuggestedFormatsCacheDrift', () {
    final p = suggestionPair(1, 0);
    p.bt.applyDelta([ins('abcd')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // two overlapping suggested formats
    p.st.applyDelta([
      retain(2, {'em': {}})
    ]);
    p.st.applyDelta([
      retain(4, {'strong': {}})
    ]);
    // base strong over 'ab'
    p.bt.applyDelta([
      retain(2, {'strong': {}})
    ]);
    // suggested insert inside the em range
    p.st.applyDelta([retain(1), ins('x')]);
    expectCacheFresh(
        p.st,
        'maintained .delta must equal a fresh render after a suggested insert '
        'under a two-key suggested format context');
  });

  test('testRdtFormattedBaseInsertUnderTwoKeySuggestedFormatsCacheDrift', () {
    final p = suggestionPair(1, 0);
    p.bt.applyDelta([ins('ab')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    p.st.applyDelta([
      retain(2, {'em': {}})
    ]);
    p.st.applyDelta([
      retain(1, {'strong': {}})
    ]);
    // base em on 'a' only
    p.bt.applyDelta([
      retain(1, {'em': {}})
    ]);
    // base insert formatted with the OTHER suggested key
    p.bt.applyDelta([
      ins('x', {'strong': {}})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtBaseFormatEndingInsideSuggestedFormatRangeFormatValueCacheDrift',
      () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('ab')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // pre-existing base em on 'b'
    p.bt.applyDelta([
      retain(1),
      retain(1, {'em': {}})
    ]);
    // plain base append after the em run
    p.bt.applyDelta([retain(2), ins('xx')]);
    // suggested em over the appended 'xx'
    p.st.applyDelta([
      retain(2),
      retain(2, {'em': {}})
    ]);
    // base em over 'abx'
    p.bt.applyDelta([
      retain(3, {'em': {}})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtSuggestedRemovalOfOverriddenBaseFormatCacheDrift', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('ab')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // base em over all of 'ab'
    p.bt.applyDelta([
      retain(2, {'em': {}})
    ]);
    // suggested override of the base format value on 'b'
    p.st.applyDelta([
      retain(1),
      retain(1, {
        'em': {'x': 1}
      })
    ]);
    // suggested removal of em on 'b'
    p.st.applyDelta([
      retain(1),
      retain(1, {'em': null})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtStagedSuggestedUnformatOfBaseFormatCacheDrift', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('ab')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // base em over all of 'ab'
    p.bt.applyDelta([
      retain(2, {'em': {}})
    ]);
    // suggested unformat of the same key, staged left-to-right
    p.st.applyDelta([
      retain(1, {'em': null})
    ]);
    p.st.applyDelta([
      retain(1),
      retain(1, {'em': null})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtAcceptAllOfSameValueSuggestedFormatCacheDrift', () {
    final p = suggestionPair(0, 1);
    // committed strong on 'a', plain 'b'
    p.bt.applyDelta([
      ins('a', {'strong': {}}),
      ins('b')
    ]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // suggested strong on the adjacent 'b' - same key and value
    p.st.applyDelta([
      retain(1),
      retain(1, {'strong': {}})
    ]);
    expectCacheFresh(p.st, 'suggested format itself is consistent');
    p.renderer.acceptAllChanges();
    expectCacheFresh(p.st);
  });

  test('testRdtRejectAllOverlappingSameKeyFormatProvenanceResidual', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('ab')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // suggested strong on 'a'
    p.st.applyDelta([
      retain(1, {'strong': {}})
    ]);
    // base strong over all of 'ab'
    p.bt.applyDelta([
      retain(2, {'strong': {}})
    ]);
    expectCacheFresh(p.st, 'consistent before the reject');
    p.renderer.rejectAllChanges();
    expectCacheFresh(p.st);
  });

  test('testRdtSplitFormatMarkerPairPartialAcceptThenUnformatCacheDrift', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('AB')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // two different-key suggested formats on 'A'
    p.st.applyDelta([
      retain(1, {'em': {}})
    ]);
    p.st.applyDelta([
      retain(1, {'strong': {}})
    ]);
    // accept ONLY the em close marker (clock 1)
    p.renderer.acceptChanges(const YId(1, 1), const YId(1, 1));
    expectCacheFresh(
        p.st, 'consistent immediately after the marker-splitting accept');
    // suggested unformat of 'A'
    p.st.applyDelta([
      retain(1, {'em': null})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtPartialAcceptSkippingUnformatOpenMarkerCacheDrift', () {
    final p = suggestionPair(0, 1);
    p.bt.applyDelta([ins('abc')]);
    p.st.useRenderer(p.renderer);
    expect(p.st.delta, isNotNull);
    // committed base strong over all of 'abc'
    p.bt.applyDelta([
      retain(3, {'strong': {}})
    ]);
    // suggested unformat of the base strong on 'b'
    p.st.applyDelta([
      retain(1),
      retain(1, {'strong': null})
    ]);
    // second suggested format (different key) on the same 'b'
    p.st.applyDelta([
      retain(1),
      retain(1, {'em': {}})
    ]);
    expectCacheFresh(p.st, 'consistent before the accept');
    // PARTIAL accept of only clock 1
    p.renderer.acceptChanges(const YId(1, 1), const YId(1, 1));
    expectCacheFresh(p.st, 'consistent after the partial accept');
    // suggested removal of the em
    p.st.applyDelta([
      retain(1),
      retain(1, {'em': null})
    ]);
    expectCacheFresh(p.st);
  });

  test('testRdtBaseUnformatInsideBlockDeletedParagraphCacheDrift', () {},
      skip: _nested);
  test(
      'testRdtBaseFormatClearInsideSuggestionDeletedParagraphCacheDrift', () {},
      skip: _nested);

  test('testAttributionRendererActiveChangesInDiff', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hella');
    final state1 = createContentIdsFromDoc(ydoc, true);
    ytext.applyDelta([retain(4), del(1), ins('o!')]);
    final state2 = createContentIdsFromDoc(ydoc, true);
    ytext.applyDelta([retain(5), del(1), ins(' world')]);
    // state3 captures the *visible* content
    final state3 = createContentIdsFromDoc(ydoc, false);
    ytext.applyDelta([del(11), ins('42')]);
    // render the active changes between state 1 and 2 within state 3
    final attrs = createContentMapFromContentIds<dynamic>(
        intersectContentIds(excludeContentIds(state2, state1), state3), [], []);
    final renderer =
        createAttributionsRenderer(attrs, renderedContent: state3.inserts);
    final attrDelta = ytext.toDelta(renderer: renderer);
    expect(
        attrDelta,
        (YDeltaBuilder()
              ..insert('hell')
              ..insert('a', null, {'delete': []})
              ..insert('o', null, {'insert': []})
              ..insert(' world'))
            .done());
  });

  group('DiffRenderer workflows', () {
    test('suggestion mode off syncs local changes to the base doc', () {
      final base = YDoc(clientId: 0);
      final sugg = YDoc(clientId: 1);
      final renderer = createDiffRenderer(base, sugg);
      base.getText('t').insert(0, 'hello');
      expect(sugg.getText('t').text, 'hello'); // base flows into sugg
      // local changes flow into the base doc while suggestion mode is off
      renderer.suggestionMode = false;
      sugg.getText('t').insert(0, '>');
      expect(base.getText('t').text, '>hello');
      expect(sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('>hello')).done());
      // ... and stay suggestions otherwise
      renderer.suggestionMode = true;
      sugg.getText('t').insert(6, ' world');
      expect(base.getText('t').text, '>hello');
      expect(
          sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()
                ..insert('>hello')
                ..insert(' world', null, {'insert': []}))
              .done());
      renderer.acceptAllChanges();
      expect(base.getText('t').text, '>hello world');
      expect(sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('>hello world')).done());
      renderer.destroy();
    });

    test('rejectChanges reverts a suggestion in both docs', () {
      final base = YDoc(clientId: 0);
      final sugg = YDoc(clientId: 1);
      final renderer = createDiffRenderer(base, sugg);
      base.getText('t').insert(0, 'ab');
      sugg.getText('t').insert(1, 'X');
      expect(sugg.getText('t').text, 'aXb');
      renderer.rejectChanges(const YId(1, 0));
      expect(sugg.getText('t').text, 'ab');
      expect(base.getText('t').text, 'ab');
      expect(sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('ab')).done());
    });

    test('rejectAllChanges restores suggested deletions', () {
      final base = YDoc(clientId: 0);
      final sugg = YDoc(clientId: 1);
      final renderer = createDiffRenderer(base, sugg);
      base.getText('t').insert(0, 'hello world');
      sugg.getText('t').delete(5, 6);
      expect(
          sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()
                ..insert('hello')
                ..insert(' world', null, {'delete': []}))
              .done());
      renderer.rejectAllChanges();
      expect(base.getText('t').text, 'hello world');
      expect(sugg.getText('t').text, 'hello world');
      expect(sugg.getText('t').toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('hello world')).done());
    });

    test('array and map render through the diff renderer', () {
      final v1 = YDoc(clientId: 0);
      v1.getArray('a').insert(0, [1, 2, 3]);
      v1.getMap('m').set('k', 1);
      final ydoc = cloneDoc(v1, clientId: 1);
      ydoc.getArray('a').delete(1, 1);
      ydoc.getArray('a').insert(2, ['x']);
      ydoc.getMap('m').set('k', 2);
      ydoc.getMap('m').set('n', 3);
      final renderer = createDiffRenderer(v1, ydoc);
      expect(
          ydoc.getArray('a').toDelta(renderer: renderer),
          (YDeltaBuilder()
                ..insert([1])
                ..insert([2], null, {'delete': []})
                ..insert([3])
                ..insert(['x'], null, {'insert': []}))
              .done());
      expect(ydoc.getMap('m').toDelta(renderer: renderer), {
        'k': {
          'type': 'insert',
          'value': 2,
          'attribution': {'insert': []}
        },
        'n': {
          'type': 'insert',
          'value': 3,
          'attribution': {'insert': []}
        },
      });
    });

    test('maintained array and map caches follow the renderer', () {
      final v1 = YDoc(clientId: 0);
      v1.getArray('a').insert(0, [1, 2]);
      final ydoc = cloneDoc(v1, clientId: 1);
      final renderer = createDiffRenderer(v1, ydoc);
      final array = ydoc.getArray('a')..useRenderer(renderer);
      final map = ydoc.getMap('m')..useRenderer(renderer);
      expect(array.delta.done(), array.toDelta());
      expect(map.delta, map.toDelta());
      array.insert(1, ['x']);
      array.delete(0, 1);
      map.set('a', 1);
      map.set('b', 2);
      map.delete('a');
      expect(array.delta.done(), array.toDelta());
      expect(map.delta, map.toDelta());
      renderer.acceptAllChanges();
      expect(array.delta.done(), array.toDelta());
      expect(map.delta, map.toDelta());
      expect(array.toDelta(), (YDeltaBuilder()..insert(['x', 2])).done());
    });
  });
}
