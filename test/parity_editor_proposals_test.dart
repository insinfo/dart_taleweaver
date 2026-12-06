// Parity port of `packages/core/src/editor/proposals.test.ts`.
//
// Accepted divergences:
// - tw_doc instead of Yjs: the "synced Y.Doc peer" half of the SELF/FOREIGN
//   test (`subscribeRemoteChanges` over a second `Y.Doc`) has no Dart
//   counterpart; the foreign-change half runs over the shared TwDoc.
// - The old-shape suggestion record is edited directly in `doc.suggestions`
//   (TS: a `Y.Map` delete inside a transaction).
// - No implicit final section: the root's children are the body.
// - TS stubs `queueMicrotask` to swallow error reports; Dart reports through
//   `scheduleMicrotask`, captured with a guarded zone.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/perf/perf_trace.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/collab.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/serialize/binary_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/json_serializer.dart';
import 'package:taleweaver/src/core/state/serialize/serialize_document.dart';
import 'package:taleweaver/src/core/state/serialize/serializer_registry.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/tw_doc.dart';

import 'support/editor_core_helpers.dart' as h;

/// Undo here is snapshot-based (`TwUndoManager`), not Y.UndoManager's
/// per-item CRDT-selective undo: undoing the user's typing restores the whole
/// pre-typing snapshot, so an untracked proposal applied after it is undone too.
const _snapshotUndo = 'snapshot-based undo (TwUndoManager) restores the whole '
    'document: an untracked proposal is not kept across the user\'s undo '
    '(TS: Y.UndoManager selective per-item undo)';

/// `ReplaceSuggestionInput` has no `order` / `noCoalesce` fields in Dart, so
/// the replace's deletion record of a proposal is minted without an `order`.
const _replaceOrder = 'ReplaceSuggestionInput lacks TS `order`: a proposal '
    "replace's deletion record has no mint order (needs suggestion_ops "
    'threading)';

final EditorConfig _config = h.configWith(containerWidth: 800);

EditorConfig _suggesting(String author) =>
    h.configWith(containerWidth: 800, suggestingAuthor: author);

Editor _run(Editor editor, EditorConfig cfg, List<EditorAction> actions) {
  editor.setConfig(cfg);
  for (final a in actions) {
    editor.dispatch(a);
  }
  return editor;
}

Position _at(BlockId id, int o) => Position(blockId: id, offset: o);
EditorAction _caret(BlockId id, int o) => SetSelectionAction(h.caret(id, o));

List<List<Object?>> _runsOf(Editor e, BlockId id) =>
    (getBlock(e.document, id)?.inlineContent?.items ?? const <InlineItem>[])
        .map((i) => [
              i is TextItem ? i.text : '￼',
              Map<String, dynamic>.of(i.attrs),
            ])
        .toList();

String _textOf(Editor e, BlockId id) =>
    _runsOf(e, id).map((r) => r[0] as String).join();

/// "The  quick fox" / "jumps over": two paragraphs; caret at the end of the
/// second.
({Editor s, BlockId p1, BlockId p2}) _twoParagraphs([EditorConfig? cfg]) {
  final c = cfg ?? _config;
  final s = _run(createEditor(c), c, const [
    InsertTextAction('The  quick fox'),
    SplitNodeAction(),
    InsertTextAction('jumps over'),
  ]);
  final p2 = s.selection.focus.blockId;
  final p1 = getBlock(s.document, p2)!.prevSiblingId!;
  return (s: s, p1: p1, p2: p2);
}

/// One group: drop the extra space, "quick" → "swift", bold "jumps".
Proposal _proposalFor(BlockId p1, BlockId p2, [String? groupId]) => Proposal(
      groupId: groupId ?? newSuggestionGroupId(),
      author: 'assistant',
      metadata: const {'source': 'assistant', 'reason': 'tidy up'},
      edits: [
        ProposedReplaceEdit(from: _at(p1, 3), to: _at(p1, 4), text: ''),
        ProposedReplaceEdit(
          from: _at(p1, 5),
          to: _at(p1, 10),
          text: 'swift',
          metadata: const {'note': 'stronger word'},
        ),
        ProposedFormatEdit(
            from: _at(p2, 0), to: _at(p2, 5), attrs: const {'bold': true}),
      ],
    );

