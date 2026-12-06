// Word page/section features end to end on the model + print layout:
// header/footer variants (first page, even/odd, link to previous), page
// numbering per section, section break types, column breaks, unequal
// columns, endnotes, line numbering, watermark and page color.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/page_layout_actions.dart';
import 'package:taleweaver/src/core/footnotes/endnotes.dart';
import 'package:taleweaver/src/core/footnotes/collect_anchors.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/page_features.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/print/layout/column_fit.dart';
import 'package:taleweaver/src/core/print/layout/section_column_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/section_layout.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'print_cursor_parity_helpers.dart' show driverFor;
import 'support/editor_actions_helpers.dart';

const _small = PrintLayoutConfig(
  pageSize: PrintPageSize(300, 160),
  margins: PrintPageMargins(top: 30, right: 20, bottom: 30, left: 20),
  pageGap: 10,
);

VirtualLayoutTree _tree(State state, [PrintLayoutConfig cfg = _small]) =>
    VirtualLayoutTree(state: state, driver: driverFor(cfg));

Editor _paragraphs(int count, {String prefix = 'linha'}) {
  final editor = newEditor();
  editor.dispatch(PasteAction(
      text: [for (var i = 0; i < count; i++) '$prefix $i'].join('\n')));
  return editor;
}

/// Every text of [box] (runs and markers), depth first.
List<String> _texts(LayoutBox? box) {
  final out = <String>[];
  void visit(LayoutBox b) {
    if (b is TextRunBox) out.add(b.text);
    if (b is MarkerBox) out.add(b.text);
    if (b is BlockBox) b.children.forEach(visit);
    if (b is LineBox) b.children.forEach(visit);
    if (b is MultiColumnBox) b.columns.forEach(visit);
  }

  if (box != null) visit(box);
  return out;
}

String _slotText(BlockBox? slot) => _texts(slot).join();

void _type(Editor editor, String text) =>
    editor.dispatch(InsertTextAction(text));

