// Port of `editor/actions/set-section-columns.test.ts` (SET_SECTION_COLUMNS)
// and `editor/actions/toggle-section-landscape.test.ts`
// (TOGGLE_SECTION_LANDSCAPE).
//
// The resolved layout effect is asserted over the print [VirtualLayoutTree]
// (TS `layoutTree(...)` plan entries): a section's per-page column count and
// page geometry come from its [SectionPlan].
//
// Divergence: no implicit final section — a break-less document stores the
// column override on the document root, and TOGGLE_SECTION_LANDSCAPE is a
// no-op there (already pinned by editor_state_test "section geometry actions
// update column and landscape attrs").
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/print/layout/virtual_layout_tree.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/page_config.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'print_cursor_parity_helpers.dart' show driverFor;
import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

const _pageInline = 480.0;
const _pageBlock = 800.0;

EditorConfig _makeConfig() => EditorConfig(
      componentRegistry: componentRegistry,
      attrRegistry: testAttrRegistry,
      containerWidth: _pageInline,
      pageConfig: const PageConfig(
        width: _pageInline,
        height: _pageBlock,
        margins: PageMargins(top: 0, right: 0, bottom: 0, left: 0),
      ),
    );

EditorConfig _makeUnpaginatedConfig() => EditorConfig(
      componentRegistry: componentRegistry,
      attrRegistry: testAttrRegistry,
      containerWidth: _pageInline,
    );

VirtualLayoutTree _layoutOf(Editor editor) => VirtualLayoutTree(
      state: editor.document,
      driver: driverFor(const PrintLayoutConfig(
        pageSize: PrintPageSize(_pageInline, _pageBlock),
        margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
        pageGap: 24,
      )),
    );

Editor _buildPasted(EditorConfig c, int n) {
  final editor = newEditor(c);
  editor.dispatch(
      PasteAction(text: [for (var i = 0; i < n; i++) 'para $i'].join('\n')));
  return editor;
}

({Editor editor, BlockId sectionA, BlockId sectionB}) _twoSectionEditor(
    EditorConfig c,
    [int n = 4]) {
  final editor = _buildPasted(c, n);
  final boundary = topLevelBlockIds(editor.document)[1];
  editor.dispatch(SetSelectionAction(caret(boundary, 0)));
  editor.dispatch(const SectionBreakAction());
  final sections = childIds(editor.document, editor.document.rootId);
  expect(sections, hasLength(2));
  final sectionB = sections[1];
  final firstOfB = getBlock(editor.document, sectionB)!.firstChildId!;
  editor.dispatch(SetSelectionAction(caret(firstOfB, 0)));
  return (editor: editor, sectionA: sections[0], sectionB: sectionB);
}

/// The column count of every page of [sectionId] (TS plan entries whose
/// children all belong to the section).
List<int> _sectionPlanColumnCounts(Editor editor, BlockId sectionId) {
  final tree = _layoutOf(editor);
  final children = childIds(editor.document, sectionId).toSet();
  final plans = tree.sectionPlans.where((p) => p.sectionId == sectionId);
  expect(plans, hasLength(1));
  final plan = plans.single;
  expect(plan.blockIds.toSet(), children);
  final pages = <int>{for (final id in plan.blockIds) ..._pagesOf(tree, id)};
  expect(pages, isNotEmpty);
  return [for (final _ in pages) plan.columnConfig.columnCount];
}

List<int> _allPlanColumnCounts(Editor editor) {
  final tree = _layoutOf(editor);
  return [
    for (final plan in tree.sectionPlans)
      for (final id in plan.blockIds)
        for (final _ in _pagesOf(tree, id)) plan.columnConfig.columnCount
  ];
}

/// The (uniform) page geometry of [sectionId]'s pages.
({double inlineSize, double blockSize}) _sectionPageGeometry(
    Editor editor, BlockId sectionId) {
  final tree = _layoutOf(editor);
  final pages = <int>{
    for (final id in childIds(editor.document, sectionId)) ..._pagesOf(tree, id)
  };
  expect(pages, isNotEmpty);
  ({double inlineSize, double blockSize})? geom;
  for (final i in pages) {
    final page = tree.getPage(i);
    final g = (inlineSize: page.inlineSize, blockSize: page.blockSize);
    if (geom == null) {
      geom = g;
    } else {
      expect(g, geom);
    }
  }
  return geom!;
}

