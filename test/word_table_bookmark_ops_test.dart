// Core model tests for the Word INSERT / TABLE / FILE features: table cell
// formatting (shading, borders, vertical alignment, gallery styles, widths,
// row height, AutoFit), table structure commands (sort, text ↔ table),
// paragraph moves, named bookmarks and bookmark cross-references, document
// properties, and their DOCX round trip and rendering.
import 'dart:convert';
import 'dart:io' show zlib;

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/digital/word_pdf_export.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/state/page_config.dart';
import 'package:taleweaver/src/core/components/table_cell.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/document_properties.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/ops/bookmark_ops.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart';
import 'package:taleweaver/src/core/state/ops/insert_tab.dart';
import 'package:taleweaver/src/core/state/ops/table_formatting.dart';
import 'package:taleweaver/src/core/state/serialize/docx_serializer.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/styles/style.dart';
import 'package:test/test.dart';

import 'docx_test_support.dart';
import 'support/editor_actions_helpers.dart';

N _cell(String text, {Map<String, dynamic> attrs = const {}}) =>
    box('table-cell', [t(text)], attrs: attrs);

N _row(List<String> texts) =>
    box('table-row', [for (final text in texts) _cell(text)]);

State _tableDoc(List<List<String>> rows, {Map<String, dynamic>? attrs}) =>
    build(box('document', [
      t('Antes'),
      box('table', [for (final r in rows) _row(r)],
          attrs: attrs ??
              {
                'columnWidths': [
                  for (final _ in rows.first) 1 / rows.first.length
                ]
              }),
      t('Depois'),
    ]));

Block _table(State state) => _children(state, getBlock(state, state.rootId)!)
    .firstWhere((b) => b.type == 'table');

List<Block> _children(State state, Block parent) {
  final out = <Block>[];
  var id = parent.firstChildId;
  while (id != null) {
    final block = getBlock(state, id)!;
    out.add(block);
    id = block.nextSiblingId;
  }
  return out;
}

String _text(State state, Block block) => blockPlainText(state, block);

List<String> _rowTexts(State state) => [
      for (final row in _children(state, _table(state)))
        _children(state, row).map((c) => _text(state, c)).join('|'),
    ];

