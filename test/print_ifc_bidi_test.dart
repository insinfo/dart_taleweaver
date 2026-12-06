// Port of TS `layout/ifc-bidi.test.ts` (resolveParagraphBidi /
// bidiLevelAtSourceOffset), the behavioral cases of
// `layout/ifc-bidi-reorder.test.ts` (end-to-end line reorder: per-run
// levels, visual order, POST-L1 levels, line-end whitespace) and
// `layout/ifc-grapheme-clusters.test.ts`.
//
// The Dart IFC emits FLAT line runs (no nested InlineBox fragments), so the
// TS splitTextRunBoxAtOffset / InlineBox re-nesting cases have no Dart
// counterpart; the observable contract — one run per bidi level, placed in
// UAX #9 L2 visual order, packed left-to-right — is asserted on
// `layoutInlineSpans` output instead.
import 'package:taleweaver/src/core/cascade/compose.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/uax9/bidi.dart';
import 'package:taleweaver/src/core/layout/uax9/reorder.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/ifc_bidi.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

final _shaper = createMockShaper(8, 16);

ComputedStyle _style(Direction direction) =>
    composeComputed(Style(direction: direction), initialComputedStyle);

List<LineBox> _layout(List<StyledInlineSpan> spans,
        {Direction direction = Direction.ltr, double width = 1000}) =>
    layoutInlineSpans(
      spans: spans,
      ownerBlockId: const BlockId('p'),
      shaper: _shaper,
      blockStyle: _style(direction),
      maxInlineSize: width,
    );

List<TextRunBox> _runs(LineBox line) =>
    line.children.whereType<TextRunBox>().toList();

void _expectPacked(LineBox line) {
  // The line spans its available band (TS); the alignment offset lives on
  // the runs, which are packed from the first one.
  final runs = _runs(line);
  var cursor = runs.isEmpty ? 0.0 : runs.first.x;
  for (final r in runs) {
    expect(r.x, closeTo(cursor, 1e-9));
    cursor += r.width;
  }
}

