// Parity port of `packages/core/src/styles/*.test.ts` (color, computed-style,
// format-counter, length, physical-sides, property-meta, style, used-style,
// writing-mode).
//
// Several upstream suites are TYPE-level checks (a literal is assignable to
// the `Color` / `Length` / `Style` / `ComputedStyle` / `UsedStyle` type); the
// Dart port keeps them as construction checks of the typed equivalents.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/styles/color.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/format_counter.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/physical_sides.dart';
import 'package:taleweaver/src/core/styles/position.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/used_style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

UsedStyle _us({
  WritingMode writingMode = WritingMode.horizontalTb,
  Direction direction = Direction.ltr,
  double bbsW = 0,
  BorderStyle bbsS = BorderStyle.none,
  Color bbsC = '#000',
  double bbeW = 0,
  BorderStyle bbeS = BorderStyle.none,
  Color bbeC = '#000',
  double bisW = 0,
  BorderStyle bisS = BorderStyle.none,
  Color bisC = '#000',
  double bieW = 0,
  BorderStyle bieS = BorderStyle.none,
  Color bieC = '#000',
}) =>
    UsedStyle(
      display: Display.block,
      writingMode: writingMode,
      direction: direction,
      boxSizing: BoxSizing.contentBox,
      marginBlockStart: 10,
      marginBlockEnd: 10,
      marginInlineStart: 0,
      marginInlineEnd: 0,
      paddingBlockStart: 0,
      paddingBlockEnd: 0,
      paddingInlineStart: 0,
      paddingInlineEnd: 0,
      borderBlockStartWidth: bbsW,
      borderBlockEndWidth: bbeW,
      borderInlineStartWidth: bisW,
      borderInlineEndWidth: bieW,
      borderBlockStartStyle: bbsS,
      borderBlockEndStyle: bbeS,
      borderInlineStartStyle: bisS,
      borderInlineEndStyle: bieS,
      borderBlockStartColor: bbsC,
      borderBlockEndColor: bbeC,
      borderInlineStartColor: bisC,
      borderInlineEndColor: bieC,
      backgroundColor: 'transparent',
      fontFamily: 'sans-serif',
      fontSize: 16,
      fontWeight: FontWeight.normal,
      fontStyle: FontStyle.normal,
      underline: false,
      lineThrough: false,
      lineHeight: 19.2,
      color: '#000',
      whiteSpace: WhiteSpace.normal,
      verticalAlign: VerticalAlign.baseline,
      textAlign: TextAlign.start,
      textIndent: 0,
      textWrap: TextWrap.wrap,
      hyphens: Hyphens.manual,
      language: '',
      hyphenateLimitChars: const [5, 2, 2],
      overflowWrap: OverflowWrap.normal,
      letterSpacing: 'normal',
      wordSpacing: 'normal',
      textTransform: TextTransform.none,
      fontFeatureSettings: const [],
      tabStops: const [],
      defaultTabStop: 48,
      float: Float.none,
      clear: Clear.none,
      breakBefore: BreakBefore.auto,
      breakAfter: BreakAfter.auto,
      breakInside: BreakInside.auto,
      widows: 2,
      orphans: 2,
      listStyleType: ListStyleType.disc,
      listStylePosition: ListStylePosition.outside,
    );

class _Ctx implements LogicalSideContext {
  @override
  final WritingMode writingMode;
  @override
  final Direction direction;
  const _Ctx(this.writingMode, this.direction);
}

Map<String, String> _sides(LogicalSideMap m) => {
      'blockStart': m.blockStart.name,
      'blockEnd': m.blockEnd.name,
      'inlineStart': m.inlineStart.name,
      'inlineEnd': m.inlineEnd.name,
    };

Map<String, double> _phys(PhysicalRect r) =>
    {'x': r.x, 'y': r.y, 'width': r.width, 'height': r.height};

Map<String, double> _log(LogicalRect r) => {
      'inlineOffset': r.inlineOffset,
      'blockOffset': r.blockOffset,
      'inlineSize': r.inlineSize,
      'blockSize': r.blockSize,
    };

