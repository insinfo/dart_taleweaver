// Port of `editor/actions/header-boundary-guards.test.ts` (C.2c T7e).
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
const _bodyP2 = BlockId('p2');

State _doc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p2'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p2',
          inlineContent: inlineContent([text('body text')])),
      buildBlock(
          id: 'p2',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p',
          inlineContent: inlineContent([text('more body')])),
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

String _snap(State d) => [
      'body[p]=${_body(d, _bodyP1)}',
      'body[p2]=${_body(d, _bodyP2)}',
      'hdr[c1]=${_hdr(d, _hdrP1)}',
      'hdr[c2]=${_hdr(d, _hdrP2)}',
    ].join('|');

void _expectNoOp(Editor editor, EditorAction action,
    {bool sameSelection = false}) {
  final before = _snap(editor.document);
  final before2 = editor.snapshot();
  editor.dispatch(action);
  expect(identical(editor.document, before2.document), isTrue);
  expect(_snap(editor.document), before);
  if (sameSelection) expect(editor.selection, before2.selection);
}

void main() {
  group('C.2c T7e — cross-context selection is REFUSED (no-op)', () {
    Position crossAnchor() => createPosition(_hdrP1, 2);
    Position crossFocus() => createPosition(_bodyP1, 3);

    test(
        'DELETE_BACKWARD over a cross-context selection no-ops (document byte-identical)',
        () {
      _expectNoOp(_editorWith(crossAnchor(), crossFocus()),
          const DeleteBackwardAction(),
          sameSelection: true);
    });

    test(
        'DELETE_FORWARD over a cross-context selection no-ops (document byte-identical)',
        () {
      _expectNoOp(_editorWith(crossAnchor(), crossFocus()),
          const DeleteForwardAction());
    });

    test(
        'SPLIT_NODE (Enter) over a cross-context selection no-ops (document byte-identical)',
        () {
      _expectNoOp(
          _editorWith(crossAnchor(), crossFocus()), const SplitNodeAction());
    });

    test(
        'INSERT_TEXT (typing over a cross-context selection) no-ops (document byte-identical)',
        () {
      _expectNoOp(_editorWith(crossAnchor(), crossFocus()),
          const InsertTextAction('X'));
    });

    test(
        'is refused regardless of anchor/focus order (focus in header, anchor in body)',
        () {
      _expectNoOp(
          _editorWith(createPosition(_bodyP1, 3), createPosition(_hdrP1, 2)),
          const DeleteBackwardAction());
    });
  });

  group('C.2c T7e — same-context expanded selections are NOT refused', () {
    test(
        'expanded selection WHOLLY within the header body deletes (cross-block, T7c path)',
        () {
      final editor =
          _editorWith(createPosition(_hdrP1, 2), createPosition(_hdrP2, 2));
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(_hdr(editor.document, _hdrP2), 'alta');
      expect(getTemplateContent(editor.document, _hdrP1), isNull);
      expect(identical(editor.document, before.document), isFalse);
      expect(_body(editor.document, _bodyP1), 'body text');
      expect(_body(editor.document, _bodyP2), 'more body');
    });

    test(
        'expanded selection WHOLLY within the header body accepts typing (replaceRange)',
        () {
      final editor =
          _editorWith(createPosition(_hdrP1, 1), createPosition(_hdrP1, 4));
      final before = editor.snapshot();
      editor.dispatch(const InsertTextAction('X'));
      expect(_hdr(editor.document, _hdrP1), 'aXa');
      expect(identical(editor.document, before.document), isFalse);
    });

    test(
        'expanded selection WHOLLY within the main body deletes (no-regression)',
        () {
      final editor =
          _editorWith(createPosition(_bodyP1, 5), createPosition(_bodyP2, 4));
      final before = editor.snapshot();
      editor.dispatch(const DeleteBackwardAction());
      expect(_body(editor.document, _bodyP2), 'body  body');
      expect(getBlock(editor.document, _bodyP1), isNull);
      expect(identical(editor.document, before.document), isFalse);
      expect(_hdr(editor.document, _hdrP1), 'alpha');
      expect(_hdr(editor.document, _hdrP2), 'beta');
    });
  });

  group('C.2c T7e — header-body boundary collapses are no-ops', () {
    test(
        "Backspace at offset 0 of the header body's FIRST block is a no-op (no merge into main)",
        () {
      final editor = _editorAt(createPosition(_hdrP1, 0));
      _expectNoOp(editor, const DeleteBackwardAction());
      expect(_hdr(editor.document, _hdrP1), 'alpha');
      expect(_hdr(editor.document, _hdrP2), 'beta');
      expect(_body(editor.document, _bodyP1), 'body text');
    });

    test(
        "Forward-delete at END of the header body's LAST block is a no-op (does not pull main content in)",
        () {
      final editor = _editorAt(createPosition(_hdrP2, 4));
      _expectNoOp(editor, const DeleteForwardAction());
      expect(_hdr(editor.document, _hdrP1), 'alpha');
      expect(_hdr(editor.document, _hdrP2), 'beta');
      expect(_body(editor.document, _bodyP1), 'body text');
    });
  });

  group('C.2c T7e — main-tree boundary no-regression', () {
    test("Backspace at offset 0 of the main doc's FIRST block is a no-op", () {
      _expectNoOp(
          _editorAt(createPosition(_bodyP1, 0)), const DeleteBackwardAction());
    });
  });
}
