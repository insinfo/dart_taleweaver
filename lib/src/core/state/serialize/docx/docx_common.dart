/// Shared vocabulary of the DOCX importer and exporter: units, colours,
/// bookmark-name encoding, dates, media types and the editor baseline that
/// the exported `styles.xml` describes.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../../styles/font_size_units.dart';

/// Font family / size the editor shows for an unformatted run. The exported
/// `docDefaults` declare them, and the importer does not materialise a
/// style-derived value that merely restates them.
///
/// [docxBaselineFontSize] is in **points** (Word's 12pt); the model's
/// `fontSize` is px, so the same baseline as a model value is
/// [docxBaselineFontSizePx] (the cascade's initial 16px).
const String docxBaselineFont = 'Calibri';
const double docxBaselineFontSize = defaultFontSizePt;

/// [docxBaselineFontSize] as a model `fontSize` (px).
final double docxBaselineFontSizePx = fontSizePtToPx(docxBaselineFontSize);

/// Model `fontSize` (px) for an OOXML `w:sz` / `w:szCs` value (half-points):
/// `w:sz="22"` → 11pt → 14.67px.
double docxFontSizeFromHalfPoints(num halfPoints) =>
    fontSizePtToPx(halfPoints / 2);

/// OOXML `w:sz` (half-points) for a model `fontSize` (px): 16px → 12pt → 24.
int docxHalfPointsFromFontSize(num px) => (fontSizePxToPt(px) * 2).round();

/// Paragraph spacing the exported `Normal` style declares (the editor's
/// default paragraph look), likewise not materialised on import.
const double docxBaselineSpaceAfter = 6;
const double docxBaselineLineHeight = 1.2;

/// Default heading sizes of the editor's heading component, as model
/// `fontSize` values (**px**, `components/heading.dart`): Título 1 = 32px =
/// 24pt, exported as `w:sz="48"`.
const Map<int, double> docxHeadingSizes = {
  1: 32.0,
  2: 28.0,
  3: 24.0,
  4: 20.0,
  5: 18.0,
  6: 16.0,
};

/// Style id of the hidden helper paragraph that carries a section break after
/// a table, a floating image, or closes a table cell after a nested table.
const String docxHelperStyleId = 'TaleweaverHelper';

/// Twips per point.
const int twipsPerPoint = 20;

/// EMUs per point.
const int emuPerPoint = 12700;

/// Rounds a length to hundredths of a point (OOXML integer units round-trip
/// through this without accumulating binary noise).
double roundPt(double value) => (value * 100).roundToDouble() / 100;

/// Parses an OOXML measure (twips by default, or a universal measure such as
/// `1in`, `2.5cm`, `12pt`) into points.
double? measureToPt(String? raw, {double unitsPerPoint = 20}) {
  if (raw == null) return null;
  final value = raw.trim();
  final match =
      RegExp(r'^(-?[0-9]*\.?[0-9]+)(mm|cm|in|pt|pc|pi)?$').firstMatch(value);
  if (match == null) return null;
  final number = double.tryParse(match.group(1)!);
  if (number == null) return null;
  return switch (match.group(2)) {
    null => roundPt(number / unitsPerPoint),
    'mm' => roundPt(number * 72 / 25.4),
    'cm' => roundPt(number * 72 / 2.54),
    'in' => roundPt(number * 72),
    'pt' => roundPt(number),
    _ => roundPt(number * 12),
  };
}

/// Points → integer twips.
int ptToTwips(num pt) => (pt * twipsPerPoint).round();

/// Points → integer EMUs.
int ptToEmu(num pt) => (pt * emuPerPoint).round();

/// Word highlight colour names and their RGB values.
const Map<String, String> wordHighlightColors = {
  'yellow': 'ffff00',
  'green': '00ff00',
  'cyan': '00ffff',
  'magenta': 'ff00ff',
  'blue': '0000ff',
  'red': 'ff0000',
  'darkBlue': '000080',
  'darkCyan': '008080',
  'darkGreen': '008000',
  'darkMagenta': '800080',
  'darkRed': '800000',
  'darkYellow': '808000',
  'darkGray': '808080',
  'lightGray': 'c0c0c0',
  'black': '000000',
  'white': 'ffffff',
};

