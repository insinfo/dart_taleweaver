// Port of referencias/yjs-main/tests/y-text.tests.js.
//
// lib0 `delta` values are represented as Quill-style op lists
// (`{'insert': ..., 'attributes': ...}`, `{'retain': n}`, `{'delete': n}`),
// which is what the Dart [YText.toDelta] / [YEvent.delta] produce.
import 'dart:math' as math;

import 'package:taleweaver/src/yjs/diff_renderer.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/ids.dart';
import 'package:taleweaver/src/yjs/meta.dart';
import 'package:taleweaver/src/yjs/renderer.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/snapshot.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';
import 'yjs_text_parity_data.dart';

Map<String, Object?> ins(Object? value, [Map<String, Object?>? attrs]) => {
      'insert': value,
      if (attrs != null) 'attributes': attrs,
    };

Map<String, Object?> retain(int n, [Map<String, Object?>? attrs]) => {
      'retain': n,
      if (attrs != null) 'attributes': attrs,
    };

Map<String, Object?> del(int n) => {'delete': n};

/// True when every clock of [client] in [from, to) is deleted.
bool allDeleted(YDoc doc, int client, int from, int to) =>
    doc.store.deleteSet.covers(client, from, to - from);

const largeDocumentSize = 100000;

void main() {
  test('testDeltaBug', () {
    final ytext = YDoc().getText('');
    ytext.applyDelta(deltaBugInitial);
    ytext.applyDelta([retain(12), ins('-')]);
    ytext.applyDelta([retain(13), ins(' ')]);
    ytext.applyDelta([
      retain(12),
      del(2),
      retain(1, {
        'table-cell-line': null,
        'list': {
          'rowspan': '1',
          'colspan': '1',
          'row': 'row-pflz90',
          'cell': 'cell-20b0j9',
          'list': 'bullet'
        }
      }),
    ]);
    expect(ytext.toDelta(), deltaBugExpected);
  });

  test('testDeltaBug2', () {
    final ytext = YDoc().getText('id');
    ytext.applyDelta(deltaBug2Initial);
    ytext.applyDelta([
      retain(90),
      del(4),
      retain(1, {
        'layout': null,
        'layout-width': null,
        'block-id': 'block-9d6566a1-be55-4e20-999a-b990bc15e143'
      }),
    ]);
    expect(ytext.toDelta()[40], {
      'insert': '\n',
      'attributes': {'block-id': 'block-9d6566a1-be55-4e20-999a-b990bc15e143'}
    });
  });

  test('testDeltaAfterConcurrentFormatting', () {
    final r = init(users: 2);
    r.text0.insert(0, 'abcde');
    r.testConnector.flushAllMessages();
    r.text0.format(0, 3, {'bold': true});
    r.text1.format(2, 2, {'bold': true});
    final deltas = <List<Map<String, dynamic>>>[];
    r.text1.observe((event) {
      if (event.delta.isNotEmpty) deltas.add(event.delta);
    });
    r.testConnector.flushAllMessages();
    expect(deltas, hasLength(1));
    expect(deltas[0], [
      retain(2, {'bold': true}),
      retain(1),
      retain(1, {'bold': null}),
    ]);
  });

  test('testBasicInsertAndDelete', () {
    final r = init(users: 2);
    final text0 = r.text0;
    List<Map<String, dynamic>>? eventDelta;
    text0.observe((event) => eventDelta = event.delta);
    text0.delete(0, 0);
    text0.insert(0, 'abc');
    expect(text0.toString(), 'abc');
    expect(eventDelta, [ins('abc')]);
    text0.delete(0, 1);
    expect(text0.toString(), 'bc');
    expect(eventDelta, [del(1)]);
    text0.delete(1, 1);
    expect(text0.toString(), 'b');
    expect(eventDelta, [retain(1), del(1)]);
    r.users[0].doc.transact(() {
      text0.insert(0, '1');
      text0.delete(0, 1);
    });
    expect(eventDelta, isEmpty);
    compare(r.users);
  });

  test('testBasicFormat', () {
    final r = init(users: 2);
    final text0 = r.text0;
    List<Map<String, dynamic>>? eventDelta;
    text0.observe((event) => eventDelta = event.delta);
    text0.insert(0, 'abc', {'bold': true});
    expect(text0.toString(), 'abc');
    expect(text0.toDelta(), [
      ins('abc', {'bold': true})
    ]);
    expect(eventDelta, [
      ins('abc', {'bold': true})
    ]);
    text0.delete(0, 1);
    expect(text0.toString(), 'bc');
    expect(text0.toDelta(), [
      ins('bc', {'bold': true})
    ]);
    expect(eventDelta, [del(1)]);
    text0.delete(1, 1);
    expect(text0.toString(), 'b');
    expect(text0.toDelta(), [
      ins('b', {'bold': true})
    ]);
    expect(eventDelta, [retain(1), del(1)]);
    text0.insert(0, 'z', {'bold': true});
    expect(text0.toString(), 'zb');
    expect(text0.toDelta(), [
      ins('zb', {'bold': true})
    ]);
    expect(eventDelta, [
      ins('z', {'bold': true})
    ]);
    text0.insert(0, 'y');
    expect(text0.toString(), 'yzb');
    expect(text0.toDelta(), [
      ins('y'),
      ins('zb', {'bold': true})
    ]);
    expect(eventDelta, [ins('y')]);
    text0.format(0, 2, {'bold': null});
    expect(text0.toString(), 'yzb');
    expect(text0.toDelta(), [
      ins('yz'),
      ins('b', {'bold': true})
    ]);
    expect(eventDelta, [
      retain(1),
      retain(1, {'bold': null})
    ]);
    compare(r.users);
  });

  test('testFalsyFormats', () {
    final r = init(users: 2);
    final text0 = r.text0;
    List<Map<String, dynamic>>? d;
    text0.observe((event) => d = event.delta);
    text0.insert(0, 'abcde', {'falsy': false});
    expect(text0.toDelta(), [
      ins('abcde', {'falsy': false})
    ]);
    expect(d, [
      ins('abcde', {'falsy': false})
    ]);
    text0.format(1, 3, {'falsy': true});
    expect(text0.toDelta(), [
      ins('a', {'falsy': false}),
      ins('bcd', {'falsy': true}),
      ins('e', {'falsy': false}),
    ]);
    expect(d, [
      retain(1),
      retain(3, {'falsy': true})
    ]);
    text0.format(2, 1, {'falsy': false});
    expect(text0.toDelta(), [
      ins('a', {'falsy': false}),
      ins('b', {'falsy': true}),
      ins('c', {'falsy': false}),
      ins('d', {'falsy': true}),
      ins('e', {'falsy': false}),
    ]);
    expect(d, [
      retain(2),
      retain(1, {'falsy': false})
    ]);
    compare(r.users);
  });

  test('testMultilineFormat', () {
    final testText = YDoc().getText('test');
    testText.insert(0, 'Test\nMulti-line\nFormatting');
    testText.applyDelta([
      retain(4, {'bold': true}),
      retain(1),
      retain(10, {'bold': true}),
      retain(1),
      retain(10, {'bold': true}),
    ]);
    expect(testText.toDelta(), [
      ins('Test', {'bold': true}),
      ins('\n'),
      ins('Multi-line', {'bold': true}),
      ins('\n'),
      ins('Formatting', {'bold': true}),
    ]);
  });

  test('testNotMergeEmptyLinesFormat', () {
    final testText = YDoc().getText('test');
    testText.applyDelta([
      ins('Text'),
      ins('\n', {'title': true}),
      ins('\nText'),
      ins('\n', {'title': true}),
    ]);
    expect(testText.toDelta(), [
      ins('Text'),
      ins('\n', {'title': true}),
      ins('\nText'),
      ins('\n', {'title': true}),
    ]);
  });

  test('testPreserveAttributesThroughDelete', () {
    final testText = YDoc().getText('test');
    testText.applyDelta([
      ins('Text'),
      ins('\n', {'title': true}),
      ins('\n'),
    ]);
    testText.applyDelta([
      retain(4),
      del(1),
      retain(1, {'title': true}),
    ]);
    expect(testText.toDelta(), [
      ins('Text'),
      ins('\n', {'title': true}),
    ]);
  });

  test('testGetDeltaWithEmbeds', () {
    final r = init(users: 1);
    r.text0.applyDelta([
      ins({'linebreak': 's'})
    ]);
    expect(r.text0.toDelta(), [
      ins({'linebreak': 's'})
    ]);
  });

  test('testTypesAsEmbed', () {
    final r = init(users: 2);
    r.text0.applyDelta([ins(YMap()..set('key', 'val'))]);
    expect(deltaJson(r.text0), [
      ins({'key': 'val'})
    ]);
    var firedEvent = false;
    r.text1.observe((event) {
      expect(event.delta, hasLength(1));
      expect((event.delta.single['insert'] as YMap).toJson(), {'key': 'val'});
      firedEvent = true;
    });
    r.testConnector.flushAllMessages();
    expect(deltaJson(r.text1), [
      ins({'key': 'val'})
    ]);
    expect(firedEvent, isTrue);
  });

  test('testSnapshot', () {
    final r = init(users: 1);
    final doc0 = r.users[0].doc;
    final text0 = r.text0;
    text0.applyDelta([ins('abcd')]);
    final snapshot1 = createSnapshot(doc0);
    text0.applyDelta([retain(1), ins('x'), del(1)]);
    final snapshot2 = createSnapshot(doc0);
    text0.applyDelta([retain(2), del(3), ins('x'), del(1)]);
    expect(createDocFromSnapshot(doc0, snapshot1).getText('text').toDelta(),
        [ins('abcd')]);
    expect(createDocFromSnapshot(doc0, snapshot2).getText('text').toDelta(),
        [ins('axcd')]);
    // the v14 snapshot renderers (the Dart port never gc's: `gc = false`)
    final state1 = text0.toDelta(renderer: createSnapshotRenderer(snapshot1));
    expect(state1, (YDeltaBuilder()..insert('abcd')).done());
    final state2 = text0.toDelta(renderer: createSnapshotRenderer(snapshot2));
    expect(state2, (YDeltaBuilder()..insert('axcd')).done());
    final state2Diff =
        text0.toDelta(renderer: createSnapshotRenderer(snapshot1, snapshot2));
    expect(
        state2Diff,
        (YDeltaBuilder()
              ..insert('a')
              ..insert('x', null, {'insert': []})
              ..insert('b', null, {'delete': []})
              ..insert('cd'))
            .done());
  });

  test('testSnapshotDeleteAfter', () {
    final r = init(users: 1);
    final doc0 = r.users[0].doc;
    r.text0.applyDelta([ins('abcd')]);
    final snapshot1 = createSnapshot(doc0);
    r.text0.applyDelta([retain(4), ins('e')]);
    expect(createDocFromSnapshot(doc0, snapshot1).getText('text').toDelta(),
        [ins('abcd')]);
    final state1 = r.text0.toDelta(renderer: createSnapshotRenderer(snapshot1));
    expect(state1, (YDeltaBuilder()..insert('abcd')).done());
  });

  test('testDeltaCompare', () {
    final r = init(users: 1);
    r.text0.insert(0, 'abc', {'bold': true});
    expect(r.text0.toDelta(), [
      ins('abc', {'bold': true})
    ]);
  });

  test('testToDeltaEmbedAttributes', () {
    final r = init(users: 1);
    r.text0.insert(0, 'ab', {'bold': true});
    r.text0.insertEmbed(1, {'image': 'imageSrc.png'}, {'width': 100});
    expect(r.text0.toDelta(), [
      ins('a', {'bold': true}),
      ins({'image': 'imageSrc.png'}, {'width': 100}),
      ins('b', {'bold': true}),
    ]);
  });

  test('testToDeltaEmbedNoAttributes', () {
    final r = init(users: 1);
    r.text0.insert(0, 'ab', {'bold': true});
    r.text0.insertEmbed(1, {'image': 'imageSrc.png'});
    expect(r.text0.toDelta(), [
      ins('a', {'bold': true}),
      ins({'image': 'imageSrc.png'}),
      ins('b', {'bold': true}),
    ]);
  });

  test('testFormattingRemoved', () {
    // TS asserts a single (merged, deleted) child item: the format markers
    // must be deleted together with the formatted text.
    final r = init(users: 1);
    final doc = r.users[0].doc;
    r.text0.insert(0, 'ab', {'bold': true});
    r.text0.delete(0, 2);
    expect(allDeleted(doc, 0, 0, doc.store.getClock(0)), isTrue);
  });

  test('testFormattingRemovedInMidText', () {
    // TS asserts three children: '12', the deleted formatted run (markers
    // included) and '34'.
    final r = init(users: 1);
    final doc = r.users[0].doc;
    r.text0.insert(0, '1234');
    r.text0.insert(2, 'ab', {'bold': true});
    r.text0.delete(2, 2);
    expect(allDeleted(doc, 0, 4, doc.store.getClock(0)), isTrue);
    expect(doc.store.deleteSet.has(0, 0), isFalse);
    expect(r.text0.toDelta(), [ins('1234')]);
  });

  test('testFormattingDeltaUnnecessaryAttributeChange', () {
    final r = init(users: 2);
    r.text0.insert(0, '\n', {
      'PARAGRAPH_STYLES': 'normal',
      'LIST_STYLES': 'bullet',
    });
    r.text0.insert(1, 'abc', {'PARAGRAPH_STYLES': 'normal'});
    r.testConnector.flushAllMessages();
    final deltas = <List<Map<String, dynamic>>>[];
    r.text0.observe((event) => deltas.add(event.delta));
    r.text1.observe((event) => deltas.add(event.delta));
    r.text1.format(0, 1, {'LIST_STYLES': 'number'});
    r.testConnector.flushAllMessages();
    final filtered = deltas.where((d) => d.isNotEmpty).toList();
    expect(filtered, hasLength(2));
    expect(filtered[0], [
      retain(1, {'LIST_STYLES': 'number'})
    ]);
    expect(filtered[0], filtered[1]);
  });

  test('testInsertAndDeleteAtRandomPositions', () {
    // TS: N = 10000; reduced to keep the VM suite fast.
    const n = 2000;
    final r = init(users: 1);
    final text0 = r.text0;
    final gen = Prng(7);
    text0.insert(0, gen.word(n ~/ 2, n ~/ 2));
    var expected = text0.toString();
    for (var i = 0; i < n; i++) {
      final pos = gen.int32(0, text0.length);
      if (gen.boolean()) {
        final word = gen.word(0, gen.int32(1, 5));
        text0.insert(pos, word);
        expected = expected.substring(0, pos) + word + expected.substring(pos);
      } else {
        final len = gen.int32(0, math.min(3, text0.length - pos));
        text0.delete(pos, len);
        expected = expected.substring(0, pos) + expected.substring(pos + len);
      }
    }
    expect(text0.toString(), expected);
  });

  test('testAppendChars', () {
    // TS: N = 10000; reduced to keep the VM suite fast.
    const n = 2000;
    final r = init(users: 1);
    for (var i = 0; i < n; i++) {
      r.text0.insert(r.text0.length, 'a');
    }
    expect(r.text0.length, n);
  });

  test('testLargeFragmentedDocument', () {
    // TS: 100000 items; reduced to keep the VM suite fast.
    const itemsToInsert = 2000;
    final doc1 = YDoc();
    final text0 = doc1.getText('txt');
    doc1.transact(() {
      for (var i = 0; i < itemsToInsert; i++) {
        text0.insert(0, '0');
      }
    });
    final update = encodeStateAsUpdateV2(doc1);
    final doc2 = YDoc();
    applyUpdateV2(doc2, update);
    expect(doc2.getText('txt').toString(), '0' * itemsToInsert);
  });

  test('testIncrementalUpdatesPerformanceOnLargeFragmentedDocument', () {
    // TS: 100000 items; reduced to keep the VM suite fast.
    const itemsToInsert = 1000;
    final updates = <List<int>>[];
    final doc1 = YDoc();
    final text0 = doc1.getText('txt');
    late YStateVector before;
    doc1.onBeforeTransaction((_) => before = doc1.store.stateVector);
    doc1.onAfterTransaction(
        (_) => updates.add(encodeStateAsUpdate(doc1, before)));
    for (var i = 0; i < itemsToInsert; i++) {
      text0.insert(0, '0');
    }
    final merged = mergeUpdates(updates);
    final fromMerged = YDoc();
    applyUpdate(fromMerged, merged);
    expect(fromMerged.getText('txt').toString(), '0' * itemsToInsert);
    final ydoc = YDoc();
    for (final update in updates) {
      applyUpdate(ydoc, update);
    }
    expect(ydoc.getText('txt').toString(), '0' * itemsToInsert);
  });

  test('testSplitSurrogateCharacter', () {
    {
      final r = init(users: 2);
      r.users[1].disconnect();
      r.text0.insert(0, '👾');
      r.text0.insert(1, 'hi!');
      compare(r.users);
    }
    {
      final r = init(users: 2);
      r.users[1].disconnect();
      r.text0.insert(0, '👾👾');
      r.text0.delete(1, 2);
      compare(r.users);
    }
    {
      final r = init(users: 2);
      r.users[1].disconnect();
      r.text0.insert(0, '👾👾');
      r.text0.format(1, 2, {'bold': true});
      compare(r.users);
    }
  });

  test('testSearchMarkerBug1', () {
    final r = init(users: 2);
    final doc0 = r.users[0].doc;
    final doc1 = r.users[1].doc;
    doc0.onUpdate((_, __) {
      final update = encodeStateAsUpdate(doc0);
      doc0.transact(() => applyUpdate(doc0, update));
      doc1.transact(() => applyUpdate(doc1, update));
    });
    final text0 = r.text0, text1 = r.text1;
    text0.insert(0, 'a_a');
    r.testConnector.flushAllMessages();
    text0.insert(2, 's');
    r.testConnector.flushAllMessages();
    text1.insert(3, 'd');
    r.testConnector.flushAllMessages();
    text0.delete(0, 5);
    r.testConnector.flushAllMessages();
    text0.insert(0, 'a_a');
    r.testConnector.flushAllMessages();
    text0.insert(2, 's');
    r.testConnector.flushAllMessages();
    text1.insert(3, 'd');
    r.testConnector.flushAllMessages();
    expect(text0.toString(), text1.toString());
    expect(text0.toString(), 'a_sda');
    compare(r.users);
  });

  // TS uses the default root name `''`; the Dart port reserves an empty
  // parent name for "parent inferred from origin", so a named root is used.
  test('testFormattingBug', () {
    final ydoc1 = YDoc();
    final ydoc2 = YDoc();
    final text1 = ydoc1.getText('text');
    text1.insert(0, '\n\n\n');
    text1.format(0, 3, {'url': 'http://example.com'});
    ydoc1.getText('text').format(1, 1, {'url': 'http://docs.yjs.dev'});
    applyUpdate(ydoc2, encodeStateAsUpdate(ydoc1));
    final text2 = ydoc2.getText('text');
    final expected = [
      ins('\n', {'url': 'http://example.com'}),
      ins('\n', {'url': 'http://docs.yjs.dev'}),
      ins('\n', {'url': 'http://example.com'}),
    ];
    expect(text1.toDelta(), expected);
    expect(text2.toDelta(), text1.toDelta());
  });

  test('testDeleteFormatting', () {
    final doc = YDoc();
    final text = doc.getText('text');
    text.insert(0, 'Attack ships on fire off the shoulder of Orion.');
    final doc2 = YDoc();
    final text2 = doc2.getText('text');
    applyUpdate(doc2, encodeStateAsUpdate(doc));
    text.format(13, 7, {'bold': true});
    applyUpdate(doc2, encodeStateAsUpdate(doc));
    text.format(16, 4, {'bold': null});
    applyUpdate(doc2, encodeStateAsUpdate(doc));
    final expected = [
      ins('Attack ships '),
      ins('on ', {'bold': true}),
      ins('fire off the shoulder of Orion.'),
    ];
    expect(text.toDelta(), expected);
    expect(text2.toDelta(), expected);
  });

  group('random text', () {
    var charCounter = 0;
    final textChanges = <RandomMod>[
      (y, gen) {
        final ytext = y.text;
        final insertPos = gen.int32(0, ytext.length);
        final text = '${charCounter++}${gen.word()}';
        final prevText = ytext.toString();
        ytext.insert(insertPos, text);
        expect(
            ytext.toString(),
            prevText.substring(0, insertPos) +
                text +
                prevText.substring(insertPos));
      },
      (y, gen) {
        final ytext = y.text;
        final contentLen = ytext.toString().length;
        final insertPos = gen.int32(0, contentLen);
        final overwrite = math.min(gen.int32(0, contentLen - insertPos), 2);
        final prevText = ytext.toString();
        ytext.delete(insertPos, overwrite);
        expect(
            ytext.toString(),
            prevText.substring(0, insertPos) +
                prevText.substring(insertPos + overwrite));
      },
    ];
    // `cleanupYTextFormatting(...) === 0` is not checked: the Dart port has
    // no formatting-cleanup pass to count.
    for (final n in [5, 30, 40, 50, 70, 90, 300]) {
      test('testRepeatGenerateTextChanges$n', () {
        applyRandomTests(textChanges, n, seed: n);
      });
    }

    const marks = [
      {'bold': true},
      {'italic': true},
      {'italic': true, 'color': '#888'},
    ];
    const marksChoices = <Map<String, Object?>?>[null, ...marks];
    final qChanges = <RandomMod>[
      (y, gen) {
        final ytext = y.text;
        final insertPos = gen.int32(0, ytext.length);
        final attrs = gen.oneOf(marksChoices);
        ytext.insert(insertPos, '${charCounter++}${gen.word()}', attrs);
      },
      (y, gen) {
        final ytext = y.text;
        final insertPos = gen.int32(0, ytext.length);
        if (gen.boolean()) {
          ytext.insertEmbed(insertPos, {
            'image': 'https://user-images.githubusercontent.com/5553757/'
                '48975307-61efb100-f06d-11e8-9177-ee895e5916e5.png'
          });
        } else {
          ytext.insertEmbed(
              insertPos, YArray()..insert(0, [gen.word(), gen.word()]));
        }
      },
      (y, gen) {
        final ytext = y.text;
        final contentLen = ytext.length;
        final insertPos = gen.int32(0, contentLen);
        final overwrite = math.min(gen.int32(0, contentLen - insertPos), 2);
        ytext.delete(insertPos, overwrite);
      },
      (y, gen) {
        final ytext = y.text;
        final contentLen = ytext.length;
        final insertPos = gen.int32(0, contentLen);
        final overwrite = math.min(gen.int32(0, contentLen - insertPos), 2);
        ytext.format(insertPos, overwrite, gen.oneOf(marks));
      },
      (y, gen) {
        final ytext = y.text;
        final insertPos = gen.int32(0, ytext.length);
        final text = '${charCounter++}${gen.word()}';
        ytext.applyDelta([
          retain(insertPos),
          ins(text),
          ins('\n', {'code-block': true}),
        ]);
      },
      (y, gen) {
        final ytext = y.text;
        final contentLen = ytext.length;
        var currentPos = math.max(0, gen.int32(0, contentLen - 1));
        final d = <Map<String, Object?>>[retain(currentPos)];
        for (var i = 0; i < 7 && currentPos < contentLen; i++) {
          switch (gen.int32(0, 2)) {
            case 0:
              final n = math.min(gen.int32(0, contentLen - currentPos), 5);
              d.add(retain(n, gen.oneOf(marks)));
              currentPos += n;
            case 1:
              d.add(ins(gen.word(1, 3), gen.oneOf(marksChoices)));
            default:
              final n = math.min(gen.int32(0, contentLen - currentPos), 10);
              d.add(del(n));
              currentPos += n;
          }
        }
        ytext.applyDelta(d);
      },
    ];
    for (final n in [1, 2, 3, 30, 40, 70, 100, 300]) {
      test('testRepeatGenerateQuillChanges$n', () {
        applyRandomTests(qChanges, n, seed: n);
      });
    }
    test('testRepeatGenerateQuillChanges2Repeat', () {
      // TS repeats 1000 times; 100 distinct seeds here.
      for (var i = 0; i < 100; i++) {
        applyRandomTests(qChanges, 2, seed: 1000 + i);
      }
    });
  });

  test('testBestCase', () {
    const n = largeDocumentSize;
    const id = YId(0, 0);
    final items = List<YItem?>.filled(n, null);
    final sw = Stopwatch()..start();
    // Dart [YItem]s are not linked (the type keeps its own item list), so
    // only the item allocation + `rightOrigin` wiring is measured.
    YItem? prevItem;
    for (var i = 0; i < n; i++) {
      final item = YItem(const YId(0, 0), 1, 'a',
          rightOrigin: prevItem != null ? id : null, parent: '');
      items[i] = item;
      prevItem = item;
    }
    print('time to create $n items in the best case: '
        '${sw.elapsedMilliseconds}ms');
    sw.reset();
    final newArray = List<YItem?>.filled(n, null);
    for (var i = 0; i < n; i++) {
      newArray[i] = items[i];
    }
    print('time to copy $n items to new Array: ${sw.elapsedMilliseconds}ms');
    expect(newArray.last, same(items.last));
  });

  YAttributionsRenderer attributionsOf(YTransaction tr) =>
      YAttributionsRenderer(createContentMap<dynamic>(
          createIdMapFromIdSet<dynamic>(tr.insertSet, []),
          createIdMapFromIdSet<dynamic>(tr.deleteSet, [])));

  test('testAttributedContent', () {
    final ydoc = YDoc(); // the Dart port never garbage-collects (gc: false)
    final ytext = ydoc.getText('');
    ytext.insert(0, 'Hello World!');
    YAbstractRenderer? renderer;
    ydoc.onAfterTransaction((tr) {
      renderer = attributionsOf(tr);
    });
    // insert / delete / format
    ytext.applyDelta([
      {
        'retain': 4,
        'attributes': {'italic': true}
      },
      {'retain': 2},
      {'delete': 5},
      {'insert': 'attributions'},
    ]);
    var expectedContent = YDeltaBuilder()
      ..insert('Hell', {
        'italic': true
      }, {
        'format': {'italic': []}
      })
      ..insert('o ')
      ..insert('World', {}, {'delete': []})
      ..insert('attributions', {}, {'insert': []})
      ..insert('!');
    expect(ytext.toDelta(renderer: renderer), expectedContent.done());
    // unformat
    ytext.applyDelta([
      {
        'retain': 5,
        'attributes': {'italic': null}
      },
    ]);
    expectedContent = YDeltaBuilder()
      ..insert('Hell', null, {
        'format': {'italic': []}
      })
      ..insert('o attributions!');
    expect(ytext.toDelta(renderer: renderer), expectedContent.done());
  });

  test('testAttributedDiffing', () {
    final ydocVersion0 = YDoc(clientId: 0);
    ydocVersion0.getText('').insert(0, 'Hello World!');
    final ydoc = YDoc(clientId: 1);
    applyUpdate(ydoc, encodeStateAsUpdate(ydocVersion0));
    final ytext = ydoc.getText('');
    ytext.applyDelta([
      {
        'retain': 4,
        'attributes': {'italic': true}
      },
      {'retain': 2},
      {'delete': 5},
      {'insert': 'attributions'},
    ]);
    // this represents to all insertions of ydoc
    final insertionSet = createInsertSetFromStructStore(ydoc.store, false);
    final deleteSet = createDeleteSetFromStructStore(ydoc.store);
    // exclude the changes from `ydocVersion0`
    final insertionSetDiff = diffIdSet(insertionSet,
        createInsertSetFromStructStore(ydocVersion0.store, false));
    final deleteSetDiff = diffIdSet(
        deleteSet, createDeleteSetFromStructStore(ydocVersion0.store));
    // assign attributes to the diff
    final attributedInsertions = createIdMapFromIdSet<dynamic>(
        insertionSetDiff, [createContentAttribute<dynamic>('insert', 'Bob')]);
    final attributedDeletions = createIdMapFromIdSet<dynamic>(
        deleteSetDiff, [createContentAttribute<dynamic>('delete', 'Bob')]);
    // an attribution renderer maps these changes to output
    final renderer = YAttributionsRenderer(
        createContentMap(attributedInsertions, attributedDeletions));
    final attributedContent = ytext.toDelta(renderer: renderer);
    final expectedContent = YDeltaBuilder()
      ..insert('Hell', {
        'italic': true
      }, {
        'format': {
          'italic': ['Bob']
        }
      })
      ..insert('o ')
      ..insert('World', {}, {
        'delete': ['Bob']
      })
      ..insert('attributions', {}, {
        'insert': ['Bob']
      })
      ..insert('!');
    expect(attributedContent, expectedContent.done());
    expect(encodeIdMap(attributedInsertions), isNotEmpty);
  });

  /// The `renderedContent` option decouples "what is visible" from the doc's
  /// deleted state and from attributions.
  test('testAttributionsRendererRenderedContent', () {
    final ydoc = YDoc(clientId: 1);
    final ytext = ydoc.getText('');
    ytext.insert(0, 'Hello World!');
    ytext.delete(5, 6); // ' World' (clock 5..10) -> visible doc is 'Hello!'
    // sanity: default hides the deletion
    expect(ytext.toDelta(), (YDeltaBuilder()..insert('Hello!')).done());

    final emptyAttributions = createContentMap<dynamic>();
    final aliveSet = createInsertSetFromStructStore(ydoc.store, true);

    // restore: deleted content in renderedContent renders normally
    {
      final renderedContent = createInsertSetFromStructStore(ydoc.store, false);
      final renderer = YAttributionsRenderer(emptyAttributions,
          renderedContent: renderedContent);
      expect(ytext.toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('Hello World!')).done());
    }

    // hide: alive content omitted from renderedContent renders as nothing
    {
      final hidden = createIdSet()..add(1, 1, 4); // hide 'ello' (clock 1..4)
      final renderer = YAttributionsRenderer(emptyAttributions,
          renderedContent: diffIdSet(aliveSet, hidden));
      expect(ytext.toDelta(renderer: renderer),
          (YDeltaBuilder()..insert('H!')).done());
    }

    // attributions always render, even outside renderedContent
    {
      final deletedRange = createIdSet()..add(1, 5, 6); // ' World'
      final attributions = createContentMap<dynamic>(
          createIdMap<dynamic>(),
          createIdMapFromIdSet<dynamic>(deletedRange,
              [createContentAttribute<dynamic>('delete', 'bob')]));
      final renderer =
          YAttributionsRenderer(attributions, renderedContent: aliveSet);
      final expected = YDeltaBuilder()
        ..insert('Hello')
        ..insert(' World', {}, {
          'delete': ['bob']
        })
        ..insert('!');
      expect(ytext.toDelta(renderer: renderer), expected.done());
    }
  });

  YText randomTextWithDeletions(YDoc ydoc, Prng gen, int n) {
    const maxDeletionLength = 5; // 25% chance of deletion
    const maxInsertionLength = 5;
    final ytext = ydoc.getText('');
    for (var i = 0; i < n; i++) {
      if (gen.boolean() && gen.boolean() && ytext.length > 0) {
        final index = gen.int32(0, ytext.length - 1);
        final len =
            gen.int32(0, math.min(ytext.length - index, maxDeletionLength));
        ytext.delete(index, len);
      } else {
        final index = gen.int32(0, ytext.length);
        final content = gen.utf16String(maxInsertionLength);
        ytext.insert(index, content);
      }
    }
    return ytext;
  }

  /// Benchmark of the default rendering paths (toString vs toDelta).
  test('testRendererDefaultPerformance', () {
    const n = 10000;
    final ydoc = YDoc();
    final ytext = randomTextWithDeletions(ydoc, Prng(42), n);
    print('number of changes: ${n / 1000}k');
    print('length of text: ${ytext.length}');
    const m = 100;
    final sw = Stopwatch()..start();
    for (var i = 0; i < m; i++) {
      ytext.toString();
    }
    print('original toString perf <executed $m times>: '
        '${sw.elapsedMilliseconds}ms');
    sw.reset();
    for (var i = 0; i < m; i++) {
      ytext.toDelta();
    }
    print('toDelta(renderer) performance <executed $m times>: '
        '${sw.elapsedMilliseconds}ms');
  });

  /// Benchmark the generic fast path against an [YAttributionsRenderer]
  /// with no attributions and `renderedContent` = the full insert set, which
  /// restores every deletion.
  test('testRendererAttributionsPerformance', () {
    const n = 10000;
    final ydoc = YDoc(); // keeps deleted content (gc: false)
    final ytext = randomTextWithDeletions(ydoc, Prng(43), n);
    final insertSet = createInsertSetFromStructStore(ydoc.store, false);
    final renderer = YAttributionsRenderer(createContentMap<dynamic>(),
        renderedContent: insertSet);
    print('number of changes: ${n / 1000}k');
    print('length of visible text: ${ytext.length}');
    const m = 10;
    final sw = Stopwatch()..start();
    for (var i = 0; i < m; i++) {
      ytext.toDelta();
    }
    print('default renderer (fast path): toDelta() <executed $m times>: '
        '${sw.elapsedMilliseconds}ms');
    sw.reset();
    List<Map<String, dynamic>>? restored;
    for (var i = 0; i < m; i++) {
      restored = ytext.toDelta(renderer: renderer);
    }
    print('AttributionsRenderer (no attributions, renderedContent = insert '
        'set): toDelta({ renderer }) <executed $m times>: '
        '${sw.elapsedMilliseconds}ms');
    // every deletion is restored: the rendered text holds all inserted
    // content
    final renderedLength = restored!
        .fold<int>(0, (sum, op) => sum + (op['insert'] as String).length);
    expect(
        renderedLength,
        insertSet.coveredLength(
            ydoc.clientId, 0, ydoc.store.getClock(ydoc.clientId)));
    expect(renderedLength, greaterThanOrEqualTo(ytext.length));
  });
}
