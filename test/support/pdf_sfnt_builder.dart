/// SHARED TEST SUPPORT — port of
/// `packages/pdf/src/test-support/sfnt-builder.ts`: a spec-valid
/// `glyf`-flavoured TrueType (sfnt) byte builder plus an OpenType-CFF
/// (`OTTO`) fixture builder, used by the font parser/subsetter/provider
/// suites so they all build identical synthesized fonts.
///
/// Test-only: imported solely from `test/`, never from `lib/`.
library;

import 'dart:typed_data';

/// A 4-byte-aligned sfnt table. Builders produce a `{tag, body}` and
/// [buildTestSfnt] lays out the directory + bodies.
class SfntTable {
  final String tag;
  final Uint8List body;
  const SfntTable({required this.tag, required this.body});
}

class HMetric {
  final int advanceWidth;
  final int lsb;
  const HMetric({required this.advanceWidth, required this.lsb});
}

class BuildTestSfntOpts {
  final int unitsPerEm;
  final int numGlyphs;
  final List<HMetric> hMetrics;
  final int numberOfHMetrics;
  final int ascender;
  final int descender;
  final int xMin;
  final int yMin;
  final int xMax;
  final int yMax;
  final int macStyle;
  final int? indexToLocFormat;

  /// sfnt version override (defaults to 0x00010000); used to exercise
  /// OTTO/bad paths.
  final int? sfntVersion;

  /// Extra tables (cmap/OS-2/post/name).
  final List<SfntTable>? extraTables;

  const BuildTestSfntOpts({
    required this.unitsPerEm,
    required this.numGlyphs,
    required this.hMetrics,
    required this.numberOfHMetrics,
    required this.ascender,
    required this.descender,
    required this.xMin,
    required this.yMin,
    required this.xMax,
    required this.yMax,
    required this.macStyle,
    this.indexToLocFormat,
    this.sfntVersion,
    this.extraTables,
  });

  BuildTestSfntOpts copyWith({
    int? unitsPerEm,
    int? numGlyphs,
    List<HMetric>? hMetrics,
    int? numberOfHMetrics,
    int? ascender,
    int? descender,
    int? xMin,
    int? yMin,
    int? xMax,
    int? yMax,
    int? macStyle,
    int? indexToLocFormat,
    int? sfntVersion,
    List<SfntTable>? extraTables,
  }) =>
      BuildTestSfntOpts(
        unitsPerEm: unitsPerEm ?? this.unitsPerEm,
        numGlyphs: numGlyphs ?? this.numGlyphs,
        hMetrics: hMetrics ?? this.hMetrics,
        numberOfHMetrics: numberOfHMetrics ?? this.numberOfHMetrics,
        ascender: ascender ?? this.ascender,
        descender: descender ?? this.descender,
        xMin: xMin ?? this.xMin,
        yMin: yMin ?? this.yMin,
        xMax: xMax ?? this.xMax,
        yMax: yMax ?? this.yMax,
        macStyle: macStyle ?? this.macStyle,
        indexToLocFormat: indexToLocFormat ?? this.indexToLocFormat,
        sfntVersion: sfntVersion ?? this.sfntVersion,
        extraTables: extraTables ?? this.extraTables,
      );
}

/// Pad [body] up to a 4-byte boundary (sfnt tables must be 4-byte aligned).
Uint8List _pad4(Uint8List body) {
  final rem = body.length % 4;
  if (rem == 0) return body;
  final out = Uint8List(body.length + (4 - rem));
  out.setAll(0, body);
  return out;
}

Uint8List _buildHead(BuildTestSfntOpts opts) {
  final out = Uint8List(54);
  final v = ByteData.sublistView(out);
  v.setUint16(18, opts.unitsPerEm);
  v.setInt16(36, opts.xMin);
  v.setInt16(38, opts.yMin);
  v.setInt16(40, opts.xMax);
  v.setInt16(42, opts.yMax);
  v.setUint16(44, opts.macStyle);
  v.setInt16(50, opts.indexToLocFormat ?? 0);
  return out;
}

