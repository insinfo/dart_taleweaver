// Parity port of packages/core/src/editor/actions/split-node-suggesting.test.ts.
//
// The "CROSS-block non-collapsed Enter" group (4 cases) and the direct-mode
// "non-collapsed Enter deletes the selection THEN splits" case are already
// covered by test/editor_paragraph_mark_gaps_test.dart.
library;

import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart'
    show buildDocument, buildBlock, inlineContent, text;
import 'support/editor_actions_f1_helpers.dart';

final _suggesting = suggestingConfig(config);

Editor _caretAt(Editor editor, BlockId paraId, int offset, EditorConfig c) {
  editor.setConfig(c);
  editor.dispatch(SetSelectionAction(caret(paraId, offset)));
  return editor;
}

Editor _seed(String t) {
  final editor = createEditor(config);
  editor.dispatch(InsertTextAction(t));
  return editor;
}

BlockId _headOf(Editor e, BlockId id) =>
    getBlock(e.document, id)!.prevSiblingId!;

bool _endsWithSplitMark(Editor e, BlockId id) =>
    endMarkOf(e.document, id)?.kind == BoundaryMarkKind.split;

class _HostOnce extends AttrInterpreter {
  @override
  String get attrKey => 'hostOnce';
  @override
  bool get inheritOnSplit => false;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
}

