// Port of `state/ops/mark-block-join.test.ts` (`markParagraphMarkDeletion`).
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/state_ops_flow_helpers.dart';

const _sid = SuggestionId('join-1');
const _input = SuggestionMintInput(id: _sid, author: 'alice', createdAt: 2000);

State _twoBlocks() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('abc')])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: inlineContent([text('def')])),
    ]);

BreakSuggestion? _breakOf(State s, String b) =>
    getBlock(s, id(b))?.breakSuggestion;

/// Upstream `getSuggestions` (records joined with their scanned ranges).
List<ResolvedSuggestion> _suggestions(State s) => getResolvedSuggestions(s);

List<String> _present(State s, List<String> ids) => [
      for (final b in ids)
        if (getBlock(s, id(b)) != null) b
    ];

/// doc → [p (text), container c, after]; ¶p is the unit before the container.
State _beforeContainer(String pText) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'after'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'c',
          inlineContent:
              inlineContent(pText.isEmpty ? const [] : [text(pText)])),
      buildBlock(
          id: 'c',
          type: 'container',
          parentId: 'doc',
          prevSiblingId: 'p',
          nextSiblingId: 'after',
          firstChildId: 'cc',
          lastChildId: 'cc'),
      buildBlock(
          id: 'cc',
          type: 'paragraph',
          parentId: 'c',
          inlineContent: inlineContent([text('x')])),
      buildBlock(
          id: 'after',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'c',
          inlineContent: inlineContent(const [])),
    ]);