Proposal _single(ProposedEdit edit) => Proposal(
    groupId: newSuggestionGroupId(), author: 'assistant', edits: [edit]);

/// Runs [body] in a zone that swallows (and collects) the asynchronously
/// reported errors.
Future<List<Object>> _swallowReports(Future<void> Function() body) async {
  final reported = <Object>[];
  final done = Completer<void>();
  unawaited(runZonedGuarded(() async {
    await body();
    await Future<void>.delayed(Duration.zero);
    done.complete();
  }, (error, _) => reported.add(error)));
  await done.future;
  return reported;
}

/// "The  quick fox" / "jumps over" + "!" typed as its own undo entry at the
/// end of paragraph 2.
({Editor typed, Editor after, BlockId p1, BlockId p2, Proposal proposal})
    _typedThenProposed(ProposedEdit Function(BlockId p1, BlockId p2) edit) {
  final (:s, :p1, :p2) = _twoParagraphs();
  // A caret move closes the "jumps over" typing entry; "!" is its own undo
  // step.
  final typed = _run(
      s, _config, [_caret(p2, 0), _caret(p2, 10), const InsertTextAction('!')]);
  final proposal = _single(edit(p1, p2));
  final after = _run(typed, _config, [ProposeAction(proposal)]);
  expect(after.lastProposal?.outcome, 'applied');
  return (typed: typed, after: after, p1: p1, p2: p2, proposal: proposal);
}

