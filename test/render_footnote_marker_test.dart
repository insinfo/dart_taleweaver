import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/footnotes/collect_anchors.dart';
import 'package:taleweaver/src/core/footnotes/numbering.dart';
import 'package:taleweaver/src/core/footnotes/types.dart';
import 'package:taleweaver/src/core/render/footnote_marker.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/insert_inline_image.dart'
    hide inlineImageEmbedType;
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/style.dart';

/// Depth-first lookup of the render node keyed [key].
RenderNode? findByKey(RenderNode node, String key) {
  if (node.key == key) return node;
  if (node is ElementBox) {
    for (final child in node.children) {
      final found = findByKey(child, key);
      if (found != null) return found;
    }
  }
  return null;
}

ElementBox paragraphNode(RenderNode root, BlockId id) =>
    findByKey(root, id.value)! as ElementBox;

/// First text descendant string of a RenderNode subtree.
String? firstText(RenderNode node) {
  if (node is TextBox) return node.text;
  if (node is ElementBox) {
    for (final child in node.children) {
      final t = firstText(child);
      if (t != null) return t;
    }
  }
  return null;
}

/// The call-marker text in paragraph [id], found by locating the inline-block
/// child whose own child is the marker text (key ends in `/marker-text`).
String? markerTextFor(RenderNode root, BlockId id) {
  final para = findByKey(root, id.value);
  if (para is! ElementBox) return null;
  for (final child in para.children) {
    if (child is! ElementBox) continue;
    for (final c in child.children) {
      if (c.key.endsWith('/marker-text')) return firstText(c);
    }
  }
  return null;
}

/// The footnote-anchor marker boxes in paragraph [id], in order.
List<ElementBox> markersIn(RenderNode root, BlockId id) => [
      for (final c in paragraphNode(root, id).children)
        if (c is ElementBox && c.metadata?.embedType == footnoteAnchorEmbedType)
          c,
    ];

/// A document with one paragraph per entry of [texts]; returns the state and
/// the paragraph ids in document order.
(State, List<BlockId>) paragraphs(List<String> texts) {
  var state = createEmptyDocument();
  final first = getBlock(state, state.rootId)!.firstChildId!;
  final joined = texts.join();
  state =
      insertText(state, Position(blockId: first, offset: 0), joined, const {})
          .state;
  final ids = <BlockId>[first];
  var consumed = texts.first.length;
  for (var i = 1; i < texts.length; i++) {
    final tailId = ids.last;
    state = splitBlockAtPosition(
      state,
      Position(blockId: tailId, offset: texts[i - 1].length),
      createTestAllocator('split$i'),
    ).state;
    // The tail keeps the split block's id; the head before it is new.
    ids[ids.length - 1] = getBlock(state, tailId)!.prevSiblingId!;
    ids.add(tailId);
    consumed += texts[i].length;
  }
  expect(consumed, joined.length);
  return (state, ids);
}

