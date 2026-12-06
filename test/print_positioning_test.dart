// Parity port of the TS positioning suites:
//   packages/core/src/layout/mat2d.test.ts (transform builders)
//   packages/core/src/cascade/cascade-pass.test.ts (transform equality)
//   packages/print/src/layout/layout-context.test.ts (abc plumbing)
//   packages/print/src/layout/layout-box.test.ts (stackingContextRole)
//   packages/print/src/layout/bfc.test.ts (position: relative / absolute)
//
// TS `layoutOf(tree)` = `layoutBlock` under `makeRootContext(…, 600)`; Dart
// lays the cascaded tree out through `layoutBlockTree(inlineSize: 600)`.
import 'dart:math' as math;

import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/cascade/compose.dart' show composeComputed;
import 'package:taleweaver/src/core/layout/mat2d.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/layout/abs_pos_context.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/physicalize_vertical.dart';
import 'package:taleweaver/src/core/print/layout/transform_matrix.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart' show mockShaper;

void _approx(({double x, double y}) a, ({double x, double y}) b,
    [double eps = 1e-9]) {
  expect((a.x - b.x).abs(), lessThan(eps), reason: 'x: ${a.x} vs ${b.x}');
  expect((a.y - b.y).abs(), lessThan(eps), reason: 'y: ${a.y} vs ${b.y}');
}

ComputedStyle _cs(Style s) => composeComputed(s, null);

BlockBox _layoutOf(ElementBox tree, {double inlineSize = 600}) =>
    layoutBlockTree(
      root: cascadePass(tree) as ElementBox,
      shaper: mockShaper,
      inlineSize: inlineSize,
      fallbackStyle: initialComputedStyle,
    );

ElementBox _box(String key, Style style,
        [List<RenderNode> children = const []]) =>
    createElementBox(key, style, children);

LengthValue _px(double v) => LengthValue(Length.px(v));
LengthValue _pct(double v) => LengthValue(Length.percent(v));

LayoutBox _child(BlockBox parent, String key) =>
    parent.children.firstWhere((c) => c.key == key);