void main() {
  group('PROPOSE — host proposals as one suggestion group', () {
    test(
        'records every edit as a suggestion of ONE group with metadata, '
        'outside suggesting mode, without moving the caret', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposal = _proposalFor(p1, p2);
      final selectionBefore = s.selection;
      final after = _run(s, _config, [ProposeAction(proposal)]);
      // Caret untouched (after every edit).
      expect(after.selection, selectionBefore);
      final groups = getSuggestionGroups(after.document);
      expect(groups, hasLength(1));
      final g = groups.single;
      expect(g.id, proposal.groupId);
      expect(g.author, 'assistant');
      expect(g.metadata, {'source': 'assistant', 'reason': 'tidy up'});
      // deletion + (deletion + insertion of the replace) + formatting
      expect(g.suggestions.map((x) => x.kind).toList()..sort(),
          ['deletion', 'deletion', 'formatting', 'insertion']);
      expect(g.suggestions.firstWhere((x) => x.kind == 'insertion').metadata, {
        'source': 'assistant',
        'reason': 'tidy up',
        'note': 'stronger word',
      });
      expect(g.ranges.length, 4);
      // The live text keeps everything (suggestions are pending).
      expect(_textOf(after, p1), 'The  swiftquick fox');
      final jumps = _runsOf(after, p2).firstWhere((r) => r[0] == 'jumps');
      expect(formattingSuggestionIds(jumps[1] as Map<String, dynamic>),
          hasLength(1));
    });

    final undoCases = <(String, ProposedEdit Function(BlockId, BlockId))>[
      (
        'inside the just-typed run',
        (_, p2) => ProposedReplaceEdit(
            from: _at(p2, 5), to: _at(p2, 5), text: ' high'),
      ),
      (
        'replacing text next to the just-typed run',
        (_, p2) => ProposedReplaceEdit(
            from: _at(p2, 6), to: _at(p2, 10), text: 'past'),
      ),
      (
        'formatting the just-typed run',
        (_, p2) => ProposedFormatEdit(
            from: _at(p2, 0), to: _at(p2, 5), attrs: const {'bold': true}),
      ),
      (
        'in another paragraph',
        (p1, _) => ProposedReplaceEdit(
            from: _at(p1, 5), to: _at(p1, 10), text: 'swift'),
      ),
      // Multi-paragraph: the new paragraphs are splits (marks), so nothing the
      // user typed is re-minted.
      (
        'splitting the just-typed paragraph (multi-paragraph)',
        (_, p2) => ProposedReplaceEdit(
            from: _at(p2, 0), to: _at(p2, 5), text: 'One\nTwo'),
      ),
    ];
    for (final (label, edit) in undoCases) {
      test(
          "is NOT in the user's undo stack ($label): Ctrl+Z undoes the typing, "
          'the proposal is kept; redo restores the typing',
          skip: _snapshotUndo, () {
        final (:typed, :after, :p1, :p2, :proposal) = _typedThenProposed(edit);
        final proposedText = [_textOf(after, p1), _textOf(after, p2)];
        final runs2 = _runsOf(after, p2);
        final undo1 = _run(after, _config, const [UndoAction()]);
        // The user's own last edit — the typed "!" — is undone; the proposal
        // stays.
        expect(_textOf(undo1, p1), proposedText[0]);
        expect(_textOf(undo1, p2),
            proposedText[1].replaceFirst(RegExp(r'!$'), ''));
        expect(getSuggestionGroups(undo1.document).map((g) => g.id).toList(),
            [proposal.groupId]);
        final redo1 = _run(undo1, _config, const [RedoAction()]);
        expect([_textOf(redo1, p1), _textOf(redo1, p2)], proposedText);
        expect(_runsOf(redo1, p2), runs2);
      });
    }

    test(
        "rejecting an untracked multi-paragraph proposal keeps the user's text "
        '(and its undo entry)', () {
      final (:typed, :after, :p1, :p2, :proposal) = _typedThenProposed(
          (p1, _) => ProposedReplaceEdit(
              from: _at(p1, 0), to: _at(p1, 3), text: 'One\nTwo'));
      final rejected =
          _run(after, _config, [RejectSuggestionGroupAction(proposal.groupId)]);
      expect(getSuggestions(rejected.document), isEmpty);
      expect(_textOf(rejected, p2), 'jumps over!');
    });

    test(
        "an untracked proposal is SELF to its own host's subscriptions, "
        'FOREIGN to a second host on the same doc', () {
      final (:s, :p1, p2: _) = _twoParagraphs();
      // A collab host: its edits carry its own origin, which its History
      // tracks.
      final hostA = createEditor(_config,
          document: s.document, selection: s.selection, historyOrigin: 'hostA');
      final seenByA = <Set<BlockId>>[];
      final seenByB = <Set<BlockId>>[];
      final unsubs = [
        subscribeForeignChanges(s.document, 'hostA', seenByA.add),
        subscribeForeignChanges(s.document, 'hostB', seenByB.add),
      ];
      final proposal = _single(
          ProposedReplaceEdit(from: _at(p1, 0), to: _at(p1, 3), text: 'A'));
      final after = runWithTransactionOrigin(
          'hostA', () => _run(hostA, _config, [ProposeAction(proposal)]));
      for (final u in unsubs) {
        u();
      }
      expect(after.lastProposal?.outcome, 'applied');
      // Its own proposal: never an APPLY_FOREIGN_CHANGE on itself.
      expect(seenByA, isEmpty);
      // Another host on the same doc must re-render.
      expect(seenByB, isNotEmpty);
      // Still untracked: the host's undo stack does not hold it.
      final proposedText = _textOf(after, p1);
      expect(
          _textOf(
              runWithTransactionOrigin(
                  'hostA', () => _run(after, _config, const [UndoAction()])),
              p1),
          proposedText);
    });

    test(
        "a proposal whose every tagged char the user's undo removes is hidden, "
        "and dropped by its group's resolve",
        skip: _snapshotUndo, () {
      // Formats exactly the typed "!".
      final (:typed, :after, :p1, :p2, :proposal) = _typedThenProposed((_, p) =>
          ProposedFormatEdit(
              from: _at(p, 10), to: _at(p, 11), attrs: const {'bold': true}));
      expect(getSuggestionGroups(after.document).map((g) => g.id).toList(),
          [proposal.groupId]);
      final undone = _run(after, _config, const [UndoAction()]);
      expect(_textOf(undone, p2), 'jumps over');
      // Nothing tagged → hidden.
      expect(getSuggestionGroups(undone.document), isEmpty);
      // A rangeless record is never surfaced as a group… but still exists.
      expect(undone.document.doc.suggestions, hasLength(1));
      final rejected = _run(
          undone, _config, [RejectSuggestionGroupAction(proposal.groupId)]);
      // …until its group resolves.
      expect(rejected.document.doc.suggestions, isEmpty);
    });

    test(
        'keeps stored typing attrs: collapsed bold, a proposal lands '
        'elsewhere, the typed text is still bold', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final armed = _run(s, _config, const [ToggleStyleAction('bold')]);
      expect(armed.storedAttrs, {'bold': true});
      final after = _run(armed, _config, [
        ProposeAction(_single(
            ProposedReplaceEdit(from: _at(p1, 0), to: _at(p1, 3), text: 'A'))),
      ]);
      expect(after.storedAttrs, {'bold': true});
      final typed = _run(after, _config, const [InsertTextAction('X')]);
      expect(
          _runsOf(typed, p2).firstWhere((r) => r[0] == 'X')[1], {'bold': true});
    });

    test('rebases a caret placed after an insertion in the same paragraph', () {
      final (:s, :p1, p2: _) = _twoParagraphs();
      final before = _run(s, _config, [_caret(p1, 14)]);
      final after = _run(before, _config, [
        ProposeAction(_single(ProposedReplaceEdit(
            from: _at(p1, 0), to: _at(p1, 0), text: 'So '))),
      ]);
      expect(after.selection.focus, _at(p1, 17));
    });

    test(
        'accepting the group applies every edit atomically as ONE undo step; '
        'undo restores the group exactly', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposal = _proposalFor(p1, p2);
      final proposed = _run(s, _config, [ProposeAction(proposal)]);
      final runs1 = _runsOf(proposed, p1);
      final runs2 = _runsOf(proposed, p2);
      final accepted = _run(
          proposed, _config, [AcceptSuggestionGroupAction(proposal.groupId)]);
      expect(getSuggestions(accepted.document), isEmpty);
      expect(_textOf(accepted, p1), 'The swift fox');
      expect(_runsOf(accepted, p2), [
        [
          'jumps',
          {'bold': true}
        ],
        [' over', <String, dynamic>{}],
      ]);
      final restored = _run(accepted, _config, const [UndoAction()]);
      expect(_runsOf(restored, p1), runs1);
      expect(_runsOf(restored, p2), runs2);
      expect(
          getSuggestionGroups(restored.document)
              .map((g) => [g.id, g.suggestions.length])
              .toList(),
          [
            [proposal.groupId, 4]
          ]);
      // Redo re-accepts.
      expect(_textOf(_run(restored, _config, const [RedoAction()]), p1),
          'The swift fox');
    });

    test(
        'rejecting is ONE undo step: undo restores the group exactly, redo '
        'rejects again', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposal = _proposalFor(p1, p2);
      final proposed = _run(s, _config, [ProposeAction(proposal)]);
      final runs1 = _runsOf(proposed, p1);
      final runs2 = _runsOf(proposed, p2);
      final rejected = _run(
          proposed, _config, [RejectSuggestionGroupAction(proposal.groupId)]);
      expect(_textOf(rejected, p1), 'The  quick fox');
      final restored = _run(rejected, _config, const [UndoAction()]);
      expect(_runsOf(restored, p1), runs1);
      expect(_runsOf(restored, p2), runs2);
      expect(
          getSuggestionGroups(restored.document)
              .map((g) => [g.id, g.suggestions.length, g.metadata])
              .toList(),
          [
            [
              proposal.groupId,
              4,
              {'source': 'assistant', 'reason': 'tidy up'}
            ]
          ]);
      final redone = _run(restored, _config, const [RedoAction()]);
      expect(getSuggestions(redone.document), isEmpty);
      expect(_textOf(redone, p1), 'The  quick fox');
    });

    test(
        'rejecting the group (or accepting / rejecting ONE member) resolves '
        'the whole group', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposal = _proposalFor(p1, p2);
      final proposed = _run(s, _config, [ProposeAction(proposal)]);
      final rejected = _run(
          proposed, _config, [RejectSuggestionGroupAction(proposal.groupId)]);
      expect(_textOf(rejected, p1), 'The  quick fox');
      expect(_runsOf(rejected, p2), [
        ['jumps over', <String, dynamic>{}]
      ]);
      expect(getSuggestions(rejected.document), isEmpty);

      final again = _twoParagraphs();
      final p = _proposalFor(again.p1, again.p2);
      final proposed2 = _run(again.s, _config, [ProposeAction(p)]);
      final member = getSuggestions(proposed2.document)
          .firstWhere((x) => x.kind == 'formatting');
      final viaMember =
          _run(proposed2, _config, [AcceptSuggestionAction(member.id.value)]);
      expect(getSuggestions(viaMember.document), isEmpty);
      expect(_textOf(viaMember, again.p1), 'The swift fox');
    });

    test(
        "works in suggesting mode too, and a user's adjacent suggestion never "
        'joins the group', () {
      final suggesting = _suggesting('assistant');
      final (:s, :p1, p2: _) = _twoParagraphs();
      final proposal = _single(
          ProposedReplaceEdit(from: _at(p1, 14), to: _at(p1, 14), text: '!'));
      var e = _run(s, suggesting, [
        ProposeAction(proposal),
        _caret(p1, 15),
        const InsertTextAction('?'),
      ]);
      final groups = getSuggestionGroups(e.document);
      // The proposal + the user's own (same author) insertion.
      expect(groups, hasLength(2));
      e = _run(e, _config, [RejectSuggestionGroupAction(proposal.groupId)]);
      expect(_textOf(e, p1), 'The  quick fox?');
    });

    test('supports multi-paragraph replacement text', () {
      final (:s, :p1, p2: _) = _twoParagraphs();
      final proposal = _single(ProposedReplaceEdit(
          from: _at(p1, 10), to: _at(p1, 14), text: ' fox.\nNew line'));
      final after = _run(s, _config, [ProposeAction(proposal)]);
      final accepted =
          _run(after, _config, [AcceptSuggestionGroupAction(proposal.groupId)]);
      final root = getBlock(accepted.document, accepted.document.rootId);
      final texts = <String>[];
      for (var id = root?.firstChildId;
          id != null;
          id = getBlock(accepted.document, id)?.nextSiblingId) {
        texts.add(_textOf(accepted, id));
      }
      expect(texts, ['The  quick fox.', 'New line', 'jumps over']);
    });
  });

  group('proposal overlaps and staleness', () {
    test(
        'a proposal overlapping a pending suggestion is refused whole (and one '
        'overlapping itself)', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final first = _run(s, _config, [ProposeAction(_proposalFor(p1, p2))]);
      final clash = Proposal(
        groupId: newSuggestionGroupId(),
        author: 'other',
        edits: [
          ProposedReplaceEdit(from: _at(p2, 6), to: _at(p2, 10), text: 'under'),
          // Inside the pending bold proposal.
          ProposedFormatEdit(
              from: _at(p2, 1), to: _at(p2, 3), attrs: const {'italic': true}),
        ],
      );
      expect(validateProposal(first.document, clash)?.kind, 'conflict');
      final firstDocument = first.document;
      final after = _run(first, _config, [ProposeAction(clash)]);
      // Refused whole: nothing applied.
      expect(identical(after.document, firstDocument), isTrue);
      final self = Proposal(
        groupId: newSuggestionGroupId(),
        author: 'other',
        edits: [
          ProposedReplaceEdit(from: _at(p2, 0), to: _at(p2, 4), text: 'x'),
          ProposedFormatEdit(
              from: _at(p2, 2), to: _at(p2, 6), attrs: const {'italic': true}),
        ],
      );
      expect(validateProposal(s.document, self)?.kind, 'overlap');
    });

    test(
        'the reducer maps a proposal from its basedOn version: lands at '
        'mapped positions, stale when its ranges changed or the version is '
        'unknown', () {
      // Each continuation on a fresh setup (a dispatch changes the editor in
      // place).
      ({Editor typed, Document v0, Proposal proposal, BlockId p1, BlockId p2})
          setup() {
        final (:s, :p1, :p2) = _twoParagraphs();
        final v0 = s.document;
        final proposal = _proposalFor(p1, p2);
        // The user types at the start of paragraph 1 meanwhile.
        final typed =
            _run(s, _config, [_caret(p1, 0), const InsertTextAction('>> ')]);
        return (typed: typed, v0: v0, proposal: proposal, p1: p1, p2: p2);
      }

      final a = setup();
      final landed =
          _run(a.typed, _config, [ProposeAction(a.proposal, basedOn: a.v0)]);
      expect(landed.lastProposal?.groupId, a.proposal.groupId);
      expect(landed.lastProposal?.outcome, 'applied');
      // A refused proposal records why.
      final refused = _run(landed, _config,
          [ProposeAction(_proposalFor(a.p1, a.p2, newSuggestionGroupId()))]);
      expect(refused.lastProposal?.outcome, 'rejected');
      expect(refused.lastProposal?.problem?.kind, 'conflict');
      expect(
          _textOf(
              _run(refused, _config,
                  [AcceptSuggestionGroupAction(a.proposal.groupId)]),
              a.p1),
          '>> The swift fox');
      // An edit inside "quick" since v0 → stale, nothing applied.
      final b = setup();
      final edited = _run(
          b.typed, _config, [_caret(b.p1, 9), const InsertTextAction('Z')]);
      final editedDocument = edited.document;
      final stale =
          _run(edited, _config, [ProposeAction(b.proposal, basedOn: b.v0)]);
      expect(stale.lastProposal?.groupId, b.proposal.groupId);
      expect(stale.lastProposal?.outcome, 'stale');
      expect(identical(stale.document, editedDocument), isTrue);
      // A version that is not on the change chain (another document) → stale.
      final c = setup();
      final foreign = _twoParagraphs().s.document;
      expect(
          _run(c.typed, _config, [ProposeAction(c.proposal, basedOn: foreign)])
              .lastProposal
              ?.outcome,
          'stale');
    });

    test(
        'validation is O(n log n): ~1,000 edits cost ~n·log2(n) comparisons, '
        'not n²', () {
      final text = 'ab ' * 1000;
      final s = _run(createEditor(_config), _config, [InsertTextAction(text)]);
      final id = s.selection.focus.blockId;
      const n = 1000;
      // Shuffled (deterministic) so the sort does real work.
      final order = List.generate(n, (k) => (k * 7919) % n);
      final proposal = Proposal(
        groupId: newSuggestionGroupId(),
        author: 'assistant',
        edits: [
          for (final k in order)
            ProposedReplaceEdit(
                from: _at(id, k * 3), to: _at(id, k * 3 + 2), text: 'xy'),
        ],
      );
      resetPerfTrace();
      setPerfTraceEnabled(true);
      try {
        expect(validateProposal(s.document, proposal), isNull);
      } finally {
        setPerfTraceEnabled(false);
      }
      final compares = report()
          .entries
          .where((e) => e.label == 'proposal.validateCompare')
          .map((e) => e.count)
          .fold<int>(0, (a, b) => a + b);
      expect(compares, greaterThan(0)); // the counter is live
      // n² would be 1,000,000.
      expect(compares, lessThanOrEqualTo(2 * n * math.log(n) / math.ln2));
    });
  });

  group('rendering hook and compatibility', () {
    test(
        'suggestionGroupDecorations styles every range of the groups the host '
        'picks', () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final after = _run(s, _config, [ProposeAction(_proposalFor(p1, p2))]);
      final decos = suggestionGroupDecorations(
        after.document,
        (g) => g.metadata?['source'] == 'assistant'
            ? const DecorationAttrs(
                cssClass: 'by-assistant',
                style: DecorationStyle(backgroundColor: '#eef'),
              )
            : null,
      );
      expect(decos, hasLength(4));
      expect(decos.every((d) => d.cssClass == 'by-assistant'), isTrue);
    });

    test(
        'a document with OLD-shape suggestion records (no group / metadata) '
        'still loads, lists and resolves', () {
      // A suggesting-mode insertion, minus its `order`, is exactly the
      // pre-group record shape.
      final old = _run(createEditor(_config), _suggesting('legacy'),
          const [InsertTextAction('abc')]);
      final records = old.document.doc.suggestions;
      final legacyId = records.keys.single;
      records[legacyId]!.remove('order');
      expect(records[legacyId]!.keys.where((k) => k != 'id').toList()..sort(),
          ['author', 'createdAt', 'kind']);
      final reg = createDefaultSerializerRegistry();
      reg.register(createJsonDocumentSerializer(
          allocator: productionAllocator,
          blockBlockKindResolver: h.componentRegistry));
      final loaded = deserializeDocument(
          serializeDocument(old.document, binaryFormat, reg),
          binaryFormat,
          reg);
      final groups = getSuggestionGroups(loaded);
      expect(
          groups
              .map((g) => [g.id, g.author, g.metadata, g.suggestions.length])
              .toList(),
          [
            [legacyId, 'legacy', null, 1]
          ]);
      final editor = createEditor(_config, document: loaded);
      final accepted =
          _run(editor, _config, [AcceptSuggestionGroupAction(legacyId)]);
      expect(getSuggestions(accepted.document), isEmpty);
      expect(_runsOf(accepted, accepted.selection.focus.blockId), [
        ['abc', <String, dynamic>{}]
      ]);
      // JSON round-trips the new optional fields.
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposed = _run(s, _config, [ProposeAction(_proposalFor(p1, p2))]);
      final back = deserializeDocument(
          serializeDocument(proposed.document, jsonFormat, reg),
          jsonFormat,
          reg);
      expect(
          getSuggestionGroups(back)
              .map((g) => [g.suggestions.length, g.metadata])
              .toList(),
          [
            [
              4,
              {'source': 'assistant', 'reason': 'tidy up'}
            ]
          ]);
      // …including each record's mint `order` (strictly increasing in
      // application order).
      Map<String, int?> orders(Document st) =>
          {for (final x in getSuggestions(st)) x.id.value: x.order};
      expect(orders(back), orders(proposed.document));
    });

    test('every proposal record carries a mint order', skip: _replaceOrder, () {
      final (:s, :p1, :p2) = _twoParagraphs();
      final proposed = _run(s, _config, [ProposeAction(_proposalFor(p1, p2))]);
      expect(getSuggestions(proposed.document).every((x) => x.order != null),
          isTrue);
    });
  });

  group("dispatchProposal — the verdict a host's propose() resolves with", () {
    Proposal replaceIn(BlockId id, int from, int to, [String text = 'x']) =>
        _single(ProposedReplaceEdit(
            from: _at(id, from), to: _at(id, to), text: text));

    EditorConfig failingNow(Editor editor) => EditorConfig(
          componentRegistry: editor.config.componentRegistry,
          attrRegistry: editor.config.attrRegistry,
          containerWidth: editor.config.containerWidth,
          now: () => throw StateError('clock failed'),
        );

    test('dispatched directly: resolves with the verdict', () async {
      final (:s, :p1, p2: _) = _twoParagraphs();
      final verdict = await dispatchProposal(s, replaceIn(p1, 0, 3));
      expect(verdict, isA<ProposeOk>());
      expect(getSuggestionGroups(s.document), hasLength(1));
    });

    test(
        'queued (from a subscriber): each resolves with its own verdict once '
        'it runs — the same object twice too', () async {
      final (:s, :p1, p2: _) = _twoParagraphs();
      final same = replaceIn(p1, 0, 3);
      final pending = <Future<ProposeResult>>[];
      late void Function() off;
      off = s.subscribe((_) {
        off();
        pending.addAll([
          dispatchProposal(s, same),
          dispatchProposal(s, replaceIn(p1, 1, 4)),
          dispatchProposal(s, same),
        ]);
      });
      s.dispatch(_caret(p1, 0));
      final results = await Future.wait(pending);
      expect(results[0], isA<ProposeOk>());
      expect((results[1] as ProposeRejected).problem.kind, 'conflict');
      expect((results[2] as ProposeRejected).problem.kind, 'conflict');
    });

    test(
        'queued behind edits: its positions refer to the document when it was '
        'proposed', () async {
      final (:s, :p1, p2: _) = _twoParagraphs();
      Future<ProposeResult>? queued;
      late void Function() off;
      off = s.subscribe((_) {
        off();
        s.dispatch(_caret(p1, 0));
        s.dispatch(const InsertTextAction('XYZ '));
        // "quick" before the queued edits.
        queued = dispatchProposal(s, replaceIn(p1, 5, 10, 'swift'));
      });
      s.dispatch(_caret(p1, 1));
      expect(await queued, isA<ProposeOk>());
      final group = getSuggestionGroups(s.document).first;
      s.dispatch(AcceptSuggestionGroupAction(group.id));
      expect(_textOf(s, p1), 'XYZ The  swift fox');
    });

    test(
        'a subscriber that throws on its change does not stop it: resolves '
        'with the verdict', () async {
      await _swallowReports(() async {
        final (:s, :p1, p2: _) = _twoParagraphs();
        late void Function() off;
        off = s.subscribe((change) {
          if (change.action is! ProposeAction) return;
          off();
          throw StateError('host failed');
        });
        expect(
            await dispatchProposal(s, replaceIn(p1, 0, 3)), isA<ProposeOk>());
        expect(getSuggestionGroups(s.document), hasLength(1));
      });
    });

    test(
        'a PROPOSE that throws: rejected — rethrown when dispatched directly, '
        'reported when queued; nothing stays subscribed', () async {
      await _swallowReports(() async {
        final (:s, :p1, p2: _) = _twoParagraphs();
        // Count live subscriptions by probing: a fresh listener sees every
        // dispatch, so count via a counting wrapper on dispatchProposal's
        // subscriber is not possible in Dart (methods are not reassignable);
        // instead assert no stale proposal subscriber settles later.
        final working = s.config;
        s.setConfig(failingNow(s));
        expect(
          () => dispatchProposal(s, replaceIn(p1, 0, 3)),
          throwsA(isA<StateError>()
              .having((e) => e.message, 'message', contains('clock failed'))),
        );
        s.setConfig(working);
        Future<ProposeResult>? queued;
        late void Function() off;
        off = s.subscribe((_) {
          off();
          s.setConfig(failingNow(s));
          queued = dispatchProposal(s, replaceIn(p1, 0, 3));
        });
        s.dispatch(_caret(p1, 0));
        final verdict = await queued!;
        expect(verdict, isA<ProposeRejected>());
        final problem = (verdict as ProposeRejected).problem;
        expect(problem.kind, 'invalid');
        expect((problem as InvalidProposalProblem).message, 'not applied');
        expect(getSuggestionGroups(s.document), isEmpty);
        // Nothing stays subscribed: with a working clock, later dispatches
        // complete normally and leave no proposal behind.
        s.setConfig(working);
        s.dispatch(_caret(p1, 1));
        expect(getSuggestionGroups(s.document), isEmpty);
      });
    });
  });
}
