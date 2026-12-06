// Parity port of `packages/core/src/render/render-lists.test.ts`.
//
// TS `render(document, reg, attrs, {prev, prevDocument, dirtyIds})` maps to
// `renderStateIncremental(state, reg, prev:, dirtyIds:)` (no prevDocument).
import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/remove_block.dart';
import 'package:taleweaver/src/core/styles/style.dart';

import 'support/document_builders.dart';
import 'support/render_cascade_helpers.dart';

const _orderedDef = ListDef(levels: [
  ListLevelConfig(style: 'decimal', start: 1, restart: 'after-break'),
]);

/// The `markerText` of every list-item element box, in document order.
List<String?> _listMarkers(RenderNode root) {
  final out = <String?>[];
  void walk(RenderNode node) {
    if (node is! ElementBox) return;
    if (node.style.display == Display.listItem) out.add(node.style.markerText);
    for (final c in node.children) {
      walk(c);
    }
  }

  walk(root);
  return out;
}

Block _li(String id, String? prev, String? next,
        {Map<String, dynamic>? mark}) =>
    buildBlock(
      id: id,
      type: 'list-item',
      parentId: 'doc',
      prevSiblingId: prev,
      nextSiblingId: next,
      attrs: {'listId': 'L1', 'listLevel': 0},
      inlineContent: inlineContent([text('item')]),
      markAttrs: mark,
    );

Block _doc(String first, String last) => buildBlock(
    id: 'doc', type: 'document', firstChildId: first, lastChildId: last);

void main() {
  group('render — flat list numbering (service-wired)', () {
    test('numbers a single ordered list 1..3 via the render-time service', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        _doc('i1', 'i3'),
        _li('i1', null, 'i2'),
        _li('i2', 'i1', 'i3'),
        _li('i3', 'i2', null),
      ], listDefs: {
        'L1': _orderedDef
      });
      final out = renderState(document, createDefaultComponentRegistry(),
          attrs: createDefaultAttrRegistry());
      expect(_listMarkers(out.root), ['1.', '2.', '3.']);
    });

    test('restarts after an intervening paragraph (the #425 run rule)', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        _doc('i1', 'i3'),
        buildBlock(
            id: 'i1',
            type: 'list-item',
            parentId: 'doc',
            nextSiblingId: 'p1',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('a')])),
        buildBlock(
            id: 'p1',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'i1',
            nextSiblingId: 'i3',
            inlineContent: inlineContent([text('break')])),
        buildBlock(
            id: 'i3',
            type: 'list-item',
            parentId: 'doc',
            prevSiblingId: 'p1',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('b')])),
      ], listDefs: {
        'L1': _orderedDef
      });
      final out = renderState(document, createDefaultComponentRegistry(),
          attrs: createDefaultAttrRegistry());
      expect(_listMarkers(out.root), ['1.', '1.']);
    });

    test('renders no marker for a list-item whose listId has no def (graceful)',
        () {
      final document = buildDocument(
          rootId: 'doc',
          blocks: [_doc('i1', 'i1'), _li('i1', null, null)],
          listDefs: {});
      final out = renderState(document, createDefaultComponentRegistry(),
          attrs: createDefaultAttrRegistry());
      expect(_listMarkers(out.root), ['1.']);
    });

    test(
        'keeps the marker when a list-item is re-rendered on the INCREMENTAL '
        'path', () {
      final reg = createDefaultComponentRegistry();
      final attrReg = createDefaultAttrRegistry();
      final document = buildDocument(rootId: 'doc', blocks: [
        _doc('i1', 'i3'),
        _li('i1', null, 'i2'),
        _li('i2', 'i1', 'i3'),
        _li('i3', 'i2', null),
      ], listDefs: {
        'L1': _orderedDef
      });
      final prev = renderState(document, reg, attrs: attrReg);
      expect(_listMarkers(prev.root), ['1.', '2.', '3.']);
      final out = renderStateIncremental(document, reg,
          prev: prev, dirtyIds: {const BlockId('i2')}, attrs: attrReg);
      expect(_listMarkers(out.root), ['1.', '2.', '3.']);
    });

    test(
        'renumbers FOLLOWING items incrementally when an earlier item is '
        'deleted (Task 11 diff)', () {
      final reg = createDefaultComponentRegistry();
      final attrReg = createDefaultAttrRegistry();
      final document = buildDocument(rootId: 'doc', blocks: [
        _doc('i1', 'i3'),
        _li('i1', null, 'i2'),
        _li('i2', 'i1', 'i3'),
        _li('i3', 'i2', null),
      ], listDefs: {
        'L1': _orderedDef
      });
      final prev = renderState(document, reg, attrs: attrReg);
      expect(_listMarkers(prev.root), ['1.', '2.', '3.']);
      final r = removeBlock(document, const BlockId('i1'));
      final out = renderStateIncremental(r.state, reg,
          prev: prev, dirtyIds: r.dirtyIds, attrs: attrReg);
      expect(_listMarkers(out.root), ['1.', '2.']);
    });
  });

  group(
      "render — the list marker's character style comes from the ¶'s "
      'markAttrs', () {
    List<Style?> markerStyles(RenderNode root) {
      final out = <Style?>[];
      void walk(RenderNode node) {
        if (node is! ElementBox) return;
        if (node.style.display == Display.listItem) {
          out.add(node.metadata?.list?.markerStyle);
        }
        for (final c in node.children) {
          walk(c);
        }
      }

      walk(root);
      return out;
    }

    test(
        "Word formats the number with the paragraph mark's rPr: a bold ¶ → a "
        'bold marker; none → no marker style', () {
      final document = buildDocument(rootId: 'doc', blocks: [
        _doc('i1', 'i2'),
        _li('i1', null, 'i2', mark: {'bold': true}),
        _li('i2', 'i1', null),
      ], listDefs: {
        'L1': _orderedDef
      });
      final attrs = createDefaultAttrRegistry();
      final out =
          renderState(document, createDefaultComponentRegistry(), attrs: attrs);
      final styles = markerStyles(out.root);
      expect(styles, hasLength(2));
      expect(styles[0], isNotNull);
      expect(
          styleMap(styles[0]!),
          styleMap(attrs.applyAll(
              {'bold': true}, const CascadeContext(parentStyle: Style()))));
      expect(styles[1], isNull);
    });
  });
}
