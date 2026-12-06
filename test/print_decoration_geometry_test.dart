// Tests for `lib/src/core/print/decoration_geometry.dart`, the port of
// `packages/print/src/decoration-geometry.ts`. The TS geometry is exercised
// through controller / canvas tests (`decorations.test.ts`,
// `boundary-marks.test.ts`); these drive `computeDecorationRects` directly on
// hand-built layout trees, following the TS docstrings.
import 'package:taleweaver/src/core/decorations/index.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/boundary_mark_index.dart';
import 'package:taleweaver/src/core/print/decoration_geometry.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

const band = 'rgba(0, 128, 255, 0.25)';
const blockFill = 'rgb(240, 240, 200)';

/// Two paragraphs, laid out with a 10px-per-char mock shaper (20px lines).
class _Fixture {
  final State document;
  final BlockId p1;
  final BlockId p2;
  final BlockBox b1;
  final BlockBox b2;
  _Fixture(this.document, this.p1, this.p2, this.b1, this.b2);

  /// The single-canvas tree: a root box holding both paragraphs.
  BlockBox tree() => BlockBox(
        key: document.rootId.value,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 200,
        blockSize: b2.y + b2.height,
        x: 0,
        y: 0,
        width: 200,
        height: b2.y + b2.height,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        children: [b1, b2],
        ownerBlockId: document.rootId,
      );

  PageBox page({double blockOffset = 0, int pageIndex = 0}) => createPageBox(
        key: 'page-$pageIndex',
        inlineSize: 200,
        blockSize: 400,
        blockOffset: blockOffset,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        containingInlineSize: 200,
        children: [b1, b2],
        pageIndex: pageIndex,
      );
}

_Fixture fixture({String first = 'abcd', String second = 'efgh'}) {
  final document = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: [
      LeafBlockNode(
        type: 'paragraph',
        inlineContent: InlineContent([TextItem(text: first)]),
      ),
      LeafBlockNode(
        type: 'paragraph',
        inlineContent: InlineContent([TextItem(text: second)]),
      ),
    ]),
    const {},
    createTestAllocator('dg'),
  );
  final ids = topLevelBlockIds(document);
  return _fixtureFor(document, ids[0], ids[1], first, second);
}

_Fixture _fixtureFor(
    State document, BlockId p1, BlockId p2, String first, String second) {
  final shaper = createMockShaper(10, 20);
  final b1 = layoutBlockText(
    key: p1.value,
    text: first,
    ownerBlockId: p1,
    shaper: shaper,
    style: initialComputedStyle,
    inlineSize: 100,
  );
  final b2 = layoutBlockText(
    key: p2.value,
    text: second,
    ownerBlockId: p2,
    shaper: shaper,
    style: initialComputedStyle,
    inlineSize: 100,
    blockOffset: b1.height,
  );
  return _Fixture(document, p1, p2, b1, b2);
}

InlineDecoration inline(
  String id,
  BlockId block,
  int from,
  int to, {
  DecorationStyle? style,
  Object? data,
}) =>
    InlineDecoration(
      id: id,
      from: Position(blockId: block, offset: from),
      to: Position(blockId: block, offset: to),
      style: style,
      data: data,
    );

List<DecorationRect> rectsFor(
  State document,
  List<Decoration> decorations,
  LayoutBox root, {
  int? pageIndex,
  DecorationBand? band,
}) =>
    computeDecorationRects(DecorationGeometryInput(
      document: document,
      decorations: createDecorationSet(document, decorations),
      root: root,
      pageIndex: pageIndex,
      band: band,
    ));

List<double> geom(DecorationRect r) => [r.x, r.y, r.width, r.height];

