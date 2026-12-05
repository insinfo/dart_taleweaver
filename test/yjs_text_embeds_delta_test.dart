import 'package:test/test.dart';
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/relative_position.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';

void main() {
  test('YText insertEmbed counts as length 1 and round-trips through toDelta',
      () {
    final doc = YDoc(clientId: 1);
    final text = doc.getText('text');
    text.insert(0, 'ab');
    text.insertEmbed(1, {'image': 'cat.png'}, {'width': 120});
    expect(text.length, 3);
    expect(text.toDelta(), [
      {'insert': 'a'},
      {
        'insert': {'image': 'cat.png'},
        'attributes': {'width': 120},
      },
      {'insert': 'b'},
    ]);
  });

  test('YText applyDelta supports string inserts, embeds, retain, and delete',
      () {
    final doc = YDoc(clientId: 2);
    final text = doc.getText('text');
    text.applyDelta([
      {'insert': 'Hello '},
      {
        'insert': {'mention': 'alice'},
        'attributes': {'bold': true},
      },
      {'insert': ' world!'},
    ]);
    expect(text.length, 14);

    // Format over the embed and adjacent text, and delete trailing '!'.
    text.applyDelta([
      {'retain': 5},
      {
        'retain': 3,
        'attributes': {'italic': true},
      },
      {'retain': 5},
      {'delete': 1},
    ]);

    expect(text.toDelta(), [
      {'insert': 'Hello'},
      {
        'insert': ' ',
        'attributes': {'italic': true},
      },
      {
        'insert': {'mention': 'alice'},
        'attributes': {'bold': true, 'italic': true},
      },
      {
        'insert': ' ',
        'attributes': {'italic': true},
      },
      {'insert': 'world'},
    ]);

    // Remove bold from the embed using null attribute.
    text.applyDelta([
      {'retain': 6},
      {
        'retain': 1,
        'attributes': {'bold': null},
      },
    ]);
    expect(text.toDelta()[2], {
      'insert': {'mention': 'alice'},
      'attributes': {'italic': true},
    });
  });

  test('YText embeds and attributes sync across peers via V1 and V2 updates',
      () {
    for (final v2 in [false, true]) {
      final docA = YDoc(clientId: 10);
      final docB = YDoc(clientId: 20);
      final textA = docA.getText('body');
      textA.applyDelta([
        {'insert': 'start '},
        {
          'insert': {'video': 'demo.mp4'},
          'attributes': {'autoplay': true},
        },
        {'insert': ' end'},
      ]);

      final update =
          v2 ? encodeStateAsUpdateV2(docA) : encodeStateAsUpdate(docA);
      if (v2) {
        applyUpdateV2(docB, update);
      } else {
        applyUpdate(docB, update);
      }

      expect(docB.getText('body').toDelta(), textA.toDelta());
    }
  });

  test('YText nested YType embeds sync and accept remote mutations', () {
    for (final v2 in [false, true]) {
      final docA = YDoc(clientId: 11);
      final docB = YDoc(clientId: 22);
      final textA = docA.getText('doc');

      final embeddedMap = YMap()..set('caption', 'Diagram 1');
      textA.insert(0, 'before');
      textA.insertEmbed(6, embeddedMap, {'frame': 'card'});
      textA.insert(7, 'after');

      final u1 = v2 ? encodeStateAsUpdateV2(docA) : encodeStateAsUpdate(docA);
      if (v2) {
        applyUpdateV2(docB, u1);
      } else {
        applyUpdate(docB, u1);
      }

      final deltaB = docB.getText('doc').toDelta();
      expect(deltaB, hasLength(3));
      expect(deltaB[0], {'insert': 'before'});
      expect(deltaB[1]['insert'], isA<YMap>());
      expect(deltaB[1]['attributes'], {'frame': 'card'});
      final remoteMap = deltaB[1]['insert'] as YMap;
      expect(remoteMap.get('caption'), 'Diagram 1');
      expect(deltaB[2], {'insert': 'after'});

      // Mutate the nested YMap on docB and sync back to docA.
      remoteMap.set('caption', 'Diagram 1 (edited)');
      final u2 = v2
          ? encodeStateAsUpdateV2(docB, docA.store.stateVector)
          : encodeStateAsUpdate(docB, docA.store.stateVector);
      if (v2) {
        applyUpdateV2(docA, u2);
      } else {
        applyUpdate(docA, u2);
      }
      expect(embeddedMap.get('caption'), 'Diagram 1 (edited)');
    }
  });

  test(
      'concurrent embed insertions at the same position converge in all orders',
      () {
    final doc1 = YDoc(clientId: 1);
    final doc2 = YDoc(clientId: 2);
    doc1.getText('t').insert(0, 'ab');
    applyUpdate(doc2, encodeStateAsUpdate(doc1));

    doc1.getText('t').insertEmbed(1, {'tag': 'from-1'});
    doc2.getText('t').insertEmbed(1, {'tag': 'from-2'});

    final u1 = encodeStateAsUpdate(doc1);
    final u2 = encodeStateAsUpdate(doc2);

    applyUpdate(doc1, u2);
    applyUpdate(doc2, u1);

    expect(doc1.getText('t').toDelta(), doc2.getText('t').toDelta());
    expect(doc1.getText('t').toDelta(), [
      {'insert': 'a'},
      {
        'insert': {'tag': 'from-1'}
      },
      {
        'insert': {'tag': 'from-2'}
      },
      {'insert': 'b'},
    ]);
  });

  test('partial deletion around and across embeds preserves remaining content',
      () {
    final docA = YDoc(clientId: 3);
    final docB = YDoc(clientId: 4);
    final textA = docA.getText('t');
    textA.applyDelta([
      {'insert': 'ab'},
      {
        'insert': {'hr': true}
      },
      {'insert': 'cd'},
    ]);
    applyUpdate(docB, encodeStateAsUpdate(docA));

    // Delete 'b' and the embed, leaving 'a' and 'cd'.
    textA.delete(1, 2);
    applyUpdate(docB, encodeStateAsUpdate(docA, docB.store.stateVector));

    expect(textA.toDelta(), [
      {'insert': 'acd'},
    ]);
    expect(docB.getText('t').toDelta(), textA.toDelta());
  });

  test('relative positions resolve accurately on and around embeds', () {
    final doc = YDoc(clientId: 5);
    final text = doc.getText('t');
    text.insert(0, 'ab');
    text.insertEmbed(1, {'icon': 'star'}); // a [embed] b -> length 3

    final beforeEmbed = createRelativePosition(text, 1, assoc: -1);
    final onEmbed = createRelativePosition(text, 1, assoc: 0);
    final afterEmbed = createRelativePosition(text, 2, assoc: 0);

    // Insert text before the embed.
    text.insert(0, 'XX'); // XX a [embed] b
    expect(createAbsolutePosition(beforeEmbed, doc)!.offset, 3);
    expect(createAbsolutePosition(onEmbed, doc)!.offset, 3);
    expect(createAbsolutePosition(afterEmbed, doc)!.offset, 4);

    // Delete the embed itself -> onEmbed collapses to surviving boundary 3.
    text.delete(3, 1); // XX a b
    expect(createAbsolutePosition(onEmbed, doc)!.offset, 3);
    expect(createAbsolutePosition(afterEmbed, doc)!.offset, 3);
  });

  test('YUndoManager undoes and redoes embed insert, format, and delete', () {
    final doc = YDoc(clientId: 6);
    final text = doc.getText('t');
    final undo = YUndoManager(doc);

    text.insert(0, 'hi');
    undo.stopCapturing();

    text.insertEmbed(1, {'img': 'a.png'});
    undo.stopCapturing();

    text.format(1, 1, {'border': '1px'});
    undo.stopCapturing();

    text.delete(1, 1);
    expect(text.toDelta(), [
      {'insert': 'hi'},
    ]);

    // Undo delete -> formatted embed returns.
    undo.undo();
    expect(text.toDelta(), [
      {'insert': 'h'},
      {
        'insert': {'img': 'a.png'},
        'attributes': {'border': '1px'},
      },
      {'insert': 'i'},
    ]);

    // Undo format -> unformatted embed.
    undo.undo();
    expect(text.toDelta(), [
      {'insert': 'h'},
      {
        'insert': {'img': 'a.png'},
      },
      {'insert': 'i'},
    ]);

    // Undo insertEmbed -> 'hi'.
    undo.undo();
    expect(text.toDelta(), [
      {'insert': 'hi'},
    ]);

    // Redo all three steps.
    undo.redo();
    expect(text.length, 3);
    undo.redo();
    expect(text.toDelta()[1]['attributes'], {'border': '1px'});
    undo.redo();
    expect(text.toDelta(), [
      {'insert': 'hi'},
    ]);
  });
}