Uint8List _buildHhea(BuildTestSfntOpts opts) {
  final out = Uint8List(36);
  final v = ByteData.sublistView(out);
  v.setInt16(4, opts.ascender);
  v.setInt16(6, opts.descender);
  v.setUint16(34, opts.numberOfHMetrics);
  return out;
}

Uint8List _buildMaxp(BuildTestSfntOpts opts) {
  final out = Uint8List(6);
  ByteData.sublistView(out).setUint16(4, opts.numGlyphs);
  return out;
}

Uint8List _buildHmtx(BuildTestSfntOpts opts) {
  final out = Uint8List(opts.hMetrics.length * 4);
  final v = ByteData.sublistView(out);
  for (var i = 0; i < opts.hMetrics.length; i++) {
    final m = opts.hMetrics[i];
    v.setUint16(i * 4, m.advanceWidth);
    v.setInt16(i * 4 + 2, m.lsb);
  }
  return out;
}

/// A format-4 (segment-mapped BMP) cmap subtable spec.
class Fmt4Segment {
  final int endCode;
  final int startCode;
  final int idDelta;

  /// idRangeOffset in BYTES (per spec); 0 means resolve via idDelta.
  final int idRangeOffset;
  const Fmt4Segment({
    required this.endCode,
    required this.startCode,
    required this.idDelta,
    required this.idRangeOffset,
  });
}

/// Build a format-4 subtable body. The caller supplies the segments (the
/// terminating 0xFFFF segment must be included) and an optional glyphIdArray
/// that the idRangeOffset arithmetic indexes into. `searchRange` /
/// `entrySelector` / `rangeShift` are deliberately zeroed.
Uint8List buildCmapFormat4(
  List<Fmt4Segment> segments, [
  List<int> glyphIdArray = const [],
]) {
  final segCount = segments.length;
  final length = 2 +
      2 +
      2 +
      2 +
      6 +
      segCount * 2 +
      2 +
      segCount * 2 +
      segCount * 2 +
      segCount * 2 +
      glyphIdArray.length * 2;
  final out = Uint8List(length);
  final v = ByteData.sublistView(out);
  var p = 0;
  v.setUint16(p, 4); // format
  p += 2;
  v.setUint16(p, length);
  p += 2;
  v.setUint16(p, 0); // language
  p += 2;
  v.setUint16(p, segCount * 2);
  p += 2;
  v.setUint16(p, 0); // searchRange
  p += 2;
  v.setUint16(p, 0); // entrySelector
  p += 2;
  v.setUint16(p, 0); // rangeShift
  p += 2;
  for (final s in segments) {
    v.setUint16(p, s.endCode);
    p += 2;
  }
  v.setUint16(p, 0); // reservedPad
  p += 2;
  for (final s in segments) {
    v.setUint16(p, s.startCode);
    p += 2;
  }
  for (final s in segments) {
    v.setInt16(p, s.idDelta);
    p += 2;
  }
  for (final s in segments) {
    v.setUint16(p, s.idRangeOffset);
    p += 2;
  }
  for (final g in glyphIdArray) {
    v.setUint16(p, g);
    p += 2;
  }
  return out;
}

/// A format-12 (segmented coverage) group.
class Fmt12Group {
  final int startCharCode;
  final int endCharCode;
  final int startGlyphID;
  const Fmt12Group({
    required this.startCharCode,
    required this.endCharCode,
    required this.startGlyphID,
  });
}

/// Build a format-12 subtable body.
Uint8List buildCmapFormat12(List<Fmt12Group> groups) {
  final nGroups = groups.length;
  final length = 2 + 2 + 4 + 4 + 4 + nGroups * 12;
  final out = Uint8List(length);
  final v = ByteData.sublistView(out);
  var p = 0;
  v.setUint16(p, 12);
  p += 2;
  v.setUint16(p, 0);
  p += 2;
  v.setUint32(p, length);
  p += 4;
  v.setUint32(p, 0);
  p += 4;
  v.setUint32(p, nGroups);
  p += 4;
  for (final g in groups) {
    v.setUint32(p, g.startCharCode);
    p += 4;
    v.setUint32(p, g.endCharCode);
    p += 4;
    v.setUint32(p, g.startGlyphID);
    p += 4;
  }
  return out;
}

