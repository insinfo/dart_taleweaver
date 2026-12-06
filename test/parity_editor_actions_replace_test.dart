/// Parity port of `packages/core/src/editor/actions/replace.test.ts`.
library;

import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_f1_helpers.dart' hide getTextOf;

Editor _withText(String t) => stateWithText(t);

BlockId _firstParagraphId(Editor e) => firstChildId(e.document)!;

String _textOf(Editor e, BlockId id) =>
    (getBlock(e.document, id)?.inlineContent?.items ?? const <InlineItem>[])
        .map((it) => it is TextItem ? it.text : '￼')
        .join();

class _TagInterpreter extends AttrInterpreter {
  @override
  String get attrKey => 'tag';
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
  @override
  bool equals(dynamic a, dynamic b) =>
      a is Map && b is Map && a.containsKey('id') && a['id'] == b['id'];
}

void main() {
  group('REPLACE_MATCH', () {
    test('replaces one match and places the cursor at the seam', () {
      final editor = _withText('hello world hello');
      final p = _firstParagraphId(editor);
      editor
          .dispatch(ReplaceMatchAction(TextMatch(p, 0, 5, 'hello'), 'goodbye'));
      expect(_textOf(editor, p), 'goodbye world hello');
      expect(editor.selection.anchor, createPosition(p, 7));
      expect(editor.selection.focus, createPosition(p, 7));
    });

    test('is ONE undo step that does not coalesce with prior typing', () {
      final editor = _withText('cat cat');
      final p = _firstParagraphId(editor);
      editor.dispatch(ReplaceMatchAction(TextMatch(p, 0, 3, 'cat'), 'dog'));
      expect(_textOf(editor, p), 'dog cat');

      editor.dispatch(const UndoAction());
      expect(_textOf(editor, p), 'cat cat');

      expect(editor.history.canUndo, isTrue);
      editor.dispatch(const UndoAction());
      expect(_textOf(editor, p), '');
      expect(editor.history.canUndo, isFalse);
    });
  });

  group('REPLACE_ALL', () {
    test('replaces ALL matches across N occurrences in ONE undo step', () {
      final editor = _withText('ab cd ab ef ab');
      final p = _firstParagraphId(editor);
      final matches = findMatches(editor.document, 'ab');
      expect(matches, hasLength(3));

      editor.dispatch(ReplaceAllAction(matches, 'ZZ'));
      expect(_textOf(editor, p), 'ZZ cd ZZ ef ZZ');

      editor.dispatch(const UndoAction());
      expect(_textOf(editor, p), 'ab cd ab ef ab');

      expect(editor.history.canUndo, isTrue);
      editor.dispatch(const UndoAction());
      expect(_textOf(editor, p), '');
      expect(editor.history.canUndo, isFalse);
    });

    test('undo of REPLACE_ALL restores ALL blocks in one step', () {
      final editor = createEditor(config);
      editor.dispatch(const InsertTextAction('foo bar'));
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTextAction('bar baz'));
      final ids = bodyBlockIds(editor.document);
      final p1 = ids.first;
      final p2 = ids.last;

      final matches = findMatches(editor.document, 'bar');
      expect(matches, hasLength(2));

      editor.dispatch(ReplaceAllAction(matches, 'QUX'));
      expect(_textOf(editor, p1), 'foo QUX');
      expect(_textOf(editor, p2), 'QUX baz');

      expect(editor.selection.anchor.blockId, p1);
      expect(editor.selection.anchor.offset, 4);
      expect(editor.selection.anchor, editor.selection.focus);

      editor.dispatch(const UndoAction());
      expect(_textOf(editor, p1), 'foo bar');
      expect(_textOf(editor, p2), 'bar baz');
    });

    test('empty matches → no-op (same state reference)', () {
      final editor = _withText('hello');
      final before = editor.snapshot();
      editor.dispatch(const ReplaceAllAction([], 'x'));
      expect(identical(editor.document, before.document), isTrue);
    });
  });

  group("REPLACE_ALL — canonical storage through the editor's attr registry",
      () {
    test(
        "writes the replacement with a registry-equal neighbour's stored value",
        () {
      final attrRegistry = createDefaultAttrRegistry()
        ..register(_TagInterpreter());
      final cfg = EditorConfig(
        componentRegistry: config.componentRegistry,
        attrRegistry: attrRegistry,
        containerWidth: config.containerWidth,
      );
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([
            text('ab', {
              'tag': {'id': 't', 'v': 1}
            }),
            text('X', {
              'tag': {'id': 't', 'v': 2}
            }),
          ]),
        ),
      ]);
      const p = BlockId('p');
      final editor =
          createEditor(cfg, document: document, selection: caret(p, 0));
      editor.dispatch(ReplaceAllAction(findMatches(editor.document, 'X'), 'Y'));
      final items = getBlock(editor.document, p)!.inlineContent!.items;
      expect(items, hasLength(1));
      final only = items.single as TextItem;
      expect(only.text, 'abY');
      expect(only.attrs, {
        'tag': {'id': 't', 'v': 1}
      });
    });
  });
}