void main() {
  group('cell formatting', () {
    test('shading, vertical alignment and clearing', () {
      final state = _tableDoc([
        ['a', 'b'],
        ['c', 'd'],
      ]);
      final grid = tableGridOf(state, _table(state).id)!;
      expect(grid.columns, 2);
      final first = grid.cells.first.cell.id;
      var next = setCellShading(state, [first], '#FFCC00').state;
      expect(getBlock(next, first)!.attrs['shading'], '#ffcc00');
      next = setCellVerticalAlign(next, [first], 'middle').state;
      expect(getBlock(next, first)!.attrs['verticalAlign'], 'middle');
      final cleared = setCellShading(next, [first], null).state;
      expect(getBlock(cleared, first)!.attrs.containsKey('shading'), isFalse);
      // Invalid colors clear rather than store junk; a no-op keeps the state.
      final same = setCellVerticalAlign(cleared, [first], 'middle');
      expect(identical(same.state, cleared), isTrue);
    });

    test('border presets distinguish outer and inner edges', () {
      final state = _tableDoc([
        ['a', 'b'],
        ['c', 'd'],
      ]);
      final tableId = _table(state).id;
      final outside = setTableBorders(state, tableId, TableBorderPreset.outside,
              width: 1.5, color: '#ff0000')
          .state;
      final grid = tableGridOf(outside, tableId)!;
      final topLeft = cellBordersOf(grid.cells[0].cell.attrs);
      expect(topLeft['top']!['color'], '#ff0000');
      expect(topLeft['top']!['width'], 1.5);
      expect(topLeft['left']!['style'], 'solid');
      expect(topLeft.containsKey('right'), isFalse,
          reason: 'inner edge untouched by Bordas externas');
      final none =
          setTableBorders(outside, tableId, TableBorderPreset.none).state;
      for (final slot in tableGridOf(none, tableId)!.cells) {
        for (final side in borderSides) {
          expect(cellBordersOf(slot.cell.attrs)[side]!['style'], 'none');
        }
      }
      final inside =
          setTableBorders(none, tableId, TableBorderPreset.inside).state;
      final bottomRight =
          cellBordersOf(tableGridOf(inside, tableId)!.cells.last.cell.attrs);
      expect(bottomRight['top']!['style'], 'solid');
      expect(bottomRight['bottom']!['style'], 'none');
    });

    test('gallery style shades the header, bands rows and bolds the header',
        () {
      final state = _tableDoc([
        ['Nome', 'Idade'],
        ['Ana', '30'],
        ['Bia', '25'],
        ['Caio', '40'],
      ]);
      final tableId = _table(state).id;
      final styled = applyTableStyle(
              state, tableId, tableStylePresetById('banded-header')!)
          .state;
      expect(getBlock(styled, tableId)!.attrs['tableStyle'], 'banded-header');
      final grid = tableGridOf(styled, tableId)!;
      expect(grid.cells[0].cell.attrs['shading'], '#bdd6ee');
      expect(grid.cells[2].cell.attrs['shading'], '#deeaf6');
      expect(grid.cells[4].cell.attrs['shading'], isNull);
      final headerLeaf =
          getBlock(styled, grid.cells[0].cell.firstChildId!)!.inlineContent!;
      expect((headerLeaf.items.single as TextItem).attrs['bold'], isTrue);
      final cleared = clearTableStyle(styled, tableId).state;
      expect(tableGridOf(cleared, tableId)!.cells[0].cell.attrs['shading'],
          isNull);
    });

    test('widths, row height and AutoFit', () {
      final state = _tableDoc([
        ['a', 'b', 'c'],
        ['d', 'e', 'f'],
      ]);
      final tableId = _table(state).id;
      final wide = setTableColumnWidth(state, tableId, 0, .5).state;
      final widths =
          (getBlock(wide, tableId)!.attrs['columnWidths'] as List).cast<num>();
      expect(widths.first, closeTo(.5, 1e-3));
      expect(widths.fold<num>(0, (a, b) => a + b), closeTo(1, 1e-3));
      expect(tableGridOf(wide, tableId)!.cells.first.cell.attrs['cellWidth'],
          closeTo(50, .01));
      final even = distributeTableColumns(wide, tableId).state;
      expect(
          (getBlock(even, tableId)!.attrs['columnWidths'] as List)
              .cast<num>()
              .every((w) => (w - 1 / 3).abs() < 1e-3),
          isTrue);
      final rows = _children(even, _table(even)).map((r) => r.id).toList();
      final tall = setTableRowHeight(even, rows, 28).state;
      expect(getBlock(tall, rows.first)!.attrs['rowHeight'], 28);
      final fit = setTableAutofit(tall, tableId, 'content').state;
      expect(getBlock(fit, tableId)!.attrs['autofit'], 'content');
      expect(tableGridOf(fit, tableId)!.cells.first.cell.attrs['cellWidth'],
          isNull);
    });

    test('the cell component renders shading, borders and vAlign', () {
      final style = tableCellStyleFor({
        'shading': '#00ff00',
        'verticalAlign': 'bottom',
        'borders': {
          'top': {'width': 1.5, 'color': '#123456', 'style': 'solid'},
          'left': {'width': 0, 'color': '#000000', 'style': 'none'},
        },
      });
      expect(style.backgroundColor, '#00ff00');
      expect(style.verticalAlign, VerticalAlign.bottom);
      expect(style.borderBlockStartColor, '#123456');
      expect(style.borderBlockStartWidth, 2);
      expect(style.borderInlineStartStyle, BorderStyle.none);
      // Missing sides keep the default light grid.
      expect(style.borderInlineEndColor, '#dadce0');
      expect(createDefaultComponentRegistry().get('table-cell'), isNotNull);
    });
  });

  group('table structure', () {
    test('sorts body rows, keeping the header in place', () {
      final state = _tableDoc([
        ['Nome', 'Valor'],
        ['Carla', '10'],
        ['Álvaro', '2'],
        ['bruno', '33'],
      ]);
      final tableId = _table(state).id;
      final byName =
          sortTableRows(state, tableId, column: 0, hasHeader: true).state;
      expect(_rowTexts(byName),
          ['Nome|Valor', 'Álvaro|2', 'bruno|33', 'Carla|10']);
      final byValue = sortTableRows(state, tableId,
              column: 1,
              hasHeader: true,
              type: TableSortType.number,
              descending: true)
          .state;
      expect(_rowTexts(byValue),
          ['Nome|Valor', 'bruno|33', 'Carla|10', 'Álvaro|2']);
    });

    test('table → text → table round trip keeps the cells', () {
      final state = _tableDoc([
        ['a', 'b'],
        ['c', 'd'],
      ]);
      final tableId = _table(state).id;
      final text = convertTableToText(
          state, tableId, TableTextSeparator.tab, createTestAllocator('t2t'))!;
      final root = getBlock(text.result.state, text.result.state.rootId)!;
      final paragraphs = _children(text.result.state, root);
      expect(paragraphs.map((b) => b.type), everyElement('paragraph'));
      expect(paragraphs, hasLength(4));
      final line = paragraphs[1].inlineContent!.items;
      expect(line.whereType<EmbedItem>().single.embedType, tabEmbedType);
      final back = convertTextToTable(
          text.result.state,
          [paragraphs[1].id, paragraphs[2].id],
          TableTextSeparator.tab,
          createTestAllocator('t2t-back'))!;
      expect(_rowTexts(back.result.state), ['a|b', 'c|d']);
      final kids = _children(back.result.state,
          getBlock(back.result.state, back.result.state.rootId)!);
      expect(kids.map((b) => b.type), ['paragraph', 'table', 'paragraph']);
    });

    test('semicolon-separated text pads ragged rows', () {
      final state = build(box('document', [t('x;y;z'), t('1;2')]));
      final root = getBlock(state, state.rootId)!;
      final ids = _children(state, root).map((b) => b.id).toList();
      final converted = convertTextToTable(state, ids,
          TableTextSeparator.semicolon, createTestAllocator('semi'))!;
      expect(_rowTexts(converted.result.state), ['x|y|z', '1|2|']);
      // A trailing paragraph always follows a table (invariant I).
      final kids = _children(converted.result.state,
          getBlock(converted.result.state, converted.result.state.rootId)!);
      expect(kids.last.type, 'paragraph');
    });

    test('moves a paragraph up and down among its siblings', () {
      final state = build(box('document', [t('1'), t('2'), t('3')]));
      final root = getBlock(state, state.rootId)!;
      final ids = _children(state, root).map((b) => b.id).toList();
      final up = moveBlockAmongSiblings(state, ids[2], -1).state;
      expect(
          _children(up, getBlock(up, up.rootId)!)
              .map((b) => _text(up, b))
              .toList(),
          ['1', '3', '2']);
      final edge = moveBlockAmongSiblings(state, ids[0], -1);
      expect(identical(edge.state, state), isTrue);
    });
  });

  group('bookmarks and cross-references', () {
    test('insert, list, move and delete a named bookmark', () {
      final state = build(box('document', [t('Introdução'), t('Corpo')]));
      final ids =
          _children(state, getBlock(state, state.rootId)!).map((b) => b.id);
      final first = ids.first;
      expect(isValidBookmarkName('Inicio_1'), isTrue);
      expect(isValidBookmarkName('1x'), isFalse);
      expect(isValidBookmarkName('com espaço'), isFalse);
      final marked = insertBookmark(
              state,
              Span(
                  anchor: Position(blockId: first, offset: 0),
                  focus: Position(blockId: first, offset: 5)),
              'Intro')
          .state;
      final listed = listBookmarks(marked);
      expect(listed.single.name, 'Intro');
      expect(listed.single.preview, 'Intro');
      // Re-adding the same name moves it.
      final moved = insertBookmark(
              marked,
              Span(
                  anchor: Position(blockId: ids.last, offset: 0),
                  focus: Position(blockId: ids.last, offset: 5)),
              'Intro')
          .state;
      expect(collectBookmarks(moved)['Intro']!.start.blockId, ids.last);
      expect(listBookmarks(moved), hasLength(1));
      final gone = deleteBookmark(moved, 'Intro').state;
      expect(listBookmarks(gone), isEmpty);
    });

    test('bookmark cross-reference resolves through the bookmark id', () {
      final state = build(box('document', [t('Capítulo'), t('Veja ')]));
      final ids = _children(state, getBlock(state, state.rootId)!)
          .map((b) => b.id)
          .toList();
      final marked = insertBookmark(
              state,
              Span(
                  anchor: Position(blockId: ids[0], offset: 0),
                  focus: Position(blockId: ids[0], offset: 8)),
              'Cap')
          .state;
      final referenced = insertBookmarkCrossReference(
              marked, Position(blockId: ids[1], offset: 5), 'Cap', 'text')
          .state;
      final embed = getBlock(referenced, ids[1])!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .single;
      expect(embed.embedType, crossReferenceEmbedType);
      expect(embed.properties['bookmarkId'], 'Cap');
      // DOCX keeps the user-visible name.
      final xml = String.fromCharCodes(
          readZip(encodeDocx(referenced))['word/document.xml']!);
      expect(xml, contains('w:name="Cap"'));
    });
  });

  group('document properties', () {
    test('stored on the root and round-tripped through docProps/core.xml', () {
      final state = build(box('document', [t('Texto')]));
      const props = DocumentProperties(
          title: 'Relatório <anual>',
          author: 'Maria',
          subject: 'Finanças',
          keywords: 'orçamento; 2026');
      final next = setDocumentProperties(state, props).state;
      expect(documentPropertiesOf(next), props);
      final bytes = encodeDocx(next);
      expect(validateDocxPackage(bytes), isEmpty);
      final parts = readZip(bytes);
      final core = String.fromCharCodes(parts['docProps/core.xml']!);
      expect(core, contains('Relat'));
      expect(String.fromCharCodes(parts['_rels/.rels']!),
          contains('docProps/core.xml'));
      final back = decodeDocx(bytes);
      expect(documentPropertiesOf(back), props);
      // Empty properties do not invent a root attribute on import.
      final plain = decodeDocx(encodeDocx(state));
      expect(documentPropertiesOf(plain).isEmpty, isTrue);
    });
  });

  group('DOCX table formatting', () {
    test('shading, borders, vAlign and row height round trip', () {
      var state = _tableDoc([
        ['a', 'b'],
        ['c', 'd'],
      ]);
      final tableId = _table(state).id;
      final grid = tableGridOf(state, tableId)!;
      final first = grid.cells.first.cell.id;
      state = setCellShading(state, [first], '#ffcc00').state;
      state = setCellVerticalAlign(state, [first], 'bottom').state;
      state = setTableBorders(state, tableId, TableBorderPreset.all,
              width: 1, color: '#336699')
          .state;
      final rowId = _children(state, _table(state)).first.id;
      state = setTableRowHeight(state, [rowId], 30).state;
      final result = encodeDocxWithReport(state);
      expect(result.warnings, isEmpty);
      final xml =
          String.fromCharCodes(readZip(result.bytes)['word/document.xml']!);
      expect(xml, contains('w:fill="FFCC00"'));
      expect(xml, contains('<w:vAlign w:val="bottom"/>'));
      expect(xml, contains('w:color="336699"'));
      expect(xml, contains('<w:trHeight w:val="600" w:hRule="atLeast"/>'));
      final back = decodeDocxWithReport(result.bytes);
      expect(back.report.warnings.where((w) => w.contains('Sombreamento')),
          isEmpty);
      final backGrid = tableGridOf(back.state, _table(back.state).id)!;
      final cell = backGrid.cells.first.cell.attrs;
      expect(cell['shading'], '#ffcc00');
      expect(cell['verticalAlign'], 'bottom');
      expect(cellBordersOf(cell)['top']!['color'], '#336699');
      expect(cellBordersOf(cell)['top']!['width'], 1);
      expect(_children(back.state, _table(back.state)).first.attrs['rowHeight'],
          30);
    });
  });

  group('ApplyOperationAction', () {
    test('is one undoable command and a no-op keeps the state', () {
      final editor = newEditor();
      editor.dispatch(const InsertTextAction('a'));
      editor.dispatch(const InsertTableAction(2, 2));
      final before = editor.document;
      final tableId = _table(before).id;
      editor.dispatch(ApplyOperationAction((s) => setCellShading(
          s, [tableGridOf(s, tableId)!.cells.first.cell.id], '#abcdef')));
      expect(
          tableGridOf(editor.document, tableId)!
              .cells
              .first
              .cell
              .attrs['shading'],
          '#abcdef');
      final changed = editor.document;
      editor.dispatch(ApplyOperationAction(
          (s) => OperationResult(state: s, dirtyIds: const {})));
      expect(identical(editor.document, changed), isTrue);
      editor.dispatch(const UndoAction());
      expect(
          tableGridOf(editor.document, tableId)!
              .cells
              .first
              .cell
              .attrs['shading'],
          isNull);
    });
  });

  test('PDF export lays out a formatted table with the print engine', () {
    final editor = newEditor();
    editor.dispatch(const InsertTableAction(2, 2));
    final tableId = _table(editor.document).id;
    var state = applyTableStyle(
            editor.document, tableId, tableStylePresetById('banded-header')!)
        .state;
    state = setDocumentProperties(
            state, const DocumentProperties(title: 'Relatório', author: 'Eu'))
        .state;
    final bytes = exportWordDocumentPdf(state,
        page: const PageConfig(), shaper: createMockShaper(6, 14));
    final text = latin1.decode(bytes, allowInvalid: true);
    expect(text, startsWith('%PDF-'));
    expect(text, contains('/Type /Page'));
    expect(text, contains('/Type /Pages /Count 1'));
    // Banded-header shading and borders are painted in the page content.
    final match = RegExp(r'/Length (\d+) /Filter /FlateDecode >>\nstream\n')
        .firstMatch(text)!;
    final length = int.parse(match.group(1)!);
    final content = latin1
        .decode(zlib.decode(bytes.sublist(match.end, match.end + length)));
    expect(content, contains(' re'));
    expect(content, contains(' rg'));
  });
}
