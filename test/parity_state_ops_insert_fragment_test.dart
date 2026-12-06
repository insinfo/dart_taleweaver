// Port of `packages/core/src/state/ops/insert-fragment.test.ts`.
//
// Divergences (accepted): no implicit final section — the root stands for
// `finalSectionOf(document)`; no implicit invariant-I paragraph after a
// table — fixtures that TS completes with one carry an explicit trailing
// empty paragraph instead, so the extracted fragments match TS's
// `[table, ""]` shape; `flowShape` reads the TwDoc block tree.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/state/block.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/insert_fragment.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

import 'support/document_builders.dart';

BlockId _bid(String s) => BlockId(s);

Span _collapsed(String id, int o) =>
    createSpan(createPosition(_bid(id), o), createPosition(_bid(id), o));

Span _span(String a, int ao, String b, int bo) =>
    createSpan(createPosition(_bid(a), ao), createPosition(_bid(b), bo));

String _textOf(Block? b) => b?.inlineContent == null
    ? ''
    : [
        for (final it in b!.inlineContent!.items)
          if (it is TextItem) it.text
      ].join();

String _blockText(State s, Object id) =>
    _textOf(getBlock(s, id is BlockId ? id : _bid(id as String)));

List<String?> _orderedBlockTexts(State s) => [
      for (final id in topLevelBlockIds(s))
        getBlock(s, id)!.inlineContent == null ? null : _blockText(s, id),
    ];

List<String> _orderedBlockTypes(State s) =>
    [for (final id in topLevelBlockIds(s)) getBlock(s, id)!.type];

Block? _any(State s, BlockId id) =>
    getBlock(s, id) ?? resolveBlock(s, id)?.block;

/// The holder's leaves as `id:"text"` (objects as `[id]`).
String _flowShape(State s, String holderId) {
  final out = <String>[];
  for (BlockId? c = _any(s, _bid(holderId))!.firstChildId; c != null;) {
    final b = _any(s, c);
    if (b == null) break;
    out.add(b.inlineContent != null ? '${b.id}:"${_textOf(b)}"' : '[${b.id}]');
    c = b.nextSiblingId;
  }
  return out.join(' ');
}

void _expectPos(Position p, String id, int offset) {
  expect(p.blockId, _bid(id));
  expect(p.offset, offset);
}

// ─── Fixtures ────────────────────────────────────────────────────────────────

State _makeDest() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text('abcd')])),
    ]);

State _onePara(String t, [Map<String, dynamic>? attrs]) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
      buildBlock(
          id: 'p',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([text(t, attrs)])),
    ]);

State _makeFragOneBoldZZ() =>
    extractFragment(_onePara('ZZ', {'bold': true}), _span('p', 0, 'p', 2));

State _makeFragX() => extractFragment(_onePara('X'), _span('p', 0, 'p', 1));

State _paras(String root, List<(String, String)> ps) =>
    buildDocument(rootId: root, blocks: [
      buildBlock(
          id: root,
          type: 'document',
          firstChildId: ps.isEmpty ? null : ps.first.$1,
          lastChildId: ps.isEmpty ? null : ps.last.$1),
      for (var i = 0; i < ps.length; i++)
        buildBlock(
            id: ps[i].$1,
            type: 'paragraph',
            parentId: root,
            prevSiblingId: i > 0 ? ps[i - 1].$1 : null,
            nextSiblingId: i < ps.length - 1 ? ps[i + 1].$1 : null,
            inlineContent:
                inlineContent(ps[i].$2.isEmpty ? const [] : [text(ps[i].$2)])),
    ]);

State _makeFragXYZ() => extractFragment(
    _paras('doc', [('p1', 'X'), ('p2', 'Y'), ('p3', 'Z')]),
    _span('p1', 0, 'p3', 1));

State _makeEmptyFragment() => buildDocument(
    rootId: 'doc', blocks: [buildBlock(id: 'doc', type: 'document')]);

/// The span covering exactly object [id]: (obj, 0)–(the paragraph after it, 0).
Span _wholeObjectSpan(State s, String id) {
  final after = getBlock(s, _bid(id))?.nextSiblingId;
  if (after == null) throw StateError('no paragraph after the object');
  return createSpan(createPosition(_bid(id), 0), createPosition(after, 0));
}

/// A one-row table in `doc` with [cells] (`(cellId, paraId, text)`), followed
/// by the explicit trailing paragraph `after` (TS: invariant I).
List<Block> _tableBlocks(
        String parent, String tbl, List<(String, String, String)> cells,
        {String? prev, String? next, String row = 'row'}) =>
    [
      buildBlock(
          id: tbl,
          type: 'table',
          parentId: parent,
          prevSiblingId: prev,
          nextSiblingId: next,
          firstChildId: row,
          lastChildId: row),
      buildBlock(
          id: row,
          type: 'table-row',
          parentId: tbl,
          firstChildId: cells.first.$1,
          lastChildId: cells.last.$1),
      for (var i = 0; i < cells.length; i++) ...[
        buildBlock(
            id: cells[i].$1,
            type: 'table-cell',
            parentId: row,
            prevSiblingId: i > 0 ? cells[i - 1].$1 : null,
            nextSiblingId: i < cells.length - 1 ? cells[i + 1].$1 : null,
            firstChildId: cells[i].$2,
            lastChildId: cells[i].$2),
        buildBlock(
            id: cells[i].$2,
            type: 'paragraph',
            parentId: cells[i].$1,
            inlineContent: inlineContent([text(cells[i].$3)])),
      ],
    ];

