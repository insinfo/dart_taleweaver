// Port of packages/core/src/components/*.test.ts:
//   component-definition, component-registry, document, heading,
//   horizontal-line, image, leaf-style-attrs, list-item, paragraph, section,
//   table-cell, table-of-contents-attrs, table-of-contents, table-row, table,
//   template-body.
//
// Dart idioms: a TS `"x" in el.style` / `toBeUndefined()` check is a `null`
// field; `{unit: "em", value: .5}` is `LengthOrAuto.length(Length.em(.5))`;
// bare px numbers are `Length.px(n)` (or `LengthValue(PxLength(n))`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_definition.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/components/document.dart';
import 'package:taleweaver/src/core/components/heading.dart';
import 'package:taleweaver/src/core/components/horizontal_line.dart';
import 'package:taleweaver/src/core/components/image.dart';
import 'package:taleweaver/src/core/components/leaf_style_attrs.dart';
import 'package:taleweaver/src/core/components/list_item.dart';
import 'package:taleweaver/src/core/components/paragraph.dart';
import 'package:taleweaver/src/core/components/section.dart';
import 'package:taleweaver/src/core/components/table.dart';
import 'package:taleweaver/src/core/components/table_cell.dart';
import 'package:taleweaver/src/core/components/table_of_contents.dart';
import 'package:taleweaver/src/core/components/table_of_contents_attrs.dart';
import 'package:taleweaver/src/core/components/table_row.dart';
import 'package:taleweaver/src/core/components/template_body.dart';
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/numbering/types.dart';
import 'package:taleweaver/src/core/render/block_view.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_kinds.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

class _StubCtx implements RenderContext {
  final CounterValue? counter;
  _StubCtx([this.counter]);
  @override
  State get state =>
      throw StateError('component render must not read context.state');
  @override
  String? footnoteNumber(BlockId contentBlockId) => null;
  @override
  CounterValue? counterValue(String scopeKey, BlockId blockId) => counter;
  @override
  SuggestionView get suggestionView => SuggestionView.suggesting;
}

LeafBlockView _leaf(String id, String type,
        [ReadonlyAttrs attrs = const {}, ComputedStyle? cs]) =>
    LeafBlockView(
      id: BlockId(id),
      type: type,
      attrs: Map<String, dynamic>.unmodifiable(attrs),
      computedStyle: cs ?? initialComputedStyle,
      inlineContent: const InlineContent([]),
    );

ContainerBlockView _container(String id, String type,
        [ReadonlyAttrs attrs = const {}]) =>
    ContainerBlockView(
      id: BlockId(id),
      type: type,
      attrs: Map<String, dynamic>.unmodifiable(attrs),
      computedStyle: initialComputedStyle,
    );

ElementBox _el(RenderNode n) => n as ElementBox;

ElementBox _child(String key) => createElementBox(key, const Style(), const []);

class _Container extends ContainerComponentDefinition {
  @override
  final String type;
  final String key;
  _Container(this.type, [this.key = 'x']);
  @override
  RenderNode render(ContainerBlockView view, RenderContext context,
          List<RenderNode> childRenderNodes) =>
      createElementBox(key, const Style(), childRenderNodes);
}

class _Leaf extends LeafComponentDefinition {
  @override
  final String type;
  @override
  final String leafShape;
  final String key;
  _Leaf(this.type, this.leafShape, [this.key = 'x']);
  @override
  String? get splitFollowOnType => null;
  @override
  RenderNode render(LeafBlockView view, RenderContext context,
          List<RenderNode> inlineRenderNodes) =>
      createElementBox(key, const Style(), inlineRenderNodes);
}

final ComputedStyle _rtl =
    composeComputed(const Style(direction: Direction.rtl), null);
final ComputedStyle _ltr =
    composeComputed(const Style(direction: Direction.ltr), null);

