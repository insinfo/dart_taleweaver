// Port of `editor/actions/insert-header-footer.test.ts`
// (INSERT_HEADER / INSERT_FOOTER).
//
// Divergence: no implicit final section — a break-less Dart document links
// the header/footer on the document ROOT (upstream: on the always-present
// final section). Once a section break exists the behaviour is identical.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

int _templateRootCount(Editor e) => getTemplateContentIds(e.document).length;

String _joinText(List<InlineItem>? items) => (items ?? const <InlineItem>[])
    .whereType<TextItem>()
    .map((t) => t.text)
    .join();

BlockId _firstChildOf(Editor e, BlockId rootId) {
  final child = getTemplateContent(e.document, rootId)?.firstChildId;
  if (child == null) throw StateError('body root $rootId has no first child');
  return child;
}

/// Upstream `finalSectionOf`: the Dart break-less body root is the root.
BlockId _sectionOf(Editor e) => bodyRootOf(e.document);

({Editor editor, BlockId sectionA, BlockId sectionB}) _twoSectionEditor(
    [int n = 3]) {
  final text = List.generate(n, (i) => 'para $i').join('\n');
  final editor = newEditor();
  editor.dispatch(PasteAction(text: text));
  final topLevel = topLevelBlockIds(editor.document);
  editor.dispatch(SetSelectionAction(caret(topLevel[1], 0)));
  editor.dispatch(const SectionBreakAction());
  final sectionIds = childIds(editor.document, editor.document.rootId);
  expect(sectionIds, hasLength(2));
  final sectionB = sectionIds[1];
  final firstParaOfB = getBlock(editor.document, sectionB)!.firstChildId!;
  editor.dispatch(SetSelectionAction(caret(firstParaOfB, 0)));
  return (editor: editor, sectionA: sectionIds[0], sectionB: sectionB);
}

