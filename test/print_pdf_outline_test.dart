import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/pdf_outline.dart';
import 'package:taleweaver/src/core/print/layout/resolve_goto_destination.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/state.dart';

void main() {
  test('buildPdfOutline nests headings by level and resolves destinations', () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 1},
            inlineContent: InlineContent([TextItem(text: 'Chapter 1')]),
          ),
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 3}, // level skip attaches under H1
            inlineContent: InlineContent([TextItem(text: 'Deep Section')]),
          ),
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 2},
            inlineContent: InlineContent([TextItem(text: 'Section 1.2')]),
          ),
          LeafBlockNode(
            type: 'heading',
            attrs: {'level': 1},
            inlineContent: InlineContent([TextItem(text: 'Chapter 2')]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('outline'),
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

    final outline = buildPdfOutline(state, pages);
    expect(outline, hasLength(2));
    expect(outline[0].title, 'Chapter 1');
    expect(outline[0].dest, isNotNull);
    expect(outline[0].dest!.pageIndex, 0);
    expect(outline[0].children, hasLength(2));
    expect(outline[0].children[0].title, 'Deep Section');
    expect(outline[0].children[1].title, 'Section 1.2');
    expect(outline[1].title, 'Chapter 2');
    expect(outline[1].dest!.yTopPx, greaterThan(outline[0].dest!.yTopPx));
  });

  test('makeInternalDestinationResolver resolves blockIds and bookmarks', () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(
        type: 'document',
        children: [
          LeafBlockNode(
            type: 'paragraph',
            inlineContent: InlineContent([
              TextItem(text: 'Intro '),
              EmbedItem(
                embedType: bookmarkStartEmbedType,
                properties: {'bookmarkId': 'bm-dest'},
              ),
              TextItem(text: 'Anchored'),
              EmbedItem(
                embedType: bookmarkEndEmbedType,
                properties: {'bookmarkId': 'bm-dest'},
              ),
            ]),
          ),
        ],
      ),
      const <String, ListDef>{},
      createTestAllocator('goto'),
    );

    final driver = createLayoutDriver(LayoutConfig(
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));
    final pages = driver.layout(state);

    final pId = getBlock(state, state.rootId)!.firstChildId!;
    final resolver = makeInternalDestinationResolver(state, pages);

    final byBlock = resolver(pId.value);
    expect(byBlock, isNotNull);
    expect(byBlock!.pageIndex, 0);

    final byBookmark = resolver('bm-dest');
    expect(byBookmark, isNotNull);
    expect(byBookmark!.pageIndex, 0);
    expect(byBookmark.xLeftPx, greaterThan(byBlock.xLeftPx));

    // Missing / deleted target returns null gracefully.
    expect(resolver('does-not-exist'), isNull);
    expect(
      resolveGotoDestination(state, const BlockId('missing'), pages),
      isNull,
    );
  });

  test('buildPdfOutline returns empty list for heading-free document', () {
    final state = createEmptyDocument();
    final driver = createLayoutDriver(LayoutConfig(
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));
    final pages = driver.layout(state);
    expect(buildPdfOutline(state, pages), isEmpty);
  });
}
