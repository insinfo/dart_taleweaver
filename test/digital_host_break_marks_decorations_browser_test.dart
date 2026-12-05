@TestOn('browser')
library;

// Port of the `packages/digital/src/editor-digital/break-marks.test.ts` cases
// that drive host decorations — widgets around the tracked ¶ END anchor,
// suggestion highlights / host group styles reaching the ¶ glyph,
// `suggestionRects`, decoration-pointer events on the glyph, the selected ¶
// after a decoration redraw — and the "caret affinity" cases (a bookmark
// start marker; the arrow-key hop over markers and generated END anchors).
// The rest of that file is ported in test/digital_break_marks_browser_test.dart.
//
// As there, the tracked ¶s are written straight into the document
// (`setBreakSuggestionTagInTx`) to isolate rendering.

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/decorations/builtin_highlights.dart';
import 'package:taleweaver/src/core/decorations/decorations.dart';
import 'package:taleweaver/src/core/digital/decoration_pointer.dart'
    show DecorationPointerEventType;
import 'package:taleweaver/src/core/digital/decoration_pointer_dom.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/position_mapping.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';

const _direct = EditorConfig();

Position _pos(BlockId b, int o) => Position(blockId: b, offset: o);

Selection _span(BlockId a, int ao, BlockId f, int fo) =>
    Selection(anchor: _pos(a, ao), focus: _pos(f, fo));

SetSelectionAction _select(BlockId a, int ao, BlockId f, int fo) =>
    SetSelectionAction(_span(a, ao, f, fo));

SetSelectionAction _caret(BlockId b, int o) => _select(b, o, b, o);

List<BlockId> _leaves(State s) => [
      for (final b in iterateLeafBlocksInDocumentOrder(s))
        if (b.inlineContent != null) b.id,
    ];

/// Direct-mode paragraphs [texts] (one per Enter).
EditorState _paras(List<String> texts) {
  var e = createInitialEditorState();
  for (var i = 0; i < texts.length; i++) {
    if (i > 0) e = reduceEditor(e, const SplitNodeAction(), _direct);
    if (texts[i].isNotEmpty) {
      e = reduceEditor(e, InsertTextAction(texts[i]), _direct);
    }
  }
  return e;
}

EditorState _editorOf(State doc) {
  final first = _leaves(doc).first;
  return EditorState(
    state: doc,
    selection: _span(first, 0, first, 0),
    history: createHistory(doc),
    containerWidth: 800,
  );
}

/// [doc] with alice's tracked ¶ on [blockId]: an inserted (`insertion`) or a
/// deleted (`deletion`) paragraph mark named [id].
State _tracked(State doc, BlockId blockId, String id, String kind) {
  final sid = SuggestionId(id);
  return applyOperation(doc, (d) {
    writeSuggestionRecordInTx(
      d,
      SuggestionRecord(id: sid, kind: kind, author: 'alice', createdAt: 1),
    );
    if (kind == 'insertion') {
      setBreakSuggestionTagInTx(d, blockId, insertionId: sid);
    } else {
      setBreakSuggestionTagInTx(d, blockId, deletionId: sid);
    }
  }).document;
}

/// "Anna" | "Rosa" with alice's pending join (a Backspace at the start of
/// "Rosa").
({State document, BlockId l, BlockId r}) _joined() {
  final e0 = _paras(['Anna', 'Rosa']);
  final ids = _leaves(e0.state);
  return (
    document: _tracked(e0.state, ids[0], 'join-1', 'deletion'),
    l: ids[0],
    r: ids[1],
  );
}

class _Mounted {
  final DigitalEditorHost host;
  final web.HTMLElement container;
  _Mounted(this.host, this.container);

  web.HTMLElement el(BlockId b) {
    final e = container.querySelector('[data-block-id="${b.value}"]');
    if (e == null) throw StateError('no element for $b');
    return e as web.HTMLElement;
  }

  /// The paragraphs whose ¶ is drawn selected, in document order.
  List<String> selected() {
    final nodes = container.querySelectorAll('.tw-selected');
    return [
      for (var i = 0; i < nodes.length; i++)
        '¶:${(nodes.item(i)! as web.Element).closest('[data-block-id]')?.getAttribute('data-block-id') ?? ''}',
    ];
  }

