// Port of `editor/actions/indent.test.ts` (INDENT / OUTDENT).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/layout/mock_shaper.dart';
import 'package:taleweaver/src/core/print/layout/layout_box.dart';
import 'package:taleweaver/src/core/print/layout/layout_driver.dart';
import 'package:taleweaver/src/core/print/layout/page_box.dart';
import 'package:taleweaver/src/core/print/layout/page_config.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_actions_helpers.dart';

const _indentStep = 48;
const _minIndentContentWidth = 96;

Editor _makeEditor(State document, Selection selection) =>
    createEditor(config, document: document, selection: selection);

Object? _margin(Editor e, BlockId id) =>
    getBlock(e.document, id)!.attrs['marginInlineStart'];

Editor _typed() {
  final e = newEditor();
  e.dispatch(const InsertTextAction('hi'));
  return e;
}

void main() {
  group('handleIndent — INDENT / OUTDENT actions', () {
    test('INDENT on a fresh block: sets marginInlineStart to one step', () {
      final initial = _typed();
      final paraId = firstChildId(initial.document)!;
      expect(_margin(initial, paraId), isNull);
      final before = initial.snapshot();
      initial.dispatch(const IndentAction());
      expect(_margin(initial, paraId), _indentStep);
      expect(identical(initial.document, before.document), isFalse);
    });

    test('INDENT twice: accumulates to two steps', () {
      final editor = _typed();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const IndentAction());
      expect(_margin(editor, paraId), 48);
      editor.dispatch(const IndentAction());
      expect(_margin(editor, paraId), 96);
    });

    test(
        "INDENT caps at containerWidth - MIN_INDENT_CONTENT_WIDTH (can't push content off the page)",
        () {
      const maxIndent = 200 - _minIndentContentWidth; // 104
      final editor = _typed(); // containerWidth 200
      final paraId = firstChildId(editor.document)!;
      for (var i = 0; i < 10; i++) {
        editor.dispatch(const IndentAction());
      }
      expect(_margin(editor, paraId), maxIndent);
      editor.dispatch(const OutdentAction());
      expect(_margin(editor, paraId), maxIndent - _indentStep);
    });

    test('OUTDENT from one step: clears the attr (back to 0 / undefined)', () {
      final editor = _typed();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const IndentAction());
      expect(_margin(editor, paraId), 48);
      editor.dispatch(const OutdentAction());
      expect(
          getBlock(editor.document, paraId)!
              .attrs
              .containsKey('marginInlineStart'),
          isFalse);
    });

    test(
        'OUTDENT from 0: no-op (clamped — same editor reference via the identity guard)',
        () {
      final initial = _typed();
      final paraId = firstChildId(initial.document)!;
      expect(_margin(initial, paraId), isNull);
      final before = initial.snapshot();
      initial.dispatch(const OutdentAction());
      expect(identical(initial.document, before.document), isTrue);
      expect(initial.lastDirtyIds, isNull);
    });

    test(
        'multi-block selection: paragraphs each +1 step; list-items are SKIPPED (I5)',
        () {
      final doc = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'p0', lastChildId: 'p2'),
        buildBlock(
            id: 'p0',
            type: 'paragraph',
            parentId: 'doc',
            nextSiblingId: 'sec',
            inlineContent: inlineContent([text('p0')])),
        buildBlock(
            id: 'sec',
            type: 'section',
            parentId: 'doc',
            prevSiblingId: 'p0',
            nextSiblingId: 'p2',
            firstChildId: 'li',
            lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'sec',
            attrs: {'listId': 'L1', 'listLevel': 0, 'marginInlineStart': 48},
            inlineContent: inlineContent([text('li')])),
        buildBlock(
            id: 'p2',
            type: 'paragraph',
            parentId: 'doc',
            prevSiblingId: 'sec',
            inlineContent: inlineContent([text('p2')])),
      ]);
      final editor = _makeEditor(
          doc, span(const BlockId('p0'), 0, const BlockId('p2'), 2));
      editor.dispatch(const IndentAction());
      expect(_margin(editor, const BlockId('p0')), 48);
      expect(_margin(editor, const BlockId('p2')), 48);
      expect(_margin(editor, const BlockId('li')), 48);
      expect(_margin(editor, const BlockId('sec')), isNull);
    });

    test(
        'INDENT on a collapsed caret IN a list-item is a no-op (list-items are skipped)',
        () {
      final doc = buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'li', lastChildId: 'li'),
        buildBlock(
            id: 'li',
            type: 'list-item',
            parentId: 'doc',
            attrs: {'listId': 'L1'},
            inlineContent: inlineContent([text('item')])),
      ]);
      final editor = _makeEditor(doc, caret(const BlockId('li'), 0));
      final before = editor.snapshot();
      editor.dispatch(const IndentAction());
      expect(identical(editor.document, before.document), isTrue);
      expect(editor.selection, before.selection);
      expect(_margin(editor, const BlockId('li')), isNull);
    });

    test('preserves the selection (indent does not move the caret)', () {
      final initial = _typed();
      final paraId = firstChildId(initial.document)!;
      initial.dispatch(SetSelectionAction(span(paraId, 0, paraId, 2)));
      final before = initial.snapshot();
      initial.dispatch(const IndentAction());
      expect(initial.selection, before.selection);
    });

    test('undo restores the prior indent', () {
      final editor = _typed();
      final paraId = firstChildId(editor.document)!;
      editor.dispatch(const IndentAction());
      expect(_margin(editor, paraId), 48);
      editor.dispatch(const IndentAction());
      expect(_margin(editor, paraId), 96);
      editor.dispatch(const UndoAction());
      expect(_margin(editor, paraId), 48);
    });

    test(
        'a list-item composes its level padding with a user marginInlineStart in layout',
        () {
      LayoutBox? find(LayoutBox box, String key) {
        if (box.key == key) return box;
        final children = switch (box) {
          PageBox(:final children) || BlockBox(:final children) => children,
          _ => const <LayoutBox>[],
        };
        for (final c in children) {
          final f = find(c, key);
          if (f != null) return f;
        }
        return null;
      }

      LayoutBox listItemBox(int? margin) {
        final doc = buildDocument(rootId: 'doc', blocks: [
          buildBlock(
              id: 'doc',
              type: 'document',
              firstChildId: 'li',
              lastChildId: 'li'),
          buildBlock(
              id: 'li',
              type: 'list-item',
              parentId: 'doc',
              attrs: {
                'listId': 'L1',
                'listLevel': 1,
                if (margin != null) 'marginInlineStart': margin
              },
              inlineContent: inlineContent([text('x')])),
        ]);
        final pages = createLayoutDriver(LayoutConfig(
          pageConfig: const PrintLayoutConfig(
            pageSize: PrintPageSize(200, 400),
            margins: PrintPageMargins(top: 0, right: 0, bottom: 0, left: 0),
          ),
          shaper: createMockShaper(8, 16),
          registry: createDefaultComponentRegistry(),
        )).layout(doc);
        final box = find(pages.first, 'li');
        if (box == null) throw StateError('no list-item box');
        return box;
      }

      final base = listItemBox(null);
      final indented = listItemBox(48);
      expect(base.usedStyle['paddingInlineStart'] as num, greaterThan(0));
      expect(indented.usedStyle['paddingInlineStart'],
          base.usedStyle['paddingInlineStart'] as num);
      expect(base.x, 0);
      expect(indented.x, 48);
    });
  });
}
