// Layout equivalence oracle: INCREMENTAL layout == FULL layout.
//
// Port of the intent of TS `layout/__tests__/equivalence-oracle.ts` +
// `measure-pass-equivalence.test.ts` / `measure-pass-incremental.test.ts`:
// real (full) layout is ground truth, and every incremental path — the
// LayoutDriver's block cache + incremental render, the VirtualLayoutTree's
// block cache + page-plan rebuild + page cache — must reproduce it exactly
// after each edit of an edit sequence. The comparison key is a structural
// dump of every page (box kinds, keys, geometry, text, slots).
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/delete_range.dart';
import 'package:taleweaver/src/core/state/ops/insert_text.dart';
import 'package:taleweaver/src/core/state/ops/set_block_attrs.dart';
import 'package:taleweaver/src/core/state/ops/split_block.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:test/test.dart';

import 'support/print_layout_dump.dart';

/// 300×220 pages, 10px margins: 35 characters per line, 200px of content.
const _page = PrintLayoutConfig(
  pageSize: PrintPageSize(300, 220),
  margins: PrintPageMargins(top: 10, right: 10, bottom: 10, left: 10),
  pageGap: 16,
);

LayoutConfig _config() => LayoutConfig(
      pageConfig: _page,
      shaper: createMockShaper(8, 16),
      registry: createDefaultComponentRegistry(),
    );

LeafBlockNode _p(String text, [String type = 'paragraph']) => LeafBlockNode(
    type: type, inlineContent: InlineContent([TextItem(text: text)]));

LeafBlockNode _li(String text, int level) => LeafBlockNode(
    type: 'list-item',
    attrs: {'listId': 'L1', 'listLevel': level},
    inlineContent: InlineContent([TextItem(text: text)]));

ContainerBlockNode _cell(String text) =>
    ContainerBlockNode(type: 'table-cell', children: [_p(text)]);

const _lorem = 'lorem ipsum dolor sit amet consectetur adipiscing elit sed '
    'do eiusmod tempor incididunt ut labore et dolore magna aliqua';

/// Ids: root `eq-0`, then the top-level blocks in order (`eq-1` heading,
/// `eq-2` … ), nested blocks after their container.
State _document() => buildDocumentFromTree(
      ContainerBlockNode(type: 'document', children: [
        _p('Equivalence', 'heading'),
        _p(_lorem),
        _li('first item $_lorem', 0),
        _li('second item', 1),
        _li('third item', 0),
        _p('short'),
        ContainerBlockNode(type: 'table', children: [
          ContainerBlockNode(
              type: 'table-row', children: [_cell('a1'), _cell('b1')]),
          ContainerBlockNode(
              type: 'table-row', children: [_cell('a2 $_lorem'), _cell('b2')]),
        ]),
        _p(_lorem),
        _p('tail'),
      ]),
      const {
        'L1': ListDef(levels: [
          ListLevelConfig(style: 'decimal', start: 1, restart: 'never'),
          ListLevelConfig(style: 'lower-alpha', start: 1, restart: 'always'),
        ]),
      },
      createTestAllocator('eq'),
    );

typedef _Edit = OperationResult Function(State state);

BlockId _b(int n) => BlockId('eq-$n');

/// The leaf block ids of [state] in document order (top-level paragraphs
/// and the table's cell paragraphs).
List<BlockId> _leafIds(State state) {
  final out = <BlockId>[];
  void walk(BlockId id) {
    final block = getBlock(state, id);
    if (block == null) return;
    var child = block.firstChildId;
    if (child == null && id != state.rootId) out.add(id);
    while (child != null) {
      walk(child);
      child = getBlock(state, child)!.nextSiblingId;
    }
  }

  walk(state.rootId);
  return out;
}

