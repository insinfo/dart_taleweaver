// Port of `editor/actions/set-image-alt.test.ts`, `set-image-size.test.ts`
// and `set-image-wrap.test.ts` (SET_IMAGE_ALT / SET_IMAGE_SIZE /
// SET_IMAGE_WRAP).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

/// Insert an image (120×80) after the first paragraph.
({Editor editor, BlockId paraId, BlockId imageId}) _docWithImage() {
  final editor = newEditor();
  editor.dispatch(const InsertTextAction('x'));
  final paraId = firstChildId(editor.document)!;
  editor.dispatch(const InsertImageAction('i.png', width: 120, height: 80));
  final imageId = getBlock(editor.document, paraId)!.nextSiblingId!;
  expect(getBlock(editor.document, imageId)?.type, 'image');
  return (editor: editor, paraId: paraId, imageId: imageId);
}

Map<String, dynamic> _attrs(Editor e, BlockId id) =>
    Map<String, dynamic>.of(getBlock(e.document, id)!.attrs);

void _expectNoOp(Editor editor, EditorAction action) {
  final before = editor.snapshot();
  editor.dispatch(action);
  expect(identical(editor.document, before.document), isTrue);
}

void main() {
  group('handleSetImageAlt — SET_IMAGE_ALT (accessible image name)', () {
    test('sets a non-empty alt onto the target image block', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'A red barn'));
      final a = _attrs(d.editor, d.imageId);
      expect(a['alt'], 'A red barn');
      expect(a['src'], 'i.png');
    });

    test("sets alt='' (DECORATIVE) and PRESERVES it", () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, ''));
      final a = _attrs(d.editor, d.imageId);
      expect(a['alt'], '');
      expect(a.containsKey('alt'), isTrue);
    });

    test('alt=null CLEARS the alt key', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'Cat'));
      expect(_attrs(d.editor, d.imageId)['alt'], 'Cat');
      d.editor.dispatch(SetImageAltAction(d.imageId.value, null));
      expect(_attrs(d.editor, d.imageId).containsKey('alt'), isFalse);
    });

    test('leaves the selection unchanged', () {
      final d = _docWithImage();
      final before = d.editor.selection;
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'A red barn'));
      expect(d.editor.selection, before);
    });

    test('is a no-op when the target is not an image block', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, SetImageAltAction(d.paraId.value, 'A red barn'));
    });

    test('is a no-op when the target block does not exist', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, const SetImageAltAction('missing-id', 'x'));
    });

    test('is a no-op when alt is unchanged', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'Cat'));
      _expectNoOp(d.editor, SetImageAltAction(d.imageId.value, 'Cat'));
    });

    test('is a no-op when clearing (null) an already-unlabeled image', () {
      final d = _docWithImage();
      expect(_attrs(d.editor, d.imageId).containsKey('alt'), isFalse);
      _expectNoOp(d.editor, SetImageAltAction(d.imageId.value, null));
    });

    test('undo restores the previous alt in one step', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'Cat'));
      d.editor.dispatch(SetImageAltAction(d.imageId.value, null));
      expect(_attrs(d.editor, d.imageId)['alt'], isNull);
      d.editor.dispatch(const UndoAction());
      expect(_attrs(d.editor, d.imageId)['alt'], 'Cat');
    });

    test('undo restores ABSENT alt (no key) in one step', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageAltAction(d.imageId.value, 'Cat'));
      d.editor.dispatch(const UndoAction());
      expect(_attrs(d.editor, d.imageId).containsKey('alt'), isFalse);
    });
  });

  group('handleSetImageSize — SET_IMAGE_SIZE (#P11.4)', () {
    test('merges width/height onto the target image block', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageSizeAction(d.imageId.value, 200, 100));
      final a = _attrs(d.editor, d.imageId);
      expect(a['width'], 200);
      expect(a['height'], 100);
      expect(a['src'], 'i.png');
    });

    test('leaves the selection unchanged', () {
      final d = _docWithImage();
      final before = d.editor.selection;
      d.editor.dispatch(SetImageSizeAction(d.imageId.value, 200, 100));
      expect(d.editor.selection, before);
    });

    test('is a no-op when the target is not an image block', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, SetImageSizeAction(d.paraId.value, 200, 100));
    });

    test('is a no-op when the target block does not exist', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, const SetImageSizeAction('missing-id', 50, 50));
    });

    test('is a no-op when width/height are unchanged', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, SetImageSizeAction(d.imageId.value, 120, 80));
    });

    test('rejects non-positive / non-finite dimensions (no-op)', () {
      final d = _docWithImage();
      const invalid = [
        (0.0, 100.0),
        (200.0, -5.0),
        (double.nan, 100.0),
        (double.infinity, 100.0),
        (200.0, double.negativeInfinity),
      ];
      for (final (w, h) in invalid) {
        _expectNoOp(d.editor, SetImageSizeAction(d.imageId.value, w, h));
      }
    });

    test('undo restores the previous size in one step', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageSizeAction(d.imageId.value, 200, 100));
      expect(_attrs(d.editor, d.imageId)['width'], 200);
      d.editor.dispatch(const UndoAction());
      expect(_attrs(d.editor, d.imageId)['width'], 120);
      expect(_attrs(d.editor, d.imageId)['height'], 80);
    });
  });

  group('handleSetImageWrap — SET_IMAGE_WRAP (image text-wrap)', () {
    test("sets wrap='left' onto the target image block", () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'left'));
      final a = _attrs(d.editor, d.imageId);
      expect(a['wrap'], 'left');
      expect(a['src'], 'i.png');
    });

    test("wrap='break' CLEARS the wrap key", () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'right'));
      expect(_attrs(d.editor, d.imageId)['wrap'], 'right');
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'break'));
      expect(_attrs(d.editor, d.imageId).containsKey('wrap'), isFalse);
    });

    test('leaves the selection unchanged', () {
      final d = _docWithImage();
      final before = d.editor.selection;
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'left'));
      expect(d.editor.selection, before);
    });

    test('is a no-op when the target is not an image block', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, SetImageWrapAction(d.paraId.value, 'left'));
    });

    test('is a no-op when the target block does not exist', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, const SetImageWrapAction('missing-id', 'left'));
    });

    test('is a no-op for an invalid wrap value', () {
      final d = _docWithImage();
      _expectNoOp(d.editor, SetImageWrapAction(d.imageId.value, 'center'));
    });

    test('is a no-op when wrap is unchanged', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'left'));
      _expectNoOp(d.editor, SetImageWrapAction(d.imageId.value, 'left'));
    });

    test('is a no-op when clearing (break) an already-un-wrapped image', () {
      final d = _docWithImage();
      expect(_attrs(d.editor, d.imageId).containsKey('wrap'), isFalse);
      _expectNoOp(d.editor, SetImageWrapAction(d.imageId.value, 'break'));
    });

    test('undo restores the previous wrap in one step', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'left'));
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'break'));
      expect(_attrs(d.editor, d.imageId)['wrap'], isNull);
      d.editor.dispatch(const UndoAction());
      expect(_attrs(d.editor, d.imageId)['wrap'], 'left');
    });

    test('undo restores ABSENT wrap (no key) in one step', () {
      final d = _docWithImage();
      d.editor.dispatch(SetImageWrapAction(d.imageId.value, 'left'));
      d.editor.dispatch(const UndoAction());
      expect(_attrs(d.editor, d.imageId).containsKey('wrap'), isFalse);
    });
  });
}