/// Options for [buildOs2]. Field offsets (sfnt `OS/2`): usWeightClass u16 @4,
/// fsSelection u16 @62, sTypoAscender i16 @68, sTypoDescender i16 @70,
/// sxHeight i16 @86 (v>=2), sCapHeight i16 @88 (v>=2). The body is sized to
/// the real per-version table length: v0 -> 78 bytes, v1 -> 86, v2+ -> 96.
class Os2Opts {
  final int version;
  final int? usWeightClass;
  final int? fsSelection;
  final int? sTypoAscender;
  final int? sTypoDescender;
  final int? sxHeight;
  final int? sCapHeight;
  const Os2Opts({
    required this.version,
    this.usWeightClass,
    this.fsSelection,
    this.sTypoAscender,
    this.sTypoDescender,
    this.sxHeight,
    this.sCapHeight,
  });
}

Uint8List buildOs2(Os2Opts opts) {
  final size = opts.version >= 2 ? 96 : (opts.version == 1 ? 86 : 78);
  final out = Uint8List(size);
  final v = ByteData.sublistView(out);
  v.setUint16(0, opts.version);
  v.setUint16(4, opts.usWeightClass ?? 400);
  v.setUint16(62, opts.fsSelection ?? 0);
  v.setInt16(68, opts.sTypoAscender ?? 0);
  v.setInt16(70, opts.sTypoDescender ?? 0);
  if (opts.version >= 2) {
    v.setInt16(86, opts.sxHeight ?? 0);
    v.setInt16(88, opts.sCapHeight ?? 0);
  }
  return out;
}

/// Options for [buildPost]. italicAngle Fixed16.16 i32 @4, isFixedPitch u32
/// @12.
class PostOpts {
  /// italicAngle in degrees (encoded as degrees x 65536).
  final double? italicAngle;
  final int? isFixedPitch;
  const PostOpts({this.italicAngle, this.isFixedPitch});
}

Uint8List buildPost(PostOpts opts) {
  final out = Uint8List(32);
  final v = ByteData.sublistView(out);
  v.setUint32(0, 0x00030000);
  v.setInt32(4, ((opts.italicAngle ?? 0) * 65536).round());
  v.setUint32(12, opts.isFixedPitch ?? 0);
  return out;
}

/// A single `name` record (platform/encoding/language/nameID -> a string).
class NameRecord {
  final int platformID;
  final int encodingID;
  final int languageID;
  final int nameID;

  /// The string bytes already encoded in the platform's encoding.
  final Uint8List bytes;
  const NameRecord({
    required this.platformID,
    required this.encodingID,
    required this.languageID,
    required this.nameID,
    required this.bytes,
  });
}

/// Encode a string's UTF-16 code units as UTF-16BE bytes (platform 3 /
/// encoding 1).
Uint8List utf16be(String s) {
  final out = Uint8List(s.length * 2);
  final v = ByteData.sublistView(out);
  for (var i = 0; i < s.length; i++) {
    v.setUint16(i * 2, s.codeUnitAt(i));
  }
  return out;
}

/// Encode a string as single-byte Latin-1 (platform 1 / encoding 0).
Uint8List ascii(String s) {
  final out = Uint8List(s.length);
  for (var i = 0; i < s.length; i++) {
    out[i] = s.codeUnitAt(i) & 0xff;
  }
  return out;
}

