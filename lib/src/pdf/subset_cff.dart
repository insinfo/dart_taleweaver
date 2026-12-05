/// OpenType-CFF subsetting: rebuild the CharStrings INDEX (used glyphs verbatim,
/// unused → a single `endchar`) and re-emit the whole `CFF ` table in a canonical
/// layout, copying every non-CharStrings structure verbatim at recomputed
/// positions and rewriting Top-DICT / FD-DICT offset operators with fixed-width
/// operands. GID/CID numbering is preserved.
library;

import 'dart:typed_data';

import 'cff_parser.dart';
import 'truetype_parser.dart';

/// A decoded CFF DICT entry: an operator (12-escapes encoded as 1200 + b1), its
/// decoded operand values, and the raw source bytes of those operands.
class DictEntry {
  final int op;
  final List<int> operands;
  final Uint8List operandBytes;
  const DictEntry({
    required this.op,
    required this.operands,
    required this.operandBytes,
  });
}

/// Decode a CFF DICT (`[start, end)`) into operator entries.
List<DictEntry> decodeDict(Reader r, int start, int end) {
  final entries = <DictEntry>[];
  var operands = <int>[];
  var runStart = start;
  var i = start;
  while (i < end) {
    final b0 = r.u8(i);
    if (b0 <= 21) {
      var op = b0;
      final opStart = i;
      i += 1;
      if (b0 == 12) {
        op = 1200 + r.u8(i);
        i += 1;
      }
      final operandBytes = Uint8List(opStart - runStart);
      for (var k = 0; k < operandBytes.length; k++) {
        operandBytes[k] = r.u8(runStart + k);
      }
      entries.add(DictEntry(
        op: op,
        operands: operands,
        operandBytes: operandBytes,
      ));
      operands = <int>[];
      runStart = i;
      continue;
    }
    if (b0 == 28) {
      operands.add(r.i16(i + 1));
      i += 3;
    } else if (b0 == 29) {
      operands.add(r.i32(i + 1));
      i += 5;
    } else if (b0 == 30) {
      i += 1;
      var done = false;
      while (i < end && !done) {
        final byte = r.u8(i);
        i += 1;
        if ((byte & 0x0f) == 0x0f || (byte >> 4) == 0x0f) done = true;
      }
      operands.add(0);
    } else if (b0 >= 32 && b0 <= 246) {
      operands.add(b0 - 139);
      i += 1;
    } else if (b0 >= 247 && b0 <= 250) {
      operands.add((b0 - 247) * 256 + r.u8(i + 1) + 108);
      i += 2;
    } else if (b0 >= 251 && b0 <= 254) {
      operands.add(-(b0 - 251) * 256 - r.u8(i + 1) - 108);
      i += 2;
    } else {
      throw MalformedFontError('cff DICT reserved operand byte $b0');
    }
  }
  return entries;
}

int? _dictVal(List<DictEntry> entries, int op) {
  for (final e in entries) {
    if (e.op == op) {
      return e.operands.isEmpty ? null : e.operands.last;
    }
  }
  return null;
}

({int size, int offset})? _privateVal(List<DictEntry> entries) {
  for (final e in entries) {
    if (e.op == 18) {
      if (e.operands.length < 2) return null;
      return (size: e.operands[0], offset: e.operands[1]);
    }
  }
  return null;
}

/// Byte length of a `charset` at [offset] for [numGlyphs] glyphs (CFF spec §13).
int charsetLength(Reader r, int offset, int numGlyphs) {
  final format = r.u8(offset);
  if (format == 0) return 1 + (numGlyphs > 1 ? (numGlyphs - 1) * 2 : 0);
  if (format == 1 || format == 2) {
    var gid = 1;
    var p = offset + 1;
    while (gid < numGlyphs) {
      p += 2;
      final nLeft = format == 1 ? r.u8(p) : r.u16(p);
      p += format == 1 ? 1 : 2;
      gid += nLeft + 1;
    }
    return p - offset;
  }
  throw MalformedFontError('cff charset format $format unsupported');
}