void main() {
  group(
      'markParagraphMarkDeletion — basic join mark: no merge + deletion tag + deletion record',
      () {
    test(
        'keeps both blocks SEPARATE; second block gets the deletion tag; one deletion record; range round-trips',
        () {
      final result = markParagraphMarkDeletion(_twoBlocks(), id('p1'), _input);
      final s = result.document;
      expect(_present(s, ['p1', 'p2']), ['p1', 'p2']);
      final p1 = getBlock(s, id('p1'))!;
      final p2 = getBlock(s, id('p2'))!;
      expect(p1.nextSiblingId, id('p2'));
      expect(p2.prevSiblingId, id('p1'));
      expect(p2.parentId, p1.parentId);
      expect(textOf(s, 'p1'), 'abc');
      expect(_breakOf(s, 'p1'), const BreakSuggestion(deletionId: _sid));
      expect(textOf(s, 'p2'), 'def');
      expect(_breakOf(s, 'p2'), isNull);
      expect(result.removedBoundary, isNull);
      final sugs = _suggestions(s);
      expect(sugs.length, 1);
      final sug = sugs[0];
      expect(sug.id, _sid);
      expect(sug.kind, 'deletion');
      expect(sug.author, 'alice');
      expect(sug.createdAt, 2000);
      expect(
          sug.range,
          SuggestionRange(
            start: Position(blockId: id('p1'), offset: 3),
            end: Position(blockId: id('p2'), offset: 0),
          ));
    });
  });

  group('markParagraphMarkDeletion — offset invariant: no inline item is added',
      () {
    test("both blocks' inline lengths are unchanged; no embed anywhere", () {
      final s =
          markParagraphMarkDeletion(_twoBlocks(), id('p1'), _input).document;
      final n = getBlock(s, id('p1'))!.inlineContent!;
      final r = getBlock(s, id('p2'))!.inlineContent!;
      expect(inlineContentLength(n), 3);
      expect(inlineContentLength(r), 3);
      expect([...n.items, ...r.items].any((it) => it is EmbedItem), isFalse);
    });
  });

  group(
      'markParagraphMarkDeletion — ONE undo entry (tag + record are one transaction)',
      () {
    test(
        'a single undo reverts the WHOLE op back to clean abc|def, no tag, no record',
        () {
      final s0 = _twoBlocks();
      final history = createHistory(s0);
      history.beginCapture();
      final join = markParagraphMarkDeletion(s0, id('p1'), _input);
      history.commit();
      final s1 = join.document;
      expect(_suggestions(s1).length, 1);
      expect(_breakOf(s1, 'p1'), const BreakSuggestion(deletionId: _sid));
      final undone = history.undo();
      expect(undone, isNotNull);
      final s2 = freshState(s0);
      expect(textOf(s2, 'p1'), 'abc');
      expect(textOf(s2, 'p2'), 'def');
      expect(_breakOf(s2, 'p1'), isNull);
      expect(_suggestions(s2).length, 0);
      expect(getSuggestions(s2), isEmpty);
    });
  });

  group('markParagraphMarkDeletion — no-op on a ¶ accepting would keep', () {
    test(
        "the flow's FINAL ¶ is an identity no-op: same state ref, no record, no tag",
        () {
      final d = _twoBlocks();
      final r = markParagraphMarkDeletion(d, id('p2'), _input);
      expect(identical(r.document, d), isTrue);
      expect(getSuggestions(r.document), isEmpty);
      expect(_breakOf(r.document, 'p1'), isNull);
      expect(_breakOf(r.document, 'p2'), isNull);
    });

    test('marking a MISSING block is an identity no-op', () {
      final d = _twoBlocks();
      final r = markParagraphMarkDeletion(d, id('nope'), _input);
      expect(identical(r.document, d), isTrue);
      expect(getSuggestions(r.document), isEmpty);
    });

    test(
        'a NON-empty ¶ before a container is never keyed (accepting would keep it: the final-projection check)',
        () {
      final d = _beforeContainer('def');
      final r = markParagraphMarkDeletion(d, id('p'), _input);
      expect(identical(r.document, d), isTrue);
      expect(getSuggestions(r.document), isEmpty);
    });

    test(
        'an EMPTY ¶ before a container is a tracked ¶ deletion; accept removes the paragraph',
        () {
      final r =
          markParagraphMarkDeletion(_beforeContainer(''), id('p'), _input);
      expect(
          _breakOf(r.document, 'p'), const BreakSuggestion(deletionId: _sid));
      expect(
          _suggestions(r.document)[0].range,
          SuggestionRange(
            start: Position(blockId: id('p'), offset: 0),
            end: Position(blockId: id('p'), offset: 0),
          ));
      final accepted = acceptSuggestion(r.document, _sid).document;
      expect(getBlock(accepted, id('p')), isNull);
      expect(getSuggestions(accepted), isEmpty);
    });

    test("the flow's final ¶ right after a container is never keyed (I2)", () {
      final d = _beforeContainer('def');
      expect(
          identical(
              markParagraphMarkDeletion(d, id('after'), _input).document, d),
          isTrue);
    });

    test(
        "leaves an existing trailing embed on block N untouched (the key goes on N's own ¶ entry)",
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('ab'), embed('tab')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([text('def')])),
      ]);
      final r = markParagraphMarkDeletion(d, id('p1'), _input);
      final items = itemsOf(r.document, 'p1')!;
      expect(items.length, 2);
      expect(items[1], isA<EmbedItem>());
      expect(
          _breakOf(r.document, 'p1'), const BreakSuggestion(deletionId: _sid));
    });
  });

  group('markParagraphMarkDeletion — multi-block: key the ¶ between p2 and p3',
      () {
    test(
        'the key lands on ¶p2 (its own entry); p1/p3 untouched; one deletion record',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p3'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([text('one')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            nextSiblingId: 'p3',
            inlineContent: inlineContent([text('two')])),
        buildBlock(
            id: 'p3',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p2',
            inlineContent: inlineContent([text('three')])),
      ]);
      final s = markParagraphMarkDeletion(d, id('p2'), _input).document;
      expect(_breakOf(s, 'p2'), const BreakSuggestion(deletionId: _sid));
      expect(_breakOf(s, 'p1'), isNull);
      expect(_breakOf(s, 'p3'), isNull);
      expect(textOf(s, 'p1'), 'one');
      expect(textOf(s, 'p2'), 'two');
      expect(textOf(s, 'p3'), 'three');
      expect(_present(s, ['p1', 'p2', 'p3']), ['p1', 'p2', 'p3']);
      final sugs = _suggestions(s);
      expect(sugs.length, 1);
      expect(sugs[0].kind, 'deletion');
      expect(sugs[0].id, _sid);
    });
  });
}
