import 'dart:typed_data';

import 'image_provider.dart';
import 'jpeg_parser.dart';
import 'pdf_writer.dart';
import 'png_decode.dart';

sealed class _Resolved {}

class _JpegResolved extends _Resolved {
  final Uint8List bytes;
  final JpegImageInfo info;
  _JpegResolved(this.bytes, this.info);
}

class _PngResolved extends _Resolved {
  final DecodedPng decoded;
  _PngResolved(this.decoded);
}

/// In-package image provider. The host supplies source file bytes per `src`.
/// JPEG embeds verbatim via /DCTDecode; PNG is decoded and embedded raw (the
/// writer Flate-compresses), with a DeviceGray /SMask or color-key /Mask.
PdfImageProvider createImageProvider(
        {required Map<String, Uint8List> images}) =>
    _ImageProviderImpl(images);

bool _isJpeg(Uint8List b) =>
    b.length >= 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff;

bool _isPng(Uint8List b) =>
    b.length >= 8 &&
    b[0] == 0x89 &&
    b[1] == 0x50 &&
    b[2] == 0x4e &&
    b[3] == 0x47 &&
    b[4] == 0x0d &&
    b[5] == 0x0a &&
    b[6] == 0x1a &&
    b[7] == 0x0a;

String _toHex(Uint8List b) {
  final sb = StringBuffer();
  for (final v in b) {
    sb.write(v.toRadixString(16).toUpperCase().padLeft(2, '0'));
  }
  return sb.toString();
}

String _colorSpaceDict(PngColorSpace cs) => switch (cs) {
      PngDeviceGray() => '/DeviceGray',
      PngDeviceRGB() => '/DeviceRGB',
      PngIndexed(:final hival, :final palette) =>
        '[/Indexed /DeviceRGB $hival <${_toHex(palette)}>]',
    };

class _ImageProviderImpl implements PdfImageProvider {
  final Map<String, Uint8List> images;
  final Expando<_Resolved> _rich = Expando<_Resolved>('imageRich');
  final Map<String, PdfImageHandle?> _cache = {};
  _ImageProviderImpl(this.images);

  @override
  PdfImageHandle? resolveImage(String src) {
    if (_cache.containsKey(src)) return _cache[src];
    final bytes = images[src];
    if (bytes == null) {
      _cache[src] = null;
      return null;
    }
    if (_isJpeg(bytes)) {
      final info = parseJpeg(bytes);
      final handle = SimplePdfImageHandle(src);
      _rich[handle] = _JpegResolved(bytes, info);
      _cache[src] = handle;
      return handle;
    }
    if (_isPng(bytes)) {
      final decoded = decodePng(bytes);
      final handle = SimplePdfImageHandle(src);
      _rich[handle] = _PngResolved(decoded);
      _cache[src] = handle;
      return handle;
    }
    _cache[src] = null;
    return null;
  }

  @override
  Map<PdfImageHandle, int> writeImageObjects(
      List<PdfImageHandle> used, PdfWriter writer) {
    final out = Map<PdfImageHandle, int>.identity();
    for (final handle in used) {
      final r = _rich[handle];
      if (r == null) {
        throw StateError(
            'createImageProvider: handle not resolved by this provider');
      }
      if (r is _JpegResolved) {
        final info = r.info;
        final decode = info.invertCmyk ? ' /Decode [1 0 1 0 1 0 1 0]' : '';
        final id = writer.allocate();
        writer.writeStream(
          id,
          '<< /Type /XObject /Subtype /Image /Width ${info.width} /Height ${info.height} /ColorSpace /${info.colorSpace} /BitsPerComponent 8 /Filter /DCTDecode$decode >>',
          r.bytes,
        );
        out[handle] = id;
        continue;
      }
      final dec = (r as _PngResolved).decoded;
      var smaskRef = '';
      final sm = dec.smask;
      if (sm != null) {
        final smaskId = writer.allocate();
        writer.writeStream(
          smaskId,
          '<< /Type /XObject /Subtype /Image /Width ${sm.width} /Height ${sm.height} /ColorSpace /DeviceGray /BitsPerComponent 8 >>',
          sm.samples,
        );
        smaskRef = ' /SMask $smaskId 0 R';
      }
      final ck = dec.colorKeyMask;
      final maskRef = ck != null ? ' /Mask [${ck.join(' ')}]' : '';
      final id = writer.allocate();
      writer.writeStream(
        id,
        '<< /Type /XObject /Subtype /Image /Width ${dec.width} /Height ${dec.height} /ColorSpace ${_colorSpaceDict(dec.colorSpace)} /BitsPerComponent ${dec.bitsPerComponent}$smaskRef$maskRef >>',
        dec.samples,
      );
      out[handle] = id;
    }
    return out;
  }
}