State _tableSrc(List<(String, String, String)> cells) =>
    buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc',
          type: 'document',
          firstChildId: 'tbl',
          lastChildId: 'after'),
      ..._tableBlocks('doc', 'tbl', cells, next: 'after'),
      buildBlock(
          id: 'after',
          type: 'paragraph',
          parentId: 'doc',
          prevSiblingId: 'tbl',
          inlineContent: inlineContent([])),
    ]);

State _makeFragTable() {
  final src = _tableSrc([('cell', 'cp', 'cell content')]);
  return extractFragment(src, _wholeObjectSpan(src, 'tbl'));
}

State _makeFragTwoCellTable() {
  final src = _tableSrc([('cellA', 'cpA', 'one'), ('cellB', 'cpB', 'two')]);
  return extractFragment(src, _wholeObjectSpan(src, 'tbl'));
}

/// Fragment: [para "X", table(row→cell→para "cell"), para "Y"].
State _makeFragMixed() {
  final src = buildDocument(rootId: 'doc', blocks: [
    buildBlock(
        id: 'doc', type: 'document', firstChildId: 'px', lastChildId: 'py'),
    buildBlock(
        id: 'px',
        type: 'paragraph',
        parentId: 'doc',
        nextSiblingId: 'tbl',
        inlineContent: inlineContent([text('X')])),
    ..._tableBlocks('doc', 'tbl', [('cell', 'cp', 'cell')],
        prev: 'px', next: 'py'),
    buildBlock(
        id: 'py',
        type: 'paragraph',
        parentId: 'doc',
        prevSiblingId: 'tbl',
        inlineContent: inlineContent([text('Y')])),
  ]);
  return extractFragment(src, _span('px', 0, 'py', 1));
}

/// dest: document > table > row > cell > paragraph("hello").
State _cellDest() => buildDocument(rootId: 'doc', blocks: [
      buildBlock(
          id: 'doc', type: 'document', firstChildId: 'tbl', lastChildId: 'tbl'),
      ..._tableBlocks('doc', 'tbl', [('cell', 'cp', 'hello')]),
    ]);

/// Fragment: [para("A"), li(level=2), li(level=3), para("B")].
State _listFrag() => buildDocument(
      rootId: 'fdoc',
      blocks: [
        buildBlock(
            id: 'fdoc',
            type: 'document',
            firstChildId: 'fpa',
            lastChildId: 'fpb'),
        buildBlock(
            id: 'fpa',
            type: 'paragraph',
            parentId: 'fdoc',
            nextSiblingId: 'fli1',
            inlineContent: inlineContent([text('A')])),
        buildBlock(
            id: 'fli1',
            type: 'list-item',
            parentId: 'fdoc',
            prevSiblingId: 'fpa',
            nextSiblingId: 'fli2',
            attrs: {'listId': 'L1', 'listLevel': 2},
            inlineContent: inlineContent([text('deep')])),
        buildBlock(
            id: 'fli2',
            type: 'list-item',
            parentId: 'fdoc',
            prevSiblingId: 'fli1',
            nextSiblingId: 'fpb',
            attrs: {'listId': 'L1', 'listLevel': 3},
            inlineContent: inlineContent([text('deeper')])),
        buildBlock(
            id: 'fpb',
            type: 'paragraph',
            parentId: 'fdoc',
            prevSiblingId: 'fli2',
            inlineContent: inlineContent([text('B')])),
      ],
      listDefs: {'L1': _disc},
    );

const _disc = ListDef(levels: [
  ListLevelConfig(style: 'disc', start: 1, restart: 'always'),
]);

List<int> _listLevels(State s) => [
      for (final id in topLevelBlockIds(s))
        if (getBlock(s, id)!.type == 'list-item')
          getBlock(s, id)!.attrs['listLevel'] as int,
    ];