  ({web.Node node, int offset})? pointAt(BlockId b, int o) =>
      host.selectionBridge.pointAt(_pos(b, o));

  Position? domToPosition(web.Node node, int offset) =>
      host.selectionBridge.domToPosition(node, offset);

  /// Dispatches a synthetic keydown on the editing surface.
  void key(String k, {bool shift = false}) {
    host.surface.dispatchEvent(web.KeyboardEvent(
      'keydown',
      web.KeyboardEventInit(
          key: k, shiftKey: shift, bubbles: true, cancelable: true),
    ));
  }
}

_Mounted _mount(State document, {DecorationPointerDomCallback? onPointer}) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(
      initialEditorState: _editorOf(document),
      onDecorationPointer: onPointer,
    ),
  );
  addTearDown(() {
    host.destroy();
    container.remove();
  });
  return _Mounted(host, container);
}

List<web.Node> _children(web.Node node) => [
      for (var i = 0; i < node.childNodes.length; i++) node.childNodes.item(i)!,
    ];

bool _isElement(web.Node? n) =>
    n != null && n.nodeType == web.Node.ELEMENT_NODE;

int _indexIn(web.Node parent, web.Node child) {
  for (var i = 0; i < parent.childNodes.length; i++) {
    if (parent.childNodes.item(i)!.isSameNode(child)) return i;
  }
  return -1;
}

String _p2(BlockId id) => '¶:${id.value}';

