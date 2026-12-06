// Port of `state/ops/replace-with-suggestion.test.ts`.
//
// Divergence: the Yjs relative-position survival asserts (`relAt` /
// `survives`) and the two-peer Y.Doc merge case are Yjs-internal — the
// content assertions of those cases are kept, the identity asserts dropped.
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/mark.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

const _delId = SuggestionId('del1');
const _insId = SuggestionId('ins1');
const _createdAt = 9000;
const _input = ReplaceSuggestionInput(
    deletionId: _delId,
    insertionId: _insId,
    author: 'alice',
    createdAt: _createdAt);

State _oneBlock([List<InlineItem>? items]) => paragraphsDoc([
      ('p', items ?? [text('abcdef')])
    ]);

State _twoBlocks(List<InlineItem> a, List<InlineItem> b) =>
    paragraphsDoc([('p1', a), ('p2', b)]);

Span _span(int s, int e) => spanOf('p', s, 'p', e);

List<InlineItem> _itemsOf(State s, String b) =>
    itemsOf(s, b) ?? const <InlineItem>[];

String _textOf(State s, String b) =>
    _itemsOf(s, b).whereType<TextItem>().map((i) => i.text).join();

TextItem? _run(State s, String b, String t) {
  for (final i in _itemsOf(s, b)) {
    if (i is TextItem && i.text == t) return i;
  }
  return null;
}

State _seed(State d, String sid, String kind, String author) =>
    applyOperation(d, (doc) {
      writeSuggestionRecordInTx(
          doc,
          SuggestionRecord(
              id: SuggestionId(sid),
              kind: kind,
              author: author,
              createdAt: 100));
      doc.markDirty(d.rootId.value);
    }).document;

