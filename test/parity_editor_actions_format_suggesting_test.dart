// Parity port of packages/core/src/editor/actions/format-suggesting.test.ts.
//
// Accepted Dart divergences: SET_HIGHLIGHT proposes `highlight` (TS
// `backgroundColor`); CLEAR_FORMATTING's delta also clears `highlight`.
library;

import 'package:taleweaver/src/core/state/ops/suggestion_ops/resolve.dart'
    show acceptSuggestion;
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

final _suggesting = EditorConfig(
  componentRegistry: config.componentRegistry,
  attrRegistry: config.attrRegistry,
  containerWidth: config.containerWidth,
  suggestingAuthor: 'alice',
  now: () => 2000,
);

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

final _clearAllDelta = <String, dynamic>{
  for (final k in [...inlineFormatAttrKeys, 'highlight']) k: null,
};

typedef _Case = ({
  String name,
  EditorAction action,
  Map<String, dynamic> proposed,
  String liveKey,
});

final List<_Case> _cases = [
  (
    name: 'SET_TEXT_COLOR',
    action: const SetTextColorAction('#ff0000'),
    proposed: {'color': '#ff0000'},
    liveKey: 'color',
  ),
  (
    name: 'SET_HIGHLIGHT',
    action: const SetHighlightAction('#ffff00'),
    proposed: {'highlight': '#ffff00'},
    liveKey: 'highlight',
  ),
  (
    name: 'SET_FONT_SIZE',
    action: const SetFontSizeAction(24),
    proposed: {'fontSize': 24},
    liveKey: 'fontSize',
  ),
  (
    name: 'SET_FONT_FAMILY',
    action: const SetFontFamilyAction('Serif'),
    proposed: {'fontFamily': 'Serif'},
    liveKey: 'fontFamily',
  ),
  (
    name: 'SET_LINK',
    action: const SetLinkAction('https://example.com'),
    proposed: {'link': 'https://example.com'},
    liveKey: 'link',
  ),
  (
    name: 'SET_TEXT_TRANSFORM',
    action: const SetTextTransformAction('uppercase'),
    proposed: {'textTransform': 'uppercase'},
    liveKey: 'textTransform',
  ),
  (
    name: 'CLEAR_FORMATTING',
    action: const ClearFormattingAction(),
    proposed: _clearAllDelta,
    liveKey: 'bold',
  ),
];

void main() {
  group('inline-format handlers — suggesting mode (slice 4d-format)', () {
    for (final c in _cases) {
      test(
          "${c.name}: suggesting mode stamps a formatting record with the "
          "action's delta; LIVE attr unchanged", () {
        final (editor, paraId) = _seededSelection(_suggesting);
        editor.dispatch(c.action);
        final runs = textItemsOf(editor.document, paraId);
        expect(runs, isNotEmpty);
        for (final run in runs) {
          expect(formattingSuggestionIds(run.attrs), isNotEmpty);
          expect(run.attrs.containsKey(c.liveKey), isFalse);
        }
        final suggestions = getResolvedSuggestions(editor.document);
        expect(suggestions, hasLength(1));
        expect(suggestions[0].kind, 'formatting');
        expect(suggestions[0].author, 'alice');
        expect(suggestions[0].proposedAttrs, c.proposed);
        expect(suggestions[0].proposedAttrs!.keys.toSet(),
            c.proposed.keys.toSet());
        expect(formattingSuggestionIds(runs[0].attrs).first, suggestions[0].id);
      });

      test('${c.name}: direct mode applies the delta live with NO suggestion',
          () {
        final (editor, paraId) = _seededSelection(config);
        editor.dispatch(c.action);
        expect(getResolvedSuggestions(editor.document), isEmpty);
        if (c.name != 'CLEAR_FORMATTING') {
          final entry = c.proposed.entries.first;
          for (final run in textItemsOf(editor.document, paraId)) {
            expect(run.attrs[entry.key], entry.value);
            expect(formattingSuggestionIds(run.attrs), isEmpty);
          }
        }
      });
    }

    test(
        'guard: CLEAR_FORMATTING in DIRECT mode preserves a '
        'suggestion-provenance id', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      final provenance =
          formattingSuggestionIds(textItemsOf(editor.document, paraId)[0].attrs)
              .first;
      final cleared = _selectIn(editor, paraId, 0, 6, config);
      cleared.dispatch(const ClearFormattingAction());
      for (final run in textItemsOf(cleared.document, paraId)) {
        expect(formattingSuggestionIds(run.attrs).first, provenance);
      }
    });

    test(
        'guard cross-check: accepting the surviving suggestion after a direct '
        'CLEAR_FORMATTING still lands the proposal', () {
      final (editor, paraId) = _seededSelection(_suggesting);
      editor.dispatch(const ToggleStyleAction('bold'));
      final cleared = _selectIn(editor, paraId, 0, 6, config);
      cleared.dispatch(const ClearFormattingAction());
      final id = getResolvedSuggestions(cleared.document)[0].id;
      final accepted = acceptSuggestion(cleared.document, id);
      for (final run in textItemsOf(accepted.state, paraId)) {
        expect(run.attrs['bold'], true);
        expect(formattingSuggestionIds(run.attrs), isEmpty);
      }
      expect(getResolvedSuggestions(accepted.state), isEmpty);
    });
  });
}
