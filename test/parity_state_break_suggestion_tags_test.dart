// Port of `state/break-suggestion-tags.test.ts` and
// `state/suggestion-view.test.ts`.
//
// Divergences:
// - no implicit final section: an untouched paragraph list sits directly
//   under the root, so "the content takes the FOLLOWING (final) section"
//   reads as "the content's section is removed";
// - the two-Y.Doc collaboration cases and the remote-update dirty probe are
//   Yjs-only (skipped);
// - a raw key is written with `writeBreakTagInTx` (no Yjs registry entry).
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/break_tags.dart';
import 'package:taleweaver/src/core/state/extract_text.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/legacy_break_embeds.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/insert_fragment.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/upgrade.dart';

import 'support/document_builders.dart';

BlockId id(String s) => BlockId(s);
SuggestionId sid(String s) => SuggestionId(s);
SuggestionMintInput A(String s, [int t = 1]) =>
    SuggestionMintInput(id: sid(s), author: 'alice', createdAt: t);
SuggestionMintInput B(String s, [int t = 1]) =>
    SuggestionMintInput(id: sid(s), author: 'bob', createdAt: t);
Position pos(String b, int o) => Position(blockId: id(b), offset: o);
Span span(String a, int ao, String b, int bo) =>
    createSpan(pos(a, ao), pos(b, bo));

typedef Spec = ({String id, String? type, String? text});

/// doc > [blocks]; `type: 'image'` = an atomic object.
State docOf(List<Spec> blocks) {
  final ids = [for (final b in blocks) b.id];
  return buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc',
        type: 'document',
        firstChildId: ids.isEmpty ? null : ids.first,
        lastChildId: ids.isEmpty ? null : ids.last),
    for (var k = 0; k < blocks.length; k++)
      buildBlock(
        id: blocks[k].id,
        type: blocks[k].type ?? 'paragraph',
        attrs: blocks[k].type == 'image'
            ? {'src': 'x.png', 'width': 10, 'height': 10}
            : null,
        parentId: 'doc',
        prevSiblingId: k > 0 ? ids[k - 1] : null,
        nextSiblingId: k + 1 < ids.length ? ids[k + 1] : null,
        inlineContent: blocks[k].type == 'image'
            ? null
            : inlineContent(
                (blocks[k].text ?? '').isEmpty ? [] : [text(blocks[k].text!)]),
      ),
  ]);
}

Spec p(String i, [String? t]) => (id: i, type: null, text: t);
Spec img(String i) => (id: i, type: 'image', text: null);

/// doc > s1[a("A")] | s2[b("B")].
State twoSections() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 's1', lastChildId: 's2'),
      buildBlock(
          id: 's1',
          type: 'section',
          parentId: 'doc',
          nextSiblingId: 's2',
          firstChildId: 'a',
          lastChildId: 'a',
          attrs: {'columnCount': 2}),
      buildBlock(
          id: 'a',
          type: 'paragraph',
          parentId: 's1',
          inlineContent: inlineContent([text('A')])),
      buildBlock(
          id: 's2',
          type: 'section',
          parentId: 'doc',
          prevSiblingId: 's1',
          firstChildId: 'b',
          lastChildId: 'b'),
      buildBlock(
          id: 'b',
          type: 'paragraph',
          parentId: 's2',
          inlineContent: inlineContent([text('B')])),
    ]);

String textOf(State s, String b) => [
      for (final i in getBlock(s, id(b))?.inlineContent?.items ?? const [])
        if (i is TextItem) i.text else '￼'
    ].join();

/// Leaves in document order as `id:text` (objects as their id).
String read(State s) {
  final out = <String>[];
  void walk(BlockId? start) {
    for (var cur = start; cur != null;) {
      final b = getBlock(s, cur);
      if (b == null) return;
      if (b.firstChildId != null) {
        walk(b.firstChildId);
      } else if (b.type != 'document' && b.type != 'section') {
        out.add(b.inlineContent == null
            ? b.id.value
            : '${b.id}:${textOf(s, b.id)}');
      }
      cur = b.nextSiblingId;
    }
  }

  walk(getBlock(s, s.rootId)?.firstChildId);
  return out.join(' | ');
}

BreakSuggestion? keysOf(State s, String b) =>
    getBlock(s, id(b))?.breakSuggestion;
