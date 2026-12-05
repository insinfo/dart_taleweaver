// Port of referencias/yjs-main/tests/relativePositions.tests.js.
//
// Yjs relative positions are doc-independent values; the Dart port binds a
// relative position to a YText. The binary `encodeRelativePosition` /
// `decodeRelativePosition` pair uses the Yjs byte layout, so cross-document
// resolution is exercised by decoding the bytes against the target document.
import 'package:taleweaver/src/yjs/doc.dart';
import 'package:taleweaver/src/yjs/relative_position.dart';
import 'package:taleweaver/src/yjs/types.dart';
import 'package:taleweaver/src/yjs/undo_manager.dart';
import 'package:taleweaver/src/yjs/update_codec.dart';
import 'package:test/test.dart';

void checkRelativePositions(YText ytext) {
  final doc = ytext.doc!;
  for (var i = 0; i < ytext.length; i++) {
    for (var assoc = -1; assoc < 2; assoc++) {
      final rpos = createRelativePosition(ytext, i, assoc: assoc);
      final encoded = encodeRelativePosition(rpos);
      final decoded = decodeRelativePosition(doc, encoded)!;
      final absPos = createAbsolutePosition(decoded, doc)!;
      expect(absPos.offset, i, reason: 'index i=$i assoc=$assoc');
      expect(absPos.assoc, assoc, reason: 'assoc i=$i assoc=$assoc');
    }
  }
}

void main() {
  test('testRelativePositionCase1', () {
    final ytext = YDoc().getText('');
    ytext.insert(0, '1');
    ytext.insert(0, 'abc');
    ytext.insert(0, 'z');
    ytext.insert(0, 'y');
    ytext.insert(0, 'x');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase2', () {
    final ytext = YDoc().getText('');
    ytext.insert(0, 'abc');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase3', () {
    final ytext = YDoc().getText('');
    ytext.insert(0, 'abc');
    ytext.insert(0, '1');
    ytext.insert(0, 'xyz');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase4', () {
    final ytext = YDoc().getText('');
    ytext.insert(0, '1');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase5', () {
    final ytext = YDoc().getText('');
    ytext.insert(0, '2');
    ytext.insert(0, '1');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase6', () {
    final ytext = YDoc().getText('');
    checkRelativePositions(ytext);
  });

  test('testRelativePositionCase7', () {
    final docA = YDoc();
    final textA = docA.getText('text');
    textA.insert(0, 'abcde');
    final relativePosition = createRelativePosition(textA, 2);
    final withFollow = createAbsolutePosition(relativePosition, docA);
    final withoutFollow = createAbsolutePosition(relativePosition, docA,
        followUndoneDeletions: false);
    expect(withFollow?.offset, 2);
    expect(withoutFollow?.offset, 2);
  });

  test('testRelativePositionAssociationDifference', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, '2');
    ytext.insert(0, '1');
    final rposRight = createRelativePosition(ytext, 1, assoc: 0);
    final rposLeft = createRelativePosition(ytext, 1, assoc: -1);
    ytext.insert(1, 'x');
    expect(createAbsolutePosition(rposRight, ydoc)?.offset, 2);
    expect(createAbsolutePosition(rposLeft, ydoc)?.offset, 1);
  });

  test('testRelativePositionWithUndo', () {
    final ydoc = YDoc();
    final ytext = ydoc.getText('');
    ytext.insert(0, 'hello world');
    final rpos = createRelativePosition(ytext, 1);
    final um = YUndoManager(ydoc, scope: [ytext]);
    ytext.delete(0, 6);
    expect(createAbsolutePosition(rpos, ydoc)?.offset, 0);
    um.undo();
    expect(createAbsolutePosition(rpos, ydoc)?.offset, 1);
    expect(
        createAbsolutePosition(rpos, ydoc, followUndoneDeletions: false)
            ?.offset,
        6);
    final ydocClone = YDoc();
    ydocClone.getText('');
    applyUpdate(ydocClone, encodeStateAsUpdate(ydoc));
    // `redone` links are local state: in the clone the anchor resolves
    // against the original (deleted) item regardless of the follow flag.
    final cloned =
        decodeRelativePosition(ydocClone, encodeRelativePosition(rpos))!;
    expect(createAbsolutePosition(cloned, ydocClone)?.offset, 6);
    expect(
        createAbsolutePosition(cloned, ydocClone, followUndoneDeletions: false)
            ?.offset,
        6);
  });

  test('encodeRelativePosition matches the Yjs byte layout', () {
    final ydoc = YDoc(clientId: 7);
    final ytext = ydoc.getText('t');
    ytext.insert(0, 'ab');
    // item anchor: 0, client 7, clock 1, assoc 0
    expect(
        encodeRelativePosition(createRelativePosition(ytext, 1)), [0, 7, 1, 0]);
    // assoc -1 at index 0 -> type anchor by root name: 1, "t", assoc -1
    expect(encodeRelativePosition(createRelativePosition(ytext, 0, assoc: -1)),
        [1, 1, 0x74, 0x41]);
    // end of type -> type anchor
    expect(encodeRelativePosition(createRelativePosition(ytext, 2)),
        [1, 1, 0x74, 0]);
    // A position without the trailing assoc decodes with assoc 0.
    final legacy = decodeRelativePosition(ydoc, [0, 7, 1])!;
    expect(legacy.assoc, 0);
    expect(createAbsolutePosition(legacy, ydoc)!.offset, 1);
  });
}
