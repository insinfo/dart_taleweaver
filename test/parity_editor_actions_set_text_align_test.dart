// Parity port of (packages/core/src/editor/actions/):
//   set-text-align.test.ts, set-line-spacing.test.ts,
//   set-paragraph-spacing.test.ts.
//
// The set-text-align GEOMETRY assertions (centered line x through
// render → cascade → print layoutTree) live in the print suites
// (test/print_ifc_align_test.dart); only the editor-state contract is here.
library;

import 'package:test/test.dart';

import 'support/document_builders.dart'
    show buildDocument, buildBlock, inlineContent, text;
import 'support/editor_actions_f1_helpers.dart';

const _p0 = BlockId('p0');
const _li = BlockId('li');
const _p2 = BlockId('p2');
const _sec = BlockId('sec');

Editor _typedHi() {
  final editor = createEditor(config);
  editor.dispatch(const InsertTextAction('hi'));
  return editor;
}

/// p0 · section{ list-item li } · p2, selection p0:0 → p2:2.
Editor _mixedDoc() {
  final doc = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p2'),
    buildBlock(
      id: 'p0',
      type: 'paragraph',
      parentId: 'doc',
      nextSiblingId: 'sec',
      inlineContent: inlineContent([text('p0')]),
    ),
    buildBlock(
      id: 'sec',
      type: 'section',
      parentId: 'doc',
      prevSiblingId: 'p0',
      nextSiblingId: 'p2',
      firstChildId: 'li',
      lastChildId: 'li',
    ),
    buildBlock(
      id: 'li',
      type: 'list-item',
      parentId: 'sec',
      attrs: {'listId': 'L1', 'listLevel': 0},
      inlineContent: inlineContent([text('li')]),
    ),
    buildBlock(
      id: 'p2',
      type: 'paragraph',
      parentId: 'doc',
      prevSiblingId: 'sec',
      inlineContent: inlineContent([text('p2')]),
    ),
  ]);
  return createEditor(config, document: doc, selection: span(_p0, 0, _p2, 2));
}

Object? _attr(Editor e, BlockId id, String key) =>
    getBlock(e.document, id)?.attrs[key];

