/// Parity port of `packages/core/src/editor/actions/paste-suggesting.test.ts`.
///
/// Already covered in `editor_paragraph_mark_gaps_test.dart` ("PASTE in
/// suggesting mode keys its inserted ¶s"): the collapsed two-line paste, the
/// cross-block paste, the heading-inheriting paste and the direct-mode
/// multi-line regression lock. Only the remaining cases are ported here.
library;

import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

final EditorConfig _suggesting = suggestingConfig(config);

BlockId _bodyParaId(Editor e) {
  final id = firstChildId(e.document);
  if (id == null) throw StateError('document root has no first child');
  return id;
}

Editor _paste(Editor e, String text) {
  e.dispatch(PasteAction(text: text));
  return e;
}

Editor _select(Editor e, BlockId a, int ao, BlockId f, int fo) {
  e.setConfig(_suggesting);
  e.dispatch(SetSelectionAction(span(a, ao, f, fo)));
  return e;
}

String _textOfResolved(Editor e, BlockId id) =>
    (resolveBlock(e.document, id)?.block.inlineContent?.items ??
            const <InlineItem>[])
        .map((it) => it is TextItem ? it.text : '')
        .join();

({Editor editor, BlockId p1}) _freshCollapsedPaste(String text) {
  final base = stateWithTwoParagraphs();
  final p1 = _bodyParaId(base);
  return (editor: _paste(_select(base, p1, 3, p1, 3), text), p1: p1);
}

({Editor editor, BlockId p1}) _freshSingleBlockPaste() {
  final base = stateWithTwoParagraphs();
  final p1 = _bodyParaId(base);
  return (editor: _paste(_select(base, p1, 1, p1, 2), 'X'), p1: p1);
}

List<String> _texts(Editor e) =>
    [for (final id in bodyBlockIds(e.document)) getTextOf(e.document, id)];

void main() {
  group('handlePaste — suggesting mode (PF-3)', () {
    test(
        'collapsed caret, single-line paste: tracks ONE insertion, stamps the '
        'run; direct mode UNCHANGED', () {
      final (editor: sug, :p1) = _freshCollapsedPaste('X');
      expect(getTextOf(sug.document, p1), 'abcX');
      final suggestions = getResolvedSuggestions(sug.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].author, 'alice');
      final x = textItemsOf(sug.document, p1).firstWhere((t) => t.text == 'X');
      expect(x.attrs['insertionSuggestionId'], suggestions[0].id.value);
      expect(sug.selection.focus, createPosition(p1, 4));

      final dbase = stateWithTwoParagraphs();
      final dp1 = _bodyParaId(dbase);
      dbase.dispatch(SetSelectionAction(caret(dp1, 3)));
      final direct = _paste(dbase, 'X');
      expect(getTextOf(direct.document, dp1), 'abcX');
      expect(getResolvedSuggestions(direct.document), isEmpty);
    });

    test(
        'paste over a SINGLE-block selection: strikes selection + tracks '
        'insert; accept removes struck + keeps text; reject restores', () {
      expect(
        getResolvedSuggestions(_freshSingleBlockPaste().editor.document)
            .map((s) => s.kind)
            .toList()
          ..sort(),
        ['deletion', 'insertion'],
      );
      final accepted = _freshSingleBlockPaste().editor;
      accepted.dispatch(const AcceptAllSuggestionsAction());
      expect(getTextOf(accepted.document, bodyBlockIds(accepted.document)[0]),
          'aXc');
      expect(getResolvedSuggestions(accepted.document), isEmpty);
      final rejected = _freshSingleBlockPaste().editor;
      rejected.dispatch(const RejectAllSuggestionsAction());
      expect(_texts(rejected), ['abc', 'def']);
      expect(getResolvedSuggestions(rejected.document), isEmpty);
    });

    test(
        'footnote-body collapsed two-line paste tracks + resolves in the body '
        'tree (MT round-trip)', () {
      final initial = createEditor(config);
      initial.dispatch(const InsertTextAction('x'));
      initial.dispatch(const InsertFootnoteAction());
      final bodyPara = initial.selection.focus.blockId;
      initial.dispatch(const InsertTextAction('abc'));
      expect(selectionContextOf(initial.document, bodyPara),
          isNot(initial.document.rootId));

      final sug = _paste(_select(initial, bodyPara, 3, bodyPara, 3), 'P\nQ');
      expect(getResolvedSuggestions(sug.document).map((s) => s.kind).toList(),
          ['insertion']);
      final head = resolveBlock(sug.document, bodyPara)?.block.prevSiblingId;
      if (head == null) throw StateError('expected a new head');
      expect(endMarkOf(sug.document, head)?.kind, BoundaryMarkKind.split);
      sug.dispatch(const AcceptAllSuggestionsAction());
      expect(_textOfResolved(sug, head), 'abcP');
      expect(_textOfResolved(sug, bodyPara), 'Q');
      expect(getResolvedSuggestions(sug.document), isEmpty);
    });
  });
}
