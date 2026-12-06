// Port of `editor/actions/section-pagination.test.ts` — positioning honors
// the section page-break cap (BUG 1).
//
// The page plan is private in Dart's [VirtualLayoutTree]: a page's planned
// top-level blocks are read through `pageSpanOfBlock` (TS plan entry
// `children`).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'print_cursor_parity_helpers.dart' show driverFor;
import 'support/editor_actions_helpers.dart';

/// The top-level body block keys materialized on [page] (sections are
/// `display: contents`, so their children are the page's top-level blocks).
List<String> _topLevelKeysOnPage(PageBox page, Set<String> topLevel) {
  final keys = <String>[];
  void walk(LayoutBox box) {
    final key =
        box is BlockBox ? (box.ownerBlockId?.value ?? box.key) : box.key;
    if (topLevel.contains(key)) {
      keys.add(key);
      return;
    }
    if (box is BlockBox) box.children.forEach(walk);
  }

  page.children.forEach(walk);
  return keys;
}

void main() {
  group(
      'section pagination — positioning honors the section page-break cap (BUG 1)',
      () {
    test(
        "no next-section block leaks onto a leading section's last page (materialized keys == plan keys)",
        () {
      final editor = newEditor();
      editor.dispatch(PasteAction(
          text: [for (var i = 0; i < 8; i++) 'para $i'].join('\n')));
      final boundary = topLevelBlockIds(editor.document)[1];
      editor.dispatch(SetSelectionAction(caret(boundary, 0)));
      editor.dispatch(const SectionBreakAction());
      final sections = childIds(editor.document, editor.document.rootId);
      expect(sections, hasLength(2));
      for (final id in sections) {
        expect(getBlock(editor.document, id)?.type, 'section');
      }
      final firstOfA = getBlock(editor.document, sections[0])!.firstChildId!;
      editor.dispatch(SetSelectionAction(caret(firstOfA, 2)));
      editor.dispatch(const SplitNodeAction());

      final tree = VirtualLayoutTree(
        state: editor.document,
        driver: driverFor(const PrintLayoutConfig(
          pageSize: PrintPageSize(800, 64),
          margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          pageGap: 24,
        )),
      );
      final topLevel = topLevelBlockIds(editor.document);
      final topLevelKeys = {for (final id in topLevel) id.value};

      // INVARIANT 1: each page's materialized top-level keys == its plan keys.
      final keysByPage = <List<String>>[];
      for (var i = 0; i < tree.pageCount; i++) {
        final planKeys = [
          for (final BlockId id in topLevel)
            if (tree.pageSpanOfBlock(id) case final s?
                when s.first <= i && i <= s.last)
              id.value
        ];
        final materialized = _topLevelKeysOnPage(tree.getPage(i), topLevelKeys);
        expect(materialized, planKeys, reason: 'page $i');
        keysByPage.add(materialized);
      }

      // INVARIANT 2: no top-level key appears on more than one page.
      final pageOfKey = <String, int>{};
      for (var i = 0; i < keysByPage.length; i++) {
        for (final k in keysByPage[i]) {
          expect(pageOfKey[k], isNull,
              reason: '$k on pages ${pageOfKey[k]}, $i');
          pageOfKey[k] = i;
        }
      }
      expect(pageOfKey.keys.toSet(), topLevelKeys);
      expect(tree.pageCount, greaterThanOrEqualTo(2));
    });
  });
}
