// Port of `state/ops/create-table.test.ts` and `state/ops/delete-table.test.ts`.
//
// Divergences: no implicit final section (the flow is the root's children);
// the tw_doc store has no Yjs flow, so `flowShape` reads the block tree.
import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/ops/create_table.dart';
import 'package:taleweaver/src/core/state/ops/delete_table.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/state_tables_suggestions_helpers.dart';

State paraDoc(String content) => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
        id: 'p',
        type: 'paragraph',
        parentId: 'doc',
        inlineContent: inlineContent(content.isNotEmpty ? [text(content)] : []),
      ),
    ]);

State twoParaDoc() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p1'),
      buildBlock(
          id: 'p0',
          type: 'paragraph',
          parentId: 'doc',
          nextSiblingId: 'p1',
          inlineContent: inlineContent([text('first')])),
      buildBlock(
          id: 'p1',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'p0',
          inlineContent: inlineContent([text('second')])),
    ]);

Position pos(String id, int o) => Position(blockId: BlockId(id), offset: o);

void main() {
  group('buildTableSubtreePlan', () {
    test(
        'allocates a rows×cols subtree with equal columnWidths and one paragraph per cell',
        () {
      final plan = buildTableSubtreePlan(2, 3, createTestAllocator('t'));
      expect(plan.rows, hasLength(2));
      for (final row in plan.rows) {
        expect(row.cells, hasLength(3));
      }
      expect(plan.columnWidths, hasLength(3));
      expect(plan.columnWidths.reduce((a, b) => a + b), closeTo(1, 1e-10));
      expect(plan.columnWidths.every((w) => w == 1 / 3), isTrue);
      final ids = [
        plan.tableId,
        for (final row in plan.rows) ...[
          row.rowId,
          for (final c in row.cells) ...[c.cellId, c.paragraphId],
        ],
      ];
      expect(ids.toSet().length, ids.length);
    });
  });

  group('createTable', () {
    test(
        'builds a well-formed rows×cols subtree (types, widths, empty paragraphs)',
        () {
      final r =
          createTable(paraDoc(''), pos('p', 0), 2, 3, createTestAllocator('t'));
      final next = r.result.state;
      final table = getBlock(next, r.newTableId)!;
      expect(table.type, 'table');
      expect(table.attrs['columnWidths'], [1 / 3, 1 / 3, 1 / 3]);
      expect(table.inlineContent, isNull);
      final rows = childIds(next, r.newTableId);
      expect(rows, hasLength(2));
      for (final rowId in rows) {
        final row = getBlock(next, BlockId(rowId))!;
        expect(row.type, 'table-row');
        expect(row.parentId, r.newTableId);
        final cells = childIds(next, rowId);
        expect(cells, hasLength(3));
        for (final cellId in cells) {
          final cell = getBlock(next, BlockId(cellId))!;
          expect(cell.type, 'table-cell');
          expect(cell.inlineContent, isNull);
          expect(cell.firstChildId, cell.lastChildId);
          final para = getBlock(next, cell.firstChildId!)!;
          expect(para.type, 'paragraph');
          expect(para.inlineContent!.items, isEmpty);
        }
      }
      final firstCell =
          getBlock(next, getBlock(next, BlockId(rows[0]))!.firstChildId!)!;
      expect(
          r.caretInto, Position(blockId: firstCell.firstChildId!, offset: 0));
    });

    String shapeOf(State s, BlockId tableId) =>
        flowShape(s, 'doc').replaceAll('[$tableId]', '[T]');

    test('START (offset 0): the table goes BEFORE the caret\'s block', () {
      final r = createTable(
          paraDoc('hello'), pos('p', 0), 1, 1, createTestAllocator('t'));
      final next = r.result.state;
      expect(shapeOf(next, r.newTableId), '[T] p:"hello"');
      expect(getBlock(next, next.rootId)!.firstChildId, r.newTableId);
      expect(getBlock(next, const BlockId('p'))!.prevSiblingId, r.newTableId);
      assertInvariantI(next, 'storage');
    });

    test(
        'END (offset = length): head H keeps the text, then the table, then the empty tail P',
        () {
      final r = createTable(
          paraDoc('hello'), pos('p', 5), 1, 1, createTestAllocator('t'));
      final next = r.result.state;
      expect(shapeOf(next, r.newTableId),
          matches(RegExp(r'^\S+:"hello" \[T\] p:""$')));
      expect(getBlock(next, const BlockId('p'))!.prevSiblingId, r.newTableId);
      assertInvariantI(next, 'storage');
    });

    test('MID-block: head H = prefix, table, tail P = suffix', () {
      final r = createTable(
          paraDoc('hello'), pos('p', 2), 1, 1, createTestAllocator('t'));
      final next = r.result.state;
      expect(shapeOf(next, r.newTableId),
          matches(RegExp(r'^\S+:"he" \[T\] p:"llo"$')));
      final head = getBlock(next, r.newTableId)!.prevSiblingId;
      expect(head, isNotNull);
      expect(getBlock(next, next.rootId)!.firstChildId, head);
    });

    test(
        'MID-block on an interior paragraph keeps the following paragraph linked',
        () {
      final r = createTable(
          twoParaDoc(), pos('p0', 2), 1, 1, createTestAllocator('t'));
      final next = r.result.state;
      expect(shapeOf(next, r.newTableId),
          matches(RegExp(r'^\S+:"fi" \[T\] p0:"rst" p1:"second"$')));
      expect(getBlock(next, const BlockId('p1'))!.prevSiblingId, 'p0');
    });

    test(
        'empty doc (single empty paragraph): the table goes before the empty paragraph',
        () {
      final r =
          createTable(paraDoc(''), pos('p', 0), 2, 2, createTestAllocator('t'));
      expect(shapeOf(r.result.state, r.newTableId), '[T] p:""');
    });

    test(
        'throws for rows < 1 or cols < 1 (precondition; the action layer no-ops)',
        () {
      final document = paraDoc('hello');
      final msg = predicate(
          (e) => RegExp(r'at least 1|rows|cols').hasMatch(e.toString()));
      expect(
          () => createTable(
              document, pos('p', 0), 0, 3, createTestAllocator('t')),
          throwsA(msg));
      expect(
          () => createTable(
              document, pos('p', 0), 2, 0, createTestAllocator('t')),
          throwsA(msg));
    });

    test('throws when the caret block does not exist', () {
      expect(
          () => createTable(
              paraDoc('hello'), pos('nope', 0), 1, 1, createTestAllocator('t')),
          throwsA(predicate((e) => e.toString().contains('not found'))));
    });

    test('throws when the caret block is a container (non-leaf)', () {
      expect(
          () => createTable(
              paraDoc('hello'), pos('doc', 0), 1, 1, createTestAllocator('t')),
          throwsA(predicate(
              (e) => RegExp(r'container|leaf').hasMatch(e.toString()))));
    });

    test(
        'throws (main-body only) when the caret block lives in a non-main tree',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ], templateContents: [
        buildBlock(
            id: 'hdr', type: 'header', firstChildId: 'hp', lastChildId: 'hp'),
        buildBlock(
            id: 'hp',
            type: 'paragraph',
            parentId: 'hdr',
            inlineContent: inlineContent([text('hi')])),
      ]);
      expect(
          () => createTable(
              document, pos('hp', 0), 1, 1, createTestAllocator('t')),
          throwsA(predicate(
              (e) => e.toString().contains('main document body only'))));
    });
  });

  group('deleteTable', () {
    test(
        'a lone table is followed by its mandatory paragraph; removing the table leaves that paragraph',
        () {
      // Divergence: the builder does not materialize the mandatory trailing
      // paragraph (no Yjs flow), so the fixture spells it out.
      final document = buildFlowDoc(const [
        Tbl('table', ['cp']),
        P('tail')
      ]);
      expect(
          flowShape(document, 'doc'), matches(RegExp(r'^\[table\] \S+:""$')));
      final r = deleteTable(document, const BlockId('table'));
      expect(flowShape(r.state, 'doc'), matches(RegExp(r'^\S+:""$')));
      for (final id in ['table', 'table-r', 'cp-c', 'cp', 'doc']) {
        expect(r.dirtyIds.contains(BlockId(id)), isTrue, reason: id);
      }
      for (final id in ['table', 'table-r', 'cp-c', 'cp']) {
        expect(getBlock(r.state, BlockId(id)), isNull);
      }
      assertInvariantI(r.state, 'storage');
    });

    test('between two paragraphs → plain removal; the neighbours are relinked',
        () {
      final document = buildFlowDoc(const [
        P('p', 'a'),
        Tbl('table', ['cp']),
        P('q', 'b')
      ]);
      final r = deleteTable(document, const BlockId('table'));
      expect(flowShape(r.state, 'doc'), 'p:"a" q:"b"');
      expect(r.dirtyIds.contains(const BlockId('p')), isTrue);
      expect(r.dirtyIds.contains(const BlockId('q')), isTrue);
      expect(getBlock(r.state, const BlockId('p'))!.nextSiblingId, 'q');
      expect(getBlock(r.state, const BlockId('q'))!.prevSiblingId, 'p');
    });

    test('as the first block → the paragraph after it becomes the first child',
        () {
      final document = buildFlowDoc(const [
        Tbl('table', ['cp']),
        P('q', 'b')
      ]);
      final r = deleteTable(document, const BlockId('table'));
      expect(flowShape(r.state, 'doc'), 'q:"b"');
      expect(getBlock(r.state, r.state.rootId)!.firstChildId, 'q');
    });
  });
}