/// Byte length of an `Encoding` at [offset] (CFF spec §12).
int encodingLength(Reader r, int offset) {
  final format = r.u8(offset);
  final base = format & 0x7f;
  int len;
  if (base == 0) {
    final nCodes = r.u8(offset + 1);
    len = 2 + nCodes;
  } else if (base == 1) {
    final nRanges = r.u8(offset + 1);
    len = 2 + nRanges * 2;
  } else {
    throw MalformedFontError('cff Encoding format $format unsupported');
  }
  if ((format & 0x80) != 0) {
    final nSups = r.u8(offset + len);
    len += 1 + nSups * 3;
  }
  return len;
}

/// Byte length of an `FDSelect` at [offset] for [numGlyphs] glyphs (CFF spec §19).
int fdselectLength(Reader r, int offset, int numGlyphs) {
  final format = r.u8(offset);
  if (format == 0) return 1 + numGlyphs;
  if (format == 3) {
    final nRanges = r.u16(offset + 1);
    return 1 + 2 + nRanges * 3 + 2;
  }
  throw MalformedFontError('cff FDSelect format $format unsupported');
}

class CffBlob {
  final int offset;
  final int length;
  const CffBlob(this.offset, this.length);
}

class PrivateBlob {
  final CffBlob blob;
  final int size;
  const PrivateBlob(this.blob, this.size);
}

class CffStructures {
  final int hdrSize;
  final CffIndex nameIndex;
  final int topDictIndexEnd;
  final List<DictEntry> topDict;
  final CffIndex stringIndex;
  final CffIndex globalSubrIndex;
  final CffIndex charStrings;
  final bool isCidKeyed;
  final CffBlob? charset;
  final CffBlob? encoding;
  final CffBlob? fdSelect;
  final CffIndex? fdArray;
  final List<PrivateBlob>? fdPrivates;
  final PrivateBlob? topPrivate;

  const CffStructures({
    required this.hdrSize,
    required this.nameIndex,
    required this.topDictIndexEnd,
    required this.topDict,
    required this.stringIndex,
    required this.globalSubrIndex,
    required this.charStrings,
    required this.isCidKeyed,
    this.charset,
    this.encoding,
    this.fdSelect,
    this.fdArray,
    this.fdPrivates,
    this.topPrivate,
  });
}

PrivateBlob _readPrivateBlob(Reader r, int size, int offset) {
  final priv = decodeDict(r, offset, offset + size);
  final subrsRel = _dictVal(priv, 19);
  var end = offset + size;
  if (subrsRel != null && subrsRel > 0) {
    final localSubrs = readCffIndex(r, offset + subrsRel);
    if (localSubrs.end > end) end = localSubrs.end;
  }
  return PrivateBlob(CffBlob(offset, end - offset), size);
}

