// Parity port of `packages/core/src/editor/section-break-integration.test.ts`.
//
// The TS `layoutTree(cascadePass(render(doc)), W)` + `positionTreeForTest` is
// emulated by one unbounded zero-margin page of width W through the real Dart
// LayoutDriver (`print_cursor_parity_helpers.dart`).
//
// Accepted divergence: no implicit final section — the seed's paragraphs are
// direct root children, so after UNDO the root holds the four paragraphs
// directly (TS: one final section holding them).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'print_cursor_parity_helpers.dart' as pc;
import 'support/document_builders.dart';
import 'support/editor_core_helpers.dart' as h;

Editor _makeEditor(String cursorBlock) {
  final doc = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'p1', lastChildId: 'p4'),
    buildBlock(
        id: 'p1',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: 'p2',
        inlineContent: inlineContent([text('one')])),
    buildBlock(
        id: 'p2',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'p1',
        nextSiblingId: 'p3',
        inlineContent: inlineContent([text('two')])),
    buildBlock(
        id: 'p3',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'p2',
        nextSiblingId: 'p4',
        inlineContent: inlineContent([text('three')])),
    buildBlock(
        id: 'p4',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'p3',
        inlineContent: inlineContent([text('four')])),
  ]);
  final cursor = Position(blockId: BlockId(cursorBlock), offset: 0);
  return createEditor(h.config,
      document: doc, selection: Selection(anchor: cursor, focus: cursor));
}

PageBox _materialize(Editor editor) =>
    pc.layoutPages(editor.document, inlineSize: 800).single;

List<LayoutBox> _childrenOf(LayoutBox box) => switch (box) {
      PageBox(:final children) => children,
      BlockBox(:final children) => children,
      TableBox(:final children) => children,
      TableRowBox(:final children) => children,
      TableCellBox(:final children) => children,
      _ => const <LayoutBox>[],
    };

typedef _AbsBox = ({double x, double y, double w, double h});

_AbsBox? _absBox(LayoutBox root, String key) {
  _AbsBox? walk(LayoutBox box, double accInline, double accBlock) {
    final inline = accInline + box.inlineOffset;
    final block = accBlock + box.blockOffset;
    if (box.key == key) {
      return (x: inline, y: block, w: box.inlineSize, h: box.blockSize);
    }
    for (final c in _childrenOf(box)) {
      final found = walk(c, inline, block);
      if (found != null) return found;
    }
    return null;
  }

  return walk(root, 0, 0);
}

bool _anyBoxHasKey(LayoutBox box, String key) =>
    box.key == key || _childrenOf(box).any((c) => _anyBoxHasKey(c, key));

List<BlockId> _rootChildIds(State document) {
  final ids = <BlockId>[];
  for (var cur = getBlock(document, document.rootId)?.firstChildId;
      cur != null;
      cur = getBlock(document, cur)?.nextSiblingId) {
    ids.add(cur);
  }
  return ids;
}

const _paraKeys = ['p1', 'p2', 'p3', 'p4'];

Map<String, _AbsBox?> _paraGeometry(LayoutBox root) =>
    {for (final k in _paraKeys) k: _absBox(root, k)};

BlockId _firstLeaf(State s, String id) =>
    firstLeafBlock(s, getBlock(s, BlockId(id))!).id;

