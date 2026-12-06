// Port of `editor/actions/header-caret-edit.test.ts` (C.2c T7d).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart' hide config;

final _config = EditorConfig(
  componentRegistry: componentRegistry,
  attrRegistry: testAttrRegistry,
  containerWidth: 600,
);

const _hdrP1 = BlockId('hdr-c1');
const _hdrP2 = BlockId('hdr-c2');
const _bodyP1 = BlockId('p');
const _hdrRoot = BlockId('hdr-root');

State _doc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('body text')])),
    ], templateContents: [
      buildBlock(
          id: 'hdr-root',
          type: 'document',
          firstChildId: 'hdr-c1',
          lastChildId: 'hdr-c2'),
      buildBlock(
          id: 'hdr-c1',
          type: 'paragraph',
          parentId: 'hdr-root',
          nextSiblingId: 'hdr-c2',
          inlineContent: inlineContent([text('alpha')])),
      buildBlock(
          id: 'hdr-c2',
          type: 'paragraph',
          parentId: 'hdr-root',
          prevSiblingId: 'hdr-c1',
          inlineContent: inlineContent([text('beta')])),
    ]);

Editor _editorWith(Position anchor, Position focus) => createEditor(_config,
    document: _doc(), selection: createSpan(anchor, focus));

Editor _editorAt(Position p) => _editorWith(p, p);

String _join(List<InlineItem>? items) => (items ?? const <InlineItem>[])
    .whereType<TextItem>()
    .map((t) => t.text)
    .join();

String _hdr(State d, BlockId id) =>
    _join(getTemplateContent(d, id)?.inlineContent?.items);
String _body(State d, BlockId id) =>
    _join(getBlock(d, id)?.inlineContent?.items);

void main() {
  group('C.2c T7d — mid-header DELETE_BACKWARD reaches the op', () {
    test(
        'backspace after a char in a header paragraph deletes the preceding grapheme (in templateContents)',
        () {
      final editor = _editorAt(createPosition(_hdrP1, 3));
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(_hdr(editor.document, _hdrP1), 'alha');
      expect(editor.selection.focus.blockId, _hdrP1);
      expect(editor.selection.focus.offset, 2);
      expect(identical(editor.document, before.document), isFalse);
    });

    test(
        'does NOT trigger the section-boundary merge for a header caret (routes to a content delete)',
        () {
      final editor = _editorAt(createPosition(_hdrP2, 0));
      editor.dispatch(const DeleteBackwardAction());
      expect(_hdr(editor.document, _hdrP2), 'alphabeta');
      expect(getTemplateContent(editor.document, _hdrP1), isNull);
      expect(editor.selection.focus.blockId, _hdrP2);
      expect(editor.selection.focus.offset, 5);
      expect(_body(editor.document, _bodyP1), 'body text');
    });
  });

  group('C.2c T7d — mid-header DELETE_FORWARD reaches the op', () {
    test(
        'forward-delete before a char in a header paragraph removes that grapheme (in templateContents)',
        () {
      final editor = _editorAt(createPosition(_hdrP1, 2));
      final before = editor.snapshot();
      editor.dispatch(const DeleteForwardAction());
      expect(_hdr(editor.document, _hdrP1), 'alha');
      expect(editor.selection.focus.blockId, _hdrP1);
      expect(editor.selection.focus.offset, 2);
      expect(identical(editor.document, before.document), isFalse);
    });

    test(
        'forward-delete at end of a header paragraph merges the next header paragraph in (not a section op)',
        () {
      final editor = _editorAt(createPosition(_hdrP1, 5));
      editor.dispatch(const DeleteForwardAction());
      expect(_hdr(editor.document, _hdrP2), 'alphabeta');
      expect(getTemplateContent(editor.document, _hdrP1), isNull);
      expect(editor.selection.focus.blockId, _hdrP2);
      expect(editor.selection.focus.offset, 5);
      expect(_body(editor.document, _bodyP1), 'body text');
    });
  });

  group('C.2c T7d — mid-header SPLIT_NODE (Enter) reaches the op', () {
    test(
        'Enter mid-header-paragraph splits into two header paragraphs in templateContents; caret moves to the tail',
        () {
      final editor = _editorAt(createPosition(_hdrP1, 3));
      editor.dispatch(const SplitNodeAction());
      expect(_hdr(editor.document, _hdrP1), 'ha');
      final newId = getTemplateContent(editor.document, _hdrP1)!.prevSiblingId;
      expect(newId, isNotNull);
      expect(getTemplateContent(editor.document, newId!), isNotNull);
      expect(getBlock(editor.document, newId), isNull);
      expect(_hdr(editor.document, newId), 'alp');
      expect(getTemplateContent(editor.document, newId)!.parentId, _hdrRoot);
      expect(editor.selection.focus.blockId, _hdrP1);
      expect(editor.selection.focus.offset, 0);
    });
  });
}