/// Build a `name` table (format 0).
Uint8List buildName(List<NameRecord> records) {
  final count = records.length;
  const headerSize = 6;
  final recordsSize = count * 12;
  final stringOffset = headerSize + recordsSize;
  final sliceOffsets = <int>[];
  var cursor = 0;
  for (final rec in records) {
    sliceOffsets.add(cursor);
    cursor += rec.bytes.length;
  }
  final total = stringOffset + cursor;
  final out = Uint8List(total);
  final v = ByteData.sublistView(out);
  v.setUint16(0, 0);
  v.setUint16(2, count);
  v.setUint16(4, stringOffset);
  for (var i = 0; i < count; i++) {
    final rec = records[i];
    final recOff = headerSize + i * 12;
    v.setUint16(recOff, rec.platformID);
    v.setUint16(recOff + 2, rec.encodingID);
    v.setUint16(recOff + 4, rec.languageID);
    v.setUint16(recOff + 6, rec.nameID);
    v.setUint16(recOff + 8, rec.bytes.length);
    v.setUint16(recOff + 10, sliceOffsets[i]);
  }
  for (var i = 0; i < count; i++) {
    out.setAll(stringOffset + sliceOffsets[i], records[i].bytes);
  }
  return out;
}

/// A cmap encoding record (platform/encoding -> subtable).
class CmapEncoding {
  final int platformID;
  final int encodingID;
  final Uint8List subtable;
  const CmapEncoding({
    required this.platformID,
    required this.encodingID,
    required this.subtable,
  });
}

/// Assemble a full `cmap` table: header (version 0 + numTables) + one encoding
/// record per subtable (4-byte-aligned subtable offsets relative to the cmap
/// start) + the subtable bodies.
Uint8List buildCmapTable(List<CmapEncoding> encodings) {
  final headerSize = 4 + encodings.length * 8;
  final offsets = <int>[];
  final paddeds = <Uint8List>[];
  var cursor = headerSize;
  for (final e in encodings) {
    final padded = _pad4(e.subtable);
    offsets.add(cursor);
    paddeds.add(padded);
    cursor += padded.length;
  }
  final out = Uint8List(cursor);
  final v = ByteData.sublistView(out);
  v.setUint16(0, 0);
  v.setUint16(2, encodings.length);
  for (var i = 0; i < encodings.length; i++) {
    final recOff = 4 + i * 8;
    v.setUint16(recOff, encodings[i].platformID);
    v.setUint16(recOff + 2, encodings[i].encodingID);
    v.setUint32(recOff + 4, offsets[i]);
  }
  for (var i = 0; i < paddeds.length; i++) {
    out.setAll(offsets[i], paddeds[i]);
  }
  return out;
}

/// Lay out a SPEC-VALID sfnt from a sfntVersion + an ordered table list.
Uint8List _assembleSfnt(int sfntVersion, List<SfntTable> tables) {
  final numTables = tables.length;
  const headerSize = 12;
  final dirSize = numTables * 16;
  final bodyStart = headerSize + dirSize;

  final offsets = <int>[];
  final paddeds = <Uint8List>[];
  var cursor = bodyStart;
  for (final t in tables) {
    final padded = _pad4(t.body);
    offsets.add(cursor);
    paddeds.add(padded);
    cursor += padded.length;
  }
  final out = Uint8List(cursor);
  final view = ByteData.sublistView(out);

  view.setUint32(0, sfntVersion);
  view.setUint16(4, numTables);
  var entrySelector = 0;
  var pow2 = 1;
  while (pow2 * 2 <= numTables) {
    pow2 *= 2;
    entrySelector++;
  }
  final searchRange = pow2 * 16;
  view.setUint16(6, searchRange);
  view.setUint16(8, entrySelector);
  view.setUint16(10, numTables * 16 - searchRange);

  for (var i = 0; i < tables.length; i++) {
    final entryOff = headerSize + i * 16;
    final tag = tables[i].tag;
    for (var c = 0; c < 4; c++) {
      out[entryOff + c] = tag.codeUnitAt(c);
    }
    view.setUint32(entryOff + 4, 0);
    view.setUint32(entryOff + 8, offsets[i]);
    view.setUint32(entryOff + 12, tables[i].body.length);
  }
  for (var i = 0; i < paddeds.length; i++) {
    out.setAll(offsets[i], paddeds[i]);
  }
  return out;
}

