/// CFF table parsing for embedding. Port of `cff-parser.ts`.
library;

import 'dart:typed_data';

import 'truetype_parser.dart';

/// A located CFF INDEX item, as absolute byte offset+length into the source.
class CffIndexItem {
  final int offset;
  final int length;
  const CffIndexItem(this.offset, this.length);
}

/// A parsed CFF INDEX: item ranges + the byte offset just past the INDEX.
class CffIndex {
  final List<CffIndexItem> items;
  final int end;
  const CffIndex(this.items, this.end);
}

int _uBE(Reader r, int at, int size) {
  var v = 0;
  for (var i = 0; i < size; i++) {
    v = v * 256 + r.u8(at + i);
  }
  return v;
}

/// Read a CFF INDEX at [pos] (Adobe TN#5176 §5).
CffIndex readCffIndex(Reader r, int pos) {
  final count = r.u16(pos);
  if (count == 0) return CffIndex(const [], pos + 2);
  final offSize = r.u8(pos + 2);
  if (offSize < 1 || offSize > 4) {
    throw MalformedFontError('cff INDEX offSize $offSize out of [1,4]');
  }
  final offsetArrayStart = pos + 3;
  final dataBase = offsetArrayStart + (count + 1) * offSize - 1;
  int offsetAt(int i) => _uBE(r, offsetArrayStart + i * offSize, offSize);
  final items = <CffIndexItem>[];
  for (var i = 0; i < count; i++) {
    final start = dataBase + offsetAt(i);
    final next = dataBase + offsetAt(i + 1);
    if (next < start) throw MalformedFontError('cff INDEX offset $i decreases');
    items.add(CffIndexItem(start, next - start));
  }
  return CffIndex(items, dataBase + offsetAt(count));
}

class CffRos {
  final int registrySid;
  final int orderingSid;
  final int supplement;
  const CffRos(this.registrySid, this.orderingSid, this.supplement);
}

/// The Top DICT entries we consume.
class CffTopDict {
  final int? charsetOffset;
  final int? charStringsOffset;
  final CffRos? ros;
  const CffTopDict(this.charsetOffset, this.charStringsOffset, this.ros);
}

/// Parse a CFF Top DICT (the bytes `[start,end)`).
CffTopDict parseTopDict(Reader r, int start, int end) {
  final operands = <int>[];
  int? charsetOffset;
  int? charStringsOffset;
  CffRos? ros;
  var i = start;
  while (i < end) {
    final b0 = r.u8(i);
    if (b0 <= 21) {
      var op = b0;
      i += 1;
      if (b0 == 12) {
        op = 1200 + r.u8(i);
        i += 1;
      }
      if (op == 15) {
        charsetOffset = operands.isEmpty ? null : operands.last;
      } else if (op == 17) {
        charStringsOffset = operands.isEmpty ? null : operands.last;
      } else if (op == 1230) {
        if (operands.length >= 3) {
          ros = CffRos(operands[0], operands[1], operands[2]);
        }
      }
      operands.clear();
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
  return CffTopDict(charsetOffset, charStringsOffset, ros);
}

/// Parse a CFF `charset` into GID→CID (GID 0 implicit).
Map<int, int> parseCharset(Reader r, int offset, int numGlyphs) {
  final map = <int, int>{};
  final format = r.u8(offset);
  var gid = 1;
  if (format == 0) {
    var p = offset + 1;
    while (gid < numGlyphs) {
      map[gid] = r.u16(p);
      p += 2;
      gid += 1;
    }
  } else if (format == 1 || format == 2) {
    var p = offset + 1;
    while (gid < numGlyphs) {
      final first = r.u16(p);
      p += 2;
      final nLeft = format == 1 ? r.u8(p) : r.u16(p);
      p += format == 1 ? 1 : 2;
      for (var k = 0; k <= nLeft && gid < numGlyphs; k++) {
        map[gid] = first + k;
        gid += 1;
      }
    }
  } else {
    throw MalformedFontError('cff charset format $format unsupported');
  }
  return map;
}

const int _nStdStrings = 391;

/// Resolve a CFF String ID (≥ 391 only) to its string.
String resolveStringSid(Reader r, CffIndex stringIndex, int sid) {
  if (sid < _nStdStrings) {
    throw MalformedFontError(
        'cff ROS uses a standard-string SID $sid; unsupported');
  }
  final idx = sid - _nStdStrings;
  if (idx >= stringIndex.items.length) {
    throw MalformedFontError('cff SID $sid out of String INDEX range');
  }
  final item = stringIndex.items[idx];
  final codes = <int>[];
  for (var i = 0; i < item.length; i++) {
    codes.add(r.u8(item.offset + i));
  }
  return String.fromCharCodes(codes);
}

class CffRosInfo {
  final String registry;
  final String ordering;
  final int supplement;
  const CffRosInfo(this.registry, this.ordering, this.supplement);
}

/// Everything embedding needs from the `CFF ` table.
class CffInfo {
  final bool isCidKeyed;

  /// The bare `CFF `-table bytes (for FontFile3 /CIDFontType0C).
  final Uint8List programBytes;

  /// GID→CID — present iff [isCidKeyed].
  final Map<int, int>? gidToCid;

  /// Registry/Ordering/Supplement — present iff [isCidKeyed].
  final CffRosInfo? ros;
  const CffInfo(
      {required this.isCidKeyed,
      required this.programBytes,
      this.gidToCid,
      this.ros});
}

/// Parse a `CFF ` table located at `[cffOffset, cffOffset+cffLength)`.
CffInfo parseCff(Uint8List bytes, int cffOffset, int cffLength, int numGlyphs) {
  final programBytes =
      Uint8List.sublistView(bytes, cffOffset, cffOffset + cffLength);
  final r = Reader(programBytes);
  final hdrSize = r.u8(2);
  final nameIndex = readCffIndex(r, hdrSize);
  final topDictIndex = readCffIndex(r, nameIndex.end);
  final stringIndex = readCffIndex(r, topDictIndex.end);
  if (topDictIndex.items.isEmpty) {
    throw MalformedFontError('cff Top DICT INDEX is empty');
  }
  final top = topDictIndex.items[0];
  final td = parseTopDict(r, top.offset, top.offset + top.length);

  if (td.charStringsOffset == null) {
    throw MalformedFontError('cff Top DICT has no CharStrings');
  }
  final charStringsCount = r.u16(td.charStringsOffset!);
  if (charStringsCount != numGlyphs) {
    throw MalformedFontError(
      'cff CharStrings count $charStringsCount != maxp numGlyphs $numGlyphs',
    );
  }

  final tdRos = td.ros;
  if (tdRos == null) {
    return CffInfo(isCidKeyed: false, programBytes: programBytes);
  }
  final charset = td.charsetOffset;
  if (charset == null || charset <= 2) {
    throw MalformedFontError('cff CID-keyed font lacks a custom charset');
  }
  final gidToCid = parseCharset(r, charset, numGlyphs);
  final ros = CffRosInfo(
    resolveStringSid(r, stringIndex, tdRos.registrySid),
    resolveStringSid(r, stringIndex, tdRos.orderingSid),
    tdRos.supplement,
  );
  return CffInfo(
      isCidKeyed: true,
      programBytes: programBytes,
      gidToCid: gidToCid,
      ros: ros);
}
