// Port of packages/pdf/src/deflate.test.ts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:taleweaver/src/pdf/deflate.dart';
import 'package:taleweaver/src/pdf/inflate.dart';
import 'package:test/test.dart';

import 'support/pdf_sfnt_builder.dart';

Uint8List _enc(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List _random() {
  final random = Uint8List(2000);
  for (var i = 0; i < random.length; i++) {
    random[i] = (i * 2654435761) & 0xff;
  }
  return random;
}

/// The corpus the round-trip oracle covers.
List<Uint8List> _corpus() {
  final sfnt = buildTestSfnt(const BuildTestSfntOpts(
    unitsPerEm: 1000,
    numGlyphs: 4,
    hMetrics: [HMetric(advanceWidth: 500, lsb: 0)],
    numberOfHMetrics: 1,
    ascender: 800,
    descender: -200,
    xMin: 0,
    yMin: -200,
    xMax: 500,
    yMax: 800,
    macStyle: 0,
  ));
  return [
    Uint8List(0),
    Uint8List.fromList([0x42]),
    _enc('ABAB' * 500),
    _enc('The quick brown fox ' * 50),
    _random(),
    sfnt,
  ];
}

void main() {
  group('deflate ↔ inflate round-trip (the load-bearing oracle)', () {
    final corpus = _corpus();
    for (var i = 0; i < corpus.length; i++) {
      final x = corpus[i];
      test('round-trips corpus[$i] byte-identically', () {
        expect(inflate(deflate(x)), x);
      });
    }

    test('compresses repetitive/text input (real compression, not stored-only)',
        () {
      final rep = _enc('ABAB' * 500);
      expect(deflate(rep).length, lessThan(rep.length));
      final text = _enc('The quick brown fox ' * 50);
      expect(deflate(text).length, lessThan(text.length));
    });

    test(
        'LZ77 actually emits back-references (closes the trivially-passing gap)',
        () {
      final run = _enc('A' * 1000);
      expect(deflate(run).length, lessThan(100));
      expect(inflate(deflate(run)), run);
    });

    test(
        'does not catastrophically expand incompressible input (stored fallback)',
        () {
      final random = _random();
      expect(deflate(random).length, lessThan(random.length + 64));
    });
  });
}
