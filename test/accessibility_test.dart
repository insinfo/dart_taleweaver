import 'package:test/test.dart';
import 'package:taleweaver/src/core/accessibility/accessibility.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/insert_page_field.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    hide brokenCrossReferenceText;
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/set_block_type.dart';
import 'package:taleweaver/src/core/state/ops/insert_comment_markers.dart';
import 'package:taleweaver/src/core/state/ops/section_break.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/insert_template_body.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_schema.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/create_table.dart';
import 'package:taleweaver/src/core/state/ops/insert_footnote.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';

void main() {
  test('accessibility tree rejects unknown block roles explicitly', () {
    final state = createEmptyDocument();
    final root = getBlock(state, state.rootId)!;
    final paragraph = root.firstChildId!;
    updateBlockField(state.doc, paragraph, BlockFields.type, 'mystery-widget');
    expect(() => buildAccessibilityTree(state), throwsStateError);
  });

  test('accessibility tree maps document and heading semantics', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    final result = insertText(
      state,
      Position(blockId: paragraph, offset: 0),
      'Accessible',
      const {},
    );
    state = result.state;
    final tree = buildAccessibilityTree(state);
    expect(tree.role, AccessibilityRole.document);
    expect(tree.children.single.role, AccessibilityRole.paragraph);
    expect(tree.children.single.text!.single.text, 'Accessible');
    expect(tree.children.single.text!.single.sourceOffsetEnd, 10);
  });

  test('accessibility tree flattens transparent section containers', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(
      state,
      Position(blockId: paragraph, offset: 0),
      'section text',
      const {},
    ).state;
    state = applySectionBreak(
      state,
      Position(blockId: paragraph, offset: 6),
      productionAllocator,
    ).result.state;
    final tree = buildAccessibilityTree(state);
    expect(
        tree.children.where((node) => node.role == AccessibilityRole.document),
        isEmpty);
    expect(
        tree.children.where((node) => node.role == AccessibilityRole.paragraph),
        isNotEmpty);
  });

  test('accessibility tree classifies template bodies as banner/contentinfo',
      () {
    var state = createEmptyDocument();
    final root = getBlock(state, state.rootId)!;
    final header = insertTemplateBody(
      state,
      InsertTemplateBodyArgs(region: 'header', sectionBlockId: root.id),
      productionAllocator,
    );
    state = header.state;
    final footer = insertTemplateBody(
      state,
      InsertTemplateBodyArgs(region: 'footer', sectionBlockId: root.id),
      productionAllocator,
    );
    state = footer.state;
    final tree = buildAccessibilityTree(state);
    expect(
        tree.children
            .where((node) => node.sourceBlockId == header.bodyRootId)
            .single
            .role,
        AccessibilityRole.banner);
    expect(
        tree.children
            .where((node) => node.sourceBlockId == footer.bodyRootId)
            .single
            .role,
        AccessibilityRole.contentinfo);
  });

  test('accessibility tree groups contiguous list items into a list role', () {
    var state = createEmptyDocument();
    final first = getBlock(state, state.rootId)!.firstChildId!;
    state = setBlockAttrs(state, first, const {
      'listId': 'main',
      'listType': 'ordered',
    }).state;
    state = setBlockType(
      state,
      first,
      'list-item',
      createDefaultComponentRegistry(),
    ).state;
    final tree = buildAccessibilityTree(state);
    expect(tree.children.single.role, AccessibilityRole.list);
    expect(tree.children.single.listOrdered, isTrue);
    expect(
        tree.children.single.children.single.role, AccessibilityRole.listitem);
    expect(tree.children.single.children.single.listOrdinal, 1);
  });

  test('accessibility runs expose page fields as geometry-free field markers',
      () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertPageField(
      state,
      Position(blockId: paragraph, offset: 0),
      'page-number',
    ).state;
    final run = buildAccessibilityTree(state).children.single.text!.single;
    expect(run.fieldKind, 'page-number');
    expect(run.fieldKey, '${paragraph.value}/inline/0');
    expect(run.sourceOffsetStart, 0);
    expect(run.sourceOffsetEnd, 1);
  });

  test('accessibility runs expose every cross-reference mode', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertCrossReference(
      state,
      Position(blockId: paragraph, offset: 0),
      paragraph,
      'number',
    ).state;
    final run = buildAccessibilityTree(state).children.single.text!.single;
    expect(run.fieldKind, 'cross-ref-number');
    expect(run.fieldKey, startsWith('${paragraph.value}/inline/'));
    expect(run.text, brokenCrossReferenceText);
  });

  test('page cross-reference remains a geometry-free field marker', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertCrossReference(
      state,
      Position(blockId: paragraph, offset: 0),
      paragraph,
      'page',
    ).state;
    final run = buildAccessibilityTree(state).children.single.text!.single;
    expect(run.fieldKind, 'cross-ref-page');
    expect(run.text, isEmpty);
  });

  test('accessibility runs retain suggestion and comment identities', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(
      state,
      Position(blockId: paragraph, offset: 0),
      'Suggested',
      const {'insertionSuggestionId': 's-1'},
    ).state;
    state = insertCommentMarkers(
      state,
      Span(
        anchor: Position(blockId: paragraph, offset: 0),
        focus: Position(blockId: paragraph, offset: 9),
      ),
      const CommentId('c-1'),
    ).state;
    final run = buildAccessibilityTree(state).children.single.text!;
    final suggested = run.firstWhere((item) => item.text == 'Suggested');
    expect(suggested.suggestion, 'insertion');
    expect(suggested.suggestionId, 's-1');
    expect(suggested.commentId, 'c-1');
    expect(suggested.inComment, isTrue);
  });

  test('accessibility suggestion views filter invisible literal runs', () {
    var state = createEmptyDocument();
    final paragraph = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(
      state,
      Position(blockId: paragraph, offset: 0),
      'old',
      const {'deletionSuggestionId': 's-del'},
    ).state;
    state = insertText(
      state,
      Position(blockId: paragraph, offset: 3),
      'new',
      const {'insertionSuggestionId': 's-ins'},
    ).state;
    final finalRuns = buildAccessibilityTree(
      state,
      suggestionView: SuggestionView.finalView,
    ).children.single.text!;
    final originalRuns = buildAccessibilityTree(
      state,
      suggestionView: SuggestionView.originalView,
    ).children.single.text!;
    expect(finalRuns.map((run) => run.text), ['new']);
    expect(originalRuns.map((run) => run.text), ['old']);
    expect(finalRuns.single.sourceOffsetStart, 3);
    expect(originalRuns.single.sourceOffsetStart, 0);
  });

  test(
      'nested list grouping uses listDefs, listLevel, and omits bullet ordinals',
      () {
    var state = createEmptyDocument();
    final registry = createDefaultComponentRegistry();
    // A split keeps the block's id on the (empty) tail; the typed text moves
    // into the new head before it.
    final b0 = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(state, Position(blockId: b0, offset: 0), 'One', const {})
        .state;
    state = splitBlockAtPosition(
            state, Position(blockId: b0, offset: 3), productionAllocator)
        .state;
    final p1 = getBlock(state, b0)!.prevSiblingId!;
    state = insertText(state, Position(blockId: b0, offset: 0), 'Sub', const {})
        .state;
    state = splitBlockAtPosition(
            state, Position(blockId: b0, offset: 3), productionAllocator)
        .state;
    final p2 = getBlock(state, b0)!.prevSiblingId!;
    final p3 = b0;
    state =
        insertText(state, Position(blockId: p3, offset: 0), 'Bullet', const {})
            .state;

    applyOperation(state, (doc) {
      writeListDefInTx(
        doc,
        'ord',
        const ListDef(levels: [
          ListLevelConfig(style: 'decimal', start: 1, restart: 'none'),
          ListLevelConfig(style: 'lower-alpha', start: 1, restart: 'parent'),
        ]),
      );
      writeListDefInTx(
        doc,
        'bul',
        const ListDef(levels: [
          ListLevelConfig(style: 'disc', start: 1, restart: 'none'),
        ]),
      );
    });

    state = setBlockType(state, p1, 'list-item', registry).state;
    state =
        setBlockAttrs(state, p1, const {'listId': 'ord', 'listLevel': 0}).state;
    state = setBlockType(state, p2, 'list-item', registry).state;
    state =
        setBlockAttrs(state, p2, const {'listId': 'ord', 'listLevel': 1}).state;
    state = setBlockType(state, p3, 'list-item', registry).state;
    state =
        setBlockAttrs(state, p3, const {'listId': 'bul', 'listLevel': 0}).state;

    final tree = buildAccessibilityTree(state);
    expect(tree.children.length, 2);

    final orderedList = tree.children[0];
    expect(orderedList.role, AccessibilityRole.list);
    expect(orderedList.sourceBlockId, isNull);
    expect(orderedList.listOrdered, isTrue);
    expect(orderedList.children.length, 1);

    final topItem = orderedList.children.single;
    expect(topItem.role, AccessibilityRole.listitem);
    expect(topItem.level, 0);
    expect(topItem.listOrdinal, 1);
    expect(topItem.children.length, 1);

    final nestedList = topItem.children.single;
    expect(nestedList.role, AccessibilityRole.list);
    expect(nestedList.sourceBlockId, isNull);
    expect(nestedList.listOrdered, isTrue);
    expect(nestedList.children.single.level, 1);
    expect(nestedList.children.single.listOrdinal, 1);

    final bulletList = tree.children[1];
    expect(bulletList.role, AccessibilityRole.list);
    expect(bulletList.sourceBlockId, isNull);
    expect(bulletList.listOrdered, isFalse);
    expect(bulletList.children.single.listOrdinal, isNull);
  });

  test('table headerRowCount produces columnheader cells with attr fallback',
      () {
    var state = createEmptyDocument();
    final p = getBlock(state, state.rootId)!.firstChildId!;
    final plan = planCreateTable(
      state,
      Position(blockId: p, offset: 0),
      2,
      2,
      productionAllocator,
    );
    state = applyOperation(state, (doc) {
      createTableInTx(doc, plan);
    }).state;
    final tableId = plan.subtree.tableId;
    state = setBlockAttrs(state, tableId, const {'headerRowCount': 1}).state;

    final tree = buildAccessibilityTree(state);
    final table =
        tree.children.firstWhere((n) => n.role == AccessibilityRole.table);
    expect(table.children.length, 2);
    expect(
      table.children[0].children.map((c) => c.role),
      [AccessibilityRole.columnheader, AccessibilityRole.columnheader],
    );
    expect(
      table.children[1].children.map((c) => c.role),
      [AccessibilityRole.cell, AccessibilityRole.cell],
    );

    // Fallback: cell-level header attr still works when headerRowCount == 0
    state = setBlockAttrs(state, tableId, const {'headerRowCount': 0}).state;
    final secondRowFirstCell = plan.subtree.rows[1].cells[0].cellId;
    state =
        setBlockAttrs(state, secondRowFirstCell, const {'header': true}).state;
    final tree2 = buildAccessibilityTree(state);
    final table2 =
        tree2.children.firstWhere((n) => n.role == AccessibilityRole.table);
    expect(table2.children[0].children[0].role, AccessibilityRole.cell);
    expect(table2.children[1].children[0].role, AccessibilityRole.columnheader);
  });

  test('adjacent text runs with matching attrs merge into a single run', () {
    var state = createEmptyDocument();
    final p = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(
      state,
      Position(blockId: p, offset: 0),
      'Hello ',
      const {'bold': true, 'fontSize': 12},
    ).state;
    state = insertText(
      state,
      Position(blockId: p, offset: 6),
      'world',
      const {'bold': true, 'fontSize': 18},
    ).state;
    state = insertText(
      state,
      Position(blockId: p, offset: 11),
      '!',
      const {'italic': true},
    ).state;

    final runs = buildAccessibilityTree(state).children.single.text!;
    expect(runs.length, 2);
    expect(runs[0].text, 'Hello world');
    expect(runs[0].sourceOffsetStart, 0);
    expect(runs[0].sourceOffsetEnd, 11);
    expect(runs[0].emphasis, ['bold']);
    expect(runs[1].text, '!');
    expect(runs[1].sourceOffsetStart, 11);
    expect(runs[1].sourceOffsetEnd, 12);
    expect(runs[1].emphasis, ['italic']);
  });

  test('cross-tree resolveBlock builds footnote body children', () {
    var state = createEmptyDocument();
    final p = getBlock(state, state.rootId)!.firstChildId!;
    final fn = insertFootnote(
      state,
      Position(blockId: p, offset: 0),
      productionAllocator,
    );
    state = insertText(
      state,
      Position(blockId: fn.firstParagraphId, offset: 0),
      'Footnote text',
      const {},
    ).state;

    final tree = buildAccessibilityTree(state);
    final fnNode =
        tree.children.firstWhere((n) => n.sourceBlockId == fn.bodyRootId);
    expect(fnNode.role, AccessibilityRole.footnote);
    expect(fnNode.children.single.role, AccessibilityRole.paragraph);
    expect(fnNode.children.single.text!.single.text, 'Footnote text');
  });

  test('text-box and shape blocks map cleanly without throwing', () {
    var state = createEmptyDocument();
    final p2 = getBlock(state, state.rootId)!.firstChildId!;
    state = insertText(state, Position(blockId: p2, offset: 0), 'Box', const {})
        .state;
    state = splitBlockAtPosition(
            state, Position(blockId: p2, offset: 3), productionAllocator)
        .state;
    // The new head holds "Box"; the empty tail keeps the original id.
    final p1 = getBlock(state, p2)!.prevSiblingId!;

    updateBlockField(state.doc, p1, BlockFields.type, 'text-box');
    state = setBlockAttrs(state, p1, const {'label': 'Callout'}).state;
    updateBlockField(state.doc, p2, BlockFields.type, 'shape');
    state = setBlockAttrs(state, p2, const {'shapeKind': 'ellipse'}).state;

    final tree = buildAccessibilityTree(state);
    expect(tree.children[0].role, AccessibilityRole.paragraph);
    expect(tree.children[0].name, 'Callout');
    expect(tree.children[0].text!.single.text, 'Box');
    expect(tree.children[1].role, AccessibilityRole.image);
    expect(tree.children[1].name, 'ellipse');
  });
}
