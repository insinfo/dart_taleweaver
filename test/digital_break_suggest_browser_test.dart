@TestOn('browser')
library;

// End-to-end: suggesting-mode paragraph marks through the digital host.
//
// In suggesting mode (`EditorConfig.suggestingAuthor`) Enter in the host is a
// tracked split: the reducer keys the new ¶ (`Block.breakSuggestion`) and the
// digital view draws it as the tracked ¶ glyph (`.tw-break-mark`) at the end
// of the head paragraph; a block-start Backspace draws a join ¶; resolving
// the suggestion removes the glyph. See `digital_break_marks_browser_test.dart`
// for the rendering contract itself.

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

class _Mounted {
  final DigitalEditorHost host;
  final web.HTMLElement container;
  _Mounted(this.host, this.container);

  web.HTMLElement el(BlockId b) {
    final e = container.querySelector('[data-block-id="${b.value}"]');
    if (e == null) throw StateError('no element for $b');
    return e as web.HTMLElement;
  }

  /// The tracked ¶ anchor drawn at the end of [b], or null.
  web.Element? mark(BlockId b) =>
      el(b).querySelector(':scope > .tw-break-mark');

  State get state => host.editorState.state;
}

/// A host in alice's suggesting mode over one plain (direct-mode)
/// paragraph [text].
_Mounted _mount(String text) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  final initial =
      reduceEditor(createInitialEditorState(), InsertTextAction(text));
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(
      initialEditorState: initial,
      editorConfig: const EditorConfig(suggestingAuthor: 'alice'),
    ),
  );
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  return _Mounted(host, container);
}

SetSelectionAction _caret(BlockId b, int o) => SetSelectionAction(Selection(
      anchor: Position(blockId: b, offset: o),
      focus: Position(blockId: b, offset: o),
    ));

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

/// A browser Enter: the `insertParagraph` beforeinput the host maps to
/// SPLIT_NODE.
void _pressEnter(_Mounted m) {
  m.host.surface.dispatchEvent(web.InputEvent(
    'beforeinput',
    web.InputEventInit(
      inputType: 'insertParagraph',
      bubbles: true,
      cancelable: true,
    ),
  ));
}

void main() {
  group('suggesting-mode ¶ through the digital host', () {
    test('Enter draws the tracked split ¶ glyph at the end of the head', () {
      final m = _mount('Hello');
      final p = m.host.editorState.selection.focus.blockId;
      m.host.dispatch(_caret(p, 2));
      expect(m.mark(p), isNull);

      _pressEnter(m);

      // The new block is the head (ended by the keyed ¶); p keeps its id on
      // the tail, which receives the caret.
      final ids = _leaves(m.state);
      expect(ids, hasLength(2));
      expect(ids.last, p);
      final head = ids.first;
      final record = getSuggestions(m.state).single;
      expect(record.kind, 'insertion');
      expect(record.author, 'alice');

      final anchor = m.mark(head);
      expect(anchor, isNotNull);
      expect(anchor!.getAttribute('data-tw-break-kind'), 'split');
      expect(anchor.getAttribute('data-tw-suggestion-id'), record.id.value);
      expect(anchor.querySelector('.tw-break-mark-glyph')?.textContent, '¶');
      expect(m.mark(p), isNull);
      expect(m.el(head).textContent, contains('He'));
      expect(m.el(p).textContent, contains('llo'));
      expect(
          m.host.editorState.selection.focus, Position(blockId: p, offset: 0));
    });

    test('accepting removes the glyph; rejecting merges the paragraphs', () {
      final m = _mount('Hello');
      final p = m.host.editorState.selection.focus.blockId;
      m.host.dispatch(_caret(p, 2));
      _pressEnter(m);
      final id = getSuggestions(m.state).single.id.value;
      m.host.dispatch(AcceptSuggestionAction(id));
      expect(_leaves(m.state), hasLength(2));
      for (final leaf in _leaves(m.state)) {
        expect(m.mark(leaf), isNull);
      }

      // A second suggested split of "llo" (p), rejected: one paragraph again.
      m.host.dispatch(_caret(p, 1));
      _pressEnter(m);
      final head = getBlock(m.state, p)!.prevSiblingId!;
      expect(m.mark(head)?.getAttribute('data-tw-break-kind'), 'split');
      final rid = getSuggestions(m.state).single.id.value;
      m.host.dispatch(RejectSuggestionAction(rid));
      final leaves = _leaves(m.state);
      expect(leaves, hasLength(2));
      expect(m.mark(leaves.last), isNull);
      expect(m.el(leaves.first).textContent, contains('He'));
      expect(m.el(leaves.last).textContent, contains('llo'));
    });

    test('a block-start Backspace draws a join ¶ instead of merging', () {
      final m = _mount('Anna');
      m.host.dispatch(const SplitNodeAction());
      m.host.dispatch(const InsertTextAction('Rosa'));
      // alice's split and typing: accept them so the two paragraphs are
      // plain, then Backspace at the start of "Rosa".
      m.host.dispatch(const AcceptAllSuggestionsAction());
      expect(getSuggestions(m.state), isEmpty);
      final ids = _leaves(m.state);
      expect(ids, hasLength(2));
      m.host.dispatch(_caret(ids[1], 0));
      m.host.dispatch(const DeleteBackwardAction());

      expect(_leaves(m.state), ids);
      final anchor = m.mark(ids[0]);
      expect(anchor?.getAttribute('data-tw-break-kind'), 'join');
      expect(anchor?.querySelector('.tw-break-mark-glyph')?.textContent, '¶');
      expect(m.host.editorState.selection.focus,
          Position(blockId: ids[1], offset: 0));
    });
  });
}