void main() {
  group('section layout model', () {
    test('template variants inherit from the previous section (linked)', () {
      final editor = _paragraphs(4);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[2], 0)));
      editor.dispatch(const SectionBreakAction());
      editor.dispatch(SetSelectionAction(caret(ids[0], 0)));
      editor.dispatch(const EditHeaderFooterAction('header'));
      _type(editor, 'Cabeçalho A');
      final layouts = resolveSectionLayouts(editor.document);
      expect(layouts, hasLength(2));
      final first = layouts[0].template('header', templateVariantDefault);
      expect(first, isNotNull);
      // The second section is linked: same body, not owned.
      expect(layouts[1].template('header', templateVariantDefault), first);
      expect(
          layouts[1].ownsTemplate('header', templateVariantDefault), isFalse);

      // Unlink: the second section gets its own copy with the same text.
      final secondOwner = sectionOwners(editor.document)[1];
      editor.dispatch(LinkHeaderFooterToPreviousAction('header',
          link: false, sectionId: secondOwner.value));
      final after = resolveSectionLayouts(editor.document);
      final own = after[1].template('header', templateVariantDefault)!;
      expect(own, isNot(first));
      expect(after[1].ownsTemplate('header', templateVariantDefault), isTrue);
      final copy = getTemplateContent(editor.document, own)!;
      final para = getTemplateContent(editor.document, copy.firstChildId!)!;
      expect(para.inlineContent!.items.whereType<TextItem>().first.text,
          'Cabeçalho A');

      // Relink.
      editor.dispatch(LinkHeaderFooterToPreviousAction('header',
          link: true, sectionId: secondOwner.value));
      expect(
          resolveSectionLayouts(editor.document)[1]
              .template('header', templateVariantDefault),
          first);
      // Undo restores the unlinked copy.
      editor.dispatch(const UndoAction());
      expect(
          resolveSectionLayouts(editor.document)[1]
              .template('header', templateVariantDefault),
          own);
    });

    test('page labels restart and format per section', () {
      const a = SectionLayout(sectionId: null);
      const b = SectionLayout(
          sectionId: null, pageNumberStart: 1, pageNumberFormat: 'lower-roman');
      const c = SectionLayout(sectionId: null);
      final labels = computePageLabels([a, b, c], [2, 3, 2]);
      expect([for (final l in labels) l.text],
          ['1', '2', 'i', 'ii', 'iii', '4', '5']);
    });

    test('variant selection: first page, even pages', () {
      final layout = SectionLayout(
        sectionId: null,
        titlePage: true,
        templates: {
          'header:default': const BlockId('d'),
          'header:first': const BlockId('f'),
          'header:even': const BlockId('e'),
        },
      );
      BlockId? at(int local, int number) => templateForPage(layout, 'header',
          evenAndOddHeaders: true, localPageIndex: local, pageNumber: number);
      expect(at(0, 1), const BlockId('f'));
      expect(at(1, 2), const BlockId('e'));
      expect(at(2, 3), const BlockId('d'));
    });

    test('normalizes section attrs', () {
      expect(
          normalizeSectionLayoutAttrs({
            'pageNumberFormat': 'upper-roman',
            'pageNumberStart': 3.0,
            'sectionBreakType': 'odd-page',
            'titlePage': false,
            'bogus': 1,
            'lineNumbering': {'mode': 'restart-page', 'countBy': 5},
          }),
          {
            'pageNumberFormat': 'upper-roman',
            'pageNumberStart': 3,
            'sectionBreakType': 'odd-page',
            'titlePage': null,
            'lineNumbering': {
              'mode': 'restart-page',
              'countBy': 5,
              'start': 1,
              'distance': 18.0
            },
          });
    });
  });

  group('print layout', () {
    test('first-page header differs and page numbers follow the section', () {
      final editor = _paragraphs(24);
      editor.dispatch(SetSelectionAction(
          caret(topLevelBlockIds(editor.document).first, 0)));
      editor.dispatch(const EditHeaderFooterAction('header'));
      _type(editor, 'Normal ');
      editor.dispatch(const SetSectionLayoutAction(
          {'titlePage': true, 'pageNumberFormat': 'upper-roman'}));
      editor.dispatch(const EditHeaderFooterAction('header',
          variant: templateVariantFirst));
      _type(editor, 'Capa');
      // A page number in the footer of every variant.
      editor.dispatch(const InsertPageNumberAtAction('bottom', align: 'right'));

      final tree = _tree(editor.document);
      expect(tree.pageCount, greaterThan(2));
      final p0 = tree.getPage(0);
      final p1 = tree.getPage(1);
      expect(_slotText(p0.headerSlot), 'Capa');
      expect(_slotText(p1.headerSlot), 'Normal ');
      expect(_slotText(p0.footerSlot), 'I');
      expect(_slotText(p1.footerSlot), 'II');
      expect(tree.pageLabels.take(3).map((l) => l.text), ['I', 'II', 'III']);
      expect(usesSectionLayout(editor.document), isTrue);
    });

    test('even/odd headers alternate', () {
      final editor = _paragraphs(30);
      editor.dispatch(SetSelectionAction(
          caret(topLevelBlockIds(editor.document).first, 0)));
      editor.dispatch(
          const SetDocumentPageOptionsAction({'evenAndOddHeaders': true}));
      editor.dispatch(const EditHeaderFooterAction('header'));
      _type(editor, 'Ímpar');
      editor.dispatch(
          const EditHeaderFooterAction('header', variant: templateVariantEven));
      _type(editor, 'Par');
      final tree = _tree(editor.document);
      expect(tree.pageCount, greaterThan(3));
      expect(_slotText(tree.getPage(0).headerSlot), 'Ímpar');
      expect(_slotText(tree.getPage(1).headerSlot), 'Par');
      expect(_slotText(tree.getPage(2).headerSlot), 'Ímpar');
    });

    test('odd-page section break inserts a blank page; restart numbering', () {
      final editor = _paragraphs(4);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[1], 0)));
      editor.dispatch(const InsertSectionBreakOfTypeAction('odd-page'));
      final layouts = resolveSectionLayouts(editor.document);
      expect(layouts, hasLength(2));
      expect(layouts[1].breakType, 'odd-page');
      final tree = _tree(editor.document);
      // Section 1 fits on page 1; page 2 is blank; section 2 starts on 3.
      expect(tree.pageCount, 3);
      expect(tree.getPage(1).children.where((c) => c is! MarkerBox), isEmpty);
      expect(tree.pageLabels.map((l) => l.number), [1, 2, 3]);

      // Restarting at 1 makes the start odd: no blank page.
      editor.dispatch(const SetSectionLayoutAction({'pageNumberStart': 1}));
      final restarted = _tree(editor.document);
      expect(restarted.pageCount, 2);
      expect(restarted.pageLabels.map((l) => l.number), [1, 1]);
    });

    test('continuous section break shares the page', () {
      final editor = _paragraphs(4);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[2], 0)));
      editor.dispatch(const InsertSectionBreakOfTypeAction('continuous'));
      const tall = PrintLayoutConfig(
          pageSize: PrintPageSize(300, 400),
          margins: PrintPageMargins(top: 30, right: 20, bottom: 30, left: 20),
          pageGap: 10);
      expect(_tree(editor.document, tall).pageCount, 1);
      editor.dispatch(
          const SetSectionLayoutAction({'sectionBreakType': 'next-page'}));
      expect(_tree(editor.document, tall).pageCount, 2);
    });

    test('continuous two-column section continues below the first', () {
      final editor = _paragraphs(6);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[1], 0)));
      editor.dispatch(const InsertSectionBreakOfTypeAction('continuous'));
      editor.dispatch(const SetSectionLayoutAction({'columnCount': 2}));
      final tree = _tree(
          editor.document,
          const PrintLayoutConfig(
              pageSize: PrintPageSize(400, 400),
              margins:
                  PrintPageMargins(top: 30, right: 20, bottom: 30, left: 20),
              pageGap: 10));
      expect(tree.pageCount, 1);
      final page = tree.getPage(0);
      expect(page.children.whereType<MultiColumnBox>(), hasLength(1));
      final mc = page.children.whereType<MultiColumnBox>().single;
      expect(mc.y, greaterThan(30));
    });

    test('column break moves to the next column', () {
      final editor = _paragraphs(3);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[1], 0)));
      editor.dispatch(const SectionBreakAction());
      editor.dispatch(const SetSectionLayoutAction({'columnCount': 2}));
      // Break inside the last paragraph ('linha 2').
      final para = getBlock(editor.document, ids[2])!;
      editor.dispatch(SetSelectionAction(caret(para.id, 3)));
      editor.dispatch(const ColumnBreakAction());
      // The caret block (the right half) starts the next column.
      final prevBefore = para.prevSiblingId;
      final focus = editor.selection.focus.blockId;
      expect(getBlock(editor.document, focus)!.attrs['breakBefore'], 'column');
      final tree = _tree(
          editor.document,
          const PrintLayoutConfig(
              pageSize: PrintPageSize(400, 400),
              margins:
                  PrintPageMargins(top: 30, right: 20, bottom: 30, left: 20),
              pageGap: 10));
      final mc = tree
          .allPages()
          .expand((p) => p.children)
          .whereType<MultiColumnBox>()
          .first;
      expect(_texts(mc.columns[0]).join(), contains('lin'));
      expect(_texts(mc.columns[0]).join(), isNot(contains('ha 2')));
      expect(_texts(mc.columns[1]).join(), contains('ha 2'));
      // Undo is one step.
      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, para.id)!.prevSiblingId, prevBefore);
      expect(getBlock(editor.document, para.id)!.attrs['breakBefore'], isNull);
    });

    test('unequal column tracks', () {
      const config = ColumnConfig(
          columnCount: 2,
          columnGap: 20,
          columnWidths: [100, 200],
          columnSpacings: [20]);
      final tracks = columnTracks(320, config);
      expect(tracks[0].size, closeTo(100, 1e-6));
      expect(tracks[1].offset, closeTo(120, 1e-6));
      expect(tracks[1].size, closeTo(200, 1e-6));
      expect(computeTrackInlineSize(320, config), closeTo(100, 1e-6));
      final fit =
          fitColumnsOnPage(boxes: const [], columnHeight: 100, columnCount: 2);
      final box = buildMultiColumnPageBox(
          fit: fit,
          contentInlineSize: 320,
          pageContentHeight: 100,
          columnConfig: config,
          key: 'k');
      expect(box.columns[1].x, closeTo(120, 1e-6));
      expect(box.columns[1].width, closeTo(200, 1e-6));
    });

    test('endnotes are numbered i, ii and laid out after the text', () {
      final editor = _paragraphs(2);
      final ids = topLevelBlockIds(editor.document);
      editor.dispatch(SetSelectionAction(caret(ids[0], 3)));
      editor.dispatch(const InsertEndnoteAction());
      _type(editor, 'Primeira nota');
      editor.dispatch(SetSelectionAction(caret(ids[1], 2)));
      editor.dispatch(const InsertEndnoteAction());
      _type(editor, 'Segunda nota');
      editor.dispatch(SetSelectionAction(caret(ids[0], 1)));
      editor.dispatch(const InsertFootnoteAction());
      _type(editor, 'Rodapé');

      expect(collectEndnoteAnchors(editor.document), hasLength(2));
      expect(collectFootnoteAnchors(editor.document), hasLength(1));
      final entries = endnoteEntries(editor.document);
      expect(entries.map((e) => e.number), ['i', 'ii']);

      final tree = _tree(
          editor.document,
          const PrintLayoutConfig(
              pageSize: PrintPageSize(400, 600),
              margins:
                  PrintPageMargins(top: 30, right: 20, bottom: 30, left: 20),
              pageGap: 10));
      final page = tree.getPage(0);
      final body = _texts(BlockBox(
              key: 'all',
              inlineOffset: 0,
              blockOffset: 0,
              inlineSize: 0,
              blockSize: 0,
              x: 0,
              y: 0,
              width: 0,
              height: 0,
              writingMode: page.writingMode,
              direction: page.direction,
              children: page.children))
          .join('|');
      expect(body, contains('Primeira nota'));
      expect(body, contains('Segunda nota'));
      expect(body, isNot(contains('Rodapé')));
      expect(_slotText(page.footnoteSlot), contains('Rodapé'));

      // Convert all endnotes to footnotes.
      editor.dispatch(const ConvertNotesAction(toEndnote: false, all: true));
      expect(collectEndnoteAnchors(editor.document), isEmpty);
      expect(collectFootnoteAnchors(editor.document), hasLength(3));
      editor.dispatch(const UndoAction());
      expect(collectEndnoteAnchors(editor.document), hasLength(2));

      // Next-note navigation from the document start.
      editor.dispatch(SetSelectionAction(caret(ids[0], 0)));
      editor.dispatch(const GoToNoteAction());
      expect(editor.selection.focus.blockId, ids[0]);
      expect(editor.selection.focus.offset, 2);
      editor.dispatch(const GoToNoteAction(kind: 'endnote'));
      expect(editor.selection.focus.offset, 5);
    });

    test('line numbers, watermark and page color decorate pages', () {
      final editor = _paragraphs(3);
      editor.dispatch(const SetSectionLayoutAction({
        'lineNumbering': {'mode': 'continuous', 'countBy': 1},
      }));
      editor.dispatch(const SetDocumentPageOptionsAction(
          {'watermarkText': 'CONFIDENCIAL', 'pageColor': '#ffeecc'}));
      final tree = _tree(
          editor.document,
          const PrintLayoutConfig(
              pageSize: PrintPageSize(400, 600),
              margins:
                  PrintPageMargins(top: 30, right: 20, bottom: 30, left: 40),
              pageGap: 10));
      final page = tree.getPage(0);
      final decorations = page.children
          .where((c) => c.key.startsWith(pageDecorationKeyPrefix))
          .toList();
      final numbers =
          decorations.whereType<MarkerBox>().map((m) => m.text).toList();
      expect(numbers, ['1', '2', '3']);
      expect(decorations.first.key, contains('color'));
      expect(_texts(decorations[1]), ['CONFIDENCIAL']);
      final numberBox = decorations.whereType<MarkerBox>().first;
      expect(numberBox.x + numberBox.width, lessThan(40));
    });
  });
}
