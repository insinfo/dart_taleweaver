/// Production sfnt table-directory writer.
library;

import 'dart:typed_data';

/// A 4-byte-aligned sfnt table to emit.
class SfntTableOut {
  final String tag;
  final Uint8List body;
  const SfntTableOut({required this.tag, required this.body});
}

Uint8List _pad4(Uint8List body) {
  final rem = body.length % 4;
  if (rem == 0) return body;
  final out = Uint8List(body.length + (4 - rem));
  out.setRange(0, body.length, body);
  return out;
}

class _PlacedTable {
  final String tag;
  final int offset;
  final int length;
  final Uint8List padded;
  const _PlacedTable(this.tag, this.offset, this.length, this.padded);
}

Uint8List assembleSfnt(int sfntVersion, List<SfntTableOut> tables) {
  final numTables = tables.length;
  const headerSize = 12;
  final dirSize = numTables * 16;
  final bodyStart = headerSize + dirSize;

  final placed = <_PlacedTable>[];
  var cursor = bodyStart;
  for (final t in tables) {
    final padded = _pad4(t.body);
    placed.add(_PlacedTable(t.tag, cursor, t.body.length, padded));
    cursor += padded.length;
  }

  final out = Uint8List(cursor);
  final view = ByteData.sublistView(out);

  view.setUint32(0, sfntVersion, Endian.big);
  view.setUint16(4, numTables, Endian.big);
  var entrySelector = 0;
  var pow2 = 1;
  while (pow2 * 2 <= numTables) {
    pow2 *= 2;
    entrySelector++;
  }
  final searchRange = pow2 * 16;
  view.setUint16(6, searchRange, Endian.big);
  view.setUint16(8, entrySelector, Endian.big);
  view.setUint16(10, numTables * 16 - searchRange, Endian.big);

  for (var i = 0; i < placed.length; i++) {
    final p = placed[i];
    final entryOff = headerSize + i * 16;
    for (var c = 0; c < 4; c++) {
      out[entryOff + c] = p.tag.codeUnitAt(c);
    }
    view.setUint32(entryOff + 4, 0, Endian.big);
    view.setUint32(entryOff + 8, p.offset, Endian.big);
    view.setUint32(entryOff + 12, p.length, Endian.big);
  }

  for (final p in placed) {
    out.setRange(p.offset, p.offset + p.padded.length, p.padded);
  }
  return out;
}
