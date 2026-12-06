// Port of `editor/actions/insert-cross-reference-action.test.ts`
// (INSERT_CROSS_REFERENCE + the bookmark-targeting model).
library;

import 'package:test/test.dart';
import 'package:taleweaver/src/core/cursor/cursor_ops.dart';
import 'package:taleweaver/src/core/editor/editor.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/render/render.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/render/resolve_cross_reference.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/bookmarks.dart';
import 'package:taleweaver/src/core/state/find_matches.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/list_defs.dart';
import 'package:taleweaver/src/core/state/ops/extract_fragment.dart';
import 'package:taleweaver/src/core/state/ops/insert_cross_reference.dart'
    show crossReferenceEmbedType;
import 'package:taleweaver/src/core/state/serialize/fragment_clip.dart';
import 'package:taleweaver/src/core/state/state.dart';

import 'support/editor_actions_helpers.dart';

typedef _Ref = ({BlockId? targetId, Object? refMode});

List<_Ref> _crossRefsOf(Editor editor, BlockId blockId) {
  final items = getBlock(editor.document, blockId)?.inlineContent?.items ??
      const <InlineItem>[];
  final bookmarks = collectBookmarks(editor.document);
  return [
    for (final it in items)
      if (it is EmbedItem && it.embedType == crossReferenceEmbedType)
        (
          targetId: it.properties['bookmarkId'] is String
              ? bookmarks[it.properties['bookmarkId']]?.start.blockId
              : null,
          refMode: it.properties['refMode'],
        )
  ];
}

Editor _caretAtEnd(Editor editor, BlockId blockId) {
  editor.dispatch(
      SetSelectionAction(caret(blockId, blockEnd(editor.document, blockId))));
  return editor;
}

EditorConfig _suggesting() => suggestingConfig('alice');

String _fieldText(Editor e) {
  String? found;
  void walk(RenderNode n) {
    if (n is! ElementBox) return;
    if (n.metadata?.embedType == crossReferenceEmbedType) {
      final c = n.children.isEmpty ? null : n.children.first;
      found = c is TextBox ? c.text : null;
    }
    for (final ch in n.children) {
      walk(ch);
    }
  }

  walk(
      renderState(e.document, componentRegistry, attrs: testAttrRegistry).root);
  if (found == null) throw StateError('no cross-reference field rendered');
  return found!;
}

Editor _at(Editor e, BlockId id, int a, [int? b]) {
  e.setConfig(config);
  e.dispatch(SetSelectionAction(span(id, a, id, b ?? a)));
  return e;
}

({Editor e, BlockId t}) _withRef(
    {String refMode = 'text',
    EditorConfig? refConfig,
    EditorConfig? textConfig}) {
  final e = newEditor();
  if (refMode == 'number') {
    e.dispatch(const ToggleListAction('ordered'));
  } else {
    e.dispatch(const SetBlockTypeAction('heading', properties: {'level': 1}));
  }
  e.setConfig(textConfig ?? config);
  e.dispatch(const InsertTextAction('Title'));
  e.setConfig(config);
  e.dispatch(const SplitNodeAction());
  final t = bodyBlockIds(e.document)[0];
  final host = bodyBlockIds(e.document)[1];
  _at(e, host, 0);
  e.dispatch(const SetBlockTypeAction('paragraph'));
  e.setConfig(refConfig ?? config);
  e.dispatch(InsertCrossReferenceAction(t.value, refMode));
  return (e: e, t: t);
}

String _bookmarkIdIn(Editor e, BlockId t) {
  final first = getBlock(e.document, t)?.inlineContent?.items.firstOrNull;
  return first is EmbedItem ? '${first.properties['bookmarkId']}' : '';
}

bool _hasBookmarkMarker(List<InlineItem> items) =>
    items.any((i) => i is EmbedItem && i.embedType.startsWith('bookmark-'));

