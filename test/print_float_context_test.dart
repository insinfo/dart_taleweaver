// Port of `packages/print/src/layout/float-context.test.ts` (TS
// `createFloatEnvironment` → Dart `FloatContext`), plus the Dart
// `LineExclusions` seam the IFC wraps against.
import 'package:taleweaver/src/core/print/layout/float_context.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

FloatPlacement _place(FloatContext env, FloatSide side, double requested,
        double inlineSize, double blockSize, double containing) =>
    env.placeFloat(
        side: side,
        requestedBlockOffset: requested,
        inlineSize: inlineSize,
        blockSize: blockSize,
        containingInlineSize: containing);

FloatPlacement _peek(FloatContext env, FloatSide side, double requested,
        double inlineSize, double containing) =>
    env.peekPlaceFloat(
        side: side,
        requestedBlockOffset: requested,
        inlineSize: inlineSize,
        containingInlineSize: containing);

const _start = FloatSide.inlineStart;
const _end = FloatSide.inlineEnd;

void main() {
  group('FloatEnvironment — CSS 9.5.1 placement', () {
    test('first float on inline-start at requested block-offset', () {
      final env = FloatContext();
      expect(_place(env, _start, 0, 80, 50, 200),
          const FloatPlacement(blockOffset: 0, inlineOffset: 0));
    });

    test('first float on inline-end placed against right edge', () {
      final env = FloatContext();
      expect(_place(env, _end, 0, 80, 50, 200),
          const FloatPlacement(blockOffset: 0, inlineOffset: 120));
    });

    test('two same-side floats stack: second pushes below if no fit', () {
      final env = FloatContext();
      _place(env, _start, 0, 200, 50, 200); // fills container
      expect(_place(env, _start, 0, 200, 50, 200),
          const FloatPlacement(blockOffset: 50, inlineOffset: 0));
    });

    test('inline-start and inline-end floats coexist if widths sum < container',
        () {
      final env = FloatContext();
      _place(env, _start, 0, 80, 50, 200);
      expect(_place(env, _end, 0, 80, 50, 200),
          const FloatPlacement(blockOffset: 0, inlineOffset: 120));
    });

    test('clearance returns block-offset past cleared side', () {
      final env = FloatContext();
      _place(env, _start, 0, 80, 100, 200);
      expect(env.clearance(ClearSide.inlineStart, 50), 100);
      expect(env.clearance(ClearSide.inlineEnd, 50), 50);
      expect(env.clearance(ClearSide.both, 50), 100);
    });

    test('availableInlineSizeAt returns side widths at a block-offset', () {
      final env = FloatContext();
      _place(env, _start, 0, 80, 100, 200);
      expect(env.availableInlineSizeAt(50, 200),
          const FloatInsets(inlineStartSize: 80, inlineEndSize: 0));
      expect(env.availableInlineSizeAt(150, 200),
          const FloatInsets(inlineStartSize: 0, inlineEndSize: 0));
    });

    test('lowestFloatBlockEdge returns max block-edge across floats', () {
      final env = FloatContext();
      _place(env, _start, 0, 200, 100, 200); // fills container; ends at 100
      _place(env, _start, 0, 200, 50, 200); // pushed to 100; ends at 150
      expect(env.lowestFloatBlockEdge(), 150);
    });

    test('dirtyBlockOffsetSince returns +Infinity for same instance', () {
      final env = FloatContext();
      expect(env.dirtyBlockOffsetSince(env), double.infinity);
    });

    test('dirtyBlockOffsetSince returns +Infinity for empty equal envs', () {
      expect(FloatContext().dirtyBlockOffsetSince(FloatContext()),
          double.infinity);
    });

    test('dirtyBlockOffsetSince returns lowest differing block-offset', () {
      final a = FloatContext();
      _place(a, _start, 0, 80, 50, 200);
      _place(a, _start, 100, 80, 50, 200);
      final b = FloatContext();
      _place(b, _start, 0, 80, 50, 200);
      // Second float missing from b → diff at block 100.
      expect(a.dirtyBlockOffsetSince(b), 100);
    });

    test('dirtyBlockOffsetSince returns 0 when first float differs', () {
      final a = FloatContext();
      _place(a, _start, 0, 80, 50, 200);
      final b = FloatContext();
      _place(b, _start, 0, 100, 50, 200); // different inline-size
      expect(a.dirtyBlockOffsetSince(b), 0);
    });

    test(
        'seedPlaced injects a pre-placed float verbatim (cumulative frame, no '
        'placement logic)', () {
      final env = FloatContext();
      const f = PlacedFloat(
          side: _start,
          inlineOffset: 0,
          blockOffset: 100,
          inlineSize: 200,
          blockSize: 40);
      env.seedPlaced(f);
      expect(env.placedFloats, [f]);
      final active = env.availableInlineSizeAt(120, 600); // 120 ∈ [100,140)
      expect(active.inlineStartSize, 200);
      // It participates in placement of a subsequent float (push-down below
      // it): 500 > 600-200=400 free → push below 140.
      expect(_place(env, _start, 100, 500, 20, 600).blockOffset, 140);
    });
  });

  group('peekPlaceFloat', () {
    test(
        'returns the same landing offset placeFloat would, WITHOUT mutating '
        'the env', () {
      final env = FloatContext();
      _place(env, _start, 0, 100, 50, 100);
      final peek = _peek(env, _start, 0, 100, 100);
      expect(peek.blockOffset, 50);
      final placed = _place(env, _start, 0, 100, 30, 100);
      expect(placed.blockOffset, 50);
      expect(env.placedFloats, hasLength(2)); // peek added nothing
    });

    test('peek == place for a float that fits at the requested offset', () {
      final env = FloatContext();
      final peek = _peek(env, _end, 10, 40, 100);
      final placed = _place(env, _end, 10, 40, 20, 100);
      expect(peek.blockOffset, placed.blockOffset);
      expect(peek.inlineOffset, placed.inlineOffset);
    });
  });

  group('pushFloat channel', () {
    test(
        'accumulates pushed floats and reads them back; placed/clearance '
        'unaffected', () {
      final env = FloatContext();
      final node = createElementBox(
          'f',
          const Style(display: Display.block, float: Float.inlineStart),
          const []);
      env.pushFloat(PushedFloat(node: node, side: _start));
      expect(env.pushedFloats, hasLength(1));
      expect(env.pushedFloats.first.side, _start);
      expect(env.placedFloats, isEmpty);
      expect(env.clearance(ClearSide.both, 7), 7);
    });
  });

  group('Dart extras', () {
    test(
        'TS parity: the inline-end occupancy is the widest active inline-end '
        'float (each assumed flush with the container end)', () {
      final env = FloatContext();
      _place(env, _end, 0, 80, 50, 200);
      final second = _place(env, _end, 0, 50, 50, 200);
      expect(second.inlineOffset, 200 - 80 - 50);
      expect(env.availableInlineSizeAt(10).inlineEndSize, 80);
    });

    test('physical sides normalize against the context direction', () {
      final rtl = FloatContext(direction: Direction.rtl);
      // `left` in RTL is the inline-END side.
      expect(_place(rtl, FloatSide.left, 0, 50, 10, 200).inlineOffset, 150);
      expect(rtl.clear(ClearSide.left, 0), 10);
      expect(rtl.clear(ClearSide.right, 0), 0);
    });

    test('LineExclusions query the environment in the IFC frame', () {
      final env = FloatContext();
      _place(env, _start, 100, 80, 40, 300);
      final ex = LineExclusions(env, 90); // IFC frame origin at env 90
      expect(ex.insetsAt(0), FloatInsets.none); // env 90: above the float
      expect(ex.insetsAt(10).inlineStartSize, 80); // env 100
      expect(ex.nextFloatBottomBelow(10), 50); // env 140
      expect(ex.nextFloatBottomBelow(60), 60); // nothing below
      expect(ex.signatureFrom(0), [
        const PlacedFloat(
            side: _start,
            inlineOffset: 0,
            blockOffset: 10,
            inlineSize: 80,
            blockSize: 40),
      ]);
      expect(ex.signatureFrom(50), isEmpty);
    });
  });
}
