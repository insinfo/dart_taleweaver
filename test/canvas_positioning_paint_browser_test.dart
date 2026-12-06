// Browser port of the TS positioning paint suites
//   packages/print/src/transform-paint.test.ts
//   packages/print/src/relative-position-paint.test.ts
//   packages/print/src/stacking-paint.test.ts
//   packages/print/src/opacity-paint.test.ts
//
// TS records calls on a mock 2D context; Dart paints a real canvas and
// samples pixels, so each case asserts the composited RESULT of the same
// paint order / matrix / offset the TS call log pins.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:math' as math;

import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/print/canvas_renderer.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

const _red = '#ff0000';
const _green = '#00ff00';
const _blue = '#0000ff';

BlockBox _box(
  String key, {
  required double x,
  required double y,
  double w = 20,
  double h = 20,
  String? bg,
  Position? position,
  Object? zIndex,
  List<TransformFn>? transform,
  TransformOrigin? origin,
  double? opacity,
  RelativeOffset? rel,
  List<LayoutBox> children = const [],
  List<LayoutBox>? abs,
}) =>
    BlockBox(
      key: key,
      inlineOffset: x,
      blockOffset: y,
      inlineSize: w,
      blockSize: h,
      x: x,
      y: y,
      width: w,
      height: h,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: composeComputed(
          Style(
            backgroundColor: bg,
            position: position,
            zIndex: zIndex,
            transform: transform,
            transformOrigin: origin,
            opacity: opacity,
          ),
          null),
      relativeOffset: rel,
      children: children,
      absoluteChildren: abs,
    );

PageBox _page(List<LayoutBox> children) => PageBox(
      key: 'page',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 200,
      blockSize: 200,
      x: 0,
      y: 0,
      width: 200,
      height: 200,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
      pageIndex: 0,
      effectiveTopInset: 0,
      effectiveBottomInset: 0,
    );

web.CanvasRenderingContext2D _paint(List<LayoutBox> children) {
  final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
    ..width = 200
    ..height = 200;
  final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
  paintPage(ctx, _page(children));
  return ctx;
}

List<int> _px(web.CanvasRenderingContext2D ctx, int x, int y) {
  final d = ctx.getImageData(x, y, 1, 1).data.toDart;
  return [d[0], d[1], d[2], d[3]];
}

const _clear = [0, 0, 0, 0];
const _redPx = [255, 0, 0, 255];
const _greenPx = [0, 255, 0, 255];
const _bluePx = [0, 0, 255, 255];

const _originZero = TransformOrigin(x: Length.px(0), y: Length.px(0));