/// Parse the `CFF ` table and locate every structure the rebuild must place.
CffStructures locateCffStructures(Uint8List cff, int numGlyphs) {
  final r = Reader(cff);
  final hdrSize = r.u8(2);
  final nameIndex = readCffIndex(r, hdrSize);
  final topDictIndex = readCffIndex(r, nameIndex.end);
  final stringIndex = readCffIndex(r, topDictIndex.end);
  final globalSubrIndex = readCffIndex(r, stringIndex.end);

  if (topDictIndex.items.isEmpty) {
    throw MalformedFontError('cff Top DICT INDEX is empty');
  }
  final topItem = topDictIndex.items[0];
  final topDict =
      decodeDict(r, topItem.offset, topItem.offset + topItem.length);

  final charStringsOffset = _dictVal(topDict, 17);
  if (charStringsOffset == null) {
    throw MalformedFontError('cff Top DICT has no CharStrings');
  }
  final charStrings = readCffIndex(r, charStringsOffset);
  if (charStrings.items.length != numGlyphs) {
    throw MalformedFontError(
      'cff CharStrings count ${charStrings.items.length} != numGlyphs $numGlyphs',
    );
  }

  final isCidKeyed = topDict.any((e) => e.op == 1230);

  CffBlob? charset;
  final charsetOffset = _dictVal(topDict, 15);
  if (charsetOffset != null && charsetOffset > 2) {
    charset =
        CffBlob(charsetOffset, charsetLength(r, charsetOffset, numGlyphs));
  }

  if (!isCidKeyed) {
    CffBlob? encoding;
    final encodingOffset = _dictVal(topDict, 16);
    if (encodingOffset != null && encodingOffset > 1) {
      encoding = CffBlob(encodingOffset, encodingLength(r, encodingOffset));
    }
    final priv = _privateVal(topDict);
    final topPrivate =
        priv != null ? _readPrivateBlob(r, priv.size, priv.offset) : null;
    return CffStructures(
      hdrSize: hdrSize,
      nameIndex: nameIndex,
      topDictIndexEnd: topDictIndex.end,
      topDict: topDict,
      stringIndex: stringIndex,
      globalSubrIndex: globalSubrIndex,
      charStrings: charStrings,
      isCidKeyed: false,
      charset: charset,
      encoding: encoding,
      topPrivate: topPrivate,
    );
  }

  final fdArrayOffset = _dictVal(topDict, 1236);
  final fdSelectOffset = _dictVal(topDict, 1237);
  if (fdArrayOffset == null || fdSelectOffset == null) {
    throw MalformedFontError('cff CID-keyed font missing FDArray/FDSelect');
  }
  final fdArray = readCffIndex(r, fdArrayOffset);
  final fdSelect = CffBlob(
    fdSelectOffset,
    fdselectLength(r, fdSelectOffset, numGlyphs),
  );
  final fdPrivates = <PrivateBlob>[];
  for (final fd in fdArray.items) {
    final fdDict = decodeDict(r, fd.offset, fd.offset + fd.length);
    final priv = _privateVal(fdDict);
    if (priv == null) throw MalformedFontError('cff FD DICT lacks a Private');
    fdPrivates.add(_readPrivateBlob(r, priv.size, priv.offset));
  }
  return CffStructures(
    hdrSize: hdrSize,
    nameIndex: nameIndex,
    topDictIndexEnd: topDictIndex.end,
    topDict: topDict,
    stringIndex: stringIndex,
    globalSubrIndex: globalSubrIndex,
    charStrings: charStrings,
    isCidKeyed: true,
    charset: charset,
    fdSelect: fdSelect,
    fdArray: fdArray,
    fdPrivates: fdPrivates,
  );
}

/// Encode a CFF INDEX (Adobe TN#5176 §5) from byte items. count == 0 → `[0, 0]`.
Uint8List encodeCffIndex(List<Uint8List> items) {
  if (items.isEmpty) return Uint8List.fromList(const [0, 0]);
  var total = 0;
  for (final it in items) {
    total += it.length;
  }
  final maxOffset = total + 1;
  final offSize = maxOffset <= 0xff
      ? 1
      : maxOffset <= 0xffff
          ? 2
          : maxOffset <= 0xffffff
              ? 3
              : 4;
  final offsets = <int>[1];
  var running = 1;
  for (final it in items) {
    running += it.length;
    offsets.add(running);
  }
  final headerSize = 2 + 1 + offsets.length * offSize;
  final out = Uint8List(headerSize + total);
  final v = ByteData.sublistView(out);
  v.setUint16(0, items.length, Endian.big);
  out[2] = offSize;
  var p = 3;
  for (final off in offsets) {
    for (var b = offSize - 1; b >= 0; b--) {
      out[p++] = (off >> (b * 8)) & 0xff;
    }
  }
  for (final it in items) {
    out.setRange(p, p + it.length, it);
    p += it.length;
  }
  return out;
}