void main() {
  group('buildFootnoteMarker (unit)', () {
    test("renders the formatted number as the marker's text content", () {
      final marker = buildFootnoteMarker('k', const Style(), '1');
      expect(marker.type, 'element');
      expect(marker.children, hasLength(1));
      expect((marker.children.single as TextBox).text, '1');
      expect(marker.children.single.key, 'k/marker-text');
    });

    test('marker is inline-block with reduced font-size and raised alignment',
        () {
      final marker = buildFootnoteMarker('k', const Style(), '1');
      expect(marker.style.display, Display.inlineBlock);
      // Reduced font-size — an em fraction of the surrounding text.
      expect(marker.style.fontSize, const Length.em(footnoteMarkerFontScale));
      expect(footnoteMarkerFontScale, 0.75);
      // Raised relative to baseline: true superscript.
      expect(marker.style.verticalAlign, isNot(VerticalAlign.baseline));
      expect(marker.style.verticalAlign, VerticalAlign.superAlign);
      // The inner text inherits everything from the marker container.
      expect(marker.children.single.style.fontSize, isNull);
    });

    test('renders defensively (?) when the number is missing', () {
      final marker = buildFootnoteMarker('k', const Style(), null);
      expect(
          (marker.children.single as TextBox).text, footnoteMarkerMissingText);
      expect(footnoteMarkerMissingText, '?');
    });

    test('item style fields override the marker defaults', () {
      final marker = buildFootnoteMarker(
        'k',
        const Style(fontSize: Length.px(20), color: '#ff0000'),
        '1',
      );
      expect(marker.style.fontSize, const Length.px(20));
      expect(marker.style.color, '#ff0000');
      // Unset fields keep the defaults.
      expect(marker.style.display, Display.inlineBlock);
      expect(marker.style.verticalAlign, VerticalAlign.superAlign);
    });

    test('carries the supplied metadata', () {
      final marker = buildFootnoteMarker(
        'k',
        const Style(),
        '1',
        const LayoutBoxMetadata(
            embedType: footnoteAnchorEmbedType, contentBlockId: 'fn-1'),
      );
      expect(marker.metadata?.embedType, footnoteAnchorEmbedType);
      expect(marker.metadata?.contentBlockId, 'fn-1');
    });
  });

  group('render — footnote-anchor superscript marker', () {
    test("a single footnote anchor renders a marker showing '1'", () {
      final (base, ids) = paragraphs(['word']);
      final fn = insertFootnote(base, Position(blockId: ids.single, offset: 4),
          createTestAllocator('fn'));
      final state = freshState(base);
      final out = renderState(state, createDefaultComponentRegistry());

      final para = paragraphNode(out.root, ids.single);
      expect(para.children, hasLength(2));
      final marker = para.children[1] as ElementBox;
      expect(marker.key, '${ids.single.value}/inline/1');
      expect(marker.style.display, Display.inlineBlock);
      expect(marker.style.verticalAlign, VerticalAlign.superAlign);
      expect(firstText(marker), '1');
      expect(marker.children.single.key, '${marker.key}/marker-text');
      expect(marker.metadata?.embedType, footnoteAnchorEmbedType);
      expect(marker.metadata?.contentBlockId, fn.bodyRootId.value);
    });

    test("three anchors in document order render '1', '2', '3'", () {
      var (state, ids) = paragraphs(['a', 'b', 'c']);
      for (var i = 0; i < 3; i++) {
        insertFootnote(state, Position(blockId: ids[i], offset: 1),
            createTestAllocator('fn$i'));
        state = freshState(state);
      }
      final out = renderState(state, createDefaultComponentRegistry());
      // Each paragraph's anchor marker is its SECOND inline child.
      for (var i = 0; i < 3; i++) {
        final m = paragraphNode(out.root, ids[i]).children[1];
        expect(firstText(m), '${i + 1}');
      }
    });

    test('the marker number matches footnoteNumbers for that contentBlockId',
        () {
      var (state, ids) = paragraphs(['x', 'y']);
      final fnA = insertFootnote(state, Position(blockId: ids[0], offset: 0),
          createTestAllocator('fa'));
      state = freshState(state);
      final fnB = insertFootnote(state, Position(blockId: ids[1], offset: 0),
          createTestAllocator('fb'));
      state = freshState(state);
      final out = renderState(state, createDefaultComponentRegistry());
      final numbers = footnoteNumbers(
        collectFootnoteAnchors(state),
        const FootnoteNumberingPolicy(reset: 'continuous', format: 'decimal'),
      );
      expect(firstText(paragraphNode(out.root, ids[0]).children.first),
          numbers[fnA.bodyRootId]?.formatted);
      expect(firstText(paragraphNode(out.root, ids[1]).children.first),
          numbers[fnB.bodyRootId]?.formatted);
      expect(out.footnoteNumbers[fnB.bodyRootId]?.formatted, '2');
    });

    test('a non-footnote embed (image) is unaffected — no marker text', () {
      var (state, ids) = paragraphs(['x']);
      state = insertInlineImage(
        state,
        Position(blockId: ids.single, offset: 1),
        const InlineImageProperties(
            src: 'https://example.test/a.png', width: 10, height: 10, alt: ''),
      ).state;
      final out = renderState(state, createDefaultComponentRegistry());
      final embed = paragraphNode(out.root, ids.single).children[1];
      expect(embed, isA<ElementBox>());
      embed as ElementBox;
      expect(embed.metadata?.embedType, inlineImageEmbedType);
      expect(embed.children, isEmpty);
      expect(embed.style.fontSize, isNull);
      expect(embed.style.verticalAlign, isNull);
    });
  });

  group('render — footnote marker is exactly one cursor stop', () {
    test('the anchor is one inline item rendered as one inline-block node', () {
      final (base, ids) = paragraphs(['ab']);
      insertFootnote(base, Position(blockId: ids.single, offset: 1),
          createTestAllocator('fn'));
      final state = freshState(base);
      // State model: one EmbedItem between the two text halves.
      final items = getBlock(state, ids.single)!.inlineContent!.items;
      expect(items.whereType<EmbedItem>(), hasLength(1));

      final out = renderState(state, createDefaultComponentRegistry());
      final para = paragraphNode(out.root, ids.single);
      // One render child per inline item; the anchor's child is a single
      // inline-block atom (its marker text is NOT a sibling text run).
      expect(para.children, hasLength(items.length));
      final markers = markersIn(out.root, ids.single);
      expect(markers, hasLength(1));
      expect(markers.single.style.display, Display.inlineBlock);
      expect(
          para.children.whereType<TextBox>().map((t) => t.text).join(), 'ab');
    });
  });

  group('render — footnote marker geometry (reduced + raised)', () {
    test('cascaded marker font-size is reduced vs the surrounding paragraph',
        () {
      final (base, ids) = paragraphs(['word']);
      insertFootnote(base, Position(blockId: ids.single, offset: 4),
          createTestAllocator('fn'));
      final state = freshState(base);
      final out = renderState(state, createDefaultComponentRegistry());
      final cascaded = cascadePass(out.root);
      final para = paragraphNode(cascaded, ids.single);
      final paraFontSize = para.computedStyle!.fontSize;
      final markerEl = para.children[1] as ElementBox;
      final ComputedStyle markerStyle = markerEl.computedStyle!;
      final markerTextFontSize =
          markerEl.children.single.computedStyle!.fontSize;
      expect(paraFontSize, isA<num>());
      expect(markerStyle.fontSize, isA<num>());
      expect(markerStyle.fontSize as num,
          closeTo((paraFontSize as num) * footnoteMarkerFontScale, 1e-5));
      expect(markerTextFontSize as num,
          closeTo(paraFontSize * footnoteMarkerFontScale, 1e-5));
      expect(markerStyle.verticalAlign, VerticalAlign.superAlign);
    });
  });

  group('render incremental — downstream markers renumber even when not dirty',
      () {
    test("inserting a footnote before an existing one bumps '1' to '2'", () {
      final registry = createDefaultComponentRegistry();
      var (state, ids) = paragraphs(['first', 'second']);
      insertFootnote(state, Position(blockId: ids[1], offset: 6),
          createTestAllocator('seed'));
      state = freshState(state);
      final prev = renderState(state, registry);
      expect(markerTextFor(prev.root, ids[1]), '1');

      // Insert a SECOND footnote at the start of p1 — it comes first in
      // document order, so it becomes "1" and p2's anchor renumbers to "2".
      final inserted = insertFootnote(state,
          Position(blockId: ids[0], offset: 0), createTestAllocator('next'));
      state = freshState(state);
      final dirty = {for (final id in inserted.dirtyIds) BlockId(id)};
      expect(dirty.contains(ids[1]), isFalse); // precondition

      final next = renderStateIncremental(state, registry,
          prevRoot: prev.root, dirtyIds: dirty);
      expect(markerTextFor(next.root, ids[0]), '1');
      expect(markerTextFor(next.root, ids[1]), '2');
    });

    test('an unchanged anchor host block is reused from the previous render',
        () {
      final registry = createDefaultComponentRegistry();
      var (state, ids) = paragraphs(['first', 'second']);
      insertFootnote(state, Position(blockId: ids[0], offset: 5),
          createTestAllocator('seed'));
      state = freshState(state);
      final prev = renderState(state, registry);

      // Editing p2 leaves p1's anchor number unchanged → p1 stays cached.
      final edited = insertText(
          state, Position(blockId: ids[1], offset: 0), 'X', const {});
      final next = renderStateIncremental(edited.state, registry,
          prevRoot: prev.root, dirtyIds: edited.dirtyIds);
      expect(paragraphNode(next.root, ids[0]),
          same(paragraphNode(prev.root, ids[0])));
      expect(markerTextFor(next.root, ids[0]), '1');
    });

    test('deleting the only footnote removes its marker', () {
      final registry = createDefaultComponentRegistry();
      var (state, ids) = paragraphs(['second']);
      insertFootnote(state, Position(blockId: ids.single, offset: 6),
          createTestAllocator('seed'));
      state = freshState(state);
      final prev = renderState(state, registry);
      expect(markerTextFor(prev.root, ids.single), '1');

      // The single anchor occupies exactly one offset unit at [6, 7).
      final deleted = deleteRange(
        state,
        Span(
          anchor: Position(blockId: ids.single, offset: 6),
          focus: Position(blockId: ids.single, offset: 7),
        ),
      );
      expect(deleted.dirtyIds.contains(ids.single), isTrue); // precondition
      expect(collectFootnoteAnchors(deleted.state), isEmpty);

      final next = renderStateIncremental(deleted.state, registry,
          prevRoot: prev.root, dirtyIds: deleted.dirtyIds);
      expect(markerTextFor(next.root, ids.single), isNull);
    });
  });

  group('render — footnote body leading number (markerText)', () {
    test("a single footnote body carries markerText '1.'", () {
      final (base, ids) = paragraphs(['body']);
      final fn = insertFootnote(base, Position(blockId: ids.single, offset: 4),
          createTestAllocator('fn'));
      final state = freshState(base);
      final out = renderState(state, createDefaultComponentRegistry());
      expect(out.embedContents[fn.bodyRootId]!.style.markerText, '1.');
    });

    test("two footnotes → bodies carry '1.' and '2.' (document order)", () {
      var (state, ids) = paragraphs(['a', 'b']);
      final fn1 = insertFootnote(state, Position(blockId: ids[0], offset: 1),
          createTestAllocator('f1'));
      state = freshState(state);
      final fn2 = insertFootnote(state, Position(blockId: ids[1], offset: 1),
          createTestAllocator('f2'));
      state = freshState(state);
      final out = renderState(state, createDefaultComponentRegistry());
      expect(out.embedContents[fn1.bodyRootId]!.style.markerText, '1.');
      expect(out.embedContents[fn2.bodyRootId]!.style.markerText, '2.');
    });

    test('a footnote-free render has no embed contents', () {
      final (state, _) = paragraphs(['plain']);
      final out = renderState(state, createDefaultComponentRegistry());
      expect(out.embedContents, isEmpty);
    });

    test('the body keeps its first paragraph as its only child', () {
      final (base, ids) = paragraphs(['x']);
      final fn = insertFootnote(base, Position(blockId: ids.single, offset: 1),
          createTestAllocator('fn'));
      final state = freshState(base);
      final out = renderState(state, createDefaultComponentRegistry());
      final body = out.embedContents[fn.bodyRootId]! as ElementBox;
      expect(body.style.markerText, '1.');
      expect(body.children, hasLength(1));
      expect(body.children.single.key, fn.firstParagraphId.value);
    });
  });

  group('footnote dot is on the BODY marker only, not the call marker', () {
    test("default decimal: call marker '1', body marker '1.'", () {
      final (base, ids) = paragraphs(['hi']);
      final fn = insertFootnote(base, Position(blockId: ids.single, offset: 2),
          createTestAllocator('fn'));
      final state = freshState(base);
      final out = renderState(state, createDefaultComponentRegistry());
      expect(markerTextFor(out.root, ids.single), '1');
      expect(out.embedContents[fn.bodyRootId]!.style.markerText, '1.');
    });

    test("symbol format: BOTH markers are '*' (symbol is exempt)", () {
      var (state, ids) = paragraphs(['hi']);
      state = setBlockAttrs(
              state, state.rootId, const {'footnoteNumberingFormat': 'symbol'})
          .state;
      final fn = insertFootnote(state, Position(blockId: ids.single, offset: 2),
          createTestAllocator('fn'));
      state = freshState(state);
      final out = renderState(state, createDefaultComponentRegistry());
      expect(markerTextFor(out.root, ids.single), '*');
      expect(out.embedContents[fn.bodyRootId]!.style.markerText, '*');
    });
  });
}
