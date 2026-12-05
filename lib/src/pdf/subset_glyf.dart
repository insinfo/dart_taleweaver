/// `glyf`-flavoured TrueType subsetting: keep the outlines of the used GIDs and
/// their transitively-referenced composite components; zero every other glyph's
/// outline (a 0-length `loca` range). GID numbering is preserved.
library;

import 'dart:typed_data';

import 'sfnt_assembler.dart';
import 'truetype_parser.dart';

const int _arg1And2AreWords = 0x0001;
const int _weHaveAScale = 0x0008;
const int _moreComponents = 0x0020;
const int _weHaveAnXAndYScale = 0x0040;
const int _weHaveATwoByTwo = 0x0080;

TableRecord _requireTableRec(Map<String, TableRecord> tables, String tag) {
  final rec = tables[tag];
  if (rec == null) {
    throw MalformedFontError("glyf subsetting requires table '$tag'");
  }
  return rec;
}

List<int> _readLoca(Reader r, int locaOffset, int numGlyphs, bool longLoca) {
  final offsets = <int>[];
  for (var i = 0; i <= numGlyphs; i++) {
    offsets.add(
      longLoca ? r.u32(locaOffset + i * 4) : r.u16(locaOffset + i * 2) * 2,
    );
  }
  return offsets;
}

Set<int> _computeGlyfClosure(
  Reader r,
  int glyfOffset,
  List<int> loca,
  Set<int> usedGids,
  int numGlyphs,
) {
  final closure = Set<int>.from(usedGids);
  final stack = usedGids.toList();
  while (stack.isNotEmpty) {
    final gid = stack.removeLast();
    if (gid < 0 || gid >= numGlyphs) continue;
    final start = loca[gid];
    final end = loca[gid + 1];
    if (end <= start) continue;
    if (end - start < 10) continue;
    final base = glyfOffset + start;
    final glyphEnd = glyfOffset + end;
    final numberOfContours = r.i16(base);
    if (numberOfContours >= 0) continue;
    var p = base + 10;
    while (true) {
      if (p + 4 > glyphEnd) {
        throw MalformedFontError(
          'glyf composite glyph $gid component record overruns its loca extent',
        );
      }
      final flags = r.u16(p);
      final componentGid = r.u16(p + 2);
      if (closure.add(componentGid)) {
        stack.add(componentGid);
      }
      p += 4;
      p += (flags & _arg1And2AreWords) != 0 ? 4 : 2;
      if ((flags & _weHaveAScale) != 0) {
        p += 2;
      } else if ((flags & _weHaveAnXAndYScale) != 0) {
        p += 4;
      } else if ((flags & _weHaveATwoByTwo) != 0) {
        p += 8;
      }
      if ((flags & _moreComponents) == 0) break;
    }
  }
  return closure;
}

Uint8List subsetGlyf(
  Uint8List bytes,
  Map<String, TableRecord> tables,
  int indexToLocFormat,
  int numGlyphs,
  Set<int> usedGids,
) {
  final r = Reader(bytes);
  final loca = _requireTableRec(tables, 'loca');
  final glyf = _requireTableRec(tables, 'glyf');
  final longLoca = indexToLocFormat == 1;

  final locaOffsets = _readLoca(r, loca.offset, numGlyphs, longLoca);
  final closure =
      _computeGlyfClosure(r, glyf.offset, locaOffsets, usedGids, numGlyphs);

  final parts = <Uint8List>[];
  final newOffsets = <int>[0];
  var cursor = 0;
  for (var gid = 0; gid < numGlyphs; gid++) {
    final start = locaOffsets[gid];
    final end = locaOffsets[gid + 1];
    if (closure.contains(gid) && end > start) {
      final body =
          Uint8List.sublistView(bytes, glyf.offset + start, glyf.offset + end);
      parts.add(body);
      cursor += body.length;
    }
    newOffsets.add(cursor);
  }

  final newGlyf = Uint8List(cursor);
  var p = 0;
  for (final part in parts) {
    newGlyf.setRange(p, p + part.length, part);
    p += part.length;
  }

  final newLoca = Uint8List((longLoca ? 4 : 2) * newOffsets.length);
  final lv = ByteData.sublistView(newLoca);
  for (var i = 0; i < newOffsets.length; i++) {
    final off = newOffsets[i];
    if (longLoca) {
      lv.setUint32(i * 4, off, Endian.big);
    } else {
      lv.setUint16(i * 2, off ~/ 2, Endian.big);
    }
  }

  final entries = tables.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final out = <SfntTableOut>[];
  for (final e in entries) {
    final tag = e.key;
    final rec = e.value;
    if (tag == 'glyf') {
      out.add(SfntTableOut(tag: tag, body: newGlyf));
    } else if (tag == 'loca') {
      out.add(SfntTableOut(tag: tag, body: newLoca));
    } else {
      out.add(SfntTableOut(
        tag: tag,
        body: Uint8List.sublistView(bytes, rec.offset, rec.offset + rec.length),
      ));
    }
  }
  return assembleSfnt(0x00010000, out);
}