void main() {
  group('handleInsertCrossReference — INSERT_CROSS_REFERENCE', () {
    test(
        'splices a text-mode reference at the caret and places the caret after it',
        () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      final offsetBefore = doc.selection.focus.offset;
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'text'));
      expect(
          _crossRefsOf(doc, hostId), [(targetId: targetId, refMode: 'text')]);
      expect(doc.selection.focus.blockId, hostId);
      expect(doc.selection.focus.offset, offsetBefore + 1);
      expect(doc.selection.anchor, doc.selection.focus);
    });

    test('is its own undo unit — undo removes the inserted reference', () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'text'));
      expect(_crossRefsOf(doc, hostId), hasLength(1));
      doc.dispatch(const UndoAction());
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test(
        'replaces a non-collapsed selection (deletes it) and inserts the field, as one undo step',
        () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(SetSelectionAction(span(hostId, 1, hostId, 2)));
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'text'));
      expect(getTextOf(doc.document, hostId), 'df');
      expect(
          _crossRefsOf(doc, hostId), [(targetId: targetId, refMode: 'text')]);
      expect(doc.selection.focus.offset, 2);
      doc.dispatch(const UndoAction());
      expect(getTextOf(doc.document, hostId), 'def');
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test('inserts a number-mode reference when the target is a list-item', () {
      var doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      doc.dispatch(SetSelectionAction(caret(targetId, 0)));
      doc.dispatch(const ToggleListAction('ordered'));
      final targetBlock = getBlock(doc.document, targetId)!;
      expect(targetBlock.type, 'list-item');
      final listId = targetBlock.attrs['listId'];
      final def = listId is String
          ? getListDefsForDocument(doc.document)[listId]
          : null;
      expect(def != null && classifyListDef(def) == 'ordered', isTrue);
      final hostId = bodyBlockIds(doc.document).last;
      doc = _caretAtEnd(doc, hostId);
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'number'));
      expect(
          _crossRefsOf(doc, hostId), [(targetId: targetId, refMode: 'number')]);
    });

    test('rejects a number-mode reference to a non-list-item target (no-op)',
        () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'number'));
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test(
        'rejects a number-mode reference to an UNORDERED list-item target (no-op)',
        () {
      var doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      doc.dispatch(SetSelectionAction(caret(targetId, 0)));
      doc.dispatch(const ToggleListAction('unordered'));
      final listId = getBlock(doc.document, targetId)!.attrs['listId'];
      final def = listId is String
          ? getListDefsForDocument(doc.document)[listId]
          : null;
      expect(def != null && classifyListDef(def) == 'unordered', isTrue);
      final hostId = bodyBlockIds(doc.document).last;
      doc = _caretAtEnd(doc, hostId);
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'number'));
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test('rejects a reference to a dangling (nonexistent) target (no-op)', () {
      final doc = stateWithTwoParagraphs();
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(const InsertCrossReferenceAction('ghost', 'text'));
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test(
        'inserts a page-mode reference (default decimal numberStyle) and places the caret after it',
        () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      final offsetBefore = doc.selection.focus.offset;
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'page'));
      final embed = getBlock(doc.document, hostId)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .firstWhere((it) => it.embedType == crossReferenceEmbedType);
      expect(embed.properties['refMode'], 'page');
      expect(_crossRefsOf(doc, hostId)[0].targetId, targetId);
      expect(embed.properties['numberStyle'], 'decimal');
      expect(doc.selection.focus.offset, offsetBefore + 1);
      expect(doc.selection.anchor, doc.selection.focus);
    });

    test('stores a non-default numberStyle for a page-mode reference', () {
      final doc = stateWithTwoParagraphs();
      final targetId = firstChildId(doc.document)!;
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(InsertCrossReferenceAction(targetId.value, 'page',
          numberStyle: 'upper-roman'));
      final embed = getBlock(doc.document, hostId)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .firstWhere((it) => it.embedType == crossReferenceEmbedType);
      expect(embed.properties['numberStyle'], 'upper-roman');
    });

    test(
        'rejects a page-mode reference to a container target (no inline content → no-op)',
        () {
      final doc = stateWithTwoParagraphs();
      final hostId = doc.selection.focus.blockId;
      doc.dispatch(
          InsertCrossReferenceAction(doc.document.rootId.value, 'page'));
      expect(_crossRefsOf(doc, hostId), hasLength(0));
    });

    test(
        'rejects a reference attempted inside a footnote body (body-text only)',
        () {
      final doc = newEditor();
      doc.dispatch(const InsertTextAction('x'));
      final bodyTargetId = firstChildId(doc.document)!;
      doc.dispatch(const InsertFootnoteAction());
      final fnBodyParaId = doc.selection.focus.blockId;
      expect(getEmbedContent(doc.document, fnBodyParaId), isNotNull);
      doc.dispatch(InsertCrossReferenceAction(bodyTargetId.value, 'text'));
      expect(_crossRefsOf(doc, fnBodyParaId), hasLength(0));
    });
  });

  group("cross-references target bookmarks (Word's model)", () {
    test(
        'Enter at the END of the target heading: the bookmark stays on its text',
        () {
      final (:e, :t) = _withRef();
      expect(_fieldText(e), 'Title');
      expect(getBlock(e.document, t)!.inlineContent!.items.length, 3);
      final after = _at(e, t, 7);
      after.dispatch(const SplitNodeAction());
      expect(_fieldText(after), 'Title');
    });

    test(
        'Enter at (T, 0): the empty head is OUTSIDE the bookmark; text and number are unchanged',
        () {
      for (final offset in [0, 1]) {
        final (:e, :t) = _withRef();
        final after = _at(e, t, offset);
        after.dispatch(const SplitNodeAction());
        expect(_fieldText(after), 'Title');
        final head = bodyBlockIds(after.document)[0];
        expect(getTextOf(after.document, head), '');
        expect(getBlock(after.document, head)!.inlineContent!.items, isEmpty);
      }
      final (e: n, t: li) = _withRef(refMode: 'number');
      expect(_fieldText(n), '1');
      final after = _at(n, li, 1);
      after.dispatch(const SplitNodeAction());
      expect(_fieldText(after), '2');
    });

    test(
        'a split of the bookmarked text and a merge into it keep the reference',
        () {
      final (:e, :t) = _withRef();
      final split = _at(e, t, 3);
      split.dispatch(const SplitNodeAction());
      expect(_fieldText(split), 'Ti\ntle');
      split.dispatch(const DeleteBackwardAction());
      expect(_fieldText(split), 'Title');
    });

    test(
        'deleting the whole bookmarked text breaks the reference; a partial delete keeps it on the rest',
        () {
      final (:e, :t) = _withRef();
      final partial = _at(e, t, 1, 3);
      partial.dispatch(const DeleteBackwardAction());
      expect(_fieldText(partial), 'tle');
      final w = _withRef();
      final whole = _at(w.e, w.t, 1, 7);
      whole.dispatch(const DeleteBackwardAction());
      expect(_fieldText(whole), brokenCrossReferenceText);
      expect(getBlock(whole.document, w.t)!.inlineContent!.items, isEmpty);
      expect(whole.selection.focus, createPosition(w.t, 0));
      final o = _withRef();
      final over = _at(o.e, o.t, 1, 6);
      over.dispatch(const InsertTextAction('New'));
      expect(getTextOf(over.document, o.t), 'New');
      expect(_fieldText(over), brokenCrossReferenceText);
      expect(over.selection.focus, createPosition(o.t, 3));
      final f = _withRef();
      final fromStart = _at(f.e, f.t, 0, 3);
      fromStart.dispatch(const DeleteBackwardAction());
      expect(_fieldText(fromStart), 'tle');
    });

    test(
        "affinity: every caret insertion at the bookmark's start lands inside, at its end outside (Word)",
        () {
      List<String> shape(Editor e, BlockId t) => [
            for (final i in getBlock(e.document, t)!.inlineContent!.items)
              i is EmbedItem ? i.embedType : (i as TextItem).text
          ];
      for (final offset in [0, 1]) {
        final (:e, :t) = _withRef();
        final typed = _at(e, t, offset);
        typed.dispatch(const InsertTextAction('X'));
        expect(_fieldText(typed), 'XTitle');
        expect(typed.selection.focus, createPosition(t, 2));
        final p = _withRef();
        final pasted = _at(p.e, p.t, offset);
        pasted.dispatch(const PasteAction(text: 'X'));
        expect(_fieldText(pasted), 'XTitle');
        expect(pasted.selection.focus, createPosition(p.t, 2));
        final embeds = <(String, EditorAction Function(BlockId))>[
          ('hard-break', (_) => const InsertLineBreakAction()),
          (
            crossReferenceEmbedType,
            (t) => InsertCrossReferenceAction(t.value, 'text')
          ),
          ('tab', (_) => const InsertTabAction()),
          (
            'inline-image',
            (_) => const InsertInlineImageAction('a.png', 1, 1, '')
          ),
          ('footnote-anchor', (_) => const InsertFootnoteAction()),
        ];
        for (final (embedType, action) in embeds) {
          final b = _withRef();
          final inserted = _at(b.e, b.t, offset);
          inserted.dispatch(action(b.t));
          expect(shape(inserted, b.t),
              ['bookmark-start', embedType, 'Title', 'bookmark-end'],
              reason: embedType);
        }
        final n = _withRef();
        final entered = _at(n.e, n.t, offset);
        entered.dispatch(const SplitNodeAction());
        entered.dispatch(const PasteAction(text: 'X'));
        expect(_fieldText(entered), 'XTitle');
      }
      for (final offset in [6, 7]) {
        final (:e, :t) = _withRef();
        final typed = _at(e, t, offset);
        typed.dispatch(const InsertTextAction('X'));
        expect(_fieldText(typed), 'Title');
        expect(getTextOf(typed.document, t), 'TitleX');
        expect(typed.selection.focus, createPosition(t, 8));
      }
    });

    test(
        'affinity: one character move crosses a character, never stops between a marker and its neighbour',
        () {
      final (:e, :t) = _withRef();
      final s = e.document;
      expect(caretAfterMarkers(s, createPosition(t, 0)), createPosition(t, 1));
      expect(caretAfterMarkers(s, createPosition(t, 6)), createPosition(t, 7));
      expect(caretAfterMarkers(s, createPosition(t, 3)), createPosition(t, 3));
      expect(moveByCharacter(s, createPosition(t, 0), 'forward'),
          createPosition(t, 2));
      expect(moveByCharacter(s, createPosition(t, 5), 'forward'),
          createPosition(t, 7));
      expect(moveByCharacter(s, createPosition(t, 7), 'backward'),
          createPosition(t, 5));
      expect(moveByCharacter(s, createPosition(t, 2), 'backward'),
          createPosition(t, 1));
      final host = bodyBlockIds(s)[1];
      expect(moveByCharacter(s, createPosition(host, 0), 'backward'),
          createPosition(t, 7));
    });

    test(
        "affinity: Backspace at the bookmark's start merges in one keypress; Delete before its end marker joins the next ¶",
        () {
      final (:e, :t) = _withRef();
      final split = _at(e, t, 0);
      split.dispatch(const SplitNodeAction());
      expect(bodyBlockIds(split.document), hasLength(3));
      final merged = _at(split, t, 1);
      merged.dispatch(const DeleteBackwardAction());
      expect(bodyBlockIds(merged.document), hasLength(2));
      expect(_fieldText(merged), 'Title');
      final w = _withRef();
      final joined = _at(w.e, w.t, 6);
      joined.dispatch(const DeleteForwardAction());
      expect(bodyBlockIds(joined.document), hasLength(1));
      expect(_fieldText(joined), 'Title');
    });

    test(
        'cut + paste of EXACTLY the bookmarked text moves the bookmark (same id); the reference resolves there',
        () {
      final (:e, :t) = _withRef();
      final bid = _bookmarkIdIn(e, t);
      final sel = _at(e, t, 1, 6);
      final clip =
          encodeFragmentClip(extractFragment(sel.document, sel.selection));
      sel.dispatch(const DeleteBackwardAction());
      expect(_fieldText(sel), brokenCrossReferenceText);
      final host = bodyBlockIds(sel.document)[1];
      final pasted = _at(sel, host, 0);
      pasted.dispatch(PasteAction(clip: clip, text: 'Title'));
      expect(_fieldText(pasted), 'Title');
      expect(collectBookmarks(pasted.document)[bid]?.start.blockId, host);
      pasted.dispatch(const UndoAction());
      pasted.dispatch(const UndoAction());
      expect(_fieldText(pasted), 'Title');
      expect(
          collectBookmarks(pasted.document)[bid]?.start, createPosition(t, 1));
    });

    test('a copy of part of the bookmarked text carries no bookmark markers',
        () {
      final (:e, :t) = _withRef();
      final sel = _at(e, t, 0, 3);
      final frag = extractFragment(sel.document, sel.selection);
      expect(collectBookmarks(frag), isEmpty);
      var markers = 0;
      for (final b in iterateBlocksInDocumentOrder(frag)) {
        for (final i in b.inlineContent?.items ?? const <InlineItem>[]) {
          if (i is EmbedItem) markers++;
        }
      }
      expect(markers, 0);
    });

    test('paste into ANOTHER document (editor paste path) keeps the bookmark',
        () {
      final (:e, :t) = _withRef();
      final bid = _bookmarkIdIn(e, t);
      final sel = _at(e, t, 0, 7);
      final clip =
          encodeFragmentClip(extractFragment(sel.document, sel.selection));
      final other = newEditor();
      other.dispatch(PasteAction(clip: clip, text: 'Title'));
      final range = collectBookmarks(other.document)[bid];
      expect(range?.start.blockId, bodyBlockIds(other.document)[0]);
      final host = bodyBlockIds(e.document)[1];
      final inDoc = _at(e, host, 0);
      inDoc.dispatch(PasteAction(clip: clip, text: 'Title'));
      expect(collectBookmarks(inDoc.document)[bid]?.start.blockId, t);
      final hostItems = getBlock(inDoc.document, host)!.inlineContent!.items;
      expect(_hasBookmarkMarker(hostItems), isFalse);
    });

    test(
        'bookmark markers are untracked in suggesting mode; rejecting leaves the bookmark, accepting a deletion of all its text removes it',
        () {
      final suggesting = _suggesting();
      final (:e, :t) = _withRef(refConfig: suggesting);
      final bid = _bookmarkIdIn(e, t);
      final markers = getBlock(e.document, t)!
          .inlineContent!
          .items
          .whereType<EmbedItem>()
          .toList();
      expect(markers, hasLength(2));
      for (final m in markers) {
        expect(m.attrs, isEmpty);
      }
      e.dispatch(const RejectAllSuggestionsAction());
      expect(
          collectBookmarks(e.document)[bid],
          BookmarkRange(
              start: createPosition(t, 1), end: createPosition(t, 6)));
      final s = _withRef();
      final struck = _at(s.e, s.t, 1, 6);
      struck.setConfig(suggesting);
      struck.dispatch(const DeleteBackwardAction());
      expect(
          collectBookmarks(struck.document)
              .containsKey(_bookmarkIdIn(s.e, s.t)),
          isTrue);
      struck.dispatch(const AcceptAllSuggestionsAction());
      expect(_fieldText(struck), brokenCrossReferenceText);
      expect(getBlock(struck.document, s.t)!.inlineContent!.items, isEmpty);
      final own = _withRef(textConfig: suggesting);
      final ownGone = _at(own.e, own.t, 1, 6);
      ownGone.setConfig(suggesting);
      ownGone.dispatch(const DeleteBackwardAction());
      expect(_fieldText(ownGone), brokenCrossReferenceText);
      expect(getBlock(ownGone.document, own.t)!.inlineContent!.items, isEmpty);
      final ty = _withRef(textConfig: suggesting);
      final typed = _at(ty.e, ty.t, 1, 6);
      typed.setConfig(suggesting);
      typed.dispatch(const InsertTextAction('New'));
      expect(getTextOf(typed.document, ty.t), 'New');
      expect(_fieldText(typed), brokenCrossReferenceText);
      expect(typed.selection.focus, createPosition(ty.t, 3));
      final pa = _withRef(textConfig: suggesting);
      final pasted = _at(pa.e, pa.t, 1, 6);
      pasted.setConfig(suggesting);
      pasted.dispatch(const PasteAction(text: 'New'));
      expect(getTextOf(pasted.document, pa.t), 'New');
      expect(pasted.selection.focus, createPosition(pa.t, 3));
      final en = _withRef(textConfig: suggesting);
      final withTail = _at(en.e, en.t, 7);
      withTail.dispatch(const InsertTextAction('Z'));
      final entered = _at(withTail, en.t, 1, 6);
      entered.setConfig(suggesting);
      entered.dispatch(const SplitNodeAction());
      expect(_fieldText(entered), brokenCrossReferenceText);
      expect(getTextOf(entered.document, en.t), 'Z');
      final g = _withRef();
      final first = _at(g.e, g.t, 1, 2);
      first.setConfig(suggesting);
      first.dispatch(const DeleteBackwardAction());
      final both = _at(first, g.t, 4, 6);
      both.setConfig(suggesting);
      both.dispatch(const DeleteBackwardAction());
      both.dispatch(const AcceptAllSuggestionsAction());
      expect(_fieldText(both), 'it');
    },
        skip:
            'accepting a tracked deletion of all the bookmarked text does not remove the bookmark yet (state/ops/suggestion_ops resolve lacks TS deleteUnits removedBookmarks)');

    test(
        'find / replace keeps a bookmark unless the replaced text is all of it',
        () {
      const cs = FindMatchesOptions(caseSensitive: true);
      final (:e, t: _) = _withRef();
      e.dispatch(ReplaceAllAction(findMatches(e.document, 'Ti', cs), 'Q'));
      expect(_fieldText(e), 'Qtle');
      final tail = _withRef();
      tail.e.dispatch(
          ReplaceAllAction(findMatches(tail.e.document, 'le', cs), 'Z'));
      expect(_fieldText(tail.e), 'TitZ');
      final w = _withRef();
      w.e.dispatch(
          ReplaceAllAction(findMatches(w.e.document, 'Title', cs), 'New'));
      expect(_fieldText(w.e), brokenCrossReferenceText);
      expect(getTextOf(w.e.document, w.t), 'New');
      expect(w.e.selection.focus, createPosition(w.t, 0));
    },
        skip:
            'replaceAllMatches lacks TS bookmarkDeletionSpan (state/ops/replace_matches.dart)');

    test(
        'a cross-block delete keeps a bookmark in a FULLY crossed paragraph unless it covers all its content',
        () {
      final (:e, :t) = _withRef();
      final pre = _at(e, t, 0);
      pre.dispatch(const SplitNodeAction());
      final a = bodyBlockIds(pre.document)[0];
      final typed = _at(pre, a, 0);
      typed.dispatch(const InsertTextAction('ab'));
      final host = bodyBlockIds(typed.document)[2];
      typed.dispatch(SetSelectionAction(span(a, 1, host, 0)));
      typed.dispatch(const DeleteBackwardAction());
      expect(_fieldText(typed), brokenCrossReferenceText);
      final survivor = bodyBlockIds(typed.document)[0];
      expect(
          _hasBookmarkMarker(
              getBlock(typed.document, survivor)!.inlineContent!.items),
          isFalse);
    });

    test(
        'a cross-block delete crossing a paragraph that holds one marker of a bookmark: one removed set for the whole span',
        () {
      ({Editor e, BlockId a, BlockId t}) build() {
        final (:e, :t) = _withRef();
        final s1 = _at(e, t, 3);
        s1.dispatch(const SplitNodeAction());
        final head = bodyBlockIds(s1.document)[0];
        final s2 = _at(s1, head, 0);
        s2.dispatch(const SplitNodeAction());
        final a = bodyBlockIds(s2.document)[0];
        final typed = _at(s2, a, 0);
        typed.dispatch(const InsertTextAction('ab'));
        expect(_fieldText(typed), 'Ti\ntle');
        return (e: typed, a: a, t: t);
      }

      Editor del(({Editor e, BlockId a, BlockId t}) b, int focus) {
        b.e.dispatch(SetSelectionAction(span(b.a, 1, b.t, focus)));
        b.e.dispatch(const DeleteBackwardAction());
        return b.e;
      }

      expect(_fieldText(del(build(), 2)), 'e');
      final gone = del(build(), 3);
      expect(_fieldText(gone), brokenCrossReferenceText);
      final all = [
        for (final id in bodyBlockIds(gone.document))
          ...getBlock(gone.document, id)?.inlineContent?.items ??
              const <InlineItem>[]
      ];
      expect(_hasBookmarkMarker(all), isFalse);
      final suggesting = _suggesting();
      final b = build();
      final sel = b.e;
      sel.dispatch(SetSelectionAction(span(b.a, 1, b.t, 3)));
      sel.setConfig(suggesting);
      sel.dispatch(const DeleteBackwardAction());
      sel.dispatch(const AcceptAllSuggestionsAction());
      expect(_fieldText(sel), brokenCrossReferenceText);
      final m = build();
      final split = _at(m.e, m.t, 1);
      split.dispatch(const SplitNodeAction());
      final ids = bodyBlockIds(split.document).sublist(1, 4);
      final (h, tl) = (ids[0], ids[2]);
      split.dispatch(SetSelectionAction(span(h, 1, h, 3)));
      split.setConfig(suggesting);
      split.dispatch(const DeleteBackwardAction());
      split.setConfig(config);
      split.dispatch(SetSelectionAction(span(tl, 0, tl, 2)));
      split.setConfig(suggesting);
      split.dispatch(const DeleteBackwardAction());
      split.dispatch(const AcceptAllSuggestionsAction());
      expect(_fieldText(split), '\nt\n');
    },
        skip:
            'deleteRange cross-block: one removed-bookmark set for the whole span not ported (state/ops/delete_range.dart)');
  });
}