/// Rebuild the per-GID CharStrings items: a used GID's charstring bytes verbatim,
/// an unused GID → a single `endchar` (0x0E).
List<Uint8List> rebuildCharStrings(
  Uint8List cff,
  CffIndex charStrings,
  Set<int> usedGids,
) {
  final out = <Uint8List>[];
  for (var gid = 0; gid < charStrings.items.length; gid++) {
    final item = charStrings.items[gid];
    if (usedGids.contains(gid)) {
      out.add(
          Uint8List.sublistView(cff, item.offset, item.offset + item.length));
    } else {
      out.add(Uint8List.fromList(const [0x0e]));
    }
  }
  return out;
}

Uint8List _fixedOperand(int v) => Uint8List.fromList([
      29,
      (v >>> 24) & 0xff,
      (v >>> 16) & 0xff,
      (v >>> 8) & 0xff,
      v & 0xff,
    ]);

Uint8List _encodeDict(List<DictEntry> entries, Map<int, int> rewrites) {
  final parts = <Uint8List>[];
  for (final e in entries) {
    if (rewrites.containsKey(e.op)) {
      if (e.op == 18) {
        final size = e.operands.isNotEmpty ? e.operands[0] : 0;
        final offset = rewrites[18] ?? 0;
        parts.add(_fixedOperand(size));
        parts.add(_fixedOperand(offset));
      } else {
        parts.add(_fixedOperand(rewrites[e.op] ?? 0));
      }
    } else {
      parts.add(e.operandBytes);
    }
    if (e.op >= 1200) {
      parts.add(Uint8List.fromList([12, e.op - 1200]));
    } else {
      parts.add(Uint8List.fromList([e.op]));
    }
  }
  var len = 0;
  for (final p in parts) {
    len += p.length;
  }
  final out = Uint8List(len);
  var p = 0;
  for (final part in parts) {
    out.setRange(p, p + part.length, part);
    p += part.length;
  }
  return out;
}

Map<int, int> _topDictRewriteKeys(CffStructures loc) {
  final m = <int, int>{};
  if (loc.charset != null) m[15] = 0;
  if (loc.encoding != null) m[16] = 0;
  m[17] = 0;
  if (loc.isCidKeyed) {
    m[1236] = 0;
    m[1237] = 0;
  } else if (loc.topPrivate != null) {
    m[18] = 0;
  }
  return m;
}

