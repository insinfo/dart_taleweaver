// End-to-end late binding of page-mode cross-references in the print
// pipeline (TS: collect-page-fields -> field-convergence -> resolve-page-fields
// -> substitute-layout-fields, plus page-emitter's cross-ref /GoTo links).
import 'dart:convert';

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/resolve_goto_destination.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    hide brokenCrossReferenceText;
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/pdf/emit_pdf.dart';
import 'package:taleweaver/src/pdf/page_emitter.dart';
import 'package:test/test.dart';

// 400x300 page, 20px margins -> 260px content height; mock line height 16 ->
// 16 single-line paragraphs per page (the paragraphs zero their default
// `margin-block-end`, which now collapses between siblings as in TS `bfc.ts`,
// so the page capacity stays a whole number of lines).
const _pageConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(400, 300),
  margins: PrintPageMargins(top: 20, right: 20, bottom: 20, left: 20),
);
const _perPage = 16;
const _charWidth = 8.0;

LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
      pageConfig: _pageConfig,
      shaper: createMockShaper(_charWidth, 16),
      registry: createDefaultComponentRegistry(),
    ));

/// [count] one-line paragraphs; the first reads "See page ".
State _doc(int count, {List<LeafBlockNode> leading = const []}) =>
    buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        ...leading,
        for (var i = 0; i < count; i++)
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {'marginBlockEnd': 0},
            inlineContent:
                InlineContent([TextItem(text: i == 0 ? 'See page ' : 'P$i')]),
          ),
      ]),
      const <String, ListDef>{},
      createTestAllocator('xref-page'),
    );

Iterable<TextRunBox> _runs(LayoutBox box) sync* {
  if (box is TextRunBox) {
    yield box;
    return;
  }
  final children = switch (box) {
    PageBox(:final children) ||
    BlockBox(:final children) ||
    LineBox(:final children) ||
    TableBox(:final children) ||
    TableRowBox(:final children) ||
    TableCellBox(:final children) =>
      children,
    _ => const <LayoutBox>[],
  };
  for (final c in children) {
    yield* _runs(c);
  }
}

TextRunBox _crossRefRun(PageBox page) =>
    _runs(page).singleWhere((r) => r.metadata?.embedType == 'cross-reference');