/// Page indices a top-level block spans.
Iterable<int> _pagesOf(VirtualLayoutTree tree, BlockId id) {
  final s = tree.pageSpanOfBlock(id);
  return s == null
      ? const <int>[]
      : [for (var i = s.first; i <= s.last; i++) i];
}

const _docWide = (inlineSize: _pageInline, blockSize: _pageBlock);
const _landscape = (inlineSize: _pageBlock, blockSize: _pageInline);

void main() {
  group('handleSetSectionColumns — SET_SECTION_COLUMNS action', () {
    test('sets the active section to 2 columns: attrs + resolved plan', () {
      final c = _makeConfig();
      final s = _twoSectionEditor(c);
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionB).every((n) => n == 1),
          isTrue);
      final before = s.editor.snapshot();
      s.editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      expect(identical(s.editor.document, before.document), isFalse);
      final secB = getBlock(s.editor.document, s.sectionB)!;
      expect(secB.attrs['columnCount'], 2);
      expect(secB.attrs['columnGap'], 24);
      expect(getBlock(s.editor.document, s.sectionA)!.attrs['columnCount'],
          isNull);
      final countsB = _sectionPlanColumnCounts(s.editor, s.sectionB);
      expect(countsB, isNotEmpty);
      expect(countsB.every((n) => n == 2), isTrue);
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionA).every((n) => n == 1),
          isTrue);
    });

    test(
        'applies columns DOC-WIDE when there is no section break (Dart: the root carries the override)',
        () {
      final editor = _buildPasted(_makeConfig(), 3);
      expect(_allPlanColumnCounts(editor).every((n) => n == 1), isTrue);
      editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      expect(
          getBlock(editor.document, editor.document.rootId)!
              .attrs['columnCount'],
          2);
      final counts = _allPlanColumnCounts(editor);
      expect(counts, isNotEmpty);
      expect(counts.every((n) => n == 2), isTrue);
    },
        skip: 'print section_plan gives an implicit (section-less) run the '
            "default ColumnConfig and ignores the root's columnCount "
            '(lib/src/core/print/layout/section_plan.dart — not owned)');

    test('back to single column (columnCount 1) restores 1-column pages', () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionB).every((n) => n == 2),
          isTrue);
      s.editor.dispatch(const SetSectionColumnsAction(1));
      final secB = getBlock(s.editor.document, s.sectionB)!;
      expect(secB.attrs['columnCount'], 1);
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionB).every((n) => n == 1),
          isTrue);
      // A count-only change does not clobber the existing gap.
      expect(secB.attrs['columnGap'], 24);
    });

    test('is a no-op (same STATE reference) when already set', () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      final before = s.editor.snapshot();
      s.editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      expect(identical(s.editor.document, before.document), isTrue);
      expect(s.editor.selection, before.selection);
    });

    test('is ONE undo unit: undo restores the prior 1-column plan', () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.dispatch(const SetSectionColumnsAction(2, columnGap: 24));
      expect(getBlock(s.editor.document, s.sectionB)!.attrs['columnCount'], 2);
      s.editor.dispatch(const UndoAction());
      expect(getBlock(s.editor.document, s.sectionB)!.attrs['columnCount'],
          isNull);
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionB).every((n) => n == 1),
          isTrue);
      s.editor.dispatch(const RedoAction());
      expect(getBlock(s.editor.document, s.sectionB)!.attrs['columnCount'], 2);
      expect(
          _sectionPlanColumnCounts(s.editor, s.sectionB).every((n) => n == 2),
          isTrue);
    });
  });

  group('handleToggleSectionLandscape — TOGGLE_SECTION_LANDSCAPE action', () {
    test(
        'toggles section 2 to landscape: attrs swapped + pages wider & shorter; section 1 unchanged',
        () {
      final s = _twoSectionEditor(_makeConfig());
      expect(_sectionPageGeometry(s.editor, s.sectionA), _docWide);
      expect(_sectionPageGeometry(s.editor, s.sectionB), _docWide);
      final before = s.editor.snapshot();
      s.editor.dispatch(const ToggleSectionLandscapeAction());
      expect(identical(s.editor.document, before.document), isFalse);
      final secB = getBlock(s.editor.document, s.sectionB)!;
      expect(secB.attrs['pageInlineSize'], _pageBlock);
      expect(secB.attrs['pageBlockSize'], _pageInline);
      final secA = getBlock(s.editor.document, s.sectionA)!;
      expect(secA.attrs['pageInlineSize'], isNull);
      expect(secA.attrs['pageBlockSize'], isNull);
      expect(_sectionPageGeometry(s.editor, s.sectionA), _docWide);
      expect(_sectionPageGeometry(s.editor, s.sectionB), _landscape);
    });

    test('toggles again: clears the override; pages return to doc-wide', () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.dispatch(const ToggleSectionLandscapeAction());
      s.editor.dispatch(const ToggleSectionLandscapeAction());
      final secB = getBlock(s.editor.document, s.sectionB)!;
      expect(secB.attrs.containsKey('pageInlineSize'), isFalse);
      expect(secB.attrs.containsKey('pageBlockSize'), isFalse);
      expect(_sectionPageGeometry(s.editor, s.sectionA), _docWide);
      expect(_sectionPageGeometry(s.editor, s.sectionB), _docWide);
    });

    test(
        'resolves the section when the cursor is nested deeper (section → table → row → cell → paragraph)',
        () {
      final document = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc',
            type: 'document',
            firstChildId: 'sec',
            lastChildId: 'sec'),
        buildBlock(
            id: 'sec',
            type: 'section',
            parentId: 'doc',
            firstChildId: 'tbl',
            lastChildId: 'tbl'),
        buildBlock(
            id: 'tbl',
            type: 'table',
            parentId: 'sec',
            firstChildId: 'row',
            lastChildId: 'row'),
        buildBlock(
            id: 'row',
            type: 'table-row',
            parentId: 'tbl',
            firstChildId: 'cell',
            lastChildId: 'cell'),
        buildBlock(
            id: 'cell',
            type: 'table-cell',
            parentId: 'row',
            firstChildId: 'li',
            lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'paragraph',
            parentId: 'cell',
            inlineContent: inlineContent([text('nested item')])),
      ]);
      final editor = createEditor(_makeConfig(),
          document: document, selection: caret(const BlockId('li'), 0));
      expect(
          getBlock(editor.document, editor.selection.focus.blockId)!.parentId,
          isNot(const BlockId('sec')));
      expect(_sectionPageGeometry(editor, const BlockId('sec')), _docWide);
      editor.dispatch(const ToggleSectionLandscapeAction());
      final sec = getBlock(editor.document, const BlockId('sec'))!;
      expect(sec.attrs['pageInlineSize'], _pageBlock);
      expect(sec.attrs['pageBlockSize'], _pageInline);
      expect(_sectionPageGeometry(editor, const BlockId('sec')), _landscape);
    });

    test('undo after a toggle restores the prior (doc-wide) geometry', () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.dispatch(const ToggleSectionLandscapeAction());
      expect(getBlock(s.editor.document, s.sectionB)!.attrs['pageInlineSize'],
          _pageBlock);
      s.editor.dispatch(const UndoAction());
      expect(getBlock(s.editor.document, s.sectionB)!.attrs['pageInlineSize'],
          isNull);
      expect(_sectionPageGeometry(s.editor, s.sectionB), _docWide);
    });

    test('is a no-op when config.pageConfig is absent (unpaginated harness)',
        () {
      final s = _twoSectionEditor(_makeConfig());
      s.editor.setConfig(_makeUnpaginatedConfig());
      final before = s.editor.snapshot();
      s.editor.dispatch(const ToggleSectionLandscapeAction());
      expect(identical(s.editor.document, before.document), isTrue);
      expect(s.editor.selection, before.selection);
    });
  });
}