void main() {
  group('handleInsertHeaderFooter — INSERT_HEADER', () {
    test(
        'creates a CONTAINER header body with one paragraph child, links the container, and carets into the child',
        () {
      final initial = newEditor();
      expect(_templateRootCount(initial), 0);
      final before = initial.snapshot();
      initial.dispatch(const InsertHeaderAction());
      expect(identical(initial.document, before.document), isFalse);
      final headerId = getBlock(initial.document, _sectionOf(initial))!
          .attrs['headerBlockId'];
      expect(headerId, isA<String>());
      final hid = BlockId(headerId as String);
      final body = getTemplateContent(initial.document, hid);
      expect(body, isNotNull);
      expect(body!.type, 'template-body');
      expect(body.parentId, isNull);
      expect(body.inlineContent, isNull);
      final paraId = _firstChildOf(initial, hid);
      final para = getTemplateContent(initial.document, paraId)!;
      expect(para.type, 'paragraph');
      expect(para.parentId, hid);
      expect(para.inlineContent!.items, isEmpty);
      final rootIds = getTemplateContentIds(initial.document);
      expect(rootIds, contains(hid));
      expect(rootIds, isNot(contains(paraId)));
      expect(_templateRootCount(initial), 1);
      expect(initial.selection.anchor.blockId, paraId);
      expect(initial.selection.anchor.offset, 0);
      expect(initial.selection.focus.blockId, paraId);
      expect(initial.selection.focus.offset, 0);
    });

    test(
        'INSERT_FOOTER creates + links a footer container and carets into its paragraph child',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertFooterAction());
      final docRoot = getBlock(initial.document, _sectionOf(initial))!;
      final footerId = docRoot.attrs['footerBlockId'];
      expect(footerId, isA<String>());
      expect(docRoot.attrs.containsKey('headerBlockId'), isFalse);
      final fid = BlockId(footerId as String);
      expect(getTemplateContent(initial.document, fid)!.type, 'template-body');
      final paraId = _firstChildOf(initial, fid);
      expect(getTemplateContent(initial.document, paraId)!.type, 'paragraph');
      expect(initial.selection.focus.blockId, paraId);
      expect(initial.selection.focus.offset, 0);
    });

    test(
        "composes with map-agnostic ops: INSERT_HEADER then INSERT_TEXT types into the header body's paragraph child (the payoff)",
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      final hid = BlockId(getBlock(initial.document, _sectionOf(initial))!
          .attrs['headerBlockId'] as String);
      final paraId = _firstChildOf(initial, hid);
      initial.dispatch(const InsertTextAction('Hi'));
      expect(
          _joinText(getTemplateContent(initial.document, paraId)!
              .inlineContent!
              .items),
          'Hi');
      expect(initial.selection.focus.blockId, paraId);
      expect(initial.selection.focus.offset, 2);
    });

    test(
        '#326: INSERT_HEADER then Enter (SPLIT_NODE) adds a SECOND paragraph child UNDER the same container (no orphan root)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      final hid = BlockId(getBlock(initial.document, _sectionOf(initial))!
          .attrs['headerBlockId'] as String);
      final firstParaId = _firstChildOf(initial, hid);
      initial.dispatch(const InsertTextAction('Title'));
      initial.dispatch(const SplitNodeAction());
      expect(_templateRootCount(initial), 1);
      expect(getTemplateContentIds(initial.document).toList(), [hid]);
      final container = getTemplateContent(initial.document, hid)!;
      expect(container.type, 'template-body');
      final firstChild = container.firstChildId!;
      final lastChild = container.lastChildId!;
      expect(firstChild, isNot(lastChild));
      final c0 = getTemplateContent(initial.document, firstChild)!;
      final c1 = getTemplateContent(initial.document, lastChild)!;
      expect(c0.type, 'paragraph');
      expect(c1.type, 'paragraph');
      expect(c0.parentId, hid);
      expect(c1.parentId, hid);
      expect(c0.nextSiblingId, lastChild);
      expect(c1.prevSiblingId, firstChild);
      expect(lastChild, firstParaId);
      expect(initial.selection.focus.blockId, lastChild);
      expect(initial.selection.focus.offset, 0);
    });

    test(
        "is idempotent (Google Docs: one header per doc): a 2nd INSERT_HEADER creates no duplicate, carets into the existing body's first paragraph child",
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      final hid = BlockId(getBlock(initial.document, _sectionOf(initial))!
          .attrs['headerBlockId'] as String);
      expect(_templateRootCount(initial), 1);
      final paraId = _firstChildOf(initial, hid);
      final bodyParaId =
          getBlock(initial.document, _sectionOf(initial))!.firstChildId!;
      initial.dispatch(SetSelectionAction(caret(bodyParaId, 0)));
      initial.dispatch(const InsertHeaderAction());
      expect(_templateRootCount(initial), 1);
      expect(
          getBlock(initial.document, _sectionOf(initial))!
              .attrs['headerBlockId'],
          hid.value);
      expect(initial.selection.focus.blockId, paraId);
      expect(initial.selection.focus.offset, 0);
    });

    test(
        'undo after INSERT_HEADER removes the body + the attr (one undo entry)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      final hid = BlockId(getBlock(initial.document, _sectionOf(initial))!
          .attrs['headerBlockId'] as String);
      expect(_templateRootCount(initial), 1);
      initial.dispatch(const UndoAction());
      expect(getTemplateContent(initial.document, hid), isNull);
      expect(_templateRootCount(initial), 0);
      expect(
          getBlock(initial.document, _sectionOf(initial))!
              .attrs
              .containsKey('headerBlockId'),
          isFalse);
    });
  });

  group('handleInsertHeaderFooter — per-section (#485)', () {
    test("attaches the header to the cursor's ACTIVE SECTION, not the doc root",
        () {
      final (:editor, :sectionA, :sectionB) = _twoSectionEditor();
      editor.dispatch(const InsertHeaderAction());
      final headerId =
          getBlock(editor.document, sectionB)!.attrs['headerBlockId'];
      expect(headerId, isA<String>());
      final hid = BlockId(headerId as String);
      expect(
          getBlock(editor.document, editor.document.rootId)!
              .attrs
              .containsKey('headerBlockId'),
          isFalse);
      expect(
          getBlock(editor.document, sectionA)!
              .attrs
              .containsKey('headerBlockId'),
          isFalse);
      expect(getTemplateContent(editor.document, hid)!.type, 'template-body');
      final paraId = _firstChildOf(editor, hid);
      expect(getTemplateContent(editor.document, paraId)!.type, 'paragraph');
      expect(_templateRootCount(editor), 1);
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 0);
    });

    test(
        'attaches to the FINAL section of a break-less doc (Dart: the root — no implicit final section)',
        () {
      final initial = newEditor();
      initial.dispatch(const InsertHeaderAction());
      expect(
          getBlock(initial.document, initial.document.rootId)!
              .attrs['headerBlockId'],
          isA<String>());
    });

    test(
        'is a no-op when the caret is outside the main body (no active section)',
        () {
      final withHeader = newEditor();
      withHeader.dispatch(const InsertHeaderAction());
      expect(getBlock(withHeader.document, withHeader.selection.focus.blockId),
          isNull);
      final before = withHeader.snapshot();
      withHeader.dispatch(const InsertFooterAction());
      expect(identical(withHeader.document, before.document), isTrue);
      expect(withHeader.selection, before.selection);
    });

    test(
        'is per-section idempotent: a 2nd INSERT_HEADER in section B creates no duplicate, carets into the existing section-B body',
        () {
      final (:editor, :sectionA, :sectionB) = _twoSectionEditor();
      editor.dispatch(const InsertHeaderAction());
      final hid = BlockId(getBlock(editor.document, sectionB)!
          .attrs['headerBlockId'] as String);
      expect(_templateRootCount(editor), 1);
      final paraId = _firstChildOf(editor, hid);
      final firstParaOfB = getBlock(editor.document, sectionB)!.firstChildId!;
      editor.dispatch(SetSelectionAction(caret(firstParaOfB, 0)));
      editor.dispatch(const InsertHeaderAction());
      expect(_templateRootCount(editor), 1);
      expect(getBlock(editor.document, sectionB)!.attrs['headerBlockId'],
          hid.value);
      expect(
          getBlock(editor.document, sectionA)!
              .attrs
              .containsKey('headerBlockId'),
          isFalse);
      expect(
          getBlock(editor.document, editor.document.rootId)!
              .attrs
              .containsKey('headerBlockId'),
          isFalse);
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 0);
    });

    test(
        "INSERT_FOOTER attaches the footer to the active section's footerBlockId, not the doc root",
        () {
      final (:editor, :sectionA, :sectionB) = _twoSectionEditor();
      editor.dispatch(const InsertFooterAction());
      final footerId =
          getBlock(editor.document, sectionB)!.attrs['footerBlockId'];
      expect(footerId, isA<String>());
      final fid = BlockId(footerId as String);
      expect(
          getBlock(editor.document, editor.document.rootId)!
              .attrs
              .containsKey('footerBlockId'),
          isFalse);
      expect(
          getBlock(editor.document, sectionA)!
              .attrs
              .containsKey('footerBlockId'),
          isFalse);
      expect(getTemplateContent(editor.document, fid)!.type, 'template-body');
      final paraId = _firstChildOf(editor, fid);
      expect(getTemplateContent(editor.document, paraId)!.type, 'paragraph');
      expect(editor.selection.focus.blockId, paraId);
      expect(editor.selection.focus.offset, 0);
    });
  });
}
