// End-to-end vertical-writing-mode documents through the real print
// pipeline (LayoutDriver + VirtualLayoutTree + PrintEditorController):
//
// * page geometry — TS `PageConfig` is LOGICAL (pageInlineSize /
//   pageBlockSize); `PrintLayoutConfig.forSheet` maps a physical sheet into it
//   so a vertical-rl portrait A4 keeps its physical size and gets columns as
//   long as the sheet is tall;
// * line positions after `physicalizeVertical` (columns right → left);
// * page frames along physical X (TS `createPageBox` + `logicalToPhysical`)
//   but on-screen slots stacked top-to-bottom (TS `syncPageDom`), with
//   pointer hit-testing, caret rect, scroll-to-caret and visible ranges;
// * header/footer template bodies cascaded standalone (TS
//   `cascadeTemplateContents`): a header paragraph without its own
//   writing-mode stays horizontal-tb inside the vertical slot.
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/cascade/builtin_attrs.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/print/cursor/line_flatten.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/page_slots.dart';
import 'package:taleweaver/src/core/print/print_editor_controller.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/writing_mode.dart';
import 'package:test/test.dart';

import 'print_cursor_parity_helpers.dart';

// Portrait A4 in points (rounded), asymmetric physical margins so every
// side's logical role is observable.
const double _sheetW = 595;
const double _sheetH = 842;
const _sheetMargins =
    PrintPageMargins(top: 72, right: 36, bottom: 60, left: 54);
const double _gap = 20;

PrintLayoutConfig _a4(WritingMode wm) => PrintLayoutConfig.forSheet(
    sheetWidth: _sheetW,
    sheetHeight: _sheetH,
    sheetMargins: _sheetMargins,
    writingMode: wm,
    pageGap: _gap);

const int _paraCount = 40;

/// 150 chars per paragraph (2 columns of ≤ 87 chars at 8px in a 686px
/// column) → ~3 vertical pages.
String _text(int i) => List.filled(30, 'w${i % 10}xyz').join(' ');

State _doc(String wm) => buildDoc([
      B('doc', 'document', attrs: {'writingMode': wm}),
      for (var i = 0; i < _paraCount; i++)
        B('p$i', 'paragraph', parent: 'doc', inline: txt(_text(i))),
    ]);

List<PageBox> _vtPages(State s, PrintLayoutConfig cfg) {
  final vt = virtualTree(s, config: cfg);
  return [for (var i = 0; i < vt.pageCount; i++) vt.getPage(i)];
}

List<AbsoluteLineBox> _bodyLines(PageBox page) => [
      for (final l in getLineIndex(page).all)
        if (l.ownerBlockId.value.startsWith('p')) l,
    ];

AttrRegistry _attrs() {
  final reg = AttrRegistry();
  registerBuiltinAttrs(reg);
  return reg;
}

