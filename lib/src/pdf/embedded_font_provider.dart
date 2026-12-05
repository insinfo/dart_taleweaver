/// Real end-to-end embedded-font provider: parses each host-supplied sfnt
/// (`glyf`-flavoured TrueType or OpenType-CFF `OTTO`) once at construction,
/// encodes runs to 2-byte Identity-H content codes, subsets to used glyphs, and
/// writes the composite Type0/CIDFont/FontDescriptor/ToUnicode object graph.
library;

import 'dart:typed_data';

import '../core/styles/computed_style.dart';
import 'composite_font.dart';
import 'font_provider.dart';
import 'pdf_writer.dart';
import 'subset_font.dart';
import 'truetype_parser.dart';

int _jsRound(num x) => (x + 0.5).floor();

PdfFontProvider createEmbeddedFontProvider({
  required Map<String, Uint8List> fonts,
  PdfFontProvider? fallback,
}) =>
    _EmbeddedFontProvider(
      fonts: fonts,
      fallback: fallback ?? createStandard14FontProvider(),
    );

class _EmbeddedFontProvider implements PdfFontProvider {
  final PdfFontProvider _fallback;
  final Map<String, ParsedFont> _parsedFonts = {};
  final Map<String, Map<int, String>> _codeToUnicode = {};
  final Map<String, Map<int, int>> _codeToGid = {};

  _EmbeddedFontProvider({
    required Map<String, Uint8List> fonts,
    required PdfFontProvider fallback,
  }) : _fallback = fallback {
    for (final e in fonts.entries) {
      _parsedFonts[e.key] = parseSfnt(e.value);
    }
  }

  ParsedFont _parsedFor(String fontKey) {
    final parsed = _parsedFonts[fontKey];
    if (parsed == null) {
      throw StateError('pdf: no parsed font for embedded fontKey "$fontKey"');
    }
    return parsed;
  }

  Map<int, String> _codeMapFor(String fontKey) =>
      _codeToUnicode.putIfAbsent(fontKey, () => <int, String>{});

  Map<int, int> _codeToGidFor(String fontKey) =>
      _codeToGid.putIfAbsent(fontKey, () => <int, int>{});

  @override
  PdfFontHandle resolveFont(ComputedStyle used) {
    final family = used.fontFamily;
    final parsed = _parsedFonts[family];
    if (parsed != null) {
      return PdfFontHandle(
        kind: PdfFontKind.embedded,
        baseFont: parsed.descriptor.fontName,
        fontKey: family,
      );
    }
    return _fallback.resolveFont(used);
  }

  @override
  EncodedRun encodeRun(PdfFontHandle handle, String text) {
    if (handle.kind != PdfFontKind.embedded) {
      return _fallback.encodeRun(handle, text);
    }
    final parsed = _parsedFor(handle.fontKey);
    final fam = _codeMapFor(handle.fontKey);
    final c2g = _codeToGidFor(handle.fontKey);
    final clusters = <EncodedCluster>[];
    final cff = parsed.cff;
    final cidKeyed =
        parsed.glyphFormat == 'cff' && cff != null && cff.isCidKeyed;

    for (final cp in text.runes) {
      final ch = String.fromCharCode(cp);
      if (isPdfSoftHyphen(ch)) {
        clusters.add(EncodedCluster(
          bytes: Uint8List(0),
          unicode: ch,
          shown: false,
        ));
        continue;
      }
      final gid = parsed.cmapLookup(cp);
      final code = cidKeyed ? (cff.gidToCid?[gid] ?? 0) : gid;
      final bytes = Uint8List.fromList([(code >> 8) & 0xff, code & 0xff]);
      fam[code] = ch;
      c2g[code] = gid;
      clusters.add(EncodedCluster(bytes: bytes, unicode: ch, shown: true));
    }
    return EncodedRun(clusters: clusters, dropped: 0);
  }

  @override
  Map<PdfFontHandle, int> writeFontObjects(
    List<PdfFontHandle> usedHandles,
    PdfWriter writer,
  ) {
    final map = Map<PdfFontHandle, int>.identity();
    for (final h in usedHandles) {
      if (h.kind != PdfFontKind.embedded) {
        final sub = _fallback.writeFontObjects([h], writer);
        final id = sub[h];
        if (id == null) {
          throw StateError('pdf: fallback returned no object for ${h.fontKey}');
        }
        map[h] = id;
        continue;
      }
      final parsed = _parsedFor(h.fontKey);
      final fam = _codeMapFor(h.fontKey);
      final c2g = _codeToGidFor(h.fontKey);

      final usedGids = <int>{0, ...c2g.values};
      final widths = <int, int>{};
      for (final code in fam.keys) {
        final gid = c2g[code] ?? code;
        widths[code] =
            _jsRound((parsed.advanceOf(gid) * 1000) / parsed.unitsPerEm);
      }

      final programBytes = subsetFont(parsed, usedGids);
      final tag = subsetTag(usedGids);
      final taggedName = '$tag+${parsed.descriptor.fontName}';

      final CompositeFontEmbed embed;
      final cff = parsed.cff;
      if (parsed.glyphFormat == 'cff' && cff != null) {
        if (cff.isCidKeyed) {
          final ros = cff.ros;
          if (ros == null) {
            throw StateError('pdf: CID-keyed CFF lacks ROS');
          }
          embed = CffEmbed(CffCidSystemInfo(
            registry: ros.registry,
            ordering: ros.ordering,
            supplement: ros.supplement,
          ));
        } else {
          embed = const CffEmbed(CffCidSystemInfo(
            registry: 'Adobe',
            ordering: 'Identity',
            supplement: 0,
          ));
        }
      } else {
        embed = const TrueTypeEmbed();
      }

      final d = parsed.descriptor;
      final data = CompositeFontData(
        baseFont: taggedName,
        programBytes: programBytes,
        descriptor: FontDescriptor(
          flags: d.flags,
          fontBBox: d.fontBBox,
          italicAngle: d.italicAngle,
          ascent: d.ascent,
          descent: d.descent,
          capHeight: d.capHeight,
          stemV: d.stemV,
          fontName: taggedName,
        ),
        widths: widths,
        defaultWidth: 1000,
        cidToUnicode: fam,
        embed: embed,
      );
      map[h] = writeCompositeFontObjects(data, writer);
    }
    return map;
  }
}
