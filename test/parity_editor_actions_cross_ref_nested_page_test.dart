// Port of `editor/actions/cross-ref-nested-page.test.ts` (Task 2.5): a
// page-mode cross-reference whose target is a paragraph NESTED in a table cell
// resolves end-to-end, through the real editor + the print layout driver, to
// the table's page.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

const _pageConfig = PrintLayoutConfig(
  pageSize: PrintPageSize(800, 64),
  margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
);

LayoutDriver _driver() => createLayoutDriver(LayoutConfig(
      pageConfig: _pageConfig,
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    ));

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

int _pageOf(List<PageBox> pages, BlockId id) => pages.indexWhere((p) => p
    .children
    .any((c) => c.key == id.value || (c is BlockBox && c.ownerBlockId == id)));

Editor _caretAtEnd(Editor e, BlockId id) {
  e.dispatch(SetSelectionAction(caret(id, blockEnd(e.document, id))));
  return e;
}

void main() {
  group(
      'cross-ref-page to a NESTED (table-cell) target resolves end-to-end (Task 2.5)',
      () {
    test(
        "a body cross-ref targeting a paragraph inside a table cell shows the table's page number, not broken-ref",
        () {
      var editor = newEditor();
      final seedId = topLevelBlockIds(editor.document)[0];
      editor = _caretAtEnd(editor, seedId);
      editor.dispatch(const InsertTextAction('see '));
      for (var i = 0; i < 9; i++) {
        editor.dispatch(const SplitNodeAction());
        editor.dispatch(InsertTextAction('fill $i'));
      }
      final hostId = topLevelBlockIds(editor.document)[0];
      editor.dispatch(const SplitNodeAction());
      editor.dispatch(const InsertTableAction(1, 1));
      final nestedTargetId = editor.selection.focus.blockId;
      editor.dispatch(const InsertTextAction('target'));
      final targetParent = getBlock(editor.document, nestedTargetId)!.parentId!;
      expect(getBlock(editor.document, targetParent)!.type, 'table-cell');
      expect(
          topLevelBlockIds(editor.document), isNot(contains(nestedTargetId)));

      final tableId = topLevelBlockIds(editor.document)
          .firstWhere((id) => getBlock(editor.document, id)!.type == 'table');

      editor = _caretAtEnd(editor, hostId);
      final offsetBefore = editor.selection.focus.offset;
      editor.dispatch(InsertCrossReferenceAction(nestedTargetId.value, 'page'));
      expect(editor.selection.focus.offset, offsetBefore + 1);

      final pages = _driver().layout(editor.document);
      final tablePage = _pageOf(pages, tableId);
      expect(tablePage, greaterThanOrEqualTo(1));
      final hostPage = _pageOf(pages, hostId);
      final run = _runs(pages[hostPage])
          .singleWhere((r) => r.metadata?.embedType == 'cross-reference');
      expect(run.embedKey, '${hostId.value}/inline/1');
      expect(run.text, isNot(brokenCrossReferenceText));
      expect(run.text, '${tablePage + 1}');
    });
  });
}
