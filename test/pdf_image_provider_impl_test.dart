// Port of packages/pdf/src/image-provider-impl.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/image_errors.dart';
import 'package:taleweaver/src/pdf/image_provider.dart';
import 'package:taleweaver/src/pdf/image_provider_impl.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:test/test.dart';

import 'support/pdf_png_fixtures.dart';

Uint8List _b(List<int> v) => Uint8List.fromList(v);

/// An 8x8 RGBA PNG (filter 0), constant RGB (10,20,30), alpha = column*32
/// each row → compresses (so the main image gets /Filter /FlateDecode) and
/// gives a deterministic SMask.
({Uint8List png, List<int> rgb, List<int> alpha}) rgbaPng() {
  const w = 8, h = 8;
  final rows = <int>[];
  final rgb = <int>[];
  final alpha = <int>[];
  for (var y = 0; y < h; y++) {
    rows.add(0); // filter None
    for (var x = 0; x < w; x++) {
      final a = x * 32;
      rows.addAll([10, 20, 30, a]);
      rgb.addAll([10, 20, 30]);
      alpha.add(a);
    }
  }
  return (
    png: buildPng(
        width: w, height: h, bitDepth: 8, colorType: 6, scanlines: _b(rows)),
    rgb: rgb,
    alpha: alpha,
  );
}

final Uint8List rgb3x2 = _b([
  0xff, 0xd8, //
  0xff, 0xc0, 0x00, 0x11, 0x08, 0x00, 0x02, 0x00, 0x03, 0x03, //
  0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, //
  0xff, 0xd9,
]);
final Uint8List cmykAdobe1x1 = _b([
  0xff, 0xd8, //
  0xff, 0xee, 0x00, 0x0e, 0x41, 0x64, 0x6f, 0x62, 0x65, 0x00, 0x64, 0x00,
  0x00, 0x00, 0x00, 0x02, //
  0xff, 0xc0, 0x00, 0x12, 0x08, 0x00, 0x01, 0x00, 0x01, 0x04, //
  0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, 0x04, 0x11, 0x01, //
  0xff, 0xd9,
]);

/// Resolve a src, write its XObject through a fresh PdfWriter, return the
/// parsed pdf + object id.
({ParsedPdf pdf, int id}) embedOne(PdfImageProvider provider, String src) {
  final h = provider.resolveImage(src);
  if (h == null) throw StateError('expected a handle');
  final w = PdfWriter();
  final map = provider.writeImageObjects([h], w);
  final id = map[h];
  if (id == null) throw StateError('expected an object id');
  final cat = w.allocate();
  w.writeObject(cat, '<< /Type /Catalog >>');
  return (pdf: parsePdf(w.finish(cat)), id: id);
}