void main() {
  group('handleSplitNode — suggesting mode (slice 4e-editor)', () {
    test(
        'collapsed Enter MID-paragraph: REAL split, the new head\'s ¶ is '
        'keyed, one insertion record, caret → (B, 0), undoable', () {
      final seeded = _seed('abcdef');
      final paraId = firstChildId(seeded.document)!;
      final placed = _caretAt(seeded, paraId, 3, _suggesting);
      placed.dispatch(const SplitNodeAction());
      final head = _headOf(placed, paraId);
      expect(getTextOf(placed.document, head), 'abc');
      expect(getTextOf(placed.document, paraId), 'def');
      expect(_endsWithSplitMark(placed, head), isTrue);
      final suggestions = getResolvedSuggestions(placed.document);
      expect(getBlock(placed.document, head)?.breakSuggestion?.insertionId,
          suggestions[0].id);
      expect(getBlock(placed.document, paraId)?.breakSuggestion, isNull);
      expect(suggestions, hasLength(1));
      expect(suggestions[0].kind, 'insertion');
      expect(suggestions[0].author, 'alice');
      expect(placed.selection.anchor, placed.selection.focus);
      expect(placed.selection.focus, createPosition(paraId, 0));
      expect(placed.history.canUndo, isTrue);
      placed.dispatch(const UndoAction());
      expect(getTextOf(placed.document, paraId), 'abcdef');
      expect(getBlock(placed.document, paraId)?.prevSiblingId, isNull);
      expect(getResolvedSuggestions(placed.document), isEmpty);
    });

    test(
        'collapsed Enter at START: the new EMPTY head above carries the keyed '
        '¶; the text keeps its id and the caret', () {
      final seeded = _seed('abcdef');
      final paraId = firstChildId(seeded.document)!;
      final next = _caretAt(seeded, paraId, 0, _suggesting);
      next.dispatch(const SplitNodeAction());
      final head = _headOf(next, paraId);
      expect(getTextOf(next.document, head), '');
      expect(getTextOf(next.document, paraId), 'abcdef');
      expect(_endsWithSplitMark(next, head), isTrue);
      expect(getBlock(next.document, paraId)?.breakSuggestion, isNull);
      expect(next.selection.focus, createPosition(paraId, 0));
    });

    test(
        'collapsed Enter at END of a heading: the head stays a heading with '
        'the keyed ¶; the empty tail takes the follow-on type', () {
      final editor = createEditor(config);
      final headingId = firstChildId(editor.document)!;
      editor.dispatch(const SetHeadingLevelAction(1));
      typeChars(editor, 'Title');
      final next = _caretAt(editor, headingId, 5, _suggesting);
      next.dispatch(const SplitNodeAction());
      final head = _headOf(next, headingId);
      final h = getBlock(next.document, head)!;
      expect(h.type, 'heading');
      expect(h.attrs, {'level': 1});
      expect(getTextOf(next.document, head), 'Title');
      expect(_endsWithSplitMark(next, head), isTrue);
      final tail = getBlock(next.document, headingId)!;
      expect(tail.type, 'paragraph');
      expect(tail.attrs, isEmpty);
      expect(tail.breakSuggestion, isNull);
      expect(getResolvedSuggestions(next.document).map((x) => x.kind),
          ['insertion']);
    });

    test(
        "collapsed and over-selection Enter write the head's ¶ props and keep "
        'host one-shot attrs off the tail, as the direct split', () {
      final attrRegistry = createDefaultAttrRegistry()..register(_HostOnce());
      final cfg = EditorConfig(
        componentRegistry: config.componentRegistry,
        attrRegistry: attrRegistry,
        containerWidth: config.containerWidth,
        suggestingAuthor: 'alice',
      );
      const p = BlockId('p');
      for (final (from, to) in [(3, 3), (2, 3)]) {
        final document = buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            attrs: {'hostOnce': 1},
            inlineContent: inlineContent([
              text('abc', {'bold': true, 'link': 'x'}),
              text('def'),
            ]),
          ),
        ]);
        final placed = createEditor(cfg,
            document: document, selection: span(p, from, p, to));
        placed.dispatch(const SplitNodeAction());
        final head = _headOf(placed, p);
        expect(getBlock(placed.document, head)?.markAttrs, {'bold': true},
            reason: '[$from, $to)');
        expect(getBlock(placed.document, head)?.attrs, {'hostOnce': 1});
        expect(getBlock(placed.document, p)?.attrs, isEmpty);
      }
    });

    test('direct mode (regression): collapsed Enter is a plain untracked split',
        () {
      final seeded = _seed('abcdef');
      final paraId = firstChildId(seeded.document)!;
      final next = _caretAt(seeded, paraId, 3, config);
      next.dispatch(const SplitNodeAction());
      final head = _headOf(next, paraId);
      expect(getTextOf(next.document, head), 'abc');
      expect(getTextOf(next.document, paraId), 'def');
      expect(_endsWithSplitMark(next, head), isFalse);
      expect(getResolvedSuggestions(next.document), isEmpty);
    });

    test(
        'single-block non-collapsed Enter in suggesting mode: selection struck '
        '+ suggested split after it + caret → (B, 0) + one undo reverts all',
        () {
      final seeded = _seed('abcdef');
      final paraId = firstChildId(seeded.document)!;
      seeded.setConfig(_suggesting);
      seeded.dispatch(SetSelectionAction(span(paraId, 1, paraId, 4)));
      seeded.dispatch(const SplitNodeAction());
      final head = _headOf(seeded, paraId);
      expect(getTextOf(seeded.document, head), 'abcd');
      expect(_endsWithSplitMark(seeded, head), isTrue);
      final bcd = textItemsOf(seeded.document, head)
          .firstWhere((it) => it.text == 'bcd');
      expect(bcd.attrs[deletionSuggestionAttr], isNotNull);
      expect(getTextOf(seeded.document, paraId), 'ef');
      final suggestions = getResolvedSuggestions(seeded.document);
      expect(suggestions, hasLength(2));
      expect(suggestions.any((s) => s.kind == 'deletion'), isTrue);
      expect(suggestions.any((s) => s.kind == 'insertion'), isTrue);
      expect(seeded.selection.focus, createPosition(paraId, 0));
      expect(seeded.selection.anchor, seeded.selection.focus);
      seeded.dispatch(const UndoAction());
      expect(getTextOf(seeded.document, paraId), 'abcdef');
      expect(getBlock(seeded.document, paraId)?.prevSiblingId, isNull);
      expect(getResolvedSuggestions(seeded.document), isEmpty);
    });
  });
}