void main() {
  test('a page-mode cross-reference on page 1 shows its target page (3)', () {
    var state = _doc(2 * _perPage + 2);
    final ids = topLevelBlockIds(state);
    final target = ids[2 * _perPage + 1];
    state = insertCrossReference(
      state,
      Position(blockId: ids.first, offset: 9),
      target,
      'page',
    ).state;

    final pages = _driver().layout(state);
    expect(pages.length, greaterThanOrEqualTo(3));
    // The target paragraph really lives on page 3.
    expect(
        pages[2].children.any((c) => c is BlockBox && c.ownerBlockId == target),
        isTrue);

    final run = _crossRefRun(pages.first);
    expect(run.text, '3');
    expect(run.offsetLength, 1);
    expect(run.embedKey, '${ids.first.value}/inline/1');
    expect(run.metadata?.refMode, 'page');
    expect(run.metadata?.targetId, target.value);
    // The field keeps its two-glyph reservation (TS measure == materialize).
    expect(run.width, 2 * _charWidth);
  });

  test('a numberStyle is applied to the substituted page', () {
    var state = _doc(2 * _perPage + 2);
    final ids = topLevelBlockIds(state);
    state = insertCrossReference(state, Position(blockId: ids.first, offset: 9),
            ids[2 * _perPage + 1], 'page', 'upper-roman')
        .state;
    expect(_crossRefRun(_driver().layout(state).first).text, 'III');
  });

  test('the value follows the target when an edit pushes it to page 2', () {
    var state = _doc(2 * _perPage);
    final ids = topLevelBlockIds(state);
    // The last line of page 1.
    final target = ids[_perPage - 1];
    state = insertCrossReference(
            state, Position(blockId: ids.first, offset: 9), target, 'page')
        .state;
    final driver = _driver();
    expect(_crossRefRun(driver.layout(state).first).text, '1');

    // Wrap paragraph 3 onto a second line (45 glyphs per line): the target
    // moves to page 2 while the field's host block is untouched (cached).
    final edited = insertText(
        state, Position(blockId: ids[3], offset: 0), 'x' * 50, const {});
    final pages = driver.layout(edited.state, dirtyIds: edited.dirtyIds);
    expect(
        pages[1].children.any((c) => c is BlockBox && c.ownerBlockId == target),
        isTrue);
    expect(_crossRefRun(pages.first).text, '2');
  });

  test('a cross-reference to a missing target shows the broken text', () {
    final state = buildDocumentFromTree(
      const ContainerBlockNode(type: 'document', children: [
        LeafBlockNode(
          type: 'paragraph',
          inlineContent: InlineContent([
            TextItem(text: 'See '),
            EmbedItem(
              embedType: crossReferenceEmbedType,
              properties: {'refMode': 'page', 'targetId': 'missing'},
            ),
          ]),
        ),
      ]),
      const <String, ListDef>{},
      createTestAllocator('xref-broken'),
    );
    final pages = _driver().layout(state);
    final run = _crossRefRun(pages.first);
    expect(run.text, brokenCrossReferenceText);
    expect(run.offsetLength, 1);
    // The broken text is wider than the reservation: the run grows.
    expect(run.width, brokenCrossReferenceText.length * _charWidth);
  });

  test('a wide value grows the reservation via convergence', () {
    // upper-roman "VIII" (4 glyphs) is wider than the 2-glyph reservation:
    // the convergence loop re-lays the host block with the grown width.
    var state = _doc(7 * _perPage + 2);
    final ids = topLevelBlockIds(state);
    state = insertCrossReference(state, Position(blockId: ids.first, offset: 9),
            ids[7 * _perPage + 1], 'page', 'upper-roman')
        .state;
    final pages = _driver().layout(state);
    final run = _crossRefRun(pages.first);
    expect(run.text, 'VIII');
    expect(run.width, 4 * _charWidth);
    // The line box was laid out with the grown atom: "See page " + VIII.
    final line =
        (pages.first.children.first as BlockBox).children.single as LineBox;
    final runs = line.children.whereType<TextRunBox>();
    expect(runs.last.x + runs.last.width - runs.first.x, (9 + 4) * _charWidth);
  });

  test('TOC page atoms are bound to the heading pages', () {
    final state = buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        const LeafBlockNode(
            type: 'table-of-contents', inlineContent: InlineContent.empty),
        for (var i = 0; i < _perPage; i++)
          LeafBlockNode(
              type: 'paragraph',
              inlineContent: InlineContent([TextItem(text: 'P$i')])),
        const LeafBlockNode(
          type: 'heading',
          attrs: {'level': 1},
          inlineContent: InlineContent([TextItem(text: 'Late')]),
        ),
      ]),
      const <String, ListDef>{},
      createTestAllocator('toc-page'),
    );
    final pages = _driver().layout(state);
    final tocRuns = _runs(pages.first)
        .where((r) => r.embedKey?.contains('/toc/') ?? false)
        .toList();
    expect(tocRuns, hasLength(1));
    expect(tocRuns.single.text, '2');
    expect(tocRuns.single.metadata?.refMode, 'page');
  });

  test('VirtualLayoutTree binds the same value at materialize', () {
    var state = _doc(2 * _perPage + 2);
    final ids = topLevelBlockIds(state);
    state = insertCrossReference(state, Position(blockId: ids.first, offset: 9),
            ids[2 * _perPage + 1], 'page')
        .state;
    final tree = VirtualLayoutTree(state: state, driver: _driver());
    expect(_crossRefRun(tree.getPage(0)).text, '3');
  });

  test('cross-reference atoms become internal /GoTo links in the PDF', () {
    var state = _doc(2 * _perPage + 2);
    final ids = topLevelBlockIds(state);
    final target = ids[2 * _perPage + 1];
    state = insertCrossReference(
            state, Position(blockId: ids.first, offset: 9), target, 'page')
        .state;
    final pages = _driver().layout(state);
    final run = _crossRefRun(pages.first);
    expect(defaultInternalTargetOf(run), target.value);
    expect(defaultInternalTargetOf(_runs(pages.first).first), isNull);

    final resolver = makeInternalDestinationResolver(state, pages);
    final bytes = emitPdf(EmitPdfInput(
      pageCount: pages.length,
      getPage: (i) => pages[i],
      resolveInternalDestination: (id) {
        final d = resolver(id);
        return d == null
            ? null
            : PdfDestination(
                pageIndex: d.pageIndex, yTopPx: d.yTopPx, xLeftPx: d.xLeftPx);
      },
    ));
    final text = latin1.decode(bytes);
    expect(text, contains('/S /GoTo'));
  });
}
