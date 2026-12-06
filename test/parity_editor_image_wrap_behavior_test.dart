// Parity port of `packages/core/src/editor/image-wrap-behavior.test.ts`.
//
// Document under test: `[image{wrap:"left"}, paragraph{long text}]` (mock
// shaper charWidth=8, lineHeight=16; container 500, image 100×32). The TS
// non-paginated `layoutTree(cascadePass(render(doc)), W)` is emulated by one
// unbounded zero-margin page of width W through the real Dart LayoutDriver
// (`print_cursor_parity_helpers.dart`), so page coordinates equal the TS
// document-relative ones.
//
// Accepted divergence: no implicit final section (the image and paragraphs
// are direct children of the root).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/print/cursor/cursor_position.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/cursor/position_from_pixel.dart';
import 'package:taleweaver/src/core/print/cursor/selection_geometry.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'print_cursor_parity_helpers.dart' as pc;
import 'support/document_builders.dart';
import 'support/editor_core_helpers.dart' as h;

/// The Dart print BFC (`lib/src/core/print/layout/bfc.dart`) has no CSS
/// float layout: an image's `float` (from `imageWrapFloat`) is laid out
/// in-flow, so the following paragraph starts BELOW it instead of narrowing
/// around it (and `LineBox.inlineSize` is the content width, not the
/// available width). Needs float support in the print layout (non-owned dir).
const _noFloats = 'print layout has no float support: the wrapped paragraph '
    'does not narrow around a floated image (lib/src/core/print/layout/bfc.dart)';

const double _charW = 8;
const double _lineH = 16;
const double _containerW = 500;
const double _w = 100;
const double _h = 32;

const _longText = 'alpha bravo charl delta echox foxtr golfx hotel india juliz '
    'kiloz limaa mikee novem oscar papaa quebe romeo';

Position _para(int offset) =>
    Position(blockId: const BlockId('para'), offset: offset);

State _seed([String? wrap, String? direction]) {
  final imgAttrs = <String, dynamic>{
    'src': 'i.png',
    'width': _w,
    'height': _h,
    if (wrap != null) 'wrap': wrap,
    if (direction != null) 'direction': direction,
  };
  final paraAttrs = <String, dynamic>{
    'whiteSpace': 'normal',
    if (direction != null) 'direction': direction,
  };
  return buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'img', lastChildId: 'para'),
    buildBlock(
        id: 'img',
        type: 'image',
        parentId: 'doc',
        nextSiblingId: 'para',
        attrs: imgAttrs),
    buildBlock(
        id: 'para',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'img',
        attrs: paraAttrs,
        inlineContent: inlineContent([text(_longText)])),
  ]);
}

State _seedWithPredecessor([String wrap = 'left']) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'pre',
          lastChildId: 'para'),
      buildBlock(
          id: 'pre',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'img',
          attrs: const {'whiteSpace': 'normal'},
          inlineContent: inlineContent([text('PRE')])),
      buildBlock(
          id: 'img',
          type: 'image',
          parentId: 'doc',
          prevSiblingId: 'pre',
          nextSiblingId: 'para',
          attrs: {'src': 'i.png', 'width': _w, 'height': _h, 'wrap': wrap}),
      buildBlock(
          id: 'para',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'img',
          attrs: const {'whiteSpace': 'normal'},
          inlineContent: inlineContent([text(_longText)])),
    ]);

Editor _editorFrom(State document, Position caret) => createEditor(
      h.configWith(containerWidth: _containerW),
      document: document,
      selection: Selection(anchor: caret, focus: caret),
    );

/// The single unbounded page standing in for the TS non-paginated tree.
PageBox _plainTree(Editor editor) =>
    pc.layoutPages(editor.document, inlineSize: _containerW).single;

LayoutBox? _findBoxByKey(LayoutBox box, String key) {
  if (box.key == key) return box;
  final children = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    TableBox(:final children) => children,
    TableRowBox(:final children) => children,
    TableCellBox(:final children) => children,
    _ => const <LayoutBox>[],
  };
  for (final c in children) {
    final r = _findBoxByKey(c, key);
    if (r != null) return r;
  }
  return null;
}

typedef _AbsLine = ({double y, double x, double inlineSize});

List<_AbsLine> _paraLines(PageBox tree, [String blockId = 'para']) =>
    getLineIndex(tree)
        .linesOf(BlockId(blockId))
        .map((l) =>
            (y: l.absoluteY, x: l.absoluteX, inlineSize: l.line.inlineSize))
        .toList();

Position? _hit(State state, PageBox tree, double x, double y) =>
    resolvePositionFromPixel(state, tree, x, y, shaper: pc.mockShaper)
        ?.position;

