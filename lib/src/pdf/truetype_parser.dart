/// A pure-byte parser for `glyf`-flavoured TrueType and OpenType-CFF sfnt fonts.
///
/// Port of `truetype-parser.ts`. Reads raw bytes only; metrics are in font
/// design units except [FontDescriptor] (1000-em space).
library;

import 'dart:typed_data';

import 'cff_parser.dart';

/// A malformed/unsupported sfnt — a host error, surfaced loudly.
class MalformedFontError extends Error {
  final String message;
  MalformedFontError(String message)
      : message = 'pdf: malformed font: $message';

  @override
  String toString() => 'MalformedFontError: $message';
}

const int _sfntVersionTrueType = 0x00010000;
const int _sfntVersionOtto = 0x4f54544f;

/// A located sfnt table within the source bytes.
class TableRecord {
  final int offset;
  final int length;
  const TableRecord(this.offset, this.length);
}

/// A PDF `/FontDescriptor`'s metrics, in 1000-em space.
class FontDescriptor {
  final int flags;
  final List<int> fontBBox;
  final double italicAngle;
  final int ascent;
  final int descent;
  final int capHeight;
  final int stemV;
  final String fontName;
  const FontDescriptor({
    required this.flags,
    required this.fontBBox,
    required this.italicAngle,
    required this.ascent,
    required this.descent,
    required this.capHeight,
    required this.stemV,
    required this.fontName,
  });
}

/// A parsed sfnt font (`glyf` TrueType or OpenType-CFF).
class ParsedFont {
  /// `"glyf"` or `"cff"`.
  final String glyphFormat;
  final CffInfo? cff;
  final int unitsPerEm;
  final int numGlyphs;
  final List<int> bbox;
  final int macStyle;
  final int indexToLocFormat;
  final int ascender;
  final int descender;

  /// Horizontal advance of glyph `gid` in design units (tail-repeat rule).
  final int Function(int gid) advanceOf;

  /// Unicode codepoint → gid (0 = .notdef).
  final int Function(int codepoint) cmapLookup;
  final Uint8List bytes;
  final Map<String, TableRecord> tables;
  final FontDescriptor descriptor;

  const ParsedFont({
    required this.glyphFormat,
    this.cff,
    required this.unitsPerEm,
    required this.numGlyphs,
    required this.bbox,
    required this.macStyle,
    required this.indexToLocFormat,
    required this.ascender,
    required this.descender,
    required this.advanceOf,
    required this.cmapLookup,
    required this.bytes,
    required this.tables,
    required this.descriptor,
  });
}

const int _flagFixedPitch = 0x1;
const int _flagNonsymbolic = 0x20;
const int _flagItalic = 0x40;
const int _flagForceBold = 0x40000;
const int _macStyleItalic = 0x2;
const int _fsSelectionUseTypoMetrics = 0x80;

/// JS-style `Math.round` (half rounds toward +infinity).
int _jsRound(num x) => (x + 0.5).floor();

FontDescriptor _buildDescriptor(
  Reader r,
  Map<String, TableRecord> tables, {
  required int unitsPerEm,
  required List<int> bbox,
  required int macStyle,
  required int hheaAscender,
  required int hheaDescender,
  required int numGlyphs,
}) {
  int s(int u) => _jsRound((u * 1000) / unitsPerEm);

  var usWeightClass = 400;
  var useTypoMetrics = false;
  var typoAscender = hheaAscender;
  var typoDescender = hheaDescender;
  int? capHeightFromOs2;
  final os2 = tables['OS/2'];
  if (os2 != null) {
    final version = r.u16(os2.offset);
    usWeightClass = r.u16(os2.offset + 4);
    final fsSelection = r.u16(os2.offset + 62);
    if (version >= 2) {
      typoAscender = r.i16(os2.offset + 68);
      typoDescender = r.i16(os2.offset + 70);
      useTypoMetrics = (fsSelection & _fsSelectionUseTypoMetrics) != 0;
      capHeightFromOs2 = r.i16(os2.offset + 88);
    }
  }

  var italicAngle = 0.0;
  var isFixedPitch = 0;
  final post = tables['post'];
  if (post != null) {
    italicAngle = r.i32(post.offset + 4) / 65536;
    isFixedPitch = r.u32(post.offset + 12);
  }

  final fontName = _readPostScriptName(r, tables, numGlyphs);

  final ascent = useTypoMetrics ? s(typoAscender) : s(hheaAscender);
  final descent = useTypoMetrics ? s(typoDescender) : s(hheaDescender);
  final capHeight = capHeightFromOs2 != null ? s(capHeightFromOs2) : ascent;

  final stemV = _jsRound(50 + (usWeightClass - 400) / 4).clamp(0, 1 << 30);

  var flags = _flagNonsymbolic;
  if ((macStyle & _macStyleItalic) != 0) flags |= _flagItalic;
  if (isFixedPitch != 0) flags |= _flagFixedPitch;
  if (usWeightClass >= 700) flags |= _flagForceBold;

  return FontDescriptor(
    flags: flags,
    fontBBox: [s(bbox[0]), s(bbox[1]), s(bbox[2]), s(bbox[3])],
    italicAngle: italicAngle,
    ascent: ascent,
    descent: descent,
    capHeight: capHeight,
    stemV: stemV,
    fontName: fontName,
  );
}

