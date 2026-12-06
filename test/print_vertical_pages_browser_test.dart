// Browser test: a vertical-rl document's pages stack top-to-bottom in the
// page container (TS `syncPageDom`), and the controller DOM binding places
// widget decorations in that container frame by default (TS widget
// placement adds the page slot's `top`).
@TestOn('browser')
library;

import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/print_editor_controller.dart';
import 'package:taleweaver/src/core/print/print_editor_dom_binding.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'print_cursor_parity_helpers.dart';

AttrRegistry _registry() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

void main() {
  test('vertical-rl pages: stacked slots, widget at the physical caret', () {
    final doc = buildDoc([
      const B('doc', 'document', attrs: {'writingMode': 'vertical-rl'}),
      for (var i = 0; i < 30; i++)
        B('p$i', 'paragraph',
            parent: 'doc', inline: txt(List.filled(20, 'word$i').join(' '))),
    ]);
    final editor =
        createEditor(EditorConfig(attrRegistry: _registry()), document: doc);
    final controller = PrintEditorController(
        editor: editor,
        layoutDriver: driverFor(PrintLayoutConfig.forSheet(
            sheetWidth: 400,
            sheetHeight: 600,
            sheetMargins: const PrintPageMargins(
                top: 40, right: 30, bottom: 40, left: 30),
            writingMode: WritingMode.verticalRl,
            pageGap: 16)));
    final container = web.document.createElement('div') as web.HTMLElement
      ..style.position = 'relative';
    web.document.body!.appendChild(container);

    // A minimal host: one absolutely positioned slot per page.
    final slots = controller.pageSlots;
    expect(slots.length, greaterThan(1));
    for (var i = 0; i < slots.length; i++) {
      final slot = web.document.createElement('div') as web.HTMLElement;
      slot.dataset['pageIndex'] = '$i';
      slot.style
        ..position = 'absolute'
        ..left = '0'
        ..top = '${slots[i].top}px'
        ..width = '${slots[i].width}px'
        ..height = '${slots[i].height}px';
      container.appendChild(slot);
    }
    container.style.height = '${controller.pageSlotsExtent}px';
    for (var i = 0; i < slots.length; i++) {
      final el = container.querySelector('[data-page-index="$i"]')!;
      final r = el.getBoundingClientRect();
      final c = container.getBoundingClientRect();
      expect(r.width, 400);
      expect(r.height, 600);
      expect(r.top - c.top, i * (600 + 16));
      expect(r.left - c.left, 0);
    }

    final binding =
        PrintEditorDomBinding(controller: controller, container: container);
    final line = getLineIndex(controller.pages[1]).all.first;
    final at = Position(
        blockId: line.ownerBlockId, offset: line.inlineOffsetStart + 2);
    controller.setDecorations([WidgetDecoration(id: 'w', at: at, text: 'W')]);
    final el = container.querySelector('[data-tw-deco="w"]') as web.HTMLElement;
    final caret = controller.caretVisualRect(at)!;
    expect(caret.pageIndex, 1);
    expect(el.style.left, '${caret.x.toInt()}px');
    expect(el.style.top, '${caret.y.toInt()}px');
    expect(caret.y, greaterThan(slots[1].top));

    // Pointer at the caret → the same position.
    final hit = controller.positionAtPoint(caret.x + 4, caret.y + 1)!;
    expect(hit.position.blockId, at.blockId);
    expect(hit.position.offset, at.offset);

    binding.destroy();
    controller.dispose();
    container.remove();
  });
}
