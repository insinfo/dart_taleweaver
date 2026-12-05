/// Parse a CSS color string to PDF RGB channels in [0,1]. `rgba()` alpha is
/// flattened to opaque. `transparent` → null (caller skips the paint).
/// An unrecognized value falls back to opaque black.
library;

class Rgb {
  final double r;
  final double g;
  final double b;

  const Rgb(this.r, this.g, this.b);

  @override
  bool operator ==(Object other) =>
      other is Rgb && other.r == r && other.g == g && other.b == b;

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() => 'Rgb($r, $g, $b)';
}

/// Opaque black — the universal fallback for unrecognized/unparsable colors.
const Rgb pdfBlack = Rgb(0, 0, 0);

const Map<String, Rgb> _namedColors = {
  'black': Rgb(0, 0, 0),
  'white': Rgb(1, 1, 1),
  'red': Rgb(1, 0, 0),
  'green': Rgb(0, 128 / 255, 0),
  'blue': Rgb(0, 0, 1),
  'gray': Rgb(128 / 255, 128 / 255, 128 / 255),
  'grey': Rgb(128 / 255, 128 / 255, 128 / 255),
};

final RegExp _rgbRe = RegExp(r'^rgba?\(([^)]+)\)$');

double _channel(double n255) => (n255 / 255).clamp(0.0, 1.0);

Rgb _rgbFrom255(double? r, double? g, double? b) {
  if (r == null || g == null || b == null || r.isNaN || g.isNaN || b.isNaN) {
    return pdfBlack;
  }
  return Rgb(_channel(r), _channel(g), _channel(b));
}

/// Supported input subset: `#rgb`, `#rrggbb`, `rgb(r,g,b)`, `rgba(r,g,b,a)`,
/// named colors, or `transparent`. Anything else falls back to opaque black.
Rgb? parseCssColor(String value) {
  final v = value.trim().toLowerCase();
  if (v == 'transparent') return null;
  final named = _namedColors[v];
  if (named != null) return named;

  if (v.startsWith('#')) {
    final hex = v.substring(1);
    if (hex.length == 3) {
      final h0 = hex[0];
      final h1 = hex[1];
      final h2 = hex[2];
      return _rgbFrom255(
        int.tryParse('$h0$h0', radix: 16)?.toDouble(),
        int.tryParse('$h1$h1', radix: 16)?.toDouble(),
        int.tryParse('$h2$h2', radix: 16)?.toDouble(),
      );
    }
    if (hex.length == 6) {
      return _rgbFrom255(
        int.tryParse(hex.substring(0, 2), radix: 16)?.toDouble(),
        int.tryParse(hex.substring(2, 4), radix: 16)?.toDouble(),
        int.tryParse(hex.substring(4, 6), radix: 16)?.toDouble(),
      );
    }
    return pdfBlack;
  }

  final m = _rgbRe.firstMatch(v);
  if (m != null) {
    final body = m.group(1)!;
    final parts = body.split(',').map((p) => p.trim()).toList();
    if (parts.length >= 3) {
      return _rgbFrom255(
        double.tryParse(parts[0]),
        double.tryParse(parts[1]),
        double.tryParse(parts[2]),
      );
    }
    return pdfBlack;
  }

  return pdfBlack;
}