/// Write a SPEC-VALID sfnt (`glyf`-flavoured TrueType): sfntVersion, a real
/// table directory, then the 4-byte-aligned table bodies (head/hhea/maxp/hmtx
/// plus [BuildTestSfntOpts.extraTables]).
Uint8List buildTestSfnt(BuildTestSfntOpts opts) {
  final tables = <SfntTable>[
    SfntTable(tag: 'head', body: _buildHead(opts)),
    SfntTable(tag: 'hhea', body: _buildHhea(opts)),
    SfntTable(tag: 'maxp', body: _buildMaxp(opts)),
    SfntTable(tag: 'hmtx', body: _buildHmtx(opts)),
    ...?opts.extraTables,
  ];
  return _assembleSfnt(opts.sfntVersion ?? 0x00010000, tables);
}

// ── glyf / loca fixtures (for subset-glyf tests) ────────────────────────────

/// A minimal SIMPLE glyph: numberOfContours = 1 + filler (12 bytes, even).
Uint8List buildSimpleGlyph() {
  final out = Uint8List(12);
  ByteData.sublistView(out).setInt16(0, 1);
  return out;
}

/// A minimal COMPOSITE glyph referencing ONE component [refGid]: 10-byte
/// header (numberOfContours = -1, zeroed bbox) then flags(0) + glyphIndex +
/// 2 arg bytes. Total 16.
Uint8List buildCompositeGlyph(int refGid) {
  final out = Uint8List(16);
  final v = ByteData.sublistView(out);
  v.setInt16(0, -1);
  v.setUint16(10, 0);
  v.setUint16(12, refGid);
  return out;
}

/// A MALFORMED composite whose only component has MORE_COMPONENTS (0x20) set
/// but no room for a second record. Total 16 bytes.
Uint8List buildTruncatedComposite(int refGid) {
  final out = Uint8List(16);
  final v = ByteData.sublistView(out);
  v.setInt16(0, -1);
  v.setUint16(10, 0x0020);
  v.setUint16(12, refGid);
  return out;
}

/// Result of [buildGlyfAndLoca].
class GlyfAndLoca {
  final Uint8List glyf;
  final Uint8List loca;
  const GlyfAndLoca({required this.glyf, required this.loca});
}

/// Build `glyf` + `loca` table bodies for an ordered glyph list (index = GID).
/// Short loca stores offset/2 (each glyph padded to even); long loca stores
/// exact offsets. An empty glyph contributes 0 bytes.
GlyfAndLoca buildGlyfAndLoca(List<Uint8List> glyphs, bool longLoca) {
  final parts = <Uint8List>[];
  final offsets = <int>[0];
  var cursor = 0;
  for (final g in glyphs) {
    var body = g;
    if (!longLoca && body.length % 2 != 0) {
      final padded = Uint8List(body.length + 1);
      padded.setAll(0, body);
      body = padded;
    }
    parts.add(body);
    cursor += body.length;
    offsets.add(cursor);
  }
  final glyf = Uint8List(cursor);
  var p = 0;
  for (final part in parts) {
    glyf.setAll(p, part);
    p += part.length;
  }
  final loca = Uint8List((longLoca ? 4 : 2) * offsets.length);
  final lv = ByteData.sublistView(loca);
  for (var i = 0; i < offsets.length; i++) {
    if (longLoca) {
      lv.setUint32(i * 4, offsets[i]);
    } else {
      lv.setUint16(i * 2, offsets[i] ~/ 2);
    }
  }
  return GlyfAndLoca(glyf: glyf, loca: loca);
}

// ── OpenType-CFF (`OTTO`) test fixture ──────────────────────────────────────

Uint8List _concatBytes(List<Uint8List> parts) {
  var len = 0;
  for (final p in parts) {
    len += p.length;
  }
  final out = Uint8List(len);
  var o = 0;
  for (final p in parts) {
    out.setAll(o, p);
    o += p.length;
  }
  return out;
}

/// Build a CFF INDEX with offSize 1. count==0 encodes as `[0,0]`.
Uint8List _cffIndex(List<Uint8List> items) {
  if (items.isEmpty) return Uint8List.fromList([0, 0]);
  final offsets = <int>[1];
  var last = 1;
  for (final it in items) {
    last += it.length;
    offsets.add(last);
  }
  const offSize = 1;
  return Uint8List.fromList([
    items.length >> 8,
    items.length & 0xff,
    offSize,
    ...offsets,
    for (final it in items) ...it,
  ]);
}