void main() {
  group('transform-paint.test.ts: transform paint application', () {
    test('a translateX(40) box paints shifted +40', () {
      final ctx = _paint([
        _box('t',
            x: 0,
            y: 0,
            bg: _red,
            transform: const [TransformFn.translateX(Length.px(40))]),
      ]);
      expect(_px(ctx, 45, 10), _redPx);
      expect(_px(ctx, 5, 10), _clear);
    });

    test('an untransformed box paints at its own position', () {
      final ctx = _paint([_box('u', x: 0, y: 0, bg: _red)]);
      expect(_px(ctx, 5, 10), _redPx);
      expect(_px(ctx, 45, 10), _clear);
    });

    test('transformOrigin default = box CENTER: rotate 90° about the center',
        () {
      // A 40×10 bar at (20, 20): rotated 90° about its center (40, 25) it
      // becomes a 10×40 bar spanning x 35..45, y 5..45.
      final ctx = _paint([
        _box('r',
            x: 20,
            y: 20,
            w: 40,
            h: 10,
            bg: _red,
            transform: const [TransformFn.rotate(math.pi / 2)]),
      ]);
      expect(_px(ctx, 40, 8), _redPx);
      expect(_px(ctx, 40, 42), _redPx);
      expect(_px(ctx, 25, 25), _clear);
    });

    test(
        'a transform LIST composes in ARRAY order (translateX(40) then scale(2))',
        () {
      // About origin (0,0): a 10×10 box → scale 2 → 20×20 → +40 → x 40..60.
      final ctx = _paint([
        _box('l',
            x: 0,
            y: 0,
            w: 10,
            h: 10,
            bg: _red,
            origin: _originZero,
            transform: const [
              TransformFn.translateX(Length.px(40)),
              TransformFn.scale(2, 2),
            ]),
      ]);
      expect(_px(ctx, 58, 18), _redPx);
      expect(_px(ctx, 5, 5), _clear);
      expect(_px(ctx, 62, 5), _clear);
    });

    test(
        'nested transforms compose (outer translateX(100) ∘ inner translateX(10))',
        () {
      final inner = _box('inner',
          x: 0,
          y: 0,
          w: 10,
          h: 10,
          bg: _red,
          transform: const [TransformFn.translateX(Length.px(10))]);
      final ctx = _paint([
        _box('outer',
            x: 0,
            y: 0,
            w: 10,
            h: 10,
            transform: const [TransformFn.translateX(Length.px(100))],
            children: [inner]),
      ]);
      expect(_px(ctx, 115, 5), _redPx);
      expect(_px(ctx, 105, 5), _clear);
    });
  });

  group('relative-position-paint.test.ts: position: relative paint-time offset',
      () {
    test(
        "paints a relative box shifted by (dx, dy); a child inside is shifted too",
        () {
      final child = _box('c', x: 20, y: 0, w: 10, h: 10, bg: _green);
      final ctx = _paint([
        _box('rel',
            x: 0,
            y: 0,
            bg: _red,
            position: Position.relative,
            rel: const RelativeOffset(30, 20),
            children: [child]),
      ]);
      expect(_px(ctx, 35, 25), _redPx);
      expect(_px(ctx, 55, 25), _greenPx);
      expect(_px(ctx, 5, 5), _clear);
    });

    test('a NON-relative box paints at its un-shifted position', () {
      final ctx = _paint([_box('s', x: 0, y: 0, bg: _red)]);
      expect(_px(ctx, 5, 5), _redPx);
    });

    test("a relative box's negative offset shifts content up-and-left", () {
      final ctx = _paint([
        _box('rel',
            x: 50,
            y: 50,
            bg: _red,
            position: Position.relative,
            rel: const RelativeOffset(-30, -40)),
      ]);
      expect(_px(ctx, 25, 15), _redPx);
      expect(_px(ctx, 55, 55), _clear);
    });
  });

  group('relative-position-paint.test.ts: position: absolute paint', () {
    test("paints an abs child's content at its resolved absolute position", () {
      final abs = _box('abs',
          x: 60, y: 30, w: 10, h: 10, bg: _red, position: Position.absolute);
      final ctx = _paint([
        _box('root',
            x: 10,
            y: 10,
            w: 100,
            h: 20,
            position: Position.relative,
            abs: [abs]),
      ]);
      // Abs children paint in the establishing box's frame: (10+60, 10+30).
      expect(_px(ctx, 75, 45), _redPx);
    });
  });

  group('stacking-paint.test.ts: z-index stacking paint order (§E.2)', () {
    test(
        'a positioned child with z-index:5 paints ABOVE a later document-order sibling',
        () {
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, children: [
          _box('z5',
              x: 0, y: 0, bg: _red, position: Position.relative, zIndex: 5),
          _box('later', x: 0, y: 0, bg: _green),
        ]),
      ]);
      expect(_px(ctx, 10, 10), _redPx);
    });

    test("a z-index:-1 positioned child paints BELOW the parent's background",
        () {
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, bg: _blue, children: [
          _box('neg',
              x: 0, y: 0, bg: _red, position: Position.relative, zIndex: -1),
        ]),
      ]);
      expect(_px(ctx, 10, 10), _bluePx);
    });

    test(
        'two positioned auto-z children (relative + absolute) interleave in DOCUMENT order (bucket 6)',
        () {
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, children: [
          _box('rel', x: 0, y: 0, bg: _red, position: Position.relative),
        ], abs: [
          _box('abs', x: 0, y: 0, bg: _green, position: Position.absolute),
        ]),
      ]);
      // children first, then absoluteChildren → the abs box wins.
      expect(_px(ctx, 10, 10), _greenPx);
    });

    test('a positioned child paints above a non-positioned in-flow sibling',
        () {
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, children: [
          _box('pos', x: 0, y: 0, bg: _red, position: Position.relative),
          _box('flow', x: 0, y: 0, bg: _green),
        ]),
      ]);
      expect(_px(ctx, 10, 10), _redPx);
    });

    test("nested stacking contexts don't leak z across the boundary", () {
      // `a` (z 1) contains `a1` (z 100); sibling `b` (z 2) still paints
      // above all of `a`, because a1's z only orders it INSIDE a.
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, children: [
          _box('a',
              x: 0,
              y: 0,
              w: 50,
              h: 50,
              position: Position.relative,
              zIndex: 1,
              children: [
                _box('a1',
                    x: 0,
                    y: 0,
                    bg: _red,
                    position: Position.relative,
                    zIndex: 100),
              ]),
          _box('b',
              x: 0, y: 0, bg: _green, position: Position.relative, zIndex: 2),
        ]),
      ]);
      expect(_px(ctx, 10, 10), _greenPx);
    });

    test('a plain multi-block doc paints in exact document order', () {
      final ctx = _paint([
        _box('root', x: 0, y: 0, w: 100, h: 100, children: [
          _box('first', x: 0, y: 0, bg: _red),
          _box('second', x: 0, y: 0, bg: _green),
        ]),
      ]);
      expect(_px(ctx, 10, 10), _greenPx);
    });
  });

  group('opacity-paint.test.ts: opacity offscreen compositing', () {
    test('opacity 0.5 box composites the group at half alpha', () {
      final ctx = _paint([_box('o', x: 0, y: 0, bg: _red, opacity: 0.5)]);
      final p = _px(ctx, 10, 10);
      expect(p[0], 255);
      expect(p[3], inInclusiveRange(120, 135));
    });

    test(
        'a half-opaque box with two OVERLAPPING children composites the GROUP ONCE',
        () {
      final ctx = _paint([
        _box('o', x: 0, y: 0, w: 40, h: 40, opacity: 0.5, children: [
          _box('c1', x: 0, y: 0, bg: _red),
          _box('c2', x: 10, y: 10, bg: _red),
        ]),
      ]);
      // Overlap region: per-child alpha would give ~191; a group gives ~128.
      expect(_px(ctx, 15, 15)[3], inInclusiveRange(120, 135));
      expect(_px(ctx, 5, 5)[3], inInclusiveRange(120, 135));
    });

    test('opacity 1 → direct path, fully opaque', () {
      final ctx = _paint([_box('o', x: 0, y: 0, bg: _red, opacity: 1)]);
      expect(_px(ctx, 10, 10), _redPx);
    });

    test(
        'opacity<1 + position:relative offset composites at the SHIFTED origin (no double-count)',
        () {
      final ctx = _paint([
        _box('o',
            x: 10,
            y: 10,
            bg: _red,
            opacity: 0.5,
            position: Position.relative,
            rel: const RelativeOffset(30, 0)),
      ]);
      expect(_px(ctx, 45, 15)[3], inInclusiveRange(120, 135));
      expect(_px(ctx, 15, 15)[3], 0);
      expect(_px(ctx, 75, 15)[3], 0);
    });
  });
}