void main() {
  group('digital boundary ¶ marks — host decorations', () {
    test(
        'a side=-1 widget at (N, 0) of an empty block goes before the ¶ '
        'anchor and its filler; the caret sits after the widget', () {
      // "" | "Hello": alice's Enter at the start of "Hello" (a split).
      final e0 = _paras(['', 'Hello']);
      final n = _leaves(e0.state).first;
      final m = _mount(_tracked(e0.state, n, 'split-1', 'insertion'));
      m.host.setDecorations([
        WidgetDecoration(
            id: 'w', at: _pos(n, 0), side: Assoc.before, text: 'W'),
      ]);
      List<String> order() => [
            for (final c in _children(m.el(n)))
              _isElement(c)
                  ? ((c as web.Element).hasAttribute('data-tw-widget')
                      ? 'widget'
                      : c.hasAttribute('data-tw-generated')
                          ? 'mark'
                          : c.tagName)
                  : '#text',
          ];
      expect(order(), ['widget', 'mark', 'BR']);
      // The lead count skips the generated anchor: after the widget, before
      // the ¶ (IME composes before the mark).
      final p = m.pointAt(n, 0);
      expect(p?.node.isSameNode(m.el(n)), isTrue);
      expect(p?.offset, 1);
    });

    test(
        'host widgets at (E, len) are inserted BEFORE the ¶ anchor (the ¶ '
        'follows every widget)', () {
      final j = _joined();
      final m = _mount(j.document);
      m.host.setDecorations([
        WidgetDecoration(id: 'w1', at: _pos(j.l, 4), text: 'Z'),
        WidgetDecoration(
            id: 'w0', at: _pos(j.l, 4), side: Assoc.before, text: 'Y'),
      ]);
      final nodes =
          m.el(j.l).querySelectorAll('[data-tw-widget], [data-tw-generated]');
      expect([
        for (var i = 0; i < nodes.length; i++)
          (nodes.item(i)! as web.Element).hasAttribute('data-tw-widget')
              ? 'w${(nodes.item(i)! as web.Element).getAttribute('data-tw-widget')}'
              : 'mark',
      ], [
        'w-1',
        'w1',
        'mark'
      ]);
      final tail = m.el(j.l).lastChild;
      expect(
          _isElement(tail) &&
              (tail! as web.Element).hasAttribute('data-tw-generated'),
          isTrue);
    });

    test(
        'suggestion highlights and host group styles reach the glyph; '
        'suggestionRects = text rects + the glyph once, no empty slices', () {
      final j = _joined();
      final id = getSuggestions(j.document).first.id;
      final m = _mount(j.document);
      m.host.setSuggestionHighlights(
          [SuggestionHighlight(suggestionId: id, active: true)]);
      expect(m.el(j.l).querySelector('.tw-break-mark-glyph .tw-suggestion'),
          isNotNull);
      m.host.clearSuggestionHighlights();
      expect(m.el(j.l).querySelector('.tw-break-mark-glyph .tw-suggestion'),
          isNull);
      m.host.setSuggestionStyles(
          (_) => const DecorationAttrs(cssClass: 'by-host'));
      final glyph = m.el(j.l).querySelector('.tw-break-mark-glyph');
      expect(glyph?.querySelector('.by-host'), isNotNull);

      // Real layout: the join's range covers no character, so its rects are
      // exactly the ¶ glyph, once (the range's zero-width edges / empty
      // slice at (R, 0) and the rects inside the glyph are not reported).
      final rects = m.host.suggestionRects(id);
      final g = glyph!.getBoundingClientRect();
      expect(g.width, greaterThan(0));
      expect(rects, hasLength(1));
      expect([rects.single.left, rects.single.top, rects.single.width],
          [g.left, g.top, g.width]);
      expect(m.host.suggestionRects(const SuggestionId('nope')), isEmpty);
    });

    test(
        'suggestionRects of a text suggestion are its text rects (non-empty, '
        'no zero-width slices)', () {
      final e0 = _paras(['Anna met Rosa']);
      final p = _leaves(e0.state).first;
      final container = web.document.createElement('div') as web.HTMLElement;
      web.document.body!.replaceChildren(container);
      final host = DigitalEditorHost.mount(container,
          config: DigitalEditorHostConfig(
            initialEditorState: _editorOf(e0.state),
            editorConfig: EditorConfig(suggestingAuthor: 'alice', now: () => 1),
          ));
      addTearDown(() {
        host.destroy();
        container.remove();
      });
      host.dispatch(_select(p, 5, p, 8));
      host.dispatch(const DeleteBackwardAction());
      final ids = getSuggestions(host.editorState.state);
      expect(ids, hasLength(1));
      final rects = host.suggestionRects(ids.single.id);
      expect(rects, isNotEmpty);
      for (final r in rects) {
        expect(r.width, greaterThan(0));
        expect(r.height, greaterThan(0));
      }
    });

    test(
        'a host underline style composes with the join strike; the glyph '
        'reports decoration-pointer events', () {
      final j = _joined();
      final events = <DecorationPointerDomEvent>[];
      final m = _mount(j.document, onPointer: events.add);
      m.host.setSuggestionStyles((_) => const DecorationAttrs(
            style: DecorationStyle(
              underline: DecorationUnderline(style: 'wavy', color: 'red'),
            ),
          ));
      final glyph =
          m.el(j.l).querySelector('.tw-break-mark-glyph')! as web.HTMLElement;
      expect(
          glyph.style.getPropertyValue('text-decoration-line'), 'line-through');
      final styled = glyph.querySelector('[data-tw-deco]');
      if (styled == null) fail('no decoration wrapper in the glyph');
      expect(
          (styled as web.HTMLElement)
              .style
              .getPropertyValue('text-decoration-line'),
          'underline');
      styled.dispatchEvent(
          web.MouseEvent('mouseover', web.MouseEventInit(bubbles: true)));
      expect(events.map((e) => e.type), [DecorationPointerEventType.enter]);
      expect(events.single.decoration.id, startsWith('suggestion-group:'));
    });
  });

  group('digital selected ¶ — host decorations', () {
    test(
        'a tracked ¶ glyph stays highlighted after a decoration change '
        'redraws its block', () {
      final j = _joined();
      final m = _mount(j.document);
      m.host.dispatch(_select(j.l, 0, j.r, 1));
      expect(m.selected(), [_p2(j.l)]);
      expect(m.el(j.l).querySelectorAll('[data-tw-generated]').length, 1);
      String glyphBackground() =>
          (m.el(j.l).querySelector('.tw-break-mark-glyph')! as web.HTMLElement)
              .style
              .getPropertyValue('background-color')
              .toLowerCase();
      expect(glyphBackground(), 'highlight');
      // A decoration change redraws L: its glyph is highlighted again.
      m.host.setDecorations([
        InlineDecoration(
            id: 'd', from: _pos(j.l, 0), to: _pos(j.l, 2), cssClass: 'x'),
      ]);
      expect(
          m.container.querySelector('[data-tw-deco="d"]')?.textContent, 'An');
      expect(m.selected(), [_p2(j.l)]);
      expect(glyphBackground(), 'highlight');
    });

    test('a plain paragraph keeps its selected-¶ indicator across a redraw',
        () {
      final e = _paras(['Anna', 'Rosa']);
      final ids = _leaves(e.state);
      final m = _mount(e.state);
      m.host.dispatch(_select(ids[0], 1, ids[1], 1));
      expect(m.selected(), [_p2(ids[0])]);
      m.host.setDecorations([
        WidgetDecoration(id: 'w', at: _pos(ids[0], 4), text: 'W'),
      ]);
      expect(m.selected(), [_p2(ids[0])]);
      expect(m.el(ids[0]).querySelectorAll('.tw-selected-mark').length, 1);
    });
  });

  group('digital caret affinity (markers are never caret stops)', () {
    test(
        'a DOM caret right before a bookmark\'s start marker maps to the '
        'position after it; typing there lands inside the bookmark', () {
      var e0 = _paras(['Title', '']);
      final ids = _leaves(e0.state);
      final t = ids[0];
      final host = ids[1];
      e0 = reduceEditor(e0, _caret(host, 0), _direct);
      e0 = reduceEditor(
          e0, InsertCrossReferenceAction(t.value, 'text'), _direct);
      // [start] "Title" [end]
      final items = resolveBlock(e0.state, t)!.block.inlineContent!.items;
      expect(items.map((i) => i is TextItem ? 'text' : 'embed'),
          ['embed', 'text', 'embed']);
      final m = _mount(e0.state);
      expect(m.domToPosition(m.el(t), 0), _pos(t, 1));
      web.window.getSelection()!.collapse(m.el(t), 0);
      web.document.dispatchEvent(web.Event('selectionchange'));
      expect(m.host.editorState.selection.focus, _pos(t, 1));
      m.host.dispatch(const InsertTextAction('X'));
      final after =
          resolveBlock(m.host.editorState.state, t)!.block.inlineContent!.items;
      expect(after.map((i) => i is TextItem ? i.text : 'embed'),
          ['embed', 'XTitle', 'embed']);
    });

    test(
        'native arrows never dead-stop at a marker or a generated END '
        'anchor: the DOM caret is moved past them first', () {
      var e0 = _paras(['Title', 'after']);
      final ids = _leaves(e0.state);
      final t = ids[0];
      e0 = reduceEditor(e0, _caret(ids[1], 0), _direct);
      e0 = reduceEditor(
          e0, InsertCrossReferenceAction(t.value, 'text'), _direct);
      final m = _mount(e0.state);
      final sel = web.window.getSelection()!;

      void focusAt(BlockId b, int o) {
        final p = m.pointAt(b, o)!;
        expect(sel.focusNode?.isSameNode(p.node), isTrue,
            reason: 'focus node for ($b, $o)');
        expect(sel.focusOffset, p.offset, reason: 'focus offset for ($b, $o)');
      }

      void focusIs(web.Node node, int offset) {
        expect(sel.focusNode?.isSameNode(node), isTrue);
        expect(sel.focusOffset, offset);
      }

      void domCaret(web.Node node, int offset) {
        sel.collapse(node, offset);
        web.document.dispatchEvent(web.Event('selectionchange'));
      }

      // Puts the model caret at (b, o) and projects it into the DOM (a
      // same-selection dispatch is a no-op).
      void caret(BlockId b, int o) {
        m.host.dispatch(_caret(b, o));
        m.host.restoreSelection();
      }

      // ArrowRight from a DOM caret before the start marker (where a browser
      // ArrowLeft from (T, 1) leaves it; the model stands after the marker
      // and does not re-place it).
      caret(t, 1);
      domCaret(m.el(t), 0);
      expect(m.host.editorState.selection.focus, _pos(t, 1));
      m.key('ArrowRight');
      focusAt(t, 1);
      // ArrowLeft / Shift+ArrowLeft after the start marker: the DOM caret
      // goes before it.
      caret(t, 1);
      m.key('ArrowLeft');
      focusAt(t, 0);
      caret(t, 1);
      m.key('ArrowLeft', shift: true);
      focusAt(t, 0);
      expect(sel.isCollapsed, isFalse);
      // A plain arrow over a range collapses it (the browser's move): no hop.
      m.host.dispatch(_select(t, 4, t, 1));
      m.host.restoreSelection();
      m.key('ArrowLeft');
      expect(sel.isCollapsed, isFalse);
      // ArrowRight at the ¶ end with the end marker after the DOM caret:
      // past the marker.
      final text =
          m.el(t).querySelector('span:not([data-inline-embed])')!.firstChild!;
      expect(text.nodeType, web.Node.TEXT_NODE);
      final textLength = (text as web.Text).length;
      caret(t, 7);
      domCaret(text, textLength);
      expect(m.host.editorState.selection.focus, _pos(t, 7));
      m.key('ArrowRight');
      focusAt(t, 7);
      // A block-axis key never hops (horizontal: Up / Down).
      caret(t, 1);
      domCaret(m.el(t), 0);
      m.key('ArrowDown');
      focusIs(m.el(t), 0);
      // vertical-rl: the inline-axis keys are Up / Down (ArrowDown forward);
      // Left / Right are block-axis.
      m.el(t).style.setProperty('writing-mode', 'vertical-rl');
      m.key('ArrowLeft');
      focusIs(m.el(t), 0);
      m.key('ArrowDown');
      focusAt(t, 1);
      caret(t, 1);
      m.key('ArrowUp');
      focusAt(t, 0);
      m.el(t).style.removeProperty('writing-mode');
      // direction: rtl reverses the inline-axis keys: ArrowLeft runs forward
      // (past the start marker from before it, past the end marker at the ¶
      // end), ArrowRight backward.
      m.el(t).style.setProperty('direction', 'rtl');
      caret(t, 1);
      domCaret(m.el(t), 0);
      m.key('ArrowLeft');
      focusAt(t, 1);
      caret(t, 1);
      m.key('ArrowRight');
      focusAt(t, 0);
      caret(t, 7);
      domCaret(text, textLength);
      m.key('ArrowLeft');
      focusAt(t, 7);
      // vertical-rl + rtl: ArrowUp runs forward, ArrowDown backward.
      m.el(t).style.setProperty('writing-mode', 'vertical-rl');
      caret(t, 1);
      domCaret(m.el(t), 0);
      m.key('ArrowUp');
      focusAt(t, 1);
      caret(t, 1);
      m.key('ArrowDown');
      focusAt(t, 0);
      m.el(t).style.removeProperty('writing-mode');
      m.el(t).style.removeProperty('direction');
    });

    test(
        'a tracked ¶ (a generated END anchor) after the content: ArrowRight '
        'goes past it; in rtl ArrowLeft does', () {
      final j = _joined();
      final m = _mount(j.document);
      final sel = web.window.getSelection()!;
      m.host.dispatch(_caret(j.l, 4));
      m.key('ArrowRight');
      final mark = m.el(j.l).querySelector(':scope > .tw-break-mark')!;
      final pastEnd = _indexIn(m.el(j.l), mark) + 1;
      expect(sel.focusNode?.isSameNode(m.el(j.l)), isTrue);
      expect(sel.focusOffset, pastEnd);
      m.host.restoreSelection();
      m.el(j.l).style.setProperty('direction', 'rtl');
      m.key('ArrowLeft');
      expect(sel.focusNode?.isSameNode(m.el(j.l)), isTrue);
      expect(sel.focusOffset, pastEnd);
    });
  });
}
