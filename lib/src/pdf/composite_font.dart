/// The shared composite-font (Type0) object-graph writer.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'pdf_writer.dart';
import 'tounicode.dart';
import 'truetype_parser.dart';

final Set<int> _pdfNameReserved = '()<>[]{}/%#'.codeUnits.toSet();

/// Escape a string into a PDF Name token body (the part after `/`), per PDF §7.3.5.
String sanitizePdfName(String s) {
  final sb = StringBuffer();
  for (final byte in utf8.encode(s)) {
    if (byte >= 0x21 && byte <= 0x7e && !_pdfNameReserved.contains(byte)) {
      sb.writeCharCode(byte);
    } else {
      sb.write('#${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return sb.toString();
}

sealed class CompositeFontEmbed {
  const CompositeFontEmbed();
}

class TrueTypeEmbed extends CompositeFontEmbed {
  const TrueTypeEmbed();
}

class CffCidSystemInfo {
  final String registry;
  final String ordering;
  final int supplement;
  const CffCidSystemInfo({
    required this.registry,
    required this.ordering,
    required this.supplement,
  });
}

class CffEmbed extends CompositeFontEmbed {
  final CffCidSystemInfo cidSystemInfo;
  const CffEmbed(this.cidSystemInfo);
}

class CompositeFontData {
  final String baseFont;
  final Uint8List programBytes;
  final FontDescriptor descriptor;

  /// CID → advance (1000-em units).
  final Map<int, int> widths;

  /// The `/DW` default width (1000-em units).
  final int defaultWidth;

  /// CID → its Unicode text, for the `/ToUnicode` CMap.
  final Map<int, String> cidToUnicode;

  final CompositeFontEmbed embed;

  const CompositeFontData({
    required this.baseFont,
    required this.programBytes,
    required this.descriptor,
    required this.widths,
    required this.defaultWidth,
    required this.cidToUnicode,
    required this.embed,
  });
}

String _formatItalicAngle(double angle) {
  if (angle == angle.roundToDouble()) return angle.toInt().toString();
  return angle.toString();
}

/// Write the composite-font object graph for [data] through [writer] and return
/// the Type0 root object id.
int writeCompositeFontObjects(CompositeFontData data, PdfWriter writer) {
  final d = data.descriptor;
  final prog = data.programBytes;
  final baseFont = sanitizePdfName(data.baseFont);
  final fontName = sanitizePdfName(d.fontName);

  // 1. FontFile stream.
  final ffId = writer.allocate();
  if (data.embed is CffEmbed) {
    writer.writeStream(ffId, '<< /Subtype /CIDFontType0C >>', prog);
  } else {
    writer.writeStream(ffId, '<< /Length1 ${prog.length} >>', prog);
  }

  // 2. ToUnicode stream.
  final tuBytes =
      Uint8List.fromList(utf8.encode(buildToUnicodeCMap(data.cidToUnicode)));
  final tuId = writer.allocate();
  writer.writeStream(tuId, '<< >>', tuBytes);

  // 3. FontDescriptor.
  final bbox = d.fontBBox.join(' ');
  final fontFileKey = data.embed is CffEmbed ? 'FontFile3' : 'FontFile2';
  final fdId = writer.allocate();
  writer.writeObject(
    fdId,
    '<< /Type /FontDescriptor /FontName /$fontName /Flags ${d.flags} '
    '/FontBBox [$bbox] /ItalicAngle ${_formatItalicAngle(d.italicAngle)} '
    '/Ascent ${d.ascent} /Descent ${d.descent} /CapHeight ${d.capHeight} '
    '/StemV ${d.stemV} /$fontFileKey $ffId 0 R >>',
  );

  // 4. /W array in per-cid form `[ cid [w] cid [w] ... ]`.
  final sortedWidths = data.widths.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final wArray = sortedWidths.map((e) => '${e.key} [${e.value}]').join(' ');

  // 5. CIDFont descendant.
  final cidId = writer.allocate();
  final embed = data.embed;
  if (embed is CffEmbed) {
    final ros = embed.cidSystemInfo;
    writer.writeObject(
      cidId,
      '<< /Type /Font /Subtype /CIDFontType0 /BaseFont /$baseFont '
      '/CIDSystemInfo << /Registry ${pdfString(ros.registry)} /Ordering ${pdfString(ros.ordering)} /Supplement ${ros.supplement} >> '
      '/FontDescriptor $fdId 0 R /DW ${data.defaultWidth} /W [ $wArray ] >>',
    );
  } else {
    writer.writeObject(
      cidId,
      '<< /Type /Font /Subtype /CIDFontType2 /BaseFont /$baseFont '
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> '
      '/FontDescriptor $fdId 0 R /CIDToGIDMap /Identity /DW ${data.defaultWidth} /W [ $wArray ] >>',
    );
  }

  // 6. Type0 root.
  final t0Id = writer.allocate();
  writer.writeObject(
    t0Id,
    '<< /Type /Font /Subtype /Type0 /BaseFont /$baseFont '
    '/Encoding /Identity-H /DescendantFonts [$cidId 0 R] '
    '/ToUnicode $tuId 0 R >>',
  );
  return t0Id;
}
