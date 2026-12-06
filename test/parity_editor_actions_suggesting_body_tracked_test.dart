// Parity port of
// packages/core/src/editor/actions/suggesting-body-tracked.test.ts.
library;

import 'package:taleweaver/src/core/state/block_compare.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:test/test.dart';

import 'support/editor_actions_f1_helpers.dart';

final _suggesting = suggestingConfig(config);

String _textOfResolved(Editor e, BlockId id) =>
    (resolveBlock(e.document, id)?.block.inlineContent?.items ??
            const <InlineItem>[])
        .map((it) => it is TextItem ? it.text : '')
        .join();

bool _anyRunHasAttr(Editor e, BlockId id, String attr) {
  for (final it in resolveBlock(e.document, id)?.block.inlineContent?.items ??
      const <InlineItem>[]) {
    if (it is! TextItem) continue;
    if (attr == 'formattingSuggestionId'
        ? formattingSuggestionIds(it.attrs).isNotEmpty
        : it.attrs[attr] != null) {
      return true;
    }
  }
  return false;
}

bool _endsWithSplitMark(Editor e, BlockId id) =>
    endMarkOf(e.document, id)?.kind == BoundaryMarkKind.split;

(Editor, BlockId) _footnoteBodyFixture() {
  final initial = createEditor(config);
  initial.dispatch(const InsertTextAction('x'));
  initial.dispatch(const InsertFootnoteAction());
  final bodyPara = initial.selection.focus.blockId;
  initial.dispatch(const InsertTextAction('abc'));
  expect(getResolvedSuggestions(initial.document), isEmpty);
  expect(_textOfResolved(initial, bodyPara), 'abc');
  final ctx = selectionContextOf(initial.document, bodyPara);
  expect(ctx, isNotNull);
  expect(ctx, isNot(initial.document.rootId));
  return (initial, bodyPara);
}

Editor _caretAt(Editor editor, BlockId id, int offset) {
  editor.setConfig(_suggesting);
  editor.dispatch(SetSelectionAction(caret(id, offset)));
  return editor;
}

Editor _selectIn(Editor editor, BlockId id, int s, int e) {
  editor.setConfig(_suggesting);
  editor.dispatch(SetSelectionAction(span(id, s, id, e)));
  return editor;
}

BlockId _headBefore(Editor e, BlockId id) =>
    resolveBlock(e.document, id)!.block.prevSiblingId!;