void main() {
  group('Color', () {
    test('accepts CSS color strings', () {
      const Color named = 'black';
      const Color hex = '#ff0000';
      const Color rgba = 'rgba(0, 0, 0, 0.5)';
      expect(named, isA<String>());
      expect(hex, isA<String>());
      expect(rgba, isA<String>());
    });
  });

  group('ComputedStyle', () {
    test('requires every property to be defined', () {
      // The Dart ComputedStyle has every field `required`; the initial style
      // is a complete instance.
      final ComputedStyle cs = initialComputedStyle;
      expect(cs.display, Display.inline);
    });
  });

  group('formatCounter (shared bare formatter)', () {
    test('decimal is bare (no trailing dot)', () {
      expect(formatCounter(1, 'decimal'), '1');
      expect(formatCounter(42, 'decimal'), '42');
    });

    test('lower-alpha is bijective base-26, bare', () {
      expect(formatCounter(1, 'lower-alpha'), 'a');
      expect(formatCounter(2, 'lower-alpha'), 'b');
      expect(formatCounter(26, 'lower-alpha'), 'z');
      expect(formatCounter(27, 'lower-alpha'), 'aa');
      expect(formatCounter(28, 'lower-alpha'), 'ab');
    });

    test('upper-alpha is bijective base-26, bare', () {
      expect(formatCounter(1, 'upper-alpha'), 'A');
      expect(formatCounter(3, 'upper-alpha'), 'C');
      expect(formatCounter(27, 'upper-alpha'), 'AA');
    });

    test('lower-roman is subtractive, bare', () {
      expect(formatCounter(1, 'lower-roman'), 'i');
      expect(formatCounter(4, 'lower-roman'), 'iv');
      expect(formatCounter(9, 'lower-roman'), 'ix');
      expect(formatCounter(40, 'lower-roman'), 'xl');
      expect(formatCounter(1994, 'lower-roman'), 'mcmxciv');
    });

    test('upper-roman is subtractive, bare', () {
      expect(formatCounter(1, 'upper-roman'), 'I');
      expect(formatCounter(1994, 'upper-roman'), 'MCMXCIV');
    });

    test('bullet styles return their glyph', () {
      expect(formatCounter(1, 'disc'), '•');
      expect(formatCounter(7, 'circle'), '○');
      expect(formatCounter(99, 'square'), '▪');
    });
  });

  group('Length', () {
    test('accepts a bare number as px shorthand', () {
      const Length x = Length.px(10);
      expect(x, isA<PxLength>());
    });

    test('accepts an object with unit and value', () {
      const Length px = Length.px(12);
      const Length pct = Length.percent(50);
      const Length em = Length.em(1.5);
      expect(px, isA<PxLength>());
      expect(pct, isA<PercentLength>());
      expect(em, isA<EmLength>());
    });

    test("LengthOrAuto accepts 'auto'", () {
      const LengthOrAuto v = LengthOrAuto.auto();
      expect(v, const AutoLength());
    });
  });

  group('physicalBorderSides', () {
    test('maps logical sides to physical for horizontal-tb + LTR', () {
      final sides = physicalBorderSides(_us(
        bbsW: 2,
        bbsS: BorderStyle.solid,
        bbsC: '#111',
        bbeW: 3,
        bbeS: BorderStyle.solid,
        bbeC: '#222',
        bisW: 4,
        bisS: BorderStyle.solid,
        bisC: '#333',
        bieW: 5,
        bieS: BorderStyle.solid,
        bieC: '#444',
      ));
      expect(sides.topWidth, 2);
      expect(sides.topColor, '#111');
      expect(sides.bottomWidth, 3);
      expect(sides.bottomColor, '#222');
      expect(sides.leftWidth, 4);
      expect(sides.leftColor, '#333');
      expect(sides.rightWidth, 5);
      expect(sides.rightColor, '#444');
    });

    test('maps block-start to the RIGHT for vertical-rl', () {
      final sides = physicalBorderSides(_us(
        writingMode: WritingMode.verticalRl,
        bbsW: 2,
        bbsS: BorderStyle.solid,
        bbsC: '#111',
      ));
      expect(sides.rightWidth, 2);
      expect(sides.rightColor, '#111');
    });

    test('accepts a ComputedStyle-shaped context (P-2 widening)', () {
      final cs = initialComputedStyle;
      expect(_sides(resolveLogicalSides(_Ctx(cs.writingMode, cs.direction))), {
        'blockStart': 'top',
        'blockEnd': 'bottom',
        'inlineStart': 'left',
        'inlineEnd': 'right',
      });
      expect(
          _sides(resolveLogicalSides(
              const _Ctx(WritingMode.horizontalTb, Direction.rtl))),
          {
            'blockStart': 'top',
            'blockEnd': 'bottom',
            'inlineStart': 'right',
            'inlineEnd': 'left',
          });
      expect(
          _sides(resolveLogicalSides(
              const _Ctx(WritingMode.verticalRl, Direction.ltr))),
          {
            'blockStart': 'right',
            'blockEnd': 'left',
            'inlineStart': 'top',
            'inlineEnd': 'bottom',
          });
    });
  });

  group('PROPERTY_META', () {
    bool inherits(String k) => propertyMeta[k]!.inherits;

    test('marks layout properties as non-inheriting', () {
      expect(inherits('marginBlockStart'), isFalse);
      expect(inherits('paddingInlineStart'), isFalse);
      expect(inherits('inlineSize'), isFalse);
      expect(inherits('borderBlockStartWidth'), isFalse);
    });

    test('marks typography as inheriting', () {
      expect(inherits('fontFamily'), isTrue);
      expect(inherits('fontSize'), isTrue);
      expect(inherits('color'), isTrue);
      expect(inherits('language'), isTrue);
      expect(inherits('hyphenateLimitChars'), isTrue);
    });

    test('marks writing-mode and direction as inheriting', () {
      expect(inherits('writingMode'), isTrue);
      expect(inherits('direction'), isTrue);
    });

    test('markerText does NOT inherit', () {
      expect(inherits('markerText'), isFalse);
    });

    test('all positioning properties are non-inheriting', () {
      for (final k in [
        'position',
        'insetBlockStart',
        'insetBlockEnd',
        'insetInlineStart',
        'insetInlineEnd',
        'zIndex',
        'transform',
        'transformOrigin',
        'opacity',
      ]) {
        expect(inherits(k), isFalse, reason: k);
      }
    });
  });

  group('INITIAL_COMPUTED_STYLE', () {
    final s = initialComputedStyle;

    test('has zero margins, paddings, and borders', () {
      expect(
          s.marginBlockStart, const ComputedLengthValue(ComputedPxLength(0)));
      expect(s.marginInlineEnd, const ComputedLengthValue(ComputedPxLength(0)));
      expect(s.paddingBlockStart, const ComputedPxLength(0));
      expect(s.borderBlockStartWidth, 0);
    });

    test('has writing-mode horizontal-tb and direction ltr', () {
      expect(s.writingMode, WritingMode.horizontalTb);
      expect(s.direction, Direction.ltr);
    });

    test('has no marker text by default (markerText absent)', () {
      expect(s.markerText, isNull);
    });

    test(
        'has the auto-hyphenation defaults (empty language, [5,2,2] '
        'limit-chars)', () {
      expect(s.language, '');
      expect(s.hyphenateLimitChars, [5, 2, 2]);
    });

    test(
        'has static position, auto insets, auto z-index, empty transform, '
        'center origin, opacity 1', () {
      expect(s.position, Position.staticPosition);
      expect(s.insetBlockStart, 'auto');
      expect(s.insetBlockEnd, 'auto');
      expect(s.insetInlineStart, 'auto');
      expect(s.insetInlineEnd, 'auto');
      expect(s.zIndex, 'auto');
      expect(s.transform, isEmpty);
      expect(s.transformOrigin,
          const TransformOrigin(x: Length.percent(50), y: Length.percent(50)));
      expect(s.opacity, 1);
    });

    test(
        'shares a single frozen empty-array transform default (no per-style '
        'allocation)', () {
      expect(identical(s.transform, emptyTransform), isTrue);
      expect(identical(s.transformOrigin, centerTransformOrigin), isTrue);
      expect(() => s.transform.clear(), throwsUnsupportedError);
    });
  });

  group('Style', () {
    test('accepts logical inset and sizing properties', () {
      const s = Style(
        display: Display.block,
        inlineSize: 100,
        blockSize: 50,
        marginBlockStart: LengthValue(Length.px(10)),
        marginBlockEnd: LengthValue(Length.px(10)),
        marginInlineStart: LengthValue(Length.px(10)),
        marginInlineEnd: LengthValue(Length.px(10)),
        paddingBlockStart: Length.px(5),
        paddingBlockEnd: Length.px(5),
        paddingInlineStart: Length.px(5),
        paddingInlineEnd: Length.px(5),
        borderBlockStartWidth: 1,
        borderBlockEndWidth: 1,
        borderInlineStartWidth: 1,
        borderInlineEndWidth: 1,
        borderBlockStartStyle: BorderStyle.solid,
        borderBlockStartColor: '#000',
      );
      expect(s.marginInlineStart, const LengthValue(Length.px(10)));
      expect(s.inlineSize, 100);
    });

    test('accepts writingMode and direction', () {
      const s = Style(
          writingMode: WritingMode.horizontalTb, direction: Direction.rtl);
      expect(s.writingMode, WritingMode.horizontalTb);
      expect(s.direction, Direction.rtl);
    });

    test('accepts logical float and clear values', () {
      const s = Style(float: Float.inlineStart, clear: Clear.both);
      expect(s.float, Float.inlineStart);
      expect(s.float!.value, 'inline-start');
    });
  });

  group('UsedStyle', () {
    test('accepts fully numeric length values', () {
      expect(_us().fontSize, 16);
    });
  });

  group('logicalToPhysical', () {
    const logical = LogicalRect(
        inlineOffset: 10, blockOffset: 20, inlineSize: 100, blockSize: 50);
    const h = WritingMode.horizontalTb;
    const vl = WritingMode.verticalLr;
    const vr = WritingMode.verticalRl;
    const ltr = Direction.ltr;
    const rtl = Direction.rtl;

    test('identity for horizontal-tb LTR', () {
      expect(_phys(logicalToPhysical(logical, h, ltr, 500)),
          {'x': 10, 'y': 20, 'width': 100, 'height': 50});
    });

    test('inverts inline axis for horizontal-tb RTL', () {
      expect(_phys(logicalToPhysical(logical, h, rtl, 500)),
          {'x': 500 - 10 - 100, 'y': 20, 'width': 100, 'height': 50});
    });

    test('RTL with offset 0 places box at right edge', () {
      const l = LogicalRect(
          inlineOffset: 0, blockOffset: 0, inlineSize: 80, blockSize: 30);
      expect(_phys(logicalToPhysical(l, h, rtl, 200)),
          {'x': 200 - 0 - 80, 'y': 0, 'width': 80, 'height': 30});
    });

    test('vertical-lr LTR: x=blockOffset, y=inlineOffset, swapped sizes', () {
      expect(_phys(logicalToPhysical(logical, vl, ltr, 500)),
          {'x': 20, 'y': 10, 'width': 50, 'height': 100});
    });

    test(
        'vertical-lr RTL: inline axis (y) mirrored against '
        'containingInlineSize', () {
      expect(_phys(logicalToPhysical(logical, vl, rtl, 500)),
          {'x': 20, 'y': 500 - 10 - 100, 'width': 50, 'height': 100});
    });

    test(
        'vertical-rl LTR WITHOUT containingBlockSize: un-mirrored x=blockOffset',
        () {
      expect(_phys(logicalToPhysical(logical, vr, ltr, 500)),
          {'x': 20, 'y': 10, 'width': 50, 'height': 100});
    });

    test("vertical-rl LTR with containingBlockSize='indefinite': un-mirrored x",
        () {
      // 'indefinite' is modelled as an infinite double in the Dart port.
      expect(_phys(logicalToPhysical(logical, vr, ltr, 500, double.infinity)),
          {'x': 20, 'y': 10, 'width': 50, 'height': 100});
    });

    test('vertical-rl LTR WITH containingBlockSize: mirrored x', () {
      expect(_phys(logicalToPhysical(logical, vr, ltr, 500, 800)),
          {'x': 800 - 20 - 50, 'y': 10, 'width': 50, 'height': 100});
    });

    test('vertical-rl RTL WITH containingBlockSize: mirrored x AND mirrored y',
        () {
      expect(_phys(logicalToPhysical(logical, vr, rtl, 500, 800)), {
        'x': 800 - 20 - 50,
        'y': 500 - 10 - 100,
        'width': 50,
        'height': 100,
      });
    });

    test(
        'vertical-rl RTL WITHOUT containingBlockSize: un-mirrored x, '
        'mirrored y', () {
      expect(_phys(logicalToPhysical(logical, vr, rtl, 500)),
          {'x': 20, 'y': 500 - 10 - 100, 'width': 50, 'height': 100});
    });
  });

  group('physicalToLogical (inverse of logicalToPhysical)', () {
    const sample = LogicalRect(
        inlineOffset: 10, blockOffset: 20, inlineSize: 100, blockSize: 50);
    const cis = 500.0;
    const cbs = 800.0;
    for (final wm in WritingMode.values) {
      for (final dir in Direction.values) {
        test(
            'round-trips for ${wm.value} ${dir.value} (with containingBlockSize)',
            () {
          final phys = logicalToPhysical(sample, wm, dir, cis, cbs);
          expect(
              _log(physicalToLogical(phys, wm, dir, cis, cbs)), _log(sample));
        });

        test(
            'round-trips for ${wm.value} ${dir.value} (without '
            'containingBlockSize)', () {
          final phys = logicalToPhysical(sample, wm, dir, cis);
          expect(_log(physicalToLogical(phys, wm, dir, cis)), _log(sample));
        });
      }
    }

    test(
        'vertical-rl: with vs without containingBlockSize invert their '
        'respective forms', () {
      const vr = WritingMode.verticalRl;
      final mirrored = logicalToPhysical(sample, vr, Direction.ltr, cis, cbs);
      expect(_log(physicalToLogical(mirrored, vr, Direction.ltr, cis, cbs)),
          _log(sample));
      final unmirrored = logicalToPhysical(sample, vr, Direction.ltr, cis);
      expect(_log(physicalToLogical(unmirrored, vr, Direction.ltr, cis)),
          _log(sample));
    });
  });

  group('axisMapFor', () {
    Map<String, Object> m(WritingMode wm, Direction d) {
      final a = axisMapFor(wm, d);
      return {
        'inline': a.inline,
        'block': a.block,
        'inlineReversed': a.inlineReversed,
      };
    }

    test('horizontal-tb LTR: inline=x, block=y, not reversed', () {
      expect(m(WritingMode.horizontalTb, Direction.ltr),
          {'inline': 'x', 'block': 'y', 'inlineReversed': false});
    });
    test('horizontal-tb RTL: inline=x, block=y, reversed', () {
      expect(m(WritingMode.horizontalTb, Direction.rtl),
          {'inline': 'x', 'block': 'y', 'inlineReversed': true});
    });
    test('vertical-rl LTR: inline=y, block=x, not reversed', () {
      expect(m(WritingMode.verticalRl, Direction.ltr),
          {'inline': 'y', 'block': 'x', 'inlineReversed': false});
    });
    test('vertical-rl RTL: inline=y, block=x, reversed', () {
      expect(m(WritingMode.verticalRl, Direction.rtl),
          {'inline': 'y', 'block': 'x', 'inlineReversed': true});
    });
    test('vertical-lr LTR: inline=y, block=x, not reversed', () {
      expect(m(WritingMode.verticalLr, Direction.ltr),
          {'inline': 'y', 'block': 'x', 'inlineReversed': false});
    });
    test('vertical-lr RTL: inline=y, block=x, reversed', () {
      expect(m(WritingMode.verticalLr, Direction.rtl),
          {'inline': 'y', 'block': 'x', 'inlineReversed': true});
    });
  });

  group('writing-mode exhaustiveness guard', () {
    // Dart's WritingMode is a closed enum: an out-of-union mode is only
    // reachable through parsing, which throws naming the offending value.
    test('logicalToPhysical throws on an out-of-union writing mode', () {
      expect(
          () => WritingMode.fromString('sideways-rl'),
          throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
              contains('Unhandled writing mode'))));
    });

    test('assertNeverWritingMode throws naming the offending value', () {
      expect(
          () => WritingMode.fromString('sideways-rl'),
          throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
              'Unhandled writing mode: sideways-rl')));
    });
  });
}
