/// PDF font provider contract and standard-14 baseline implementation.
library;

import 'dart:typed_data';

import '../core/styles/computed_style.dart';
import '../core/styles/style.dart';
import 'pdf_writer.dart';
import 'winansi.dart';

/// Soft hyphen (U+00AD) — never painted, never enters subsetting, `/W`, or `/ToUnicode`.
bool isPdfSoftHyphen(String ch) => ch == '\u00AD';

/// One encoded display cluster: the bytes to show + its logical Unicode.
/// [shown] == false marks a cluster that is never painted (U+00AD SOFT HYPHEN).
class EncodedCluster {
  final Uint8List bytes;
  final String unicode;
  final bool shown;

  const EncodedCluster({
    required this.bytes,
    required this.unicode,
    required this.shown,
  });
}

class EncodedRun {
  final List<EncodedCluster> clusters;

  /// Count of codepoints dropped to '?' (out of the provider's coverage).
  final int dropped;

  const EncodedRun({required this.clusters, required this.dropped});
}

enum PdfFontKind { standard14, embedded }

/// A resolved font handle. [baseFont] is the PostScript name; [fontKey] is the
/// per-program identity the emitter de-dupes and resource-names by.
class PdfFontHandle {
  final PdfFontKind kind;
  final String baseFont;
  final String fontKey;

  const PdfFontHandle({
    required this.kind,
    required this.baseFont,
    required this.fontKey,
  });
}

/// The injected font capability.
abstract interface class PdfFontProvider {
  /// Map a [ComputedStyle] to a font handle.
  PdfFontHandle resolveFont(ComputedStyle used);

  /// Encode a text run into display clusters + bytes.
  EncodedRun encodeRun(PdfFontHandle handle, String text);

  /// Allocate and write PDF font objects for [usedHandles] and return a
  /// handle → objectId map (identity-keyed).
  Map<PdfFontHandle, int> writeFontObjects(
    List<PdfFontHandle> usedHandles,
    PdfWriter writer,
  );
}

bool _isBold(FontWeight weight) {
  final v = weight.value;
  if (v is num) return v >= 600;
  return v == 'bold' || v == 'bolder';
}

final RegExp _serifNamedRe =
    RegExp(r'\b(times|georgia|garamond|cambria|book antiqua)\b');
final RegExp _monoNamedRe = RegExp(r'\b(mono|courier|consolas|menlo)\b');

bool _isSerif(String family) {
  final f = family.toLowerCase();
  if (f.contains('serif') && !f.contains('sans')) return true;
  return _serifNamedRe.hasMatch(f);
}

bool _isMono(String family) {
  final f = family.toLowerCase();
  return _monoNamedRe.hasMatch(f);
}

String _baseFontFor(ComputedStyle used) {
  final bold = _isBold(used.fontWeight);
  final italic =
      used.fontStyle == FontStyle.italic || used.fontStyle == FontStyle.oblique;
  final family = used.fontFamily.isEmpty ? 'sans-serif' : used.fontFamily;
  if (_isMono(family)) {
    if (bold && italic) return 'Courier-BoldOblique';
    if (bold) return 'Courier-Bold';
    if (italic) return 'Courier-Oblique';
    return 'Courier';
  }
  if (_isSerif(family)) {
    if (bold && italic) return 'Times-BoldItalic';
    if (bold) return 'Times-Bold';
    if (italic) return 'Times-Italic';
    return 'Times-Roman';
  }
  if (bold && italic) return 'Helvetica-BoldOblique';
  if (bold) return 'Helvetica-Bold';
  if (italic) return 'Helvetica-Oblique';
  return 'Helvetica';
}

/// The default zero-dependency provider: standard-14 simple Type1 fonts,
/// WinAnsi-encoded.
PdfFontProvider createStandard14FontProvider() => _Standard14FontProvider();

class _Standard14FontProvider implements PdfFontProvider {
  @override
  PdfFontHandle resolveFont(ComputedStyle used) {
    final baseFont = _baseFontFor(used);
    return PdfFontHandle(
      kind: PdfFontKind.standard14,
      baseFont: baseFont,
      fontKey: baseFont,
    );
  }

  @override
  EncodedRun encodeRun(PdfFontHandle handle, String text) {
    final clusters = <EncodedCluster>[];
    var dropped = 0;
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
      final enc = encodeWinAnsi(ch);
      dropped += enc.dropped;
      clusters.add(EncodedCluster(
        bytes: enc.bytes,
        unicode: ch,
        shown: true,
      ));
    }
    return EncodedRun(clusters: clusters, dropped: dropped);
  }

  @override
  Map<PdfFontHandle, int> writeFontObjects(
    List<PdfFontHandle> usedHandles,
    PdfWriter writer,
  ) {
    final map = Map<PdfFontHandle, int>.identity();
    for (final h in usedHandles) {
      final id = writer.allocate();
      writer.writeObject(
        id,
        '<< /Type /Font /Subtype /Type1 /BaseFont /${h.baseFont} /Encoding /WinAnsiEncoding >>',
      );
      map[h] = id;
    }
    return map;
  }
}
