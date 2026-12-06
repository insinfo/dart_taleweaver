// Port of TS `layout/wrap-incremental.test.ts` and `layout/ifc-state.test.ts`.
// Like TS, `rewrapIncremental` is foundation-built-ahead (not wired into the
// IFC wrap loop); these tests pin its convergence contract.
import 'package:taleweaver/src/core/print/layout/ifc_state.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/wrap_incremental.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

final Object _defaultStyle = Object();

WrapToken _tok(String id,
        {double width = 10,
        Object? style,
        bool isSpace = false,
        List<String> inlineAncestors = const [],
        List<int>? softBreaks,
        bool? breakableBefore}) =>
    WrapToken(
        id: id,
        width: width,
        style: style ?? _defaultStyle,
        isSpace: isSpace,
        inlineAncestors: inlineAncestors,
        softBreaks: softBreaks,
        breakableBefore: breakableBefore);

LineBox _line() => const LineBox(
    key: 'line',
    inlineOffset: 0,
    blockOffset: 0,
    inlineSize: 100,
    blockSize: 16,
    x: 0,
    y: 0,
    width: 100,
    height: 16,
    writingMode: WritingMode.horizontalTb,
    direction: Direction.ltr,
    baseline: 16);

// `const` LineBoxes would be canonicalized into ONE instance; the line meta
// is identity-keyed, so every line must be a distinct object.
LineBox _freshLine() => LineBox(
    key: 'line-${_lineSeq++}',
    inlineOffset: 0,
    blockOffset: 0,
    inlineSize: 100,
    blockSize: 16,
    x: 0,
    y: 0,
    width: 100,
    height: 16,
    writingMode: WritingMode.horizontalTb,
    direction: Direction.ltr,
    baseline: 16);
var _lineSeq = 0;

IfcState _state(List<WrapToken> tokens, List<LineBox> lines,
        [double width = 100]) =>
    IfcState(tokens: tokens, lines: lines, availableInlineSize: width);

/// A recording [WrapOneLineFn].
class _Wrap {
  final List<int> starts = [];
  final WrapOneLineResult Function(List<WrapToken>, int) impl;
  _Wrap(this.impl);
  WrapOneLineResult call(List<WrapToken> tokens, int start) {
    starts.add(start);
    return impl(tokens, start);
  }
}

