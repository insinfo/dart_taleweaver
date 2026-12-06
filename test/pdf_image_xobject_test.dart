// Port of packages/pdf/src/image-xobject.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/mock_image_provider.dart';
import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:test/test.dart';

void main() {
  group('PdfImageProvider — Image XObject graph (mock)', () {
    test('resolves an image to a DeviceRGB handle', () {
      final p = createMockImageProvider(
          images: {'/a.png': const MockImageSpec(w: 2, h: 2)});
      final h = p.resolveImage('/a.png');
      expect(h, isNotNull);
      expect(h!.imageKey, '/a.png');
    });

    test(
        'writes a valid Image XObject whose stream payload byte-equals the rgb samples',
        () {
      final p = createMockImageProvider(
          images: {'/a.png': const MockImageSpec(w: 2, h: 2)});
      final h = p.resolveImage('/a.png')!;
      final w = PdfWriter();
      final map = p.writeImageObjects([h], w);
      final id = map[h];
      expect(id, isNotNull);
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');
      final pdf = parsePdf(w.finish(cat));
      final body = pdf.object(id!) ?? '';
      expect(body, contains('/Type /XObject'));
      expect(body, contains('/Subtype /Image'));
      expect(body, contains('/Width 2'));
      expect(body, contains('/Height 2'));
      expect(body, contains('/ColorSpace /DeviceRGB'));
      expect(body, contains('/BitsPerComponent 8'));
      final so = pdf.streamObject(id);
      expect(so, isNotNull);
      expect(so!.payload.length, 2 * 2 * 3);
      // 2*2*3; stays raw — too small to compress (no-expansion guard)
      expect(so.dict, contains('/Length 12'));
    });

    test('two distinct srcs produce byte-different rgb payloads', () {
      final p = createMockImageProvider(images: {
        '/a.png': const MockImageSpec(w: 1, h: 1),
        '/b.png': const MockImageSpec(w: 1, h: 1),
      });
      final a = p.resolveImage('/a.png')!;
      final b = p.resolveImage('/b.png')!;
      final wa = PdfWriter();
      final objA = p.writeImageObjects([a], wa)[a]!;
      final catA = wa.allocate();
      wa.writeObject(catA, '<< /Type /Catalog >>');
      final soA = parsePdf(wa.finish(catA)).streamObject(objA);
      final wb = PdfWriter();
      final objB = p.writeImageObjects([b], wb)[b]!;
      final catB = wb.allocate();
      wb.writeObject(catB, '<< /Type /Catalog >>');
      final soB = parsePdf(wb.finish(catB)).streamObject(objB);
      expect(soA, isNotNull);
      expect(soB, isNotNull);
      expect(soA!.payload.toList(), isNot(equals(soB!.payload.toList())));
    });

    test("returns null for a src the provider doesn't know", () {
      final p = createMockImageProvider(
          images: {'/a.png': const MockImageSpec(w: 1, h: 1)});
      expect(p.resolveImage('/missing.png'), isNull);
    });

    test(
        'caches handles by src so repeated resolveImage returns the same instance (identity-keyed dedup)',
        () {
      final p = createMockImageProvider(
          images: {'/a.png': const MockImageSpec(w: 1, h: 1)});
      expect(identical(p.resolveImage('/a.png'), p.resolveImage('/a.png')),
          isTrue);
    });

    test("throws when an explicit rgb's length doesn't equal w*h*3", () {
      expect(
        () => createMockImageProvider(images: {
          '/a.png':
              MockImageSpec(w: 2, h: 2, rgb: Uint8List.fromList([1, 2, 3])),
        }).resolveImage('/a.png'),
        throwsA(predicate((e) => RegExp(r'rgb.length').hasMatch(e.toString()))),
      );
    });
  });
}
