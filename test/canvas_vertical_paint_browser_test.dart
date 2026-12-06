@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/print/canvas_renderer.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

final ComputedStyle _text = composeComputed(
    const Style(
        color: '#000000', fontSize: PxLength(16), fontFamily: 'monospace'),
    null);

web.CanvasRenderingContext2D _ctx() {
  final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
    ..width = 120
    ..height = 120;
  return canvas.getContext('2d')! as web.CanvasRenderingContext2D;
}

/// Painted (non-transparent) pixel count inside `[x0, x1) × [y0, y1)`.
int _inked(web.CanvasRenderingContext2D ctx, int x0, int y0, int x1, int y1) {
  final data = ctx.getImageData(x0, y0, x1 - x0, y1 - y0).data.toDart;
  var n = 0;
  for (var i = 3; i < data.length; i += 4) {
    if (data[i] > 0) n++;
  }
  return n;
}

PageBox _page(WritingMode wm, List<LayoutBox> children) => createPageBox(
      key: 'page',
      inlineSize: 120,
      blockSize: 120,
      blockOffset: 0,
      writingMode: wm,
      direction: Direction.ltr,
      containingInlineSize: 120,
      children: children,
      pageIndex: 0,
    );

void main() {
  for (final wm in [WritingMode.verticalRl, WritingMode.verticalLr]) {
    test(
        '${wm.value}: a text run paints its glyphs rotated along physical Y, '
        'inside its (narrow, tall) physical box', () {
      final ctx = _ctx();
      // Physical vertical run: 16px block extent (x) × 80px inline (y).
      final run = TextRunBox(
        key: 'r',
        inlineOffset: 10,
        blockOffset: 50,
        inlineSize: 80,
        blockSize: 16,
        x: 50,
        y: 10,
        width: 16,
        height: 80,
        writingMode: wm,
        direction: Direction.ltr,
        computedStyle: _text,
        text: 'MMMMM',
        offsetLength: 5,
      );
      paintPage(ctx, _page(wm, [run]));
      // Glyphs land in the run's physical box, spread down its inline axis.
      expect(_inked(ctx, 48, 8, 68, 30), greaterThan(0));
      expect(_inked(ctx, 48, 40, 68, 60), greaterThan(0));
      // Nothing is painted along a horizontal baseline to the box's right
      // (where an unrotated run of five 'M's would extend).
      expect(_inked(ctx, 70, 0, 120, 120), 0);
      expect(_inked(ctx, 0, 0, 48, 120), 0);
    });
  }

  test('vertical-rl: block-start border paints on the physical RIGHT edge', () {
    final ctx = _ctx();
    final style = composeComputed(
        const Style(
            borderBlockStartWidth: 3,
            borderBlockStartStyle: BorderStyle.solid,
            borderBlockStartColor: '#ff0000'),
        null);
    final block = BlockBox(
      key: 'b',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 60,
      blockSize: 40,
      x: 20,
      y: 20,
      width: 40,
      height: 60,
      writingMode: WritingMode.verticalRl,
      direction: Direction.ltr,
      computedStyle: style,
    );
    paintPage(ctx, _page(WritingMode.verticalRl, [block]));
    final right = ctx.getImageData(58, 50, 1, 1).data.toDart;
    expect([right[0], right[1], right[2], right[3]], [255, 0, 0, 255]);
    // The top edge (block-start in horizontal-tb) stays unpainted.
    expect(_inked(ctx, 25, 20, 55, 22), 0);
  });
}
