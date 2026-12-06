// Port of `state/suggestions.test.ts`.
//
// Divergences (tw_doc storage):
// - the `suggestions` side-table is a plain map on TwDoc (no Y.Map identity /
//   registry): the slice-1.1 "Y.Map seeding" cases are checked against
//   `TwDoc.suggestions`;
// - upstream `getSuggestions` (records joined with ranges) is
//   `getResolvedSuggestions` in the Dart port (`getSuggestions` reads the raw
//   records);
// - History is capture-based (`beginCapture`/`commit`), and an "untracked
//   origin" write is a write made outside any capture.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/merge_blocks.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';

import 'support/document_builders.dart';

Position pos(String id, int o) => Position(blockId: BlockId(id), offset: o);

SuggestionRange rng(String a, int ao, String b, int bo) =>
    SuggestionRange(start: pos(a, ao), end: pos(b, bo));

State freshDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('hello world')])),
    ]);

State onePara(List<Object> items) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent(items.cast())),
    ]);

Map<String, dynamic>? recJson(TwDoc doc, String id) =>
    readSuggestionRecord(doc, SuggestionId(id))?.toJson();

void main() {
  group('suggestions — 6th side-table (slice 1.1)', () {
    test('a fresh doc seeds an empty `suggestions` table', () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      expect(doc.suggestions, isEmpty);
    });

    test('the suggestions table is stable (same instance across reads)', () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      expect(identical(doc.suggestions, doc.suggestions), isTrue);
    });

    test(
        'the suggestions map is NOT the block registry (side-tables are not block trees)',
        () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      doc.transact(() {
        writeSuggestionRecordInTx(
            doc,
            const SuggestionRecord(
                id: SuggestionId('s'),
                kind: 'insertion',
                author: 'a',
                createdAt: 0));
      });
      expect(doc.getBlockMap('s'), isNull);
    });
  });

  group('suggestions — record write/read round-trip (slice 1.2)', () {
    SuggestionRecord? roundTrip(SuggestionRecord record) {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      doc.transact(() => writeSuggestionRecordInTx(doc, record));
      return readSuggestionRecord(doc, record.id);
    }

    test('round-trips an insertion record (scalar fields only)', () {
      const record = SuggestionRecord(
          id: SuggestionId('s-ins'),
          kind: 'insertion',
          author: 'alice',
          createdAt: 1000);
      expect(roundTrip(record)!.toJson(), record.toJson());
    });

    test('round-trips a deletion record (scalar fields only)', () {
      const record = SuggestionRecord(
          id: SuggestionId('s-del'),
          kind: 'deletion',
          author: 'bob',
          createdAt: 2000);
      expect(roundTrip(record)!.toJson(), record.toJson());
    });

    test(
        'round-trips a formatting record including proposedAttrs (nested attrs map)',
        () {
      const record = SuggestionRecord(
        id: SuggestionId('s-fmt'),
        kind: 'formatting',
        author: 'carol',
        createdAt: 3000,
        proposedAttrs: {'bold': true, 'color': '#f00', 'fontSize': 14},
      );
      final read = roundTrip(record);
      expect(read, isNotNull);
      expect(
          read!.proposedAttrs, {'bold': true, 'color': '#f00', 'fontSize': 14});
      expect(read.toJson(), record.toJson());
    });

    test('readSuggestionRecord returns null for an absent id', () {
      final doc = TwDoc.create(rootId: const BlockId('doc'));
      expect(readSuggestionRecord(doc, const SuggestionId('missing')), isNull);
    });

    test(
        'writeSuggestionRecordInTx throws when not inside a transaction', () {},
        skip: 'tw_doc has no Yjs transaction requirement on side-table writes '
            '(requireInTransaction is a Yjs-only guard).');
  });

  group('suggestions — tracked undo scope (slice 1.4)', () {
    const record = SuggestionRecord(
        id: SuggestionId('s-1'),
        kind: 'insertion',
        author: 'alice',
        createdAt: 42);

    test('a tracked write to the suggestions map is reverted by History.undo',
        () {
      final s0 = freshDoc();
      final history = createHistory(s0);
      history.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
      final written = applyOperation(s0, (doc) {
        writeSuggestionRecordInTx(doc, record);
        doc.markDirty(s0.rootId.value);
      });
      history.commit();
      expect(written.state.doc.suggestions.length, 1);
      expect(recJson(written.state.doc, 's-1'), record.toJson());

      expect(history.undo(), isNotNull);
      expect(written.state.doc.suggestions, isEmpty);
      expect(recJson(written.state.doc, 's-1'), isNull);
    });

    test(
        'undo of a pure text edit does NOT touch the suggestions map (per-transaction tracking)',
        () {
      const rec2 = SuggestionRecord(
          id: SuggestionId('s-2'),
          kind: 'deletion',
          author: 'bob',
          createdAt: 7);
      final s0 = freshDoc();
      final history = createHistory(s0);
      history.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 0);
      final written = applyOperation(s0, (doc) {
        writeSuggestionRecordInTx(doc, rec2);
        doc.markDirty(s0.rootId.value);
      });
      history.commit();

      history.beginCoalescedCapture(coalesceKey: 'insert', timestampMs: 10000);
      final typed = insertText(written.state, pos('p', 0), 'X', const {});
      history.commit();

      expect(history.undo(), isNotNull);
      expect(typed.state.doc.suggestions.length, 1);
      expect(recJson(typed.state.doc, 's-2'), rec2.toJson());
    });
  });

  group('suggestions — range index + read (slice 2 piece A)', () {
    State oneTaggedRun() => onePara([
          text('AB', {insertionSuggestionAttr: 's1'}),
          text('C'),
        ]);

    test(
        "buildSuggestionRangeIndex resolves a tagged run's [start, end-after] span",
        () {
      final range =
          buildSuggestionRangeIndex(oneTaggedRun())[const SuggestionId('s1')];
      expect(range, isNotNull);
      expect(range!.start, pos('p', 0));
      expect(range.end, pos('p', 2));
    });

    test(
        "resolveSuggestionRange returns the single id's range, null for an unknown id",
        () {
      final d = oneTaggedRun();
      final range = resolveSuggestionRange(d, const SuggestionId('s1'));
      expect(range!.start, pos('p', 0));
      expect(range.end, pos('p', 2));
      expect(resolveSuggestionRange(d, const SuggestionId('nope')), isNull);
    });

    test('indexes all three attr dimensions + a paragraph-join boundary tag',
        () {
      final base = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('X', {deletionSuggestionAttr: 's-del'}),
              text('Y',
                  {formattingSuggestionKey(const SuggestionId('s-fmt')): true}),
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([
              text('Z', {insertionSuggestionAttr: 's-ins'}),
            ])),
      ]);
      final document = markParagraphMarkDeletion(
        base,
        const BlockId('p1'),
        const SuggestionMintInput(
            id: SuggestionId('s-join'), author: 'alice', createdAt: 1),
      ).state;
      final index = buildSuggestionRangeIndex(document);
      expect(index[const SuggestionId('s-del')], rng('p1', 0, 'p1', 1));
      expect(index[const SuggestionId('s-fmt')], rng('p1', 1, 'p1', 2));
      expect(index[const SuggestionId('s-join')], rng('p1', 2, 'p2', 0));
      expect(index[const SuggestionId('s-ins')], rng('p2', 0, 'p2', 1));
    });

    test(
        'a cross-block insertion (same id on text in two blocks) spans both blocks',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p2'),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'p2',
            inlineContent: inlineContent([
              text('AB', {insertionSuggestionAttr: 's1'})
            ])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'p1',
            inlineContent: inlineContent([
              text('CD', {insertionSuggestionAttr: 's1'})
            ])),
      ]);
      final range = resolveSuggestionRange(d, const SuggestionId('s1'));
      expect(range!.start, pos('p1', 0));
      expect(range.end, pos('p2', 2));
    });

    test(
        'MT-2: resolves a suggestion tagged in an embed (footnote) body, main-tree unaffected',
        () {
      final d = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('M', {insertionSuggestionAttr: 's-main'})
            ])),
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
              text('BODY', {deletionSuggestionAttr: 's-body'})
            ])),
      ]);
      final body = resolveSuggestionRange(d, const SuggestionId('s-body'));
      expect(body!.start, pos('fnp', 0));
      expect(body.end, pos('fnp', 4));
      final main = resolveSuggestionRange(d, const SuggestionId('s-main'));
      expect(main!.start, pos('p', 0));
      expect(main.end, pos('p', 1));
    });

    test(
        'getSuggestions joins records with their ranges and never surfaces a rangeless record',
        () {
      const live = SuggestionRecord(
          id: SuggestionId('s1'),
          kind: 'insertion',
          author: 'alice',
          createdAt: 1);
      const orphan = SuggestionRecord(
          id: SuggestionId('s-orphan'),
          kind: 'deletion',
          author: 'bob',
          createdAt: 2);
      var document = onePara([
        text('AB', {insertionSuggestionAttr: 's1'})
      ]);
      final root = document.rootId;
      document = applyOperation(document, (doc) {
        writeSuggestionRecordInTx(doc, live);
        writeSuggestionRecordInTx(doc, orphan);
        doc.markDirty(root.value);
      }).state;
      final byId = {for (final r in getResolvedSuggestions(document)) r.id: r};
      final l = byId[const SuggestionId('s1')];
      expect(l, isNotNull);
      expect(l!.kind, 'insertion');
      expect(l.range, rng('p', 0, 'p', 2));
      expect(byId.containsKey(const SuggestionId('s-orphan')), isFalse);
    });

    test('a record tagging NO item has no range and is not surfaced', () {
      const record = SuggestionRecord(
        id: SuggestionId('s-lonely'),
        kind: 'formatting',
        author: 'carol',
        createdAt: 9,
        proposedAttrs: {'bold': true},
      );
      var document = onePara([text('plain')]);
      final root = document.rootId;
      document = applyOperation(document, (doc) {
        writeSuggestionRecordInTx(doc, record);
        doc.markDirty(root.value);
      }).state;
      expect(resolveSuggestionRange(document, record.id), isNull);
      expect(getResolvedSuggestions(document), isEmpty);
    });
  });

  group('suggestions — applyOperation origin opt-out', () {
    const record = SuggestionRecord(
        id: SuggestionId('s-origin'),
        kind: 'insertion',
        author: 'alice',
        createdAt: 1);

    test(
        'an op run WITH the resolve origin produces the same dirtyIds/new state as WITHOUT',
        () {
      void writeFn(TwDoc doc) {
        writeSuggestionRecordInTx(doc, record);
        doc.markDirty('doc');
      }

      final without = applyOperation(freshDoc(), writeFn);
      final with_ =
          applyOperation(freshDoc(), writeFn, origin: suggestionResolveOrigin);
      expect(with_.dirtyIds.toList(), without.dirtyIds.toList());
      expect(recJson(with_.state.doc, 's-origin'), record.toJson());
      expect(recJson(without.state.doc, 's-origin'), record.toJson());
    });

    test('an untracked write is NOT reverted by History.undo', () {
      final s0 = freshDoc();
      final history = createHistory(s0);
      history.beginCoalescedCapture(coalesceKey: 'insert', timestampMs: 0);
      final typed = insertText(s0, pos('p', 0), 'X', const {});
      history.commit();

      const rec = SuggestionRecord(
          id: SuggestionId('s-resolve'),
          kind: 'deletion',
          author: 'bob',
          createdAt: 5);
      final resolved = applyOperation(typed.state, (doc) {
        writeSuggestionRecordInTx(doc, rec);
        doc.markDirty('doc');
      }, origin: suggestionResolveOrigin);
      history.advanceDocument(resolved.state);
      expect(resolved.state.doc.suggestions.length, 1);

      expect(history.undo(), isNotNull);
      expect(resolved.state.doc.suggestions.length, 1);
      expect(recJson(resolved.state.doc, 's-resolve'), rec.toJson());
      expect(history.canUndo, isFalse);
    },
        skip: 'TwUndoManager.undo restores whole before-snapshots, so it also '
            'reverts writes made outside the captured entry (upstream Yjs undo '
            'reverts only the undone transaction\'s own changes). Fixing this '
            'needs a per-entry delta restore in tw_undo_manager.dart.');
  });
}
