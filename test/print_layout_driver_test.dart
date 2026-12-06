import 'package:test/test.dart';
import 'package:taleweaver/src/core/cascade/cascade_pass.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/numbering/types.dart';
import 'package:taleweaver/src/core/print/layout/bfc.dart';
import 'package:taleweaver/src/core/print/layout/ifc.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/paint_cache.dart';
import 'package:taleweaver/src/core/render/footnote_numbering.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/length.dart';
import 'package:taleweaver/src/core/styles/property_meta.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:taleweaver/src/core/styles/tab_stops.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';

void main() {
  test('LayoutDriver reuses unchanged block layouts across incremental edits',
      () {
    var state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'First paragraph')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'Second paragraph')]),
          ),
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([TextItem(text: 'Third paragraph')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('driver'),
    );

    final driver = createLayoutDriver(LayoutConfig(
      pageConfig: const PrintLayoutConfig(
        pageSize: PrintPageSize(400, 300),
        margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20),
      ),
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));

    final initialPages = driver.layout(state);
    expect(initialPages, isNotEmpty);
    expect(driver.cacheHits, 0);
    expect(driver.cacheMisses, 3);

    final firstBlockId = getBlock(state, state.rootId)!.firstChildId!;
    final edited = insertText(
      state,
      Position(blockId: firstBlockId, offset: 5),
      ' edited',
      const {},
    );
    state = edited.state;

    final updatedPages = driver.layout(state, dirtyIds: edited.dirtyIds);
    expect(updatedPages, isNotEmpty);
    // The 2 untouched sibling paragraphs hit the block layout cache.
    expect(driver.cacheHits, 2);
    expect(driver.cacheMisses, 4);
  });

  test('renderState synthesizes live TOC entries from document headings', () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
              type: 'table-of-contents', inlineContent: InlineContent.empty),
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 1},
            inlineContent: InlineContent([TextItem(text: 'Introduction')]),
          ),
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 2},
            inlineContent: InlineContent([TextItem(text: 'Details')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('toc'),
    );

    final output = renderState(state, createDefaultComponentRegistry());
    final root = output.root as ElementBox;
    final tocBox = root.children.first as ElementBox;
    expect(tocBox.metadata?.tableOfContents, isTrue);
    expect(tocBox.children, hasLength(2));
    expect((tocBox.children[0] as ElementBox).metadata?.tocEntry, isTrue);
    expect((tocBox.children[1] as ElementBox).metadata?.tocEntry, isTrue);
    expect(output.outlineSignature.signature, hasLength(2));
  });

  test('resolveCrossReference resolves bookmarkId ranges and symbol footnotes',
      () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        attrs: {'footnoteNumberingFormat': 'symbol'},
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([
              TextItem(text: 'Before '),
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'bm-1'},
              ),
              TextItem(text: 'Target Caption'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'bm-1'},
              ),
              TextItem(text: ' After'),
            ]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('bm-xref'),
    );

    expect(
      resolveCrossReference(
        state,
        const <BlockId, CounterValue>{},
        const CrossReferenceProps(bookmarkId: 'bm-1', refMode: 'text'),
      ),
      'Target Caption',
    );
    expect(formatFootnoteCounter(1, 'symbol'), '*');
    expect(formatFootnoteCounter(2, 'symbol'), '†');
    expect(formatFootnoteCounter(7, 'symbol'), '**');
  });

  test('layoutInlineSpans supports multi-span, bidi, align, tabs, soft-hyphen',
      () {
    final shaper = createMockShaper(8, 16);
    final baseStyle = initialComputedStyle;

    // 1. Center alignment shifts the runs (the line spans the whole band,
    // TS `buildLineWithFragments`).
    final centered = layoutInlineSpans(
      spans: [StyledInlineSpan(text: 'Hi', style: baseStyle)],
      ownerBlockId: const BlockId('p1'),
      shaper: shaper,
      blockStyle: baseStyle,
      maxInlineSize: 200,
      textAlignOverride: 'center',
    );
    expect(centered, hasLength(1));
    expect(centered.single.x, 0);
    expect(centered.single.width, 200);
    expect(centered.single.children.whereType<TextRunBox>().first.x,
        greaterThan(0));

    // 2. Soft hyphen is zero-width when not broken.
    final plain = layoutInlineSpans(
      spans: [StyledInlineSpan(text: 'cooperate', style: baseStyle)],
      ownerBlockId: const BlockId('p2'),
      shaper: shaper,
      blockStyle: baseStyle,
      maxInlineSize: 400,
    );
    final withShy = layoutInlineSpans(
      spans: [StyledInlineSpan(text: 'co\u00ADoperate', style: baseStyle)],
      ownerBlockId: const BlockId('p2'),
      shaper: shaper,
      blockStyle: baseStyle,
      maxInlineSize: 400,
    );
    double contentWidth(LineBox l) =>
        l.children.whereType<TextRunBox>().fold(0.0, (w, r) => w + r.width);
    expect(contentWidth(withShy.single),
        closeTo(contentWidth(plain.single), 0.01));

    // 3. Tab stop with dot leader advances to stop position.
    final tabbed = layoutInlineSpans(
      spans: [
        StyledInlineSpan(text: 'Ch 1', style: baseStyle),
        StyledInlineSpan(
            text: '\t',
            style: baseStyle,
            isTab: true,
            tabLeader: LeaderStyle.dot),
        StyledInlineSpan(text: '12', style: baseStyle),
      ],
      ownerBlockId: const BlockId('p3'),
      shaper: shaper,
      blockStyle: baseStyle,
      maxInlineSize: 200,
      tabStops: const [
        TabStop(
          position: 0,
          alignment: TabAlignment.contentEdge,
          leader: LeaderStyle.dot,
        ),
      ],
    );
    expect(tabbed, hasLength(1));
    final tabRuns = tabbed.single.children
        .whereType<TextRunBox>()
        .where((r) => r.tabLeader == LeaderStyle.dot);
    expect(tabRuns, hasLength(1));
    expect(tabRuns.single.width, greaterThan(50));

    // 4. UAX#9 bidi embedding levels + visual reordering.
    final levels = computeEmbeddingLevels('abc \u05D0\u05D1\u05D2');
    expect(levels.first, 0);
    expect(levels.last, 1);
    final reordered = reorderVisualRuns<String>(
      ['L', 'R1', 'R2'],
      (s) => s.startsWith('R') ? 1 : 0,
    );
    expect(reordered, ['L', 'R2', 'R1']);
  });

  test('layoutBlockTree accounts for margins, padding, borders, and nesting',
      () {
    final shaper = createMockShaper(8, 16);
    final leafRaw = createElementBox(
      'p1',
      Style(
        display: Display.block,
        marginBlockStart: LengthOrAuto.length(const Length.px(10)),
        marginInlineStart: LengthOrAuto.length(const Length.px(8)),
        paddingBlockStart: const Length.px(6),
        paddingBlockEnd: const Length.px(6),
        paddingInlineStart: const Length.px(12),
        paddingInlineEnd: const Length.px(12),
        borderBlockStartWidth: 2,
        borderBlockStartStyle: BorderStyle.solid,
      ),
      [createTextBox('p1/0', const Style(), 'Hello world')],
    );
    final leaf = cascadePass(leafRaw) as ElementBox;

    final box = layoutBlockTree(
      root: leaf,
      shaper: shaper,
      inlineSize: 200,
      fallbackStyle: initialComputedStyle,
    );

    expect(box.x, 8);
    expect(box.y, 10);
    expect(box.width, 192);
    expect(box.children, hasLength(1));
    final line = box.children.single as LineBox;
    expect(line.x, 12);
    expect(line.y, 8); // border 2 + padding 6
  });

  test('PaintCache tracks hashes, detects changes, and clears cleanly', () {
    final cache = createPaintCache();
    final run = TextRunBox(
      key: 'r1',
      inlineOffset: 0,
      blockOffset: 0,
      inlineSize: 40,
      blockSize: 16,
      x: 0,
      y: 0,
      width: 40,
      height: 16,
      writingMode: WritingMode.horizontalTb,
      direction: Direction.ltr,
      computedStyle: initialComputedStyle,
      text: 'Hello',
      offsetLength: 5,
    );

    expect(cache.isUnchanged(run), isFalse);
    final h = hashPaintInputs(run);
    cache.set(run, h);
    expect(cache.isUnchanged(run), isTrue);
    cache.setLastCursor(
        const CursorSnapshot(x: 10, y: 20, height: 16, state: 'active'));
    expect(cache.getLastCursor()?.x, 10);

    cache.clear();
    expect(cache.isUnchanged(run), isFalse);
    expect(cache.getLastCursor(), isNull);
  });
}