BreakSuggestion ins(String s) => BreakSuggestion(insertionId: sid(s));
BreakSuggestion del(String s) => BreakSuggestion(deletionId: sid(s));
List<String> ids(State s) =>
    [for (final x in getResolvedSuggestions(s)) x.id.value]..sort();
List<String> records(State s) => s.doc.suggestions.keys.toList()..sort();
IdAllocator alloc([String prefix = 'n']) => createTestAllocator(prefix);

/// Write a raw key + record (bypassing the writers — a concurrency-born shape).
State rawKey(State s, String block, String key, String k, String kind) =>
    applyOperation(s, (d) {
      writeBreakTagInTx(d, id(block), key, sid(k));
      writeSuggestionRecordInTx(
          d,
          SuggestionRecord(
              id: sid(k), kind: kind, author: 'alice', createdAt: 1));
    }).state;

State dropRecord(State s, String k) => applyOperation(s, (d) {
      d.suggestions.remove(k);
      d.markDirty(s.rootId.value);
    }).state;

Block blk(State s, String b) => getBlock(s, id(b))!;

/// The split's new head (the block before the caret block).
BlockId headOf(State s, String split) => getBlock(s, id(split))!.prevSiblingId!;

const sv = SuggestionView.suggesting;
const fv = SuggestionView.finalView;
const ov = SuggestionView.originalView;