Uint8List subsetCff(Uint8List cff, int numGlyphs, Set<int> usedGids) {
  final loc = locateCffStructures(cff, numGlyphs);

  final charStringsBytes =
      encodeCffIndex(rebuildCharStrings(cff, loc.charStrings, usedGids));

  final header = Uint8List.sublistView(cff, 0, loc.hdrSize);
  final nameBytes = Uint8List.sublistView(cff, loc.hdrSize, loc.nameIndex.end);
  final stringStart = loc.topDictIndexEnd;
  final stringBytes =
      Uint8List.sublistView(cff, stringStart, loc.stringIndex.end);
  final globalBytes =
      Uint8List.sublistView(cff, loc.stringIndex.end, loc.globalSubrIndex.end);

  final placeholderRewrites = _topDictRewriteKeys(loc);
  final topDictPlaceholder = _encodeDict(loc.topDict, placeholderRewrites);
  final topDictIndexLen = encodeCffIndex([topDictPlaceholder]).length;

  final r = Reader(cff);
  final fdDicts = <List<DictEntry>>[];
  if (loc.isCidKeyed && loc.fdArray != null) {
    for (final fd in loc.fdArray!.items) {
      fdDicts.add(decodeDict(r, fd.offset, fd.offset + fd.length));
    }
  }
  final fdDictPlaceholders =
      fdDicts.map((d) => _encodeDict(d, const {18: 0})).toList();
  final fdArrayLen =
      loc.isCidKeyed ? encodeCffIndex(fdDictPlaceholders).length : 0;

  var pos = header.length +
      nameBytes.length +
      topDictIndexLen +
      stringBytes.length +
      globalBytes.length;
  final charsetPos =
      loc.charset != null ? pos : (_dictVal(loc.topDict, 15) ?? 0);
  if (loc.charset != null) pos += loc.charset!.length;
  final encodingPos =
      loc.encoding != null ? pos : (_dictVal(loc.topDict, 16) ?? 0);
  if (loc.encoding != null) pos += loc.encoding!.length;
  final fdSelectPos = loc.fdSelect != null ? pos : 0;
  if (loc.fdSelect != null) pos += loc.fdSelect!.length;
  final charStringsPos = pos;
  pos += charStringsBytes.length;
  final fdArrayPos = loc.isCidKeyed ? pos : 0;
  pos += fdArrayLen;

  final privatePositions = <int>[];
  final privBlobs = loc.isCidKeyed
      ? (loc.fdPrivates ?? const <PrivateBlob>[])
      : (loc.topPrivate != null ? [loc.topPrivate!] : const <PrivateBlob>[]);
  for (final pb in privBlobs) {
    privatePositions.add(pos);
    pos += pb.blob.length;
  }
  final totalLen = pos;

  final topRewrites = <int, int>{};
  if (loc.charset != null) topRewrites[15] = charsetPos;
  if (loc.encoding != null) topRewrites[16] = encodingPos;
  topRewrites[17] = charStringsPos;
  if (loc.isCidKeyed) {
    topRewrites[1236] = fdArrayPos;
    topRewrites[1237] = fdSelectPos;
  } else if (loc.topPrivate != null) {
    topRewrites[18] = privatePositions.isNotEmpty ? privatePositions[0] : 0;
  }
  final topDict = _encodeDict(loc.topDict, topRewrites);
  if (topDict.length != topDictPlaceholder.length) {
    throw MalformedFontError(
      'cff Top DICT length changed with real offsets (fixpoint broken)',
    );
  }
  final topDictIndexBytes = encodeCffIndex([topDict]);

  var fdArrayBytes = Uint8List(0);
  if (loc.isCidKeyed && loc.fdArray != null) {
    final fdDictBytes = <Uint8List>[];
    for (var i = 0; i < fdDicts.length; i++) {
      fdDictBytes.add(_encodeDict(
        fdDicts[i],
        {18: i < privatePositions.length ? privatePositions[i] : 0},
      ));
    }
    fdArrayBytes = encodeCffIndex(fdDictBytes);
    if (fdArrayBytes.length != fdArrayLen) {
      throw MalformedFontError(
        'cff FDArray length changed with real offsets (fixpoint broken)',
      );
    }
  }

  final out = Uint8List(totalLen);
  var w = 0;
  void put(Uint8List b) {
    out.setRange(w, w + b.length, b);
    w += b.length;
  }

  put(header);
  put(nameBytes);
  put(topDictIndexBytes);
  put(stringBytes);
  put(globalBytes);
  if (loc.charset != null) {
    put(Uint8List.sublistView(
      cff,
      loc.charset!.offset,
      loc.charset!.offset + loc.charset!.length,
    ));
  }
  if (loc.encoding != null) {
    put(Uint8List.sublistView(
      cff,
      loc.encoding!.offset,
      loc.encoding!.offset + loc.encoding!.length,
    ));
  }
  if (loc.fdSelect != null) {
    put(Uint8List.sublistView(
      cff,
      loc.fdSelect!.offset,
      loc.fdSelect!.offset + loc.fdSelect!.length,
    ));
  }
  put(charStringsBytes);
  if (loc.isCidKeyed) put(fdArrayBytes);
  for (final pb in privBlobs) {
    put(Uint8List.sublistView(
      cff,
      pb.blob.offset,
      pb.blob.offset + pb.blob.length,
    ));
  }
  return out;
}
