// Print layout parity for render metadata carried past layout (TS
// `BlockBox.metadata`, `list.markerStyle` on the marker box, the tracked ¶
// boundary-mark boxes of `boundary-marks.ts`).
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/boundary_mark_index.dart';
import 'package:taleweaver/src/core/print/layout/boundary_marks.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/computed_style.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

final _registry = createDefaultComponentRegistry();

List<PageBox> _layout(State document, {double width = 300}) =>
    createLayoutDriver(LayoutConfig(
      pageConfig: PrintLayoutConfig(
        pageSize: PrintPageSize(width, 400),
        margins: const PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 0,
      ),
      shaper: createMockShaper(8, 16),
      registry: _registry,
    )).layout(document);

Iterable<LayoutBox> _walk(LayoutBox box) sync* {
  yield box;
  final kids = switch (box) {
    PageBox(:final children) => children,
    BlockBox(:final children) => children,
    LineBox(:final children) => children,
    TableBox(:final children) => children,
    TableRowBox(:final children) => children,
    TableCellBox(:final children) => children,
    MultiColumnBox(:final columns) => columns,
    _ => const <LayoutBox>[],
  };
  for (final k in kids) {
    yield* _walk(k);
  }
}

void main() {
  test('a list marker box is styled with the ¶\'s `list.markerStyle`', () {
    const def = ListDef(levels: [
      ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
    ]);
    final document = buildDocumentFromTree(
      const ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
          type: 'list-item',
          attrs: {'listId': 'L1', 'listLevel': 0},
          inlineContent: InlineContent([TextItem(text: 'one')]),
        ),
        LeafBlockNode(
          type: 'list-item',
          attrs: {'listId': 'L1', 'listLevel': 0},
          markAttrs: {'bold': true, 'color': '#ff0000'},
          inlineContent: InlineContent([TextItem(text: 'two')]),
        ),
      ]),
      const {'L1': def},
      productionAllocator,
    );
    final markers = [
      for (final b in _walk(_layout(document).first))
        if (b is MarkerBox && b.boundaryMark == null) b,
    ];
    expect(markers, hasLength(2));
    final plain = markers[0].computedStyle as ComputedStyle;
    final formatted = markers[1].computedStyle as ComputedStyle;
    expect(plain.fontWeight, isNot(FontWeight.bold));
    expect(formatted.fontWeight, FontWeight.bold);
    expect(formatted.color, '#ff0000');
    // The marker still carries the item's font size (composed over it).
    expect(formatted.fontSize, plain.fontSize);
  });

  test('a horizontal line and a TOC entry keep their render metadata', () {
    final document = buildDocumentFromTree(
      const ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
            type: 'table-of-contents', inlineContent: InlineContent([])),
        LeafBlockNode(
          type: 'heading',
          attrs: {'level': 1},
          inlineContent: InlineContent([TextItem(text: 'Title')]),
        ),
        LeafBlockNode(
            type: 'horizontal-line', inlineContent: InlineContent([])),
        LeafBlockNode(
          type: 'paragraph',
          inlineContent: InlineContent([TextItem(text: 'After')]),
        ),
      ]),
      const {},
      productionAllocator,
    );
    final boxes = [
      for (final page in _layout(document)) ..._walk(page),
    ];
    expect(
        boxes
            .whereType<BlockBox>()
            .where((b) => b.metadata?.horizontalLine == true),
        hasLength(1));
    final entries = boxes
        .whereType<BlockBox>()
        .where((b) => b.metadata?.tocEntry == true)
        .toList();
    expect(entries, hasLength(1));
    final heading = topLevelBlockIds(document)[1];
    expect(entries.single.metadata!.navTarget, heading);
  });

  group('tracked ¶ boundary marks (change tracking)', () {
    test('a pending join draws a ¶ at the caret end of the first paragraph',
        () {
      final e = createEditor(
          EditorConfig(componentRegistry: _registry, containerWidth: 300));
      e.dispatch(const InsertTextAction('Anna'));
      final first = e.selection.focus.blockId;
      e.dispatch(const SplitNodeAction());
      e.dispatch(const InsertTextAction('Rosa'));
      final second = e.selection.focus.blockId;
      e.setConfig(EditorConfig(
          componentRegistry: _registry,
          containerWidth: 300,
          suggestingAuthor: 'alice'));
      e.dispatch(SetSelectionAction(
          createSpan(createPosition(second, 0), createPosition(second, 0))));
      e.dispatch(const DeleteBackwardAction());

      final page = _layout(e.document).first;
      final marks = [
        for (final b in _walk(page))
          if (b is MarkerBox && b.boundaryMark != null) b,
      ];
      expect(marks, hasLength(1));
      final mark = marks.single;
      expect(mark.text, pilcrowGlyph);
      expect(mark.isBoundaryMark, isTrue);
      // The ¶ of the join rides on the block ending in "Anna" (the split
      // keeps the original id on the tail).
      final anna = topLevelBlockIds(e.document).first;
      expect(anna, isNot(first));
      expect(mark.ownerBlockId, anna);
      expect(mark.boundaryMark!.blockId, anna);
      expect(mark.boundaryMark!.offset, 4);
      expect(mark.boundaryMark!.mark.kind, contains('join'));
      expect(mark.boundaryMark!.labelInlineSize, isNull);
      // Line-relative, at the caret after "Anna" (4 × 8px), one glyph wide.
      expect(mark.x, 32);
      expect(mark.width, 8);
      final style = mark.computedStyle as ComputedStyle;
      expect(style.lineThrough, isTrue);
      expect(style.underline, isFalse);
      expect(style.color, mark.boundaryMark!.mark.color);
      // Indexed (visible) by the boundary-mark index.
      final rect = boundaryMarkRectOf(page, mark);
      expect(rect, isNotNull);
      expect(rect!.width, 8);
    });

    test('the final view renders no ¶ (no `endMark` metadata)', () {
      final e = createEditor(
          EditorConfig(componentRegistry: _registry, containerWidth: 300));
      e.dispatch(const InsertTextAction('Anna'));
      e.dispatch(const SplitNodeAction());
      final second = e.selection.focus.blockId;
      e.setConfig(EditorConfig(
          componentRegistry: _registry,
          containerWidth: 300,
          suggestingAuthor: 'alice'));
      e.dispatch(SetSelectionAction(
          createSpan(createPosition(second, 0), createPosition(second, 0))));
      e.dispatch(const DeleteBackwardAction());
      final pages = createLayoutDriver(LayoutConfig(
        pageConfig: const PrintLayoutConfig(
          pageSize: PrintPageSize(300, 400),
          margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          pageGap: 0,
        ),
        shaper: createMockShaper(8, 16),
        registry: _registry,
        suggestionView: SuggestionView.finalView,
      )).layout(e.document);
      expect(
          _walk(pages.first)
              .whereType<MarkerBox>()
              .where((b) => b.boundaryMark != null),
          isEmpty);
    });
  });
}