void main() {
  group('createImageProvider — JPEG /DCTDecode embed', () {
    test(
        'embeds an RGB JPEG as a DCTDecode Image XObject (right dict + verbatim bytes)',
        () {
      final r = embedOne(
          createImageProvider(images: {'photo.jpg': rgb3x2}), 'photo.jpg');
      final body = r.pdf.object(r.id) ?? '';
      expect(body, contains('/Subtype /Image'));
      expect(body, contains('/Width 3'));
      expect(body, contains('/Height 2'));
      expect(body, contains('/ColorSpace /DeviceRGB'));
      expect(body, contains('/BitsPerComponent 8'));
      expect(body, contains('/Filter /DCTDecode'));
      final so = r.pdf.streamObject(r.id);
      expect(so, isNotNull, reason: 'no image stream');
      // verbatim — T1 guard skips re-compression
      expect(so!.payload.toList(), rgb3x2.toList());
    });

    test(
        'embeds an Adobe CMYK JPEG with /ColorSpace /DeviceCMYK + /Decode inversion',
        () {
      final r = embedOne(
          createImageProvider(images: {'c.jpg': cmykAdobe1x1}), 'c.jpg');
      final body = r.pdf.object(r.id) ?? '';
      expect(body, contains('/ColorSpace /DeviceCMYK'));
      expect(body, contains('/Decode [1 0 1 0 1 0 1 0]'));
      expect(body, contains('/Filter /DCTDecode'));
    });

    test('returns null for an absent src (→ grey placeholder, unchanged)', () {
      expect(
          createImageProvider(images: {}).resolveImage('missing.jpg'), isNull);
    });

    test(
        'returns null for a genuinely unrecognized format (GIF magic) — grey placeholder',
        () {
      final gif = _b([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]); // "GIF89a"
      expect(createImageProvider(images: {'x.gif': gif}).resolveImage('x.gif'),
          isNull);
    });

    test(
        'throws (MalformedImageError) on a recognized-but-malformed PNG (bare signature, no IHDR)',
        () {
      final bare = _b([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
      final provider = createImageProvider(images: {'bad.png': bare});
      expect(() => provider.resolveImage('bad.png'),
          throwsA(isA<MalformedImageError>()));
    });

    test(
        'throws at resolve time on a MALFORMED JPEG (loud failure on a format we support)',
        () {
      // JPEG magic (FF D8 FF) but a truncated SOF segment → parseJpeg throws.
      final bad = _b([0xff, 0xd8, 0xff, 0xc0, 0x00, 0xff]);
      final provider = createImageProvider(images: {'bad.jpg': bad});
      expect(
        () => provider.resolveImage('bad.jpg'),
        throwsA(predicate((e) =>
            RegExp('jpeg|past the end|truncat', caseSensitive: false)
                .hasMatch(e.toString()))),
      );
    });
  });

  group('createImageProvider — PNG /FlateDecode embed', () {
    test(
        'embeds an RGBA PNG as a FlateDecode Image XObject + a DeviceGray SMask',
        () {
      final fx = rgbaPng();
      final provider = createImageProvider(images: {'a.png': fx.png});
      final h = provider.resolveImage('a.png');
      expect(h, isNotNull);
      final w = PdfWriter();
      final map = provider.writeImageObjects([h!], w);
      // Exactly ONE mapped object per handle (the main image). The SMask is
      // written as a SEPARATE object but is NOT a map value, so the page
      // emitter structurally cannot place the SMask in page resources.
      expect(map.length, 1);
      final id = map[h]!;
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');
      final pdf = parsePdf(w.finish(cat));

      final body = pdf.object(id) ?? '';
      expect(body, contains('/Subtype /Image'));
      expect(body, contains('/Width 8'));
      expect(body, contains('/Height 8'));
      expect(body, contains('/ColorSpace /DeviceRGB'));
      expect(body, contains('/BitsPerComponent 8'));
      expect(body, contains('/Filter /FlateDecode'));

      // The /SMask reference points at a SEPARATE object id.
      final sm = RegExp(r'/SMask (\d+) 0 R').firstMatch(body);
      expect(sm, isNotNull, reason: 'expected an /SMask reference');
      final smaskId = int.parse(sm!.group(1)!);
      expect(smaskId, isNot(id));
      final smaskBody = pdf.object(smaskId) ?? '';
      expect(smaskBody, contains('/ColorSpace /DeviceGray'));
      expect(smaskBody, contains('/BitsPerComponent 8'));

      // Stream payloads (transparently inflated) byte-equal the planes.
      final mainSo = pdf.streamObject(id);
      final smaskSo = pdf.streamObject(smaskId);
      expect(mainSo, isNotNull);
      expect(smaskSo, isNotNull);
      expect(mainSo!.payload.toList(), fx.rgb);
      expect(smaskSo!.payload.toList(), fx.alpha);
    });

    test('embeds a palette PNG with /Indexed colorspace', () {
      final png = buildPng(
        width: 2,
        height: 1,
        bitDepth: 8,
        colorType: 3,
        palette: _b([255, 0, 0, 0, 255, 0]),
        scanlines: _b([0, 1, 0]),
      );
      final r = embedOne(createImageProvider(images: {'p.png': png}), 'p.png');
      final body = r.pdf.object(r.id) ?? '';
      expect(
          body, contains('/ColorSpace [/Indexed /DeviceRGB 1 <FF000000FF00>]'));
    });

    test('embeds a grayscale-tRNS PNG with a native-space color-key /Mask', () {
      // 8-bit grayscale, tRNS gray = 200 → /Mask [200 200].
      final png = buildPng(
        width: 1,
        height: 1,
        bitDepth: 8,
        colorType: 0,
        trns: _b([0, 200]),
        scanlines: _b([0, 123]),
      );
      final r = embedOne(createImageProvider(images: {'k.png': png}), 'k.png');
      final body = r.pdf.object(r.id) ?? '';
      expect(body, contains('/ColorSpace /DeviceGray'));
      expect(body, contains('/Mask [200 200]'));
      expect(body, isNot(contains('/SMask'))); // color-key, not a soft mask
    });

    test(
        'caches handles so repeated resolveImage returns the same instance (JPEG and PNG)',
        () {
      final fx = rgbaPng();
      final provider =
          createImageProvider(images: {'a.png': fx.png, 'b.jpg': rgb3x2});
      expect(
          identical(
              provider.resolveImage('a.png'), provider.resolveImage('a.png')),
          isTrue);
      expect(
          identical(
              provider.resolveImage('b.jpg'), provider.resolveImage('b.jpg')),
          isTrue);
      // both null
      expect(provider.resolveImage('absent.png'), isNull);
      expect(provider.resolveImage('absent.png'), isNull);
    });
  });
}
