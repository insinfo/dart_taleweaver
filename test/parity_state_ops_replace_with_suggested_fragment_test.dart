// Port of `state/ops/replace-with-suggested-fragment.test.ts`.
//
// Divergences:
// - the Yjs relative-position survival asserts (`kept`) are dropped (tw_doc);
// - the per-block oracle is the planner's `writes[k].items` for n ≤ 1 and the
//   struck non-start blocks; for n > 1 the Dart plan stores B's post-strike
//   items and each head's LINE (not the final head / B content), so those
//   expectations are hand-derived from the same rule (head = B's prefix ⊕
//   line0; B = last line ⊕ B's tail).
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_blocks_after.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/fragment.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

ReplaceSuggestionInput _repl(String d, String i) => ReplaceSuggestionInput(
    deletionId: SuggestionId(d),
    insertionId: SuggestionId(i),
    author: 'alice',
    createdAt: 1);

State _fourBlocks(List<InlineItem> b, List<InlineItem> i1, List<InlineItem> i2,
        List<InlineItem> e) =>
    paragraphsDoc([('B', b), ('I1', i1), ('I2', i2), ('E', e)]);

List<Object?> _serialize(List<InlineItem> items) => [
      for (final it in items)
        it is TextItem
            ? {'text': it.text, 'attrs': it.attrs}
            : {
                'embed': (it as EmbedItem).embedType,
                'attrs': it.attrs,
                'properties': it.properties
              }
    ];

List<Object?> _block(State s, String b) =>
    _serialize(itemsOf(s, b) ?? const <InlineItem>[]);

List<InlineItem> _b() => [
      text('a', {'x': 1}),
      text('bc', {'y': 1})
    ];
List<InlineItem> _i1() => [
      text('iii', {'x': 1})
    ];
List<InlineItem> _i2() => [
      text('jjj', {'x': 1})
    ];
List<InlineItem> _e() => [
      text('fg', {'f': 1}),
      text('hi', {'h': 1})
    ];
Span _span() => spanOf('B', 1, 'E', 2);

State _four() => _fourBlocks(_b(), _i1(), _i2(), _e());

List<SiblingBlockInit> _lines(List<String> ls) => [
      for (final l in ls)
        SiblingBlockInit(
            type: 'paragraph', inlineContent: inlineContent([text(l)]))
    ];

List<Object?> _oracle(State Function() mk, Span span,
    List<SiblingBlockInit> fragment, String blockId) {
  final plan = planReplaceWithSuggestedFragment(
      mk(), span, fragment, _repl('d', 'i'), createTestAllocator());
  final w = plan.writes.where((w) => w.blockId == id(blockId)).firstOrNull;
  if (w == null) throw StateError('oracle: no write for "$blockId"');
  return _serialize(w.items);
}

Map<String, dynamic> _a(Map<String, dynamic> base,
        {String? ins, String? del}) =>
    {
      ...base,
      if (ins != null) insertionSuggestionAttr: ins,
      if (del != null) deletionSuggestionAttr: del,
    };

List<String> _seq(State s) => childIds(s, 'doc');

State _oneBlock(List<InlineItem> p) => paragraphsDoc([('B', p)]);

State _twoBlocks(List<InlineItem> b, List<InlineItem> t) =>
    paragraphsDoc([('B', b), ('T', t)]);