void main() {
  group(
      'replaceWithSuggestion — single-block type-over (strike + insert in ONE op)',
      () {
    test(
        'inserts the new run (tagged insertion) BEFORE the struck selection (tagged deletion); both records, shared createdAt',
        () {
      final s =
          replaceWithSuggestion(_oneBlock(), _span(1, 4), 'X', const {}, _input)
              .document;
      expect(_textOf(s, 'p'), 'aXbcdef');
      final x = _run(s, 'p', 'X')!;
      expect(x.attrs[insertionSuggestionAttr], _insId.value);
      expect(x.attrs.containsKey(deletionSuggestionAttr), isFalse);
      final bcd = _run(s, 'p', 'bcd')!;
      expect(bcd.attrs[deletionSuggestionAttr], _delId.value);
      expect(bcd.attrs.containsKey(insertionSuggestionAttr), isFalse);
      final sugs = getSuggestions(s);
      expect(sugs.length, 2);
      final ins = sugs.firstWhere((x) => x.kind == 'insertion');
      final del = sugs.firstWhere((x) => x.kind == 'deletion');
      expect(ins.id, _insId);
      expect(del.id, _delId);
      expect(ins.author, 'alice');
      expect(del.author, 'alice');
      expect(ins.createdAt, _createdAt);
      expect(del.createdAt, _createdAt);
    });

    test(
        'carries the intended live format onto the inserted run; resolved id overwrites a stale insertionSuggestionId',
        () {
      final s = replaceWithSuggestion(_oneBlock(), _span(1, 4), 'X',
              {'bold': true, insertionSuggestionAttr: 'stale'}, _input)
          .document;
      final x = _run(s, 'p', 'X')!;
      expect(x.attrs['bold'], true);
      expect(x.attrs[insertionSuggestionAttr], _insId.value);
    });
  });

  group('replaceWithSuggestion — multi-block type-over', () {
    test(
        'inserts at the start of p1; strikes the tail of p1 + head of p2; one insertion + one deletion record',
        () {
      final s = replaceWithSuggestion(
              _twoBlocks([text('hello')], [text('world')]),
              spanOf('p1', 3, 'p2', 2),
              'X',
              const {},
              _input)
          .document;
      expect(_textOf(s, 'p1'), 'helXlo');
      expect(_run(s, 'p1', 'X')!.attrs[insertionSuggestionAttr], _insId.value);
      expect(_run(s, 'p1', 'lo')!.attrs[deletionSuggestionAttr], _delId.value);
      expect(_textOf(s, 'p2'), 'world');
      expect(_run(s, 'p2', 'wo')!.attrs[deletionSuggestionAttr], _delId.value);
      final sugs = getSuggestions(s);
      expect(sugs.where((x) => x.kind == 'insertion').length, 1);
      expect(sugs.where((x) => x.kind == 'deletion').length, 1);
    });
  });

  group('replaceWithSuggestion — identity-preserving strike (#491)', () {
    test(
        'characters wholly OUTSIDE the strike range in a NON-start struck block keep their identity',
        () {
      final s0 = _twoBlocks([
        text('hello')
      ], [
        text('wo'),
        text('rld', {'italic': true})
      ]);
      final s1 = replaceWithSuggestion(
              s0, spanOf('p1', 3, 'p2', 2), 'X', const {}, _input)
          .document;
      expect(_textOf(s1, 'p2'), 'world');
      expect(_run(s1, 'p2', 'wo')!.attrs[deletionSuggestionAttr], _delId.value);
      final rld = _run(s1, 'p2', 'rld')!;
      expect(rld.attrs.containsKey(deletionSuggestionAttr), isFalse);
      expect(rld.attrs['italic'], true);
    });

    test(
        'the start block keeps its characters (#492): the untouched prefix AND the struck tail survive',
        () {
      final s0 = _twoBlocks([
        text('hel', {'bold': true}),
        text('lo')
      ], [
        text('world')
      ]);
      final s1 = replaceWithSuggestion(
              s0, spanOf('p1', 3, 'p2', 2), 'X', const {}, _input)
          .document;
      expect(_textOf(s1, 'p1'), 'helXlo');
    });

    test(
        'R1: a single-block replace keeps every untouched and struck character (#492 headline)',
        () {
      final s0 = _oneBlock([text('hello '), text('world')]);
      final s1 =
          replaceWithSuggestion(s0, _span(6, 11), 'earth', const {}, _input)
              .document;
      expect(_textOf(s1, 'p'), 'hello earthworld');
      expect(
          _run(s1, 'p', 'earth')!.attrs[insertionSuggestionAttr], _insId.value);
      expect(
          _run(s1, 'p', 'world')!.attrs[deletionSuggestionAttr], _delId.value);
    });
  });

  group('replaceWithSuggestion — collab identity', () {
    test(
        "R2: a peer's concurrent insert into an UNTOUCHED run survives merge after a single-block replace",
        () {},
        skip: 'Yjs-internal: two-peer Y.Doc update exchange (tw_doc replaces '
            'the Yjs-backed document)');
  });

  group('replaceWithSuggestion — offset-insert equivalence', () {
    test(
        'own-insertion at the START boundary: the strike DROPS that run, the insert lands at the seam',
        () {
      var s = _oneBlock([
        text('ab'),
        text('YY', {insertionSuggestionAttr: 'preIns'}),
        text('cdef'),
      ]);
      s = _seed(s, 'preIns', 'insertion', 'alice');
      final s1 =
          replaceWithSuggestion(s, _span(2, 6), 'X', const {}, _input).document;
      expect(_textOf(s1, 'p'), 'abXcdef');
      expect(_run(s1, 'p', 'X')!.attrs[insertionSuggestionAttr], 'preIns');
      expect(_run(s1, 'p', 'cd')!.attrs[deletionSuggestionAttr], _delId.value);
    });

    test(
        'oracle: the final inlineContent === strike-then-splice of the post-strike items',
        () {
      final actual = replaceWithSuggestion(
              _oneBlock([text('hello '), text('world')]),
              _span(6, 11),
              'earth',
              const {},
              _input)
          .document;
      final struckOnly = markDeletion(
              _oneBlock([text('hello '), text('world')]),
              _span(6, 11),
              const SuggestionMintInput(
                  id: _delId, author: 'alice', createdAt: _createdAt))
          .document;
      final (left, right) = splitInlineContentAtOffset(
          InlineContent(_itemsOf(struckOnly, 'p')), 6);
      final ReadonlyAttrs insertAttrs = {insertionSuggestionAttr: _insId.value};
      final oracle = mergeAdjacentTextItems(
          [...left, text('earth', insertAttrs), ...right]);
      expect([for (final i in _itemsOf(actual, 'p')) itemShape(i)],
          [for (final i in oracle) itemShape(i)]);
    });
  });

  group('replaceWithSuggestion — insertion coalescing', () {
    test(
        'reuses an adjacent same-author insertion id for the new run; writes NO new insertion record (deletion record IS written)',
        () {
      var s = _oneBlock([
        text('ab'),
        text('YY', {insertionSuggestionAttr: 'preIns'}),
        text('cdef'),
      ]);
      s = _seed(s, 'preIns', 'insertion', 'alice');
      s = replaceWithSuggestion(s, _span(4, 6), 'X', const {}, _input).document;
      final insRun = _itemsOf(s, 'p')
          .whereType<TextItem>()
          .firstWhere((i) => i.attrs[insertionSuggestionAttr] == 'preIns');
      expect(insRun.text, 'YYX');
      final sugs = getSuggestions(s);
      expect(sugs.any((x) => x.id == _insId), isFalse);
      expect(sugs.where((x) => x.kind == 'insertion').length, 1);
      expect(sugs.firstWhere((x) => x.kind == 'insertion').id,
          const SuggestionId('preIns'));
      final del = sugs.firstWhere((x) => x.kind == 'deletion');
      expect(del.id, _delId);
      expect(del.createdAt, _createdAt);
    });
  });

  group('replaceWithSuggestion — deletion coalescing', () {
    test(
        'reuses an adjacent same-author deletion id for the struck span; writes NO new deletion record',
        () {
      var s = _oneBlock([
        text('ab', {deletionSuggestionAttr: 'preDel'}),
        text('cdef'),
      ]);
      s = _seed(s, 'preDel', 'deletion', 'alice');
      s = replaceWithSuggestion(s, _span(2, 4), 'X', const {}, _input).document;
      expect(_run(s, 'p', 'cd')!.attrs[deletionSuggestionAttr], 'preDel');
      final sugs = getSuggestions(s);
      expect(sugs.any((x) => x.id == _delId), isFalse);
      expect(sugs.where((x) => x.kind == 'deletion').length, 1);
      expect(sugs.firstWhere((x) => x.kind == 'deletion').id,
          const SuggestionId('preDel'));
      expect(sugs.firstWhere((x) => x.kind == 'insertion').id, _insId);
    });
  });

  group('replaceWithSuggestion — accept the pair end-to-end', () {
    test(
        'accept insertion → X becomes plain; accept deletion → bcd removed for real ⇒ aXef',
        () {
      final replaced =
          replaceWithSuggestion(_oneBlock(), _span(1, 4), 'X', const {}, _input)
              .document;
      expect(_textOf(replaced, 'p'), 'aXbcdef');
      final afterIns = acceptSuggestion(replaced, _insId).document;
      expect(_textOf(afterIns, 'p'), 'aXbcdef');
      for (final it in _itemsOf(afterIns, 'p')) {
        expect(it.attrs.containsKey(insertionSuggestionAttr), isFalse);
      }
      final afterDel = acceptSuggestion(afterIns, _delId).document;
      expect(_textOf(afterDel, 'p'), 'aXef');
      expect(getSuggestions(afterDel), isEmpty);
    });
  });

  group('replaceWithSuggestion — reject the pair end-to-end', () {
    test(
        'reject insertion → X removed; reject deletion → bcd kept as plain text ⇒ original abcdef',
        () {
      final replaced =
          replaceWithSuggestion(_oneBlock(), _span(1, 4), 'X', const {}, _input)
              .document;
      final afterIns = rejectSuggestion(replaced, _insId).document;
      expect(_textOf(afterIns, 'p'), 'abcdef');
      expect(_run(afterIns, 'p', 'X'), isNull);
      final afterDel = rejectSuggestion(afterIns, _delId).document;
      expect(_textOf(afterDel, 'p'), 'abcdef');
      for (final it in _itemsOf(afterDel, 'p')) {
        expect(it.attrs.containsKey(deletionSuggestionAttr), isFalse);
      }
      expect(getSuggestions(afterDel), isEmpty);
    });
  });

  group('replaceWithSuggestion — atomicity (ONE undo unit)', () {
    test(
        'a single undo reverts BOTH the strike and the insert; the doc returns to abcdef with zero suggestions',
        () {
      final s0 = _oneBlock();
      final history = createHistory(s0);
      history.beginCapture();
      final replaced =
          replaceWithSuggestion(s0, _span(1, 4), 'X', const {}, _input);
      history.commit();
      final s1 = replaced.document;
      expect(_textOf(s1, 'p'), 'aXbcdef');
      expect(getSuggestions(s1).length, 2);
      expect(history.undo(), isNotNull);
      final s2 = freshState(s0);
      expect(_textOf(s2, 'p'), 'abcdef');
      expect(getSuggestions(s2), isEmpty);
      expect(history.canUndo, isFalse);
      expect(history.redo(), isNotNull);
      final s3 = freshState(s0);
      expect(_textOf(s3, 'p'), 'aXbcdef');
      expect(getSuggestions(s3).length, 2);
    });
  });

  group('replaceWithSuggestion — degenerate delegation', () {
    test('empty text behaves as a pure markDeletion (no insertion record)', () {
      final s =
          replaceWithSuggestion(_oneBlock(), _span(1, 4), '', const {}, _input)
              .document;
      expect(_textOf(s, 'p'), 'abcdef');
      final bcd = _itemsOf(s, 'p')
          .whereType<TextItem>()
          .firstWhere((i) => i.attrs[deletionSuggestionAttr] != null);
      expect(bcd.attrs[deletionSuggestionAttr], _delId.value);
      final sugs = getSuggestions(s);
      expect(sugs.length, 1);
      expect(sugs[0].kind, 'deletion');
      expect(sugs[0].id, _delId);
      final direct = markDeletion(
              _oneBlock(),
              _span(1, 4),
              const SuggestionMintInput(
                  id: _delId, author: 'alice', createdAt: _createdAt))
          .document;
      expect(_textOf(direct, 'p'), _textOf(s, 'p'));
    });

    test(
        'a collapsed span behaves as a pure mintInsertion (no deletion record)',
        () {
      final s = replaceWithSuggestion(
              _oneBlock(), _span(3, 3), 'XY', const {}, _input)
          .document;
      expect(_textOf(s, 'p'), 'abcXYdef');
      expect(_run(s, 'p', 'XY')!.attrs[insertionSuggestionAttr], _insId.value);
      final sugs = getSuggestions(s);
      expect(sugs.length, 1);
      expect(sugs[0].kind, 'insertion');
      expect(sugs[0].id, _insId);
    });
  });
}