const Map<String, String> _cssNamedColors = {
  'black': '000000',
  'white': 'ffffff',
  'red': 'ff0000',
  'green': '008000',
  'lime': '00ff00',
  'blue': '0000ff',
  'yellow': 'ffff00',
  'cyan': '00ffff',
  'aqua': '00ffff',
  'magenta': 'ff00ff',
  'fuchsia': 'ff00ff',
  'gray': '808080',
  'grey': '808080',
  'silver': 'c0c0c0',
  'maroon': '800000',
  'olive': '808000',
  'navy': '000080',
  'purple': '800080',
  'teal': '008080',
  'orange': 'ffa500',
};

/// A CSS-ish colour (`#rgb`, `#rrggbb`, a few names, `rgb()`) → `RRGGBB`,
/// or null when it cannot be represented in OOXML.
String? cssToHex(Object? color) {
  if (color is! String) return null;
  final value = color.trim().toLowerCase();
  if (value.startsWith('#')) {
    final hex = value.substring(1);
    if (RegExp(r'^[0-9a-f]{6}$').hasMatch(hex)) return hex.toUpperCase();
    if (RegExp(r'^[0-9a-f]{8}$').hasMatch(hex)) {
      return hex.substring(0, 6).toUpperCase();
    }
    if (RegExp(r'^[0-9a-f]{3,4}$').hasMatch(hex)) {
      return '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}'
          .toUpperCase();
    }
    return null;
  }
  final named = _cssNamedColors[value];
  if (named != null) return named.toUpperCase();
  final rgb = RegExp(r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)').firstMatch(
    value,
  );
  if (rgb != null) {
    String part(int g) => int.parse(rgb.group(g)!)
        .clamp(0, 255)
        .toRadixString(16)
        .padLeft(2, '0');
    return '${part(1)}${part(2)}${part(3)}'.toUpperCase();
  }
  return null;
}

/// OOXML `RRGGBB` → editor colour `#rrggbb` (null for `auto` / invalid).
String? hexToCss(String? hex) {
  if (hex == null) return null;
  final value = hex.trim().toLowerCase();
  if (!RegExp(r'^[0-9a-f]{6}$').hasMatch(value)) return null;
  return '#$value';
}

// ---------------------------------------------------------------------------
// Bookmark names
// ---------------------------------------------------------------------------

final RegExp _uuid =
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final RegExp _wordName = RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,39}$');

/// Encodes an editor bookmark id as a Word bookmark name (≤ 40 chars,
/// letters/digits/underscore). Editor UUIDs become hidden `_Tw…` names;
/// other ids that are already valid names are kept verbatim; anything else
/// is hex-encoded when short enough. Returns null when no reversible name
/// fits (the caller then allocates an opaque one).
String? bookmarkIdToName(String id) {
  if (_uuid.hasMatch(id)) return '_Tw${id.replaceAll('-', '')}';
  if (_wordName.hasMatch(id) && !id.startsWith('_Tw')) return id;
  final hex = utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0'));
  final name = '_TwX${hex.join()}';
  return name.length <= 40 ? name : null;
}

/// Inverse of [bookmarkIdToName].
String bookmarkNameToId(String name) {
  final uuid = RegExp(r'^_Tw([0-9a-f]{32})$').firstMatch(name);
  if (uuid != null) {
    final h = uuid.group(1)!;
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }
  final hex = RegExp(r'^_TwX((?:[0-9a-f]{2})+)$').firstMatch(name);
  if (hex != null) {
    final h = hex.group(1)!;
    final bytes = <int>[
      for (var k = 0; k < h.length; k += 2)
        int.parse(h.substring(k, k + 2), radix: 16),
    ];
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return name;
    }
  }
  return name;
}

// ---------------------------------------------------------------------------
// Dates
// ---------------------------------------------------------------------------

/// Epoch milliseconds → `w:date` (UTC, second precision as Word writes it).
String docxDate(int epochMs) {
  final date = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-${two(date.month)}-'
      '${two(date.day)}T${two(date.hour)}:${two(date.minute)}:'
      '${two(date.second)}Z';
}

