// Port of packages/pdf/src/pdf-parse.test.ts.
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/pdf_parse.dart';
import 'package:taleweaver/src/pdf/pdf_writer.dart';
import 'package:test/test.dart';

void main() {
  group('parsePdf streamObject', () {
    test(
        "extracts a stream payload by /Length even when it contains 'endobj' "
        'bytes', () {
      final w = PdfWriter();
      final id = w.allocate();
      // 1, 2, 255, then ASCII "endobj", then 7 — 10 bytes total
      final payload = Uint8List.fromList(
          [1, 2, 255, 0x65, 0x6e, 0x64, 0x6f, 0x62, 0x6a, 7]);
      w.writeStream(id, '<< /Length1 10 >>', payload);
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');
      final pdf = w.finish(cat);

      final so = parsePdf(pdf).streamObject(id);
      expect(so, isNotNull);
      expect(so!.payload.toList(),
          [1, 2, 255, 0x65, 0x6e, 0x64, 0x6f, 0x62, 0x6a, 7]);
      expect(so.dict, contains('/Length1 10'));
      // stays raw — too small to compress (no-expansion guard)
      expect(so.dict, contains('/Length 10'));
    });

    test('returns null for a missing object', () {
      final w = PdfWriter();
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');
      expect(parsePdf(w.finish(cat)).streamObject(999), isNull);
    });

    test(
        'returns null for a non-stream object (even when a stream object '
        'follows it)', () {
      final w = PdfWriter();
      final plain = w.allocate();
      // A plain object that legally carries a `/Length` key: it must not latch
      // onto the LATER stream object's payload.
      w.writeObject(plain, '<< /Type /FontDescriptor /Length 3 >>');
      final streamId = w.allocate();
      w.writeStream(
          streamId, '<< /Type /XObject >>', Uint8List.fromList([9, 8, 7]));
      final pdf = w.finish(plain);

      expect(parsePdf(pdf).streamObject(plain), isNull);
    });

    test('does not match a one-digit id inside a larger id (false-id boundary)',
        () {
      final w = PdfWriter();
      final ids = <int>[for (var i = 0; i < 13; i++) w.allocate()];
      // ids are 1..13. Write distinct stream payloads at id 2 and id 12.
      final payload2 = Uint8List.fromList([2, 2, 2, 2]);
      final payload12 = Uint8List.fromList([12, 12, 12]);
      for (final id in ids) {
        if (id == 2) {
          w.writeStream(id, '<< /Type /XObject >>', payload2);
        } else if (id == 12) {
          w.writeStream(id, '<< /Type /XObject >>', payload12);
        } else {
          // Filler so every allocated id is written before finish().
          w.writeObject(id, '<< /Type /Catalog >>');
        }
      }
      final parsed = parsePdf(w.finish(1));

      final so2 = parsed.streamObject(2);
      final so12 = parsed.streamObject(12);
      expect(so2, isNotNull);
      expect(so12, isNotNull);
      expect(so2!.payload.toList(), [2, 2, 2, 2]);
      expect(so12!.payload.toList(), [12, 12, 12]);
      expect(so2.payload.toList(), isNot(so12.payload.toList()));
    });

    test('handles a nested dict (balanced `>>`) without truncating the dict',
        () {
      final w = PdfWriter();
      final id = w.allocate();
      final payload = Uint8List.fromList([42, 0, 255, 17]);
      w.writeStream(id, '<< /DecodeParms << /Predictor 12 >> >>', payload);
      final cat = w.allocate();
      w.writeObject(cat, '<< /Type /Catalog >>');

      final so = parsePdf(w.finish(cat)).streamObject(id);
      expect(so, isNotNull);
      expect(so!.payload.toList(), [42, 0, 255, 17]);
      expect(so.dict, contains('/DecodeParms'));
      expect(so.dict, contains('/Predictor 12'));
      // The dict must be the FULL balanced `<< ... >>`.
      final opens = RegExp('<<').allMatches(so.dict).length;
      final closes = RegExp('>>').allMatches(so.dict).length;
      expect(opens, closes);
      expect(so.dict.startsWith('<<'), isTrue);
      expect(so.dict.endsWith('>>'), isTrue);
    });
  });
}
