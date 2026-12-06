// Parity port of packages/core/src/editor/actions/suggestion-actions.test.ts.
library;

import 'package:taleweaver/src/core/state/ops/suggestion_ops.dart'
    show markFormatting;
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

(State, BlockId) _stateWithText(String t) {
  final initial = createEditor(config);
  initial.dispatch(InsertTextAction(t));
  return (initial.document, firstChildId(initial.document)!);
}

State _seedFormatting(State document, BlockId paraId, int from, int to,
        Map<String, dynamic> proposed, String id,
        [String author = 'alice']) =>
    markFormatting(
      document,
      span(paraId, from, paraId, to),
      proposed,
      SuggestionMintInput(id: SuggestionId(id), author: author, createdAt: 1),
    ).state;

const _sid = 's1';

List<String> _ids(State d) =>
    [for (final s in getResolvedSuggestions(d)) s.id.value];

void main() {
  group('handleAcceptSuggestion — ACCEPT_SUGGESTION', () {
    test('resolves the suggestion and applies the formatting proposal LIVE',
        () {
      final (document, paraId) = _stateWithText('abcdef');
      final seeded =
          _seedFormatting(document, paraId, 1, 4, {'bold': true}, _sid);
      final editor =
          createEditor(config, document: seeded, selection: caret(paraId, 0));
      expect(getResolvedSuggestions(editor.document), hasLength(1));
      editor.dispatch(const AcceptSuggestionAction(_sid));
      expect(getResolvedSuggestions(editor.document), isEmpty);
      final block = getBlock(editor.document, paraId)!;
      expect(attrsAtOffset(block.inlineContent!, 2)['bold'], true);
    });
  });

  group('handleRejectSuggestion — REJECT_SUGGESTION', () {
    test('resolves the suggestion and does NOT apply the proposal', () {
      final (document, paraId) = _stateWithText('abcdef');
      final seeded =
          _seedFormatting(document, paraId, 1, 4, {'bold': true}, _sid);
      final editor =
          createEditor(config, document: seeded, selection: caret(paraId, 0));
      expect(getResolvedSuggestions(editor.document), hasLength(1));
      editor.dispatch(const RejectSuggestionAction(_sid));
      expect(getResolvedSuggestions(editor.document), isEmpty);
      final block = getBlock(editor.document, paraId)!;
      expect(attrsAtOffset(block.inlineContent!, 2)['bold'], isNull);
    });
  });

  group('ACCEPT_ALL_SUGGESTIONS / REJECT_ALL_SUGGESTIONS', () {
    Editor seedTwo() {
      final (document, paraId) = _stateWithText('abcdefgh');
      var s = _seedFormatting(document, paraId, 0, 2, {'bold': true}, 'sA');
      s = _seedFormatting(s, paraId, 5, 7, {'italic': true}, 'sB');
      return createEditor(config, document: s, selection: caret(paraId, 0));
    }

    test('ACCEPT_ALL resolves every suggestion', () {
      final editor = seedTwo();
      expect(getResolvedSuggestions(editor.document), hasLength(2));
      editor.dispatch(const AcceptAllSuggestionsAction());
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });

    test('REJECT_ALL resolves every suggestion', () {
      final editor = seedTwo();
      expect(getResolvedSuggestions(editor.document), hasLength(2));
      editor.dispatch(const RejectAllSuggestionsAction());
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });
  });

  group('resolve actions are UNDOABLE (one history entry each)', () {
    test(
        'ACCEPT_SUGGESTION is its own undo step: UNDO restores the suggestion '
        'exactly, a second UNDO reverts the typing', () {
      final initial = createEditor(config);
      initial.dispatch(const InsertTextAction('first'));
      initial.dispatch(const SplitNodeAction());
      final paraA = firstChildId(initial.document)!;
      final seeded =
          _seedFormatting(initial.document, paraA, 0, 3, {'bold': true}, _sid);
      final paraB = topLevelBlockIds(seeded).last;
      final editor =
          createEditor(config, document: seeded, selection: caret(paraB, 0));
      editor.dispatch(const InsertTextAction('typed'));
      final beforeAccept =
          getBlock(editor.document, paraA)!.inlineContent!.items.toString();

      editor.dispatch(const AcceptSuggestionAction(_sid));
      expect(getResolvedSuggestions(editor.document), isEmpty);

      editor.dispatch(const UndoAction());
      expect(_ids(editor.document), [_sid]);
      expect(getBlock(editor.document, paraA)!.inlineContent!.items.toString(),
          beforeAccept);
      bool typed() => getTextOf(editor.document, paraB).contains('typed');
      expect(typed(), isTrue);
      editor.dispatch(const UndoAction());
      expect(typed(), isFalse);
      editor.dispatch(const RedoAction());
      editor.dispatch(const RedoAction());
      expect(getResolvedSuggestions(editor.document), isEmpty);
    });
  });

  group('same-block resolve then undo (S1 — identity-preserving, #484)', () {
    test(
        'type-as-suggestion → accept → undo restores the suggestion → undo '
        'reverts the typing', () {
      final initial = createEditor(config);
      final paraId = firstChildId(initial.document)!;
      initial.setConfig(suggestingConfig(config));
      initial.dispatch(const InsertTextAction('hi'));
      final sugg = getResolvedSuggestions(initial.document);
      expect(sugg, hasLength(1));
      initial.dispatch(AcceptSuggestionAction(sugg[0].id.value));
      expect(getResolvedSuggestions(initial.document), isEmpty);
      expect(getTextOf(initial.document, paraId), 'hi');
      initial.dispatch(const UndoAction());
      expect(getResolvedSuggestions(initial.document), hasLength(1));
      expect(getTextOf(initial.document, paraId), 'hi');
      initial.dispatch(const UndoAction());
      expect(getTextOf(initial.document, paraId), '');
      expect(() => initial.dispatch(const UndoAction()), returnsNormally);
    });
  });

  group('absent-id resolve is a safe no-op', () {
    test('ACCEPT_SUGGESTION on an absent id leaves suggestions untouched', () {
      final (document, paraId) = _stateWithText('abcdef');
      final seeded =
          _seedFormatting(document, paraId, 1, 4, {'bold': true}, _sid);
      final editor =
          createEditor(config, document: seeded, selection: caret(paraId, 0));
      final before = editor.snapshot();
      editor.dispatch(const AcceptSuggestionAction('nope'));
      expect(getResolvedSuggestions(editor.document), hasLength(1));
      expect(identical(editor.document, before.document), isTrue);
    });
  });
}