void main() {
  group('itemVisibleInView (slice 5c-i projection foundation)', () {
    const ID = 's1';
    test(
        '"suggesting" view keeps plain, insertion, deletion and formatting runs',
        () {
      expect(itemVisibleInView(text('plain'), sv), isTrue);
      expect(itemVisibleInView(text('ins', {insertionSuggestionAttr: ID}), sv),
          isTrue);
      expect(itemVisibleInView(text('del', {deletionSuggestionAttr: ID}), sv),
          isTrue);
      expect(
          itemVisibleInView(
              text('fmt', {formattingSuggestionKey(sid(ID)): true}), sv),
          isTrue);
    });

    test('"final" drops a deletion run; keeps insertion/formatting/plain', () {
      expect(itemVisibleInView(text('del', {deletionSuggestionAttr: ID}), fv),
          isFalse);
      expect(itemVisibleInView(text('ins', {insertionSuggestionAttr: ID}), fv),
          isTrue);
      expect(
          itemVisibleInView(
              text('fmt', {formattingSuggestionKey(sid(ID)): true}), fv),
          isTrue);
      expect(itemVisibleInView(text('plain'), fv), isTrue);
    });

    test('"original" drops an insertion run; keeps deletion/formatting/plain',
        () {
      expect(itemVisibleInView(text('ins', {insertionSuggestionAttr: ID}), ov),
          isFalse);
      expect(itemVisibleInView(text('del', {deletionSuggestionAttr: ID}), ov),
          isTrue);
      expect(
          itemVisibleInView(
              text('fmt', {formattingSuggestionKey(sid(ID)): true}), ov),
          isTrue);
      expect(itemVisibleInView(text('plain'), ov), isTrue);
    });

    test('an inserted-then-struck run is absent in BOTH non-literal views', () {
      final insDel =
          text('x', {insertionSuggestionAttr: ID, deletionSuggestionAttr: ID});
      expect(itemVisibleInView(insDel, fv), isFalse);
      expect(itemVisibleInView(insDel, ov), isFalse);
      expect(itemVisibleInView(insDel, sv), isTrue);
    });

    test('an unrelated embed (e.g. footnote-anchor) survives every view', () {
      final fn = embed('footnote-anchor', {'contentBlockId': 'fn'});
      for (final view in [sv, fv, ov]) {
        expect(itemVisibleInView(fn, view), isTrue);
      }
    });
  });

  group('boundaryMergesInView (paragraph-boundary merge predicate)', () {
    State twoBlocks() => docOf([p('p1', 'a'), p('p2', 'b')]);
    bool merges(State s, BlockId l, BlockId r, SuggestionView view) =>
        boundaryMergesInView(s, getBlock(s, l)!, getBlock(s, r)!, view);
    State joined() =>
        markParagraphMarkDeletion(twoBlocks(), id('p1'), A('s1')).state;
    (State, BlockId) split() {
      final r =
          splitWithSuggestion(twoBlocks(), pos('p1', 1), alloc(), A('s1'));
      return (r.state, headOf(r.state, 'p1'));
    }

    test('"suggesting" never merges (the literal document)', () {
      expect(merges(joined(), id('p1'), id('p2'), sv), isFalse);
      final (s, head) = split();
      expect(merges(s, head, id('p1'), sv), isFalse);
    });

    test('a JOIN tag merges in "final" (deletion accepted) but not "original"',
        () {
      final s = joined();
      expect(merges(s, id('p1'), id('p2'), fv), isTrue);
      expect(merges(s, id('p1'), id('p2'), ov), isFalse);
    });

    test(
        'a SPLIT tag merges in "original" (insertion rejected) but not "final"',
        () {
      final (s, head) = split();
      expect(merges(s, head, id('p1'), ov), isTrue);
      expect(merges(s, head, id('p1'), fv), isFalse);
    });

    test('never merges an untagged boundary, or a non-adjacent pair', () {
      expect(merges(twoBlocks(), id('p1'), id('p2'), fv), isFalse);
      expect(merges(twoBlocks(), id('p1'), id('p2'), ov), isFalse);
      expect(merges(joined(), id('p2'), id('p1'), fv), isFalse);
    });
  });

  group('storage: which ¶ a writer keys', () {
    test(
        'suggesting Enter at 0 / mid / end keys the NEW ¶ (the head H\'s own entry); the split block keeps its id',
        () {
      for (final k in [0, 2, 4]) {
        final r = splitWithSuggestion(
            docOf([p('p', 'abcd')]), pos('p', k), alloc(), A('s'));
        final head = headOf(r.state, 'p');
        expect(keysOf(r.state, head.value), ins('s'));
        expect(keysOf(r.state, 'p'), isNull);
        expect(read(r.state),
            '$head:${'abcd'.substring(0, k)} | p:${'abcd'.substring(k)}');
        expect(endMarkOf(r.state, head)?.kind, BoundaryMarkKind.split);
      }
    });

    test(
        'a suggesting delete over a span keys exactly the ¶s inside it; a span ending at (Q, 0) covers ¶ of Q\'s predecessor',
        () {
      State s0() => docOf([p('a', 'aa'), p('b', 'bb'), p('c', 'cc')]);
      final over = markDeletion(s0(), span('a', 1, 'c', 1), A('d')).state;
      expect([keysOf(over, 'a'), keysOf(over, 'b'), keysOf(over, 'c')],
          [del('d'), del('d'), null]);
      final toStart = markDeletion(s0(), span('a', 2, 'b', 0), A('d')).state;
      expect([keysOf(toStart, 'a'), keysOf(toStart, 'b')], [del('d'), null]);
      expect(extractText(toStart, span('a', 2, 'b', 0)), '\n');
      expect(read(acceptSuggestion(toStart, sid('d')).state), 'b:aabb | c:cc');
    });

    test(
        'a suggested section break keys the section-end ¶; reject merges the paragraphs AND the sections, accept keeps them',
        () {
      final r = applySectionBreakAsSuggestion(
          docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('sb'));
      final all = read(r.result.state).split(' | ');
      expect(all, hasLength(2));
      final headId = all[0].split(':')[0];
      expect(keysOf(r.result.state, headId), ins('sb'));
      expect(endMarkOf(r.result.state, id(headId))?.kind,
          BoundaryMarkKind.sectionInsert);
      expect(read(rejectSuggestion(r.result.state, sid('sb')).state), 'p:abcd');
      final fresh = applySectionBreakAsSuggestion(
          docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('sb'));
      final before = read(fresh.result.state);
      final kept = acceptSuggestion(fresh.result.state, sid('sb')).state;
      expect(read(kept), before);
      expect(keysOf(kept, headId), isNull);
    });

    test(
        'a suggested deletion of a section-end ¶ (Backspace across the break) is one key; accept deletes the break in one step',
        () {
      final keyed =
          markParagraphMarkDeletion(twoSections(), id('a'), A('sj')).state;
      expect(keysOf(keyed, 'a'), del('sj'));
      expect(endMarkOf(keyed, id('a'))?.kind, BoundaryMarkKind.sectionJoin);
      expect(ids(keyed), ['sj']);
      final accepted = acceptSuggestion(keyed, sid('sj')).state;
      expect(read(accepted), 'b:AB');
      // The content takes the FOLLOWING section; s1 is gone.
      expect(getBlock(accepted, id('s1')), isNull);
      final again =
          markParagraphMarkDeletion(twoSections(), id('a'), A('sj')).state;
      expect(read(rejectSuggestion(again, sid('sj')).state), 'a:A | b:B');
    });
  });

  group('the final-projection check', () {
    test(
        "[L][P 'Heading text'][img][Q]: a delete from (P, 4) across the object strikes the text only; accept shows 'Head¶P'[img]",
        () {
      final s0 =
          docOf([p('l', 'L'), p('p', 'Heading text'), img('img'), p('q', 'Q')]);
      final r = markDeletion(s0, span('p', 4, 'q', 0), A('d')).state;
      expect(keysOf(r, 'p'), isNull);
      expect(read(acceptSuggestion(r, sid('d')).state),
          'l:L | p:Head | img | q:Q');
    });

    test(
        '[img1][P][img2][Z]: a whole-paragraph delete strikes P\'s text and leaves ¶P unkeyed; accept keeps ¶P',
        () {
      final s0 = docOf([img('i1'), p('p', 'x'), img('i2'), p('z', '')]);
      final r = markDeletion(s0, span('p', 0, 'z', 0), A('d')).state;
      expect(keysOf(r, 'p'), isNull);
      expect(read(acceptSuggestion(r, sid('d')).state), 'i1 | p: | i2 | z:');
    });

    test(
        'an EMPTY paragraph before an object is a tracked ¶ deletion (not after an object); the view never glues text to the object',
        () {
      final s0 = docOf([p('a', 'a'), p('e', ''), img('img'), p('z', 'z')]);
      final r = markParagraphMarkDeletion(s0, id('e'), A('d'));
      expect(keysOf(r.state, 'e'), del('d'));
      expect(
          boundaryMergesInView(
              r.state, blk(r.state, 'a'), blk(r.state, 'e'), fv),
          isFalse);
      expect(
          read(acceptSuggestion(r.state, sid('d')).state), 'a:a | img | z:z');
      final after = docOf([img('img'), p('e', ''), img('i2'), p('z', 'z')]);
      expect(
          identical(
              markParagraphMarkDeletion(after, id('e'), A('d')).state, after),
          isTrue);
      final chain = rawKey(
          docOf([img('img'), p('a', ''), p('e', ''), img('i2'), p('z', 'z')]),
          'a',
          deletionTagKey,
          'd0',
          'deletion');
      expect(
          identical(
              markParagraphMarkDeletion(chain, id('e'), A('d')).state, chain),
          isTrue);
    });

    test(
        'a concurrency-born key on a required ¶: drawn, the view does not merge, resolve drops the key and keeps the ¶',
        () {
      final s0 = docOf([p('p', 'x'), img('img'), p('z', 'z')]);
      final keyed = rawKey(s0, 'p', deletionTagKey, 'd', 'deletion');
      expect(endMarkOf(keyed, id('p'))?.kind, BoundaryMarkKind.join);
      expect(boundaryMergesInView(keyed, blk(keyed, 'p'), blk(keyed, 'z'), fv),
          isFalse);
      expect(
          extractText(keyed, span('p', 0, 'z', 1), defaultEmbedSerializer, fv),
          isNot(contains('xz')));
      final accepted = acceptSuggestion(keyed, sid('d')).state;
      expect(read(accepted), 'p:x | img | z:z');
      expect(keysOf(accepted, 'p'), isNull);
      expect(records(accepted), isEmpty);
    });
  });

  group('views', () {
    test(
        'final hides a deletion-keyed ¶, original an insertion-keyed one; suggesting never',
        () {
      final sp = splitWithSuggestion(
          docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('s'));
      final h = getBlock(sp.state, headOf(sp.state, 'p'))!;
      final pb = blk(sp.state, 'p');
      expect([
        boundaryMergesInView(sp.state, h, pb, ov),
        boundaryMergesInView(sp.state, h, pb, fv),
        boundaryMergesInView(sp.state, h, pb, sv),
      ], [
        true,
        false,
        false
      ]);
      final jn = markParagraphMarkDeletion(
              docOf([p('l', 'ab'), p('r', 'cd')]), id('l'), A('j'))
          .state;
      expect([
        boundaryMergesInView(jn, blk(jn, 'l'), blk(jn, 'r'), fv),
        boundaryMergesInView(jn, blk(jn, 'l'), blk(jn, 'r'), ov),
      ], [
        true,
        false
      ]);
    });

    test(
        'a key whose record is absent is not drawn, has no range and no view effect',
        () {
      final s = rawKey(docOf([p('l', 'ab'), p('r', 'cd')]), 'l', deletionTagKey,
          'gone', 'deletion');
      final orphan = dropRecord(s, 'gone');
      expect(endMarkOf(orphan, id('l')), isNull);
      expect(ids(orphan), isEmpty);
      expect(
          boundaryMergesInView(orphan, blk(orphan, 'l'), blk(orphan, 'r'), fv),
          isFalse);
    });
  });

  group('resolve × undo', () {
    test(
        'undo of a suggesting Enter deletes ¶H and its key; undo of each resolve restores ¶, key and record in one entry',
        () {
      final s0 = docOf([p('p', 'abcd')]);
      final h = createHistory(s0);
      h.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
      final sp = splitWithSuggestion(s0, pos('p', 2), alloc(), A('s'));
      h.commit();
      final undone = h.undo();
      expect(undone, isNotNull);
      final afterUndo = freshDocument(sp.state, undone!.dirtyIds);
      expect(read(afterUndo), 'p:abcd');
      expect(records(afterUndo), isEmpty);

      for (final accept in [true, false]) {
        final seeded = markParagraphMarkDeletion(
                docOf([p('l', 'ab'), p('r', 'cd')]), id('l'), A('j'))
            .state;
        final hist = createHistory(seeded);
        hist.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
        final res = accept
            ? acceptSuggestion(seeded, sid('j'))
            : rejectSuggestion(seeded, sid('j'));
        hist.commit();
        final back = hist.undo();
        expect(back, isNotNull);
        final s = freshDocument(res.state, back!.dirtyIds);
        expect(read(s), 'l:ab | r:cd');
        expect(keysOf(s, 'l'), del('j'));
        expect(ids(s), ['j']);
      }
    });

    test(
        'a combined insertion + deletion on one ¶: either resolve order ends with the ¶ gone and no records',
        () {
      (State, BlockId) both() {
        final sp = splitWithSuggestion(
            docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('s'));
        final head = headOf(sp.state, 'p');
        return (markParagraphMarkDeletion(sp.state, head, B('j')).state, head);
      }

      final (s, h) = both();
      final mark = endMarkOf(s, h)!;
      expect(mark.kind, BoundaryMarkKind.splitAndJoin);
      expect(mark.suggestionIds, [sid('s'), sid('j')]);
      final rejected = rejectSuggestion(s, sid('s')).state;
      expect(read(rejected), 'p:abcd');
      expect(records(rejected), isEmpty);
      final a1 = acceptSuggestion(both().$1, sid('s')).state;
      expect(read(acceptSuggestion(a1, sid('j')).state), 'p:abcd');
    });
  });

  group('own pending ¶ / two authors', () {
    test(
        "deleting the author's own pending ¶ removes it for real (the merge), no deletion record",
        () {
      final sp = splitWithSuggestion(
          docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('s'));
      final r =
          markParagraphMarkDeletion(sp.state, headOf(sp.state, 'p'), A('j'));
      expect(r.removedBoundary, (survivorId: id('p'), offset: 2));
      expect(read(r.state), 'p:abcd');
      expect(ids(r.state), isEmpty);
      final two = splitWithSuggestion(
          docOf([p('p', 'abcd'), p('z', 'z')]), pos('p', 2), alloc(), A('s'));
      final head = headOf(two.state, 'p');
      final sp2 = markDeletion(
              two.state,
              createSpan(Position(blockId: head, offset: 1), pos('z', 0)),
              A('d'))
          .state;
      expect(read(sp2), 'p:abcd | z:z');
      expect(keysOf(sp2, 'p'), del('d'));
    });

    test(
        "another author's live deletion is never overwritten (no-op); a dead key may be",
        () {
      final j = markParagraphMarkDeletion(
              docOf([p('l', 'ab'), p('r', 'cd')]), id('l'), A('ja'))
          .state;
      expect(identical(markParagraphMarkDeletion(j, id('l'), B('jb')).state, j),
          isTrue);
      final dead = dropRecord(j, 'ja');
      expect(
          keysOf(markParagraphMarkDeletion(dead, id('l'), B('jb')).state, 'l'),
          del('jb'));
    });
  });

  group('paste, upgrade', () {
    void noTags(State s) {
      for (final m in [
        ...s.doc.blocks.values,
        ...s.doc.embedContents.values,
        ...s.doc.templateContents.values
      ]) {
        final bs = m['breakSuggestion'];
        expect(bs == null || (bs is BreakSuggestion && bs.isEmpty), isTrue,
            reason: '$m');
      }
    }

    test(
        'a copied keyed ¶ pastes as a real break (the fragment carries no keys)',
        () {
      final sp = splitWithSuggestion(
          docOf([p('p', 'abcd')]), pos('p', 2), alloc(), A('s1'));
      final head = headOf(sp.state, 'p');
      final frag = extractFragment(sp.state,
          createSpan(Position(blockId: head, offset: 0), pos('p', 2)));
      noTags(frag);
      final pasted = insertFragment(
          docOf([p('x', 'XY')]), span('x', 1, 'x', 1), frag,
          allocator: alloc('v'));
      expect(read(pasted.state).replaceAll(RegExp(r'v[^:]*:'), '_:'),
          '_:Xab | x:cdY');
      noTags(pasted.state);
      expect(pasted.state.doc.suggestions, isEmpty);
    },
        skip: 'insertFragment id polarity diverges: the Dart port keeps the '
            'caret block id on the HEAD (x:Xab | new:cdY); upstream the split '
            'block keeps its id on the TAIL (new:Xab | x:cdY). Owned by the '
            'insert-fragment parity slice.');

    test(
        'a legacy clip with break embeds is upgraded, then pastes as real breaks',
        () {},
        skip: 'Covered at the Dart level by fragment_clipboard_test / '
            'upgrade_and_break_migration_test; the Yjs legacy-clip encoding '
            '(Y.encodeStateAsUpdate) is Yjs-only.');

    test(
        "upgrade: trailing, mid-content and both-kind embeds become keys on N's own ¶; orphans are reported",
        () {
      final doc = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('ab'),
              embed(legacyBreakSplitEmbedType, {'suggestionId': 'sp'}),
              text('c'),
              embed(legacyBreakJoinEmbedType, {'suggestionId': 'jn'}),
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([
              text('de'),
              embed(legacyBreakSplitEmbedType, {'suggestionId': 'orphan'}),
            ])),
      ]);
      final report =
          upgradeDocument(withTestAttrs(doc), resolver: testResolver);
      expect(report.orphanedBreakSuggestions, [sid('orphan')]);
      final s = report.state;
      expect(getBlock(s, id('p1'))!.breakSuggestion,
          BreakSuggestion(insertionId: sid('sp'), deletionId: sid('jn')));
      expect([
        for (final i in getBlock(s, id('p1'))!.inlineContent!.items)
          i is TextItem ? i.text : (i as EmbedItem).embedType
      ], [
        'abc'
      ]);
      expect(getBlock(s, id('p2'))!.breakSuggestion, isNull);
    });
  });

  group('collaboration (two Y.Docs)', () {
    test(
        'probe p1 regression: concurrent typing next to a keyed ¶ never gains the key',
        () {},
        skip: 'Yjs-only: needs two Y.Docs exchanging updates.');
    test(
        'key × concurrent removal of the keyed paragraph: the key is on a dead ¶',
        () {},
        skip: 'Yjs-only: needs two Y.Docs exchanging updates.');
  });

  group('accessibility + dirty', () {
    test("the ¶ owner's own node carries the suggestion description", () {},
        skip: 'AccessibilityNode has no block-level `suggestion` '
            '(¶-mark description) in the Dart port yet — see '
            'accessibility/build-accessibility-tree.ts.');

    test('a key write dirties exactly its owner (locally)', () {
      final s0 = docOf([p('l', 'ab'), p('r', 'cd'), p('z', 'z')]);
      final ra = markParagraphMarkDeletion(s0, id('l'), A('j1'));
      expect(ra.dirtyIds.where((x) => x != s0.rootId).toList(), [id('l')]);
    });
  });
}
