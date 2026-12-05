// Port of referencias/yjs-main/tests/encoding.tests.js.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/id.dart';
import 'package:taleweaver/src/yjs/structs.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

import 'yjs_parity_helper.dart';

void main() {
  test('testStructReferences', () {
    // Yjs checks the `contentRefs` reader table. The Dart port has no table,
    // so the same mapping is asserted on the wire: the low 5 info bits
    // written for each content kind and the kind decoded from each ref.
    final cases = <int, Object>{
      1: const YDeletedContent(2),
      3: const YBinaryContent([1, 2]),
      4: 'ab',
      5: const YEmbedContent({'x': 1}),
      6: const YFormatContent('bold', true),
      7: const YTypeContent(1),
      8: <dynamic>[1, 'a'],
      9: const YDocContent('guid', {}),
    };
    for (final entry in cases.entries) {
      final content = entry.value;
      final length = switch (content) {
        YDeletedContent(:final length) => length,
        String() => content.length,
        List() => content.length,
        _ => 1,
      };
      final bytes = YStructUpdateCodec.encode(YStructUpdate(structs: [
        YItem(YId(1, 0), length, content, parent: 'root'),
      ]));
      // [numClients, numStructs, client, clock, info, ...]
      expect(bytes[4] & 0x1f, entry.key, reason: '${content.runtimeType}');
      final decoded = YStructUpdateCodec.decode(bytes).structs.single as YItem;
      expect(decoded.content.runtimeType, content.runtimeType);
      expect(decoded.length, length);
    }
    // ref 2 (ContentJSON) decodes as a JSON list and re-encodes as ref 2.
    final jsonUpdate = [
      1, 1, 1, 0, 2, 1, 4, 0x72, 0x6f, 0x6f, 0x74, // parent "root"
      1, 3, 0x22, 0x61, 0x22, // ["a"] as one JSON string
      0, // empty delete set
    ];
    final jsonItem =
        YStructUpdateCodec.decode(jsonUpdate).structs.single as YItem;
    expect(jsonItem.content, ['a']);
    expect(jsonItem.content, isA<YJsonContent>());
    expect(YStructUpdateCodec.encode(YStructUpdate(structs: [jsonItem])),
        jsonUpdate);
    // ref 10 is reserved for Skip structs.
    final skip = YStructUpdateCodec.encode(YStructUpdate(structs: [
      YItem(YId(1, 0), 1, 'a', parent: 'root'),
      YSkip(YId(1, 1), 2),
      YItem(YId(1, 3), 1, 'b', parent: 'root'),
    ]));
    expect(YStructUpdateCodec.decode(skip).structs[1], isA<YSkip>());
  });

  test('testDiffStateVectorOfUpdateIsEmpty', () {
    final ydoc = YDoc();
    ydoc.getText('').insert(0, 'a');
    final updates = recordTransactionUpdates(ydoc);
    ydoc.getText('').insert(0, 'a');
    final sv = encodeStateVectorFromUpdate(updates.single);
    expect(sv, [0]);
  });

  test('testDiffStateVectorOfUpdateIgnoresSkips', () {
    final ydoc = YDoc();
    final updates = recordTransactionUpdates(ydoc);
    ydoc.getText('').insert(0, 'a');
    ydoc.getText('').insert(0, 'b');
    ydoc.getText('').insert(0, 'c');
    final update13 = mergeUpdates([updates[0], updates[2]]);
    final state =
        YStateVector.decode(encodeStateVectorFromUpdate(update13)).clocks;
    expect(state[ydoc.clientId], 1);
    expect(state.length, 1);
  });
}
