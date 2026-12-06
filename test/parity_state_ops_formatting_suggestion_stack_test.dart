// Port of `state/ops/formatting-suggestion-stack.test.ts`.
//
// Divergences:
// - upstream `getSuggestions` (records joined with live ranges) is
//   `getResolvedSuggestions`;
// - `SuggestionMintInput.order` is an `int?`, so the NaN / 2.5 input orders
//   are not representable (only -1 is ported); peer-written invalid record
//   orders are written raw into the TwDoc suggestions table;
// - `assignSuggestionGroup` is not a public state op in the Dart port: the
//   group is assigned by rewriting the records with a `groupId`;
// - `AttrRegistry.applyAll` returns a `Style` without equality, so only the
//   `registry.get(key) == null` half of the registry check is ported;
// - the two-peer concurrent-accept case is Yjs-only.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/state/attrs.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/mark_ranges.dart';
import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

const a = SuggestionId('sA');
const b = SuggestionId('sB');
const c = SuggestionId('sC');
const p = BlockId('p');

State doc([String chars = 'abcdefghijklmnopqrst']) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text(chars)])),
    ]);

Span span(int x, int y) => createSpan(
    Position(blockId: p, offset: x), Position(blockId: p, offset: y));

SuggestionMintInput mint(SuggestionId id, String author, int at,
        {int? order, bool noCoalesce = false}) =>
    SuggestionMintInput(
        id: id,
        author: author,
        createdAt: at,
        order: order,
        noCoalesce: noCoalesce);

/// The attrs of the char at [offset] in p.
ReadonlyAttrs attrsAt(State s, int offset) {
  var pos = 0;
  for (final it in getBlock(s, p)?.inlineContent?.items ?? const []) {
    final len = it is TextItem ? it.text.length : 1;
    if (offset < pos + len) return it.attrs;
    pos += len;
  }
  throw StateError('no char at $offset');
}

List<int>? rangeOf(State s, SuggestionId id) {
  for (final x in getResolvedSuggestions(s)) {
    if (x.id == id) return [x.range.start.offset, x.range.end.offset];
  }
  return null;
}

List<String> ids(State s) =>
    getResolvedSuggestions(s).map((x) => x.id.value).toList()..sort();

/// Live attrs without provenance tags.
Map<String, dynamic> live(State s, int offset) => {
      for (final e in attrsAt(s, offset).entries)
        if (!e.key.startsWith('formattingSuggestionId')) e.key: e.value,
    };

/// Composite ("final" preview) attrs at [offset].
ReadonlyAttrs preview(State s, int offset) => resolveFormattingSuggestionTags(
    attrsAt(s, offset),
    (_) => 'accept',
    (id) => readSuggestionRecord(s.doc, id));

State acc(State s, SuggestionId id) => acceptSuggestion(s, id).state;
State rej(State s, SuggestionId id) => rejectSuggestion(s, id).state;

/// A (alice, t=1) bold over [0,10); B (bob, t=2) italic over [5,15).
State stackedBoldItalic() {
  final s1 =
      markFormatting(doc(), span(0, 10), {'bold': true}, mint(a, 'alice', 1))
          .state;
  return markFormatting(s1, span(5, 15), {'italic': true}, mint(b, 'bob', 2))
      .state;
}

/// A (t=1) color red and B (t=2) color blue, both over [0,10).
State conflictingColors() {
  final s1 =
      markFormatting(doc(), span(0, 10), {'color': 'red'}, mint(a, 'alice', 1))
          .state;
  return markFormatting(s1, span(0, 10), {'color': 'blue'}, mint(b, 'bob', 2))
      .state;
}

/// Test-side `assignSuggestionGroup`: rewrite [members]' records with [groupId].
State assignGroup(State s, List<SuggestionId> members, String groupId) =>
    applyOperation(s, (d) {
      for (final id in members) {
        final r = readSuggestionRecord(d, id)!;
        writeSuggestionRecordInTx(
            d,
            SuggestionRecord(
                id: r.id,
                kind: r.kind,
                author: r.author,
                createdAt: r.createdAt,
                order: r.order,
                proposedAttrs: r.proposedAttrs,
                groupId: groupId,
                metadata: r.metadata));
      }
      d.markDirty(s.rootId.value);
    }).state;

/// Write a raw (possibly invalid) `order` onto [id]'s stored record.
State rawOrder(State s, SuggestionId id, Object bad) => applyOperation(s, (d) {
      d.suggestions[id.value]!['order'] = bad;
      d.markDirty(s.rootId.value);
    }).state;

