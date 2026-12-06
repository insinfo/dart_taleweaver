// Port of `state/ops/split-with-suggestion.test.ts`.
//
// Divergences: the record's `range` is read via `resolveSuggestionRange`
// (Dart's `SuggestionRecord` carries no range); the CRDT relpos-survival
// asserts are Yjs-internal (dropped; the behavioural guards are kept).
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

const _sid = SuggestionId('split-1');
const _input = SuggestionMintInput(id: _sid, author: 'alice', createdAt: 1000);
const _keyed = BreakSuggestion(insertionId: _sid);

State _oneBlock() => paragraphsDoc([
      ('p', [text('abcdef')])
    ]);

Position _pos(String b, int o) => Position(blockId: id(b), offset: o);

List<InlineItem> _items(State s, String b) => itemsOf(s, b) ?? const [];

BreakSuggestion? _break(State s, String b) =>
    getBlock(s, id(b))?.breakSuggestion;

String _text(State s, String b) =>
    _items(s, b).whereType<TextItem>().map((i) => i.text).join();

void main() {
  group(
      'splitWithSuggestion — mid split: real split + insertion tag + insertion record',
      () {
    test(
        "makes TWO real linked blocks; the new head's ¶ carries the insertion key; one insertion record",
        () {
      final s = splitWithSuggestion(
              _oneBlock(), _pos('p', 3), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, 'p2-0'), 'abc');
      expect(_break(s, 'p2-0'), _keyed);
      expect(_text(s, 'p'), 'def');
      expect(_break(s, 'p'), isNull);
      final h = getBlock(s, id('p2-0'))!;
      final n = getBlock(s, id('p'))!;
      expect(h.nextSiblingId, id('p'));
      expect(n.prevSiblingId, id('p2-0'));
      expect(h.parentId, n.parentId);
      final suggestions = getSuggestions(s);
      expect(suggestions.length, 1);
      final sug = suggestions[0];
      expect(sug.id, _sid);
      expect(sug.kind, 'insertion');
      expect(sug.author, 'alice');
      expect(sug.createdAt, 1000);
      expect(resolveSuggestionRange(s, _sid),
          SuggestionRange(start: _pos('p2-0', 3), end: _pos('p', 0)));
    });
  });

  group('splitWithSuggestion — offset invariant: no inline item is added', () {
    test(
        "both halves' inline lengths are exactly their text lengths; no embed anywhere",
        () {
      final s = splitWithSuggestion(
              _oneBlock(), _pos('p', 3), createTestAllocator('p2'), _input)
          .document;
      final n = getBlock(s, id('p'))!.inlineContent!;
      final t = getBlock(s, id('p2-0'))!.inlineContent!;
      expect(inlineContentLength(n), 3);
      expect(inlineContentLength(t), 3);
      expect([...n.items, ...t.items].any((i) => i is EmbedItem), isFalse);
    });
  });

  group(
      'splitWithSuggestion — split at END (offset = length), with newBlockInit',
      () {
    test(
        "the new head keeps all text and its ¶ is keyed; the empty tail p takes newBlockInit.type",
        () {
      final s = splitWithSuggestion(_oneBlock(), _pos('p', 6),
          createTestAllocator('p2'), _input, {'type': 'paragraph'}).document;
      expect(_text(s, 'p2-0'), 'abcdef');
      expect(_break(s, 'p2-0'), _keyed);
      expect(_break(s, 'p'), isNull);
      expect(_text(s, 'p'), '');
      expect(_items(s, 'p'), isEmpty);
      expect(getBlock(s, id('p'))!.type, 'paragraph');
      expect(getSuggestions(s).length, 1);
      expect(getSuggestions(s)[0].kind, 'insertion');
    });
  });

  group('splitWithSuggestion — split at START (offset 0)', () {
    test(
        'no special case: the new EMPTY head above carries the keyed ¶ (Word); p keeps the text and its id',
        () {
      final s = splitWithSuggestion(
              _oneBlock(), _pos('p', 0), createTestAllocator('p2'), _input)
          .document;
      expect(_items(s, 'p2-0'), isEmpty);
      expect(_break(s, 'p2-0'), _keyed);
      expect(getBlock(s, id('p2-0'))!.nextSiblingId, id('p'));
      expect(_text(s, 'p'), 'abcdef');
      expect(_break(s, 'p'), isNull);
      expect(getSuggestions(s).length, 1);
    });
  });

  group(
      'splitWithSuggestion — ONE undo entry (split + tag + record are one transaction)',
      () {
    test(
        'a single undo reverts the WHOLE op back to one block, no tag, no record',
        () {
      final s0 = _oneBlock();
      final history = createHistory(s0);
      history.beginCapture();
      final split = splitWithSuggestion(
          s0, _pos('p', 3), createTestAllocator('p2'), _input);
      history.commit();
      final s1 = split.document;
      expect(getBlock(s1, id('p2-0')), isNotNull);
      expect(getSuggestions(s1).length, 1);
      expect(_break(s1, 'p2-0'), _keyed);

      expect(history.undo(), isNotNull);
      final s2 = freshState(s0);
      expect(_text(s2, 'p'), 'abcdef');
      expect(getBlock(s2, id('p2-0')), isNull);
      expect(_break(s2, 'p'), isNull);
      expect(getSuggestions(s2), isEmpty);
    });
  });

  group('splitWithSuggestion — non-first block', () {
    test('splits the SECOND paragraph: correct siblings + insertion record',
        () {
      final d = paragraphsDoc([
        ('p1', [text('hello')]),
        ('p2', [text('world')]),
      ]);
      final s = splitWithSuggestion(
              d, _pos('p2', 2), createTestAllocator('p3'), _input)
          .document;
      expect(_text(s, 'p3-0'), 'wo');
      expect(_text(s, 'p2'), 'rld');
      expect(_break(s, 'p3-0'), _keyed);
      expect(_break(s, 'p1'), isNull);
      expect(_break(s, 'p2'), isNull);
      final p1 = getBlock(s, id('p1'))!;
      final p2 = getBlock(s, id('p2'))!;
      final np = getBlock(s, id('p3-0'))!;
      expect(p1.nextSiblingId, id('p3-0'));
      expect(np.prevSiblingId, id('p1'));
      expect(np.nextSiblingId, id('p2'));
      expect(p2.prevSiblingId, id('p3-0'));
      expect(np.parentId, p1.parentId);
      final suggestions = getSuggestions(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].id, _sid);
    });
  });

  group(
      "splitWithSuggestion — character survival: block N's left half keeps its characters",
      () {
    test(
        "N's surviving characters keep their CRDT identity after a mid-run suggested split (behavioural guards only)",
        () {
      final s = splitWithSuggestion(
              _oneBlock(), _pos('p', 3), createTestAllocator('p2'), _input)
          .document;
      expect(_text(s, 'p2-0'), 'abc');
      expect(_text(s, 'p'), 'def');
      expect(_break(s, 'p2-0'), _keyed);
      expect(getSuggestions(s).length, 1);
    });
  });
}
