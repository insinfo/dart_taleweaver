// Port of `state/ops/split-over-selection.test.ts`
// (`splitWithSuggestionOverSelection`).
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/insert.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/split.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';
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

Span _span(int s, int e) => spanOf('p', s, 'p', e);

List<InlineItem> _items(State s, String b) => itemsOf(s, b) ?? const [];

String _text(State s, String b) =>
    _items(s, b).whereType<TextItem>().map((i) => i.text).join();

/// `p` has no key and its previous sibling (the new head) carries the split's
/// insertion key on its ¶.
bool _splitKeyedBefore(State s, String b) {
  final block = getBlock(s, id(b));
  final prev = block?.prevSiblingId;
  return block?.breakSuggestion == null &&
      prev != null &&
      getBlock(s, prev)?.breakSuggestion?.insertionId == _insId;
}

String _head(State s) {
  final prev = getBlock(s, id('p'))?.prevSiblingId;
  if (prev == null) throw StateError('expected a split head before p');
  return prev.value;
}

TextItem? _run(State s, String b, String t) =>
    _items(s, b).whereType<TextItem>().where((i) => i.text == t).firstOrNull;

State _seedInsertionRecord(State d, String insId, String author) {
  // A `Set<BlockId>`-returning mutation hands back extra dirty ids.
  Set<BlockId> write(TwDoc doc) {
    writeSuggestionRecordInTx(
        doc,
        SuggestionRecord(
            id: SuggestionId(insId),
            kind: 'insertion',
            author: author,
            createdAt: 100));
    return {d.rootId};
  }

  return applyOperation(d, write).document;
}

void main() {
  group(
      'splitWithSuggestionOverSelection — single-block soft-delete + suggested split',
      () {
    test(
        "strikes the selection (stays) and splits after it: N='abcd'(cd struck), N+1='ef' (¶N keyed); deletion+insertion share createdAt",
        () {
      final s = splitWithSuggestionOverSelection(
              _oneBlock(), _span(2, 4), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'abcd');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(
          _run(s, _head(s), 'cd')!.attrs[deletionSuggestionAttr], _delId.value);
      expect(_text(s, 'p'), 'ef');
      expect(_items(s, 'p').any((i) => i is EmbedItem), isFalse);
      final h = getBlock(s, id(_head(s)))!;
      expect(h.nextSiblingId, id('p'));
      expect(h.parentId, getBlock(s, id('p'))!.parentId);
      final suggestions = getSuggestions(s);
      expect(suggestions.length, 2);
      final del = suggestions.firstWhere((x) => x.kind == 'deletion');
      final ins = suggestions.firstWhere((x) => x.kind == 'insertion');
      expect(del.id, _delId);
      expect(ins.id, _insId);
      expect(del.createdAt, _createdAt);
      expect(ins.createdAt, _createdAt);
    });

    test(
        "select to END 'ab[cdef]': N keeps all text (cd..f struck), N+1 empty (¶N keyed)",
        () {
      final s = splitWithSuggestionOverSelection(
              _oneBlock(), _span(2, 6), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'abcdef');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(_run(s, _head(s), 'cdef')!.attrs[deletionSuggestionAttr],
          _delId.value);
      expect(_text(s, 'p'), '');
      expect(_items(s, 'p'), isEmpty);
    });

    test(
        "select from START '[abcd]ef': N = 'abcd'(struck), N+1 = 'ef' (¶N keyed)",
        () {
      final s = splitWithSuggestionOverSelection(
              _oneBlock(), _span(0, 4), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'abcd');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(_run(s, _head(s), 'abcd')!.attrs[deletionSuggestionAttr],
          _delId.value);
      expect(_text(s, 'p'), 'ef');
    });
  });

  group('splitWithSuggestionOverSelection — atomicity (ONE undo unit)', () {
    test(
        'a single undo reverts the strike + the split + both records back to one block',
        () {
      final s0 = _oneBlock();
      final history = createHistory(s0);
      history.beginCapture();
      final r = splitWithSuggestionOverSelection(
          s0, _span(2, 4), createTestAllocator('p2'), _input);
      history.commit();
      final s1 = r.document;
      expect(getSuggestions(s1).length, 2);
      expect(_splitKeyedBefore(s1, 'p'), isTrue);

      expect(history.undo(), isNotNull);
      final s2 = freshState(s0);
      expect(_text(s2, 'p'), 'abcdef');
      expect(getBlock(s2, id('p'))!.prevSiblingId, isNull);
      expect(_splitKeyedBefore(s2, 'p'), isFalse);
      expect(getSuggestions(s2), isEmpty);
      expect(history.canUndo, isFalse);
    });
  });

  group(
      'splitWithSuggestionOverSelection — own-insertion-in-range (post-strike offset proof)',
      () {
    test(
        "the strike REMOVES the author's own pending insertion (shortening N); the split still lands after the unstruck tail",
        () {
      var s = _oneBlock([
        text('ab'),
        text('XY', {insertionSuggestionAttr: 'preIns'}),
        text('cdef'),
      ]);
      s = _seedInsertionRecord(s, 'preIns', 'alice');
      s = splitWithSuggestionOverSelection(
              s, _span(2, 6), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'abcd');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(
          _run(s, _head(s), 'cd')!.attrs[deletionSuggestionAttr], _delId.value);
      expect(_text(s, 'p'), 'ef');
    });

    test(
        'the ENTIRE selection is own pending insertions: NOTHING is tagged, so NO deletion record (only the insertion record); the split still lands after the unstruck tail',
        () {
      var s = _oneBlock([
        text('ab'),
        text('XY', {insertionSuggestionAttr: 'preIns'}),
        text('ef'),
      ]);
      s = _seedInsertionRecord(s, 'preIns', 'alice');
      s = splitWithSuggestionOverSelection(
              s, _span(2, 4), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'ab');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(_text(s, 'p'), 'ef');
      final suggestions = getSuggestions(s);
      expect(suggestions.any((x) => x.kind == 'deletion' && x.id == _delId),
          isFalse);
      expect(suggestions.firstWhere((x) => x.id == _insId).kind, 'insertion');
    });
  });

  group(
      'splitWithSuggestionOverSelection — collapsed-after-normalization fallback',
      () {
    test(
        'a collapsed span behaves as a pure suggested split (insertion record only, no deletion)',
        () {
      final s = splitWithSuggestionOverSelection(
              _oneBlock(), _span(3, 3), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, _head(s)), 'abc');
      expect(_splitKeyedBefore(s, 'p'), isTrue);
      expect(_text(s, 'p'), 'def');
      final suggestions = getSuggestions(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].id, _insId);
    });
  });

  group(
      'splitWithSuggestionOverSelection — span endpoint inside a surrogate pair',
      () {
    test(
        '"ab😀cd" [1,3) is snapped ONCE to [1,4): the strike and the split share the cut',
        () {
      final d = _oneBlock([text('ab😀cd')]);
      final r = splitWithSuggestionOverSelection(
          d, _span(1, 3), createTestAllocator(), _input);
      final s = r.document;
      final h = getBlock(s, id(_head(s)))!;
      List<String> texts(String b) =>
          [for (final i in _items(s, b)) i is TextItem ? i.text : '|'];
      expect(texts(_head(s)), ['a', 'b😀']);
      expect(h.breakSuggestion, const BreakSuggestion(insertionId: _insId));
      expect(h.inlineContent!.items[1].attrs,
          {deletionSuggestionAttr: _delId.value});
      expect(texts('p'), ['cd']);
    });
  });
}
