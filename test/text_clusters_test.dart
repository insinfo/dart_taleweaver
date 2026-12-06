// Port of TS `print/src/text-clusters.test.ts` (+ the `clusterAdvance` /
// `isSoftHyphen` contract the canvas shaper and renderer share).
import 'package:taleweaver/src/core/layout/text_clusters.dart';
import 'package:test/test.dart';

void main() {
  group('segmentClusters', () {
    test('ASCII: one cluster per character (unchanged)', () {
      expect(segmentClusters('ab'), ['a', 'b']);
    });

    test('combining mark joins its base into one grapheme cluster', () {
      const combining = 'é';
      expect(combining.length, 2);
      expect(segmentClusters(combining), [combining]);
    });

    test('a surrogate pair is a single cluster', () {
      expect(segmentClusters('a\u{1F600}b'), ['a', '\u{1F600}', 'b']);
    });

    test('a ZWJ emoji sequence is a single cluster (UAX #29 GB11)', () {
      const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
      expect(segmentClusters(family), [family]);
    });

    test('a ZWJ between non-pictographs does not join them (GB11 context)', () {
      expect(segmentClusters('a\u200Db'), ['a\u200D', 'b']);
      expect(segmentClusters('\u{1F468}\u200D\u200D\u{1F469}'),
          ['\u{1F468}\u200D\u200D', '\u{1F469}']);
      // ExtPict Extend* ZWJ × ExtPict (an emoji modifier is Extend).
      const pair = '\u{1F469}\u{1F3FD}\u200D\u{1F4BB}';
      expect(segmentClusters(pair), [pair]);
    });
  });

  group('clusterAdvance', () {
    double measure(String c) => 10.0 * c.length;

    test('U+00AD is a zero-advance, never-painted cluster', () {
      expect(isSoftHyphen('­'), isTrue);
      expect(isSoftHyphen('-'), isFalse);
      expect(clusterAdvance(measure, '­', 3, 5), 0);
    });

    test('adds letter-spacing to every cluster and word-spacing to spaces', () {
      expect(clusterAdvance(measure, 'a', 2, 7), 12);
      expect(clusterAdvance(measure, ' ', 2, 7), 19);
      expect(clusterAdvance(measure, ' ', 2, 7), 19);
    });
  });
}