void main() {
  group('replaceWithSuggestedFragment — S2 surgical interveners + E + n===0 B',
      () {
    test(
        "cross-block multi-intervener n>1: per-block content === old full-replace AND E's plain-tail run keeps its characters",
        () {
      final fragment = _lines(['X', 'Y']);
      final r = replaceWithSuggestedFragment(
          _four(), _span(), fragment, _repl('d', 'i'), createTestAllocator());
      for (final b in ['I1', 'I2', 'E']) {
        expect(
            _block(r.result.document, b), _oracle(_four, _span(), fragment, b),
            reason: b);
      }
    });

    test(
        "n===0 cross-block (pure strike): per-block content === old full-replace AND E's plain-tail keeps identity",
        () {
      final r = replaceWithSuggestedFragment(
          _four(), _span(), const [], _repl('d', 'i'), createTestAllocator());
      expect(_seq(r.result.document).length, 4);
      for (final b in ['B', 'I1', 'I2', 'E']) {
        expect(
            _block(r.result.document, b), _oracle(_four, _span(), const [], b),
            reason: b);
      }
    });
  });

  group('replaceWithSuggestedFragment — S3 surgical START block for n===1', () {
    test(
        "single-block n===1 with a strike (type-over within B): content === oracle AND B's untouched prefix run keeps its characters",
        () {
      State mk() => _oneBlock([
            text('a', {'x': 1}),
            text('bcd', {'y': 1})
          ]);
      final span = spanOf('B', 1, 'B', 3);
      final fragment = _lines(['Z']);
      final r = replaceWithSuggestedFragment(
          mk(), span, fragment, _repl('d', 'i'), createTestAllocator());
      expect(_block(r.result.document, 'B'), _oracle(mk, span, fragment, 'B'));
    });

    test(
        'PF-1 (collapsed span, no strike, pure insert at run boundary): content === oracle AND BOTH adjacent runs keep their characters',
        () {
      State mk() => _oneBlock([
            text('a', {'x': 1}),
            text('bb', {'y': 1})
          ]);
      final span = caretSpan('B', 1);
      final fragment = _lines(['Z']);
      final r = replaceWithSuggestedFragment(
          mk(), span, fragment, _repl('d', 'i'), createTestAllocator());
      expect(_block(r.result.document, 'B'), _oracle(mk, span, fragment, 'B'));
    });

    test(
        "cross-block n===1: per-block content === oracle AND B's prefix run + E's tail run keep their characters",
        () {
      final fragment = _lines(['Z']);
      final r = replaceWithSuggestedFragment(
          _four(), _span(), fragment, _repl('d', 'i'), createTestAllocator());
      for (final b in ['B', 'I1', 'I2', 'E']) {
        expect(
            _block(r.result.document, b), _oracle(_four, _span(), fragment, b),
            reason: b);
      }
    });
  });

  group('replaceWithSuggestedFragment — S4 surgical START block for n>1', () {
    test(
        "single-block n>1, collapsed span (pure multi-line insert mid-B): B + new blocks content === oracle AND B's prefix run keeps its characters",
        () {
      final d = _twoBlocks([
        text('a', {'x': 1}),
        text('bcd', {'y': 1})
      ], [
        text('t', {'z': 1})
      ]);
      final r = replaceWithSuggestedFragment(d, caretSpan('B', 1),
          _lines(['X', 'Y']), _repl('d', 'i'), createTestAllocator());
      final s = r.result.document;
      expect(_block(s, 'B'), [
        {'text': 'Y', 'attrs': _a({}, ins: 'i')},
        {
          'text': 'bcd',
          'attrs': {'y': 1}
        },
      ]);
      final seq = _seq(s);
      expect(seq, [seq[0], 'B', 'T']);
      expect(_block(s, seq[0]), [
        {
          'text': 'a',
          'attrs': {'x': 1}
        },
        {'text': 'X', 'attrs': _a({}, ins: 'i')},
      ]);
    });

    test(
        "single-block n>1 with a within-B strike (type-over, multi-line): B + new blocks content === oracle AND B's prefix run keeps its characters",
        () {
      final d = _twoBlocks([
        text('a', {'x': 1}),
        text('bcd', {'y': 1})
      ], [
        text('t', {'z': 1})
      ]);
      final r = replaceWithSuggestedFragment(d, spanOf('B', 1, 'B', 3),
          _lines(['X', 'Y']), _repl('d', 'i'), createTestAllocator());
      final s = r.result.document;
      expect(_block(s, 'B'), [
        {'text': 'Y', 'attrs': _a({}, ins: 'i')},
        {
          'text': 'bc',
          'attrs': _a({'y': 1}, del: 'd')
        },
        {
          'text': 'd',
          'attrs': {'y': 1}
        },
      ]);
      final seq = _seq(s);
      expect(seq, [seq[0], 'B', 'T']);
      expect(_block(s, seq[0]), [
        {
          'text': 'a',
          'attrs': {'x': 1}
        },
        {'text': 'X', 'attrs': _a({}, ins: 'i')},
      ]);
    });

    test(
        "cross-block n>1 with interveners: per-block content === oracle (B holds the last line + its struck tail) AND B's prefix + E's tail keep their characters",
        () {
      final fragment = _lines(['X', 'Y']);
      final r = replaceWithSuggestedFragment(
          _four(), _span(), fragment, _repl('d', 'i'), createTestAllocator());
      final s = r.result.document;
      for (final b in ['I1', 'I2', 'E']) {
        expect(_block(s, b), _oracle(_four, _span(), fragment, b), reason: b);
      }
      expect(_block(s, 'B'), [
        {'text': 'Y', 'attrs': _a({}, ins: 'i')},
        {
          'text': 'bc',
          'attrs': _a({'y': 1}, del: 'd')
        },
      ]);
      final seq = _seq(s);
      expect(seq, [seq[0], 'B', 'I1', 'I2', 'E']);
      expect(_block(s, seq[0]), [
        {
          'text': 'a',
          'attrs': {'x': 1}
        },
        {'text': 'X', 'attrs': _a({}, ins: 'i')},
      ]);
    });
  });

  group('replaceWithSuggestedFragment — T9 rich inline + embed filtering', () {
    String blockText(List<InlineItem> items) =>
        items.map((it) => it is TextItem ? it.text : '').join();

    test('suggested fragment carries rich inline marks on the inserted runs',
        () {
      final d = paragraphsDoc([
        ('P', [text('hello')])
      ]);
      final fragment = [
        SiblingBlockInit(
            type: 'paragraph',
            inlineContent: inlineContent([
              text('x', {'bold': true})
            ]))
      ];
      final r = replaceWithSuggestedFragment(d, caretSpan('P', 0), fragment,
          _repl('d', 'ins'), createTestAllocator());
      final x = itemsOf(r.result.document, 'P')!
          .whereType<TextItem>()
          .firstWhere((i) => i.text == 'x');
      expect(x.attrs['bold'], true);
      expect(x.attrs[insertionSuggestionAttr], isA<String>());
    });

    test(
        'suggested fragment lines keep their OWN block type (heading block created for heading line)',
        () {
      final d = paragraphsDoc([
        ('P1', [text('before')]),
        ('P2', [text('after')]),
      ]);
      final fragment = [
        SiblingBlockInit(
            type: 'paragraph', inlineContent: inlineContent([text('intro')])),
        SiblingBlockInit(
            type: 'heading',
            attrs: const {'level': 1},
            inlineContent: inlineContent([text('H')])),
        SiblingBlockInit(
            type: 'paragraph', inlineContent: inlineContent([text('end')])),
      ];
      final r = replaceWithSuggestedFragment(d, caretSpan('P1', 0), fragment,
          _repl('d', 'ins'), createTestAllocator());
      final s = r.result.document;
      final seq = _seq(s);
      expect(seq.length, 4);
      expect(seq[2], 'P1');
      expect(getBlock(s, id('P1'))!.type, 'paragraph');
      final h = getBlock(s, id(seq[1]))!;
      expect(h.type, 'heading');
      expect(h.attrs['level'], 1);
    });

    test('drops an un-trackable inline image embed from a suggested paste line',
        () {
      final fragment = [
        SiblingBlockInit(
            type: 'paragraph',
            inlineContent: inlineContent([
              text('a'),
              embed('image', {'src': 'x.png'})
            ])),
      ];
      State mkSuggested() => replaceWithSuggestedFragment(
              paragraphsDoc([
                ('P', [text('hello')])
              ]),
              caretSpan('P', 0),
              fragment,
              _repl('d', 'ins'),
              createTestAllocator())
          .result
          .document;
      final items = itemsOf(mkSuggested(), 'P')!;
      final a = items.whereType<TextItem>().firstWhere((i) => i.text == 'a');
      expect(a.attrs[insertionSuggestionAttr], isA<String>());
      expect(items.any((i) => i is EmbedItem), isFalse);
      final acc = itemsOf(acceptAll(mkSuggested()).document, 'P')!;
      expect(blockText(acc), 'ahello');
      expect(acc.every((i) => i is TextItem), isTrue);
      expect(
          acc.every((i) => i.attrs[insertionSuggestionAttr] == null), isTrue);
      final rej = itemsOf(rejectAll(mkSuggested()).document, 'P')!;
      expect(blockText(rej), 'hello');
      expect(rej.every((i) => i is TextItem), isTrue);
    });

    test(
        'caret / endPosition stays correct when content embeds are filtered (filter-then-measure)',
        () {
      final d = paragraphsDoc([
        ('P', [text('x')])
      ]);
      final fragment = [
        SiblingBlockInit(
            type: 'paragraph',
            inlineContent: inlineContent([
              text('ab'),
              embed('inline-image', {'src': 'y.png'}),
              text('cd'),
            ])),
      ];
      final plan = planReplaceWithSuggestedFragment(d, caretSpan('P', 0),
          fragment, _repl('d', 'ins'), createTestAllocator());
      expect(plan.endPosition.offset, 4);
    });
  });

  group('replaceWithSuggestedFragment — span endpoint inside a surrogate pair',
      () {
    State oneBlock() => paragraphsDoc([
          ('B', [text('ab😀cd')])
        ]);
    final xy = _lines(['X', 'Y']);
    List<Map<String, String>> view(State st) => [
          for (final b in _seq(st))
            () {
              final runs = (itemsOf(st, b) ?? const <InlineItem>[])
                  .whereType<TextItem>()
                  .toList();
              return {
                'text': runs.map((r) => r.text).join(),
                'struck': runs
                    .where((r) => r.attrs.containsKey(deletionSuggestionAttr))
                    .map((r) => r.text)
                    .join(),
              };
            }(),
        ];
    Span at(int a, int b) => spanOf('B', a, 'B', b);

    test(
        '[3,5) → snapped once to [2,5): one cut point for the strike, the insert and the moved tail',
        () {
      final r = replaceWithSuggestedFragment(
          oneBlock(), at(3, 5), xy, _repl('d', 'i'), createTestAllocator());
      expect(view(r.result.document), [
        {'text': 'abX', 'struck': ''},
        {'text': 'Y😀cd', 'struck': '😀c'},
      ]);
    });

    test('collapsed @3 → snapped to 2', () {
      final r = replaceWithSuggestedFragment(
          oneBlock(), at(3, 3), xy, _repl('d', 'i'), createTestAllocator());
      expect(view(r.result.document), [
        {'text': 'abX', 'struck': ''},
        {'text': 'Y😀cd', 'struck': ''},
      ]);
    });

    test('[1,3) → snapped out to [1,4)', () {
      final r = replaceWithSuggestedFragment(
          oneBlock(), at(1, 3), xy, _repl('d', 'i'), createTestAllocator());
      expect(view(r.result.document), [
        {'text': 'aX', 'struck': ''},
        {'text': 'Yb😀cd', 'struck': 'b😀'},
      ]);
    });
  });
}