/// CFF DICT integer operand in the 5-byte `29` form (big-endian i32).
Uint8List _dictInt29(int v) => Uint8List.fromList([
      29,
      (v >> 24) & 0xff,
      (v >> 16) & 0xff,
      (v >> 8) & 0xff,
      v & 0xff,
    ]);

/// CFF DICT SID operand in the 3-byte `28` form (big-endian i16).
Uint8List _dictSid28(int v) =>
    Uint8List.fromList([28, (v >> 8) & 0xff, v & 0xff]);

/// Encode a CFF DICT real operand (byte 30 + BCD nibbles, 0xf terminator).
/// Supports digits, '.', '-', 'E'.
Uint8List dictReal(String s) {
  final nibbles = <int>[];
  for (final ch in s.split('')) {
    final c = ch.codeUnitAt(0);
    if (c >= 0x30 && c <= 0x39) {
      nibbles.add(c - 48);
    } else if (ch == '.') {
      nibbles.add(0xa);
    } else if (ch == 'E') {
      nibbles.add(0xb);
    } else if (ch == '-') {
      nibbles.add(0xe);
    } else {
      throw StateError('dictReal: unsupported char $ch');
    }
  }
  nibbles.add(0xf);
  if (nibbles.length % 2 != 0) nibbles.add(0xf);
  final out = Uint8List(1 + nibbles.length ~/ 2);
  out[0] = 30;
  for (var i = 0; i < nibbles.length; i += 2) {
    out[1 + i ~/ 2] = (nibbles[i] << 4) | nibbles[i + 1];
  }
  return out;
}

class BuildTestOtfOpts {
  final int numGlyphs;
  final bool cidKeyed;

  /// CID-keyed: GID i -> cidBase + (i-1); default 5.
  final int? cidBase;

  /// CID-keyed ROS registry; default "Adobe".
  final String? registry;

  /// CID-keyed ROS ordering; default "Identity".
  final String? ordering;

  /// default 1000.
  final int? unitsPerEm;

  /// The `cmap` encoding records to embed. Defaults to a single (3,1)
  /// format-4 subtable whose ONLY segment is the 0xFFFF terminator.
  final List<CmapEncoding>? cmap;

  /// CID-keyed only: emit a full FDArray + FDSelect + per-FD Private DICT plus
  /// a Top-DICT FontMatrix (real operands).
  final bool? withFdArray;

  /// Non-CID only: emit a top-level Private DICT (op 18).
  final bool? withTopPrivate;

  const BuildTestOtfOpts({
    required this.numGlyphs,
    required this.cidKeyed,
    this.cidBase,
    this.registry,
    this.ordering,
    this.unitsPerEm,
    this.cmap,
    this.withFdArray,
    this.withTopPrivate,
  });
}

