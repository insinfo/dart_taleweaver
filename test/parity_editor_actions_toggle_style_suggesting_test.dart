// Parity port of
// packages/core/src/editor/actions/toggle-style-suggesting.test.ts.
library;

import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart'
    show acceptSuggestion, rejectSuggestion;
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

EditorConfig _withAuthor(String author, int now) => EditorConfig(
      componentRegistry: config.componentRegistry,
      attrRegistry: config.attrRegistry,
      containerWidth: config.containerWidth,
      suggestingAuthor: author,
      now: () => now,
    );

final _suggesting = _withAuthor('alice', 2000);

Editor _selectIn(Editor editor, BlockId paraId, int s, int e, EditorConfig c) {
  editor.setConfig(c);
  editor.dispatch(SetSelectionAction(span(paraId, s, paraId, e)));
  return editor;
}

(Editor, BlockId) _seededSelection(EditorConfig c) {
  final seeded = createEditor(config);
  seeded.dispatch(const InsertTextAction('abcdef'));
  final paraId = firstChildId(seeded.document)!;
  return (_selectIn(seeded, paraId, 0, 6, c), paraId);
}

void main() {
  group('handleToggleStyle — suggesting mode (slice 4d-format)', () {
    test(
        'toggle bold over a selection: every run carries a '
        'formattingSuggestionId; ONE record; LIVE bold unchanged; selection '
        'preserved', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      final backward = _selectIn(editor, paraId, 6, 0, _suggesting);
      backward.dispatch(const ToggleStyleAction('bold'));
      final runs = textItemsOf(backward.document, paraId);
      expect(runs, isNotEmpty);
      for (final run in runs) {
        expect(formattingSuggestionIds(run.attrs), isNotEmpty);
        expect(run.attrs.containsKey('bold'), isFalse);
      }
      final suggestions = getResolvedSuggestions(backward.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'formatting');
      expect(suggestions[0].author, 'alice');
      expect(suggestions[0].proposedAttrs, {'bold': true});
      expect(formattingSuggestionIds(runs[0].attrs).first, suggestions[0].id);
      expect(backward.selection, span(paraId, 6, paraId, 0));
    });

    test('accept: the proposal lands as live bold; the record is gone', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      final id = getResolvedSuggestions(editor.document)[0].id;
      final accepted = acceptSuggestion(editor.document, id);
      final runs = textItemsOf(accepted.state, paraId);
      expect(runs, isNotEmpty);
      for (final run in runs) {
        expect(run.attrs['bold'], true);
        expect(formattingSuggestionIds(run.attrs), isEmpty);
      }
      expect(getResolvedSuggestions(accepted.state), isEmpty);
    });

    test('reject: the id is stripped, NO live bold lands; the record is gone',
        () {
      final (editor, paraId) = _seededSelection(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      final id = getResolvedSuggestions(editor.document)[0].id;
      final rejected = rejectSuggestion(editor.document, id);
      final runs = textItemsOf(rejected.state, paraId);
      expect(runs, isNotEmpty);
      for (final run in runs) {
        expect(run.attrs.containsKey('bold'), isFalse);
        expect(formattingSuggestionIds(run.attrs), isEmpty);
      }
      expect(getResolvedSuggestions(rejected.state), isEmpty);
    });

    test(
        'toggle-OFF: an already-bold selection suggests REMOVING bold; live '
        'bold stays until accept', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abcdef'));
      final paraId = firstChildId(seeded.document)!;
      _selectIn(seeded, paraId, 0, 6, config)
          .dispatch(const ToggleStyleAction('bold'));
      expect(textItemsOf(seeded.document, paraId)[0].attrs['bold'], true);

      final selected = _selectIn(seeded, paraId, 0, 6, _suggesting);
      selected.dispatch(const ToggleStyleAction('bold'));
      final suggestions = getResolvedSuggestions(selected.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'formatting');
      final proposed = suggestions[0].proposedAttrs ?? const {};
      expect(proposed.containsKey('bold'), isTrue);
      expect(proposed['bold'], isNull);
      for (final run in textItemsOf(selected.document, paraId)) {
        expect(run.attrs['bold'], true);
        expect(formattingSuggestionIds(run.attrs), isNotEmpty);
      }
      final accepted = acceptSuggestion(selected.document, suggestions[0].id);
      final runs = textItemsOf(accepted.state, paraId);
      expect(runs, isNotEmpty);
      for (final run in runs) {
        expect(run.attrs.containsKey('bold'), isFalse);
        expect(formattingSuggestionIds(run.attrs), isEmpty);
      }
      expect(getResolvedSuggestions(accepted.state), isEmpty);
    });

    test('is undoable: UNDO reverts the mark + record', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      expect(getResolvedSuggestions(editor.document), hasLength(1));
      expect(editor.history.canUndo, isTrue);
      editor.dispatch(const UndoAction());
      expect(getResolvedSuggestions(editor.document), isEmpty);
      for (final run in textItemsOf(editor.document, paraId)) {
        expect(formattingSuggestionIds(run.attrs), isEmpty);
        expect(run.attrs.containsKey('bold'), isFalse);
      }
    });

    test('direct mode (regression): live bold toggles, NO suggestion record',
        () {
      final (editor, paraId) = _seededSelection(config);
      editor.dispatch(const ToggleStyleAction('bold'));
      for (final run in textItemsOf(editor.document, paraId)) {
        expect(run.attrs['bold'], true);
        expect(formattingSuggestionIds(run.attrs), isEmpty);
      }
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });
  });

  group('handleToggleStyle — suggesting over another formatting suggestion',
      () {
    test(
        "a second user's suggestion over the first's text does NOT shrink it; "
        'both stay independently resolvable', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      final bob = _withAuthor('bob', 2000);
      final bold = _selectIn(editor, paraId, 0, 4, _suggesting);
      bold.dispatch(const ToggleStyleAction('bold'));
      final both = _selectIn(bold, paraId, 2, 6, bob);
      both.dispatch(const ToggleStyleAction('italic'));
      ResolvedSuggestion? byAuthor(String author) =>
          getResolvedSuggestions(both.document)
              .where((s) => s.author == author)
              .firstOrNull;
      List<int>? range(String author) {
        final r = byAuthor(author)?.range;
        return r == null ? null : [r.start.offset, r.end.offset];
      }

      expect(range('alice'), [0, 4]);
      expect(range('bob'), [2, 6]);
      final aliceId = byAuthor('alice')!.id;
      final bobId = byAuthor('bob')!.id;
      both.setConfig(config);
      both.dispatch(RejectSuggestionAction(aliceId.value));
      expect(range('bob'), [2, 6]);
      both.dispatch(AcceptSuggestionAction(bobId.value));
      expect([
        for (final r in textItemsOf(both.document, paraId)) [r.text, r.attrs]
      ], [
        ['ab', <String, dynamic>{}],
        [
          'cdef',
          {'italic': true}
        ],
      ]);
    });

    // The TS case pins both id orders by mocking `crypto.randomUUID`; the Dart
    // ids are deterministic (`format-<now>-<n>`), so only the ordering
    // invariant (the later suggestion wins on a repeated clock) is ported.
    test(
        'with a clock that repeats (same createdAt), the later suggestion '
        'still wins', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      final bob = _withAuthor('bob', 1000);
      final red = _selectIn(editor, paraId, 0, 6, _suggesting);
      red.dispatch(const SetTextColorAction('red'));
      final blue = _selectIn(red, paraId, 2, 4, bob);
      blue.dispatch(const SetTextColorAction('blue'));
      expect(getResolvedSuggestions(blue.document), hasLength(2));
      blue.setConfig(config);
      blue.dispatch(const AcceptAllSuggestionsAction());
      expect(
          textItemsOf(blue.document, paraId)
              .firstWhere((r) => r.text.contains('c'))
              .attrs['color'],
          'blue');
    });
  });
}