void main() {
  group('suggesting mode in a footnote BODY now TRACKS (MT-4)', () {
    test('INSERT_TEXT (collapsed) mints an insertion suggestion', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const InsertTextAction('Z'));
      expect(_textOfResolved(placed, body), 'abcZ');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(_anyRunHasAttr(placed, body, 'insertionSuggestionId'), isTrue);
    });

    test('DELETE_BACKWARD (mid-block char) SOFT-deletes', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const DeleteBackwardAction());
      expect(_textOfResolved(placed, body), 'abc');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(_anyRunHasAttr(placed, body, 'deletionSuggestionId'), isTrue);
    });

    test('TOGGLE_STYLE (bold) mints a formatting suggestion, live UNCHANGED',
        () {
      final (editor, body) = _footnoteBodyFixture();
      final selected = _selectIn(editor, body, 0, 3);
      selected.dispatch(const ToggleStyleAction('bold'));
      final firstText = resolveBlock(selected.document, body)!
          .block
          .inlineContent!
          .items
          .whereType<TextItem>()
          .first;
      expect(firstText.attrs.containsKey('bold'), isFalse);
      final suggestions = getResolvedSuggestions(selected.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'formatting');
      expect(_anyRunHasAttr(selected, body, 'formattingSuggestionId'), isTrue);
    });

    test('SPLIT_NODE does a real split PLUS a keyed ¶ on the new body head',
        () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 1);
      placed.dispatch(const SplitNodeAction());
      final head = _headBefore(placed, body);
      expect(_textOfResolved(placed, head), 'a');
      expect(placed.selection.focus, createPosition(body, 0));
      expect(_textOfResolved(placed, body), 'bc');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(_endsWithSplitMark(placed, head), isTrue);
      expect(
          resolveBlock(placed.document, head)
              ?.block
              .breakSuggestion
              ?.insertionId,
          suggestions[0].id);
    });

    test('DELETE_FORWARD (collapsed mid-char) SOFT-deletes; caret ADVANCES',
        () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 1);
      placed.dispatch(const DeleteForwardAction());
      expect(_textOfResolved(placed, body), 'abc');
      expect(getResolvedSuggestions(placed.document), hasLength(1));
      expect(_anyRunHasAttr(placed, body, 'deletionSuggestionId'), isTrue);
      expect(placed.selection.focus, createPosition(body, 2));
    });
  });

  group('body suggestions RESOLVE cleanly via accept/reject-all', () {
    test('body INSERT_TEXT → ACCEPT_ALL keeps the text', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const InsertTextAction('Z'));
      placed.dispatch(const AcceptAllSuggestionsAction());
      expect(_textOfResolved(placed, body), 'abcZ');
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(_anyRunHasAttr(placed, body, 'insertionSuggestionId'), isFalse);
    });

    test('body INSERT_TEXT → REJECT_ALL removes the inserted text', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const InsertTextAction('Z'));
      placed.dispatch(const RejectAllSuggestionsAction());
      expect(_textOfResolved(placed, body), 'abc');
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(_anyRunHasAttr(placed, body, 'insertionSuggestionId'), isFalse);
    });

    test('body DELETE_BACKWARD → ACCEPT_ALL really removes the text', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const DeleteBackwardAction());
      placed.dispatch(const AcceptAllSuggestionsAction());
      expect(_textOfResolved(placed, body), 'ab');
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(_anyRunHasAttr(placed, body, 'deletionSuggestionId'), isFalse);
    });

    test('body DELETE_BACKWARD → REJECT_ALL restores the text', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 3);
      placed.dispatch(const DeleteBackwardAction());
      placed.dispatch(const RejectAllSuggestionsAction());
      expect(_textOfResolved(placed, body), 'abc');
      expect(getResolvedSuggestions(placed.document), isEmpty);
      expect(_anyRunHasAttr(placed, body, 'deletionSuggestionId'), isFalse);
    });

    test('body SPLIT_NODE → ACCEPT_ALL keeps the split, drops the tag', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 1);
      placed.dispatch(const SplitNodeAction());
      final head = _headBefore(placed, body);
      placed.dispatch(const AcceptAllSuggestionsAction());
      expect(_textOfResolved(placed, head), 'a');
      expect(_textOfResolved(placed, body), 'bc');
      expect(_endsWithSplitMark(placed, head), isFalse);
      expect(
          resolveBlock(placed.document, head)?.block.breakSuggestion, isNull);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });

    test('body SPLIT_NODE → REJECT_ALL undoes the split (one block)', () {
      final (editor, body) = _footnoteBodyFixture();
      final placed = _caretAt(editor, body, 1);
      placed.dispatch(const SplitNodeAction());
      placed.dispatch(const RejectAllSuggestionsAction());
      expect(_textOfResolved(placed, body), 'abc');
      expect(_endsWithSplitMark(placed, body), isFalse);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });
  });

  group(
      'regression: the SAME actions in the MAIN body still create suggestions',
      () {
    test('INSERT_TEXT (collapsed) mints an insertion suggestion', () {
      final initial = createEditor(config);
      final para = firstChildId(initial.document)!;
      final placed = _caretAt(initial, para, 0);
      placed.dispatch(const InsertTextAction('Z'));
      expect(getTextOf(placed.document, para), 'Z');
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(_anyRunHasAttr(placed, para, 'insertionSuggestionId'), isTrue);
    });

    test('DELETE_BACKWARD soft-deletes', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abc'));
      final para = firstChildId(seeded.document)!;
      final placed = _caretAt(seeded, para, 3);
      placed.dispatch(const DeleteBackwardAction());
      final suggestions = getResolvedSuggestions(placed.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'deletion');
      expect(_anyRunHasAttr(placed, para, 'deletionSuggestionId'), isTrue);
    });

    test('TOGGLE_STYLE mints a formatting suggestion', () {
      final seeded = createEditor(config);
      seeded.dispatch(const InsertTextAction('abc'));
      final para = firstChildId(seeded.document)!;
      final selected = _selectIn(seeded, para, 0, 3);
      selected.dispatch(const ToggleStyleAction('bold'));
      final suggestions = getResolvedSuggestions(selected.document);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'formatting');
      expect(_anyRunHasAttr(selected, para, 'formattingSuggestionId'), isTrue);
    });
  });
}