void main() {
  group('handleSetTextAlign — SET_TEXT_ALIGN action', () {
    test('collapsed selection: aligns the focus block', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      expect(_attr(editor, paraId, 'textAlign'), isNull);
      final before = editor.snapshot();
      editor.dispatch(const SetTextAlignAction('center'));
      expect(_attr(editor, paraId, 'textAlign'), 'center');
      expect(identical(editor.document, before.document), isFalse);
    });

    test('preserves the selection (alignment does not move the caret)', () {
      final editor = _typedHi();
      final before = editor.snapshot();
      editor.dispatch(const SetTextAlignAction('center'));
      expect(editor.selection, before.selection);
    });

    test(
        'multi-block selection: aligns every covered LEAF, NOT the '
        'section/list containers (C-3)', () {
      final editor = _mixedDoc();
      editor.dispatch(const SetTextAlignAction('center'));
      expect(_attr(editor, _p0, 'textAlign'), 'center');
      expect(_attr(editor, _li, 'textAlign'), 'center');
      expect(_attr(editor, _p2, 'textAlign'), 'center');
      expect(_attr(editor, _sec, 'textAlign'), isNull);
      expect(getBlock(editor.document, _li)!.attrs,
          {'listId': 'L1', 'listLevel': 0, 'textAlign': 'center'});
    });

    test('undo restores the prior alignment', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetTextAlignAction('end'));
      expect(_attr(editor, paraId, 'textAlign'), 'end');
      editor.dispatch(const SetTextAlignAction('center'));
      expect(_attr(editor, paraId, 'textAlign'), 'center');
      editor.dispatch(const UndoAction());
      expect(_attr(editor, paraId, 'textAlign'), 'end');
    });

    test(
        'no-op: setting the alignment a block already has keeps the same '
        'document', () {
      final editor = _typedHi();
      editor.dispatch(const SetTextAlignAction('center'));
      final before = editor.snapshot();
      editor.dispatch(const SetTextAlignAction('center'));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.lastDirtyIds, isNull);
    });

    test('no-op dispatch does not throw (relaxed commit contract)', () {
      final editor = _typedHi();
      editor.dispatch(const SetTextAlignAction('center'));
      expect(() => editor.dispatch(const SetTextAlignAction('center')),
          returnsNormally);
    });

    test('all four keywords dispatch and set the attr', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      for (final align in ['start', 'center', 'end', 'justify']) {
        editor.dispatch(
            SetTextAlignAction(align == 'start' ? 'center' : 'start'));
        editor.dispatch(SetTextAlignAction(align));
        expect(_attr(editor, paraId, 'textAlign'), align);
      }
    });
  });

  group('handleSetLineSpacing — SET_LINE_SPACING action', () {
    test('collapsed selection: sets lineHeight on the focus block', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      expect(_attr(editor, paraId, 'lineHeight'), isNull);
      final before = editor.snapshot();
      editor.dispatch(const SetLineSpacingAction(2));
      expect(_attr(editor, paraId, 'lineHeight'), 2);
      expect(identical(editor.document, before.document), isFalse);
    });

    test('preserves the selection', () {
      final editor = _typedHi();
      final before = editor.snapshot();
      editor.dispatch(const SetLineSpacingAction(1.5));
      expect(editor.selection, before.selection);
    });

    test(
        'multi-block selection: spaces every covered LEAF, NOT the '
        'section/list containers', () {
      final editor = _mixedDoc();
      editor.dispatch(const SetLineSpacingAction(1.5));
      expect(_attr(editor, _p0, 'lineHeight'), 1.5);
      expect(_attr(editor, _li, 'lineHeight'), 1.5);
      expect(_attr(editor, _p2, 'lineHeight'), 1.5);
      expect(_attr(editor, _sec, 'lineHeight'), isNull);
      expect(getBlock(editor.document, _li)!.attrs,
          {'listId': 'L1', 'listLevel': 0, 'lineHeight': 1.5});
    });

    test('undo restores the prior line spacing', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetLineSpacingAction(1.15));
      expect(_attr(editor, paraId, 'lineHeight'), 1.15);
      editor.dispatch(const SetLineSpacingAction(2));
      expect(_attr(editor, paraId, 'lineHeight'), 2);
      editor.dispatch(const UndoAction());
      expect(_attr(editor, paraId, 'lineHeight'), 1.15);
    });

    test('no-op: setting the spacing a block already has', () {
      final editor = _typedHi();
      editor.dispatch(const SetLineSpacingAction(2));
      final before = editor.snapshot();
      editor.dispatch(const SetLineSpacingAction(2));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.lastDirtyIds, isNull);
    });
  });

  group('handleSetParagraphSpacing — SET_PARAGRAPH_SPACING action', () {
    test("edge 'after' value 40: sets marginBlockEnd on the focus block", () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      expect(_attr(editor, paraId, 'marginBlockEnd'), isNull);
      final before = editor.snapshot();
      editor.dispatch(const SetParagraphSpacingAction('after', 40));
      expect(_attr(editor, paraId, 'marginBlockEnd'), 40);
      expect(_attr(editor, paraId, 'marginBlockStart'), isNull);
      expect(identical(editor.document, before.document), isFalse);
    });

    test("edge 'before' value 24: sets marginBlockStart", () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetParagraphSpacingAction('before', 24));
      expect(_attr(editor, paraId, 'marginBlockStart'), 24);
      expect(_attr(editor, paraId, 'marginBlockEnd'), isNull);
    });

    test('value 0 is a valid explicit override (NOT treated as clear)', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetParagraphSpacingAction('after', 0));
      expect(_attr(editor, paraId, 'marginBlockEnd'), 0);
    });

    test('value null clears the attr', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetParagraphSpacingAction('after', 40));
      expect(_attr(editor, paraId, 'marginBlockEnd'), 40);
      editor.dispatch(const SetParagraphSpacingAction('after', null));
      expect(
          getBlock(editor.document, paraId)!
              .attrs
              .containsKey('marginBlockEnd'),
          isFalse);
    });

    test('preserves the selection', () {
      final editor = _typedHi();
      final before = editor.snapshot();
      editor.dispatch(const SetParagraphSpacingAction('before', 16));
      expect(editor.selection, before.selection);
    });

    test('multi-block selection: spaces every covered LEAF only', () {
      final editor = _mixedDoc();
      editor.dispatch(const SetParagraphSpacingAction('after', 32));
      expect(_attr(editor, _p0, 'marginBlockEnd'), 32);
      expect(_attr(editor, _li, 'marginBlockEnd'), 32);
      expect(_attr(editor, _p2, 'marginBlockEnd'), 32);
      expect(_attr(editor, _sec, 'marginBlockEnd'), isNull);
      expect(getBlock(editor.document, _li)!.attrs,
          {'listId': 'L1', 'listLevel': 0, 'marginBlockEnd': 32});
    });

    test('undo restores the prior spacing', () {
      final editor = _typedHi();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const SetParagraphSpacingAction('after', 16));
      editor.dispatch(const SetParagraphSpacingAction('after', 40));
      expect(_attr(editor, paraId, 'marginBlockEnd'), 40);
      editor.dispatch(const UndoAction());
      expect(_attr(editor, paraId, 'marginBlockEnd'), 16);
    });

    test('no-op: setting the spacing a block already has', () {
      final editor = _typedHi();
      editor.dispatch(const SetParagraphSpacingAction('after', 40));
      final before = editor.snapshot();
      editor.dispatch(const SetParagraphSpacingAction('after', 40));
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.lastDirtyIds, isNull);
    });
  });
}