void main() {
  test('a const LineBox fixture is canonical (why _freshLine exists)', () {
    expect(identical(_line(), _line()), isTrue);
  });

  group('findChangePoint', () {
    test('identical token lists → -1', () {
      expect(
          findChangePoint(
              [_tok('a:0'), _tok('a:1')], [_tok('a:0'), _tok('a:1')]),
          -1);
    });
    test('differs at index 1', () {
      expect(
          findChangePoint(
              [_tok('a:0'), _tok('a:1')], [_tok('a:0'), _tok('a:2')]),
          1);
    });
    test('appended at end', () {
      expect(findChangePoint([_tok('a:0')], [_tok('a:0'), _tok('a:1')]), 1);
    });
    test('removed from end', () {
      expect(findChangePoint([_tok('a:0'), _tok('a:1')], [_tok('a:0')]), 1);
    });
    test('empty lists → -1', () {
      expect(findChangePoint(const [], const []), -1);
    });
    test('differs at index 0', () {
      expect(
          findChangePoint(
              [_tok('a:0'), _tok('a:1')], [_tok('b:0'), _tok('a:1')]),
          0);
    });
    test('detects same-length text replacement (id same, text differs)', () {
      final a = _tok('t:0');
      expect(findChangePoint([a], [a.copyWith(text: 'different')]), 0);
    });
    test('ignores identical tokens (full reuse case)', () {
      final a = _tok('t:0');
      expect(findChangePoint([a], [a]), -1);
    });
    test('compares inlineAncestors', () {
      expect(
          findChangePoint([
            _tok('t:0', inlineAncestors: ['a', 'b'])
          ], [
            _tok('t:0', inlineAncestors: ['a', 'c'])
          ]),
          0);
    });
    test('detects isSpace differences', () {
      expect(findChangePoint([_tok('t:0')], [_tok('t:0', isSpace: true)]), 0);
    });
    test('detects width differences', () {
      expect(findChangePoint([_tok('t:0')], [_tok('t:0', width: 20)]), 0);
    });
    test('detects style differences (reference equality)', () {
      expect(
          findChangePoint(
              [_tok('t:0', style: Object())], [_tok('t:0', style: Object())]),
          0);
    });
    test('tokens differing only in softBreaks are NOT equal', () {
      expect(
          findChangePoint([
            _tok('k:0', softBreaks: [1])
          ], [
            _tok('k:0', softBreaks: [2])
          ]),
          0);
    });
    test('tokens differing only in breakableBefore are NOT equal', () {
      expect(
          findChangePoint([_tok('k:0', breakableBefore: true)],
              [_tok('k:0', breakableBefore: false)]),
          0);
    });
    test('identical softBreaks/breakableBefore stay equal (reuse preserved)',
        () {
      final t = _tok('k:0', softBreaks: [1], breakableBefore: false);
      expect(findChangePoint([t], [t.copyWith()]), -1);
    });
    test('absent softBreaks ≡ empty, absent breakableBefore ≡ true', () {
      expect(
          findChangePoint([_tok('k:0')],
              [_tok('k:0', softBreaks: const [], breakableBefore: true)]),
          -1);
    });
  });

  group('findLineForToken', () {
    test('returns line index when token is within range', () {
      final l0 = _freshLine(), l1 = _freshLine();
      final meta = LineMeta();
      meta[l0] = const LineTokenRange(0, 1);
      meta[l1] = const LineTokenRange(2, 3);
      expect(findLineForToken([l0, l1], 0, meta), 0);
      expect(findLineForToken([l0, l1], 1, meta), 0);
      expect(findLineForToken([l0, l1], 2, meta), 1);
      expect(findLineForToken([l0, l1], 3, meta), 1);
    });
    test('returns lines.length when token is past the last line', () {
      final l0 = _freshLine();
      final meta = LineMeta()..[l0] = const LineTokenRange(0, 1);
      expect(findLineForToken([l0], 5, meta), 1);
    });
    test('skips lines without metadata', () {
      final l0 = _freshLine(), l1 = _freshLine();
      final meta = LineMeta()..[l1] = const LineTokenRange(2, 3);
      expect(findLineForToken([l0, l1], 2, meta), 1);
    });
  });

  group('findLineByStartToken', () {
    test('finds the line that starts at the given token index', () {
      final l0 = _freshLine(), l1 = _freshLine();
      final meta = LineMeta()
        ..[l0] = const LineTokenRange(0, 1)
        ..[l1] = const LineTokenRange(2, 3);
      expect(findLineByStartToken([l0, l1], 2, meta), 1);
    });
    test('returns -1 when no line starts at that token index', () {
      final l0 = _freshLine();
      final meta = LineMeta()..[l0] = const LineTokenRange(0, 1);
      expect(findLineByStartToken([l0], 5, meta), -1);
    });
  });

  group('rewrapIncremental', () {
    test('first-time wrap (no prev) wraps everything', () {
      final tokens = [_tok('a:0'), _tok('a:1'), _tok('a:2')];
      final wrap = _Wrap((toks, start) => WrapOneLineResult(
          line: _freshLine(),
          startTokenIdx: start,
          endTokenIdx: start + 1 < toks.length ? start + 1 : toks.length - 1,
          availableInlineSize: 100));
      final lines = rewrapIncremental(null, tokens, 100, wrap.call, LineMeta());
      expect(lines, hasLength(2));
      expect(wrap.starts, [0, 2]);
    });

    test('no prev — populates lineMeta for produced lines', () {
      final mock = _freshLine();
      final meta = LineMeta();
      rewrapIncremental(
          null,
          [_tok('a:0'), _tok('a:1')],
          100,
          (_, __) => WrapOneLineResult(
              line: mock,
              startTokenIdx: 0,
              endTokenIdx: 1,
              availableInlineSize: 100),
          meta);
      expect(meta[mock], const LineTokenRange(0, 1));
    });

    test('identical tokens + same width → full reuse, wrapOneLine not called',
        () {
      final tokens = [_tok('a:0'), _tok('a:1')];
      final prevLine = _freshLine();
      final meta = LineMeta()..[prevLine] = const LineTokenRange(0, 1);
      final prev = _state(tokens, [prevLine]);
      final wrap = _Wrap((_, __) => throw StateError('must not wrap'));
      final lines = rewrapIncremental(prev, tokens, 100, wrap.call, meta);
      expect(identical(lines, prev.lines), isTrue);
      expect(wrap.starts, isEmpty);
    });

    test('width changed → full re-wrap, returns new line', () {
      final tokens = [_tok('a:0')];
      final prevLine = _freshLine();
      final meta = LineMeta()..[prevLine] = const LineTokenRange(0, 0);
      final prev = _state(tokens, [prevLine]);
      final newLine = _freshLine();
      final wrap = _Wrap((_, __) => WrapOneLineResult(
          line: newLine,
          startTokenIdx: 0,
          endTokenIdx: 0,
          availableInlineSize: 200));
      final lines = rewrapIncremental(prev, tokens, 200, wrap.call, meta);
      expect(lines.first, same(newLine));
      expect(identical(lines, prev.lines), isFalse);
      expect(wrap.starts, isNotEmpty);
    });

    test('null prev → full re-wrap even with empty tokens', () {
      final wrap = _Wrap((_, __) => throw StateError('must not wrap'));
      expect(rewrapIncremental(null, const [], 100, wrap.call, LineMeta()),
          isEmpty);
      expect(wrap.starts, isEmpty);
    });

    test('token appended at end — new tail line added', () {
      final prevTokens = [_tok('a:0'), _tok('a:1')];
      final newTokens = [_tok('a:0'), _tok('a:1'), _tok('a:2')];
      final prevLine = _freshLine();
      final meta = LineMeta()..[prevLine] = const LineTokenRange(0, 1);
      final prev = _state(prevTokens, [prevLine]);
      final newLine = _freshLine();
      final wrap = _Wrap((_, start) => WrapOneLineResult(
          line: newLine,
          startTokenIdx: start,
          endTokenIdx: 2,
          availableInlineSize: 100));
      final lines = rewrapIncremental(prev, newTokens, 100, wrap.call, meta);
      expect(lines, contains(newLine));
      // changePoint 2 lies past the last line → re-wrap starts there.
      expect(wrap.starts, [2]);
    });

    test('token changed mid-paragraph — head reused, changed line rewrapped',
        () {
      final prevTokens = [_tok('a:0'), _tok('a:1'), _tok('a:2'), _tok('a:3')];
      final newTokens = [_tok('a:0'), _tok('a:1'), _tok('b:2'), _tok('a:3')];
      final l0 = _freshLine(), l1 = _freshLine();
      final meta = LineMeta()
        ..[l0] = const LineTokenRange(0, 1)
        ..[l1] = const LineTokenRange(2, 3);
      final prev = _state(prevTokens, [l0, l1]);
      final newL1 = _freshLine();
      final wrap = _Wrap((_, start) => WrapOneLineResult(
          line: newL1,
          startTokenIdx: start,
          endTokenIdx: 3,
          availableInlineSize: 100));
      final lines = rewrapIncremental(prev, newTokens, 100, wrap.call, meta);
      expect(lines[0], same(l0));
      expect(lines[1], same(newL1));
      expect(wrap.starts, [2]);
    });

    test('convergence: reuses prev tail when re-wrap produces same start token',
        () {
      final prevTokens = [for (var i = 0; i < 6; i++) _tok('a:$i')];
      final newTokens = [_tok('b:0'), ...prevTokens.skip(1)];
      final l0 = _freshLine(), l1 = _freshLine(), l2 = _freshLine();
      final meta = LineMeta()
        ..[l0] = const LineTokenRange(0, 1)
        ..[l1] = const LineTokenRange(2, 3)
        ..[l2] = const LineTokenRange(4, 5);
      final prev = _state(prevTokens, [l0, l1, l2]);
      final newL0 = _freshLine();
      final wrap = _Wrap((_, start) => WrapOneLineResult(
          line: newL0,
          startTokenIdx: start,
          endTokenIdx: 1,
          availableInlineSize: 100));
      final lines = rewrapIncremental(prev, newTokens, 100, wrap.call, meta);
      expect(lines, hasLength(3));
      expect(lines[0], same(newL0));
      expect(lines[1], same(l1));
      expect(lines[2], same(l2));
      expect(wrap.starts, [0]);
    });

    test('no convergence when the re-wrapped line runs at a different width',
        () {
      final prevTokens = [for (var i = 0; i < 4; i++) _tok('a:$i')];
      final newTokens = [_tok('b:0'), ...prevTokens.skip(1)];
      final l0 = _freshLine(), l1 = _freshLine();
      final meta = LineMeta()
        ..[l0] = const LineTokenRange(0, 1)
        ..[l1] = const LineTokenRange(2, 3);
      final prev = _state(prevTokens, [l0, l1]);
      final wrap = _Wrap((_, start) => WrapOneLineResult(
          line: _freshLine(),
          startTokenIdx: start,
          endTokenIdx: start + 1,
          availableInlineSize: 90));
      final lines = rewrapIncremental(prev, newTokens, 100, wrap.call, meta);
      expect(wrap.starts, [0, 2]);
      expect(lines.any((l) => identical(l, l1)), isFalse);
    });
  });

  group('IfcStateCache', () {
    IfcState make() => const IfcState(
        tokens: [], lines: [], availableInlineSize: 500, defaultTabStop: 48);

    test('IfcState carries tabStops/defaultTabStop/hasTab', () {
      const s = IfcState(tokens: [], lines: [], availableInlineSize: 100);
      expect(s.hasTab, isFalse);
      expect(s.tabStops, isEmpty);
      expect(s.defaultTabStop, 48);
      expect(s.textAlign, 'start');
      expect(s.direction, Direction.ltr);
      expect(s.textIndent, 0);
    });
    test('get returns null for missing keys', () {
      expect(createIfcStateCache().get('missing'), isNull);
    });
    test('set then get roundtrips', () {
      final cache = createIfcStateCache();
      final s = make();
      cache.set('k', s);
      expect(cache.get('k'), same(s));
    });
    test('invalidate removes a key', () {
      final cache = createIfcStateCache()..set('k', make());
      cache.invalidate('k');
      expect(cache.get('k'), isNull);
    });
    test('clear removes all keys', () {
      final cache = createIfcStateCache()
        ..set('a', make())
        ..set('b', make());
      cache.clear();
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), isNull);
    });
    test('re-set overwrites', () {
      final cache = createIfcStateCache();
      final s1 = make();
      final s2 =
          IfcState(tokens: const [], lines: const [], availableInlineSize: 1);
      cache.set('k', s1);
      cache.set('k', s2);
      expect(cache.get('k'), same(s2));
    });
  });
}
