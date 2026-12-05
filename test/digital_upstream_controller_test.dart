import 'package:test/test.dart';
import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/digital_controller.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/editor/extensions.dart';
import 'package:taleweaver/src/core/editor/find_session.dart';
import 'package:taleweaver/src/core/editor/proposals.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/comments.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

Document _docWithParagraphs(List<String> texts, IdAllocator alloc) {
  return buildDocumentFromTree(
    ContainerBlockNode(
      type: 'document',
      attrs: const {},
      children: [
        for (final t in texts)
          LeafBlockNode(
            type: 'paragraph',
            attrs: const {},
            inlineContent: t.isEmpty
                ? InlineContent.empty
                : InlineContent([TextItem(text: t)]),
          ),
      ],
    ),
    const {},
    alloc,
  );
}

String _blockText(Document doc, BlockId id) {
  final block = getBlock(doc, id);
  if (block?.inlineContent == null) return '';
  return block!.inlineContent!.items
      .whereType<TextItem>()
      .map((t) => t.text)
      .join();
}

void main() {
  group('DigitalController lifecycle', () {
    test('wraps mutable Editor, subscribes, dispatches, and disposes cleanly',
        () {
      final alloc = createTestAllocator('lc');
      final doc = _docWithParagraphs(['Hello'], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(
        const EditorConfig(),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 5),
          focus: Position(blockId: p0, offset: 5),
        ),
      );
      final controller = createDigitalController(editor);

      var notifications = 0;
      final unsubscribe = controller.subscribe(() => notifications++);

      controller.dispatch(const InsertTextAction(' world'));
      expect(_blockText(controller.editor.document, p0), 'Hello world');
      expect(notifications, 1);

      // Unsubscribe stops further notifications.
      unsubscribe();
      controller.dispatch(const InsertTextAction('!'));
      expect(_blockText(controller.editor.document, p0), 'Hello world!');
      expect(notifications, 1);

      // Dispose is idempotent and blocks further dispatches.
      controller.dispose();
      controller.dispose();
      expect(controller.isDisposed, isTrue);
      controller.dispatch(const InsertTextAction(' ignored'));
      expect(_blockText(controller.editor.document, p0), 'Hello world!');
    });

    test(
        'setEditor switches editor, resets layers/find/anchors, and is no-op for same instance',
        () {
      final alloc = createTestAllocator('se');
      final doc1 = _docWithParagraphs(['alpha beta'], alloc);
      final p1 = iterateLeafBlocksInDocumentOrder(doc1).first.id;
      final editor1 = createEditor(const EditorConfig(), document: doc1);
      final controller = createDigitalController(editor1);

      var notifications = 0;
      controller.subscribe(() => notifications++);

      controller.setDecorations([
        InlineDecoration(
          id: 'd1',
          from: Position(blockId: p1, offset: 0),
          to: Position(blockId: p1, offset: 5),
        ),
      ]);
      controller.findStart('alpha');
      final anchor = controller.createAnchor(
        Position(blockId: p1, offset: 0),
        to: Position(blockId: p1, offset: 5),
      )!;
      expect(controller.decorations.decorations, hasLength(1));
      expect(controller.findStatus().total, 1);
      expect(anchor.deleted, isFalse);

      final countBeforeSame = notifications;
      controller.setEditor(editor1);
      expect(notifications, countBeforeSame);

      final doc2 = _docWithParagraphs(['gamma'], alloc);
      final editor2 = createEditor(const EditorConfig(), document: doc2);
      controller.setEditor(editor2);

      expect(identical(controller.editor, editor2), isTrue);
      expect(controller.decorations.decorations, isEmpty);
      expect(
          controller.findStatus(), const FindStatus(total: 0, activeIndex: -1));
      expect(anchor.deleted, isTrue);
      expect(notifications, greaterThan(countBeforeSame));

      // Dispatches on old editor no longer notify controller.
      final countAfterSwitch = notifications;
      editor1.dispatch(const InsertTextAction('old'));
      expect(notifications, countAfterSwitch);

      controller.dispose();
    });
  });

  group('Extensions, commands, keybindings & Escape gating', () {
    test(
        'runCommand and handleKeyBinding honor extensions, null unbinding, and defaults',
        () {
      final alloc = createTestAllocator('ext');
      final doc = _docWithParagraphs(['Hello'], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      var customRuns = 0;

      final extensions = EditorExtensions(
        commands: {
          'shout': (editor, [dispatch]) {
            customRuns++;
            dispatch?.call(const InsertTextAction('!'));
            return true;
          },
        },
        keymap: {
          'Mod-k': const KeyBinding.named('shout'),
          'Mod-b': null, // explicitly unbind default bold
        },
      );

      final editor = createEditor(
        EditorConfig(extensions: extensions),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 0),
          focus: Position(blockId: p0, offset: 5),
        ),
      );
      final controller = createDigitalController(editor);

      expect(controller.runCommand('shout'), isTrue);
      expect(customRuns, 1);
      expect(controller.runCommand('unknown'), isFalse);

      // Custom keybinding runs command.
      expect(
        controller.handleKeyBinding(
          const KeyEventLike(key: 'k', ctrlKey: true),
        ),
        isTrue,
      );
      expect(customRuns, 2);

      // Explicitly unbound Mod-b is claimed/blocked without toggling bold.
      controller.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: p0, offset: 0),
        focus: Position(blockId: p0, offset: 2),
      )));
      expect(
        controller.handleKeyBinding(
          const KeyEventLike(key: 'b', ctrlKey: true),
        ),
        isTrue,
      );
      final itemsAfterBlockedBold =
          getBlock(controller.editor.document, p0)!.inlineContent!.items;
      expect(
          itemsAfterBlockedBold.every((i) => i.attrs['bold'] != true), isTrue);

      // Unoverridden default Mod-i still toggles italic.
      expect(
        controller.handleKeyBinding(
          const KeyEventLike(key: 'i', ctrlKey: true),
        ),
        isTrue,
      );
      final itemsAfterItalic =
          getBlock(controller.editor.document, p0)!.inlineContent!.items;
      expect(itemsAfterItalic.any((i) => i.attrs['italic'] == true), isTrue);

      controller.dispose();
    });

    test(
        'Escape is gated by escapeWouldChange (ignored when idle, claimed on active trigger)',
        () {
      final alloc = createTestAllocator('esc');
      final doc = _docWithParagraphs([''], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(
        const EditorConfig(
          extensions: EditorExtensions(
            triggers: [TriggerSpec(id: 'mention', text: '@')],
          ),
        ),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 0),
          focus: Position(blockId: p0, offset: 0),
        ),
      );
      final controller = createDigitalController(editor);

      // Nothing to dismiss -> Escape returns false (not claimed).
      expect(
        controller.handleKeyBinding(const KeyEventLike(key: 'Escape')),
        isFalse,
      );

      // Open a trigger by typing `@al`.
      controller.dispatch(const InsertTextAction('@al', userInput: true));
      expect(controller.editor.activeTrigger?.id, 'mention');

      // Now Escape would change state -> claimed and clears activeTrigger.
      expect(
        controller.handleKeyBinding(const KeyEventLike(key: 'Escape')),
        isTrue,
      );
      expect(controller.editor.activeTrigger, isNull);

      controller.dispose();
    });
  });

  group('FindSession & Replace', () {
    test(
        'findStart, findNext, findPrev, replaceActive, replaceAll, and findClose',
        () {
      final alloc = createTestAllocator('find');
      final doc = _docWithParagraphs(['foo bar foo baz foo'], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(const EditorConfig(), document: doc);
      final controller = createDigitalController(editor);

      expect(
        controller.findStart('foo'),
        const FindStatus(total: 3, activeIndex: 0),
      );
      expect(controller.mergedDecorations.decorations, hasLength(3));

      expect(controller.findNext(), const FindStatus(total: 3, activeIndex: 1));
      expect(controller.findPrev(), const FindStatus(total: 3, activeIndex: 0));

      final afterOne = controller.replaceActive('qux');
      expect(afterOne.total, 2);
      expect(_blockText(controller.editor.document, p0), 'qux bar foo baz foo');

      final afterAll = controller.replaceAll('Z');
      expect(afterAll, const FindStatus(total: 0, activeIndex: -1));
      expect(_blockText(controller.editor.document, p0), 'qux bar Z baz Z');

      controller.findClose();
      expect(controller.mergedDecorations.decorations, isEmpty);

      controller.dispose();
    });
  });

  group('DecorationLayers, Versioning, Anchors & Proposals', () {
    test('setDecorations maps through edits and supports basedOn older version',
        () {
      final alloc = createTestAllocator('dec');
      final doc = _docWithParagraphs(['Hello world'], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(
        const EditorConfig(),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 0),
          focus: Position(blockId: p0, offset: 0),
        ),
      );
      final controller = createDigitalController(editor);
      final v0 = controller.version;

      controller.dispatch(const InsertTextAction('>>> '));
      expect(_blockText(controller.editor.document, p0), '>>> Hello world');

      // Map position from v0 -> current.
      final mapped = controller.mapPosition(
        Position(blockId: p0, offset: 6),
        v0,
      );
      expect(mapped, isNotNull);
      expect(mapped!.position, Position(blockId: p0, offset: 10));
      expect(mapped.deleted, isFalse);

      // Async decoration computed against v0 gets mapped to current offsets.
      controller.setDecorations(
        [
          InlineDecoration(
            id: 'word',
            from: Position(blockId: p0, offset: 6),
            to: Position(blockId: p0, offset: 11),
          ),
        ],
        basedOn: v0,
      );
      final live =
          controller.decorations.decorations.single as InlineDecoration;
      expect(live.from.offset, 10);
      expect(live.to.offset, 15);

      // Comment, suggestion highlight, and suggestion styles setters work cleanly.
      controller.setCommentHighlights(const [
        CommentHighlight(commentId: CommentId('c1'), active: true),
      ]);
      controller.clearCommentHighlights();
      controller.setSuggestionHighlights(const [
        SuggestionHighlight(suggestionId: SuggestionId('s1'), active: true),
      ]);
      controller.clearSuggestionHighlights();
      controller.setSuggestionStyles((_) => null);

      controller.dispose();
    });

    test('createAnchor tracks edits and propose creates a suggestion group',
        () async {
      final alloc = createTestAllocator('anc');
      final doc = _docWithParagraphs(['Hello world'], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(
        const EditorConfig(),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 0),
          focus: Position(blockId: p0, offset: 0),
        ),
      );
      final controller = createDigitalController(editor);

      final anchor = controller.createAnchor(
        Position(blockId: p0, offset: 6),
        to: Position(blockId: p0, offset: 11),
      )!;
      controller.dispatch(const InsertTextAction('Oh, '));
      expect(anchor.from, Position(blockId: p0, offset: 10));
      expect(anchor.to, Position(blockId: p0, offset: 15));
      expect(anchor.deleted, isFalse);
      expect(anchor.changed, isFalse);

      final result = await controller.propose(Proposal(
        groupId: newSuggestionGroupId(),
        author: 'reviewer',
        edits: [
          ProposedReplaceEdit(
            from: anchor.from,
            to: anchor.to,
            text: 'Dart',
          ),
        ],
      ));
      expect(result.ok, isTrue);

      controller.dispose();
      final afterDispose = await controller.propose(Proposal(
        groupId: newSuggestionGroupId(),
        author: 'reviewer',
        edits: const [],
      ));
      expect(afterDispose.ok, isFalse);
      expect(afterDispose.reason, 'rejected');
    });
  });

  group('SelectedParagraphsTracker integration', () {
    test('tracks covered paragraph IDs across multi-paragraph selections', () {
      final alloc = createTestAllocator('sp');
      final doc = _docWithParagraphs(['First', 'Second', 'Third'], alloc);
      final leaves = iterateLeafBlocksInDocumentOrder(doc).toList();
      final p0 = leaves[0].id;
      final p1 = leaves[1].id;
      final p2 = leaves[2].id;
      final editor = createEditor(
        const EditorConfig(),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 0),
          focus: Position(blockId: p0, offset: 0),
        ),
      );
      final controller = createDigitalController(editor);

      expect(controller.selectedParagraphIds, isEmpty);

      controller.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: p0, offset: 2),
        focus: Position(blockId: p2, offset: 3),
      )));
      expect(controller.selectedParagraphIds, {p0, p1});

      controller.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: p1, offset: 1),
        focus: Position(blockId: p1, offset: 1),
      )));
      expect(controller.selectedParagraphIds, isEmpty);

      controller.dispose();
    });
  });

  group('Rich 3-flavor clipboard helpers & PasteAction', () {
    test(
        'copyPayload and pastePayload round-trip rich HTML/clip with undo & suggesting mode',
        () {
      final alloc = createTestAllocator('cb');
      final doc = _docWithParagraphs(['Hello '], alloc);
      final p0 = iterateLeafBlocksInDocumentOrder(doc).first.id;
      final editor = createEditor(
        const EditorConfig(),
        document: doc,
        selection: Selection(
          anchor: Position(blockId: p0, offset: 6),
          focus: Position(blockId: p0, offset: 6),
        ),
      );
      final controller = createDigitalController(editor);

      // Paste rich HTML via PasteAction using default dartHtmlParser.
      controller.pastePayload(
        html: '<p><strong>Dart</strong></p>',
        text: 'Dart',
      );
      expect(_blockText(controller.editor.document, p0), 'Hello Dart');
      final items =
          getBlock(controller.editor.document, p0)!.inlineContent!.items;
      expect(
        items.whereType<TextItem>().any(
              (t) => t.text == 'Dart' && t.attrs['bold'] == true,
            ),
        isTrue,
      );

      // Undo reverts the PasteAction cleanly.
      controller.dispatch(const UndoAction());
      expect(_blockText(controller.editor.document, p0), 'Hello ');
      controller.dispatch(const RedoAction());
      expect(_blockText(controller.editor.document, p0), 'Hello Dart');

      // Copy 3-flavor payload and paste into a suggesting-mode editor.
      controller.dispatch(SetSelectionAction(Selection(
        anchor: Position(blockId: p0, offset: 6),
        focus: Position(blockId: p0, offset: 10),
      )));
      final copied = controller.copyPayload(allocator: alloc);
      expect(copied.plainText, 'Dart');
      expect(copied.html, contains('<strong>Dart</strong>'));
      expect(copied.clip, isNotEmpty);

      final sugDoc = _docWithParagraphs(['Hi '], alloc);
      final sp0 = iterateLeafBlocksInDocumentOrder(sugDoc).first.id;
      final sugEditor = createEditor(
        const EditorConfig(suggestingAuthor: 'alice'),
        document: sugDoc,
        selection: Selection(
          anchor: Position(blockId: sp0, offset: 3),
          focus: Position(blockId: sp0, offset: 3),
        ),
      );
      final sugController = createDigitalController(sugEditor);
      sugController.pastePayload(
        clip: copied.clip,
        html: copied.html,
        text: copied.plainText,
      );
      final sugItems =
          getBlock(sugController.editor.document, sp0)!.inlineContent!.items;
      expect(
        sugItems.whereType<TextItem>().any(
              (t) =>
                  t.text == 'Dart' &&
                  t.attrs['insertionSuggestionId'] is String,
            ),
        isTrue,
      );

      controller.dispose();
      sugController.dispose();
    });
  });
}