String _readPostScriptName(
    Reader r, Map<String, TableRecord> tables, int numGlyphs) {
  final synth = 'Font-$numGlyphs';
  final name = tables['name'];
  if (name == null) return synth;
  final base = name.offset;
  final count = r.u16(base + 2);
  final stringStorage = base + r.u16(base + 4);

  ({int offset, int length})? win;
  ({int offset, int length})? mac;
  for (var i = 0; i < count; i++) {
    final rec = base + 6 + i * 12;
    final platformID = r.u16(rec);
    final encodingID = r.u16(rec + 2);
    final nameID = r.u16(rec + 6);
    if (nameID != 6) continue;
    final length = r.u16(rec + 8);
    final strOffset = stringStorage + r.u16(rec + 10);
    if (platformID == 3 && encodingID == 1) {
      win = (offset: strOffset, length: length);
    } else if (platformID == 1 && encodingID == 0) {
      mac = (offset: strOffset, length: length);
    }
  }

  if (win != null) {
    final codes = <int>[];
    for (var i = 0; i + 1 < win.length; i += 2) {
      codes.add(r.u16(win.offset + i));
    }
    return String.fromCharCodes(codes);
  }
  if (mac != null) {
    final codes = <int>[];
    for (var i = 0; i < mac.length; i++) {
      codes.add(r.u8(mac.offset + i));
    }
    return String.fromCharCodes(codes);
  }
  return synth;
}

/// A bounds-checked big-endian reader over a [Uint8List].
class Reader {
  final Uint8List _bytes;
  final ByteData _view;

  Reader(Uint8List bytes)
      : _bytes = bytes,
        _view = ByteData.view(
            bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes);

  void _check(int at, int size) {
    if (at < 0 || at + size > _bytes.lengthInBytes) {
      throw MalformedFontError(
        'read of $size byte(s) at $at is past the ${_bytes.lengthInBytes}-byte buffer',
      );
    }
  }

  int u8(int at) {
    _check(at, 1);
    return _view.getUint8(at);
  }

  int u16(int at) {
    _check(at, 2);
    return _view.getUint16(at);
  }

  int i16(int at) {
    _check(at, 2);
    return _view.getInt16(at);
  }

  int u32(int at) {
    _check(at, 4);
    return _view.getUint32(at);
  }

  int i32(int at) {
    _check(at, 4);
    return _view.getInt32(at);
  }

  String tag(int at) {
    _check(at, 4);
    return String.fromCharCodes([
      _view.getUint8(at),
      _view.getUint8(at + 1),
      _view.getUint8(at + 2),
      _view.getUint8(at + 3),
    ]);
  }
}

TableRecord _requireTable(Map<String, TableRecord> tables, String tag) {
  final rec = tables[tag];
  if (rec == null) {
    throw MalformedFontError("required table '$tag' is missing");
  }
  return rec;
}

int Function(int) _buildCmapLookup(Reader r, Map<String, TableRecord> tables) {
  final cmap = tables['cmap'];
  if (cmap == null) return (_) => 0;
  final base = cmap.offset;
  final numSubtables = r.u16(base + 2);

  var bestScore = -1;
  var bestOffset = -1;
  for (var i = 0; i < numSubtables; i++) {
    final rec = base + 4 + i * 8;
    final platformID = r.u16(rec);
    final encodingID = r.u16(rec + 2);
    final subtableOffset = r.u32(rec + 4);
    var score = -1;
    if (platformID == 3 && encodingID == 10) {
      score = 3;
    } else if (platformID == 3 && encodingID == 1) {
      score = 2;
    } else if (platformID == 0) {
      score = 1;
    }
    if (score > bestScore) {
      bestScore = score;
      bestOffset = base + subtableOffset;
    }
  }
  if (bestOffset < 0) return (_) => 0;

  final format = r.u16(bestOffset);
  if (format == 4) return _makeFormat4Lookup(r, bestOffset);
  if (format == 12) return _makeFormat12Lookup(r, bestOffset);
  return (_) => throw StateError(
      'pdf: cmap format $format not supported (c.2a covers 4+12)');
}

