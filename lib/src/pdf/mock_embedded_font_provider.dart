/// Mock embedded-font provider for unit-testing the composite (Type0 /
/// CIDFontType2) object-graph machinery without a real font asset.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../core/styles/computed_style.dart';
import 'composite_font.dart';
import 'font_provider.dart';
import 'pdf_writer.dart';
import 'truetype_parser.dart';

const String _sharedBaseFont = 'AAAAAA+MockFont';

String _embeddedFontKey(String family) => 'embedded:$family';

Uint8List _makeProgramBytes(String family) {
  final name = utf8.encode(family);
  const prefix = [0x00, 0x01, 0x00, 0x00, 0x4d, 0x4f, 0x43, 0x4b];
  return Uint8List.fromList([...prefix, ...name]);
}

class _MockFontData {
  final Map<int, int> cmap;
  final Map<int, int> widths;
  final Uint8List programBytes;
  final FontDescriptor descriptor;

  const _MockFontData({
    required this.cmap,
    required this.widths,
    required this.programBytes,
    required this.descriptor,
  });
}

_MockFontData _makeFontData(String family) {
  final cmap = <int, int>{};
  final widths = <int, int>{};
  for (var cp = 0x20; cp <= 0x7e; cp++) {
    cmap[cp] = cp;
    widths[cp] = cp == 65 ? 540 : 500 + (cp % 7) * 10;
  }
  const astralCp = 0x1f600;
  const astralCid = 200;
  cmap[astralCp] = astralCid;
  widths[astralCid] = 1000;
  return _MockFontData(
    cmap: cmap,
    widths: widths,
    programBytes: _makeProgramBytes(family),
    descriptor: const FontDescriptor(
      flags: 32,
      fontBBox: [-200, -250, 1000, 900],
      italicAngle: 0,
      ascent: 750,
      descent: -250,
      capHeight: 700,
      stemV: 80,
      fontName: _sharedBaseFont,
    ),
  );
}

abstract interface class MockEmbeddedFontProvider implements PdfFontProvider {
  /// Test-only accessor for the synthetic program blob written as FontFile2.
  Uint8List testProgramBytes(String family);
}

MockEmbeddedFontProvider createMockEmbeddedFontProvider({
  List<String> embeddedFamilies = const ['MockEmbedded'],
}) =>
    _MockEmbeddedFontProviderImpl(embeddedFamilies);

class _MockEmbeddedFontProviderImpl implements MockEmbeddedFontProvider {
  final Set<String> _familySet;
  final PdfFontProvider _inner = createStandard14FontProvider();
  final Map<String, _MockFontData> _dataByKey = {};
  final Map<String, _MockFontData> _dataByFamily = {};

  _MockEmbeddedFontProviderImpl(List<String> families)
      : _familySet = families.toSet() {
    for (final fam in families) {
      final data = _makeFontData(fam);
      _dataByFamily[fam] = data;
      _dataByKey[_embeddedFontKey(fam)] = data;
    }
  }

  _MockFontData _dataFor(PdfFontHandle handle) {
    final data = _dataByKey[handle.fontKey];
    if (data == null) {
      throw StateError(
          'mock-embedded: no font data for fontKey "${handle.fontKey}"');
    }
    return data;
  }

  @override
  PdfFontHandle resolveFont(ComputedStyle used) {
    final family = used.fontFamily;
    if (_familySet.contains(family)) {
      return PdfFontHandle(
        kind: PdfFontKind.embedded,
        baseFont: _sharedBaseFont,
        fontKey: _embeddedFontKey(family),
      );
    }
    return _inner.resolveFont(used);
  }

  @override
  EncodedRun encodeRun(PdfFontHandle handle, String text) {
    if (handle.kind != PdfFontKind.embedded) {
      return _inner.encodeRun(handle, text);
    }
    final data = _dataFor(handle);
    final clusters = <EncodedCluster>[];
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
      final cid = data.cmap[cp] ?? 0;
      final bytes = Uint8List.fromList([(cid >> 8) & 0xff, cid & 0xff]);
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
      if (h.kind == PdfFontKind.standard14) {
        final sub = _inner.writeFontObjects([h], writer);
        final id = sub[h];
        if (id == null) {
          throw StateError(
            'mock-embedded: inner provider returned no object for ${h.fontKey}',
          );
        }
        map[h] = id;
        continue;
      }
      final data = _dataFor(h);
      final cidToUnicode = <int, String>{};
      for (final e in data.cmap.entries) {
        cidToUnicode[e.value] = String.fromCharCode(e.key);
      }
      final compositeData = CompositeFontData(
        baseFont: h.baseFont,
        programBytes: data.programBytes,
        descriptor: data.descriptor,
        widths: data.widths,
        defaultWidth: 1000,
        cidToUnicode: cidToUnicode,
        embed: const TrueTypeEmbed(),
      );
      map[h] = writeCompositeFontObjects(compositeData, writer);
    }
    return map;
  }

  @override
  Uint8List testProgramBytes(String family) {
    final data = _dataByFamily[family];
    if (data == null) {
      throw StateError('mock-embedded: no family "$family"');
    }
    return data.programBytes;
  }
}