final Map<String, _Edit> _edits = {
  'insert at the start of the first body paragraph': (s) =>
      insertText(s, Position(blockId: _b(2), offset: 0), 'NEW ', const {}),
  'insert a long run that pushes content to later pages': (s) => insertText(
      s, Position(blockId: _b(2), offset: 6), ' $_lorem $_lorem', const {}),
  'split a paragraph in two': (s) => splitBlockAtPosition(
      s, Position(blockId: _b(2), offset: 11), createTestAllocator('sp')),
  'type into a list item': (s) =>
      insertText(s, Position(blockId: _b(4), offset: 6), ' more', const {}),
  'change a list item level (renumbers its siblings)': (s) =>
      setBlockAttrs(s, _b(5), const {'listId': 'L1', 'listLevel': 0}),
  'type into a table cell': (s) {
    final cell = _leafIds(s).firstWhere((id) =>
        (getBlock(s, id)!.inlineContent?.items ?? const [])
            .whereType<TextItem>()
            .any((t) => t.text.startsWith('a2')));
    return insertText(
        s,
        Position(blockId: cell, offset: 2),
        ' grows tall '
        '$_lorem',
        const {});
  },
  'delete across two paragraphs (merge)': (s) {
    final leaves = _leafIds(s);
    final last = leaves.last;
    final before = leaves[leaves.length - 2];
    return deleteRange(
        s,
        Span(
            anchor: Position(blockId: before, offset: 3),
            focus: Position(blockId: last, offset: 2)));
  },
  'type at the end of the document': (s) {
    final last = _leafIds(s).last;
    return insertText(s, Position(blockId: last, offset: 0), 'end ', const {});
  },
};

void main() {
  test('LayoutDriver: incremental pages == full pages after every edit', () {
    var state = _document();
    final incremental = createLayoutDriver(_config());
    incremental.layout(state);
    for (final e in _edits.entries) {
      final r = e.value(state);
      state = r.state;
      final inc = incremental.layout(state, dirtyIds: r.dirtyIds);
      final full = createLayoutDriver(_config()).layout(state);
      expect(dumpPages(inc), dumpPages(full), reason: e.key);
    }
    // The oracle exercised reuse, not a disguised full relayout.
    expect(incremental.cacheHits, greaterThan(0));
  });

  test('VirtualLayoutTree: incremental pages == full pages after every edit',
      () {
    var state = _document();
    final tree =
        VirtualLayoutTree(state: state, driver: createLayoutDriver(_config()));
    tree.allPages();
    for (final e in _edits.entries) {
      final r = e.value(state);
      state = r.state;
      tree.updateState(state, dirtyIds: r.dirtyIds);
      final fresh = VirtualLayoutTree(
          state: state, driver: createLayoutDriver(_config()));
      expect(tree.pageCount, fresh.pageCount, reason: e.key);
      expect(dumpPages(tree.allPages()), dumpPages(fresh.allPages()),
          reason: e.key);
    }
    expect(tree.blockCacheHits, greaterThan(0));
  });

  test(
      'VirtualLayoutTree: pages kept warm across an edit equal a fresh '
      'materialization (page-cache reuse is sound)', () {
    var state = _document();
    final tree =
        VirtualLayoutTree(state: state, driver: createLayoutDriver(_config()));
    // Warm every page, then edit only the LAST block.
    tree.allPages();
    final before = tree.materializationCount;
    final last = _leafIds(state).last;
    final r =
        insertText(state, Position(blockId: last, offset: 0), 'x', const {});
    state = r.state;
    tree.updateState(state, dirtyIds: r.dirtyIds);
    final pages = tree.allPages();
    // Only the edited block's page re-materialized.
    expect(tree.materializationCount - before, 1);
    final fresh =
        VirtualLayoutTree(state: state, driver: createLayoutDriver(_config()));
    expect(dumpPages(pages), dumpPages(fresh.allPages()));
  });

  test('LayoutDriver and VirtualLayoutTree agree on the page breakdown', () {
    final state = _document();
    final driverPages = createLayoutDriver(_config()).layout(state);
    final tree =
        VirtualLayoutTree(state: state, driver: createLayoutDriver(_config()));
    expect(tree.pageCount, driverPages.length);
    for (var i = 0; i < driverPages.length; i++) {
      final a = driverPages[i].children;
      final b = tree.getPage(i).children;
      expect([for (final c in b) c.key], [for (final c in a) c.key],
          reason: 'page $i');
      for (var k = 0; k < a.length; k++) {
        expect(dumpBox(b[k]), dumpBox(a[k]), reason: 'page $i child $k');
      }
    }
  });
}
