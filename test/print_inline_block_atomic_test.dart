import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/hit_test.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pagination.dart';
import 'package:taleweaver/src/core/render/footnote_marker.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/insert_inline_image.dart'
    hide inlineImageEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

const double _charWidth = 8;
const double _lineHeight = 16;

/// Mock shaper whose advances scale with the cascaded font-size (the stock
/// mock ignores it): `_charWidth` per grapheme at 16px.
class _ScalingShaper implements TextShaper {
  final TextShaper _metrics = createMockShaper(_charWidth, _lineHeight);

  @override
  FontMetrics measureFontMetrics(ComputedStyle style) =>
      _metrics.measureFontMetrics(style);

  @override
  ShapedRun shape(String text, ComputedStyle style, Direction baseDirection) {
    final fs = style.fontSize is num ? (style.fontSize as num) : 16;
    return createMockShaper(_charWidth * fs / 16, _lineHeight)
        .shape(text, style, baseDirection);
  }
}

RenderNode? _findByKey(RenderNode node, String key) {
  if (node.key == key) return node;
  if (node is ElementBox) {
    for (final child in node.children) {
      final found = _findByKey(child, key);
      if (found != null) return found;
    }
  }
  return null;
}

List<TextRunBox> _runs(BlockBox box) => [
      for (final line in box.children.whereType<LineBox>())
        ...line.children.whereType<TextRunBox>(),
    ];

/// `x¹x²…x¹¹x`: 12 text chars interleaved with 11 footnote anchors. Anchor k
/// (1-based) sits at offset `2k - 1`; total inline length 23.
(State, BlockId) _elevenFootnotes() {
  var state = createEmptyDocument();
  final para = getBlock(state, state.rootId)!.firstChildId!;
  state =
      insertText(state, Position(blockId: para, offset: 0), 'x' * 12, const {})
          .state;
  for (var k = 0; k < 11; k++) {
    insertFootnote(state, Position(blockId: para, offset: 2 * k + 1),
        createTestAllocator('fn$k'));
    state = freshState(state);
  }
  return (state, para);
}

BlockBox _layoutParagraph(State state, BlockId para,
    {double inlineSize = 1000}) {
  final rendered = renderState(state, createDefaultComponentRegistry());
  final cascaded = cascadePass(rendered.root);
  final node = _findByKey(cascaded, para.value)! as ElementBox;
  return layoutBlockTree(
    root: node,
    shaper: _ScalingShaper(),
    inlineSize: inlineSize,
    fallbackStyle: initialComputedStyle,
  );
}

