import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/layout/text_shaper.dart';
import 'package:taleweaver/src/core/print/cursor/comment_rects.dart';
import 'package:taleweaver/src/core/print/cursor/hit_test.dart';
import 'package:taleweaver/src/core/print/cursor/line_navigation.dart';
import 'package:taleweaver/src/core/print/cursor/suggestion_rects.dart';
import 'package:taleweaver/src/core/print/cursor/visual_motion.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

void main() {
  test('moveToLine navigates vertically preserving targetX and boundary jumps',
      () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'First line here')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'Second line here')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('nav'),
    );

    final driver = createLayoutDriver(LayoutConfig(
      pageConfig: const PrintLayoutConfig(
        pageSize: PrintPageSize(400, 300),
        margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20),
      ),
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));
    final pages = driver.layout(state);
    final firstId = getBlock(state, state.rootId)!.firstChildId!;
    final secondId = getBlock(state, firstId)!.nextSiblingId!;

    final down = moveToLine(
      state,
      Position(blockId: firstId, offset: 5),
      pages,
      'down',
    );
    expect(down, isNotNull);
    expect(down!.position.blockId, secondId);
    expect(down.position.offset, greaterThan(0));

    final up = moveToLine(
      state,
      down.position,
      pages,
      'up',
      targetX: down.targetX,
    );
    expect(up, isNotNull);
    expect(up!.position.blockId, firstId);

    final toStart = moveToLineBoundary(state, down.position, pages, 'start');
    expect(toStart?.position, Position(blockId: secondId, offset: 0));
    final toEnd = moveToLineBoundary(state, down.position, pages, 'end');
    expect(toEnd?.position.offset, 16);
  });

  test('hitTestPage uses grapheme clusters when attached to TextRunBox', () {
    // 2-code-unit surrogate pair emoji cluster at [0, 2) width 20, then 'a' at [2, 3) width 10.
    final run = TextRunBox(
      key: 'run-emoji',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 30,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 30,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      text: '\u{1F600}a',
      offsetLength: 3,
      clusters: const [
        Cluster(
            start: 0, end: 2, inlineAdvance: 20, glyphs: [], isLigature: false),
        Cluster(
            start: 2, end: 3, inlineAdvance: 10, glyphs: [], isLigature: false),
      ],
    );
    final line = LineBox(
      key: 'line-0',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 30,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 30,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      children: [run],
      ownerBlockId: const BlockId('p-emoji'),
      offsetStart: 0,
    );
    final page = createPageBox(
      key: 'page-0',
      inlineSize: 200,
      blockSize: 200,
      blockOffset: 0,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      containingInlineSize: 200,
      children: [line],
      pageIndex: 0,
    );

    // Clicking at x=12 (past midpoint 10 of the 20px emoji) snaps to offset 2, never 1.
    final hit = hitTestPage(page, 12, 8);
    expect(hit, const Position(blockId: BlockId('p-emoji'), offset: 2));

    // Caret at offset 2 lands at x=20 (cluster boundary), not proportional 20.
    final caret = caretRectForPosition(
      page,
      const Position(blockId: BlockId('p-emoji'), offset: 2),
    );
    expect(caret?.x, 20);
  });

  test('moveVisuallyOnLine respects RTL run direction and grapheme boundaries',
      () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent:
                InlineContent([TextItem(text: '\u05D0\u05D1\u05D2')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('rtl-nav'),
    );
    final blockId = getBlock(state, state.rootId)!.firstChildId!;
    final rtlRun = TextRunBox(
      key: 'rtl-0',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 30,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 30,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.rtl,
      text: '\u05D0\u05D1\u05D2',
      offsetLength: 3,
      logicalOffsetStart: 0,
      bidiLevel: 1,
    );
    final line = LineBox(
      key: 'line-rtl',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 30,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 30,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.rtl,
      children: [rtlRun],
      ownerBlockId: blockId,
      offsetStart: 0,
    );
    final page = createPageBox(
      key: 'page-0',
      inlineSize: 200,
      blockSize: 200,
      blockOffset: 0,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.rtl,
      containingInlineSize: 200,
      children: [line],
      pageIndex: 0,
    );

    // In RTL, visual 'left' moves logically forward (0 -> 1).
    final left = moveVisuallyOnLine(
      state,
      Position(blockId: blockId, offset: 0),
      [page],
      'left',
    );
    expect(left, Position(blockId: blockId, offset: 1));
  });

  test('selectionRectsAcrossPages highlights spanned object blocks whole', () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'Above')]),
          ),
          ContainerBlockNode(
            type: 'image',
            attrs: {'src': 'pic.png', 'width': 120, 'height': 80},
            children: [],
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'Below')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('obj-sel'),
    );

    final driver = createLayoutDriver(LayoutConfig(
      pageConfig: const PrintLayoutConfig(
        pageSize: PrintPageSize(400, 300),
        margins: PrintPageMargins(top: 10, right: 10, bottom: 10, left: 10),
      ),
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));
    final pages = driver.layout(state);

    final p1 = getBlock(state, state.rootId)!.firstChildId!;
    final img = getBlock(state, p1)!.nextSiblingId!;
    final p2 = getBlock(state, img)!.nextSiblingId!;

    final rects = selectionRectsAcrossPages(
      pages,
      Position(blockId: p1, offset: 0),
      Position(blockId: p2, offset: 5),
      state: state,
    );

    // Includes the whole 120x80 image box plus text line rects.
    expect(
      rects.any((r) => r.width == 120 && r.height == 80),
      isTrue,
    );
    expect(rects.length, greaterThanOrEqualTo(3));
  });

  test('getCommentRangeRects and getSuggestionRangeRects resolve highlights',
      () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([
              TextItem(text: 'Hello '),
              EmbedItem(
                embedType: commentStartEmbedType,
                properties: {'commentId': 'c1'},
              ),
              TextItem(
                  text: 'commented', attrs: {deletionSuggestionAttr: 's1'}),
              EmbedItem(
                embedType: commentEndEmbedType,
                properties: {'commentId': 'c1'},
              ),
              TextItem(text: ' world'),
            ]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('rects'),
    );

    final driver = createLayoutDriver(LayoutConfig(
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));
    final pages = driver.layout(state);

    final commentRects =
        getCommentRangeRects(state, pages, const CommentId('c1'));
    expect(commentRects, isNotEmpty);
    expect(commentRects.first.width, greaterThan(0));

    final missingComment =
        getCommentRangeRects(state, pages, const CommentId('missing'));
    expect(missingComment, isEmpty);

    final suggestionRects =
        getSuggestionRangeRects(state, pages, const SuggestionId('s1'));
    expect(suggestionRects, isNotEmpty);
    expect(suggestionRects.first.width, greaterThan(0));
  });
}
