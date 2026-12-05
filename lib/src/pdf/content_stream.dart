/// PDF content-stream operator builder.
library;

import 'dart:typed_data';

import 'color.dart';

final RegExp _trailingZerosRe = RegExp(r'\.?0+$');

/// Format a number with <= 4 decimals, trailing zeros + dot trimmed.
/// Throws [RangeError] on non-finite values.
String pdfNum(num n) {
  if (!n.isFinite) {
    throw RangeError('pdf: non-finite number in content stream: $n');
  }
  final d = n.toDouble();
  if (d == 0) return '0';
  final rounded = d.roundToDouble();
  if (d == rounded && d.abs() < 9007199254740992.0) {
    return d.toInt().toString();
  }
  final formatted = d.toStringAsFixed(4).replaceFirst(_trailingZerosRe, '');
  return formatted == '-0' ? '0' : formatted;
}

String _hexString(Uint8List bytes) {
  final sb = StringBuffer('<');
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  sb.write('>');
  return sb.toString();
}

/// Accumulates PDF content-stream operators for one page as a Latin-1 string,
/// flushed to bytes.
class ContentStreamBuilder {
  final StringBuffer _out = StringBuffer();

  void setFillColor(Rgb rgb) {
    _out.write('${pdfNum(rgb.r)} ${pdfNum(rgb.g)} ${pdfNum(rgb.b)} rg\n');
  }

  /// Show [bytes] at absolute PDF text origin (x, y) in font [resourceName] at
  /// [sizePt]. Emits a self-contained `BT … Tf … Td … Tj … ET`.
  void showTextAt(
    String resourceName,
    double sizePt,
    double x,
    double y,
    Uint8List bytes,
  ) {
    _out.write(
      'BT\n$resourceName ${pdfNum(sizePt)} Tf\n'
      '${pdfNum(x)} ${pdfNum(y)} Td\n${_hexString(bytes)} Tj\nET\n',
    );
  }

  /// Save the graphics state (`q`).
  void saveState() {
    _out.write('q\n');
  }

  /// Restore the graphics state (`Q`).
  void restoreState() {
    _out.write('Q\n');
  }

  /// Intersect the clip with an axis-aligned rect (PDF point space): `re W n`.
  void clipRect(double x, double y, double w, double h) {
    _out.write(
        '${pdfNum(x)} ${pdfNum(y)} ${pdfNum(w)} ${pdfNum(h)} re\nW\nn\n');
  }

  /// Fill an axis-aligned rect (PDF point space) with [rgb].
  void fillRect(Rgb rgb, double x, double y, double w, double h) {
    _out.write(
      '${pdfNum(rgb.r)} ${pdfNum(rgb.g)} ${pdfNum(rgb.b)} rg\n'
      '${pdfNum(x)} ${pdfNum(y)} ${pdfNum(w)} ${pdfNum(h)} re\nf\n',
    );
  }

  /// Fill a circle (PDF point space) with [rgb], via the 4-Bezier approximation.
  void fillCircle(Rgb rgb, double cx, double cy, double radius) {
    final k = 0.5522847498307936 * radius;
    final r = radius;
    _out.write(
      '${pdfNum(rgb.r)} ${pdfNum(rgb.g)} ${pdfNum(rgb.b)} rg\n'
      '${pdfNum(cx + r)} ${pdfNum(cy)} m\n'
      '${pdfNum(cx + r)} ${pdfNum(cy + k)} ${pdfNum(cx + k)} ${pdfNum(cy + r)} ${pdfNum(cx)} ${pdfNum(cy + r)} c\n'
      '${pdfNum(cx - k)} ${pdfNum(cy + r)} ${pdfNum(cx - r)} ${pdfNum(cy + k)} ${pdfNum(cx - r)} ${pdfNum(cy)} c\n'
      '${pdfNum(cx - r)} ${pdfNum(cy - k)} ${pdfNum(cx - k)} ${pdfNum(cy - r)} ${pdfNum(cx)} ${pdfNum(cy - r)} c\n'
      '${pdfNum(cx + k)} ${pdfNum(cy - r)} ${pdfNum(cx + r)} ${pdfNum(cy - k)} ${pdfNum(cx + r)} ${pdfNum(cy)} c\n'
      'f\n',
    );
  }

  /// Place an image XObject: `q <cm> cm /<name> Do Q`.
  void drawImageXObject(String resourceName, List<double> cm) {
    if (cm.length != 6) {
      throw ArgumentError('drawImageXObject: cm must have 6 elements');
    }
    _out.write('q\n${cm.map(pdfNum).join(' ')} cm\n$resourceName Do\nQ\n');
  }

  /// Open a marked-content sequence linking drawn content to a structure
  /// element by MCID: `/<tag> <</MCID n>> BDC`.
  void beginMarkedContent(String tag, int mcid) {
    if (mcid < 0) {
      throw RangeError('pdf: MCID must be a non-negative integer, got $mcid');
    }
    _out.write('/$tag <</MCID $mcid>> BDC\n');
  }

  /// Close the innermost marked-content sequence: `EMC`.
  void endMarkedContent() {
    _out.write('EMC\n');
  }

  /// Open an artifact sequence: `/Artifact BDC`.
  void beginArtifact() {
    _out.write('/Artifact BDC\n');
  }

  /// Close the innermost artifact sequence: `EMC`.
  void endArtifact() {
    _out.write('EMC\n');
  }

  Uint8List toBytes() {
    final s = _out.toString();
    final b = Uint8List(s.length);
    for (var i = 0; i < s.length; i++) {
      final cu = s.codeUnitAt(i);
      if (cu > 0xff) {
        throw RangeError(
          'ContentStreamBuilder: non-Latin1 code unit U+${cu.toRadixString(16).toUpperCase()} at index $i',
        );
      }
      b[i] = cu;
    }
    return b;
  }
}
