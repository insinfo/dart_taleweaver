@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/print/canvas_renderer.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/styles/column_config.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:web/web.dart' as web;

BlockBox _column(String key, double x, {List<LayoutBox> children = const []}) =>
    BlockBox(
      key: key,
      inlineOffset: x,
      blockOffset: 0,
      inlineSize: 90,
      blockSize: 100,
      x: x,
      y: 0,
      width: 90,
      height: 100,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: children,
    );

BlockBox _filled(String key) => BlockBox(
      key: key,
      inlineOffset: 10,
      blockOffset: 10,
      inlineSize: 20,
      blockSize: 20,
      x: 10,
      y: 10,
      width: 20,
      height: 20,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: _background,
    );

// Any ComputedStyle with a background is enough to make a box paint.
final ComputedStyle _background =
    composeComputed(const Style(backgroundColor: '#00ff00'), null);

List<int> _pixel(web.CanvasRenderingContext2D ctx, int x, int y) {
  final data = ctx.getImageData(x, y, 1, 1).data.toDart;
  return [data[0], data[1], data[2], data[3]];
}

void main() {
  test('a MultiColumnBox paints its columns and the column rule', () {
    final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
      ..width = 200
      ..height = 100;
    final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    final multicol = MultiColumnBox(
      key: 'mc',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 200,
      blockSize: 100,
      x: 0,
      y: 0,
      width: 200,
      height: 100,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      columns: [
        _column('c0', 0),
        _column('c1', 110, children: [_filled('fill')]),
      ],
      columnGap: 20,
      columnRule: const ColumnRule(
          width: 2, style: BorderStyle.solid, color: '#ff0000'),
    );
    final page = createPageBox(
      key: 'p',
      inlineSize: 200,
      blockSize: 100,
      blockOffset: 0,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      containingInlineSize: 200,
      children: [multicol],
      pageIndex: 0,
    );
    paintPage(ctx, page);

    // Rule centred in the 90..110 gap.
    expect(_pixel(ctx, 100, 50), [255, 0, 0, 255]);
    // Inside column 0 nothing is painted.
    expect(_pixel(ctx, 50, 50)[3], 0);
    // Column 1's child is painted at column origin (110) + child x (10).
    expect(_pixel(ctx, 125, 20)[3], 255);
  });
}