void main() {
  group('resolveParagraphBidi', () {
    test('mirrors the engine output on a multi-run concatenated source', () {
      const source = 'abc אבג 123';
      final engine = resolveBidi(source, baseDirection: 'ltr');
      final pb = resolveParagraphBidi(source, Direction.ltr);
      expect(pb.levels, engine.levels);
      expect(pb.types, engine.types);
      expect(pb.paragraphLevel, engine.paragraphLevel);
      // All BMP: UTF-16 offset == code point index.
      for (var i = 0; i < source.length; i++) {
        expect(bidiLevelAtSourceOffset(pb, i), engine.levels[i]);
      }
      expect(bidiLevelAtSourceOffset(pb, 4), engine.levels[4]);
      final digits = source.indexOf('123');
      expect(bidiLevelAtSourceOffset(pb, digits), engine.levels[digits]);
    });

    test(
        'resolves a later character using earlier-run context (cross-run '
        'dependency)', () {
      const source = 'ا 123';
      final engine = resolveBidi(source, baseDirection: 'ltr');
      final pb = resolveParagraphBidi(source, Direction.ltr);
      final digits = source.indexOf('123');
      final full = engine.levels[digits];
      expect(bidiLevelAtSourceOffset(pb, digits), full);
      // Per-run resolution would be wrong.
      expect(
          resolveBidi('123', baseDirection: 'ltr').levels.first, isNot(full));
    });

    test('maps UTF-16 offsets to codepoints across an astral character', () {
      const source = 'a\u{1F600}ב';
      final engine = resolveBidi(source, baseDirection: 'rtl');
      final pb = resolveParagraphBidi(source, Direction.rtl);
      expect(source.runes.length, 3);
      expect(source.length, 4);
      expect(bidiLevelAtSourceOffset(pb, 3), engine.levels[2]);
      expect(bidiLevelAtSourceOffset(pb, 0), engine.levels[0]);
      expect(bidiLevelAtSourceOffset(pb, 1), engine.levels[1]);
      // Low surrogate clamps to the emoji, not the Hebrew.
      expect(bidiLevelAtSourceOffset(pb, 2), engine.levels[1]);
      expect(pb.cpIndexAtUtf16, [0, 1, 1, 2, 3]);
    });

    test('clamps out-of-range offsets to the paragraph level without throwing',
        () {
      final pb = resolveParagraphBidi('abc', Direction.ltr);
      expect(bidiLevelAtSourceOffset(pb, 3), pb.paragraphLevel);
      expect(bidiLevelAtSourceOffset(pb, 13), pb.paragraphLevel);
      expect(bidiLevelAtSourceOffset(pb, -5), bidiLevelAtSourceOffset(pb, 0));
    });

    test('handles an empty source', () {
      final ltr = resolveParagraphBidi('', Direction.ltr);
      expect(ltr.levels, isEmpty);
      expect(ltr.paragraphLevel, 0);
      expect(bidiLevelAtSourceOffset(ltr, 0), 0);
      final rtl = resolveParagraphBidi('', Direction.rtl);
      expect(rtl.paragraphLevel, 1);
      expect(bidiLevelAtSourceOffset(rtl, 0), 1);
    });
  });

  group('line reorder (layoutInlineSpans, TS reorderLineLeaves)', () {
    test('pure-LTR line: one level-0 run at the line start', () {
      final line = _layout([
        StyledInlineSpan(text: 'abc def', style: _style(Direction.ltr)),
      ]).single;
      final runs = _runs(line);
      expect(runs, hasLength(1));
      expect(runs.single.text, 'abc def');
      expect(runs.single.bidiLevel, 0);
      expect(runs.single.x, 0);
    });

    test(
        'mixed LTR-base with embedded RTL: Hebrew run at level 1, order kept, '
        'packed LTR', () {
      final line = _layout([
        StyledInlineSpan(text: 'abc אבג', style: _style(Direction.ltr)),
      ]).single;
      final runs = _runs(line);
      expect(runs.map((r) => r.text), ['abc ', 'אבג']);
      expect(runs.map((r) => r.bidiLevel), [0, 1]);
      expect(runs.last.direction, Direction.rtl);
      _expectPacked(line);
    });

    test(
        'RTL base with embedded LTR: the level-2 run genuinely MOVES relative '
        'to logical order', () {
      final line = _layout([
        StyledInlineSpan(text: 'abcאבג', style: _style(Direction.rtl)),
      ], direction: Direction.rtl)
          .single;
      final runs = _runs(line);
      expect(reorderRunsByLevel([2, 1]), [1, 0]);
      expect(runs.map((r) => r.text), ['אבג', 'abc']);
      expect(runs.map((r) => r.bidiLevel), [1, 2]);
      _expectPacked(line);
    });

    test('RTL base uniform: one level-1 run', () {
      final line = _layout([
        StyledInlineSpan(text: 'אבג', style: _style(Direction.rtl)),
      ], direction: Direction.rtl)
          .single;
      final runs = _runs(line);
      expect(runs, hasLength(1));
      expect(runs.single.bidiLevel, 1);
      expect(runs.single.direction, Direction.rtl);
    });

    test('a single span spanning THREE bidi levels yields three runs', () {
      final line = _layout([
        StyledInlineSpan(text: 'abאב12', style: _style(Direction.ltr)),
      ]).single;
      final runs = _runs(line);
      // Logical [ab@0][אב@1][12@2]; L2 reverses the level>=1 tail.
      expect(runs.map((r) => r.bidiLevel), [0, 2, 1]);
      expect(runs.map((r) => r.text), ['ab', '12', 'אב']);
      _expectPacked(line);
    });

    test('reads POST-L1 levels: a TAB resets to the paragraph level', () {
      // Latin "ab\tcd" in an RTL paragraph: pre-L1 all level 2; L1 rule (i)
      // resets the segment separator to 1, so the line has THREE runs and
      // the level-1 tab reverses the two Latin runs around it.
      final style = _style(Direction.rtl);
      final line = _layout([
        StyledInlineSpan(text: 'ab', style: style),
        StyledInlineSpan(text: '\t', style: style, isTab: true),
        StyledInlineSpan(text: 'cd', style: style),
      ], direction: Direction.rtl)
          .single;
      final runs = _runs(line);
      expect(runs.map((r) => r.bidiLevel), [2, 1, 2]);
      expect(runs.map((r) => r.text), ['cd', '\t', 'ab']);
    });

    test(
        'L1 is a LINE rule: whitespace ending a wrapped line resets to the '
        'paragraph level and hangs at the line end', () {
      // "abc אבג דהו" wraps after "אבג ": the wrap-point space sits between
      // two Hebrew words (level 1 paragraph-wide) but ends the line, so it
      // resets to 0 and is placed AFTER the Hebrew run, not inside it.
      final lines = _layout([
        StyledInlineSpan(text: 'abc אבג דהו', style: _style(Direction.ltr)),
      ], width: 70);
      expect(lines, hasLength(2));
      final first = _runs(lines.first);
      expect(first.map((r) => r.text), ['abc ', 'אבג', ' ']);
      expect(first.map((r) => r.bidiLevel), [0, 1, 0]);
      expect(first.map((r) => r.logicalOffsetStart), [0, 4, 7]);
      _expectPacked(lines.first);
      // The last line ends the paragraph: unchanged.
      expect(_runs(lines.last).single.text, 'דהו');
    });

    test('an RTL paragraph keeps its own trailing space at level 1', () {
      final lines = _layout([
        StyledInlineSpan(text: 'אבג דהו', style: _style(Direction.rtl)),
      ], direction: Direction.rtl, width: 40);
      expect(lines, hasLength(2));
      expect(_runs(lines.first).every((r) => r.bidiLevel == 1), isTrue);
    });
  });

  group('IFC grapheme-cluster width attribution', () {
    test('a combining-mark grapheme contributes ZERO extra width', () {
      const text = 'éb';
      expect(text.length, 3);
      final line = _layout([
        StyledInlineSpan(text: text, style: _style(Direction.ltr)),
      ]).single;
      final runs = _runs(line);
      expect(runs, hasLength(1));
      expect(runs.single.width, 16);
      expect(runs.single.offsetLength, 3);
    });

    test('ASCII is unchanged: two single-code-unit graphemes measure 16', () {
      final line = _layout([
        StyledInlineSpan(text: 'ab', style: _style(Direction.ltr)),
      ]).single;
      expect(_runs(line).single.width, 16);
    });
  });
}