/// Build a minimal valid OpenType-CFF (`OTTO`) font wrapping a hand-built
/// `CFF ` table that `parseCff` parses. Non-CID-keyed -> no ROS; CID-keyed ->
/// a custom format-0 charset (GID i -> cidBase+i-1) plus a ROS (registry SID
/// 391, ordering SID 392, supplement 0). Uses fixed-width DICT operands so
/// the offset fixpoint is solvable in one pass.
Uint8List buildTestOtf(BuildTestOtfOpts opts) {
  final numGlyphs = opts.numGlyphs;
  final cidKeyed = opts.cidKeyed;
  final cidBase = opts.cidBase ?? 5;
  final registry = opts.registry ?? 'Adobe';
  final ordering = opts.ordering ?? 'Identity';
  final unitsPerEm = opts.unitsPerEm ?? 1000;

  final header = Uint8List.fromList([1, 0, 4, 1]);
  final nameIndex = _cffIndex([ascii('TestCFF')]);
  final stringIndex =
      cidKeyed ? _cffIndex([ascii(registry), ascii(ordering)]) : _cffIndex([]);
  final globalSubrIndex = _cffIndex([]);

  final charset = () {
    final n = numGlyphs - 1 < 0 ? 0 : numGlyphs - 1;
    final out = Uint8List(1 + n * 2);
    final v = ByteData.sublistView(out);
    out[0] = 0;
    for (var gid = 1; gid < numGlyphs; gid++) {
      v.setUint16(1 + (gid - 1) * 2, cidKeyed ? cidBase + (gid - 1) : gid);
    }
    return out;
  }();

  final charStrings = _cffIndex(
    List.generate(numGlyphs, (_) => Uint8List.fromList([139, 14])),
  );

  Uint8List buildTopDict(int charsetOffset, int charStringsOffset) {
    final parts = <Uint8List>[];
    if (cidKeyed) {
      parts.addAll([
        _dictSid28(391),
        _dictSid28(392),
        _dictInt29(0),
        Uint8List.fromList([12, 30]),
      ]);
    }
    parts.addAll([
      _dictInt29(charsetOffset),
      Uint8List.fromList([15]),
      _dictInt29(charStringsOffset),
      Uint8List.fromList([17]),
    ]);
    return _concatBytes(parts);
  }

  late final Uint8List cffBytes;
  if (cidKeyed && opts.withFdArray == true) {
    final fontMatrix = _concatBytes([
      for (final s in const ['0.001', '0', '0', '0.001', '0', '0']) dictReal(s),
      Uint8List.fromList([12, 7]),
    ]);
    final fdSelect = Uint8List(1 + numGlyphs);
    final privateDict = Uint8List.fromList([139, 20, 139, 21]);
    Uint8List buildFdDict(int privOffset) => _concatBytes([
          _dictInt29(privateDict.length),
          _dictInt29(privOffset),
          Uint8List.fromList([18]),
        ]);
    Uint8List buildTopDictFd(
      int charsetOff,
      int charStringsOff,
      int fdArrayOff,
      int fdSelectOff,
    ) =>
        _concatBytes([
          fontMatrix,
          _dictSid28(391),
          _dictSid28(392),
          _dictInt29(0),
          Uint8List.fromList([12, 30]),
          _dictInt29(charsetOff),
          Uint8List.fromList([15]),
          _dictInt29(charStringsOff),
          Uint8List.fromList([17]),
          _dictInt29(fdArrayOff),
          Uint8List.fromList([12, 36]),
          _dictInt29(fdSelectOff),
          Uint8List.fromList([12, 37]),
        ]);
    final topDictLen = buildTopDictFd(0, 0, 0, 0).length;
    final topDictIndexLen = _cffIndex([Uint8List(topDictLen)]).length;
    final fdDictLen = buildFdDict(0).length;
    final fdArrayLen = _cffIndex([Uint8List(fdDictLen)]).length;
    final prefixLen = header.length +
        nameIndex.length +
        topDictIndexLen +
        stringIndex.length +
        globalSubrIndex.length;
    final charsetOffset = prefixLen;
    final fdSelectOffset = charsetOffset + charset.length;
    final charStringsOffset = fdSelectOffset + fdSelect.length;
    final fdArrayOffset = charStringsOffset + charStrings.length;
    final privateOffset = fdArrayOffset + fdArrayLen;
    final fdDict = buildFdDict(privateOffset);
    final fdArray = _cffIndex([fdDict]);
    final topDict = buildTopDictFd(
      charsetOffset,
      charStringsOffset,
      fdArrayOffset,
      fdSelectOffset,
    );
    if (topDict.length != topDictLen || fdArray.length != fdArrayLen) {
      throw StateError(
        'buildTestOtf: FDArray fixpoint broken (DICT length changed)',
      );
    }
    cffBytes = _concatBytes([
      header,
      nameIndex,
      _cffIndex([topDict]),
      stringIndex,
      globalSubrIndex,
      charset,
      fdSelect,
      charStrings,
      fdArray,
      privateDict,
    ]);
  } else if (!cidKeyed && opts.withTopPrivate == true) {
    final privateDict = Uint8List.fromList([139, 20, 139, 21]);
    Uint8List buildTopDictPriv(
      int charsetOff,
      int charStringsOff,
      int privOff,
    ) =>
        _concatBytes([
          _dictInt29(charsetOff),
          Uint8List.fromList([15]),
          _dictInt29(charStringsOff),
          Uint8List.fromList([17]),
          _dictInt29(privateDict.length),
          _dictInt29(privOff),
          Uint8List.fromList([18]),
        ]);
    final topDictLen = buildTopDictPriv(0, 0, 0).length;
    final topDictIndexLen = _cffIndex([Uint8List(topDictLen)]).length;
    final prefixLen = header.length +
        nameIndex.length +
        topDictIndexLen +
        stringIndex.length +
        globalSubrIndex.length;
    final charsetOffset = prefixLen;
    final charStringsOffset = charsetOffset + charset.length;
    final privateOffset = charStringsOffset + charStrings.length;
    final topDict =
        buildTopDictPriv(charsetOffset, charStringsOffset, privateOffset);
    if (topDict.length != topDictLen) {
      throw StateError(
        'buildTestOtf: withTopPrivate fixpoint broken (Top DICT length changed)',
      );
    }
    cffBytes = _concatBytes([
      header,
      nameIndex,
      _cffIndex([topDict]),
      stringIndex,
      globalSubrIndex,
      charset,
      charStrings,
      privateDict,
    ]);
  } else {
    final topDictLen = buildTopDict(0, 0).length;
    final topDictIndexLen = _cffIndex([Uint8List(topDictLen)]).length;
    final charsetOffset = header.length +
        nameIndex.length +
        topDictIndexLen +
        stringIndex.length +
        globalSubrIndex.length;
    final charStringsOffset = charsetOffset + charset.length;
    final topDict = buildTopDict(charsetOffset, charStringsOffset);
    if (topDict.length != topDictLen) {
      throw StateError(
        'buildTestOtf: Top DICT length changed with real offsets (fixpoint broken)',
      );
    }
    cffBytes = _concatBytes([
      header,
      nameIndex,
      _cffIndex([topDict]),
      stringIndex,
      globalSubrIndex,
      charset,
      charStrings,
    ]);
  }

  final sfntOpts = BuildTestSfntOpts(
    unitsPerEm: unitsPerEm,
    numGlyphs: numGlyphs,
    hMetrics: List.generate(
      numGlyphs,
      (_) => const HMetric(advanceWidth: 500, lsb: 0),
    ),
    numberOfHMetrics: numGlyphs,
    ascender: 800,
    descender: -200,
    xMin: 0,
    yMin: -200,
    xMax: 500,
    yMax: 800,
    macStyle: 0,
  );
  final cmap = buildCmapTable(
    opts.cmap ??
        [
          CmapEncoding(
            platformID: 3,
            encodingID: 1,
            subtable: buildCmapFormat4(const [
              Fmt4Segment(
                endCode: 0xffff,
                startCode: 0xffff,
                idDelta: 1,
                idRangeOffset: 0,
              ),
            ]),
          ),
        ],
  );
  final tables = <SfntTable>[
    SfntTable(tag: 'head', body: _buildHead(sfntOpts)),
    SfntTable(tag: 'hhea', body: _buildHhea(sfntOpts)),
    SfntTable(tag: 'maxp', body: _buildMaxp(sfntOpts)),
    SfntTable(tag: 'hmtx', body: _buildHmtx(sfntOpts)),
    SfntTable(tag: 'cmap', body: cmap),
    SfntTable(tag: 'OS/2', body: buildOs2(const Os2Opts(version: 3))),
    SfntTable(tag: 'post', body: buildPost(const PostOpts())),
    SfntTable(
      tag: 'name',
      body: buildName([
        NameRecord(
          platformID: 3,
          encodingID: 1,
          languageID: 0x409,
          nameID: 6,
          bytes: utf16be('TestCFF'),
        ),
      ]),
    ),
    SfntTable(tag: 'CFF ', body: cffBytes),
  ];
  return _assembleSfnt(0x4f54544f, tables);
}
