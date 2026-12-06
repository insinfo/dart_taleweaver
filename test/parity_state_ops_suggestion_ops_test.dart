// Port of `state/ops/suggestion-ops.test.ts`.
//
// Divergences:
// - upstream `getSuggestions` (records joined with live ranges) is
//   `getResolvedSuggestions` in the Dart port;
// - History is capture-based: `beginEntry`/`commit(result)` map to
//   `beginCoalescedCapture`/`commit()`, and a post-undo document is read via
//   `freshDocument(state, result.dirtyIds)`;
// - the CRDT-identity cases (#491 D1–D3, #484 U1–U3 `survives`) are Yjs-only:
//   the layout half of each case is ported, the relative-position half is not.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

const sid1 = SuggestionId('s1');
const input = SuggestionMintInput(id: sid1, author: 'alice', createdAt: 1000);

State oneBlock([InlineContent? items]) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: items ?? inlineContent([text('abcdef')])),
    ]);

State twoBlocks(InlineContent items1, InlineContent items2) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: items1),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p1',
          inlineContent: items2),
    ]);

Position pos(String b, int o) => Position(blockId: BlockId(b), offset: o);
Span span(int start, int end) => createSpan(pos('p', start), pos('p', end));

List<InlineItem> itemsOf(State s, String b) =>
    getBlock(s, BlockId(b))?.inlineContent?.items ?? const [];
List<InlineItem> pItems(State s) => itemsOf(s, 'p');
String pText(State s) =>
    pItems(s).whereType<TextItem>().map((t) => t.text).join();
String textOf(State s, String b) =>
    itemsOf(s, b).whereType<TextItem>().map((t) => t.text).join();

Object? markedRunAttr(State s) {
  for (final it in pItems(s)) {
    if (it is TextItem && formattingSuggestionIds(it.attrs).isNotEmpty) {
      return formattingSuggestionIds(it.attrs).first;
    }
  }
  return null;
}

Object? deletedRunAttr(State s) {
  for (final it in pItems(s)) {
    if (it is TextItem && it.attrs[deletionSuggestionAttr] != null) {
      return it.attrs[deletionSuggestionAttr];
    }
  }
  return null;
}

Object? insertedRunAttr(State s) {
  for (final it in pItems(s)) {
    if (it is TextItem && it.attrs[insertionSuggestionAttr] != null) {
      return it.attrs[insertionSuggestionAttr];
    }
  }
  return null;
}

List<ResolvedSuggestion> sugs(State s) => getResolvedSuggestions(s);

SuggestionMintInput mint(String id, String author, int at) =>
    SuggestionMintInput(id: SuggestionId(id), author: author, createdAt: at);

State seedInsertionRecord(State document, String insId, String author) =>
    applyOperation(document, (doc) {
      writeSuggestionRecordInTx(
          doc,
          SuggestionRecord(
              id: SuggestionId(insId),
              kind: 'insertion',
              author: author,
              createdAt: 100));
      doc.markDirty(document.rootId.value);
    }).state;

TextItem? textRun(State s, String t, [String block = 'p']) {
  for (final it in itemsOf(s, block)) {
    if (it is TextItem && it.text == t) return it;
  }
  return null;
}

EmbedItem embedOf(State s, String type) =>
    pItems(s).whereType<EmbedItem>().firstWhere((e) => e.embedType == type);

const delSid = SuggestionId('del1');
const delInput =
    SuggestionMintInput(id: delSid, author: 'alice', createdAt: 5000);
const insSid = SuggestionId('ins1');
const insInput =
    SuggestionMintInput(id: insSid, author: 'alice', createdAt: 7000);

/// Run [op] as one History entry; returns the op's result.
OperationResult tracked(History h, OperationResult Function() op,
    {String key = 'command', int at = 0}) {
  h.beginCoalescedCapture(coalesceKey: key, timestampMs: at);
  final r = op();
  h.commit();
  return r;
}

State undoOf(History h, State s) {
  final u = h.undo();
  if (u == null) throw StateError('expected undo to return a result');
  return freshDocument(s, u.dirtyIds);
}

State redoOf(History h, State s) {
  final u = h.redo();
  if (u == null) throw StateError('expected redo to return a result');
  return freshDocument(s, u.dirtyIds);
}