void main() {
  group('image-wrap behavior — float geometry', () {
    test('the floated image box reports its real painted rect (x=0, y=0, W×H)',
        () {
      final editor = _editorFrom(_seed('left'), _para(0));
      final imgBox = _findBoxByKey(_plainTree(editor), 'img');
      expect(imgBox, isNotNull);
      expect(imgBox!.x, 0);
      expect(imgBox.y, 0);
      expect(imgBox.inlineSize, _w);
      expect(imgBox.blockSize, _h);
    });

    test(
        'the wrapped paragraph narrows around the float (overlapping lines '
        'inset by W, below-lines full-width)',
        skip: _noFloats, () {
      final editor = _editorFrom(_seed('left'), _para(0));
      final lines = _paraLines(_plainTree(editor));
      expect(lines.length, greaterThanOrEqualTo(3));
      final overlapping = lines.where((l) => l.y < _h).toList();
      final below = lines.where((l) => l.y >= _h).toList();
      expect(overlapping.length, greaterThanOrEqualTo(2));
      expect(below.length, greaterThanOrEqualTo(1));
      for (final l in overlapping) {
        expect(l.x, _w);
        expect(l.inlineSize, _containerW - _w);
      }
      expect(overlapping.map((l) => l.y).toList()..sort(), [0, 16]);
      for (final l in below) {
        expect(l.x, 0);
        expect(l.inlineSize, _containerW);
      }
      expect(below.first.y, _h);
    });
  });

  group('image-wrap behavior — caret positions across the floated image', () {
    test('document order is unchanged by floating: pre → img → para chain', () {
      final editor = _editorFrom(_seedWithPredecessor('left'), _para(0));
      final s = editor.document;
      expect(getBlock(s, const BlockId('pre'))?.nextSiblingId,
          const BlockId('img'));
      expect(getBlock(s, const BlockId('img'))?.prevSiblingId,
          const BlockId('pre'));
      expect(getBlock(s, const BlockId('img'))?.nextSiblingId,
          const BlockId('para'));
      expect(getBlock(s, const BlockId('para'))?.prevSiblingId,
          const BlockId('img'));
    });
  });

  group('image-wrap behavior — hit-test around the floated image', () {
    test(
        'a click on the wrapped text (right of the float, on a narrowed line) '
        'resolves to the correct paragraph offset', () {
      final editor = _editorFrom(_seed('left'), _para(0));
      final tree = _plainTree(editor);
      final first = getLineIndex(tree).linesOf(const BlockId('para')).first;
      final clickX = first.absoluteX + 3 * _charW + 2;
      final y = first.absoluteY + _lineH / 2;
      final hit = _hit(editor.document, tree, clickX, y);
      expect(hit, isNotNull);
      expect(hit!.blockId, const BlockId('para'));
      expect(hit.offset, 3);
      // Round-trip: the caret for the resolved offset lands back at the click x.
      final caret = resolvePixelPosition(
          editor.document, _para(hit.offset), tree,
          shaper: pc.mockShaper);
      expect(caret, isNotNull);
      expect(caret!.x, first.absoluteX + 3 * _charW);
    });

    test(
        "PRE-EXISTING ATOMIC-LEAF BOUNDARY: a click on the image's painted "
        'rect falls through to the paragraph, SAME as a non-floated image', () {
      final floated = _editorFrom(_seed('left'), _para(0));
      final fTree = _plainTree(floated);
      final fImg = _findBoxByKey(fTree, 'img');
      expect(fImg, isNotNull);
      final fHit = _hit(floated.document, fTree, fImg!.x + fImg.inlineSize / 2,
          fImg.y + fImg.blockSize / 2);
      expect(fHit, isNotNull);
      expect(fHit!.blockId, const BlockId('para'));

      // CONTROL: a non-floated full-width image behaves identically.
      final plain = _editorFrom(_seed(), _para(0));
      final pTree = _plainTree(plain);
      final pImg = _findBoxByKey(pTree, 'img');
      expect(pImg, isNotNull);
      final pHit = _hit(plain.document, pTree, pImg!.x + pImg.inlineSize / 2,
          pImg.y + pImg.blockSize / 2);
      expect(pHit?.blockId, const BlockId('para'));
    });
  });

  group('image-wrap behavior — selection across the floated image', () {
    test(
        'a selection from before the image into the wrapped paragraph yields '
        'a contiguous, document-order range', () {
      final editor = _editorFrom(_seedWithPredecessor('left'), _para(0));
      final span = Span(
          anchor: const Position(blockId: BlockId('pre'), offset: 0),
          focus: _para(5));
      final tree = _plainTree(editor);
      final all = computeSelectionRects(editor.document, span, tree,
          shaper: pc.mockShaper);
      // The range covers the image whole: its box is highlighted after the
      // text rects.
      final img = _findBoxByKey(tree, 'img')!;
      expect(all.last.width, img.width);
      expect(all.last.height, img.height);
      final rects = all.sublist(0, all.length - 1);
      expect(rects.length, greaterThanOrEqualTo(2));
      final ys = rects.map((r) => r.y).toList();
      final sortedYs = [...ys]..sort();
      expect(ys, sortedYs);
      expect(sortedYs.first, lessThan(sortedYs.last));
    });

    test(
        'a selection covering the first narrowed line starts at the '
        'float-inset edge (x = W), not x = 0',
        skip: _noFloats, () {
      final editor = _editorFrom(_seed('left'), _para(0));
      final tree = _plainTree(editor);
      final first = getLineIndex(tree).linesOf(const BlockId('para')).first;
      final rects = computeSelectionRects(
          editor.document, Span(anchor: _para(0), focus: _para(4)), tree,
          shaper: pc.mockShaper);
      expect(rects.length, greaterThanOrEqualTo(1));
      final r0 = rects.first;
      expect(r0.x, first.absoluteX);
      expect(r0.x, _w);
      expect(r0.width, 4 * _charW);
    });
  });

  group('image-wrap behavior — RTL', () {
    test(
        'wrap:left under direction:rtl paints the image at the physical LEFT '
        'edge with the wrapped text to its right',
        skip: _noFloats, () {
      final editor = _editorFrom(_seed('left', 'rtl'), _para(0));
      final tree = _plainTree(editor);
      final imgBox = _findBoxByKey(tree, 'img');
      expect(imgBox, isNotNull);
      expect(imgBox!.x, 0);
      expect(imgBox.inlineSize, _w);
      final overlapping = _paraLines(tree).where((l) => l.y < _h).toList();
      expect(overlapping.length, greaterThanOrEqualTo(1));
      for (final l in overlapping) {
        expect(l.x, _w);
        expect(l.inlineSize, _containerW - _w);
      }
    });

    test(
        'wrap:right under direction:rtl paints the image at the physical '
        'RIGHT edge',
        skip: _noFloats, () {
      final editor = _editorFrom(_seed('right', 'rtl'), _para(0));
      final imgBox = _findBoxByKey(_plainTree(editor), 'img');
      expect(imgBox, isNotNull);
      expect(imgBox!.x, _containerW - _w);
      expect(imgBox.inlineSize, _w);
    });
  });

  group('image-wrap behavior — delete + undo restores the wrap attr', () {
    test(
        'deleting the floated image removes it; undo restores it WITH '
        'wrap:left and the paragraph re-narrows',
        skip: _noFloats, () {
      const start = Position(blockId: BlockId('pre'), offset: 3);
      final seeded = _editorFrom(_seedWithPredecessor('left'), start);
      seeded.dispatch(const DeleteForwardAction());
      expect(getBlock(seeded.document, const BlockId('img')), isNull);
      final afterLines = _paraLines(_plainTree(seeded));
      expect(afterLines.length, greaterThanOrEqualTo(1));
      expect(afterLines.first.x, 0);
      expect(afterLines.first.inlineSize, _containerW);

      seeded.dispatch(const UndoAction());
      final restored = getBlock(seeded.document, const BlockId('img'));
      expect(restored?.type, 'image');
      expect(restored?.attrs['wrap'], 'left');
      final reImg = _findBoxByKey(_plainTree(seeded), 'img');
      expect(reImg, isNotNull);
      expect(reImg!.x, 0);
      expect(reImg.inlineSize, _w);
      expect(reImg.blockSize, _h);
      final reNarrowed = _paraLines(_plainTree(seeded))
          .where((l) => l.x == _w && l.inlineSize == _containerW - _w);
      expect(reNarrowed.length, greaterThanOrEqualTo(1));
    });

    test(
        "DELETE_BACKWARD at the wrapped paragraph's start removes the image; "
        'the paragraph survives', () {
      final seeded = _editorFrom(_seedWithPredecessor('left'), _para(0));
      seeded.dispatch(const DeleteBackwardAction());
      expect(getBlock(seeded.document, const BlockId('img')), isNull);
      expect(
          getBlock(seeded.document, const BlockId('para'))?.type, 'paragraph');
      expect(getBlock(seeded.document, const BlockId('pre'))?.nextSiblingId,
          const BlockId('para'));
      expect(getBlock(seeded.document, const BlockId('para'))?.prevSiblingId,
          const BlockId('pre'));
    });
  });
}