/// `w:date` → epoch milliseconds (0 when absent or malformed).
int parseDocxDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return 0;
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return 0;
  return parsed.millisecondsSinceEpoch;
}

// ---------------------------------------------------------------------------
// Media
// ---------------------------------------------------------------------------

/// Raster media types the editor can display, by file extension.
const Map<String, String> docxRasterMediaTypes = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'jpe': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'avif': 'image/avif',
};

/// Sniffs a raster media type from its magic bytes.
String? sniffImageType(Uint8List bytes) {
  bool starts(List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var k = 0; k < magic.length; k++) {
      if (bytes[k] != magic[k]) return false;
    }
    return true;
  }

  if (starts(const [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (starts(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (starts(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (bytes.length > 12 &&
      starts(const [0x52, 0x49, 0x46, 0x46]) &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length > 12 &&
      String.fromCharCodes(bytes.sublist(4, 12)).startsWith('ftypavif')) {
    return 'image/avif';
  }
  return null;
}

/// File extension for a media type.
String extensionForMediaType(String mediaType) => switch (mediaType) {
      'image/png' => 'png',
      'image/jpeg' => 'jpeg',
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      'image/avif' => 'avif',
      _ => 'bin',
    };

/// Decodes a `data:image/...;base64,` URL. Returns null for anything else.
({String mediaType, Uint8List bytes})? decodeImageDataUrl(String src) {
  final match = RegExp(
    r'^data:(image/[a-z0-9.+-]+);base64,(.*)$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(src.trim());
  if (match == null) return null;
  try {
    final bytes = base64Decode(match.group(2)!.replaceAll(RegExp(r'\s'), ''));
    return (mediaType: match.group(1)!.toLowerCase(), bytes: bytes);
  } on FormatException {
    return null;
  }
}

/// Resolves a relationship [target] relative to the part [source].
String resolvePartTarget(String source, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final slash = source.lastIndexOf('/');
  final base = slash < 0 ? <String>[] : source.substring(0, slash).split('/');
  for (final segment in target.split('/')) {
    if (segment == '..') {
      if (base.isNotEmpty) base.removeLast();
    } else if (segment != '.' && segment.isNotEmpty) {
      base.add(segment);
    }
  }
  return base.join('/');
}

/// The `.rels` part name of a package part.
String relsPartOf(String part) {
  final slash = part.lastIndexOf('/');
  return slash < 0
      ? '_rels/$part.rels'
      : '${part.substring(0, slash)}/_rels/${part.substring(slash + 1)}.rels';
}

/// Counter style ↔ `w:numFmt` / page-number field switch.
String counterStyleToNumFmt(String style) => switch (style) {
      'lower-alpha' => 'lowerLetter',
      'upper-alpha' => 'upperLetter',
      'lower-roman' => 'lowerRoman',
      'upper-roman' => 'upperRoman',
      'disc' || 'circle' || 'square' => 'bullet',
      _ => 'decimal',
    };

String? numFmtToCounterStyle(String? fmt) => switch (fmt) {
      'decimal' => 'decimal',
      'lowerLetter' => 'lower-alpha',
      'upperLetter' => 'upper-alpha',
      'lowerRoman' => 'lower-roman',
      'upperRoman' => 'upper-roman',
      _ => null,
    };

/// Field `\*` format switch ↔ counter style.
String? fieldSwitchToCounterStyle(String? value) => switch (value) {
      'Arabic' || 'ARABIC' || 'arabic' => 'decimal',
      'roman' => 'lower-roman',
      'ROMAN' || 'Roman' => 'upper-roman',
      'alphabetic' => 'lower-alpha',
      'ALPHABETIC' || 'Alphabetic' => 'upper-alpha',
      _ => null,
    };

String? counterStyleToFieldSwitch(String? style) => switch (style) {
      'lower-roman' => 'roman',
      'upper-roman' => 'ROMAN',
      'lower-alpha' => 'alphabetic',
      'upper-alpha' => 'ALPHABETIC',
      _ => null,
    };
