import 'dart:typed_data';

import 'image_provider.dart';
import 'pdf_writer.dart';

/// Spec for one mock image: `w`×`h` px, optional explicit `rgb` samples.
class MockImageSpec {
  final int w;
  final int h;
  final Uint8List? rgb;
  const MockImageSpec({required this.w, required this.h, this.rgb});
}

int _hashSrc(String src) {
  var h = 0x811c9dc5;
  for (var i = 0; i < src.length; i++) {
    h ^= src.codeUnitAt(i);
    h = (h * 0x01000193) & 0xffffffff; // product < 2^53: safe on web
  }
  return h;
}

Uint8List _makeRgb(String src, int w, int h) {
  final seed = _hashSrc(src);
  final len = w * h * 3;
  final out = Uint8List(len);
  for (var i = 0; i < len; i++) {
    out[i] = (seed + i) & 0xff;
  }
  return out;
}

class _Rich {
  final int widthPx;
  final int heightPx;
  final Uint8List rgb;
  _Rich(this.widthPx, this.heightPx, this.rgb);
}

PdfImageProvider createMockImageProvider(
        {required Map<String, MockImageSpec> images}) =>
    _MockImageProvider(images);

class _MockImageProvider implements PdfImageProvider {
  final Map<String, MockImageSpec> images;
  final Map<String, PdfImageHandle> _cache = {};
  final Expando<_Rich> _rich = Expando<_Rich>('mockRich');
  _MockImageProvider(this.images);

  @override
  PdfImageHandle? resolveImage(String src) {
    final cached = _cache[src];
    if (cached != null) return cached;
    final spec = images[src];
    if (spec == null) return null;
    final rgb = spec.rgb ?? _makeRgb(src, spec.w, spec.h);
    final expectedLen = spec.w * spec.h * 3;
    if (rgb.length != expectedLen) {
      throw StateError(
        'MockImageProvider: rgb.length ${rgb.length} !== w*h*3 $expectedLen for src "$src"',
      );
    }
    final h = SimplePdfImageHandle(src);
    _rich[h] = _Rich(spec.w, spec.h, rgb);
    _cache[src] = h;
    return h;
  }

  @override
  Map<PdfImageHandle, int> writeImageObjects(
      List<PdfImageHandle> used, PdfWriter writer) {
    final map = Map<PdfImageHandle, int>.identity();
    for (final h in used) {
      final r = _rich[h];
      if (r == null) {
        throw StateError(
            'mock-image-provider: handle not resolved by this provider');
      }
      final id = writer.allocate();
      writer.writeStream(
        id,
        '<< /Type /XObject /Subtype /Image /Width ${r.widthPx} /Height ${r.heightPx} /ColorSpace /DeviceRGB /BitsPerComponent 8 >>',
        r.rgb,
      );
      map[h] = id;
    }
    return map;
  }
}