void main() {
  group('PrintLayoutConfig.forSheet (physical sheet → logical TS PageConfig)',
      () {
    test('horizontal-tb is the identity', () {
      final c = _a4(WritingMode.horizontalTb);
      expect(c.pageSize.inlineSize, _sheetW);
      expect(c.pageSize.blockSize, _sheetH);
      expect(c.margins.top, 72);
      expect(c.margins.right, 36);
      expect(c.margins.bottom, 60);
      expect(c.margins.left, 54);
      expect(c.physicalWidthIn(WritingMode.horizontalTb), _sheetW);
      expect(c.physicalHeightIn(WritingMode.horizontalTb), _sheetH);
    });

    test('vertical-rl: inline = sheet height, block-start = RIGHT margin', () {
      final c = _a4(WritingMode.verticalRl);
      expect(c.pageSize.inlineSize, _sheetH);
      expect(c.pageSize.blockSize, _sheetW);
      expect(c.margins.top, 36, reason: 'block-start = physical right');
      expect(c.margins.bottom, 54, reason: 'block-end = physical left');
      expect(c.margins.left, 72, reason: 'inline-start = physical top');
      expect(c.margins.right, 60, reason: 'inline-end = physical bottom');
      // The column length is the sheet height minus top/bottom margins.
      expect(c.contentWidth, _sheetH - 72 - 60);
      expect(c.contentHeight, _sheetW - 36 - 54);
      // Laid out vertically the page is the physical sheet again.
      expect(c.physicalWidthIn(WritingMode.verticalRl), _sheetW);
      expect(c.physicalHeightIn(WritingMode.verticalRl), _sheetH);
    });

    test('vertical-lr: block-start = LEFT margin', () {
      final c = _a4(WritingMode.verticalLr);
      expect(c.margins.top, 54);
      expect(c.margins.bottom, 36);
      expect(c.margins.left, 72);
      expect(c.margins.right, 60);
    });
  });

  group('vertical-rl A4 document through LayoutDriver', () {
    final s = _doc('vertical-rl');
    final cfg = _a4(WritingMode.verticalRl);
    final pages = driverFor(cfg).layout(s);

    test('paginates into several physical portrait-A4 pages', () {
      expect(pages.length, greaterThanOrEqualTo(3));
      for (final p in pages) {
        expect(p.writingMode, WritingMode.verticalRl);
        expect(p.width, _sheetW);
        expect(p.height, _sheetH);
        // Logical sizes are the TS PageConfig.
        expect(p.inlineSize, _sheetH);
        expect(p.blockSize, _sheetW);
      }
    });

    test('page FRAMES progress along physical X (TS logicalToPhysical)', () {
      for (var i = 0; i < pages.length; i++) {
        expect(pages[i].blockOffset, i * (_sheetW + _gap));
        expect(pages[i].x, pages[i].blockOffset);
        expect(pages[i].y, 0);
      }
    });

    test(
        'columns run top → bottom from the top margin and progress right → '
        'left from the right margin', () {
      for (final page in pages) {
        final lines = _bodyLines(page);
        expect(lines, isNotEmpty);
        // First column hugs the block-start (right) margin.
        expect(lines.first.absoluteX, _sheetW - 36 - 16);
        for (var i = 0; i < lines.length; i++) {
          final l = lines[i];
          expect(l.line.width, 16, reason: 'column thickness = line height');
          expect(l.absoluteY, 72, reason: 'inline-start = top margin');
          expect(l.line.height, lessThanOrEqualTo(_sheetH - 72 - 60));
          expect(l.absoluteX, greaterThanOrEqualTo(54));
          if (i > 0) expect(l.absoluteX, lessThan(lines[i - 1].absoluteX));
        }
      }
      // Long columns: an 87-char column (686px / 8px) fits on one line.
      final longest = _bodyLines(pages.first)
          .map((l) => l.line.height)
          .reduce((a, b) => a > b ? a : b);
      expect(longest, greaterThan(_sheetW),
          reason: 'columns are as long as the A4 sheet is tall');
    });
  });

  group('vertical-rl A4 document through VirtualLayoutTree', () {
    final s = _doc('vertical-rl');
    final cfg = _a4(WritingMode.verticalRl);
    final driverPages = driverFor(cfg).layout(s);
    final vt = virtualTree(s, config: cfg);
    final pages = [for (var i = 0; i < vt.pageCount; i++) vt.getPage(i)];

    test('same page count, frames and line geometry as the LayoutDriver', () {
      expect(pages.length, driverPages.length);
      for (var i = 0; i < pages.length; i++) {
        final a = pages[i];
        final b = driverPages[i];
        expect([a.x, a.y, a.width, a.height], [b.x, b.y, b.width, b.height]);
        final la = _bodyLines(a);
        final lb = _bodyLines(b);
        expect(la.length, lb.length);
        for (var j = 0; j < la.length; j++) {
          expect(la[j].ownerBlockId, lb[j].ownerBlockId);
          expect(la[j].absoluteX, lb[j].absoluteX);
          expect(la[j].absoluteY, lb[j].absoluteY);
          expect(la[j].line.height, lb[j].line.height);
        }
      }
    });

    test('plan block offsets / pageIndexAtBlockOffset (TS PagePlan)', () {
      for (var i = 0; i < vt.pageCount; i++) {
        expect(vt.pageBlockOffsetOf(i), i * (_sheetW + _gap));
        expect(vt.pageIndexAtBlockOffset(vt.pageBlockOffsetOf(i) + 1), i);
      }
      expect(vt.pageIndexAtBlockOffset(-5), 0);
      expect(vt.pageIndexAtBlockOffset(1e9), vt.pageCount - 1);
      expect(vt.totalBlockSize,
          vt.pageCount * _sheetW + (vt.pageCount - 1) * _gap);
    });

    test('page slots: physical sheets stacked top-to-bottom, unmaterialized',
        () {
      final fresh = virtualTree(s, config: cfg);
      final slots = fresh.pageSlots;
      expect(fresh.materializedPageCount, 0);
      expect(slots.length, fresh.pageCount);
      for (var i = 0; i < slots.length; i++) {
        expect(
            slots[i],
            PageSlotGeometry(
                width: _sheetW,
                height: _sheetH,
                gap: _gap,
                top: i * (_sheetH + _gap)));
      }
    });
  });

  group('horizontal-tb slots are exactly TS (width = inline, top = offset)',
      () {
    test('virtual tree + controller', () {
      final s = _doc('horizontal-tb');
      final cfg = _a4(WritingMode.horizontalTb);
      final vt = virtualTree(s, config: cfg);
      for (var i = 0; i < vt.pageCount; i++) {
        final slot = vt.pageSlots[i];
        expect(slot.width, cfg.pageSize.inlineSize);
        expect(slot.height, cfg.pageSize.blockSize);
        expect(slot.top, vt.pageBlockOffsetOf(i));
        expect(slot.top, vt.getPage(i).y);
      }
    });
  });

  group('header template body in a vertical-rl section', () {
    const headerText = 'header';
    State doc(
            {Map<String, Object?> bodyAttrs = const {},
            Map<String, Object?> paraAttrs = const {}}) =>
        buildDoc([
          B('doc', 'document', attrs: {'writingMode': 'vertical-rl'}),
          B('s', 'section', parent: 'doc', attrs: {'headerBlockId': 'h'}),
          for (var i = 0; i < 3; i++)
            B('p$i', 'paragraph', parent: 's', inline: txt(_text(i))),
        ], templateContents: [
          B('h', 'template-body', attrs: bodyAttrs),
          B('hp', 'paragraph',
              parent: 'h', attrs: paraAttrs, inline: txt(headerText)),
        ]);

    test(
        'a header paragraph WITHOUT writingMode stays horizontal-tb (TS '
        'cascades template bodies standalone); the slot root takes the page '
        'mode and sits at the block-start (right) edge', () {
      final page = _vtPages(doc(), _a4(WritingMode.verticalRl)).first;
      final slot = page.headerSlot!;
      expect(slot.writingMode, WritingMode.verticalRl);
      expect(slot.x + slot.width, _sheetW, reason: 'block-start = right edge');
      final line = getLineIndex(page).linesOf(bid('hp')).single;
      expect(line.line.writingMode, WritingMode.horizontalTb);
      // The line spans the slot's band; its runs measure the text.
      final runs = line.line.children.whereType<TextRunBox>();
      expect(runs.fold(0.0, (w, r) => w + r.width), headerText.length * 8);
      expect(line.line.height, 16);
    });

    test('a header declaring vertical-rl lays out vertically', () {
      final page = _vtPages(
              doc(
                  bodyAttrs: {'writingMode': 'vertical-rl'},
                  paraAttrs: {'writingMode': 'vertical-rl'}),
              _a4(WritingMode.verticalRl))
          .first;
      final line = getLineIndex(page).linesOf(bid('hp')).single;
      expect(line.line.writingMode, WritingMode.verticalRl);
      expect(line.line.width, 16);
      final runs = line.line.children.whereType<TextRunBox>();
      expect(runs.fold(0.0, (w, r) => w + r.height), headerText.length * 8);
      expect(line.absoluteX, _sheetW - 16, reason: 'right edge, block 0');
      expect(line.absoluteY, 72, reason: 'inline-start margin');
    });
  });

  group('PrintEditorController page placement (vertical-rl)', () {
    late Editor editor;
    late PrintEditorController controller;

    setUp(() {
      editor = createEditor(EditorConfig(attrRegistry: _attrs()),
          document: _doc('vertical-rl'));
      controller = PrintEditorController(
          editor: editor, layoutDriver: driverFor(_a4(WritingMode.verticalRl)));
    });
    tearDown(() => controller.dispose());

    test('slots: one physical sheet per page, stacked vertically', () {
      final slots = controller.pageSlots;
      expect(slots.length, controller.pages.length);
      expect(slots.length, greaterThanOrEqualTo(3));
      for (var i = 0; i < slots.length; i++) {
        expect(slots[i].width, controller.pages[i].width);
        expect(slots[i].height, controller.pages[i].height);
        expect(slots[i].top, i * (_sheetH + _gap));
        expect(controller.pageSlotTop(i), slots[i].top);
      }
      expect(controller.pageSlotsExtent,
          slots.length * _sheetH + (slots.length - 1) * _gap);
      expect(identical(controller.pageSlots, slots), isTrue,
          reason: 'cached per layout');
    });

    test('pointer → page: by slot top, page-local y clamped', () {
      final top1 = controller.pageSlotTop(1);
      expect(controller.pagePointAt(100, top1 + 30), PagePoint(1, 100, 30));
      // In the gap below page 0 → page 0, clamped to its height.
      expect(controller.pagePointAt(5, _sheetH + _gap / 2),
          const PagePoint(0, 5, _sheetH));
      expect(controller.pagePointAt(5, -10), const PagePoint(0, 5, 0));
    });

    test(
        'pointer hit-test on page 1 resolves the column under the pointer '
        'and round-trips through the caret rect', () {
      final page1 = controller.pages[1];
      final first = _bodyLines(page1).first;
      // Inside the first (rightmost) column of page 1, 3 chars down.
      final x = first.absoluteX + 8;
      final y = controller.pageSlotTop(1) + first.absoluteY + 3 * 8 + 2;
      final hit = controller.positionAtPoint(x, y)!;
      expect(hit.position.blockId, first.ownerBlockId);
      expect(hit.position.offset, first.inlineOffsetStart + 3);

      final caret = controller.caretVisualRect(hit.position)!;
      expect(caret.pageIndex, 1);
      // A vertical caret is a horizontal bar across the column.
      expect(caret.height, 0);
      expect(caret.width, 16);
      expect(caret.x, first.absoluteX);
      expect(caret.y, controller.pageSlotTop(1) + first.absoluteY + 3 * 8);
    });

    test('widgets on a vertical page land at the physical caret', () {
      final first = _bodyLines(controller.pages[1]).first;
      final at = Position(
          blockId: first.ownerBlockId, offset: first.inlineOffsetStart + 3);
      controller.setDecorations([WidgetDecoration(id: 'w', at: at, text: 'W')]);
      final placed =
          controller.placeWidgets(slotTop: controller.pageSlotTop).single;
      expect(placed.key, 'w\u00001');
      final caret = controller.caretVisualRect(at)!;
      expect(placed.placement.left, caret.x);
      expect(placed.placement.top, caret.y);
    });

    test('scroll-to-caret and visible page range', () {
      final page2 = controller.pages[2];
      final first = _bodyLines(page2).first;
      // Two characters into the column: unambiguous (a line-start offset is
      // also the previous page's soft-wrap end).
      final at = Position(
          blockId: first.ownerBlockId, offset: first.inlineOffsetStart + 2);
      editor.dispatch(SetSelectionAction(createSpan(at, at)));
      final caret = controller.caretVisualRect()!;
      expect(caret.pageIndex, 2);
      final target =
          controller.scrollTopForCaret(scrollTop: 0, viewportHeight: 600)!;
      expect(target, caret.y + 64 - 600);
      // Once scrolled there the caret is visible: no further scroll.
      expect(
          controller.scrollTopForCaret(scrollTop: target, viewportHeight: 600),
          isNull);
      // The caret sits near the top of page 2: the band also shows the
      // bottom of page 1.
      expect(controller.visiblePageRange(target, target + 600),
          (first: 1, last: 2));
      expect(
          controller.visiblePageRange(
              controller.pageSlotTop(2) + 1, controller.pageSlotTop(2) + 600),
          (first: 2, last: 2));
      expect(controller.visiblePageRange(_sheetH - 10, _sheetH + _gap + 10),
          (first: 0, last: 1));
      expect(
          controller.visiblePageRange(_sheetH + 1, _sheetH + _gap - 1), isNull,
          reason: 'band entirely inside the gap');
    });
  });
}