int Function(int) _makeFormat4Lookup(Reader r, int subBase) {
  final segCount = r.u16(subBase + 6) ~/ 2;
  final endBase = subBase + 14;
  final startBase = endBase + segCount * 2 + 2;
  final deltaBase = startBase + segCount * 2;
  final rangeOffsetBase = deltaBase + segCount * 2;
  final glyphIdArrayBase = rangeOffsetBase + segCount * 2;

  return (int codepoint) {
    if (codepoint > 0xffff) return 0;
    for (var i = 0; i < segCount; i++) {
      final endCode = r.u16(endBase + i * 2);
      if (endCode < codepoint) continue;
      final startCode = r.u16(startBase + i * 2);
      if (codepoint < startCode) return 0;
      final idDelta = r.i16(deltaBase + i * 2);
      final idRangeOffset = r.u16(rangeOffsetBase + i * 2);
      if (idRangeOffset == 0) return (codepoint + idDelta) & 0xffff;
      final glyphArrayIndex =
          idRangeOffset ~/ 2 + (codepoint - startCode) - (segCount - i);
      final entry = r.u16(glyphIdArrayBase + glyphArrayIndex * 2);
      if (entry == 0) return 0;
      return (entry + idDelta) & 0xffff;
    }
    return 0;
  };
}

int Function(int) _makeFormat12Lookup(Reader r, int subBase) {
  final nGroups = r.u32(subBase + 12);
  final groupsBase = subBase + 16;
  return (int codepoint) {
    for (var i = 0; i < nGroups; i++) {
      final g = groupsBase + i * 12;
      final startCharCode = r.u32(g);
      final endCharCode = r.u32(g + 4);
      if (codepoint < startCharCode) return 0;
      if (codepoint <= endCharCode) {
        final startGlyphID = r.u32(g + 8);
        return startGlyphID + (codepoint - startCharCode);
      }
    }
    return 0;
  };
}

/// Parse an sfnt font — `glyf` TrueType or OpenType-CFF (`OTTO`).
/// Throws [MalformedFontError] on malformed/truncated input.
ParsedFont parseSfnt(Uint8List bytes) {
  final r = Reader(bytes);

  final sfntVersion = r.u32(0);
  final isCff = sfntVersion == _sfntVersionOtto;
  if (sfntVersion != _sfntVersionTrueType && !isCff) {
    throw MalformedFontError(
      'unknown sfnt version 0x${sfntVersion.toRadixString(16).padLeft(8, "0")}',
    );
  }

  final numTables = r.u16(4);
  final tables = <String, TableRecord>{};
  const directoryStart = 12;
  const entrySize = 16;
  for (var i = 0; i < numTables; i++) {
    final entry = directoryStart + i * entrySize;
    final tag = r.tag(entry);
    final offset = r.u32(entry + 8);
    final length = r.u32(entry + 12);
    tables[tag] = TableRecord(offset, length);
  }

  final head = _requireTable(tables, 'head');
  final unitsPerEm = r.u16(head.offset + 18);
  final xMin = r.i16(head.offset + 36);
  final yMin = r.i16(head.offset + 38);
  final xMax = r.i16(head.offset + 40);
  final yMax = r.i16(head.offset + 42);
  final macStyle = r.u16(head.offset + 44);
  final indexToLocFormat = r.i16(head.offset + 50);

  final hhea = _requireTable(tables, 'hhea');
  final ascender = r.i16(hhea.offset + 4);
  final descender = r.i16(hhea.offset + 6);
  final numberOfHMetrics = r.u16(hhea.offset + 34);
  if (numberOfHMetrics < 1) {
    throw MalformedFontError(
        'hhea.numberOfHMetrics must be >= 1, got $numberOfHMetrics');
  }

  final maxp = _requireTable(tables, 'maxp');
  final numGlyphs = r.u16(maxp.offset + 4);

  final hmtx = _requireTable(tables, 'hmtx');
  final advances = List<int>.filled(numberOfHMetrics, 0);
  for (var i = 0; i < numberOfHMetrics; i++) {
    advances[i] = r.u16(hmtx.offset + i * 4);
  }
  final lastAdvance = advances[numberOfHMetrics - 1];

  final cmapLookup = _buildCmapLookup(r, tables);

  int advanceOf(int gid) {
    if (gid < 0) throw MalformedFontError('advanceOf: negative gid $gid');
    if (gid >= numberOfHMetrics) return lastAdvance;
    return advances[gid];
  }

  final bbox = [xMin, yMin, xMax, yMax];

  final descriptor = _buildDescriptor(
    r,
    tables,
    unitsPerEm: unitsPerEm,
    bbox: bbox,
    macStyle: macStyle,
    hheaAscender: ascender,
    hheaDescender: descender,
    numGlyphs: numGlyphs,
  );

  String glyphFormat;
  CffInfo? cff;
  if (isCff) {
    final cffRec = _requireTable(tables, 'CFF ');
    cff = parseCff(bytes, cffRec.offset, cffRec.length, numGlyphs);
    glyphFormat = 'cff';
  } else {
    glyphFormat = 'glyf';
  }

  return ParsedFont(
    glyphFormat: glyphFormat,
    cff: cff,
    unitsPerEm: unitsPerEm,
    numGlyphs: numGlyphs,
    bbox: bbox,
    macStyle: macStyle,
    indexToLocFormat: indexToLocFormat,
    ascender: ascender,
    descender: descender,
    advanceOf: advanceOf,
    cmapLookup: cmapLookup,
    bytes: bytes,
    tables: tables,
    descriptor: descriptor,
  );
}
