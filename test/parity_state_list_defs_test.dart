// Port of `packages/core/src/state/list-defs.test.ts` and
// `packages/core/src/state/serialize/base64.test.ts`.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/serialize/base64.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';
import 'package:test/test.dart';

const _sample = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
  ListLevelConfig(style: 'lower-alpha', start: 1, restart: 'after-break'),
]);

List<(String, int, String)> _levels(ListDef d) =>
    [for (final l in d.levels) (l.style, l.start, l.restart)];

void main() {
  group('listDefs map', () {
    test('createYDoc seeds an empty listDefs map', () {
      expect(TwDoc.create(rootId: const BlockId('doc')).listDefs, isEmpty);
    });
    test('writeListDefInTx persists a def readable by getListDef', () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      doc.transact(() => writeListDefInTx(doc, 'L1', _sample));
      expect(_levels(getListDef(doc, 'L1')!), _levels(_sample));
    });
    test('getListDef returns undefined for an unknown listId', () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      expect(getListDef(doc, 'nope'), isNull);
    });
  });

  group('base64 codec (runtime-agnostic)', () {
    test(
        'round-trips arbitrary bytes incl. 0x00/0xFF and non-ASCII-derived bytes',
        () {
      final cases = [
        Uint8List(0),
        Uint8List.fromList([0]),
        Uint8List.fromList([255, 254, 253, 0, 1, 2]),
        Uint8List.fromList(utf8.encode('héllo — 世界 🌍')),
        Uint8List.fromList([for (var i = 0; i < 600; i++) i % 256]),
      ];
      for (final bytes in cases) {
        final round = base64ToBytes(bytesToBase64(bytes));
        expect(round, isNotNull);
        expect(round!.toList(), bytes.toList());
      }
    });
    test(
        'produces standard base64 (length multiple of 4, only base64 alphabet)',
        () {
      final s = bytesToBase64(Uint8List.fromList([1, 2, 3, 4, 5]));
      expect(s.length % 4, 0);
      expect(RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(s), isTrue);
    });
    test('returns null on malformed input, never throws', () {
      expect(base64ToBytes('not valid !!!'), isNull);
      expect(base64ToBytes('=AAA'), isNull);
    });
  });
}