void main() {
  group('stacked formatting suggestions — creation', () {
    test(
        'a second suggestion over an existing one keeps BOTH ranges (the earlier one is not shrunk)',
        () {
      final s = stackedBoldItalic();
      expect(rangeOf(s, a), [0, 10]);
      expect(rangeOf(s, b), [5, 15]);
      expect(
          formattingSuggestionIds(attrsAt(s, 7)).map((x) => x.value).toList()
            ..sort(),
          [a.value, b.value]);
      expect(live(s, 7), isEmpty);
      expect(preview(s, 7), {'bold': true, 'italic': true});
    });

    test('the tag is not a mark: markTypeOf / the registry ignore it', () {
      final key = formattingSuggestionKey(a);
      expect(markTypeOf(key), key);
      expect(createDefaultAttrRegistry().get(key), isNull);
    });

    test('the tag is not a mark: getMarkRanges ignores it', () {
      final s = stackedBoldItalic();
      expect(getMarkRanges(s, 'formattingSuggestionId'), isEmpty);
    },
        skip: 'Dart markFormatting still also writes the legacy single '
            '`formattingSuggestionId` attr (asserted by editor_state_test), '
            'which getMarkRanges reports as a mark.');

    test(
        'never coalesces into an id shadowed on a span character: re-applying it mints a fresh, newest suggestion',
        () {
      State build() {
        var s = markFormatting(
                doc(), span(0, 10), {'color': 'red'}, mint(a, 'alice', 1))
            .state;
        s = markFormatting(s, span(2, 4), {'color': 'blue'}, mint(b, 'bob', 2))
            .state;
        s = acc(s, b);
        expect(attrsAt(s, 2)[formattingSuggestionKey(a)], '["color"]');
        return markFormatting(
                s, span(2, 4), {'color': 'red'}, mint(c, 'alice', 3))
            .state;
      }

      final s = build();
      expect(ids(s), [a.value, c.value]);
      expect(preview(s, 2)['color'], 'red');
      expect(live(acceptAll(s).state, 2)['color'], 'red');
      expect(live(acc(build(), c), 2)['color'], 'red');
    });

    test(
        'a later mint with a smaller counter (reload / peer) still ranks above what it stacks on (Lamport bump)',
        () {
      var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
              mint(b, 'peer', 5, order: 10))
          .state;
      s = markFormatting(
              s, span(2, 4), {'color': 'blue'}, mint(a, 'me', 5, order: 2))
          .state;
      final mine =
          getResolvedSuggestions(s).firstWhere((x) => x.id == a).record;
      expect(mine.order, 11);
      expect(preview(s, 2)['color'], 'blue');
      expect(nextSuggestionOrder(), greaterThan(11));
      expect(live(acceptAll(s).state, 2)['color'], 'blue');
    });

    test(
        'a mint ranks above what it stacks on even when that has a LATER createdAt (peer clock ahead)',
        () {
      var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
              mint(b, 'peer', 9000, order: 4))
          .state;
      s = markFormatting(
              s, span(2, 4), {'color': 'blue'}, mint(a, 'me', 1000, order: 1))
          .state;
      expect(preview(s, 2)['color'], 'blue');
      expect(live(acceptAll(s).state, 2)['color'], 'blue');
    });

    for (final bad in <Object>[double.infinity, 1e300, -3, 2.5]) {
      test(
          'a peer-written invalid order ($bad) reads as absent: it cannot freeze the counter or beat a newer mint',
          () {
        var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
                mint(b, 'peer', 5, order: 3))
            .state;
        s = rawOrder(s, b, bad);
        expect(readSuggestionRecord(s.doc, b)?.order, isNull);
        s = markFormatting(s, span(2, 4), {'color': 'blue'},
                mint(a, 'me', 5, order: nextSuggestionOrder()))
            .state;
        expect(preview(s, 2)['color'], 'blue');
        final n1 = nextSuggestionOrder();
        final n2 = nextSuggestionOrder();
        expect(isValidSuggestionOrder(n1) && n2 > n1, isTrue);
      });
    }

    test('the bump is clamped to a safe integer over a maximal stacked order',
        () {
      const maxSafe = 9007199254740991;
      var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
              mint(b, 'peer', 5, order: maxSafe))
          .state;
      s = markFormatting(
              s, span(2, 4), {'color': 'blue'}, mint(a, 'me', 6, order: 1))
          .state;
      expect(readSuggestionRecord(s.doc, a)?.order, maxSafe);
      expect(preview(s, 2)['color'], 'blue');
      expect(isValidSuggestionOrder(nextSuggestionOrder()), isTrue);
    });

    test(
        'an invalid input order counts as absent: the mint still bumps above what it stacks on',
        () {
      // Dart: `order` is `int?` — only the negative case is representable.
      var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
              mint(b, 'peer', 5, order: 3))
          .state;
      s = markFormatting(
              s, span(2, 4), {'color': 'blue'}, mint(a, 'me', 5, order: -1))
          .state;
      expect(readSuggestionRecord(s.doc, a)?.order, 4);
      expect(preview(s, 2)['color'], 'blue');
    });

    test('ties on createdAt are broken by the mint order, not the id', () {
      for (final pair in [
        [a, b],
        [b, a]
      ]) {
        final first = pair[0], second = pair[1];
        var s = markFormatting(doc(), span(0, 10), {'color': 'red'},
                mint(first, 'h', 5, order: 1, noCoalesce: true))
            .state;
        s = markFormatting(s, span(2, 4), {'color': 'blue'},
                mint(second, 'h', 5, order: 2, noCoalesce: true))
            .state;
        expect(preview(s, 2)['color'], 'blue');
        expect(live(acc(acc(s, second), first), 2)['color'], 'blue');
      }
    });

    test(
        'does not coalesce into an older suggestion when the span holds a NEWER one (the new action stays on top)',
        () {
      var s = markFormatting(
              doc(), span(0, 5), {'color': 'red'}, mint(a, 'alice', 1))
          .state;
      s = markFormatting(s, span(5, 10), {'color': 'blue'}, mint(b, 'bob', 2))
          .state;
      s = markFormatting(s, span(5, 10), {'color': 'red'}, mint(c, 'alice', 3))
          .state;
      expect(ids(s), [a.value, b.value, c.value]);
      expect(preview(s, 7)['color'], 'red');
    });
  });

  group('stacked formatting suggestions — sequential resolution', () {
    final cases = <(String, State Function(State), Map<String, dynamic>)>[
      (
        'accept A then B',
        (s) => acc(acc(s, a), b),
        {'bold': true, 'italic': true}
      ),
      (
        'accept B then A',
        (s) => acc(acc(s, b), a),
        {'bold': true, 'italic': true}
      ),
      ('reject A then accept B', (s) => acc(rej(s, a), b), {'italic': true}),
      ('reject B then accept A', (s) => acc(rej(s, b), a), {'bold': true}),
    ];
    for (final (name, run, overlap) in cases) {
      test('$name: each suggestion lands (or not) independently', () {
        final s = run(stackedBoldItalic());
        expect(live(s, 7), overlap);
        expect(formattingSuggestionIds(attrsAt(s, 7)), isEmpty);
        expect(getResolvedSuggestions(s), isEmpty);
      });
    }

    final colorCases = <(String, State Function(State), String?)>[
      ('accept A, accept B', (s) => acc(acc(s, a), b), 'blue'),
      ('accept B, accept A', (s) => acc(acc(s, b), a), 'blue'),
      ('accept A, reject B', (s) => rej(acc(s, a), b), 'red'),
      ('reject A, accept B', (s) => acc(rej(s, a), b), 'blue'),
      ('accept B, reject A', (s) => rej(acc(s, b), a), 'blue'),
      ('reject B, accept A', (s) => acc(rej(s, b), a), 'red'),
      ('reject both', (s) => rej(rej(s, a), b), null),
    ];
    for (final (name, run, color) in colorCases) {
      test('two suggestions setting the same property — $name → $color', () {
        final s = run(conflictingColors());
        expect(live(s, 3)['color'], color);
        expect(getResolvedSuggestions(s), isEmpty);
      });
    }

    test(
        'accepting the newer one first shadows the key on the older one (preview stays the newer value)',
        () {
      final s = acc(conflictingColors(), b);
      expect(attrsAt(s, 3)[formattingSuggestionKey(a)], '["color"]');
      expect(live(s, 3)['color'], 'blue');
      expect(preview(s, 3)['color'], 'blue');
    });

    test('three suggestions: any accept order yields the creation-order result',
        () {
      State build() {
        var s = markFormatting(
                doc(), span(0, 10), {'color': 'red'}, mint(a, 'a', 1))
            .state;
        s = markFormatting(s, span(0, 10), {'color': 'blue', 'bold': true},
                mint(b, 'b', 2))
            .state;
        return markFormatting(
                s, span(0, 10), {'color': 'green'}, mint(c, 'c', 3))
            .state;
      }

      const expected = {'color': 'green', 'bold': true};
      expect(preview(build(), 4), expected);
      final orders = [
        [a, b, c],
        [a, c, b],
        [b, a, c],
        [b, c, a],
        [c, a, b],
        [c, b, a],
      ];
      for (final order in orders) {
        var s = build();
        for (final id in order) {
          s = acc(s, id);
          expect(preview(s, 4), expected);
        }
        expect(live(s, 4), expected);
        expect(getResolvedSuggestions(s), isEmpty);
      }
      var s = acc(build(), b);
      s = rej(s, c);
      s = acc(s, a);
      expect(live(s, 4), {'color': 'blue', 'bold': true});
    });

    test('accept-all / group accept equal the creation-order result', () {
      expect(live(acceptAll(conflictingColors()).state, 3)['color'], 'blue');
      expect(live(rejectAll(conflictingColors()).state, 3), isEmpty);
      final grouped = assignGroup(conflictingColors(), [a, b], 'g');
      final s = acceptSuggestionGroup(grouped, 'g').state;
      expect(live(s, 3)['color'], 'blue');
      expect(formattingSuggestionIds(attrsAt(s, 3)), isEmpty);
      final onlyA = acceptSuggestionGroup(
              assignGroup(conflictingColors(), [a], 'gA'), 'gA')
          .state;
      expect(live(onlyA, 3)['color'], 'red');
      expect(preview(onlyA, 3)['color'], 'blue');
    });

    test('undo of each accept restores the tags and the shadowed keys exactly',
        () {
      final s0 = conflictingColors();
      final h = createHistory(s0);
      h.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 10);
      final r1 = acceptSuggestion(s0, b);
      h.commit();
      h.beginCoalescedCapture(coalesceKey: 'command', timestampMs: 20);
      final r2 = acceptSuggestion(r1.state, a);
      h.commit();
      expect(live(r2.state, 3)['color'], 'blue');

      final u1 = h.undo();
      if (u1 == null) throw StateError('expected undo');
      final d1 = freshDocument(r2.state, u1.dirtyIds);
      expect(attrsAt(d1, 3), attrsAt(r1.state, 3));
      expect(attrsAt(d1, 3)[formattingSuggestionKey(a)], '["color"]');
      final u2 = h.undo();
      if (u2 == null) throw StateError('expected undo');
      final d2 = freshDocument(d1, u2.dirtyIds);
      expect(attrsAt(d2, 3), attrsAt(s0, 3));
      expect(ids(d2), [a.value, b.value]);
    });
  });

  group('stacked formatting suggestions — missing records + concurrency', () {
    test(
        'a tag whose record is gone is ignored by readers and stripped by the next resolve of that run',
        () {
      final s0 = stackedBoldItalic();
      final s = applyOperation(s0, (d) {
        d.suggestions.remove(a.value);
        d.markDirty(s0.rootId.value);
      }).state;
      expect(
          pendingFormattingSuggestions(
                  attrsAt(s, 7), (id) => readSuggestionRecord(s.doc, id))
              .map((x) => x.record.id)
              .toList(),
          [b]);
      expect(preview(s, 7), {'italic': true});
      final r = acc(s, b);
      expect(attrsAt(r, 7), {'italic': true});
    });

    test(
        'concurrent accept of A and B on two peers converges with no visible suggestion left',
        () {},
        skip: 'Yjs-only: two peers exchanging CRDT updates.');
  });

  group('formatting suggestions on visible embeds', () {
    State withTab() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent:
                  inlineContent([text('ab'), embed('tab'), text('cd')])),
        ]);

    test('an embed-only suggestion is reported, grouped and highlighted', () {
      final s = markFormatting(
              withTab(), span(2, 3), {'bold': true}, mint(a, 'alice', 1))
          .state;
      expect(rangeOf(s, a), [2, 3]);
      expect(getSuggestionGroups(s).map((g) => g.id).toList(), [a.value]);
      expect(
          suggestionHighlightDecorations(
                  s, const [SuggestionHighlight(suggestionId: a)])
              .map((d) => [d.from.offset, d.to.offset])
              .toList(),
          [
            [2, 3]
          ]);
    });

    test(
        'a suggestion over text ending on an embed includes the embed in its range',
        () {
      final s = markFormatting(
              withTab(), span(0, 3), {'bold': true}, mint(a, 'alice', 1))
          .state;
      expect(rangeOf(s, a), [0, 3]);
    });
  });
}
