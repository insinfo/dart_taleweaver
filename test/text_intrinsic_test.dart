import 'package:test/test.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_intrinsic.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';

void main() {
  test('intrinsic widths expose widest word and unwrapped width', () {
    final result = measureIntrinsicText(
        'hi taleweaver', createMockShaper(10, 20), initialComputedStyle);
    expect(result.minContent, 10);
    expect(result.maxContent, 100);
  });

  test('measureIntrinsicContribution splits firstCluster and restMin', () {
    final shaper = createMockShaper(10, 20);
    final empty =
        measureIntrinsicContribution('', shaper, initialComputedStyle);
    expect(
      empty,
      const IntrinsicContribution(
        minContent: 0,
        maxContent: 0,
        firstCluster: 0,
        restMin: 0,
      ),
    );

    final single =
        measureIntrinsicContribution('a', shaper, initialComputedStyle);
    expect(single.firstCluster, 10);
    expect(single.restMin, 0);
    expect(single.minContent, 10);
    expect(single.maxContent, 10);

    final multi = measureIntrinsicContribution(
        'hi taleweaver', shaper, initialComputedStyle);
    expect(multi.firstCluster, 10);
    expect(multi.restMin, 10);
    expect(multi.minContent, 10);
    expect(multi.maxContent, 100);
  });

  group('IntrinsicSizesCache', () {
    test('get returns null for missing keys', () {
      final cache = createIntrinsicSizesCache();
      expect(cache.get('missing'), isNull);
    });

    test('set then get roundtrips', () {
      final cache = createIntrinsicSizesCache();
      const value = IntrinsicContribution(
        minContent: 10,
        maxContent: 100,
        firstCluster: 10,
        restMin: 0,
      );
      cache.set('k', value);
      expect(cache.get('k'), value);
    });

    test('invalidate removes a key', () {
      final cache = createIntrinsicSizesCache();
      cache.set(
        'k',
        const IntrinsicContribution(
          minContent: 10,
          maxContent: 100,
          firstCluster: 10,
          restMin: 0,
        ),
      );
      cache.invalidate('k');
      expect(cache.get('k'), isNull);
    });

    test('clear removes all keys', () {
      final cache = createIntrinsicSizesCache();
      cache.set(
        'a',
        const IntrinsicContribution(
          minContent: 1,
          maxContent: 2,
          firstCluster: 1,
          restMin: 0,
        ),
      );
      cache.set(
        'b',
        const IntrinsicContribution(
          minContent: 3,
          maxContent: 4,
          firstCluster: 3,
          restMin: 0,
        ),
      );
      cache.clear();
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), isNull);
    });

    test('re-set overwrites', () {
      final cache = createIntrinsicSizesCache();
      cache.set(
        'k',
        const IntrinsicContribution(
          minContent: 10,
          maxContent: 100,
          firstCluster: 10,
          restMin: 0,
        ),
      );
      const updated = IntrinsicContribution(
        minContent: 20,
        maxContent: 200,
        firstCluster: 20,
        restMin: 0,
      );
      cache.set('k', updated);
      expect(cache.get('k'), updated);
    });
  });
}
