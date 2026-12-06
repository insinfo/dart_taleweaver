@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/canvas_renderer.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

final _registry = createDefaultComponentRegistry();

List<int> _pixel(web.CanvasRenderingContext2D ctx, int x, int y) {
  final data = ctx.getImageData(x, y, 1, 1).data.toDart;
  return [data[0], data[1], data[2], data[3]];
}

bool _anyInk(web.CanvasRenderingContext2D ctx, int x0, int y0, int x1, int y1) {
  for (var x = x0; x < x1; x++) {
    for (var y = y0; y < y1; y++) {
      if (_pixel(ctx, x, y)[3] > 0) return true;
    }
  }
  return false;
}

List<PageBox> _layout(State document, double width, double margin) =>
    createLayoutDriver(LayoutConfig(
      pageConfig: PrintLayoutConfig(
        pageSize: PrintPageSize(width, 100),
        margins:
            PrintPageMargins(top: 0, right: margin, bottom: 0, left: margin),
        pageGap: 0,
      ),
      shaper: createMockShaper(8, 16),
      registry: _registry,
    )).layout(document);

(web.HTMLCanvasElement, web.CanvasRenderingContext2D) _canvas(int w, int h) {
  final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
    ..width = w
    ..height = h;
  return (canvas, canvas.getContext('2d')! as web.CanvasRenderingContext2D);
}

void main() {
  test('a horizontal line paints its #dadce0 rule', () {
    final document = buildDocumentFromTree(
      const ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
            type: 'horizontal-line', inlineContent: InlineContent([])),
      ]),
      const {},
      productionAllocator,
    );
    final page = _layout(document, 100, 0).first;
    final hr = [
      for (final c in page.children)
        if (c is BlockBox && c.metadata?.horizontalLine == true) c,
    ].single;
    final (canvas, ctx) = _canvas(100, 100);
    paintCanvas(canvas, [page]);
    // 8px inset, centred on the box.
    final y = (page.y + hr.y + hr.height / 2).floor();
    expect(_pixel(ctx, 50, y).sublist(0, 3), [0xda, 0xdc, 0xe0]);
    expect(_pixel(ctx, 2, y)[3], 0);
  });

  test('a pending join paints its ¶, clipped by the page box', () {
    final e = createEditor(
        EditorConfig(componentRegistry: _registry, containerWidth: 8));
    e.dispatch(const InsertTextAction('i'));
    e.dispatch(const SplitNodeAction());
    e.dispatch(const InsertTextAction('j'));
    final second = e.selection.focus.blockId;
    e.setConfig(EditorConfig(
        componentRegistry: _registry,
        containerWidth: 8,
        suggestingAuthor: 'alice'));
    e.dispatch(SetSelectionAction(
        createSpan(createPosition(second, 0), createPosition(second, 0))));
    e.dispatch(const DeleteBackwardAction());
    // "i" fills the 8-wide content box (mock advance); the ¶ starts at the
    // caret (x 11) and hangs into the 3px margin; the page box clips it at
    // x 14.
    final page = _layout(e.document, 14, 3).first;
    final (canvas, ctx) = _canvas(40, 40);
    paintCanvas(canvas, [page]);
    expect(_anyInk(ctx, 11, 0, 14, 16), isTrue,
        reason: 'the visible part of the ¶ is painted');
    expect(_anyInk(ctx, 14, 0, 40, 14), isFalse,
        reason: 'nothing of the first line is painted past the page box');
  });
}
