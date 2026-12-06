// Port of `state/ops/resolve-break-suggestion.test.ts` and
// `state/ops/resolve-all-break.test.ts` (merged: same fixtures).
//
// Divergences:
// - no implicit final section: the "body" is the root's children
//   (upstream `finalSectionOf(s)` children);
// - upstream `getSuggestions` (records joined with live ranges) is
//   `getResolvedSuggestions`; a ¶-key-only suggestion has no text range, so
//   the record counts read the raw `getSuggestions` table;
// - History is capture-based (`beginCoalescedCapture` / `commit()`), and a
//   post-undo document is read via `freshDocument`.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

const alice = 'alice';
const splitId = SuggestionId('split-1');
const splitInput =
    SuggestionMintInput(id: splitId, author: alice, createdAt: 1000);
const joinId = SuggestionId('join-1');
const joinInput =
    SuggestionMintInput(id: joinId, author: alice, createdAt: 2000);
const insId = SuggestionId('ins-1');
const insInput = SuggestionMintInput(id: insId, author: alice, createdAt: 3000);

SuggestionMintInput mint(String id, int at) =>
    SuggestionMintInput(id: SuggestionId(id), author: alice, createdAt: at);

Position pos(String b, int o) => Position(blockId: BlockId(b), offset: o);

/// doc > [ p(<chars>) ].
State oneBlock([String chars = 'abcdef']) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text(chars)])),
    ]);