void main() {
  group(
      'markFormatting — stamp suggestion attr + write record in ONE tracked op',
      () {
    test(
        'appears in getSuggestions with kind/author/createdAt/proposedAttrs + a live range',
        () {
      final s =
          markFormatting(oneBlock(), span(1, 4), {'bold': true}, input).state;
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      final sug = suggestions[0];
      expect(sug.id, sid1);
      expect(sug.kind, 'formatting');
      expect(sug.author, 'alice');
      expect(sug.createdAt, 1000);
      expect(sug.proposedAttrs, {'bold': true});
      expect(sug.range.start, pos('p', 1));
      expect(sug.range.end, pos('p', 4));
      expect(markedRunAttr(s), sid1);
    });

    test(
        "the run's live format attrs are NOT changed (proposal is not applied)",
        () {
      final s = markFormatting(
              oneBlock(inlineContent([
                text('abcdef', {'bold': true})
              ])),
              span(1, 4),
              {'italic': true},
              input)
          .state;
      final marked = pItems(s)
          .whereType<TextItem>()
          .firstWhere((it) => formattingSuggestionIds(it.attrs).isNotEmpty);
      expect(marked.attrs['bold'], true);
      expect(marked.attrs.containsKey('italic'), isFalse);
      expect(formattingSuggestionIds(marked.attrs).first, sid1);
    });

    test(
        'does NOT stamp the suggestion id onto a zero-width marker embed in range (#465 dangling-ref)',
        () {
      final s = markFormatting(
              oneBlock(inlineContent([
                text('ab'),
                embed('comment-start', {'commentId': 'c1'}),
                text('cd')
              ])),
              span(0, 5),
              {'bold': true},
              input)
          .state;
      expect(
          formattingSuggestionIds(embedOf(s, 'comment-start').attrs), isEmpty);
      expect(markedRunAttr(s), sid1);
    });
  });

  group('markFormatting — undo atomicity (attr + record revert together)', () {
    test(
        'undo removes BOTH the content attr AND the record; redo restores both',
        () {
      final s0 = oneBlock();
      final h = createHistory(s0);
      final marked = tracked(
          h, () => markFormatting(s0, span(1, 4), {'bold': true}, input));
      final s1 = marked.state;
      expect(sugs(s1).length, 1);
      expect(markedRunAttr(s1), sid1);
      final s2 = undoOf(h, s1);
      expect(sugs(s2), isEmpty);
      expect(markedRunAttr(s2), isNull);
      final s3 = redoOf(h, s2);
      expect(sugs(s3).length, 1);
      expect(markedRunAttr(s3), sid1);
    });
  });

  group(
      'markFormatting — coalesce with an adjacent same-author/same-proposal mark',
      () {
    test(
        'marking adjacent ranges with same author + same proposal reuses the id (ONE record, widened range)',
        () {
      var s = markFormatting(oneBlock(), span(0, 3), {'bold': true},
              mint('first', 'alice', 1000))
          .state;
      s = markFormatting(
              s, span(3, 6), {'bold': true}, mint('second', 'alice', 2000))
          .state;
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id, const SuggestionId('first'));
      expect(suggestions[0].range.start, pos('p', 0));
      expect(suggestions[0].range.end, pos('p', 6));
    });

    test('does NOT coalesce across a DIFFERENT author (two records)', () {
      var s = markFormatting(oneBlock(), span(0, 3), {'bold': true},
              mint('first', 'alice', 1000))
          .state;
      s = markFormatting(
              s, span(3, 6), {'bold': true}, mint('second', 'bob', 2000))
          .state;
      expect(sugs(s).length, 2);
    });

    test('does NOT coalesce across a DIFFERENT proposal (two records)', () {
      var s = markFormatting(oneBlock(), span(0, 3), {'bold': true},
              mint('first', 'alice', 1000))
          .state;
      s = markFormatting(
              s, span(3, 6), {'italic': true}, mint('second', 'alice', 2000))
          .state;
      expect(sugs(s).length, 2);
    });

    test(
        'coalesces via the AFTER neighbor (mark the later range first, then the earlier)',
        () {
      var s = markFormatting(oneBlock(), span(3, 6), {'bold': true},
              mint('first', 'alice', 1000))
          .state;
      s = markFormatting(
              s, span(0, 3), {'bold': true}, mint('second', 'alice', 2000))
          .state;
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id, const SuggestionId('first'));
      expect(suggestions[0].range.start, pos('p', 0));
      expect(suggestions[0].range.end, pos('p', 6));
    });

    test(
        'prefers the BEFORE neighbor when BOTH neighbors are coalescing candidates',
        () {
      var s = markFormatting(oneBlock(), span(0, 2), {'bold': true},
              mint('before-id', 'alice', 1000))
          .state;
      s = markFormatting(
              s, span(4, 6), {'bold': true}, mint('after-id', 'alice', 1001))
          .state;
      s = markFormatting(
              s, span(2, 4), {'bold': true}, mint('bridge-id', 'alice', 1002))
          .state;
      final suggestions = sugs(s);
      expect(suggestions.length, 2);
      expect([for (final x in suggestions) x.id.value]..sort(),
          ['after-id', 'before-id']);
      final before = suggestions.firstWhere((x) => x.id.value == 'before-id');
      expect(before.range.start, pos('p', 0));
      expect(before.range.end, pos('p', 4));
    });
  });

  group('markFormatting — identity no-ops', () {
    test(
        'empty proposedAttrs returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = markFormatting(s, span(1, 4), const {}, input);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test('a collapsed span returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = markFormatting(s, span(2, 2), {'bold': true}, input);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('markDeletion — soft-delete plain text (tag, do NOT remove)', () {
    test(
        'tags the run with deletionSuggestionId, keeps the text, writes a deletion record with a live range',
        () {
      final s = markDeletion(oneBlock(), span(1, 4), delInput).state;
      expect(pText(s), 'abcdef');
      expect(deletedRunAttr(s), delSid.value);
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      final sug = suggestions[0];
      expect(sug.id, delSid);
      expect(sug.kind, 'deletion');
      expect(sug.author, 'alice');
      expect(sug.createdAt, 5000);
      expect(sug.proposedAttrs, isNull);
      expect(sug.range.start, pos('p', 1));
      expect(sug.range.end, pos('p', 4));
    });
  });

  group('markDeletion — undo atomicity (attr + record revert together)', () {
    test(
        'undo removes BOTH the deletion attr AND the record; redo restores both',
        () {
      final s0 = oneBlock();
      final h = createHistory(s0);
      final marked = tracked(h, () => markDeletion(s0, span(1, 4), delInput));
      final s1 = marked.state;
      expect(sugs(s1).length, 1);
      expect(deletedRunAttr(s1), delSid.value);
      final s2 = undoOf(h, s1);
      expect(sugs(s2), isEmpty);
      expect(deletedRunAttr(s2), isNull);
      expect(pText(s2), 'abcdef');
      final s3 = redoOf(h, s2);
      expect(sugs(s3).length, 1);
      expect(deletedRunAttr(s3), delSid.value);
    });
  });

  group('markDeletion — own pending insertion is REMOVED for real', () {
    test(
        'deleting your own suggested-inserted run drops the text and writes NO deletion record',
        () {
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'ins1'}),
        text('CC'),
      ]));
      s = seedInsertionRecord(s, 'ins1', 'alice');
      final before = sugs(s);
      expect(before.length, 1);
      expect(before[0].id, insSid);
      expect(before[0].kind, 'insertion');
      s = markDeletion(s, span(2, 4), delInput).state;
      expect(pText(s), 'AACC');
      final after = sugs(s);
      expect(after.where((x) => x.kind == 'deletion'), isEmpty);
      expect(after.where((x) => x.id == insSid), isEmpty);
    });

    test(
        'removes ONLY the in-range portion of a partially-covered own-insertion (surviving halves keep the insertion id)',
        () {
      var s = oneBlock(inlineContent([
        text('BBBB', {insertionSuggestionAttr: 'ins1'})
      ]));
      s = seedInsertionRecord(s, 'ins1', 'alice');
      s = markDeletion(s, span(1, 3), delInput).state;
      expect(pText(s), 'BB');
      final survivor = pItems(s).whereType<TextItem>().first;
      expect(survivor.attrs[insertionSuggestionAttr], 'ins1');
      expect(sugs(s).where((x) => x.kind == 'deletion'), isEmpty);
    });
  });

  group("markDeletion — nesting over a DIFFERENT author's insertion", () {
    test('keeps the insertion id AND gains the deletion id; both records live',
        () {
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'ins1'}),
        text('CC'),
      ]));
      s = seedInsertionRecord(s, 'ins1', 'bob');
      s = markDeletion(s, span(2, 4), delInput).state;
      expect(pText(s), 'AABBCC');
      final nested = textRun(s, 'BB')!;
      expect(nested.attrs[insertionSuggestionAttr], 'ins1');
      expect(nested.attrs[deletionSuggestionAttr], delSid.value);
      final after = sugs(s);
      expect(after.firstWhere((x) => x.id == insSid).kind, 'insertion');
      expect(after.firstWhere((x) => x.id == delSid).kind, 'deletion');
    });
  });

  group(
      'markDeletion — mixed span (own-insertion removed; everything else tagged)',
      () {
    test('removes own-insertion, tags plain + other-author insertion runs', () {
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'insAlice'}),
        text('CC', {insertionSuggestionAttr: 'insBob'}),
        text('DD'),
      ]));
      s = seedInsertionRecord(s, 'insAlice', 'alice');
      s = seedInsertionRecord(s, 'insBob', 'bob');
      s = markDeletion(s, span(0, 8), delInput).state;
      expect(pText(s), 'AACCDD');
      for (final it in pItems(s).whereType<TextItem>()) {
        expect(it.attrs[deletionSuggestionAttr], delSid.value);
      }
      expect(textRun(s, 'CC')!.attrs[insertionSuggestionAttr], 'insBob');
      final after = sugs(s);
      expect(after.where((x) => x.id.value == 'insAlice'), isEmpty);
      final del = after.firstWhere((x) => x.id == delSid);
      expect(del.kind, 'deletion');
      expect(del.range.start, pos('p', 0));
      expect(del.range.end, pos('p', 6));
    });
  });

  group('markDeletion — coalesce with an adjacent same-author deletion', () {
    test(
        'two adjacent same-author deletions reuse the id (ONE record, widened range)',
        () {
      var s = markDeletion(oneBlock(), span(0, 3), mint('first', 'alice', 1000))
          .state;
      s = markDeletion(s, span(3, 6), mint('second', 'alice', 2000)).state;
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id.value, 'first');
      expect(suggestions[0].range.start, pos('p', 0));
      expect(suggestions[0].range.end, pos('p', 6));
    });

    test('does NOT coalesce across a DIFFERENT author (two records)', () {
      var s = markDeletion(oneBlock(), span(0, 3), mint('first', 'alice', 1000))
          .state;
      s = markDeletion(s, span(3, 6), mint('second', 'bob', 2000)).state;
      expect(sugs(s).length, 2);
    });
  });

  group('markDeletion — cross-block span tags text in BOTH blocks with ONE id',
      () {
    test(
        "a deletion spanning p1→p2 tags each block's in-range text with the same id + ONE record",
        () {
      final s0 = twoBlocks(
          inlineContent([text('hello')]), inlineContent([text('world')]));
      final s =
          markDeletion(s0, createSpan(pos('p1', 3), pos('p2', 2)), delInput)
              .state;
      final p1Del = itemsOf(s, 'p1')
          .whereType<TextItem>()
          .firstWhere((it) => it.attrs[deletionSuggestionAttr] != null);
      final p2Del = itemsOf(s, 'p2')
          .whereType<TextItem>()
          .firstWhere((it) => it.attrs[deletionSuggestionAttr] != null);
      expect(p1Del.text, 'lo');
      expect(p1Del.attrs[deletionSuggestionAttr], delSid.value);
      expect(p2Del.text, 'wo');
      expect(p2Del.attrs[deletionSuggestionAttr], delSid.value);
      final dels = sugs(s).where((x) => x.kind == 'deletion').toList();
      expect(dels.length, 1);
      expect(dels[0].id, delSid);
      expect(dels[0].range.start, pos('p1', 3));
      expect(dels[0].range.end, pos('p2', 2));
    });
  });

  group('markDeletion — embeds inside the span are preserved UNTAGGED', () {
    test(
        'keeps an in-range embed in place without a deletion attr; tags the surrounding text',
        () {
      final s = markDeletion(
              oneBlock(inlineContent(
                  [text('AA'), embed('footnote-anchor'), text('CC')])),
              span(0, 4),
              delInput)
          .state;
      final emb = pItems(s).whereType<EmbedItem>().first;
      expect(emb.attrs[deletionSuggestionAttr], isNull);
      expect(textRun(s, 'AA')!.attrs[deletionSuggestionAttr], delSid.value);
      final tagged = pItems(s)
          .whereType<TextItem>()
          .where((it) => it.attrs[deletionSuggestionAttr] == delSid.value);
      expect(sugs(s).where((x) => x.kind == 'deletion').length, 1);
      expect(tagged.length, 2);
    });
  });

  group('markDeletion — identity no-ops', () {
    test('a collapsed span returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = markDeletion(s, span(2, 2), delInput);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group('markDeletion — identity-preserving strike (#491)', () {
    State three() => oneBlock(inlineContent([
          text('aa', {'bold': true}),
          text('bb', {'italic': true}),
          text('cc', {'underline': true}),
        ]));

    test('D1: characters wholly OUTSIDE the strike range keep their layout',
        () {
      final s1 = markDeletion(three(), span(2, 4), delInput).state;
      expect(pItems(s1).length, 3);
      expect(pText(s1), 'aabbcc');
    });

    test('D3: a tagged run keeps its characters (only attrs change)', () {
      final s1 = markDeletion(three(), span(2, 4), delInput).state;
      final bb = textRun(s1, 'bb')!;
      expect(bb.attrs[deletionSuggestionAttr], delSid.value);
      expect(bb.attrs['italic'], true);
    });

    test(
        "D2: a peer's concurrent insert into an UNTOUCHED run survives merge after a markDeletion",
        () {},
        skip: 'Yjs-only: needs two Y.Docs exchanging updates (CRDT identity).');
  });

  group('mintInsertion — insert text carrying an insertion id + write record',
      () {
    test(
        'inserts the text, stamps the inserted run with insertionSuggestionId, writes an insertion record with a live range',
        () {
      final s = mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
          .state;
      expect(pText(s), 'abcXYdef');
      expect(insertedRunAttr(s), insSid.value);
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      final sug = suggestions[0];
      expect(sug.id, insSid);
      expect(sug.kind, 'insertion');
      expect(sug.author, 'alice');
      expect(sug.createdAt, 7000);
      expect(sug.proposedAttrs, isNull);
      expect(sug.range.start, pos('p', 3));
      expect(sug.range.end, pos('p', 5));
    });

    test(
        "the caller's attrs become the inserted run's live format; the resolved id overwrites any insertionSuggestionId in attrs",
        () {
      final s = mintInsertion(oneBlock(), pos('p', 3), 'XY',
              {'bold': true, insertionSuggestionAttr: 'stale'}, insInput)
          .state;
      final inserted = textRun(s, 'XY')!;
      expect(inserted.attrs['bold'], true);
      expect(inserted.attrs[insertionSuggestionAttr], insSid.value);
    });
  });

  group('mintInsertion — undo atomicity (text + record revert together)', () {
    test(
        'undo removes BOTH the inserted text AND the record; redo restores both',
        () {
      final s0 = oneBlock();
      final h = createHistory(s0);
      final minted = tracked(
          h, () => mintInsertion(s0, pos('p', 3), 'XY', const {}, insInput));
      final s1 = minted.state;
      expect(pText(s1), 'abcXYdef');
      expect(sugs(s1).length, 1);
      expect(insertedRunAttr(s1), insSid.value);
      final s2 = undoOf(h, s1);
      expect(pText(s2), 'abcdef');
      expect(sugs(s2), isEmpty);
      expect(insertedRunAttr(s2), isNull);
      final s3 = redoOf(h, s2);
      expect(pText(s3), 'abcXYdef');
      expect(sugs(s3).length, 1);
      expect(insertedRunAttr(s3), insSid.value);
    });
  });

  group('mintInsertion — coalesce a continuous typing run into ONE suggestion',
      () {
    test(
        'an immediately-adjacent insertion by the SAME author reuses the first id (ONE record, widened range)',
        () {
      var s = mintInsertion(oneBlock(), pos('p', 3), 'XX', const {},
              mint('first', 'alice', 1000))
          .state;
      s = mintInsertion(
              s, pos('p', 5), 'YY', const {}, mint('second', 'alice', 2000))
          .state;
      expect(pText(s), 'abcXXYYdef');
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id.value, 'first');
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].range.start, pos('p', 3));
      expect(suggestions[0].range.end, pos('p', 7));
      final inserted = pItems(s)
          .whereType<TextItem>()
          .where((it) => it.attrs[insertionSuggestionAttr] == 'first')
          .toList();
      expect(inserted.length, 1);
      expect(inserted[0].text, 'XXYY');
    });

    test(
        'coalesces via the AFTER neighbor (inserting at the START of an existing insertion run)',
        () {
      var s = mintInsertion(oneBlock(), pos('p', 0), 'XX', const {},
              mint('first', 'alice', 1000))
          .state;
      s = mintInsertion(
              s, pos('p', 0), 'YY', const {}, mint('second', 'alice', 2000))
          .state;
      expect(pText(s), 'YYXXabcdef');
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id.value, 'first');
      expect(suggestions[0].range.start, pos('p', 0));
      expect(suggestions[0].range.end, pos('p', 4));
    });

    test('does NOT coalesce across a DIFFERENT author (two records)', () {
      var s = mintInsertion(oneBlock(), pos('p', 3), 'XX', const {},
              mint('first', 'alice', 1000))
          .state;
      s = mintInsertion(
              s, pos('p', 5), 'YY', const {}, mint('second', 'bob', 2000))
          .state;
      expect(sugs(s).where((x) => x.kind == 'insertion').length, 2);
    });

    test('an insertion not adjacent to any insertion mints a fresh record', () {
      final s = mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
          .state;
      final suggestions = sugs(s);
      expect(suggestions.length, 1);
      expect(suggestions[0].id, insSid);
    });
  });

  group('mintInsertion — identity no-op', () {
    test('empty text returns the SAME state reference + empty dirtyIds', () {
      final s = oneBlock();
      final r = mintInsertion(s, pos('p', 3), '', const {}, insInput);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // acceptSuggestion / rejectSuggestion (slice 3d-i)
  // ───────────────────────────────────────────────────────────────────────

  group('acceptSuggestion / rejectSuggestion — insertion', () {
    test(
        'accept STRIPS the insertion id (the run becomes plain text), text stays',
        () {
      final minted =
          mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
              .state;
      expect(insertedRunAttr(minted), insSid.value);
      final s = acceptSuggestion(minted, insSid).state;
      expect(pText(s), 'abcXYdef');
      expect(insertedRunAttr(s), isNull);
      expect(sugs(s), isEmpty);
    });

    test('reject DROPS the inserted run (real delete back to original)', () {
      final minted =
          mintInsertion(oneBlock(), pos('p', 3), 'XY', const {}, insInput)
              .state;
      expect(pText(minted), 'abcXYdef');
      final s = rejectSuggestion(minted, insSid).state;
      expect(pText(s), 'abcdef');
      expect(insertedRunAttr(s), isNull);
      expect(sugs(s), isEmpty);
    });
  });

  group('acceptSuggestion / rejectSuggestion — deletion', () {
    test('accept DROPS the soft-deleted run (real delete of the marked text)',
        () {
      final marked = markDeletion(oneBlock(), span(1, 4), delInput).state;
      expect(pText(marked), 'abcdef');
      expect(deletedRunAttr(marked), delSid.value);
      final s = acceptSuggestion(marked, delSid).state;
      expect(pText(s), 'aef');
      expect(deletedRunAttr(s), isNull);
      expect(sugs(s), isEmpty);
    });

    test('reject STRIPS the deletion id (the text stays, un-tagged)', () {
      final marked = markDeletion(oneBlock(), span(1, 4), delInput).state;
      final s = rejectSuggestion(marked, delSid).state;
      expect(pText(s), 'abcdef');
      expect(deletedRunAttr(s), isNull);
      expect(sugs(s), isEmpty);
    });
  });

  group(
      'acceptSuggestion / rejectSuggestion — multi-author nested run cleanup (CT-audit BUG1)',
      () {
    State nestedRun() {
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'ins1'}),
        text('CC'),
      ]));
      s = seedInsertionRecord(s, 'ins1', 'bob');
      return markDeletion(s, span(2, 4), delInput).state;
    }

    test(
        'reject the insertion DROPS the run AND deletes the now-orphaned co-tenant deletion record',
        () {
      final s = nestedRun();
      expect(sugs(s).length, 2);
      final r = rejectSuggestion(s, const SuggestionId('ins1')).state;
      expect(pText(r), 'AACC');
      expect(sugs(r), isEmpty);
    });

    test(
        'accept the deletion DROPS the run AND deletes the now-orphaned co-tenant insertion record',
        () {
      final r = acceptSuggestion(nestedRun(), delSid).state;
      expect(pText(r), 'AACC');
      expect(sugs(r), isEmpty);
    });

    test(
        'does NOT delete a formatting co-tenant still carried by a SURVIVING visible embed (#482 second path)',
        () {
      const fmt1 = SuggestionId('fmt1');
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'ins1'}),
        embed('page-field', {'fieldType': 'page-number'}),
      ]));
      s = seedInsertionRecord(s, 'ins1', 'bob');
      s = markFormatting(
              s,
              span(2, 5),
              {'bold': true},
              const SuggestionMintInput(
                  id: fmt1, author: 'carol', createdAt: 7000))
          .state;
      expect(
          formattingSuggestionIds(embedOf(s, 'page-field').attrs).first, fmt1);
      expect(sugs(s).length, 2);

      final r = rejectSuggestion(s, const SuggestionId('ins1')).state;
      expect(pText(r), 'AA');
      expect(sugs(r).any((x) => x.id == fmt1), isTrue);
      expect(
          formattingSuggestionIds(embedOf(r, 'page-field').attrs).first, fmt1);
    });

    test('does NOT over-delete a co-tenant that still tags surviving content',
        () {
      var s = oneBlock(inlineContent([
        text('AA'),
        text('BB', {insertionSuggestionAttr: 'ins1'}),
        text('CC'),
      ]));
      s = seedInsertionRecord(s, 'ins1', 'bob');
      s = markDeletion(s, span(2, 6), delInput).state;
      expect(sugs(s).length, 2);

      final r = rejectSuggestion(s, const SuggestionId('ins1')).state;
      expect(pText(r), 'AACC');
      final after = sugs(r);
      expect(after.length, 1);
      expect(after[0].id, delSid);
      expect(after[0].range.end, pos('p', 4));
    });
  });

  group('acceptSuggestion / rejectSuggestion — formatting', () {
    test('accept APPLIES proposedAttrs LIVE and strips the formatting id', () {
      final marked =
          markFormatting(oneBlock(), span(1, 4), {'bold': true}, input).state;
      expect(markedRunAttr(marked), sid1);
      final s = acceptSuggestion(marked, sid1).state;
      expect(sugs(s), isEmpty);
      final run = textRun(s, 'bcd')!;
      expect(run.attrs['bold'], true);
      expect(formattingSuggestionIds(run.attrs), isEmpty);
    });

    test(
        'reject STRIPS the formatting id and leaves live attrs unchanged (proposal discarded)',
        () {
      final marked =
          markFormatting(oneBlock(), span(1, 4), {'bold': true}, input).state;
      final s = rejectSuggestion(marked, sid1).state;
      expect(sugs(s), isEmpty);
      expect(pText(s), 'abcdef');
      for (final it in pItems(s).whereType<TextItem>()) {
        expect(it.attrs.containsKey('bold'), isFalse);
        expect(formattingSuggestionIds(it.attrs), isEmpty);
      }
      expect(markedRunAttr(s), isNull);
    });

    State withTabEmbed() =>
        oneBlock(inlineContent([text('ab'), embed('tab'), text('cd')]));

    test(
        'accept applies the proposal to a VISIBLE embed in range + strips its id (#478)',
        () {
      final marked =
          markFormatting(withTabEmbed(), span(0, 5), {'bold': true}, input)
              .state;
      expect(formattingSuggestionIds(embedOf(marked, 'tab').attrs).first, sid1);
      final s = acceptSuggestion(marked, sid1).state;
      expect(formattingSuggestionIds(embedOf(s, 'tab').attrs), isEmpty);
      expect(embedOf(s, 'tab').attrs['bold'], true);
    });

    test(
        "reject strips a VISIBLE embed's formatting id without applying the proposal (#478)",
        () {
      final marked =
          markFormatting(withTabEmbed(), span(0, 5), {'bold': true}, input)
              .state;
      final s = rejectSuggestion(marked, sid1).state;
      expect(formattingSuggestionIds(embedOf(s, 'tab').attrs), isEmpty);
      expect(embedOf(s, 'tab').attrs.containsKey('bold'), isFalse);
    });

    test(
        "acceptAll resolves a VISIBLE embed's provenance — applies + strips (#478)",
        () {
      final acc = acceptAll(
              markFormatting(withTabEmbed(), span(0, 5), {'bold': true}, input)
                  .state)
          .state;
      expect(formattingSuggestionIds(embedOf(acc, 'tab').attrs), isEmpty);
      expect(embedOf(acc, 'tab').attrs['bold'], true);
    });

    test(
        "rejectAll resolves a VISIBLE embed's provenance — strips, no proposal (#478)",
        () {
      final rej = rejectAll(
              markFormatting(withTabEmbed(), span(0, 5), {'bold': true}, input)
                  .state)
          .state;
      expect(formattingSuggestionIds(embedOf(rej, 'tab').attrs), isEmpty);
      expect(embedOf(rej, 'tab').attrs.containsKey('bold'), isFalse);
    });

    test(
        "single-id resolve leaves an embed carrying a DIFFERENT suggestion's id untouched (onlyId filter, #478)",
        () {
      const sid2 = SuggestionId('s2');
      var s = markFormatting(
              oneBlock(inlineContent([
                text('a'),
                embed('tab'),
                text('b'),
                embed('page-field', {'fieldType': 'page-number'}),
                text('c'),
              ])),
              span(0, 2),
              {'bold': true},
              input)
          .state;
      s = markFormatting(
              s,
              span(3, 4),
              {'italic': true},
              const SuggestionMintInput(
                  id: sid2, author: 'alice', createdAt: 2000))
          .state;
      final accepted = acceptSuggestion(s, sid1).state;
      final tab = embedOf(accepted, 'tab');
      expect(formattingSuggestionIds(tab.attrs), isEmpty);
      expect(tab.attrs['bold'], true);
      expect(
          formattingSuggestionIds(embedOf(accepted, 'page-field').attrs).first,
          sid2);
    });
  });

  // Two-block pA/pB fixture for the undo-step cases.
  State pAB() => buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'pA', lastChildId: 'pB'),
        buildBlock(
            id: 'pA',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'pB',
            inlineContent: inlineContent([text('aaaaaa')])),
        buildBlock(
            id: 'pB',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'pA',
            inlineContent: inlineContent([text('bbbbbb')])),
      ]);
  Span spanIn(String b, int x, int y) => createSpan(pos(b, x), pos(b, y));
  Object? fmtAttr(State s, String block) {
    for (final it in itemsOf(s, block)) {
      if (it is TextItem && formattingSuggestionIds(it.attrs).isNotEmpty) {
        return formattingSuggestionIds(it.attrs).first;
      }
    }
    return null;
  }

  group('acceptSuggestion — UNDOABLE (one undo step)', () {
    test(
        'an accept is ONE undo step restoring the suggestion; the next undo reverts the prior tracked edit',
        () {
      const aSid = SuggestionId('fmtA');
      const bSid = SuggestionId('fmtB');
      final withB = markFormatting(
              pAB(),
              spanIn('pB', 1, 4),
              {'bold': true},
              const SuggestionMintInput(
                  id: bSid, author: 'alice', createdAt: 1))
          .state;
      final h = createHistory(withB);
      final s1 = tracked(
              h,
              () => markFormatting(
                  withB,
                  spanIn('pA', 1, 4),
                  {'italic': true},
                  const SuggestionMintInput(
                      id: aSid, author: 'alice', createdAt: 2)),
              at: 100)
          .state;
      expect(fmtAttr(s1, 'pA'), aSid);
      expect(sugs(s1).length, 2);

      final accepted =
          tracked(h, () => acceptSuggestion(s1, bSid), at: 200).state;
      expect(fmtAttr(accepted, 'pB'), isNull);
      expect(sugs(accepted).length, 1);

      final restored = undoOf(h, accepted);
      expect(fmtAttr(restored, 'pB'), bSid);
      expect(sugs(restored).length, 2);
      final undone = undoOf(h, restored);
      expect(fmtAttr(undone, 'pA'), isNull);
      expect(h.canUndo, isFalse);
    });
  });

  group('acceptSuggestion / rejectSuggestion — absent record no-op', () {
    test(
        'accepting a nonexistent id returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = acceptSuggestion(s, const SuggestionId('nonexistent'));
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'rejecting a nonexistent id returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = rejectSuggestion(s, const SuggestionId('nonexistent'));
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'orphaned-by-presence (record exists but NO run carries its id) deletes the record + advances state',
        () {
      const orphan = SuggestionId('orphan');
      final seeded = applyOperation(oneBlock(), (doc) {
        writeSuggestionRecordInTx(
            doc,
            const SuggestionRecord(
                id: orphan, kind: 'deletion', author: 'alice', createdAt: 1));
        doc.markDirty('doc');
      }).state;
      expect(sugs(seeded), isEmpty);
      expect(getSuggestions(seeded).length, 1);

      final r = acceptSuggestion(seeded, orphan);
      expect(identical(r.state, seeded), isFalse);
      expect(r.dirtyIds, isNotEmpty);
      expect(getSuggestions(r.state), isEmpty);
    });
  });

  group(
      'acceptSuggestion / rejectSuggestion — multi-block deletion (write loop over >1 block)',
      () {
    State marked() => markDeletion(
            twoBlocks(inlineContent([text('abcdef')]),
                inlineContent([text('ghijkl')])),
            createSpan(pos('p1', 2), pos('p2', 4)),
            delInput)
        .state;

    test('accept DROPS the tagged runs in BOTH blocks the suggestion spans',
        () {
      final s = acceptSuggestion(marked(), delSid).state;
      expect(textOf(s, 'p2'), 'abkl');
      expect(getBlock(s, const BlockId('p1')), isNull);
      expect(sugs(s), isEmpty);
    });

    test(
        'reject STRIPS the deletion id from BOTH blocks (text preserved everywhere)',
        () {
      final s = rejectSuggestion(marked(), delSid).state;
      expect(textOf(s, 'p1'), 'abcdef');
      expect(textOf(s, 'p2'), 'ghijkl');
      for (final id in ['p1', 'p2']) {
        for (final it in itemsOf(s, id).whereType<TextItem>()) {
          expect(it.attrs.containsKey(deletionSuggestionAttr), isFalse);
        }
      }
      expect(sugs(s), isEmpty);
    });
  });

  group(
      'acceptSuggestion / rejectSuggestion — MT-3: resolves a suggestion in an embed (footnote) body',
      () {
    State bodyDeletionDocument() {
      final seed = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([text('main')])),
      ], embedContents: [
        buildBlock(
            id: 'fn',
            type: 'body-container',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fn',
            inlineContent: inlineContent([
              text('a'),
              text('bcd', {deletionSuggestionAttr: 's-body'}),
              text('ef'),
            ])),
      ]);
      return applyOperation(seed, (doc) {
        writeSuggestionRecordInTx(
            doc,
            const SuggestionRecord(
                id: SuggestionId('s-body'),
                kind: 'deletion',
                author: 'alice',
                createdAt: 1));
        doc.markDirty('doc');
      }).state;
    }

    List<InlineItem> fnpItems(State s) =>
        resolveBlock(s, const BlockId('fnp'))?.block.inlineContent?.items ??
        const [];
    String fnpText(State s) =>
        fnpItems(s).whereType<TextItem>().map((t) => t.text).join();

    test('accept DROPS the soft-deleted run inside the footnote body for real',
        () {
      final seeded = bodyDeletionDocument();
      expect(fnpText(seeded), 'abcdef');
      expect(sugs(seeded).length, 1);
      final s = acceptSuggestion(seeded, const SuggestionId('s-body')).state;
      expect(fnpText(s), 'aef');
      expect(sugs(s), isEmpty);
    });

    test('reject STRIPS the deletion id in the footnote body (text preserved)',
        () {
      final s =
          rejectSuggestion(bodyDeletionDocument(), const SuggestionId('s-body'))
              .state;
      expect(fnpText(s), 'abcdef');
      for (final it in fnpItems(s).whereType<TextItem>()) {
        expect(it.attrs.containsKey(deletionSuggestionAttr), isFalse);
      }
      expect(sugs(s), isEmpty);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // acceptAll / rejectAll — bulk resolution (slice 3d-ii)
  // ───────────────────────────────────────────────────────────────────────

  const allIns = SuggestionId('allIns');
  const allDel = SuggestionId('allDel');
  const allFmt = SuggestionId('allFmt');

  State threeSuggestionDoc() {
    var s = oneBlock(inlineContent([
      text('a'),
      text('DEL', {'color': 'del'}),
      text('FMT', {'color': 'fmt'}),
      text('z'),
    ]));
    s = mintInsertion(
            s,
            pos('p', 1),
            'INS',
            {'color': 'ins'},
            const SuggestionMintInput(
                id: allIns, author: 'alice', createdAt: 10))
        .state;
    s = markDeletion(
            s,
            span(4, 7),
            const SuggestionMintInput(
                id: allDel, author: 'alice', createdAt: 20))
        .state;
    s = markFormatting(
            s,
            span(7, 10),
            {'bold': true},
            const SuggestionMintInput(
                id: allFmt, author: 'alice', createdAt: 30))
        .state;
    return s;
  }

  TextItem runWithText(State s, String t) {
    final r = textRun(s, t);
    if (r == null) throw StateError('expected a text run "$t"');
    return r;
  }

  State seedRecords(State s, List<SuggestionRecord> records) =>
      applyOperation(s, (doc) {
        for (final r in records) {
          writeSuggestionRecordInTx(doc, r);
        }
        doc.markDirty(s.rootId.value);
      }).state;

  group(
      'acceptAll — resolve every suggestion (accept dominance) in ONE non-undoable op',
      () {
    test(
        'insertion→plain, deletion→dropped, formatting→proposal applied live; suggestions cleared',
        () {
      final s = acceptAll(threeSuggestionDoc()).state;
      expect(pText(s), 'aINSFMTz');
      expect(runWithText(s, 'INS').attrs.containsKey(insertionSuggestionAttr),
          isFalse);
      final fmt = runWithText(s, 'FMT');
      expect(fmt.attrs['bold'], true);
      expect(formattingSuggestionIds(fmt.attrs), isEmpty);
      for (final it in pItems(s).whereType<TextItem>()) {
        expect(it.attrs.containsKey(deletionSuggestionAttr), isFalse);
      }
      expect(getSuggestions(s), isEmpty);
    });
  });

  group(
      'rejectAll — resolve every suggestion (reject dominance) in ONE non-undoable op',
      () {
    test(
        'insertion→dropped, deletion→text kept (id stripped), formatting→proposal discarded; suggestions cleared',
        () {
      final s = rejectAll(threeSuggestionDoc()).state;
      expect(pText(s), 'aDELFMTz');
      expect(runWithText(s, 'DEL').attrs.containsKey(deletionSuggestionAttr),
          isFalse);
      final fmt = runWithText(s, 'FMT');
      expect(fmt.attrs.containsKey('bold'), isFalse);
      expect(formattingSuggestionIds(fmt.attrs), isEmpty);
      for (final it in pItems(s).whereType<TextItem>()) {
        expect(it.attrs.containsKey(insertionSuggestionAttr), isFalse);
      }
      expect(getSuggestions(s), isEmpty);
    });
  });

  group(
      'acceptAll / rejectAll — NESTED insertion + deletion on ONE run is DROPPED under both',
      () {
    State nestedInsDelDoc() {
      var s = oneBlock(inlineContent([
        text('a'),
        text('X', {
          insertionSuggestionAttr: allIns.value,
          deletionSuggestionAttr: allDel.value,
        }),
        text('z'),
      ]));
      s = seedInsertionRecord(s, allIns.value, 'bob');
      return seedRecords(s, const [
        SuggestionRecord(
            id: allDel, kind: 'deletion', author: 'alice', createdAt: 1),
      ]);
    }

    test('acceptAll DROPS the nested run', () {
      final s = acceptAll(nestedInsDelDoc()).state;
      expect(pText(s), 'az');
      expect(getSuggestions(s), isEmpty);
    });

    test('rejectAll DROPS the nested run', () {
      final s = rejectAll(nestedInsDelDoc()).state;
      expect(pText(s), 'az');
      expect(getSuggestions(s), isEmpty);
    });
  });

  group(
      'acceptAll / rejectAll — NESTED insertion + formatting on ONE run (combined keep path)',
      () {
    State nestedInsFmtDoc() {
      var s = oneBlock(inlineContent([
        text('a'),
        text('X', {
          insertionSuggestionAttr: allIns.value,
          formattingSuggestionKey(allFmt): true,
        }),
        text('z'),
      ]));
      s = seedInsertionRecord(s, allIns.value, 'alice');
      return seedRecords(s, const [
        SuggestionRecord(
            id: allFmt,
            kind: 'formatting',
            author: 'alice',
            createdAt: 1,
            proposedAttrs: {'bold': true}),
      ]);
    }

    test(
        'acceptAll KEEPS the run as plain text WITH the proposed format applied',
        () {
      final s = acceptAll(nestedInsFmtDoc()).state;
      expect(pText(s), 'aXz');
      final x = runWithText(s, 'X');
      expect(x.attrs['bold'], true);
      expect(x.attrs.containsKey(insertionSuggestionAttr), isFalse);
      expect(formattingSuggestionIds(x.attrs), isEmpty);
      expect(getSuggestions(s), isEmpty);
    });

    test('rejectAll DROPS the run (insertion dominates)', () {
      final s = rejectAll(nestedInsFmtDoc()).state;
      expect(pText(s), 'az');
      expect(getSuggestions(s), isEmpty);
    });
  });

  group('acceptAll / rejectAll — NESTED deletion + formatting on ONE run', () {
    State nestedDelFmtDoc() => seedRecords(
            oneBlock(inlineContent([
              text('a'),
              text('X', {
                deletionSuggestionAttr: allDel.value,
                formattingSuggestionKey(allFmt): true,
              }),
              text('z'),
            ])),
            const [
              SuggestionRecord(
                  id: allDel, kind: 'deletion', author: 'alice', createdAt: 1),
              SuggestionRecord(
                  id: allFmt,
                  kind: 'formatting',
                  author: 'alice',
                  createdAt: 2,
                  proposedAttrs: {'bold': true}),
            ]);

    test('acceptAll DROPS the run (deletion dominates; the proposal is moot)',
        () {
      final s = acceptAll(nestedDelFmtDoc()).state;
      expect(pText(s), 'az');
      expect(getSuggestions(s), isEmpty);
    });

    test(
        'rejectAll KEEPS the text with BOTH ids stripped and the proposal discarded (not bold)',
        () {
      final s = rejectAll(nestedDelFmtDoc()).state;
      expect(pText(s), 'aXz');
      for (final it in pItems(s).whereType<TextItem>()) {
        expect(it.attrs.containsKey('bold'), isFalse);
        expect(it.attrs.containsKey(deletionSuggestionAttr), isFalse);
        expect(formattingSuggestionIds(it.attrs), isEmpty);
      }
      expect(getSuggestions(s), isEmpty);
    });
  });

  group('acceptAll — UNDOABLE (one undo step)', () {
    test(
        'acceptAll is ONE undo step restoring the suggestion; the next undo reverts the prior tracked edit',
        () {
      const bSid = SuggestionId('fmtB');
      final withB = markFormatting(
              pAB(),
              spanIn('pB', 1, 4),
              {'bold': true},
              const SuggestionMintInput(
                  id: bSid, author: 'alice', createdAt: 1))
          .state;
      final h = createHistory(withB);
      final s1 = tracked(
              h, () => insertText(withB, pos('pA', 6), 'XYZ', const {}),
              at: 100)
          .state;
      expect(textOf(s1, 'pA'), 'aaaaaaXYZ');
      expect(sugs(s1).length, 1);

      final accepted = tracked(h, () => acceptAll(s1), at: 200).state;
      expect(sugs(accepted), isEmpty);
      expect(textOf(accepted, 'pA'), 'aaaaaaXYZ');

      final restored = undoOf(h, accepted);
      expect(sugs(restored).length, 1);
      final undone = undoOf(h, restored);
      expect(textOf(undone, 'pA'), 'aaaaaa');
      expect(h.canUndo, isFalse);
    });
  });

  group('acceptAll / rejectAll — empty-doc / no-suggestions identity no-op',
      () {
    test(
        'acceptAll on a doc with no suggestions returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = acceptAll(s);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });

    test(
        'rejectAll on a doc with no suggestions returns the SAME state reference + empty dirtyIds',
        () {
      final s = oneBlock();
      final r = rejectAll(s);
      expect(identical(r.state, s), isTrue);
      expect(r.dirtyIds, isEmpty);
    });
  });

  group(
      '#484 — identity-preserving resolve keeps a prior same-block undoable edit valid',
      () {
    const sPre = SuggestionId('s-pre');

    test(
        'U1: undo of a prior tracked-insertion edit survives a resolve of a DIFFERENT suggestion in that block',
        () {
      final seeded = mintInsertion(
              oneBlock(),
              pos('p', 0),
              'INS',
              const {},
              const SuggestionMintInput(
                  id: sPre, author: 'alice', createdAt: 1))
          .state;
      expect(pText(seeded), 'INSabcdef');
      final h = createHistory(seeded);
      final sE1 = tracked(
              h,
              () => mintInsertion(
                  seeded,
                  pos('p', 9),
                  'E1',
                  const {},
                  const SuggestionMintInput(
                      id: SuggestionId('e1'), author: 'bob', createdAt: 2)),
              at: 100)
          .state;
      expect(pText(sE1), 'INSabcdefE1');
      final resolved =
          tracked(h, () => rejectSuggestion(sE1, sPre), at: 200).state;
      expect(pText(resolved), 'abcdefE1');
      final restored = undoOf(h, resolved);
      expect(pText(restored), 'INSabcdefE1');
      final undone = undoOf(h, restored);
      expect(pText(undone), 'INSabcdef');
    });

    test(
        'U2: undo of a prior NORMAL (non-tracked) edit survives a resolve in the same block',
        () {
      final seeded = seedRecords(
          oneBlock(inlineContent([
            text('INS', {insertionSuggestionAttr: sPre.value}),
            text('abcdef', {'color': 'base'}),
          ])),
          const [
            SuggestionRecord(
                id: sPre, kind: 'insertion', author: 'alice', createdAt: 1),
          ]);
      final h = createHistory(seeded);
      final sE1 = tracked(
              h, () => insertText(seeded, pos('p', 9), 'E1', {'color': 'base'}),
              at: 100)
          .state;
      expect(pText(sE1), 'INSabcdefE1');
      final resolved =
          tracked(h, () => acceptSuggestion(sE1, sPre), at: 200).state;
      expect(pText(resolved), 'INSabcdefE1');
      final restored = undoOf(h, resolved);
      expect(sugs(restored).length, 1);
      final undone = undoOf(h, restored);
      expect(pText(undone), 'INSabcdef');
    });

    test('U3: every character survives a resolve that strips a tag', () {
      const s1 = SuggestionId('s1');
      final s = seedRecords(
          oneBlock(inlineContent([
            text('a', {insertionSuggestionAttr: s1.value}),
            text('b', const {}),
            text('c', {'bold': true}),
          ])),
          const [
            SuggestionRecord(
                id: s1, kind: 'insertion', author: 'alice', createdAt: 1),
          ]);
      final resolved = acceptSuggestion(s, s1).state;
      // Layout half only: the Yjs `survives(relC)` CRDT-identity check has no
      // TwDoc counterpart.
      final items = pItems(resolved).whereType<TextItem>().toList();
      expect(items.map((t) => t.text), ['ab', 'c']);
      expect(items[0].attrs, isEmpty);
      expect(items[1].attrs, {'bold': true});
    });
  });

  group('#484 — resolve equivalence + index-arithmetic edge cases', () {
    test(
        'mixed keep / rewrite / drop decisions in ONE block stay index-aligned',
        () {
      const s1 = SuggestionId('mix-ins');
      const s2 = SuggestionId('mix-del');
      final s = seedRecords(
          oneBlock(inlineContent([
            text('K', {'color': 'k'}),
            text('INS', {'color': 'i', insertionSuggestionAttr: s1.value}),
            text('DEL', {'color': 'd', deletionSuggestionAttr: s2.value}),
            text('T', {'color': 't'}),
          ])),
          const [
            SuggestionRecord(
                id: s1, kind: 'insertion', author: 'a', createdAt: 1),
            SuggestionRecord(
                id: s2, kind: 'deletion', author: 'a', createdAt: 2),
          ]);
      final afterDel = acceptSuggestion(s, s2).state;
      expect(pText(afterDel), 'KINST');
      final afterIns = acceptSuggestion(afterDel, s1).state;
      expect(pText(afterIns), 'KINST');
      final ins = runWithText(afterIns, 'INS');
      expect(ins.attrs.containsKey(insertionSuggestionAttr), isFalse);
      expect(ins.attrs['color'], 'i');
      expect(sugs(afterIns), isEmpty);
    });

    test(
        'coalesce-after-strip: a strip that makes a run attrs-equal to its neighbor merges into one run',
        () {
      const s1 = SuggestionId('co-ins');
      final s = seedRecords(
          oneBlock(inlineContent([
            text('a', const {}),
            text('b', {insertionSuggestionAttr: s1.value}),
          ])),
          const [
            SuggestionRecord(
                id: s1, kind: 'insertion', author: 'a', createdAt: 1),
          ]);
      final resolved = acceptSuggestion(s, s1).state;
      expect(pText(resolved), 'ab');
      expect(pItems(resolved).whereType<TextItem>().length, 1);
      expect(sugs(resolved), isEmpty);
    });

    test(
        'empty-block (all-drop): rejecting an insertion whose runs are the whole block leaves an empty leaf',
        () {
      const s1 = SuggestionId('all-ins');
      final s = seedRecords(
          oneBlock(inlineContent([
            text('INS', {insertionSuggestionAttr: s1.value}),
          ])),
          const [
            SuggestionRecord(
                id: s1, kind: 'insertion', author: 'a', createdAt: 1),
          ]);
      final resolved = rejectSuggestion(s, s1).state;
      expect(pText(resolved), '');
      expect(pItems(resolved), isEmpty);
      expect(sugs(resolved), isEmpty);
    });
  });
}
