@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/cascade/flatten_lengths.dart';
import 'package:taleweaver/src/core/layout/text_measurer.dart';
import 'package:taleweaver/src/core/print/canvas_measurer.dart';
import 'package:taleweaver/src/core/print/canvas_shaper.dart';
import 'package:taleweaver/src/core/print/image_cache.dart';
import 'package:taleweaver/src/core/print/offscreen_surface.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

web.HTMLCanvasElement _canvas() =>
    web.document.createElement('canvas') as web.HTMLCanvasElement;

void _fire(web.HTMLImageElement img, String type) =>
    img.dispatchEvent(web.Event(type));

void main() {
  group('ImageCache', () {
    // A src that never resolves on its own during a synchronous test body;
    // load/error are simulated by dispatching events (the TS MockImage
    // equivalent).
    const src = 'data:image/png;base64,abc';

    test('returns null for an image not yet loaded', () {
      var loads = 0;
      final cache = ImageCache(() => loads++, web.HTMLImageElement.new);
      expect(cache.get(src), isNull);
      expect(loads, 0);
    });

    test('returns the image after it loads', () {
      web.HTMLImageElement? captured;
      final cache = ImageCache(() {}, () => captured = web.HTMLImageElement());
      cache.get(src);
      _fire(captured!, 'load');
      expect(cache.get(src), same(captured));
    });

    test('calls onLoad callback when image finishes loading', () {
      var loads = 0;
      web.HTMLImageElement? captured;
      final cache =
          ImageCache(() => loads++, () => captured = web.HTMLImageElement());
      cache.get(src);
      _fire(captured!, 'load');
      expect(loads, 1);
    });

    test('does not start duplicate loads for the same src', () {
      var created = 0;
      final cache = ImageCache(() {}, () {
        created++;
        return web.HTMLImageElement();
      });
      cache.get(src);
      cache.get(src);
      expect(created, 1);
    });

    test('never attempts a load for an empty src (no per-frame churn)', () {
      var created = 0;
      final cache = ImageCache(() {}, () {
        created++;
        return web.HTMLImageElement();
      });
      expect(cache.get(''), isNull);
      expect(cache.get(''), isNull);
      expect(cache.get(''), isNull);
      expect(created, 0);
    });

    test('handles different sources independently', () {
      final imgs = <web.HTMLImageElement>[];
      final cache = ImageCache(() {}, () {
        final img = web.HTMLImageElement();
        imgs.add(img);
        return img;
      });
      cache.get('data:image/png;base64,abc');
      cache.get('data:image/png;base64,def');
      expect(imgs, hasLength(2));
    });

    test('a failed load is retried on the next get', () {
      final imgs = <web.HTMLImageElement>[];
      final cache = ImageCache(() {}, () {
        final img = web.HTMLImageElement();
        imgs.add(img);
        return img;
      });
      cache.get(src);
      _fire(imgs.single, 'error');
      cache.get(src);
      expect(imgs, hasLength(2));
    });

    test('default factory loads a real image and fires onLoad', () async {
      var loads = 0;
      final cache = ImageCache(() => loads++);
      // 1x1 transparent GIF.
      const gif = 'data:image/gif;base64,'
          'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
      expect(cache.get(gif), isNull);
      for (var i = 0; i < 100 && loads == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(loads, 1);
      final img = cache.get(gif);
      expect(img, isNotNull);
      expect(img!.naturalWidth, 1);
    });
  });

  group('offscreen surface', () {
    tearDown(resetOffscreenSurfaceFactory);

    test('default factory returns a detached canvas clamped to >= 1px', () {
      final surface = createOffscreenSurface(0, 10.2);
      final canvas = surface.canvas as web.HTMLCanvasElement;
      expect(canvas.width, 1);
      expect(canvas.height, 11);
      expect(canvas.isConnected, isFalse);
      expect(surface.ctx.canvas, same(canvas));
    });

    test('an injected factory is used until reset', () {
      final requests = <List<double>>[];
      final fake = OffscreenSurface(
        ctx: _canvas().getContext('2d') as web.CanvasRenderingContext2D,
        canvas: _canvas(),
      );
      setOffscreenSurfaceFactory((w, h) {
        requests.add([w, h]);
        return fake;
      });
      expect(createOffscreenSurface(30, 40), same(fake));
      expect(requests, [
        [30, 40],
      ]);

      resetOffscreenSurfaceFactory();
      expect(createOffscreenSurface(30, 40), isNot(same(fake)));
      expect(requests, hasLength(1));
    });
  });

  group('canvas backend', () {
    test('canvas shaper applies the canonical CSS font string', () {
      final canvas = _canvas();
      final shaper = createCanvasShaper(canvas);
      final style = flattenLengths(composeComputed(
          const Style(
              fontWeight: FontWeight.bold,
              fontStyle: FontStyle.italic,
              fontFamily: 'serif',
              fontSize: Length.px(20)),
          null));
      shaper.shape('Hello', style, Direction.ltr);
      final font =
          (canvas.getContext('2d') as web.CanvasRenderingContext2D).font;
      expect(font, contains('italic'));
      expect(font, contains('bold'));
      expect(font, contains('20px'));
      expect(font, contains('serif'));
    });

    test('createCanvasMeasurer adapts the canvas shaper', () {
      final canvas = _canvas();
      // ignore: deprecated_member_use_from_same_package
      final measurer = createCanvasMeasurer(
          canvas, const CanvasMeasurerOptions(cacheSize: 10));
      final shaper = createCanvasShaper(_canvas());
      final style = initialComputedStyle;
      expect(measurer, isA<TextMeasurer>());
      expect(measurer.measureWidth('Hello world', style), greaterThan(0));
      expect(
          measurer.measureWidth('Hello world', style),
          shaper
              .shape('Hello world', style, style.direction)
              .unbreakableRunInlineSize);
      expect(measurer.measureHeight(style), greaterThan(0));
    });
  });
}