void main() {
  group('SECTION_BREAK — editor-level transparency + undo/redo integration',
      () {
    test(
        "lays out the sections transparently (only the break's empty head "
        'paragraph is new), keeps the cursor, and round-trips through '
        'undo/redo', () {
      final before = _makeEditor('p3');
      final beforeSelection = before.selection;
      const p3 = BlockId('p3');
      expect(_firstLeaf(before.document, 'p3'), p3);

      final beforeGeom = _paraGeometry(_materialize(before));
      for (final k in _paraKeys) {
        expect(beforeGeom[k], isNotNull, reason: k);
      }
      final p1Geom = beforeGeom['p1']!;
      final p4Geom = beforeGeom['p4']!;
      expect(p4Geom.y, greaterThan(p1Geom.y));

      // ----- 1. Dispatch SECTION_BREAK -----
      final before2 = before.snapshot();
      before.dispatch(const SectionBreakAction());
      expect(identical(before.document, before2.document), isFalse);

      final sectionIds = _rootChildIds(before.document);
      expect(sectionIds, hasLength(2));
      for (final id in sectionIds) {
        expect(getBlock(before.document, id)?.type, 'section');
      }
      final secA = sectionIds[0];
      final secB = sectionIds[1];

      // The sections are transparent; the only new box is the break's empty
      // head paragraph before p3: p1 / p2 unchanged, p3 / p4 move down by one
      // line pitch.
      final afterLayout = _materialize(before);
      final afterGeom = _paraGeometry(afterLayout);
      final pitch = beforeGeom['p2']!.y - p1Geom.y;
      expect(pitch, greaterThan(0));
      for (final k in _paraKeys) {
        final b = beforeGeom[k]!;
        expect(afterGeom[k], isNotNull, reason: k);
        expect(
            afterGeom[k],
            k == 'p1' || k == 'p2'
                ? b
                : (x: b.x, y: b.y + pitch, w: b.w, h: b.h),
            reason: k);
      }
      // The created sections (display: contents) generate NO layout box.
      expect(_anyBoxHasKey(afterLayout, secA.value), isFalse);
      expect(_anyBoxHasKey(afterLayout, secB.value), isFalse);

      // ----- 2. CURSOR collapses to { firstLeaf(boundary)=p3, 0 } -----
      final expectedCursor =
          Position(blockId: _firstLeaf(before.document, 'p3'), offset: 0);
      expect(expectedCursor, const Position(blockId: p3, offset: 0));
      expect(before.selection.focus, expectedCursor);
      expect(before.selection.anchor, expectedCursor);

      // ----- 3. UNDO: restore original structure + selection + geometry -----
      before.dispatch(const UndoAction());
      // Divergence: no final section — the paragraphs are root children again.
      final undoneRootChildren = topLevelBlockIds(before.document);
      expect(undoneRootChildren, const [
        BlockId('p1'),
        BlockId('p2'),
        BlockId('p3'),
        BlockId('p4'),
      ]);
      for (final id in undoneRootChildren) {
        expect(getBlock(before.document, id)?.type, 'paragraph');
      }
      expect(undoneRootChildren, isNot(contains(secA)));
      expect(undoneRootChildren, isNot(contains(secB)));
      expect(_rootChildIds(before.document).contains(secA), isFalse);
      expect(_rootChildIds(before.document).contains(secB), isFalse);
      expect(before.selection, beforeSelection);
      expect(before.selection.focus, const Position(blockId: p3, offset: 0));
      final undoneGeom = _paraGeometry(_materialize(before));
      for (final k in _paraKeys) {
        expect(undoneGeom[k], beforeGeom[k], reason: k);
      }

      // ----- 4. REDO: sections back, cursor at the new section start -----
      before.dispatch(const RedoAction());
      final redoneRootChildren = _rootChildIds(before.document);
      expect(redoneRootChildren, hasLength(2));
      for (final id in redoneRootChildren) {
        expect(getBlock(before.document, id)?.type, 'section');
      }
      final redoneCursor =
          Position(blockId: _firstLeaf(before.document, 'p3'), offset: 0);
      expect(redoneCursor, const Position(blockId: p3, offset: 0));
      expect(before.selection.focus, redoneCursor);
      expect(before.selection.anchor, redoneCursor);
      final redoneGeom = _paraGeometry(_materialize(before));
      for (final k in _paraKeys) {
        expect(redoneGeom[k], afterGeom[k], reason: k);
      }
    });
  });
}