void main() {
  group('component-definition (new union)', () {
    test('ContainerComponentDefinition is well-formed', () {
      final def = _Container('document', 'doc');
      expect(def.type, 'document');
      expect(def.kind, 'container');
    });

    test('LeafComponentDefinition is well-formed', () {
      final def = _Leaf('paragraph', 'inline-bearing', 'p');
      expect(def.type, 'paragraph');
      expect(def.kind, 'leaf');
      expect(def.leafShape, 'inline-bearing');
    });

    test('LeafComponentDefinition supports atomic leafShape', () {
      expect(_Leaf('image', 'atomic').leafShape, 'atomic');
    });

    test('ComponentDefinition is a discriminated union', () {
      final defs = <ComponentDefinition>[
        _Container('document'),
        _Leaf('paragraph', 'inline-bearing'),
      ];
      expect(defs, hasLength(2));
      expect(defs.map((d) => d.kind).toList(), ['container', 'leaf']);
    });
  });

  group('component-registry (new)', () {
    test('createComponentRegistry returns an empty registry', () {
      final reg = createComponentRegistry();
      expect(reg.has('paragraph'), isFalse);
      expect(reg.get('paragraph'), isNull);
    });

    test('register adds a definition; get returns it', () {
      final reg = createComponentRegistry();
      final def = _Leaf('paragraph', 'inline-bearing', 'p');
      reg.register(def);
      expect(reg.has('paragraph'), isTrue);
      expect(reg.get('paragraph'), same(def));
    });

    test('register replaces an existing definition with the same type', () {
      final reg = createComponentRegistry();
      final a = _Leaf('p', 'inline-bearing', 'a');
      final b = _Leaf('p', 'inline-bearing', 'b');
      reg.register(a);
      reg.register(b);
      expect(reg.get('p'), same(b));
    });

    test('createDefaultComponentRegistry registers the built-in components',
        () {
      final reg = createDefaultComponentRegistry();
      for (final t in [
        'document',
        'table',
        'table-row',
        'table-cell',
        'paragraph',
        'heading',
        'list-item',
        'image',
        'horizontal-line',
      ]) {
        expect(reg.has(t), isTrue, reason: t);
      }
    });

    test(
        'createDefaultComponentRegistry does NOT register text or span '
        '(master spec invariant)', () {
      final reg = createDefaultComponentRegistry();
      expect(reg.has('text'), isFalse);
      expect(reg.has('span'), isFalse);
    });

    test('registered definitions have the correct kind discriminant', () {
      final reg = createDefaultComponentRegistry();
      for (final t in ['document', 'table', 'table-row', 'table-cell']) {
        expect(reg.get(t)?.kind, 'container', reason: t);
      }
      for (final t in [
        'paragraph',
        'heading',
        'list-item',
        'image',
        'horizontal-line'
      ]) {
        expect(reg.get(t)?.kind, 'leaf', reason: t);
      }
    });
  });

  group('component-registry — BlockKindResolver (getBlockKind)', () {
    test('returns null for unregistered types', () {
      final reg = createComponentRegistry();
      expect(reg.getBlockKind('paragraph'), isNull);
      expect(reg.getBlockKind('nope'), isNull);
    });

    test("returns 'container' for container components", () {
      final reg = createDefaultComponentRegistry();
      for (final t in ['document', 'table', 'table-row', 'table-cell']) {
        expect(reg.getBlockKind(t), Kind.container, reason: t);
      }
    });

    test("returns 'inline-bearing-leaf' for inline-bearing leaf components",
        () {
      final reg = createDefaultComponentRegistry();
      for (final t in ['paragraph', 'heading', 'list-item']) {
        expect(reg.getBlockKind(t), Kind.inlineBearingLeaf, reason: t);
      }
    });

    test("returns 'atomic-leaf' for atomic leaf components", () {
      final reg = createDefaultComponentRegistry();
      expect(reg.getBlockKind('image'), Kind.atomicLeaf);
      expect(reg.getBlockKind('horizontal-line'), Kind.atomicLeaf);
    });

    test('derives the kind from a newly-registered third-party component', () {
      final reg = createComponentRegistry()
        ..register(_Leaf('callout', 'inline-bearing'))
        ..register(_Leaf('divider', 'atomic'))
        ..register(_Container('section'));
      expect(reg.getBlockKind('callout'), Kind.inlineBearingLeaf);
      expect(reg.getBlockKind('divider'), Kind.atomicLeaf);
      expect(reg.getBlockKind('section'), Kind.container);
    });
  });

  group('documentComponent (new)', () {
    test("has type 'document' and kind 'container'", () {
      expect(documentComponent.type, 'document');
      expect(documentComponent.kind, 'container');
    });

    test('renders an ElementBox with display: block at the root', () {
      final view = _container('doc', 'document');
      final el = _el(documentComponent.render(view, _StubCtx(), const []));
      expect(el.key, 'doc');
      expect(el.style.display, Display.block);
      expect(el.style.whiteSpace, WhiteSpace.breakSpaces);
      expect(el.style.overflowWrap, OverflowWrap.breakWord);
    });

    test('passes childRenderNodes through unchanged', () {
      final child = _child('p1');
      final el = _el(documentComponent
          .render(_container('doc', 'document'), _StubCtx(), [child]));
      expect(el.children, hasLength(1));
      expect(el.children[0], same(child));
    });
  });

  group('headingComponent (new)', () {
    ElementBox render(ReadonlyAttrs attrs) => _el(headingComponent
        .render(_leaf('h1', 'heading', attrs), _StubCtx(), const []));

    test("has type 'heading' and kind 'leaf'", () {
      expect(headingComponent.type, 'heading');
      expect(headingComponent.kind, 'leaf');
    });

    test(
        'renders an ElementBox with bold font weight and level-derived font '
        'size', () {
      final el = render(const {'level': 1});
      expect(el.style.display, Display.block);
      expect(el.style.fontWeight, FontWeight.bold);
      expect(el.style.fontSize, Length.px(headingFontSizes[1]!));
    });

    test('falls back to level 1 size when attrs.level is missing', () {
      expect(render(const {}).style.fontSize, Length.px(headingFontSizes[1]!));
    });

    test('stamps headingLevel metadata from attrs.level (P-1)', () {
      expect(render(const {'level': 3}).metadata?.headingLevel, 3);
    });

    test('defaults headingLevel to 1 when attrs.level is missing (P-1)', () {
      expect(render(const {}).metadata?.headingLevel, 1);
    });

    test('forwards a valid textAlign attr onto the ElementBox style', () {
      expect(render(const {'level': 1, 'textAlign': 'end'}).style.textAlign,
          TextAlign.end);
    });

    test('does NOT forward an invalid textAlign attr', () {
      expect(render(const {'level': 1, 'textAlign': 'bogus'}).style.textAlign,
          isNull);
    });

    test('does NOT set textAlign when the attr is absent', () {
      expect(render(const {'level': 1}).style.textAlign, isNull);
    });
  });

  group('horizontalLineComponent (new)', () {
    test("has type 'horizontal-line' and kind 'leaf'", () {
      expect(horizontalLineComponent.type, 'horizontal-line');
      expect(horizontalLineComponent.kind, 'leaf');
    });

    test(
        'renders block-level ElementBox with fixed blockSize and '
        'horizontalLine metadata', () {
      final el = _el(horizontalLineComponent
          .render(_leaf('hr1', 'horizontal-line'), _StubCtx(), const []));
      expect(el.style.display, Display.block);
      expect(el.style.blockSize, const Length.px(16));
      expect(el.metadata?.horizontalLine, isTrue);
      expect(el.metadata?.image, isNull);
      expect(el.children, isEmpty);
    });
  });

  group('imageComponent (new)', () {
    ElementBox render(ReadonlyAttrs attrs,
            [ComputedStyle? cs, List<RenderNode> inline = const []]) =>
        _el(imageComponent.render(
            _leaf('img1', 'image', attrs, cs), _StubCtx(), inline));

    test("has type 'image' and kind 'leaf'", () {
      expect(imageComponent.type, 'image');
      expect(imageComponent.kind, 'leaf');
    });

    test('renders block-level ElementBox with intrinsic sizing from attrs', () {
      final el = render(const {'src': '/a.png', 'width': 300, 'height': 200});
      expect(el.style.display, Display.block);
      expect(el.style.inlineSize, 300);
      expect(el.style.blockSize, 200);
      expect(el.children, isEmpty);
    });

    test('attaches image metadata', () {
      final img = render(const {'src': '/a.png', 'width': 300, 'height': 200})
          .metadata!
          .image!;
      expect(
          [img.src, img.width, img.height, img.alt], ['/a.png', 300, 200, '']);
    });

    test('threads alt onto image metadata (P-3)', () {
      expect(
          render(const {
            'src': '/a.png',
            'width': 10,
            'height': 10,
            'alt': 'a cat'
          }).metadata?.image?.alt,
          'a cat');
    });

    test('defaults alt to empty string when absent (P-3)', () {
      expect(
          render(const {'src': '/a.png', 'width': 10, 'height': 10})
              .metadata
              ?.image
              ?.alt,
          '');
    });

    test('ignores any inlineRenderNodes the renderer might pass', () {
      final el = render(const {'src': '/a.png', 'width': 1, 'height': 1}, null,
          [createTextBox('x', const Style(), 'ignored')]);
      expect(el.children, isEmpty);
    });

    test(
        "falls back to 'auto' inlineSize/blockSize when width/height attrs "
        'are missing', () {
      final el = render(const {'src': '/a.png'});
      expect(el.style.inlineSize, 'auto');
      expect(el.style.blockSize, 'auto');
    });

    test('preserves explicit numeric width/height attrs', () {
      final el = render(const {'src': '/a.png', 'width': 120, 'height': 80});
      expect(el.style.inlineSize, 120);
      expect(el.style.blockSize, 80);
    });

    test('falls back to 0 when attr is present but non-numeric', () {
      // Divergence: Dart maps cannot distinguish `height: null` from absent,
      // so only the present-garbage `width` exercises the 0 fallback.
      final el = render(const {'src': '/a.png', 'width': 'garbage'});
      expect(el.style.inlineSize, 0);
    });

    test("synthesizes float:inline-start for wrap:'left' in an LTR context",
        () {
      final el = render(
          const {'src': '/a.png', 'width': 100, 'height': 50, 'wrap': 'left'},
          _ltr);
      expect(el.style.float, Float.inlineStart);
      expect(el.style.display, Display.block);
    });

    test(
        "synthesizes float:inline-end for wrap:'left' in an RTL context "
        '(stays physically left)', () {
      final el = render(
          const {'src': '/a.png', 'width': 100, 'height': 50, 'wrap': 'left'},
          _rtl);
      expect(el.style.float, Float.inlineEnd);
    });

    test(
        "leaves float unset for wrap:'break' / missing wrap (unchanged block "
        'default)', () {
      final el =
          render(const {'src': '/a.png', 'width': 100, 'height': 50}, _ltr);
      expect(el.style.float, isNull);
      expect(el.style.display, Display.block);
    });
  });

  group('langFromAttrs', () {
    test('returns a non-empty string verbatim (no BCP-47 normalization)', () {
      expect(langFromAttrs('en-US'), 'en-US');
      expect(langFromAttrs('de'), 'de');
      expect(langFromAttrs('ZH-hans-CN'), 'ZH-hans-CN');
    });
    test(
        'returns undefined for an empty string (so the cascade inherits, '
        'not clobbers)', () {
      expect(langFromAttrs(''), isNull);
    });
    test('returns undefined for non-string values', () {
      expect(langFromAttrs(null), isNull);
      expect(langFromAttrs(42), isNull);
      expect(langFromAttrs({'tag': 'en'}), isNull);
    });
  });

  group('imageWrapFloat', () {
    test('maps wrap-left to physical-left in LTR (inline-start)', () {
      expect(imageWrapFloat('left', Direction.ltr), Float.inlineStart);
    });
    test('maps wrap-left to physical-left in RTL (inline-end)', () {
      expect(imageWrapFloat('left', Direction.rtl), Float.inlineEnd);
    });
    test(
        'maps wrap-right to physical-right in LTR (inline-end) and RTL '
        '(inline-start)', () {
      expect(imageWrapFloat('right', Direction.ltr), Float.inlineEnd);
      expect(imageWrapFloat('right', Direction.rtl), Float.inlineStart);
    });
    test('maps break (and any unknown) to undefined → no float', () {
      expect(imageWrapFloat('break', Direction.ltr), isNull);
      expect(imageWrapFloat(null, Direction.ltr), isNull);
      expect(imageWrapFloat('bogus', Direction.ltr), isNull);
    });
  });

  group('listItemComponent (flat Google-Docs model)', () {
    ElementBox render(ReadonlyAttrs attrs,
            [CounterValue? counter, List<RenderNode> inline = const []]) =>
        _el(listItemComponent.render(
            _leaf('li1', 'list-item', attrs), _StubCtx(counter), inline));
    double padding(ElementBox el) =>
        (el.style.paddingInlineStart as PxLength).value;

    test("has type 'list-item' and kind 'leaf'", () {
      expect(listItemComponent.type, 'list-item');
      expect(listItemComponent.kind, 'leaf');
    });

    test('renders display: list-item', () {
      expect(render(const {}).style.display, Display.listItem);
    });

    test('passes inline render nodes through', () {
      final child = _child('t1');
      expect(render(const {}, null, [child]).children, [child]);
    });

    test('forwards a valid textAlign attr onto the ElementBox style', () {
      expect(render(const {'textAlign': 'justify'}).style.textAlign,
          TextAlign.justify);
    });

    test('does NOT forward an invalid textAlign attr', () {
      expect(render(const {'textAlign': 'bogus'}).style.textAlign, isNull);
    });

    test('does NOT set textAlign when the attr is absent', () {
      expect(render(const {}).style.textAlign, isNull);
    });

    test('derives a larger paddingInlineStart for a deeper listLevel', () {
      final box0 = render(const {'listId': 'L1', 'listLevel': 0});
      final box2 = render(const {'listId': 'L1', 'listLevel': 2});
      expect(padding(box2), greaterThan(padding(box0)));
    });

    test(
        'sets a non-zero structural paddingInlineStart (the marker gutter / '
        'list indent)', () {
      expect(padding(render(const {'listId': 'L1', 'listLevel': 0})),
          greaterThan(0));
    });

    test('the structural padding is always present, even for a bare list-item',
        () {
      expect(padding(render(const {})), greaterThan(0));
    });

    test("emits '<n>.' as the markerText for a numbered (decimal) counter", () {
      final el = render(const {'listId': 'L1', 'listLevel': 0},
          const CounterValue(value: 3, formatted: '3'));
      expect(el.style.display, Display.listItem);
      expect(el.style.markerText, '3.');
    });

    test('emits the disc bullet glyph as-is (no dot) for a bullet counter', () {
      expect(
          render(const {'listId': 'L1', 'listLevel': 0},
                  const CounterValue(value: 1, formatted: '•'))
              .style
              .markerText,
          '•');
    });

    test('emits the circle bullet glyph as-is (no dot)', () {
      expect(
          render(const {'listId': 'L1', 'listLevel': 1},
                  const CounterValue(value: 1, formatted: '○'))
              .style
              .markerText,
          '○');
    });

    test('emits the square bullet glyph as-is (no dot)', () {
      expect(
          render(const {'listId': 'L1', 'listLevel': 2},
                  const CounterValue(value: 1, formatted: '▪'))
              .style
              .markerText,
          '▪');
    });

    test(
        'emits no markerText when counterValue is absent (pre-wiring / not '
        'numbered)', () {
      expect(render(const {'listId': 'L1', 'listLevel': 0}).style.markerText,
          isNull);
    });

    // "emits no markerText when ctx has no counterValue method at all": the
    // Dart RenderContext interface always has counterValue — the absent
    // method case collapses into the null-counter case above.

    test('stamps list metadata (level/listId/ordered) for a bullet item (P-5)',
        () {
      final list = render(const {'listId': 'L1', 'listLevel': 0},
              const CounterValue(value: 1, formatted: '•'))
          .metadata!
          .list!;
      expect([list.level, list.listId, list.ordered], [0, 'L1', false]);
    });

    test('stamps ordered:true (no numeric ordinal) for a numbered item (P-5)',
        () {
      final list = render(const {'listId': 'L2', 'listLevel': 2},
              const CounterValue(value: 3, formatted: '3'))
          .metadata!
          .list!;
      expect([list.level, list.listId, list.ordered], [2, 'L2', true]);
    });

    test('omits list metadata when the marker is unresolved (P-5)', () {
      expect(render(const {'listId': 'L3', 'listLevel': 0}).metadata?.list,
          isNull);
    });

    group('#418 deliberate list-item vs paragraph spacing', () {
      ElementBox para() => _el(paragraphComponent
          .render(_leaf('p1', 'paragraph'), _StubCtx(), const []));

      test(
          'list-item has NO default block margins; paragraph defaults '
          'marginBlockEnd 0.5em', () {
        final li = render(const {});
        expect(li.style.marginBlockStart, isNull);
        expect(li.style.marginBlockEnd, isNull);
        expect(
            para().style.marginBlockEnd, LengthOrAuto.length(Length.em(0.5)));
      });

      test(
          'WITHIN-item line spacing is the SAME as a paragraph (lineHeight '
          'not reduced)', () {
        expect(render(const {}).style.lineHeight, isNull);
        expect(para().style.lineHeight, isNull);
      });
    });

    test(
        'forwards a user marginInlineStart indent ON TOP OF the structural '
        'padding', () {
      final el = render(
          const {'listId': 'L1', 'listLevel': 0, 'marginInlineStart': 48});
      expect(el.style.marginInlineStart, LengthOrAuto.length(Length.px(48)));
      expect(padding(el), greaterThan(0));
    });

    test('forwards writingMode / lineHeight / paragraph-spacing attrs', () {
      final el = render(const {
        'writingMode': 'vertical-rl',
        'lineHeight': 1.5,
        'marginBlockStart': 12,
        'marginBlockEnd': 0,
      });
      expect(el.style.writingMode, WritingMode.verticalRl);
      expect(el.style.lineHeight, 1.5);
      expect(el.style.marginBlockStart, LengthOrAuto.length(Length.px(12)));
      expect(el.style.marginBlockEnd, LengthOrAuto.length(Length.px(0)));
    });
  });

  group('paragraphComponent (new)', () {
    ElementBox render(ReadonlyAttrs attrs,
            [List<RenderNode> inline = const []]) =>
        _el(paragraphComponent.render(
            _leaf('p1', 'paragraph', attrs), _StubCtx(), inline));

    test("has type 'paragraph' and kind 'leaf'", () {
      expect(paragraphComponent.type, 'paragraph');
      expect(paragraphComponent.kind, 'leaf');
    });

    test('renders an ElementBox with display: block and marginBlockEnd default',
        () {
      final el = render(const {});
      expect(el.key, 'p1');
      expect(el.style.display, Display.block);
      expect(el.style.marginBlockEnd, LengthOrAuto.length(Length.em(0.5)));
    });

    test('passes inlineRenderNodes through as children', () {
      final el = render(
          const {}, [createTextBox('p1/inline/0', const Style(), 'hello')]);
      expect(el.children, hasLength(1));
      expect((el.children[0] as TextBox).text, 'hello');
    });

    test('forwards a valid textAlign attr onto the ElementBox style', () {
      expect(render(const {'textAlign': 'center'}).style.textAlign,
          TextAlign.center);
    });

    for (final (value, expected) in [
      ('start', TextAlign.start),
      ('end', TextAlign.end),
      ('center', TextAlign.center),
      ('justify', TextAlign.justify),
    ]) {
      test('round-trips the $value keyword', () {
        expect(render({'textAlign': value}).style.textAlign, expected);
      });
    }

    test('does NOT forward an invalid textAlign attr', () {
      expect(render(const {'textAlign': 'bogus'}).style.textAlign, isNull);
    });

    test('does NOT set textAlign when the attr is absent', () {
      expect(render(const {}).style.textAlign, isNull);
    });
  });

  group('sectionComponent', () {
    ElementBox render([ReadonlyAttrs attrs = const {}]) => _el(sectionComponent
        .render(_container('sec1', 'section', attrs), _StubCtx(), const []));

    test('is registered as a container kind', () {
      expect(createDefaultComponentRegistry().getBlockKind('section'),
          Kind.container);
    });

    test('renders an ElementBox with display: contents keyed by the view id',
        () {
      final el = render();
      expect(el.style.display, Display.contents);
      expect(el.key, 'sec1');
      expect(el.children, isEmpty);
    });

    test(
        "stamps the { blockType: 'section' } metadata marker so "
        'buildSectionPlan can identify it', () {
      expect(render().metadata?.blockType, 'section');
    });

    test(
        'round-trips page-geometry attrs into metadata so the layout '
        'pre-pass can read them', () {
      final m = render(const {
        'pageInlineSize': 700,
        'pageBlockSize': 900,
        'pageGap': 40,
        'pageMargins': {
          'blockStart': 50,
          'blockEnd': 50,
          'inlineStart': 80,
          'inlineEnd': 80
        },
        'columnCount': 3,
        'columnGap': 24,
        'columnRule': {'width': 1, 'style': 'solid', 'color': '#ff0000'},
      }).metadata!;
      expect(m.pageInlineSize, 700);
      expect(m.pageBlockSize, 900);
      expect(m.pageGap, 40);
      expect(m.pageMargins, {
        'blockStart': 50,
        'blockEnd': 50,
        'inlineStart': 80,
        'inlineEnd': 80
      });
      expect(m.columnCount, 3);
      expect(m.columnGap, 24);
      expect(m.columnRule, {'width': 1, 'style': 'solid', 'color': '#ff0000'});
      expect(m.blockType, 'section');
    });

    test(
        'leaves geometry metadata keys undefined when the section has no '
        'overrides (transparency preserved)', () {
      final el = render();
      expect(el.style.display, Display.contents);
      final m = el.metadata!;
      expect(m.pageInlineSize, isNull);
      expect(m.pageBlockSize, isNull);
      expect(m.pageGap, isNull);
      expect(m.pageMargins, isNull);
      expect(m.columnCount, isNull);
      expect(m.columnGap, isNull);
      expect(m.columnRule, isNull);
    });
  });

  group('tableCellComponent (new)', () {
    ElementBox render([ReadonlyAttrs attrs = const {}]) =>
        _el(tableCellComponent.render(
            _container('td1', 'table-cell', attrs), _StubCtx(), const []));

    test("has type 'table-cell' and kind 'container'", () {
      expect(tableCellComponent.type, 'table-cell');
      expect(tableCellComponent.kind, 'container');
    });

    test('renders display: table-cell with hardcoded 1px solid #dadce0 borders',
        () {
      final el = render();
      expect(el.style.display, Display.tableCell);
      expect(el.style.borderBlockStartWidth, 1);
      expect(el.style.borderInlineEndWidth, 1);
      expect(el.style.borderBlockStartStyle, BorderStyle.solid);
      expect(el.style.borderBlockEndColor, '#dadce0');
    });

    test('applies hardcoded 4/8 px padding', () {
      final el = render();
      expect(el.style.paddingBlockStart, const Length.px(4));
      expect(el.style.paddingBlockEnd, const Length.px(4));
      expect(el.style.paddingInlineStart, const Length.px(8));
      expect(el.style.paddingInlineEnd, const Length.px(8));
    });

    test('stamps rowSpan/colSpan from attrs into metadata (#P8.S1)', () {
      final el = render(const {'rowSpan': 2, 'colSpan': 3});
      expect(el.metadata?.rowSpan, 2);
      expect(el.metadata?.colSpan, 3);
    });

    test('drops a non-integer span and the absent/invalid dimension', () {
      expect(render(const {'rowSpan': 2.9, 'colSpan': 0}).metadata, isNull);
    });

    test('drops negative + non-number spans (open-schema attrs)', () {
      expect(render(const {'rowSpan': -1, 'colSpan': '3'}).metadata, isNull);
    });

    test('carries NO metadata for a plain 1×1 cell (byte-identical to pre-P8)',
        () {
      expect(render().metadata, isNull);
    });

    test(
        'treats an explicit rowSpan:1/colSpan:1 (identity) as 1×1 — no '
        'metadata stamped', () {
      expect(render(const {'rowSpan': 1, 'colSpan': 1}).metadata, isNull);
    });
  });

  group('table-of-contents attrs validators', () {
    test('levels: valid array passes; invalid → all levels 1..6', () {
      expect(tocLevelsFromAttrs([1, 2, 3]), [1, 2, 3]);
      expect(tocLevelsFromAttrs('nope'), [1, 2, 3, 4, 5, 6]);
      expect(tocLevelsFromAttrs([0, 7, 2]), [2]);
      expect(tocLevelsFromAttrs([1.5, 2, 3]), [2, 3]);
    });
    test("leader: 'dot'|'dash'|'line'|'none' pass; else 'dot'", () {
      expect(tocLeaderFromAttrs('dash'), LeaderStyle.dash);
      expect(tocLeaderFromAttrs('bogus'), LeaderStyle.dot);
    });
    test('showPageNumbers: boolean passes; else true', () {
      expect(tocShowPageNumbersFromAttrs(false), isFalse);
      expect(tocShowPageNumbersFromAttrs(null), isTrue);
    });
    test('indentStep: positive number → that number; else default 18', () {
      expect(tocIndentStepFromAttrs(24), 24);
      expect(tocIndentStepFromAttrs(-5), 18);
      expect(tocIndentStepFromAttrs(0), 18);
      expect(tocIndentStepFromAttrs(double.infinity), 18);
    });
    test('DEFAULT_TOC_ATTRS is the all-levels / dot / show / 18px default', () {
      expect(defaultTocAttrs.levels, [1, 2, 3, 4, 5, 6]);
      expect(defaultTocAttrs.leader, LeaderStyle.dot);
      expect(defaultTocAttrs.showPageNumbers, isTrue);
      expect(defaultTocAttrs.indentStep, 18);
    });
  });

  group('tableOfContentsComponent', () {
    test("is an atomic leaf typed 'table-of-contents'", () {
      expect(tableOfContentsComponent.type, 'table-of-contents');
      expect(tableOfContentsComponent.kind, 'leaf');
      expect(tableOfContentsComponent.leafShape, 'atomic');
    });

    test(
        'renders a block-level placeholder ElementBox tagged with '
        'tableOfContents metadata', () {
      final el = _el(tableOfContentsComponent
          .render(_leaf('toc1', 'table-of-contents'), _StubCtx(), const []));
      expect(el.style.display, Display.block);
      expect(el.style.blockSize, const Length.px(0));
      expect(el.metadata?.tableOfContents, isTrue);
      expect(el.children, isEmpty);
    });

    test('is registered in the default component registry', () {
      final reg = createDefaultComponentRegistry();
      expect(reg.get('table-of-contents'), same(tableOfContentsComponent));
      expect(reg.getBlockKind('table-of-contents'), Kind.atomicLeaf);
    });
  });

  group('tableRowComponent (new)', () {
    test("has type 'table-row' and kind 'container'", () {
      expect(tableRowComponent.type, 'table-row');
      expect(tableRowComponent.kind, 'container');
    });

    test('renders display: table-row', () {
      expect(
          _el(tableRowComponent
                  .render(_container('tr1', 'table-row'), _StubCtx(), const []))
              .style
              .display,
          Display.tableRow);
    });

    test('passes children through', () {
      final child = _child('td1');
      expect(
          _el(tableRowComponent.render(
              _container('tr1', 'table-row'), _StubCtx(), [child])).children,
          [child]);
    });
  });

  group('tableComponent (new)', () {
    ElementBox render(ReadonlyAttrs attrs) => _el(tableComponent
        .render(_container('t1', 'table', attrs), _StubCtx(), const []));

    test("has type 'table' and kind 'container'", () {
      expect(tableComponent.type, 'table');
      expect(tableComponent.kind, 'container');
    });

    test('renders display: table', () {
      expect(render(const {}).style.display, Display.table);
    });

    test('passes columnWidths attr into metadata when present', () {
      final m = render(const {
        'columnWidths': [0.5, 0.3, 0.2]
      }).metadata!;
      expect(m.columnWidths, [0.5, 0.3, 0.2]);
      expect(m.headerRowCount, isNull);
    });

    test('omits metadata when columnWidths is absent', () {
      expect(render(const {}).metadata, isNull);
    });

    test('passes headerRowCount attr into metadata when a non-negative integer',
        () {
      final m = render(const {'headerRowCount': 2}).metadata!;
      expect(m.headerRowCount, 2);
      expect(m.columnWidths, isNull);
    });

    for (final bad in <Object?>[
      -1,
      1.5,
      'x',
      null,
      true,
      double.nan,
      double.infinity
    ]) {
      test('omits headerRowCount from metadata when invalid ($bad)', () {
        expect(render({'headerRowCount': bad}).metadata, isNull);
      });
    }

    test('stamps BOTH columnWidths and headerRowCount when both present', () {
      final m = render(const {
        'columnWidths': [0.5, 0.5],
        'headerRowCount': 1
      }).metadata!;
      expect(m.columnWidths, [0.5, 0.5]);
      expect(m.headerRowCount, 1);
    });

    test('still stamps columnWidths when headerRowCount is absent', () {
      final m = render(const {
        'columnWidths': [1]
      }).metadata!;
      expect(m.columnWidths, [1]);
      expect(m.headerRowCount, isNull);
    });
  });

  group('templateBodyComponent', () {
    test(
        'renders a block with the Google-Docs body defaults (break-spaces + '
        'break-word)', () {
      final el = _el(templateBodyComponent
          .render(_container('tb-0', 'template-body'), _StubCtx(), const []));
      expect(el.key, 'tb-0');
      expect(el.style.display, Display.block);
      expect(el.style.whiteSpace, WhiteSpace.breakSpaces);
      expect(el.style.overflowWrap, OverflowWrap.breakWord);
    });

    test('passes child render nodes through unchanged', () {
      final child = _child('p1');
      final el = _el(templateBodyComponent
          .render(_container('tb-0', 'template-body'), _StubCtx(), [child]));
      expect(el.children, hasLength(1));
      expect(el.children[0], same(child));
    });
  });
}