void main() {
  group('computeDecorationRects', () {
    test('an empty decoration set resolves to no fragments', () {
      final f = fixture();
      expect(
        computeDecorationRects(DecorationGeometryInput(
          document: f.document,
          decorations: emptyDecorationSet,
          root: f.tree(),
          pageIndex: null,
        )),
        isEmpty,
      );
    });

    test('an inline decoration covers exactly its glyphs on the line', () {
      final f = fixture();
      final d = inline('host', f.p1, 1, 3,
          style: const DecorationStyle(backgroundColor: band));
      final rects = rectsFor(f.document, [d], f.tree());
      expect(rects, hasLength(1));
      final r = rects.single;
      expect(geom(r), [10, 0, 20, 20]);
      expect(r.kind, 'inline');
      expect(r.pageIndex, 0);
      expect(r.vertical, isFalse);
      expect(r.backgroundColor, band);
      expect(r.underline, isNull);
      expect(identical(r.decoration, d), isTrue);
    });

    test('a decoration without a background or underline paints nothing', () {
      final f = fixture();
      final d = inline('plain', f.p1, 0, 2);
      expect(rectsFor(f.document, [d], f.tree()), isEmpty);
    });

    test('underlines sit just under the baseline, clamped inside the band', () {
      final f = fixture();
      final line = f.b1.children.whereType<LineBox>().first;
      final decos = [
        for (final style in ['solid', 'wavy', 'dotted', 'dashed'])
          inline(style, f.p1, 0, 2,
              style: DecorationStyle(
                  underline: DecorationUnderline(color: '#f00', style: style))),
      ];
      final rects = rectsFor(f.document, decos, f.tree());
      expect(rects.map((r) => r.underline!.style),
          ['solid', 'wavy', 'dotted', 'dashed']);
      final expected = (line.baseline + 2).clamp(2.0, line.height - 2);
      for (final r in rects) {
        expect(r.backgroundColor, isNull);
        expect(r.underline!.color, '#f00');
        expect(r.underline!.vertical, isFalse);
        expect(r.underline!.offset, expected);
        // The whole stroke (half extent 2) stays inside the fragment.
        expect(r.underline!.offset - 2, greaterThanOrEqualTo(r.y));
        expect(r.underline!.offset + 2, lessThanOrEqualTo(r.y + r.height));
      }
    });

    test('an underline without colour / style is currentColor + solid', () {
      final f = fixture();
      final d = inline('u', f.p1, 0, 1,
          style: const DecorationStyle(underline: DecorationUnderline()));
      final u = rectsFor(f.document, [d], f.tree()).single.underline!;
      expect(u.color, isNull); // the painter substitutes the text colour
      expect(u.style, 'solid');
      expect(currentColor, 'currentcolor');
    });

    test('a block decoration paints behind the block box, below inline bands',
        () {
      final f = fixture();
      final inl = inline('inl', f.p2, 0, 2,
          style: const DecorationStyle(backgroundColor: band));
      final blk = BlockDecoration(
          id: 'blk',
          blockId: f.p2,
          style: const DecorationStyle(backgroundColor: blockFill));
      final noBg = BlockDecoration(id: 'class-only', blockId: f.p1);
      final rects = rectsFor(f.document, [inl, blk, noBg], f.tree());
      expect(rects.map((r) => r.decoration.id), ['blk', 'inl']);
      final block = rects.first;
      expect(block.kind, 'block');
      expect(block.backgroundColor, blockFill);
      expect(block.vertical, isFalse);
      expect(geom(block), [f.b2.x, f.b2.y, f.b2.width, f.b2.height]);
      expect(rects.last.y, f.b2.y);
    });

    test('position: relative shifts block and inline decorations', () {
      final f = fixture();
      final b2 = f.b2;
      final shifted = BlockBox(
        key: b2.key,
        inlineOffset: b2.inlineOffset,
        blockOffset: b2.blockOffset,
        inlineSize: b2.inlineSize,
        blockSize: b2.blockSize,
        x: b2.x,
        y: b2.y,
        width: b2.width,
        height: b2.height,
        writingMode: b2.writingMode,
        direction: b2.direction,
        computedStyle: b2.computedStyle,
        children: b2.children,
        ownerBlockId: b2.ownerBlockId,
        relativeOffset: const RelativeOffset(7, 3),
      );
      final root = BlockBox(
        key: f.document.rootId.value,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 200,
        blockSize: b2.y + b2.height,
        x: 0,
        y: 0,
        width: 200,
        height: b2.y + b2.height,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        children: [f.b1, shifted],
        ownerBlockId: f.document.rootId,
      );
      final blk = BlockDecoration(
          id: 'blk',
          blockId: f.p2,
          style: const DecorationStyle(backgroundColor: blockFill));
      final inl = inline('inl', f.p2, 1, 2,
          style: const DecorationStyle(backgroundColor: band));
      final rects = rectsFor(f.document, [blk, inl], root);
      expect(geom(rects[0]), [b2.x + 7, b2.y + 3, b2.width, b2.height]);
      expect(geom(rects[1]), [b2.x + 7 + 10, b2.y + 3, 10, 20]);
    });

    test('a range that wraps emits one fragment per line', () {
      final f = fixture(first: 'abcdefgh ijklmnop');
      final lines = f.b1.children.whereType<LineBox>().toList();
      expect(lines.length, greaterThan(1));
      final d = inline('wrap', f.p1, 2, 12,
          style: const DecorationStyle(backgroundColor: band));
      final rects = rectsFor(f.document, [d], f.tree());
      expect(rects, hasLength(2));
      expect(rects[0].y, lines[0].y);
      expect(rects[1].y, lines[1].y);
      expect(rects[0].x, 20);
      expect(rects[1].x, 0);
    });

    test('layer order: segments paint in DecorationSet.forBlock order', () {
      final f = fixture();
      final lower = createDecorationSet(f.document, [
        inline('lower', f.p1, 0, 2,
            style: const DecorationStyle(backgroundColor: band)),
      ]);
      final upper = createDecorationSet(f.document, [
        inline('upper', f.p1, 1, 3,
            style: const DecorationStyle(backgroundColor: blockFill)),
      ]);
      final rects = computeDecorationRects(DecorationGeometryInput(
        document: f.document,
        decorations: mergeDecorationSets([lower, upper]),
        root: f.tree(),
        pageIndex: null,
      ));
      expect(rects.map((r) => r.decoration.id), ['lower', 'upper']);
    });

    test('a page resolves in the paint frame (page offset) with its index', () {
      final f = fixture();
      final page = f.page(blockOffset: 500, pageIndex: 3);
      final d = inline('p', f.p2, 1, 2,
          style: const DecorationStyle(backgroundColor: band));
      final blk = BlockDecoration(
          id: 'blk',
          blockId: f.p1,
          style: const DecorationStyle(backgroundColor: blockFill));
      final rects = rectsFor(f.document, [d, blk], page, pageIndex: 3);
      expect(rects.map((r) => r.pageIndex), [3, 3]);
      expect(geom(rects[0]), [page.x + f.b1.x, page.y + f.b1.y, 100, 20]);
      expect(geom(rects[1]), [page.x + 10, page.y + f.b2.y, 10, 20]);
    });

    test('the single canvas only resolves blocks inside the band', () {
      final f = fixture();
      final d1 = inline('one', f.p1, 0, 2,
          style: const DecorationStyle(backgroundColor: band));
      final d2 = inline('two', f.p2, 0, 2,
          style: const DecorationStyle(backgroundColor: band));
      final onlySecond = DecorationBand(top: f.b2.y + 5, bottom: 1000);
      final rects = rectsFor(f.document, [d1, d2], f.tree(), band: onlySecond);
      expect(rects.map((r) => r.decoration.id), ['two']);
      final all = rectsFor(f.document, [d1, d2], f.tree());
      expect(all.map((r) => r.decoration.id), ['one', 'two']);
    });

    test('unchanged segments on the same root reuse cached fragments', () {
      final f = fixture();
      final root = f.tree();
      final d = inline('c', f.p1, 0, 2,
          style: const DecorationStyle(backgroundColor: band));
      final set = createDecorationSet(f.document, [d]);
      DecorationGeometryInput on(LayoutBox r) => DecorationGeometryInput(
          document: f.document, decorations: set, root: r, pageIndex: null);
      final a = computeDecorationRects(on(root)).single;
      final b = computeDecorationRects(on(root)).single;
      expect(identical(a, b), isTrue);
      // A re-laid-out tree is a new box: recomputed, same geometry.
      final c = computeDecorationRects(on(f.tree())).single;
      expect(identical(a, c), isFalse);
      expect(geom(c), geom(a));
    });

    test('vertical writing mode: the underline is on the line-right side', () {
      const run = TextRunBox(
        key: 'v-run',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 40,
        blockSize: 20,
        x: 0,
        y: 0,
        width: 20,
        height: 40,
        writingMode: WritingMode.verticalRl,
        direction: Direction.ltr,
        text: 'abcd',
        offsetLength: 4,
      );
      final f = fixture();
      final vline = LineBox(
        key: 'v-line',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 100,
        blockSize: 20,
        x: 30,
        y: 0,
        width: 20,
        height: 100,
        writingMode: WritingMode.verticalRl,
        direction: Direction.ltr,
        children: const [run],
        ownerBlockId: f.p1,
      );
      final root = BlockBox(
        key: f.p1.value,
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 100,
        blockSize: 60,
        x: 0,
        y: 0,
        width: 60,
        height: 100,
        writingMode: WritingMode.verticalRl,
        direction: Direction.ltr,
        children: [vline],
        ownerBlockId: f.p1,
      );
      final d = inline('vu', f.p1, 1, 3,
          style: const DecorationStyle(
              backgroundColor: band,
              underline: DecorationUnderline(style: 'wavy')));
      final r = rectsFor(f.document, [d], root).single;
      expect(r.vertical, isTrue);
      expect(geom(r), [30, 10, 20, 20]);
      expect(r.underline!.vertical, isTrue);
      expect(r.underline!.offset, r.x + r.width - 2);
    });

    test(
        'a suggestion highlight tints the tracked ¶ once; the fragment '
        'reports the suggestion id', () {
      final base = fixture(first: 'Anna', second: 'Rosa');
      final res = markParagraphMarkDeletion(
        base.document,
        base.p1,
        const SuggestionMintInput(
          id: SuggestionId('del-1'),
          author: 'alice',
          createdAt: 1000,
        ),
      );
      final f = _fixtureFor(res.state, base.p1, base.p2, 'Anna', 'Rosa');
      final highlight = suggestionHighlightDecorations(f.document, [
        const SuggestionHighlight(suggestionId: SuggestionId('del-1')),
      ]);
      expect(highlight, isNotEmpty);
      final page = f.page(blockOffset: 300);
      final rects = rectsFor(f.document, highlight, page, pageIndex: 0);
      final mark = buildBoundaryMarkIndex(page).byBlock[f.p1]!.single;
      // Exactly the ¶ (shifted into the page's paint frame): the zero-length
      // segments at the boundary draw nothing else.
      expect(rects.map(geom), [
        [mark.x + page.x, mark.y + page.y, mark.width, mark.height],
      ]);
      expect(rects.single.backgroundColor, suggestionHighlightFill);
      expect((rects.single.decoration.data as Map)['suggestionId'], 'del-1');
      // The same decoration does not tint an untracked ¶.
      expect(rects.where((r) => r.y >= page.y + f.b2.y), isEmpty);
    });

    test('a suggestion decoration naming another suggestion skips the ¶', () {
      final base = fixture(first: 'Anna', second: 'Rosa');
      final res = markParagraphMarkDeletion(
        base.document,
        base.p1,
        const SuggestionMintInput(
          id: SuggestionId('del-1'),
          author: 'alice',
          createdAt: 1000,
        ),
      );
      final f = _fixtureFor(res.state, base.p1, base.p2, 'Anna', 'Rosa');
      final other = inline('other', f.p2, 0, 1,
          style: const DecorationStyle(backgroundColor: band),
          data: const {'suggestionId': 'nope'});
      final rects = rectsFor(f.document, [other], f.tree());
      expect(rects.map((r) => r.decoration.id), ['other']);
      expect(rects.single.y, f.b2.y);
    });
  });

  group('blockIdsInBand', () {
    test('lists the distinct blocks with a box inside the band, paint order',
        () {
      final f = fixture();
      final root = f.tree();
      expect(blockIdsInBand(root, const DecorationBand(top: 0, bottom: 1000)),
          [f.document.rootId, f.p1, f.p2]);
      expect(
          blockIdsInBand(
              root, DecorationBand(top: f.b2.y + 1, bottom: f.b2.y + 2)),
          [f.document.rootId, f.p2]);
      expect(
          blockIdsInBand(root, const DecorationBand(top: 5000, bottom: 6000)),
          isEmpty);
    });
  });
}