void main() {
  group('print IFC — inline-block footnote markers are atomic', () {
    test('every marker is exactly one offset unit, including "10" and "11"',
        () {
      final (state, para) = _elevenFootnotes();
      final items = getBlock(state, para)!.inlineContent!;
      expect(inlineContentLength(items), 23);

      final box = _layoutParagraph(state, para);
      expect(box.children.whereType<LineBox>(), hasLength(1));
      final runs = _runs(box);

      // Runs tile the logical offsets contiguously and sum to the state length.
      var expected = 0;
      for (final run in runs) {
        expect(run.logicalOffsetStart, expected, reason: 'run "${run.text}"');
        expected += run.offsetLength;
      }
      expect(expected, 23);

      // Marker k is its own one-unit run at offset 2k - 1, showing "k".
      final markers = [
        for (final r in runs)
          if (r.computedStyle?.verticalAlign == VerticalAlign.superAlign) r
      ];
      expect(markers, hasLength(11));
      for (var k = 1; k <= 11; k++) {
        final m = markers[k - 1];
        expect(m.text, '$k');
        expect(m.offsetLength, 1);
        expect(m.logicalOffsetStart, 2 * k - 1);
      }
      // The text after marker "10" (offset 20) and the final "x" (offset 22)
      // keep their state-model offsets.
      final textRuns = runs.where((r) => r.text == 'x').toList();
      expect(textRuns.map((r) => r.logicalOffsetStart),
          [for (var i = 0; i < 12; i++) 2 * i]);
    });

    test('caret / hit-test round-trip stays aligned past marker "10"', () {
      final (state, para) = _elevenFootnotes();
      final box = _layoutParagraph(state, para);
      final pages = paginateBlock(
        block: box,
        config: const PrintLayoutConfig(),
        computedStyle: box.computedStyle,
      );
      expect(pages, hasLength(1));
      final page = pages.single;

      final carets = <double>[];
      for (var o = 0; o <= 23; o++) {
        final caret =
            caretRectForPosition(page, Position(blockId: para, offset: o));
        expect(caret, isNotNull, reason: 'caret at $o');
        carets.add(caret!.x);
        if (o < 23) {
          final hit =
              hitTestPage(page, caret.x + 0.01, caret.y + caret.height / 2);
          expect(hit?.offset, o, reason: 'hit-test round-trip at $o');
          expect(hit?.blockId, para);
        }
      }
      // Strictly increasing caret stops: one per offset unit.
      for (var o = 1; o <= 23; o++) {
        expect(carets[o], greaterThan(carets[o - 1]), reason: 'offset $o');
      }
      // Stepping over marker "10" (offset 19 -> 20) advances by its width:
      // two digits at 0.75 of the 16px body size.
      expect(carets[20] - carets[19],
          closeTo(2 * _charWidth * footnoteMarkerFontScale, 1e-9));
      // Stepping over a body "x" (offset 20 -> 21) advances a full char.
      expect(carets[21] - carets[20], closeTo(_charWidth, 1e-9));
    });

    test('marker is narrower (0.75 scale) and raised (vertical-align super)',
        () {
      final (state, para) = _elevenFootnotes();
      final runs = _runs(_layoutParagraph(state, para));
      final text = runs.firstWhere((r) => r.text == 'x');
      final m1 = runs.firstWhere((r) => r.text == '1');
      final m10 = runs.firstWhere((r) => r.text == '10');

      expect(text.width, _charWidth);
      expect(m1.width, closeTo(_charWidth * footnoteMarkerFontScale, 1e-9));
      expect(
          m10.width, closeTo(2 * _charWidth * footnoteMarkerFontScale, 1e-9));
      expect(m10.computedStyle?.fontSize, 16 * footnoteMarkerFontScale);

      // Body text sits on the baseline; the marker is raised by
      // SUPERSCRIPT_RAISE_FRACTION of the parent (16px) font-size.
      expect(text.y, 0);
      expect(m10.y, closeTo(-16 * superscriptRaiseFraction, 1e-9));
      expect(m10.blockOffset, m10.y);
      expect(m10.y, lessThan(text.y));
    });

    test('a line never starts with a marker (glued to the preceding word)', () {
      final (state, para) = _elevenFootnotes();
      // Narrow enough to force wrapping.
      final box = _layoutParagraph(state, para, inlineSize: 30);
      final lines = box.children.whereType<LineBox>().toList();
      expect(lines.length, greaterThan(1));
      var total = 0;
      for (final line in lines) {
        final first = line.children.whereType<TextRunBox>().first;
        expect(first.computedStyle?.verticalAlign, VerticalAlign.baseline);
        expect(line.offsetStart, total);
        total += line.children
            .whereType<TextRunBox>()
            .fold<int>(0, (s, r) => s + r.offsetLength);
      }
      expect(total, 23);
    });
  });

  group('print BFC — plain embeds stay inline', () {
    test('an inline image is one atomic unit with its intrinsic width', () {
      var state = createEmptyDocument();
      final para = getBlock(state, state.rootId)!.firstChildId!;
      state = insertText(
          state, Position(blockId: para, offset: 0), 'abcd', const {}).state;
      state = insertInlineImage(
        state,
        Position(blockId: para, offset: 2),
        const InlineImageProperties(
            src: 'https://example.test/a.png', width: 40, height: 10, alt: ''),
      ).state;
      final box = _layoutParagraph(state, para);
      expect(box.children.single, isA<LineBox>());
      final runs = _runs(box);
      final image = runs.singleWhere((r) => r.width == 40);
      expect(image.logicalOffsetStart, 2);
      expect(image.offsetLength, 1);
      expect(runs.fold<int>(0, (s, r) => s + r.offsetLength), 5);
      expect(runs.last.logicalOffsetStart, 3);
    });

    test('an uncascaded display-less embed does not force block layout', () {
      final paragraph = createElementBox(
        'p',
        const Style(display: Display.block),
        [
          createTextBox('p/inline/0', const Style(), 'ab'),
          createElementBox('p/inline/1', const Style(), const [],
              LayoutBoxMetadata(embedType: 'page-field')),
          createTextBox('p/inline/2', const Style(), 'cd'),
        ],
      );
      final box = layoutBlockTree(
        root: paragraph,
        shaper: createMockShaper(_charWidth, _lineHeight),
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
      );
      expect(box.children.single, isA<LineBox>());
      final runs = _runs(box);
      expect(runs.map((r) => r.logicalOffsetStart), [0, 2, 3]);
      expect(runs.map((r) => r.offsetLength), [2, 1, 2]);
    });

    test('an uncascaded display-less non-embed child is still block-level', () {
      final container = createElementBox(
        'c',
        const Style(display: Display.block),
        [
          createElementBox('c/0', const Style(),
              [createTextBox('c/0/t', const Style(), 'a')]),
        ],
      );
      final box = layoutBlockTree(
        root: container,
        shaper: createMockShaper(_charWidth, _lineHeight),
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
      );
      expect(box.children.single, isA<BlockBox>());
    });

    test('list-item children are block-level (TS isInlineChild parity)', () {
      final container = cascadePass(createElementBox(
        'c',
        const Style(display: Display.block),
        [
          for (var i = 0; i < 2; i++)
            createElementBox('c/$i', const Style(display: Display.listItem),
                [createTextBox('c/$i/t', const Style(), 'item')]),
        ],
      )) as ElementBox;
      final box = layoutBlockTree(
        root: container,
        shaper: createMockShaper(_charWidth, _lineHeight),
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
      );
      expect(box.children, hasLength(2));
      expect(box.children, everyElement(isA<BlockBox>()));
    });
  });

  group('production LayoutDriver keeps inline atomics (layoutBlockInline)', () {
    test('marker "10" is one offset unit and caret round-trips in print', () {
      final (state, para) = _elevenFootnotes();
      final driver = createLayoutDriver(LayoutConfig(
        pageConfig: const PrintLayoutConfig(),
        shaper: _ScalingShaper(),
        registry: createDefaultComponentRegistry(),
      ));
      final pages = driver.layout(state);
      final page = pages.first;

      final runs = <TextRunBox>[];
      void walk(LayoutBox box) {
        if (box is LineBox && box.ownerBlockId == para) {
          runs.addAll(box.children.whereType<TextRunBox>());
        } else if (box is BlockBox) {
          box.children.forEach(walk);
        } else if (box is PageBox) {
          box.children.forEach(walk);
        }
      }

      walk(page);
      var expected = 0;
      for (final run in runs) {
        expect(run.logicalOffsetStart, expected, reason: 'run "${run.text}"');
        expected += run.offsetLength;
      }
      expect(expected, 23);
      final marker10 = runs.firstWhere((r) => r.text == '10');
      expect(marker10.offsetLength, 1);
      expect(marker10.logicalOffsetStart, 19);

      for (var o = 0; o < 23; o++) {
        final caret =
            caretRectForPosition(page, Position(blockId: para, offset: o));
        expect(caret, isNotNull, reason: 'caret at $o');
        final hit =
            hitTestPage(page, caret!.x + 0.01, caret.y + caret.height / 2);
        expect(hit?.offset, o, reason: 'hit-test round-trip at $o');
      }
    });

    test('text-align center places soft-wrapped lines by visible content', () {
      var state = createEmptyDocument();
      final para = getBlock(state, state.rootId)!.firstChildId!;
      state = insertText(state, Position(blockId: para, offset: 0),
          'alpha beta gamma', const {}).state;
      final rendered = renderState(state, createDefaultComponentRegistry());
      final cascaded = cascadePass(rendered.root);
      final node = _findByKey(cascaded, para.value)! as ElementBox;
      final box = layoutBlockInline(
        node: node,
        key: node.key,
        ownerBlockId: para,
        shaper: createMockShaper(_charWidth, _lineHeight),
        style: node.computedStyle!,
        inlineSize: 64,
      );
      final lines = box.children.whereType<LineBox>().toList();
      expect(lines.map((l) => l.offsetStart), [0, 6, 11]);
      // Start-aligned (initial style): every line starts at the edge, and
      // the last line measures its full 5 glyphs.
      expect(lines.map((l) => l.x), [0, 0, 0]);
      // The line spans the whole available band (TS); the content of the
      // last line measures its full 5 glyphs.
      expect(lines.last.width, 64);
      expect(
          lines.last.children.whereType<TextRunBox>().last.x +
              lines.last.children.whereType<TextRunBox>().last.width,
          5 * _charWidth);

      final centered = layoutInlineSpans(
        spans: [
          StyledInlineSpan(text: 'alpha beta gamma', style: node.computedStyle!)
        ],
        ownerBlockId: para,
        shaper: createMockShaper(_charWidth, _lineHeight),
        blockStyle: node.computedStyle!,
        maxInlineSize: 64,
        textAlignOverride: 'center',
      );
      // Trailing spaces hang: "alpha" (40) and "beta" (32) are centered by
      // their visible glyphs, not their trailing space.
      // The line spans the band (TS `buildLineWithFragments`); the alignment
      // offset lives on the runs only, so the absolute first glyph = line.x +
      // run.x is not shifted twice.
      expect(centered.map((l) => l.x), [0, 0, 0]);
      expect(centered.map((l) => l.children.whereType<TextRunBox>().first.x),
          [12, 16, 12]);
      final right = layoutInlineSpans(
        spans: [
          StyledInlineSpan(text: 'alpha beta gamma', style: node.computedStyle!)
        ],
        ownerBlockId: para,
        shaper: createMockShaper(_charWidth, _lineHeight),
        blockStyle: node.computedStyle!,
        maxInlineSize: 64,
        textAlignOverride: 'right',
      );
      expect(right.map((l) => l.children.whereType<TextRunBox>().first.x),
          [24, 32, 24]);
    });

    test('plain-text layout keeps the advance of the cluster after a break',
        () {
      final lines = layoutInlineText(
        text: 'alpha beta gamma',
        ownerBlockId: BlockId('p'),
        shaper: createMockShaper(_charWidth, _lineHeight),
        style: initialComputedStyle,
        maxInlineSize: 64,
      );
      expect(lines.map((l) => l.width), [48, 40, 40]);
    });
  });
}