/// doc > [ p1("abc"), p2("def") ].
State twoBlocks() => buildDocument(rootId: 'doc', blocks: [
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

List<InlineItem> itemsOf(State s, String id) =>
    getBlock(s, BlockId(id))?.inlineContent?.items ?? const [];

String textOf(State s, String id) =>
    itemsOf(s, id).whereType<TextItem>().map((t) => t.text).join();

bool hasBreakTag(State s, String id) =>
    getBlock(s, BlockId(id))?.breakSuggestion != null;

/// The body paragraph ids (the root's children), in document order.
List<String> bodyBlockIds(State s) {
  final out = <String>[];
  BlockId? id = getBlock(s, s.rootId)?.firstChildId;
  for (var guard = 0; id != null && guard < 100; guard++) {
    out.add(id.value);
    id = getBlock(s, id)?.nextSiblingId;
  }
  return out;
}

bool anyBreakTag(State s) => bodyBlockIds(s).any((id) => hasBreakTag(s, id));

int inlineLen(State s, String id) => itemsOf(s, id)
    .fold(0, (n, it) => n + (it is TextItem ? it.text.length : 1));

Object? nextOf(State s, String id) => getBlock(s, BlockId(id))?.nextSiblingId;
Object? prevOf(State s, String id) => getBlock(s, BlockId(id))?.prevSiblingId;

int recordCount(State s) => getSuggestions(s).length;

/// Three consecutive suggested splits over "ABCD":
/// p2-0="A" | p2-1="B" | p2-2="C" | p="D", the first three ¶s keyed.
(State, List<String>) threeConsecutiveSplits() {
  final alloc = createTestAllocator('p2');
  var s = oneBlock('ABCD');
  s = splitWithSuggestion(s, pos('p', 1), alloc, mint('split-3', 100)).state;
  s = splitWithSuggestion(s, pos('p', 1), alloc, mint('split-2', 200)).state;
  s = splitWithSuggestion(s, pos('p', 1), alloc, mint('split-1', 300)).state;
  return (s, ['p2-0', 'p2-1', 'p2-2', 'p']);
}

void main() {
  // ─── resolve-break-suggestion.test.ts ───────────────────────────────────

  group('resolve break — SPLIT ACCEPT (keep split)', () {
    test('deletes the tag, keeps TWO blocks, removes the record, chain intact',
        () {
      final seeded = splitWithSuggestion(
              oneBlock(), pos('p', 3), createTestAllocator('p2'), splitInput)
          .state;
      expect(hasBreakTag(seeded, 'p2-0'), isTrue);
      expect(recordCount(seeded), 1);
      expect(getSuggestions(seeded).single.kind, 'insertion');

      final s = acceptSuggestion(seeded, splitId).state;
      expect(hasBreakTag(s, 'p2-0'), isFalse);
      expect(textOf(s, 'p2-0'), 'abc');
      expect(textOf(s, 'p'), 'def');
      expect(bodyBlockIds(s).length, 2);
      expect(nextOf(s, 'p2-0'), 'p');
      expect(prevOf(s, 'p'), 'p2-0');
      expect(recordCount(s), 0);
    });
  });

  group('resolve break — SPLIT REJECT (merge / undo the split)', () {
    test("deletes ¶H → ONE block 'abcdef' that keeps p's id, key + record gone",
        () {
      final seeded = splitWithSuggestion(
              oneBlock(), pos('p', 3), createTestAllocator('p2'), splitInput)
          .state;
      final s = rejectSuggestion(seeded, splitId).state;
      expect(textOf(s, 'p'), 'abcdef');
      expect(hasBreakTag(s, 'p'), isFalse);
      expect(getBlock(s, const BlockId('p2-0')), isNull);
      expect(bodyBlockIds(s), ['p']);
      expect(getBlock(s, s.rootId)?.firstChildId, 'p');
      expect(getBlock(s, s.rootId)?.lastChildId, 'p');
      expect(nextOf(s, 'p'), isNull);
      expect(recordCount(s), 0);
    });
  });

  group('resolve break — JOIN ACCEPT (do the join / merge)', () {
    test(
        "deletes ¶p1 → ONE block 'abcdef' that keeps p2's id, key + record gone",
        () {
      final seeded =
          markParagraphMarkDeletion(twoBlocks(), const BlockId('p1'), joinInput)
              .state;
      expect(hasBreakTag(seeded, 'p1'), isTrue);
      expect(recordCount(seeded), 1);
      expect(getSuggestions(seeded).single.kind, 'deletion');
      expect(bodyBlockIds(seeded).length, 2);

      final s = acceptSuggestion(seeded, joinId).state;
      expect(textOf(s, 'p2'), 'abcdef');
      expect(hasBreakTag(s, 'p2'), isFalse);
      expect(getBlock(s, const BlockId('p1')), isNull);
      expect(bodyBlockIds(s), ['p2']);
      expect(getBlock(s, s.rootId)?.firstChildId, 'p2');
      expect(nextOf(s, 'p2'), isNull);
      expect(recordCount(s), 0);
    });
  });

  group('resolve break — JOIN REJECT (keep split)', () {
    test("deletes the tag, keeps TWO blocks 'abc' | 'def', removes the record",
        () {
      final seeded =
          markParagraphMarkDeletion(twoBlocks(), const BlockId('p1'), joinInput)
              .state;
      final s = rejectSuggestion(seeded, joinId).state;
      expect(hasBreakTag(s, 'p1'), isFalse);
      expect(textOf(s, 'p1'), 'abc');
      expect(textOf(s, 'p2'), 'def');
      expect(bodyBlockIds(s).length, 2);
      expect(nextOf(s, 'p1'), 'p2');
      expect(prevOf(s, 'p2'), 'p1');
      expect(recordCount(s), 0);
    });
  });

  group('resolve break — text-run resolution still works alongside', () {
    test(
        'a plain text-run insertion accept-strips correctly (no break interference)',
        () {
      final seeded =
          mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
              .state;
      expect(recordCount(seeded), 1);
      final accepted = acceptSuggestion(seeded, insId).state;
      expect(textOf(accepted, 'p'), 'abcXYdef');
      expect(
          itemsOf(accepted, 'p')
              .whereType<TextItem>()
              .any((it) => it.attrs.containsKey(insertionSuggestionAttr)),
          isFalse);
      expect(recordCount(accepted), 0);
    });

    test('a plain text-run insertion reject-drops correctly', () {
      final seeded =
          mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
              .state;
      final rejected = rejectSuggestion(seeded, insId).state;
      expect(textOf(rejected, 'p'), 'abcdef');
      expect(recordCount(rejected), 0);
    });
  });

  group('resolve break — UNDOABLE (the resolve is one undo step)', () {
    test(
        'resolving a split-reject (a merge) is one undo step that restores the split',
        () {
      final seeded = splitWithSuggestion(
              oneBlock(), pos('p', 3), createTestAllocator('p2'), splitInput)
          .state;
      final h = createHistory(seeded);
      expect(h.canUndo, isFalse);
      h.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
      final resolved = rejectSuggestion(seeded, splitId);
      h.commit();
      expect(textOf(resolved.state, 'p'), 'abcdef');
      expect(recordCount(resolved.state), 0);
      expect(h.canUndo, isTrue);
      final u = h.undo()!;
      final undone = freshDocument(resolved.state, u.dirtyIds);
      expect(getSuggestions(undone).map((x) => x.id).toList(), [splitId]);
      expect(textOf(undone, 'p'), 'def');
    });
  });

  // ─── resolve-all-break.test.ts ──────────────────────────────────────────

  group(
      'resolveAll break — THE CASCADE: rejectAll over 3 consecutive splits → ONE block',
      () {
    test("merges the whole run back into ONE block 'ABCD'", () {
      final (seeded, ids) = threeConsecutiveSplits();
      expect(bodyBlockIds(seeded), ids);
      expect(hasBreakTag(seeded, 'p'), isFalse);
      expect(hasBreakTag(seeded, 'p2-2'), isTrue);
      expect(hasBreakTag(seeded, 'p2-1'), isTrue);
      expect(hasBreakTag(seeded, 'p2-0'), isTrue);
      expect(recordCount(seeded), 3);

      final s = rejectAll(seeded).state;
      expect(bodyBlockIds(s), ['p']);
      expect(textOf(s, 'p'), 'ABCD');
      expect(inlineLen(s, 'p'), 4);
      expect(getBlock(s, s.rootId)?.firstChildId, 'p');
      expect(getBlock(s, s.rootId)?.lastChildId, 'p');
      expect(nextOf(s, 'p'), isNull);
      for (final id in ['p2-0', 'p2-1', 'p2-2']) {
        expect(getBlock(s, BlockId(id)), isNull);
      }
      expect(anyBreakTag(s), isFalse);
      expect(recordCount(s), 0);
    });
  });

  group(
      'resolveAll break — acceptAll over 3 consecutive splits → keeps all splits',
      () {
    test('deletes every tag but keeps FOUR well-linked blocks A|B|C|D', () {
      final (seeded, _) = threeConsecutiveSplits();
      final s = acceptAll(seeded).state;
      final body = bodyBlockIds(s);
      expect(body.length, 4);
      expect(body.map((id) => textOf(s, id)).toList(), ['A', 'B', 'C', 'D']);
      expect(anyBreakTag(s), isFalse);
      expect(recordCount(s), 0);
      for (var i = 0; i < body.length; i++) {
        expect(nextOf(s, body[i]), i + 1 < body.length ? body[i + 1] : null);
        expect(prevOf(s, body[i]), i > 0 ? body[i - 1] : null);
      }
      expect(getBlock(s, s.rootId)?.firstChildId, body.first);
      expect(getBlock(s, s.rootId)?.lastChildId, body.last);
    });
  });

  group('resolveAll break — JOIN mark', () {
    State seededJoin() => markParagraphMarkDeletion(
            twoBlocks(), const BlockId('p1'), mint('join-1', 400))
        .state;

    test("acceptAll over a JOIN → deletes ¶p1: ONE block 'abcdef' with p2's id",
        () {
      final seeded = seededJoin();
      expect(hasBreakTag(seeded, 'p1'), isTrue);
      expect(getSuggestions(seeded).first.kind, 'deletion');
      final s = acceptAll(seeded).state;
      expect(bodyBlockIds(s).length, 1);
      expect(textOf(s, 'p2'), 'abcdef');
      expect(getBlock(s, const BlockId('p1')), isNull);
      expect(hasBreakTag(s, 'p2'), isFalse);
      expect(nextOf(s, 'p2'), isNull);
      expect(getBlock(s, s.rootId)?.lastChildId, 'p2');
      expect(recordCount(s), 0);
    });

    test("rejectAll over a JOIN → keeps the split (TWO blocks 'abc' | 'def')",
        () {
      final s = rejectAll(seededJoin()).state;
      expect(bodyBlockIds(s), ['p1', 'p2']);
      expect(textOf(s, 'p1'), 'abc');
      expect(textOf(s, 'p2'), 'def');
      expect(hasBreakTag(s, 'p1'), isFalse);
      expect(nextOf(s, 'p1'), 'p2');
      expect(prevOf(s, 'p2'), 'p1');
      expect(recordCount(s), 0);
    });
  });

  group(
      'resolveAll break — MIXED break + text-run resolution in one bulk resolve',
      () {
    test(
        'rejectAll: split merges, join keeps two blocks, text-run insertion dropped',
        () {
      var s = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'a', lastChildId: 'c'),
        buildBlock(
            id: 'a',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'b',
            inlineContent: inlineContent([text('hello')])),
        buildBlock(
            id: 'b',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'a',
            nextSiblingId: 'c',
            inlineContent: inlineContent([text('foo')])),
        buildBlock(
            id: 'c',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'b',
            inlineContent: inlineContent([text('bar'), embed('tab')])),
      ]);
      s = splitWithSuggestion(
              s, pos('a', 2), createTestAllocator('a2'), mint('split-x', 10))
          .state;
      s = markParagraphMarkDeletion(s, const BlockId('b'), mint('join-x', 20))
          .state;
      s = mintInsertion(s, pos('b', 0), 'INS', const {}, mint('ins-x', 30))
          .state;
      s = mintInsertion(s, pos('a', 0), 'PRE', const {}, mint('ins-a', 40))
          .state;
      expect(recordCount(s), 4);

      final out = rejectAll(s).state;
      expect(textOf(out, 'a'), 'hello');
      expect(getBlock(out, const BlockId('a2-0')), isNull);
      expect(nextOf(out, 'b'), 'c');
      expect(prevOf(out, 'c'), 'b');
      expect(textOf(out, 'b'), 'foo');
      expect(textOf(out, 'c'), 'bar');
      expect(
          itemsOf(out, 'c')
              .whereType<EmbedItem>()
              .any((it) => it.embedType == 'tab'),
          isTrue);
      expect(anyBreakTag(out), isFalse);
      expect(recordCount(out), 0);
      expect(bodyBlockIds(out), ['a', 'b', 'c']);
    });
  });

  group('resolveAll break — TQ-1: split at offset 0 + middle-of-doc pair', () {
    test(
        "(a) split at offset 0 → the new EMPTY head above carries the keyed ¶ (Word); rejectAll → ONE block 'abcdef' with p's id",
        () {
      final seeded = splitWithSuggestion(
              oneBlock(), pos('p', 0), createTestAllocator('z'), mint('s0', 1))
          .state;
      expect(textOf(seeded, 'z-0'), '');
      final tag = getBlock(seeded, const BlockId('z-0'))?.breakSuggestion;
      expect(tag?.insertionId, const SuggestionId('s0'));
      expect(tag?.deletionId, isNull);
      expect(textOf(seeded, 'p'), 'abcdef');

      final s = rejectAll(seeded).state;
      expect(bodyBlockIds(s), ['p']);
      expect(textOf(s, 'p'), 'abcdef');
      expect(anyBreakTag(s), isFalse);
      expect(recordCount(s), 0);
    });

    test(
        '(b) a split/join pair in the MIDDLE of a 4-block doc resolves only that pair',
        () {
      var s = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'top',
            lastChildId: 'bot'),
        buildBlock(
            id: 'top',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'm1',
            inlineContent: inlineContent([text('X')])),
        buildBlock(
            id: 'm1',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'top',
            nextSiblingId: 'm2',
            inlineContent: inlineContent([text('mm')])),
        buildBlock(
            id: 'm2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'm1',
            nextSiblingId: 'bot',
            inlineContent: inlineContent([text('nn')])),
        buildBlock(
            id: 'bot',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'm2',
            inlineContent: inlineContent([text('Y')])),
      ]);
      s = markParagraphMarkDeletion(s, const BlockId('m1'), mint('jm', 5))
          .state;
      final out = acceptAll(s).state;
      expect(textOf(out, 'm2'), 'mmnn');
      expect(getBlock(out, const BlockId('m1')), isNull);
      expect(textOf(out, 'top'), 'X');
      expect(textOf(out, 'bot'), 'Y');
      expect(bodyBlockIds(out), ['top', 'm2', 'bot']);
      expect(nextOf(out, 'top'), 'm2');
      expect(nextOf(out, 'm2'), 'bot');
      expect(prevOf(out, 'bot'), 'm2');
      expect(anyBreakTag(out), isFalse);
      expect(recordCount(out), 0);
    });
  });

  group('resolveAll break — UNDOABLE + identity no-op', () {
    test(
        'a break-cascade rejectAll is ONE undo step that restores the splits and their records',
        () {
      final (seeded, _) = threeConsecutiveSplits();
      final before = recordCount(seeded);
      final h = createHistory(seeded);
      expect(h.canUndo, isFalse);
      h.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
      final resolved = rejectAll(seeded);
      h.commit();
      expect(textOf(resolved.state, 'p'), 'ABCD');
      expect(recordCount(resolved.state), 0);
      expect(h.canUndo, isTrue);
      final u = h.undo()!;
      expect(recordCount(freshDocument(resolved.state, u.dirtyIds)), before);
      expect(h.canUndo, isFalse);
    });

    test(
        'acceptAll / rejectAll on a doc with no suggestions returns the input state (identity)',
        () {
      final s0 = oneBlock('ABCD');
      expect(identical(acceptAll(s0).state, s0), isTrue);
      expect(identical(rejectAll(s0).state, s0), isTrue);
    });
  });
}
