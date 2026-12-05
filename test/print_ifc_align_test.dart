import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/ifc_align.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

double _sum(List<double> values) {
  var s = 0.0;
  for (final v in values) {
    s += v;
  }
  return s;
}

void main() {
  group('computeAlignmentOffset (pure helper)', () {
    // The helper returns a LOGICAL inline-start delta, so the offset is the
    // same for ltr and rtl: start → 0, end → gap, center → gap/2,
    // justify → 0.
    test('start → 0 (both directions)', () {
      expect(
          computeAlignmentOffset(200, 40, TextAlign.start, Direction.ltr), 0);
      expect(
          computeAlignmentOffset(200, 40, TextAlign.start, Direction.rtl), 0);
    });

    test('end → full gap (both directions)', () {
      expect(
          computeAlignmentOffset(200, 40, TextAlign.end, Direction.ltr), 160);
      expect(
          computeAlignmentOffset(200, 40, TextAlign.end, Direction.rtl), 160);
    });

    test('center → half gap (both directions)', () {
      expect(
          computeAlignmentOffset(200, 40, TextAlign.center, Direction.ltr), 80);
      expect(
          computeAlignmentOffset(200, 40, TextAlign.center, Direction.rtl), 80);
    });

    test('justify → 0 (start-equivalent)', () {
      expect(
          computeAlignmentOffset(200, 40, TextAlign.justify, Direction.ltr), 0);
      expect(
          computeAlignmentOffset(200, 40, TextAlign.justify, Direction.rtl), 0);
    });

    test('clamps to 0 when content >= available', () {
      expect(
          computeAlignmentOffset(40, 40, TextAlign.center, Direction.ltr), 0);
      expect(
          computeAlignmentOffset(40, 100, TextAlign.center, Direction.ltr), 0);
      expect(computeAlignmentOffset(40, 100, TextAlign.end, Direction.ltr), 0);
    });
  });

  group('computeJustifyExpansions (pure helper)', () {
    test('returns [] for zero interior spaces', () {
      expect(computeJustifyExpansions(40, 0), isEmpty);
    });

    test('distributes gap equally when it divides evenly', () {
      // gap 12 across 3 spaces → 4 each.
      expect(computeJustifyExpansions(12, 3), [4, 4, 4]);
    });

    test('distributes a non-divisible remainder so the sum is exact', () {
      // gap 10 across 3 spaces → base 3, remainder 1 → [4, 3, 3].
      final exp = computeJustifyExpansions(10, 3);
      expect(exp, hasLength(3));
      expect(_sum(exp), 10);
      // Remainder lands on the leading spaces.
      expect(exp[0], greaterThanOrEqualTo(exp[2]));
    });

    test('clamps a negative gap to zero expansion', () {
      expect(computeJustifyExpansions(-5, 2), [0, 0]);
    });

    test('fractional near-integer-multiple gap sums EXACTLY', () {
      // A gap a hair under an exact integer multiple of spaceCount. The
      // reconciliation step folds the exact residual into the first space so
      // the sum is the input gap to the last bit.
      const gap = 16.0 - 0.0000000000000018; // 15.999999999999998
      final exp = computeJustifyExpansions(gap, 2);
      expect(exp, hasLength(2));
      // EXACT: no closeTo.
      expect(_sum(exp), gap);
      expect(gap - _sum(exp), 0);
      expect(exp[0], greaterThanOrEqualTo(exp[1]));
    });

    test('normal fractional gap sums EXACTLY with leading-spaces-get-more', () {
      // gap 10.5 across 3 spaces → base 3, the 1.5 residual folds into the
      // first space: [4.5, 3, 3].
      final exp = computeJustifyExpansions(10.5, 3);
      expect(exp, hasLength(3));
      expect(_sum(exp), 10.5);
      expect(exp[0], greaterThanOrEqualTo(exp[1]));
      expect(exp[1], greaterThanOrEqualTo(exp[2]));
    });
  });

  group('IFC justify (layoutInlineSpans)', () {
    // Mock shaper: 8px/char. Width 88 → 11 chars/line max.
    // "aaaa bbbb cccc dddd":
    //   line 0: "aaaa bbbb " (NON-LAST line, one interior + one trailing
    //           space; 9 visible glyphs = 72px → gap 16).
    //   line 1: "cccc dddd" (LAST line, not justified).
    const charW = 8.0;
    const w = 88.0;
    const text = 'aaaa bbbb cccc dddd';

    List<LineBox> layout(String alignMode, {double width = w}) =>
        layoutInlineSpans(
          spans: [StyledInlineSpan(text: text, style: initialComputedStyle)],
          ownerBlockId: const BlockId('p'),
          shaper: createMockShaper(charW, 16),
          blockStyle: initialComputedStyle,
          maxInlineSize: width,
          textAlignOverride: alignMode,
        );

    test('justified NON-LAST line fills exactly maxInlineSize', () {
      final lines = layout('justify');
      expect(lines.length, greaterThanOrEqualTo(2));
      final line0 = lines.first;
      expect(line0.x, 0);
      expect(line0.width, w);
      final run = line0.children.whereType<TextRunBox>().last;
      expect(run.text, 'aaaa bbbb ');
      // Run right edge lands exactly on the content edge.
      expect(line0.x + run.x + run.width, w);
      // Interior space widened by the full gap; trailing space collapses to 0
      // so the last glyph ("b") ends exactly at maxInlineSize.
      final advances = run.clusters!.map((c) => c.inlineAdvance).toList();
      expect(advances[4], charW + (w - 9 * charW)); // 8 + 16 = 24
      expect(advances.last, 0);
      expect(_sum(advances.sublist(0, advances.length - 1)), w);
    });

    test('LAST line is NOT justified (start-aligned, ends short)', () {
      final last = layout('justify').last;
      final run = last.children.whereType<TextRunBox>().last;
      expect(last.x, 0);
      expect(last.x + run.x + run.width, 9 * charW); // 72
      expect(run.clusters!.map((c) => c.inlineAdvance), everyElement(charW));
    });

    test('single-token line (no interior space) is NOT stretched', () {
      final lines = layoutInlineSpans(
        spans: [StyledInlineSpan(text: 'wxyz uv', style: initialComputedStyle)],
        ownerBlockId: const BlockId('p'),
        shaper: createMockShaper(charW, 16),
        blockStyle: initialComputedStyle,
        maxInlineSize: 40,
        textAlignOverride: 'justify',
      );
      expect(lines.length, greaterThanOrEqualTo(2));
      final line0 = lines.first;
      expect(line0.x, 0);
      final run = line0.children.whereType<TextRunBox>().single;
      expect(run.text, 'wxyz ');
      expect(run.width, 5 * charW);
    });

    test('no-regression: left alignment is unchanged', () {
      final line0 = layout('left').first;
      expect(line0.x, 0);
      final run = line0.children.whereType<TextRunBox>().single;
      expect(run.text, 'aaaa bbbb ');
      expect(run.width, 10 * charW);
    });
  });
}