void main() {
  // =========================================================================
  // mat2d.test.ts
  // =========================================================================
  group('mat2d.test.ts: Mat2D', () {
    test('identity maps every point to itself', () {
      _approx(applyMatrix(identityMatrix, 3, 7), (x: 3, y: 7));
      _approx(applyMatrix(identityMatrix, -2.5, 0), (x: -2.5, y: 0));
    });

    test('translate shifts a point by (tx, ty)', () {
      final m = translate(10, -4);
      _approx(applyMatrix(m, 0, 0), (x: 10, y: -4));
      _approx(applyMatrix(m, 5, 5), (x: 15, y: 1));
    });

    test('rotate(90°) maps (1,0)→(0,1) in y-down canvas coords', () {
      final m = rotate(math.pi / 2);
      _approx(applyMatrix(m, 1, 0), (x: 0, y: 1));
      _approx(applyMatrix(m, 0, 1), (x: -1, y: 0));
    });

    test('scale multiplies each axis', () {
      _approx(applyMatrix(scale(2, 3), 4, 5), (x: 8, y: 15));
    });

    test('compose applies inner first then outer (matrix-multiply order)', () {
      final m = compose(scale(2, 2), translate(10, 0));
      _approx(applyMatrix(m, 0, 0), (x: 20, y: 0));
      final m2 = compose(translate(10, 0), scale(2, 2));
      _approx(applyMatrix(m2, 0, 0), (x: 10, y: 0));
      _approx(applyMatrix(m2, 5, 5), (x: 20, y: 10));
    });

    test('invert round-trips a non-singular matrix', () {
      final m =
          compose(compose(translate(30, 12), rotate(0.7)), scale(1.5, 2.25));
      final inv = invert(m);
      expect(inv, isNotNull);
      final fwd = applyMatrix(m, 9, -4);
      _approx(applyMatrix(inv!, fwd.x, fwd.y), (x: 9, y: -4));
    });

    test('invert returns null for a singular matrix (scale 0)', () {
      expect(invert(scale(0, 1)), isNull);
      expect(invert(scale(1, 0)), isNull);
      expect(invert(scale(0, 0)), isNull);
    });

    test(
        'fromTransformFns composes about a non-zero origin (rotate about box center)',
        () {
      final origin = resolveTransformOrigin(
          const TransformOrigin(x: Length.percent(50), y: Length.percent(50)),
          0,
          0,
          100,
          100);
      expect(origin, (x: 50.0, y: 50.0));
      final m = fromTransformFns(const [TransformFn.rotate(math.pi / 2)],
          origin.x, origin.y, 100, 100);
      _approx(applyMatrix(m, 50, 50), (x: 50, y: 50));
      _approx(applyMatrix(m, 0, 0), (x: 100, y: 0));
    });

    test('fromTransformFns applies fns in ARRAY order', () {
      final m = fromTransformFns(const [
        TransformFn.translateX(Length.px(40)),
        TransformFn.scale(2, 1),
      ], 0, 0, 100, 100);
      _approx(applyMatrix(m, 10, 0), (x: 60, y: 0));
    });

    test(
        'fromTransformFns translateX(40) with origin shifts a point right by 40',
        () {
      final m = fromTransformFns(
          const [TransformFn.translateX(Length.px(40))], 0, 0, 100, 50);
      _approx(applyMatrix(m, 5, 5), (x: 45, y: 5));
    });

    test(
        'resolveTransformOrigin resolves px directly and offsets by box origin',
        () {
      final o = resolveTransformOrigin(
          const TransformOrigin(x: Length.px(10), y: Length.px(20)),
          100,
          200,
          80,
          80);
      expect(o, (x: 110.0, y: 220.0));
    });

    test("percent translate resolves against the box's own size", () {
      final m = fromTransformFns(const [
        TransformFn.translate(Length.percent(50), Length.percent(100)),
      ], 0, 0, 200, 40);
      _approx(applyMatrix(m, 0, 0), (x: 100, y: 40));
    });

    test('boxTransformMatrix is null for an untransformed style', () {
      expect(boxTransformMatrix(initialComputedStyle, 0, 0, 10, 10), isNull);
      expect(boxTransformMatrix(null, 0, 0, 10, 10), isNull);
    });
  });

  // =========================================================================
  // cascade-pass.test.ts — computedStylesEqual structural comparison
  // =========================================================================
  group('cascade-pass.test.ts: computedStylesEqual structural comparison', () {
    ComputedStyle withOrigin(double x, double y) => _cs(Style(
        transformOrigin:
            TransformOrigin(x: Length.percent(x), y: Length.percent(y))));
    ComputedStyle withTransform(List<TransformFn> t) =>
        _cs(Style(transform: List.of(t)));

    test(
        'treats reference-distinct but structurally-equal transformOrigin as equal',
        () {
      expect(
          computedStylesEqual(withOrigin(25, 75), withOrigin(25, 75)), isTrue);
    });

    test('treats differing transformOrigin as unequal', () {
      expect(
          computedStylesEqual(withOrigin(25, 75), withOrigin(50, 75)), isFalse);
    });

    test(
        'treats reference-distinct but structurally-equal transform arrays as equal',
        () {
      final a = withTransform(
          const [TransformFn.rotate(1.5), TransformFn.scale(2, 3)]);
      final b = withTransform(
          const [TransformFn.rotate(1.5), TransformFn.scale(2, 3)]);
      expect(computedStylesEqual(a, b), isTrue);
      expect(a.hashCode, b.hashCode);
    });

    test(
        'treats transform arrays differing in a struct field or length as unequal',
        () {
      final a = withTransform(const [TransformFn.rotate(1.5)]);
      final b = withTransform(const [TransformFn.rotate(2.0)]);
      final c = withTransform(
          const [TransformFn.rotate(1.5), TransformFn.scale(1, 1)]);
      expect(computedStylesEqual(a, b), isFalse);
      expect(computedStylesEqual(a, c), isFalse);
    });

    test(
        'the default shared-frozen transform/transformOrigin compare equal (reference + structural)',
        () {
      expect(
          computedStylesEqual(_cs(const Style()), _cs(const Style())), isTrue);
    });
  });

  // =========================================================================
  // layout-context.test.ts — absolute containing block (slice 3)
  // =========================================================================
  group('layout-context.test.ts: absolute containing block (slice 3)', () {
    test(
        'establishesAbsoluteContainingBlock: relative/absolute/transform establish; static does not',
        () {
      expect(
          establishesAbsoluteContainingBlock(
              _cs(const Style(position: Position.staticPosition))),
          isFalse);
      expect(
          establishesAbsoluteContainingBlock(
              _cs(const Style(position: Position.relative))),
          isTrue);
      expect(
          establishesAbsoluteContainingBlock(
              _cs(const Style(position: Position.absolute))),
          isTrue);
      expect(
          establishesAbsoluteContainingBlock(_cs(
              const Style(transform: [TransformFn.translateX(Length.px(10))]))),
          isTrue);
    });

    test('the root scope owns the abc at the origin', () {
      final root = AbsoluteContainingBlockScope.root();
      expect(root.owns, isTrue);
      expect(root.originInline, 0);
      expect(root.originBlock, 0);
    });

    test('a positioned child gets a FRESH abc it owns; a static child inherits',
        () {
      final parent = AbsoluteContainingBlockScope.root();
      final staticChild =
          parent.forChild(_cs(const Style(position: Position.staticPosition)));
      expect(identical(staticChild.pending, parent.pending), isTrue);
      expect(staticChild.owns, isFalse);
      final relChild = parent.forChild(
          _cs(const Style(position: Position.relative)),
          childInline: 10,
          childBlock: 50);
      expect(identical(relChild.pending, parent.pending), isFalse);
      expect(relChild.owns, isTrue);
      expect(relChild.originInline, 0);
      expect(relChild.originBlock, 0);
    });

    test('a non-establishing in-flow child accumulates its origin', () {
      final parent = AbsoluteContainingBlockScope.root();
      final child = parent.forChild(
          _cs(const Style(position: Position.staticPosition)),
          childInline: 10,
          childBlock: 50);
      expect(child.originInline, 10);
      expect(child.originBlock, 50);
    });
  });

  // =========================================================================
  // layout-box.test.ts — LayoutBox stackingContextRole (slice 4)
  // =========================================================================
  group('layout-box.test.ts: LayoutBox stackingContextRole (slice 4)', () {
    BlockBox boxWith(Style s) => BlockBox(
        key: 'k',
        inlineOffset: 0,
        blockOffset: 0,
        inlineSize: 100,
        blockSize: 50,
        x: 0,
        y: 0,
        width: 100,
        height: 50,
        writingMode: WritingMode.horizontalTb,
        direction: Direction.ltr,
        computedStyle: _cs(s));

    test('a POSITIONED box with a numeric z-index is a stacking context (self)',
        () {
      expect(
          boxWith(const Style(position: Position.relative, zIndex: 5))
              .stackingContextRole,
          StackingContextRole.self);
    });

    test(
        'a STATIC box with a numeric z-index is NOT a stacking context (z ignored on static)',
        () {
      expect(
          boxWith(const Style(position: Position.staticPosition, zIndex: 5))
              .stackingContextRole,
          isNull);
    });

    test('a POSITIONED box with z-index:auto is NOT a stacking context', () {
      expect(
          boxWith(const Style(position: Position.absolute, zIndex: 'auto'))
              .stackingContextRole,
          isNull);
    });

    test('opacity<1 makes a box a stacking context', () {
      expect(boxWith(const Style(opacity: 0.5)).stackingContextRole,
          StackingContextRole.self);
    });

    test('a non-empty transform makes a box a stacking context', () {
      expect(
          boxWith(const Style(transform: [TransformFn.scale(2, 2)]))
              .stackingContextRole,
          StackingContextRole.self);
    });

    test(
        'a default (unpositioned, opaque, untransformed) box has NO stacking-context role',
        () {
      expect(boxWith(const Style()).stackingContextRole, isNull);
    });

    test('survives translate / rebuild (derived from computedStyle)', () {
      final b = boxWith(const Style(position: Position.relative, zIndex: 3));
      expect(translateLayoutBox(b, 10, 20).stackingContextRole,
          StackingContextRole.self);
      expect(
          rebuildLayoutBoxPhysical(b, x: 1, y: 2, width: 3, height: 4)
              .stackingContextRole,
          StackingContextRole.self);
    });

    test('relativeOffset / absoluteChildren survive translate and rebuild', () {
      final abs = boxWith(const Style());
      final b = BlockBox(
          key: 'r',
          inlineOffset: 0,
          blockOffset: 0,
          inlineSize: 100,
          blockSize: 50,
          x: 0,
          y: 0,
          width: 100,
          height: 50,
          writingMode: WritingMode.horizontalTb,
          direction: Direction.ltr,
          relativeOffset: const RelativeOffset(3, 4),
          absoluteChildren: [abs]);
      final moved = translateLayoutBox(b, 5, 6);
      expect(moved.relativeOffset, const RelativeOffset(3, 4));
      expect(moved.absoluteChildren, [abs]);
      final rebuilt =
          rebuildLayoutBoxPhysical(b, x: 0, y: 0, width: 50, height: 100);
      expect(rebuilt.relativeOffset, const RelativeOffset(3, 4));
      expect(rebuilt.absoluteChildren, [abs]);
    });
  });

  // =========================================================================
  // bfc.test.ts — position: relative offset resolution (slice 2)
  // =========================================================================
  group('bfc.test.ts: layoutBlock — position: relative offset resolution', () {
    LayoutBox relativeChild(Style extra,
        {Style root = const Style(display: Display.block)}) {
      final child = _box('rel', extra);
      return _child(_layoutOf(_box('root', root, [child])), 'rel');
    }

    Style rel({
      LengthOrAuto? inlineStart,
      LengthOrAuto? inlineEnd,
      LengthOrAuto? blockStart,
      LengthOrAuto? blockEnd,
      Direction? direction,
      WritingMode? writingMode,
    }) =>
        Style(
          display: Display.block,
          blockSize: 40,
          position: Position.relative,
          insetInlineStart: inlineStart,
          insetInlineEnd: inlineEnd,
          insetBlockStart: blockStart,
          insetBlockEnd: blockEnd,
          direction: direction,
          writingMode: writingMode,
        );

    test(
        'px inset-inline-start + inset-block-start → physical (dx, dy); geometry unchanged',
        () {
      final box = relativeChild(rel(inlineStart: _px(12), blockStart: _px(7)));
      expect(box.x, 0);
      expect(box.y, 0);
      expect(box.inlineOffset, 0);
      expect(box.blockOffset, 0);
      expect(box.relativeOffset, const RelativeOffset(12, 7));
    });

    test(
        'inset-inline-end / inset-block-end push in the NEGATIVE physical direction',
        () {
      final box = relativeChild(rel(inlineEnd: _px(10), blockEnd: _px(5)));
      expect(box.relativeOffset, const RelativeOffset(-10, -5));
    });

    test(
        'inset-inline-start WINS over inset-inline-end when both are set (CSS)',
        () {
      final box = relativeChild(rel(inlineStart: _px(8), inlineEnd: _px(99)));
      expect(box.relativeOffset, const RelativeOffset(8, 0));
    });

    test('auto insets contribute 0 (no offset → field omitted entirely)', () {
      final box = relativeChild(
          rel(inlineStart: const AutoLength(), blockStart: const AutoLength()));
      expect(box.relativeOffset, isNull);
    });

    test(
        'a non-relative box never carries a relativeOffset even with insets set',
        () {
      final box = relativeChild(Style(
          display: Display.block, blockSize: 40, insetInlineStart: _px(20)));
      expect(box.relativeOffset, isNull);
    });

    test(
        'percent inset-inline-start resolves against the containing-block INLINE size',
        () {
      final box = relativeChild(rel(inlineStart: _pct(25)));
      expect(box.relativeOffset, const RelativeOffset(150, 0));
    });

    test(
        'percent inset-block-start against an INDEFINITE containing block-size resolves to 0 (CSS §5)',
        () {
      final box = relativeChild(rel(blockStart: _pct(50)));
      expect(box.relativeOffset, isNull);
    });

    test(
        'percent inset-block-start against a DEFINITE containing block-size resolves (px)',
        () {
      final box = layoutBlockTree(
        root: cascadePass(_box('rel', rel(blockStart: _pct(30)))) as ElementBox,
        shaper: mockShaper,
        inlineSize: 500,
        fallbackStyle: initialComputedStyle,
        containingBlockSize: 400,
      );
      expect(box.relativeOffset, const RelativeOffset(0, 120));
    });

    test('horizontal-tb RTL mirrors the inline-axis delta onto physical x', () {
      final box = relativeChild(
          rel(
              direction: Direction.rtl,
              inlineStart: _px(15),
              blockStart: _px(9)),
          root: const Style(display: Display.block, direction: Direction.rtl));
      expect(box.relativeOffset, const RelativeOffset(-15, 9));
    });

    test('vertical-lr maps inline→y and block→x', () {
      final box = relativeChild(
          rel(
              writingMode: WritingMode.verticalLr,
              inlineStart: _px(11),
              blockStart: _px(6)),
          root: const Style(
              display: Display.block, writingMode: WritingMode.verticalLr));
      expect(box.relativeOffset, const RelativeOffset(6, 11));
    });

    test(
        'vertical-rl REVERSES the block axis onto physical x (inline→y unchanged)',
        () {
      final box = relativeChild(
          rel(
              writingMode: WritingMode.verticalRl,
              inlineStart: _px(11),
              blockStart: _px(6)),
          root: const Style(
              display: Display.block, writingMode: WritingMode.verticalRl));
      expect(box.relativeOffset, const RelativeOffset(-6, 11));
    });
  });

  // =========================================================================
  // bfc.test.ts — position: absolute (slice 3)
  // =========================================================================
  group('bfc.test.ts: layoutBlock — position: absolute (slice 3)', () {
    Style absStyle({
      Object? inlineSize = 40,
      LengthOrAuto? inlineStart,
      LengthOrAuto? inlineEnd,
      LengthOrAuto? blockStart,
      LengthOrAuto? blockEnd,
      double blockSize = 30,
    }) =>
        Style(
          display: Display.block,
          blockSize: blockSize,
          inlineSize: inlineSize,
          position: Position.absolute,
          insetInlineStart: inlineStart,
          insetInlineEnd: inlineEnd,
          insetBlockStart: blockStart,
          insetBlockEnd: blockEnd,
        );

    BlockBox absUnderRelativeRoot(Style abs,
            [List<ElementBox> siblings = const []]) =>
        _layoutOf(_box('root',
            const Style(display: Display.block, position: Position.relative), [
          ...siblings,
          _box('abs', abs),
        ]));

    ElementBox filler(String key, double h) =>
        _box(key, Style(display: Display.block, blockSize: h));

    test(
        'an abs box is REMOVED from flow — in-flow siblings do not advance past it',
        () {
      final out = absUnderRelativeRoot(
          absStyle(inlineStart: _px(10), blockStart: _px(10)),
          [filler('s1', 50), filler('s2', 30)]);
      expect(out.children.where((c) => c.key == 's1' || c.key == 's2'),
          hasLength(2));
      expect(_child(out, 's2').y, 50);
      expect(out.height, 80);
      expect(out.children.any((c) => c.key == 'abs'), isFalse);
      expect(out.absoluteChildren, isNotNull);
      expect(out.absoluteChildren, hasLength(1));
    });

    test(
        'inset-inline-start + inset-block-start position the box against the abc origin',
        () {
      final abs = absUnderRelativeRoot(
              absStyle(inlineStart: _px(25), blockStart: _px(15)))
          .absoluteChildren!
          .single;
      expect(abs.x, 25);
      expect(abs.y, 15);
      expect(abs.inlineSize, 40);
    });

    test(
        'inset-inline-end anchors the inline-end edge (start = abcInline − end − width)',
        () {
      final abs = absUnderRelativeRoot(absStyle(inlineEnd: _px(30)))
          .absoluteChildren!
          .single;
      expect(abs.x, 530);
    });

    test(
        'auto inline-size with BOTH inline insets set fills the gap (abcInline − start − end)',
        () {
      final abs = absUnderRelativeRoot(absStyle(
              inlineSize: const AutoLength(),
              inlineStart: _px(100),
              inlineEnd: _px(150)))
          .absoluteChildren!
          .single;
      expect(abs.inlineSize, 350);
      expect(abs.x, 100);
    });

    test(
        'static-position fallback: with all insets auto, the box uses its in-flow static position',
        () {
      final abs = absUnderRelativeRoot(absStyle(), [filler('s1', 50)])
          .absoluteChildren!
          .single;
      expect(abs.x, 0);
      expect(abs.y, 50);
    });

    test(
        'the abc is the NEAREST positioned ancestor, not a static intermediate parent',
        () {
      final abs = _box('abs',
          absStyle(blockSize: 20, blockStart: _px(0), inlineStart: _px(5)));
      final mid = _box('mid', const Style(display: Display.block), [abs]);
      final out = _layoutOf(_box(
          'root',
          const Style(display: Display.block, position: Position.relative),
          [filler('filler', 70), mid]));
      expect(out.absoluteChildren, hasLength(1));
      final absBox = out.absoluteChildren!.single;
      expect(absBox.y, 0);
      expect(absBox.x, 5);
      expect(_child(out, 'mid').absoluteChildren, isNull);
    });

    test('abc = ROOT when there is no positioned ancestor (static root)', () {
      final out = _layoutOf(_box('root', const Style(display: Display.block), [
        _box('abs',
            absStyle(blockSize: 20, inlineStart: _px(12), blockStart: _px(8))),
      ]));
      expect(out.absoluteChildren, hasLength(1));
      final absBox = out.absoluteChildren!.single;
      expect(absBox.x, 12);
      expect(absBox.y, 8);
    });

    test(
        'indefinite abc block-size → a block-PERCENT inset resolves as auto (falls back to static)',
        () {
      final abs = absUnderRelativeRoot(
              absStyle(blockStart: _pct(50), inlineStart: _px(7)))
          .absoluteChildren!
          .single;
      expect(abs.y, 0);
      expect(abs.x, 7);
    });

    test('a transformed ancestor (no position) establishes the abc', () {
      final abs = _box('abs',
          absStyle(blockSize: 20, blockStart: _px(0), inlineStart: _px(5)));
      final mid = _box(
          'mid',
          const Style(
              display: Display.block,
              transform: [TransformFn.translateX(Length.px(10))]),
          [abs]);
      final out = _layoutOf(_box('root', const Style(display: Display.block),
          [filler('filler', 60), mid]));
      final midBox = _child(out, 'mid');
      expect(midBox.absoluteChildren, hasLength(1));
      expect(out.absoluteChildren, isNull);
      final absBox = midBox.absoluteChildren!.single;
      expect(absBox.y, 0);
      expect(absBox.x, 5);
    });

    test(
        'inset-block-end anchors the block-end edge against a definite-block-size abc',
        () {
      final out = _layoutOf(_box(
          'root',
          const Style(
              display: Display.block,
              position: Position.relative,
              blockSize: 200),
          [
            filler('filler', 200),
            _box('abs', absStyle(blockEnd: _px(20), inlineStart: _px(0))),
          ]));
      expect(out.absoluteChildren!.single.y, 150);
    });

    test('percent inset-inline-start resolves against abc.inlineSize', () {
      final abs = absUnderRelativeRoot(absStyle(inlineStart: _pct(50)))
          .absoluteChildren!
          .single;
      expect(abs.x, 300);
    });

    test(
        'an abs-pos descendant nested in a static in-flow box keeps its static position in the abc frame',
        () {
      // root(relative) > [filler 40, mid(static) > [filler 25, abs(no insets)]]
      // The abs box rises to root; its static block offset is mid's top (40)
      // plus the inner filler (25), expressed in root's frame.
      final mid = _box('mid', const Style(display: Display.block),
          [filler('inner', 25), _box('abs', absStyle())]);
      final out = _layoutOf(_box(
          'root',
          const Style(display: Display.block, position: Position.relative),
          [filler('filler', 40), mid]));
      final absBox = out.absoluteChildren!.single;
      expect(absBox.y, 65);
      expect(absBox.x, 0);
    });
  });

  // =========================================================================
  // physicalize-vertical — abs-pos children map in their abc's frame
  // =========================================================================
  group('physicalize-vertical: absoluteChildren', () {
    test('vertical-rl mirrors an abs child against its abc block-size', () {
      final out = _layoutOf(_box(
          'root',
          const Style(
              display: Display.block,
              position: Position.relative,
              writingMode: WritingMode.verticalRl,
              blockSize: 100),
          [
            _box(
                'abs',
                Style(
                  display: Display.block,
                  position: Position.absolute,
                  writingMode: WritingMode.verticalRl,
                  inlineSize: 40,
                  blockSize: 30,
                  insetInlineStart: _px(5),
                  insetBlockStart: _px(10),
                )),
          ]));
      final phys = physicalizeVertical(out, 100);
      final abs = phys.absoluteChildren!.single;
      // Horizontal projection: (x=5, y=10, w=40, h=30). vertical-rl: the
      // block axis maps to physical x mirrored against the abc block-size
      // (100 − 10 − 30 = 60); the inline axis to physical y (5).
      expect(abs.x, 60);
      expect(abs.y, 5);
      expect(abs.width, 30);
      expect(abs.height, 40);
    });
  });

  // =========================================================================
  // line-flatten — relative / transformed lines keep TS hit-test geometry
  // =========================================================================
  group('line-flatten: relativeOffset is paint-only (TS parity)', () {
    test('a relative paragraph line keeps its pre-offset coordinates', () {
      final out = _layoutOf(_box('doc', const Style(display: Display.block), [
        _box(
            'p',
            Style(
                display: Display.block,
                position: Position.relative,
                insetInlineStart: _px(20)),
            [
              createTextBox('t', const Style(), 'abc'),
            ]),
      ]));
      expect(_child(out, 'p').relativeOffset, const RelativeOffset(20, 0));
      final line = getLineIndex(out).all.single;
      expect(line.absoluteX, 0);
      expect(line.hasTransform, isFalse);
    });
  });
}
