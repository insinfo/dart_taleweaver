// Parity port of the small `packages/core/src/editor/*.test.ts` suites:
// block-parent-lookup, typing-attrs, mapping-log, indent-container-width, edit.
//
// Divergence (accepted): no implicit final section — a top-level block's
// parent is the root itself.
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/editor/block_parent_lookup.dart';
import 'package:taleweaver/src/core/editor/edit.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/foreign_change.dart';
import 'package:taleweaver/src/core/editor/mapping_log.dart';
import 'package:taleweaver/src/core/editor/typing_attrs.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/ops/merge_block_attrs.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/document_builders.dart';
import 'support/editor_core_helpers.dart';

void main() {
  group('makeBlockParentLookup', () {
    test("returns a block's parent id from real Document", () {
      final document = buildDocument(rootId: 'root', blocks: [
        buildBlock(
            id: 'root',
            type: 'document',
            firstChildId: 'child',
            lastChildId: 'child'),
        buildBlock(id: 'child', type: 'paragraph', parentId: 'root'),
      ]);
      final parentOf = makeBlockParentLookup(document);
      // No implicit final section: the parent is the root.
      expect(parentOf(const BlockId('child')), const BlockId('root'));
    });

    test('returns null for an id not in the document', () {
      final document = buildDocument(
          rootId: 'root', blocks: [buildBlock(id: 'root', type: 'document')]);
      expect(makeBlockParentLookup(document)(const BlockId('does-not-exist')),
          isNull);
    });

    test('returns null for the root block (parentId === null)', () {
      final document = buildDocument(
          rootId: 'root', blocks: [buildBlock(id: 'root', type: 'document')]);
      expect(makeBlockParentLookup(document)(const BlockId('root')), isNull);
    });
  });

  group(
      "inheritedAttrsAt — an EMPTY paragraph types with its ¶'s character props",
      () {
    test("an emptied paragraph's caret takes the ¶'s markAttrs", () {
      final s = withTestAttrs(buildFlowDoc([
        const P('E', '', null, null, {'bold': true, 'fontSize': 18}),
      ]));
      expect(inheritedAttrsAt(s, pos(const BlockId('E'), 0)),
          {'bold': true, 'fontSize': 18});
    });

    test('a non-empty paragraph still inherits from its text', () {
      final s = withTestAttrs(buildDocument(rootId: 'doc', blocks: [
        buildBlock(
            id: 'doc', type: 'document', firstChildId: 'P', lastChildId: 'P'),
        buildBlock(
          id: 'P',
          type: 'paragraph',
          parentId: 'doc',
          inlineContent: inlineContent([
            text('ab', {'italic': true})
          ]),
          markAttrs: {'bold': true},
        ),
      ]));
      expect(inheritedAttrsAt(s, pos(const BlockId('P'), 0)), {'italic': true});
      expect(inheritedAttrsAt(s, pos(const BlockId('P'), 2)), {'italic': true});
    });
  });

  group('createMappingLog', () {
    test(
        'composes every transition since an older Document; unknown / '
        'restarted Documents map to null', () {
      final e = createEditor(config);
      e.dispatch(const InsertTextAction('Anna met Rosa'));
      final p = e.selection.focus.blockId;
      final log = createMappingLog(3);
      log.reset(e.document);
      final old = e.document;
      void apply(EditorAction action) {
        final prev = e.snapshot();
        e.dispatch(action);
        if (!identical(prev.document, e.document)) {
          log.record(prev.document, e.document, transitionMapping(prev, e));
        }
      }

      apply(SetSelectionAction(caret(p, 0)));
      apply(const InsertTextAction('So '));
      apply(const InsertTextAction('then '));
      final m = log.mappingFrom(old);
      expect(m?.map(pos(p, 9)).position, pos(p, 17)); // "Rosa"
      expect(log.mappingFrom(e.document)?.identity, isTrue);
      // Capacity 3: after two more edits the original Document has aged out.
      apply(const InsertTextAction('a'));
      apply(const InsertTextAction('b'));
      expect(log.mappingFrom(old), isNull);
      log.reset(e.document);
      expect(log.mappingFrom(old), isNull);
    });
  });

  group('containerWidth is a core editing input (#417 indent cap)', () {
    test(
        "clamps marginInlineStart so indent can't push content off the live "
        'containerWidth', () {
      final editor = createEditor(configWith(containerWidth: 1000));
      const maxIndent = 200 - 96; // MIN_INDENT_CONTENT_WIDTH = 96
      editor.dispatch(const SetContainerWidthAction(200));
      editor.dispatch(const InsertTextAction('hi'));
      final paraId = firstChildId(editor.document)!;
      for (var i = 0; i < 10; i++) {
        editor.dispatch(const IndentAction());
      }
      expect(getBlock(editor.document, paraId)?.attrs['marginInlineStart'],
          maxIndent);
    });
  });

  group('applyEdit', () {
    (Editor, BlockId) seeded() {
      final editor = stateWithText('hello');
      final id = firstChildId(editor.document)!;
      editor.history.beginCapture(selectionBefore: editor.selection);
      return (editor, id);
    }

    test(
        'commits a change as one undo entry carrying the selection before → '
        'after, and records it', () {
      final (editor, id) = seeded();
      final change = mergeBlockAttrs(editor.document, id, {
        'textAlign': 'center',
      });
      final after = caret(id, 1);
      final before = editor.internalFields.copy();
      applyEdit(editor, Edit(change: [change], selection: after));
      expect(identical(editor.document, change.document), isTrue);
      expect(identical(editor.selection, after), isTrue);
      expect(editor.lastDirtyIds, change.dirtyIds);
      expect(identical(editor.lastChange?.from, before.document), isTrue);

      editor.dispatch(const UndoAction());
      expect(getBlock(editor.document, id)?.attrs['textAlign'], isNull);
      expect(editor.selection.focus, before.selection.focus);
    });

    test(
        'null — or a change that leaves the document as it was — commits and '
        'records nothing', () {
      final (editor, id) = seeded();
      final before = editor.internalFields.copy();
      applyEdit(editor, null);
      expect(identical(editor.document, before.document), isTrue);
      expect(identical(editor.selection, before.selection), isTrue);
      expect(identical(editor.lastChange, before.lastChange), isTrue);
      expect(editor.lastDirtyIds, before.lastDirtyIds);

      final after = caret(id, 0);
      applyEdit(
          editor,
          Edit(change: [
            OperationResult(state: editor.document, dirtyIds: const {})
          ], selection: after));
      expect(identical(editor.document, before.document), isTrue);
      expect(identical(editor.lastChange, before.lastChange), isTrue);
      expect(identical(editor.selection, after), isTrue);
    });
    // 'an Editor is not an Edit': a TS compile-time (`@ts-expect-error`)
    // check; Dart's nominal typing makes it vacuous.
  });
}