void main() {
  group('insertFragment — T5a leaf-only boundary semantics', () {
    test(
        'single leaf fragment merges inline into caret block at offset (marks '
        'carried)', () {
      final dest = _makeDest();
      final r = insertFragment(dest, _collapsed('p', 2), _makeFragOneBoldZZ(),
          allocator: createTestAllocator('t1'));
      expect(_blockText(r.state, 'p'), 'abZZcd');
      _expectPos(r.endPosition, 'p', 4);
      expect(identical(r.state, dest), isFalse);
    });

    test('single leaf fragment carries bold mark correctly', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragOneBoldZZ(),
          allocator: createTestAllocator('t2'));
      final bold = getBlock(r.state, _bid('p'))!
          .inlineContent!
          .items
          .whereType<TextItem>()
          .where((it) => it.attrs['bold'] == true)
          .toList();
      expect(bold, hasLength(1));
      expect(bold.single.text, 'ZZ');
    });

    test(
        'multi-leaf fragment: first merges into prefix, middle siblings, last '
        'prepends to suffix', () {
      final r = insertFragment(_makeDest(), _collapsed('p', 2), _makeFragXYZ(),
          allocator: createTestAllocator('t3'));
      expect(_orderedBlockTexts(r.state), ['abX', 'Y', 'Zcd']);
      expect(r.endPosition.offset, 1);
    });

    test('collapses a replaced selection first (deleteRange), then inserts',
        () {
      final dest = _makeDest();
      final r = insertFragment(dest, _span('p', 1, 'p', 3), _makeFragX(),
          allocator: createTestAllocator('t4'));
      expect(_blockText(r.state, 'p'), 'aXd');
      expect(identical(r.state, dest), isFalse);
    });

    test('no-op fragment (empty) returns identity state', () {
      final dest = _makeDest();
      final r = insertFragment(dest, _collapsed('p', 2), _makeEmptyFragment(),
          allocator: createTestAllocator('t5'));
      expect(identical(r.state, dest), isTrue);
    });

    test('rejects cross-context selection (no-op identity)', () {
      final dest = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('hello'),
              embed('footnote-anchor', {'contentBlockId': 'fn-root'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fn-root',
            type: 'document',
            firstChildId: 'fn-p',
            lastChildId: 'fn-p'),
        buildBlock(
            id: 'fn-p',
            type: 'paragraph',
            parentId: 'fn-root',
            inlineContent: inlineContent([text('footnote')])),
      ]);
      final r = insertFragment(dest, _span('p', 2, 'fn-p', 2), _makeFragX(),
          allocator: createTestAllocator('t6'));
      expect(identical(r.state, dest), isTrue);
    });

    test('dirtyIds covers every touched block (single-leaf case)', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragOneBoldZZ(),
          allocator: createTestAllocator('t7'));
      expect(r.dirtyIds, contains(_bid('p')));
    });

    test('dirtyIds covers every touched block (multi-leaf case)', () {
      final r = insertFragment(_makeDest(), _collapsed('p', 2), _makeFragXYZ(),
          allocator: createTestAllocator('t8'));
      expect(r.dirtyIds.length, greaterThanOrEqualTo(3));
      expect(r.dirtyIds, contains(_bid('p')));
    });

    test(
        'dirtyIds covers every touched block (selection-collapse then '
        'insert)', () {
      final r = insertFragment(_makeDest(), _span('p', 1, 'p', 3), _makeFragX(),
          allocator: createTestAllocator('t9'));
      expect(r.dirtyIds, contains(_bid('p')));
    });

    test(
        'container top-level block in fragment [T5b implemented — no longer '
        'throws]', () {
      expect(
          () => insertFragment(
              _makeDest(), _collapsed('p', 2), _makeFragTable(),
              allocator: createTestAllocator('t10')),
          returnsNormally);
    });

    test(
        'insert at offset 0 produces correct prefix/suffix (no leading empty '
        'block)', () {
      final frag = extractFragment(
          _paras('doc', [('p1', 'X'), ('p2', 'Y')]), _span('p1', 0, 'p2', 1));
      final r = insertFragment(_makeDest(), _collapsed('p', 0), frag,
          allocator: createTestAllocator('t11'));
      expect(_orderedBlockTexts(r.state), ['X', 'Yabcd']);
    });

    test(
        'insert at end of block produces correct result (no trailing empty '
        'block)', () {
      final frag = extractFragment(
          _paras('doc', [('pa', 'X'), ('pb', 'Y')]), _span('pa', 0, 'pb', 1));
      final r = insertFragment(_makeDest(), _collapsed('p', 4), frag,
          allocator: createTestAllocator('t12'));
      expect(_orderedBlockTexts(r.state), ['abcdX', 'Y']);
    });

    test(
        'pasting a leaf with a footnote anchor clones the body into '
        'destination embedContents (no dangling contentBlockId)', () {
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
        buildBlock(
            id: 'p',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              text('Hi '),
              embed('footnote-anchor', {'contentBlockId': 'fnbody'}),
              text(' end'),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fnbody',
            type: 'footnote-body',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fnbody',
            inlineContent: inlineContent([text('Footnote text')])),
      ]);
      final frag = extractFragment(src, _span('p', 0, 'p', 8));
      final r = insertFragment(_makeDest(), _collapsed('p', 2), frag,
          allocator: createTestAllocator('fn'));

      final anchor = getBlock(r.state, _bid('p'))!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .where((it) => it.embedType == 'footnote-anchor')
          .toList();
      expect(anchor, hasLength(1));
      final contentBlockId = anchor.single.properties['contentBlockId'];
      expect(contentBlockId, isA<String>());
      expect(contentBlockId, isNot('fnbody'));
      final body = getEmbedContent(r.state, _bid(contentBlockId as String));
      expect(body, isNotNull);
      expect(body!.type, 'footnote-body');
      expect(body.firstChildId, isNotNull);
      final bodyChild = getEmbedContent(r.state, body.firstChildId!);
      expect(bodyChild, isNotNull);
      expect(_textOf(bodyChild), 'Footnote text');
    });
  });

  group('insertFragment — T5b container subtree splice', () {
    test(
        'container-first fragment splits caret block, table sits between '
        'halves', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragTable(),
          allocator: createTestAllocator('T5b-a'));
      expect(_orderedBlockTypes(r.state), ['paragraph', 'table', 'paragraph']);
      final ids = topLevelBlockIds(r.state);
      expect(_blockText(r.state, ids[0]), 'ab');
      expect(_blockText(r.state, ids[2]), 'cd');
    });

    test(
        'materialized table is fully navigable (rows/cells/paragraphs in live '
        'tree, correct parent pointers)', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragTable(),
          allocator: createTestAllocator('T5b-b'));
      final tableId = topLevelBlockIds(r.state)[1];
      final table = getBlock(r.state, tableId)!;
      expect(table.type, 'table');
      expect(table.parentId, r.state.rootId);
      final row = getBlock(r.state, table.firstChildId!)!;
      expect(row.type, 'table-row');
      expect(row.parentId, tableId);
      final cell = getBlock(r.state, row.firstChildId!)!;
      expect(cell.type, 'table-cell');
      expect(cell.parentId, row.id);
      final cp = getBlock(r.state, cell.firstChildId!)!;
      expect(cp.type, 'paragraph');
      expect(cp.parentId, cell.id);
      expect(_blockText(r.state, cp.id), 'cell content');
    });

    test("table's sibling pointers are correct (prefix ↔ table ↔ suffix)", () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragTable(),
          allocator: createTestAllocator('T5b-c'));
      final [prefixId, tableId, suffixId] = topLevelBlockIds(r.state);
      expect(getBlock(r.state, tableId)!.prevSiblingId, prefixId);
      expect(getBlock(r.state, tableId)!.nextSiblingId, suffixId);
      expect(getBlock(r.state, prefixId)!.nextSiblingId, tableId);
      expect(getBlock(r.state, suffixId)!.prevSiblingId, tableId);
    });

    test(
        'dirtyIds includes the materialized table id and all touched boundary '
        'blocks', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragTable(),
          allocator: createTestAllocator('T5b-d'));
      final tableId = topLevelBlockIds(r.state)[1];
      expect(r.dirtyIds, contains(tableId));
      expect(r.dirtyIds, contains(_bid('p')));
    });

    test('caret lands at end of last inserted container (offset 0 of suffix)',
        () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragTable(),
          allocator: createTestAllocator('T5b-e'));
      final suffixId = topLevelBlockIds(r.state)[2];
      expect(r.endPosition.blockId, suffixId);
      expect(r.endPosition.offset, 0);
    });

    test(
        'mixed [para, table, para] fragment splices para-prefix + table + '
        'para-suffix around split', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragMixed(),
          allocator: createTestAllocator('T5b-f'));
      expect(_orderedBlockTypes(r.state), ['paragraph', 'table', 'paragraph']);
      final ids = topLevelBlockIds(r.state);
      expect(_blockText(r.state, ids[0]), 'abX');
      expect(_blockText(r.state, ids[2]), 'Ycd');
    });

    test('mixed fragment: table is fully navigable', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragMixed(),
          allocator: createTestAllocator('T5b-g'));
      final tableId = topLevelBlockIds(r.state)[1];
      final table = getBlock(r.state, tableId)!;
      expect(table.type, 'table');
      expect(table.parentId, r.state.rootId);
      final row = getBlock(r.state, table.firstChildId!)!;
      expect(row.type, 'table-row');
      expect(row.parentId, tableId);
      final cell = getBlock(r.state, row.firstChildId!)!;
      expect(cell.parentId, row.id);
      expect(_blockText(r.state, cell.firstChildId!), 'cell');
    });

    test(
        'mixed fragment: caret lands at end of last-leaf content in suffix '
        '(offset = last-frag-leaf length)', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 2), _makeFragMixed(),
          allocator: createTestAllocator('T5b-h'));
      expect(r.endPosition.offset, 1);
    });

    test('container-only fragment at offset 0 produces no empty leading block',
        () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 0), _makeFragTable(),
          allocator: createTestAllocator('T5b-i'));
      expect(_orderedBlockTypes(r.state), ['table', 'paragraph']);
      expect(_blockText(r.state, topLevelBlockIds(r.state)[1]), 'abcd');
    });

    test(
        "a whole-table fragment at the end of a block: [abcd, table, the "
        "caret's (empty) paragraph]", () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 4), _makeFragTable(),
          allocator: createTestAllocator('T5b-j'));
      expect(_orderedBlockTypes(r.state), ['paragraph', 'table', 'paragraph']);
      final ids = topLevelBlockIds(r.state);
      expect(_blockText(r.state, ids[0]), 'abcd');
      expect(ids[2], _bid('p'));
      expect(_blockText(r.state, 'p'), '');
    });
  });

  group('insertFragment — T6 edge behaviors', () {
    bool hasTableInsideCell(State s) {
      for (final b in s.doc.blocks.keys.map((k) => getBlock(s, _bid(k)))) {
        if (b == null || b.type != 'table') continue;
        for (var cur = b.parentId; cur != null;) {
          final parent = getBlock(s, cur);
          if (parent == null) break;
          if (parent.type == 'table-cell') return true;
          cur = parent.parentId;
        }
      }
      return false;
    }

    test('E1: table pasted into a table cell is FLATTENED (no nested table)',
        () {
      final r = insertFragment(
          _cellDest(), _collapsed('cp', 5), _makeFragTable(),
          allocator: createTestAllocator('T6-E1'));
      expect(hasTableInsideCell(r.state), isFalse);
      final cp = getBlock(r.state, _bid('cp'))!;
      final head = cp.prevSiblingId;
      expect(
          head == null ? null : _blockText(r.state, head), 'hellocell content');
      expect(_blockText(r.state, 'cp'), '');
      expect(cp.parentId, _bid('cell'));
      expect(getBlock(r.state, head!)!.parentId, _bid('cell'));
    });

    test(
        'E1: a MULTI-cell pasted table flattens its cells into the destination '
        'cell in document order', () {
      final r = insertFragment(
          _cellDest(), _collapsed('cp', 5), _makeFragTwoCellTable(),
          allocator: createTestAllocator('T6-E1-multi'));
      final cell = getBlock(r.state, _bid('cell'))!;
      expect(cell.type, 'table-cell');
      final texts = <String>[];
      for (var c = cell.firstChildId; c != null;) {
        final child = getBlock(r.state, c)!;
        expect(child.type, isNot('table'));
        texts.add(_blockText(r.state, c));
        c = child.nextSiblingId;
      }
      expect(texts, ['helloone', 'two', '']);
    });

    test(
        'E2a: list items copied at level 2 re-base to level 0 on paste into '
        'non-list target', () {
      final r = insertFragment(_makeDest(), _collapsed('p', 2), _listFrag(),
          allocator: createTestAllocator('T6-E2a'));
      expect(_listLevels(r.state), [0, 1]);
    });

    test(
        'E2b: list items pasted INTO a list item at level 1 add 1 to each '
        're-based level', () {
      final dest = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'dli',
            lastChildId: 'dli'),
        buildBlock(
            id: 'dli',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'DL', 'listLevel': 1},
            inlineContent: inlineContent([text('target')])),
      ], listDefs: {
        'DL': _disc
      });
      final r = insertFragment(dest, _collapsed('dli', 3), _listFrag(),
          allocator: createTestAllocator('T6-E2b'));
      final levels = _listLevels(r.state);
      expect(levels.length, greaterThanOrEqualTo(2));
      expect(levels.sublist(1, levels.length - 1), [1, 2]);
    });

    test(
        'an empty leading / trailing leaf is a covered ¶ — pasting it inserts '
        'the break', () {
      final frag =
          _paras('fdoc', [('fe1', ''), ('fmid', 'content'), ('fe3', '')]);
      final r = insertFragment(_makeDest(), _collapsed('p', 2), frag,
          allocator: createTestAllocator('T6-E3'));
      expect(_orderedBlockTexts(r.state), ['ab', 'content', 'cd']);
    });

    test('a leading empty paragraph pastes as a break before the rest', () {
      final frag = _paras('fdoc', [('fe1', ''), ('fpx', 'X'), ('fpy', 'Y')]);
      final r = insertFragment(_makeDest(), _collapsed('p', 2), frag,
          allocator: createTestAllocator('T6-E3b'));
      expect(_orderedBlockTexts(r.state), ['ab', 'X', 'Ycd']);
    });

    test(
        'E4: pasting into an EMPTY block at offset 0 adopts the first leaf '
        'type and attrs', () {
      final emptyDest = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'ep', lastChildId: 'ep'),
        buildBlock(
            id: 'ep',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([])),
      ]);
      final src = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1', 'listLevel': 0},
            inlineContent: inlineContent([text('Hello')])),
      ], listDefs: {
        'L1': _disc
      });
      final frag = extractFragment(src, _span('li', 0, 'li', 5));
      final r = insertFragment(emptyDest, _collapsed('ep', 0), frag,
          allocator: createTestAllocator('T6-E4'));
      expect(getBlock(r.state, _bid('ep'))!.type, 'list-item');
      expect(_blockText(r.state, 'ep'), 'Hello');
    });

    test(
        'container-only fragment at offset 0 produces NO empty leading '
        'paragraph (T5b-i updated)', () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 0), _makeFragTable(),
          allocator: createTestAllocator('T6-E5a'));
      expect(_orderedBlockTypes(r.state), ['table', 'paragraph']);
      expect(_blockText(r.state, topLevelBlockIds(r.state)[1]), 'abcd');
    });

    test(
        "a whole-table fragment at offset=len: the paragraph after the table "
        "is the caret's (invariant I)", () {
      final r = insertFragment(
          _makeDest(), _collapsed('p', 4), _makeFragTable(),
          allocator: createTestAllocator('T6-E5b'));
      expect(_orderedBlockTypes(r.state), ['paragraph', 'table', 'paragraph']);
      expect(_blockText(r.state, topLevelBlockIds(r.state)[0]), 'abcd');
    });

    test(
        'mixed [table, para] at offset 0 inserts table before block then '
        'merges last leaf into block', () {
      final frag = buildDocument(rootId: 'fdoc', blocks: [
        buildBlock(
            id: 'fdoc',
            type: 'document',
            firstChildId: 'ftbl',
            lastChildId: 'fpy'),
        ..._tableBlocks('fdoc', 'ftbl', [('fcell', 'fcp', 'T')],
            next: 'fpy', row: 'frow'),
        buildBlock(
            id: 'fpy',
            type: 'paragraph',
            parentId: 'fdoc',
            prevSiblingId: 'ftbl',
            inlineContent: inlineContent([text('Y')])),
      ]);
      final r = insertFragment(_makeDest(), _collapsed('p', 0), frag,
          allocator: createTestAllocator('T6-E5c'));
      expect(_orderedBlockTypes(r.state), ['table', 'paragraph']);
      expect(_blockText(r.state, topLevelBlockIds(r.state)[1]), 'Yabcd');
    });

    test(
        'E6: fragment containing a footnote-anchor embed pasted into a '
        'footnote body has the anchor stripped', () {
      final dest = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'mp', lastChildId: 'mp'),
        buildBlock(
            id: 'mp',
            type: 'paragraph',
            parentId: 'doc',
            inlineContent: inlineContent([
              embed('footnote-anchor', {'contentBlockId': 'fnroot'}),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'fnroot',
            type: 'footnote-body',
            firstChildId: 'fnp',
            lastChildId: 'fnp'),
        buildBlock(
            id: 'fnp',
            type: 'paragraph',
            parentId: 'fnroot',
            inlineContent: inlineContent([text('fn text')])),
      ]);
      final fragSrc = buildDocument(rootId: 'fdoc', blocks: [
        buildBlock(
            id: 'fdoc',
            type: 'document',
            firstChildId: 'fp',
            lastChildId: 'fp'),
        buildBlock(
            id: 'fp',
            type: 'paragraph',
            parentId: 'fdoc',
            inlineContent: inlineContent([
              text('before '),
              embed('footnote-anchor', {'contentBlockId': 'ffnbody'}),
              text(' after'),
            ])),
      ], embedContents: [
        buildBlock(
            id: 'ffnbody',
            type: 'footnote-body',
            firstChildId: 'ffnp',
            lastChildId: 'ffnp'),
        buildBlock(
            id: 'ffnp',
            type: 'paragraph',
            parentId: 'ffnbody',
            inlineContent: inlineContent([text('nested footnote')])),
      ]);
      final frag = extractFragment(fragSrc, _span('fp', 0, 'fp', 14));
      final r = insertFragment(dest, _collapsed('fnp', 0), frag,
          allocator: createTestAllocator('T6-E6'));
      final items = getEmbedContent(r.state, _bid('fnp'))!.inlineContent!.items;
      expect(
          items.any(
              (it) => it is EmbedItem && it.embedType == 'footnote-anchor'),
          isFalse);
      final t = items.whereType<TextItem>().map((it) => it.text).join();
      expect(t, contains('before'));
      expect(t, contains('after'));
    });
  });

  group('insertFragment — suggestion-record transfer', () {
    State simpleDest() => _onePara('hello');

    State fragWith(InlineItem item, List<SuggestionRecord> recs) =>
        buildDocument(
            rootId: 'fdoc',
            blocks: [
              buildBlock(
                  id: 'fdoc',
                  type: 'document',
                  firstChildId: 'fp',
                  lastChildId: 'fp'),
              buildBlock(
                  id: 'fp',
                  type: 'paragraph',
                  parentId: 'fdoc',
                  inlineContent: inlineContent([item])),
            ],
            suggestions: recs);

    const s1 = SuggestionId('s1');
    State fragIns() =>
        fragWith(text('suggested', {insertionSuggestionAttr: 's1'}), const [
          SuggestionRecord(
              id: s1, kind: 'insertion', author: 'alice', createdAt: 123)
        ]);

    List<TextItem> tagged(State s, String key) => getBlock(s, _bid('p'))!
        .inlineContent!
        .items
        .whereType<TextItem>()
        .where((it) => it.attrs[key] != null)
        .toList();

    test(
        'direct-mode lossless paste preserves a pending insertion suggestion '
        'under a FRESH id', () {
      final r = insertFragment(simpleDest(), _collapsed('p', 0), fragIns(),
          allocator: createTestAllocator('rec-ins'));
      final recs = getSuggestions(r.state);
      expect(recs, hasLength(1));
      final rec = recs.single;
      expect(rec.id, isNot(s1));
      expect(rec.kind, 'insertion');
      expect(rec.author, 'alice');
      expect(rec.createdAt, 123);
      final items = tagged(r.state, insertionSuggestionAttr);
      expect(items, hasLength(1));
      expect(items.single.attrs[insertionSuggestionAttr], rec.id.value);
    });

    test(
        'no collision when pasting the same fragment twice (two distinct '
        'fresh ids)', () {
      final alloc = createTestAllocator('rec-collision');
      final frag = fragIns();
      final r1 = insertFragment(simpleDest(), _collapsed('p', 0), frag,
          allocator: alloc);
      final r2 =
          insertFragment(r1.state, _collapsed('p', 0), frag, allocator: alloc);
      final recs = getSuggestions(r2.state);
      expect(recs, hasLength(2));
      expect(recs[0].id, isNot(recs[1].id));
    });

    test('a fragment with NO suggestions transfers none', () {
      final r = insertFragment(simpleDest(), _collapsed('p', 0),
          fragWith(text('plain text'), const []),
          allocator: createTestAllocator('rec-none'));
      expect(getSuggestions(r.state), isEmpty);
    });

    test('preserves kind/author/createdAt on a deletion suggestion', () {
      const sf1 = SuggestionId('sf1');
      final r = insertFragment(
          simpleDest(),
          _collapsed('p', 0),
          fragWith(text('styled', {deletionSuggestionAttr: 'sf1'}), const [
            SuggestionRecord(
                id: sf1, kind: 'deletion', author: 'carol', createdAt: 789)
          ]),
          allocator: createTestAllocator('rec-del'));
      final recs = getSuggestions(r.state);
      expect(recs, hasLength(1));
      final rec = recs.single;
      expect(rec.kind, 'deletion');
      expect(rec.author, 'carol');
      expect(rec.createdAt, 789);
      expect(rec.id, isNot(sf1));
      final items = tagged(r.state, deletionSuggestionAttr);
      expect(items, hasLength(1));
      expect(items.single.attrs[deletionSuggestionAttr], rec.id.value);
    });

    test(
        "carries formatting suggestions' proposedAttrs and re-keys every "
        'formatting tag of a doubly-tagged run (shadowed keys kept)', () {
      const fmt1 = SuggestionId('fmt1');
      const fmt2 = SuggestionId('fmt2');
      final r = insertFragment(
          simpleDest(),
          _collapsed('p', 0),
          fragWith(
              text('formatted', {
                formattingSuggestionKey(fmt1): '["color"]',
                formattingSuggestionKey(fmt2): true,
              }),
              const [
                SuggestionRecord(
                    id: fmt1,
                    kind: 'formatting',
                    author: 'dave',
                    createdAt: 321,
                    order: 7,
                    proposedAttrs: {'bold': true, 'color': 'red'}),
                SuggestionRecord(
                    id: fmt2,
                    kind: 'formatting',
                    author: 'erin',
                    createdAt: 322,
                    proposedAttrs: {'italic': true}),
              ]),
          allocator: createTestAllocator('rec-fmt'));
      final recs = getSuggestions(r.state);
      expect(recs, hasLength(2));
      final rec = recs.firstWhere((x) => x.author == 'dave');
      final rec2 = recs.firstWhere((x) => x.author == 'erin');
      expect([rec.id, rec2.id], isNot(contains(fmt1)));
      expect([rec.id, rec2.id], isNot(contains(fmt2)));
      expect(rec.kind, 'formatting');
      expect(rec.createdAt, 321);
      expect(rec.order, 7);
      expect(rec2.order, isNull);
      expect(rec.proposedAttrs, {'bold': true, 'color': 'red'});
      final items = getBlock(r.state, _bid('p'))!
          .inlineContent!
          .items
          .whereType<TextItem>()
          .where((it) => formattingSuggestionIds(it.attrs).isNotEmpty)
          .toList();
      expect(items, hasLength(1));
      final attrs = items.single.attrs;
      expect(
          formattingSuggestionIds(attrs).map((i) => i.value).toList()..sort(),
          [rec.id.value, rec2.id.value]..sort());
      expect(attrs[formattingSuggestionKey(rec.id)], '["color"]');
      expect(attrs[formattingSuggestionKey(rec2.id)], true);
    });
  });

  group('insertFragment — C1 multi-block paste into embedContent tree', () {
    State footnoteDest() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'mp',
              lastChildId: 'mp'),
          buildBlock(
              id: 'mp',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([
                embed('footnote-anchor', {'contentBlockId': 'fnroot'})
              ])),
        ], embedContents: [
          buildBlock(
              id: 'fnroot',
              type: 'footnote-body',
              firstChildId: 'fnp',
              lastChildId: 'fnp'),
          buildBlock(
              id: 'fnp',
              type: 'paragraph',
              parentId: 'fnroot',
              inlineContent: inlineContent([text('existing')])),
        ]);

    test(
        'C1a: ≥3 leaf fragment pasted into footnote body lands in '
        'embedContent tree (no throw)', () {
      final frag = extractFragment(
          _paras('fdoc', [('fp1', 'A'), ('fp2', 'B'), ('fp3', 'C')]),
          _span('fp1', 0, 'fp3', 1));
      final r = insertFragment(footnoteDest(), _collapsed('fnp', 0), frag,
          allocator: createTestAllocator('C1a'));
      final fnp = getEmbedContent(r.state, _bid('fnp'));
      expect(fnp, isNotNull);
      expect(getEmbedContent(r.state, r.endPosition.blockId), isNotNull);
      expect(_textOf(fnp), contains('C'));

      Block? middle;
      for (var c = fnp!.prevSiblingId; c != null;) {
        final b = getEmbedContent(r.state, c);
        if (b == null) break;
        if (_textOf(b).contains('B')) {
          middle = b;
          break;
        }
        c = b.prevSiblingId;
      }
      expect(middle, isNotNull);
      final head = middle!.prevSiblingId == null
          ? null
          : getEmbedContent(r.state, middle.prevSiblingId!);
      expect(_textOf(head), contains('A'));
      expect(middle.parentId, fnp.parentId);
    });

    test(
        'C1b: container-bearing fragment pasted into footnote body does not '
        'throw, content lands', () {
      final frag = extractFragment(
          _paras('fdoc2', [('fpa', 'hello'), ('fpb', 'world')]),
          _span('fpa', 0, 'fpb', 5));
      final r = insertFragment(footnoteDest(), _collapsed('fnp', 4), frag,
          allocator: createTestAllocator('C1b'));
      expect(getEmbedContent(r.state, _bid('fnp')), isNotNull);
      expect(getEmbedContent(r.state, r.endPosition.blockId), isNotNull);
    });
  });

  group(
      'insertFragment — M1 multi-block paste adopts first block type on empty '
      'target', () {
    State emptyDest() => buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc', type: 'document', firstChildId: 'p', lastChildId: 'p'),
          buildBlock(
              id: 'p',
              type: 'paragraph',
              parentId: 'doc',
              inlineContent: inlineContent([])),
        ]);

    test(
        'M1: [heading, paragraph] pasted into empty paragraph → first block '
        'becomes heading', () {
      final fragSrc = buildDocument(rootId: 'fdoc', blocks: [
        buildBlock(
            id: 'fdoc',
            type: 'document',
            firstChildId: 'fh',
            lastChildId: 'fp'),
        buildBlock(
            id: 'fh',
            type: 'heading',
            parentId: 'fdoc',
            nextSiblingId: 'fp',
            attrs: {'level': 1},
            inlineContent: inlineContent([text('Heading')])),
        buildBlock(
            id: 'fp',
            type: 'paragraph',
            parentId: 'fdoc',
            prevSiblingId: 'fh',
            inlineContent: inlineContent([text('Body')])),
      ]);
      final frag = extractFragment(fragSrc, _span('fh', 0, 'fp', 4));
      final r = insertFragment(emptyDest(), _collapsed('p', 0), frag,
          allocator: createTestAllocator('M1'));
      final first = topLevelBlockIds(r.state).first;
      expect(getBlock(r.state, first)!.type, 'heading');
      expect(_blockText(r.state, 'p'), 'Body');
    });

    test(
        "M1-skip-split: [heading 'H', table] pasted into empty paragraph at "
        'offset 0 → block becomes heading, table follows as sibling', () {
      // Divergence: the fragment carries the paragraph TS's invariant I
      // adds after its table explicitly.
      final frag = buildDocument(rootId: 'fdoc', blocks: [
        buildBlock(
            id: 'fdoc',
            type: 'document',
            firstChildId: 'fh',
            lastChildId: 'fz'),
        buildBlock(
            id: 'fh',
            type: 'heading',
            parentId: 'fdoc',
            nextSiblingId: 'ftbl',
            attrs: {'level': 1},
            inlineContent: inlineContent([text('H')])),
        ..._tableBlocks('fdoc', 'ftbl', [('fcell', 'fcp', 'cell')],
            prev: 'fh', next: 'fz', row: 'frow'),
        buildBlock(
            id: 'fz',
            type: 'paragraph',
            parentId: 'fdoc',
            prevSiblingId: 'ftbl',
            inlineContent: inlineContent([])),
      ]);
      final r = insertFragment(emptyDest(), _collapsed('p', 0), frag,
          allocator: createTestAllocator('M1-skip-split'));
      expect(_flowShape(r.state, 'doc'), matches(r'^\S+:"H" \[\S+\] p:""$'));
      final first = topLevelBlockIds(r.state).first;
      expect(getBlock(r.state, first)!.type, 'heading');
    });
  });

  group(
      'fragments — the ¶ is a unit: a closed paragraph pastes as a split, an '
      'open trailing one merges', () {
    State src() => buildFlowDoc([const P('P', 'abc'), const P('N', 'xy')]);
    State dst() => buildFlowDoc([const P('D', 'hello')]);

    test(
        'a span (P, a)–(N, 0) holds ¶P: P\'s tail is a CLOSED paragraph, '
        "followed by N's empty open start", () {
      final frag = extractFragment(src(), _span('P', 1, 'N', 0));
      expect([for (final id in topLevelBlockIds(frag)) _blockText(frag, id)],
          ['bc', '']);
    });

    test(
        'pasting a closed paragraph inserts a ¶ at the caret (a split, Word '
        '/ GDocs)', () {
      final frag = extractFragment(src(), _span('P', 1, 'N', 0));
      final r = insertFragment(dst(), _collapsed('D', 2), frag,
          allocator: createTestAllocator('f'));
      expect(_flowShape(r.state, 'doc'), matches(r'^\S+:"hebc" D:"llo"$'));
      _expectPos(r.endPosition, 'D', 0);
    });

    test("pasting exactly a ¶ — (P, len)–(N, 0) — splits the caret's paragraph",
        () {
      final frag = extractFragment(src(), _span('P', 3, 'N', 0));
      final r = insertFragment(dst(), _collapsed('D', 2), frag,
          allocator: createTestAllocator('f'));
      expect(_flowShape(r.state, 'doc'), matches(r'^\S+:"he" D:"llo"$'));
    });

    test(
        "a pasted CLOSED paragraph brings its ¶ formatting (Word): the head's "
        "¶ takes the pasted first paragraph's markAttrs; an open paste keeps "
        "the caret's ¶", () {
      State bsrc() => buildFlowDoc([
            const P('P', 'abc', null, null, {'bold': true}),
            const P('N', 'xy'),
          ]);
      State idst() => withTestAttrs(buildFlowDoc([
            const P('D', 'hello', null, null, {'italic': true}),
          ]));
      final r = insertFragment(idst(), _collapsed('D', 2),
          extractFragment(bsrc(), _span('P', 1, 'N', 1)),
          allocator: createTestAllocator('f'));
      final head = topLevelBlockIds(r.state).first;
      expect(getBlock(r.state, head)!.markAttrs, {'bold': true});
      expect(getBlock(r.state, _bid('D'))!.markAttrs, {'italic': true});

      final withTable = buildFlowDoc([
        const P('P', 'abc', null, null, {'bold': true}),
        const Tbl('T', ['c']),
        const P('Z', ''),
      ]);
      final r3 = insertFragment(idst(), _collapsed('D', 5),
          extractFragment(withTable, _span('P', 0, 'Z', 0)),
          allocator: createTestAllocator('h'));
      final head3 = topLevelBlockIds(r3.state).first;
      expect(getBlock(r3.state, head3)!.markAttrs, {'bold': true});
      expect(getBlock(r3.state, _bid('D'))!.markAttrs, {'italic': true});

      final r2 = insertFragment(idst(), _collapsed('D', 2),
          extractFragment(bsrc(), _span('P', 1, 'P', 3)),
          allocator: createTestAllocator('g'));
      expect(getBlock(r2.state, _bid('D'))!.markAttrs, {'italic': true});
    });

    test("pasting an OPEN trailing paragraph merges into the caret's paragraph",
        () {
      final frag = extractFragment(src(), _span('P', 1, 'P', 3));
      final r = insertFragment(dst(), _collapsed('D', 2), frag,
          allocator: createTestAllocator('f'));
      expect(_flowShape(r.state, 'doc'), 'D:"hebcllo"');
      final two = extractFragment(src(), _span('P', 1, 'N', 1));
      final r2 = insertFragment(dst(), _collapsed('D', 2), two,
          allocator: createTestAllocator('g'));
      expect(_flowShape(r2.state, 'doc'), matches(r'^\S+:"hebc" D:"xllo"$'));
      _expectPos(r2.endPosition, 'D', 1);
    });
  });
}
