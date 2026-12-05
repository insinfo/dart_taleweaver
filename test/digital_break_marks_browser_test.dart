@TestOn('browser')
library;

// Port of `packages/digital/src/editor-digital/break-marks.test.ts`.
//
// Paragraph marks (¶) in the digital view. A tracked ¶ (change tracking) — a
// paragraph mark, or a section-end item drawn as Word's "Section Break" label —
// is a list-marker style generated END anchor (zero size, non-editable,
// aria-hidden) after its own paragraph's content. It is invisible to the
// selection bridge and maps a click to (P, len). Every ¶ a selection covers is
// drawn selected, incrementally.
//
// These tests write the tracked ¶s straight into the document
// (`setBreakSuggestionTagInTx`) to isolate rendering; the reducer path that
// records them (Enter / Backspace / section break in suggesting mode) is
// covered by test/digital_break_suggest_browser_test.dart. The
// TS cases that drive host decorations (widgets, suggestion highlights / group
// styles, `suggestionRects`, decoration-pointer events) and the caret-affinity
// / arrow-key marker hop cases are ported in
// test/digital_host_break_marks_decorations_browser_test.dart.

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'package:taleweaver/src/core/components/component_registry.dart';
import 'package:taleweaver/src/core/cascade/attr_registry.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host.dart';
import 'package:taleweaver/src/core/digital/digital_editor_host_config.dart';
import 'package:taleweaver/src/core/digital/render_to_dom.dart';
import 'package:taleweaver/src/core/digital/selected_paragraphs.dart';
import 'package:taleweaver/src/core/editor/editor_action.dart';
import 'package:taleweaver/src/core/editor/editor_state.dart';
import 'package:taleweaver/src/core/perf/perf_trace.dart';
import 'package:taleweaver/src/core/render/layout_metadata.dart';
import 'package:taleweaver/src/core/render/render_node.dart';
import 'package:taleweaver/src/core/state/block_id.dart';
import 'package:taleweaver/src/core/state/block_position.dart';
import 'package:taleweaver/src/core/state/block_traversal.dart';
import 'package:taleweaver/src/core/state/break_suggestions.dart';
import 'package:taleweaver/src/core/state/build_document_from_tree.dart';
import 'package:taleweaver/src/core/state/history.dart';
import 'package:taleweaver/src/core/state/inline_content.dart';
import 'package:taleweaver/src/core/state/state.dart';
import 'package:taleweaver/src/core/state/suggestions.dart';
import 'package:taleweaver/src/core/styles/author_color.dart';
import 'package:taleweaver/src/core/styles/style.dart';

const _direct = EditorConfig();

Selection _span(BlockId a, int ao, BlockId f, int fo) => Selection(
      anchor: Position(blockId: a, offset: ao),
      focus: Position(blockId: f, offset: fo),
    );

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

LeafBlockNode _p(String text) => LeafBlockNode(
      type: 'paragraph',
      inlineContent: InlineContent([if (text.isNotEmpty) TextItem(text: text)]),
    );

/// "Ax" | H ‖ "B": alice's section break — an empty paragraph H ends the
/// first section (Word).
({State document, BlockId h, BlockId b}) _sectioned() {
  final doc = buildDocumentFromTree(
    ContainerBlockNode(type: 'document', children: [
      ContainerBlockNode(type: 'section', children: [_p('Ax'), _p('')]),
      ContainerBlockNode(type: 'section', children: [_p('B')]),
    ]),
    const {},
    createTestAllocator('sec'),
  );
  final ids = _leaves(doc);
  return (
    document: _tracked(doc, ids[1], 'section-1', 'insertion'),
    h: ids[1],
    b: ids[2],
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

  Position? domToPosition(web.Node node, int offset) =>
      host.selectionBridge.domToPosition(node, offset);
}

_Mounted _mount(State document) {
  final container = web.document.createElement('div') as web.HTMLElement;
  web.document.body!.replaceChildren(container);
  final host = DigitalEditorHost.mount(
    container,
    config: DigitalEditorHostConfig(initialEditorState: _editorOf(document)),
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

bool _isElement(web.Node n) => n.nodeType == web.Node.ELEMENT_NODE;

String _p2(BlockId id) => '¶:${id.value}';

void main() {
  group('digital boundary ¶ marks', () {
    test(
        'an empty block keeps its filler <br> with the mark present; the '
        'anchor precedes it after a re-render; the filler check ignores it',
        () {
      // "" | "Hello": alice's Enter at the start of "Hello" (a split).
      final e0 = _paras(['', 'Hello']);
      final n = _leaves(e0.state).first;
      final m = _mount(_tracked(e0.state, n, 'split-1', 'insertion'));
      List<String> kids() => [
            for (final c in _children(m.el(n)))
              _isElement(c)
                  ? ((c as web.Element).hasAttribute('data-tw-generated')
                      ? 'mark'
                      : c.tagName)
                  : '#text',
          ];
      expect(kids(), ['mark', 'BR']);
      final glyph = m.el(n).querySelector('.tw-break-mark-glyph');
      expect(glyph?.textContent, '¶');
      expect(glyph?.getAttribute('style'), contains('position: absolute'));
      expect(glyph?.getAttribute('style'), contains('white-space: nowrap'));
      expect(
          m.el(n).querySelector('.tw-break-mark')?.getAttribute('aria-hidden'),
          'true');
      // Re-render the block (type into it, then undo) — the anchor still
      // precedes the filler.
      m.host.dispatch(_caret(n, 0));
      m.host.dispatch(const InsertTextAction('x'));
      expect(kids().first, isNot('BR'));
      expect(m.el(n).textContent, contains('x'));
      m.host.dispatch(const UndoAction());
      expect(kids(), ['mark', 'BR']);
      // The empty block's caret sits before the filler (the anchor is not
      // content).
      expect(m.domToPosition(m.el(n), m.el(n).childNodes.length),
          Position(blockId: n, offset: 0));
      final p = m.host.selectionBridge.pointAt(Position(blockId: n, offset: 0));
      expect(p?.node.isSameNode(m.el(n)), isTrue);
      expect(p?.offset, 0);
    });

    test('no start anchor exists: only the block BEFORE the step carries a ¶',
        () {
      final j = _joined();
      final m = _mount(j.document);
      expect(m.el(j.l).querySelectorAll('[data-tw-generated]').length, 1);
      expect(m.el(j.r).querySelector('[data-tw-generated]'), isNull);
      expect(m.el(j.l).querySelector('[data-tw-break-side]'), isNull);
      // The ¶ is the block's last child, after the content.
      final tail = m.el(j.l).lastChild!;
      expect(
          _isElement(tail) &&
              (tail as web.Element).hasAttribute('data-tw-generated'),
          isTrue);
    });

    test(
        'the glyph is excluded from offsets; a click on it maps to (N, len); '
        'the caret at (N, len) sits before it', () {
      final j = _joined();
      final m = _mount(j.document);
      final anchor = m.el(j.l).querySelector('[data-tw-generated]');
      expect(anchor?.getAttribute('data-tw-suggestion-id'),
          getSuggestions(j.document).first.id.value);
      expect(anchor?.hasAttribute(endAnchorAttr), isTrue);
      expect(anchor?.getAttribute('contenteditable'), 'false');
      final glyphText = anchor?.firstElementChild?.firstChild;
      if (glyphText == null) fail('no glyph');
      expect(m.domToPosition(glyphText, 0), Position(blockId: j.l, offset: 4));
      expect(m.domToPosition(m.el(j.l), m.el(j.l).childNodes.length),
          Position(blockId: j.l, offset: 4));
      final p =
          m.host.selectionBridge.pointAt(Position(blockId: j.l, offset: 4));
      expect(p?.node.nodeType, web.Node.TEXT_NODE);
      expect(p?.node.textContent, 'Anna');
      expect(p?.offset, 4);
    });

    test(
        'after-slot normalization: a collapsed DOM caret after (or inside) '
        'the anchor is moved before it, same model position', () {
      final j = _joined();
      final m = _mount(j.document);
      final sel = web.window.getSelection()!;
      void expectBeforeMark() {
        expect(sel.anchorNode?.nodeType, web.Node.TEXT_NODE);
        expect(sel.anchorNode?.textContent, 'Anna');
        expect(sel.anchorOffset, 4);
        expect(sel.isCollapsed, isTrue);
        expect(m.host.editorState.selection.focus,
            Position(blockId: j.l, offset: 4));
      }

      // The after-slot: past the anchor.
      sel.collapse(m.el(j.l), m.el(j.l).childNodes.length);
      web.document.dispatchEvent(web.Event('selectionchange'));
      expectBeforeMark();
      final glyphText =
          m.el(j.l).querySelector('.tw-break-mark-glyph')?.firstChild;
      if (glyphText == null) fail('no glyph');
      sel.collapse(glyphText, 1); // a click inside the glyph
      web.document.dispatchEvent(web.Event('selectionchange'));
      expectBeforeMark();
    });

    test(
        'kind styling: a join strikes the ¶, a split underlines it, both '
        'compose; the glyph takes the author colour', () {
      final e0 = _paras(['One', 'Two', 'Three']);
      final ids = _leaves(e0.state);
      var doc = _tracked(e0.state, ids[0], 'j', 'deletion');
      doc = _tracked(doc, ids[1], 's', 'insertion');
      doc = _tracked(doc, ids[2], 'sj-i', 'insertion');
      doc = _tracked(doc, ids[2], 'sj-d', 'deletion');
      final m = _mount(doc);
      web.HTMLElement anchorOf(BlockId id) =>
          m.el(id).querySelector(':scope > .tw-break-mark')! as web.HTMLElement;
      web.HTMLElement glyphOf(BlockId id) =>
          anchorOf(id).firstElementChild! as web.HTMLElement;

      expect(anchorOf(ids[0]).getAttribute('data-tw-break-kind'), 'join');
      expect(glyphOf(ids[0]).style.getPropertyValue('text-decoration-line'),
          'line-through');
      expect(anchorOf(ids[1]).getAttribute('data-tw-break-kind'), 'split');
      expect(glyphOf(ids[1]).style.getPropertyValue('text-decoration-line'),
          'underline');
      expect(anchorOf(ids[2]).getAttribute('data-tw-break-kind'), 'split+join');
      expect(glyphOf(ids[2]).style.getPropertyValue('text-decoration-line'),
          'underline line-through');
      // Insertion first.
      expect(
          anchorOf(ids[2]).getAttribute('data-tw-suggestion-id'), 'sj-i sj-d');
      final colored = web.document.createElement('span') as web.HTMLElement
        ..style.setProperty('color', authorColorOf('alice'));
      expect(glyphOf(ids[0]).style.getPropertyValue('color'),
          colored.style.getPropertyValue('color'));
    });

    test('only the literal "suggesting" view shows tracked ¶s', () {
      final j = _joined();
      final components = createDefaultComponentRegistry();
      final attrs = createDefaultAttrRegistry();
      for (final view in SuggestionView.values) {
        final dom = renderDocumentToDom(
            j.document, components, attrs, web.document,
            suggestionView: view);
        expect(dom.querySelectorAll('.tw-break-mark').length,
            view == SuggestionView.suggesting ? 1 : 0,
            reason: '$view');
      }
    });

    test('a box carrying metadata.endMark draws it without a lookup', () {
      final box = createElementBox(
        'p1',
        const Style(display: Display.block),
        [createTextBox('p1/run', const Style(), 'Text')],
        const LayoutBoxMetadata(
          endMark: BoundaryMarkMetadata(
            kind: 'section-join',
            color: '#d93025',
            suggestionIds: ['a'],
          ),
        ),
      );
      final dom = renderNodeToDom(box, web.document, stampBlockIds: true)!
          as web.Element;
      final anchor = dom.lastElementChild!;
      expect(anchor.classList.contains('tw-break-mark'), isTrue);
      expect(anchor.getAttribute('data-tw-break-kind'), 'section-join');
      expect(anchor.textContent, sectionBreakLabel);
      final glyph = anchor.firstElementChild! as web.HTMLElement;
      expect(
          glyph.style.getPropertyValue('text-decoration-line'), 'line-through');
    });
  });

  group('digital section-kind ¶', () {
    test(
        'a tracked section-end ¶ draws Word\'s "Section Break" label after '
        'the content of the paragraph ending the section; no separate band '
        'element', () {
      final s = _sectioned();
      expect(endMarkOf(s.document, s.h)?.kind, BoundaryMarkKind.sectionInsert);
      final m = _mount(s.document);
      expect(m.container.querySelector('.tw-section-band'), isNull);
      final anchor = m.el(s.h).querySelector(':scope > .tw-break-mark');
      if (anchor == null) fail('no section-kind ¶');
      expect(anchor.getAttribute('data-tw-break-kind'), 'section-insert');
      expect(anchor.getAttribute('aria-hidden'), 'true');
      expect(anchor.textContent, 'Section Break');
      final glyph = anchor.firstElementChild! as web.HTMLElement;
      expect(glyph.style.getPropertyValue('text-decoration-line'), 'underline');
      expect(m.el(s.b).querySelector('[data-tw-generated]'), isNull);
      // Not a caret stop: a click on the label is (H, len).
      final text = glyph.firstChild;
      if (text == null) fail('no label text');
      expect(m.domToPosition(text, 0), Position(blockId: s.h, offset: 0));
      // Rejecting the break removes the label with its paragraph's re-render.
      final id = getSuggestions(m.host.editorState.state).first.id;
      m.host.dispatch(RejectSuggestionAction(id.value));
      expect(m.container.querySelector('.tw-break-mark'), isNull);
    });
  });

  group('digital selected ¶', () {
    int touched(void Function() fn) {
      resetPerfTrace();
      setPerfTraceEnabled(true);
      try {
        fn();
        for (final e in report().entries) {
          if (e.label == 'digital.selectedParagraph') return e.count;
        }
        return 0;
      } finally {
        setPerfTraceEnabled(false);
      }
    }

    test(
        'every ¶ the selection covers (start ≤ (P, len), end ≥ (N, 0)) gets '
        'an indicator after P\'s content; none for a collapsed or '
        'one-paragraph selection', () {
      final e = _paras(['Anna', '', 'Rosa', 'Bee']);
      final ids = _leaves(e.state);
      final a = ids[0], empty = ids[1], r = ids[2], bee = ids[3];
      final m = _mount(e.state);
      m.host.dispatch(_select(a, 1, r, 0));
      expect(m.selected(), [_p2(a), _p2(empty)]);
      expect(m.host.selectedParagraphIds, {a, empty});
      // Generated, offsetless, after the content; in the empty paragraph
      // before the filler.
      final mark = m.el(a).lastChild! as web.Element;
      expect(mark.hasAttribute('data-tw-generated'), isTrue);
      expect(mark.getAttribute('aria-hidden'), 'true');
      expect(mark.classList.contains(selectedMarkClass), isTrue);
      expect(mark.textContent, '  ');
      expect([
        for (final n in _children(m.el(empty)))
          _isElement(n) ? (n as web.Element).tagName : '#text',
      ], [
        'SPAN',
        'BR'
      ]);
      expect(m.domToPosition(m.el(a), m.el(a).childNodes.length),
          Position(blockId: a, offset: 4));
      final p =
          m.host.selectionBridge.pointAt(Position(blockId: empty, offset: 0));
      expect(p?.node.isSameNode(m.el(empty)), isTrue);
      expect(p?.offset, 0);
      m.host.dispatch(_select(r, 0, a, 1)); // backwards: same coverage
      expect(m.selected(), [_p2(a), _p2(empty)]);
      m.host.dispatch(_select(a, 4, empty, 0)); // exactly ¶A
      expect(m.selected(), [_p2(a)]);
      // Inside A, up to (A, len): ¶A is not covered.
      m.host.dispatch(_select(a, 0, a, 4));
      expect(m.selected(), isEmpty);
      m.host.dispatch(_select(r, 0, bee, 3));
      expect(m.selected(), [_p2(r)]);
      m.host.dispatch(_caret(a, 4));
      expect(m.selected(), isEmpty);
      expect(m.el(r).querySelector('[data-tw-generated]'), isNull);
    });

    test(
        'a tracked ¶ glyph is highlighted instead of a second indicator; a '
        're-rendered covered block keeps its indicator', () {
      final j = _joined();
      final m = _mount(j.document);
      m.host.dispatch(_select(j.l, 0, j.r, 1));
      expect(m.selected(), [_p2(j.l)]);
      expect(m.el(j.l).querySelectorAll('[data-tw-generated]').length, 1);
      web.HTMLElement glyph() =>
          m.el(j.l).querySelector('.tw-break-mark-glyph')! as web.HTMLElement;
      expect(glyph().style.getPropertyValue('background-color').toLowerCase(),
          'highlight');
      // A document change re-renders L: its glyph is highlighted again.
      m.host.dispatch(const ToggleStyleAction('bold'));
      expect(m.el(j.l).querySelector('strong'), isNotNull);
      expect(m.selected(), [_p2(j.l)]);
      expect(glyph().style.getPropertyValue('background-color').toLowerCase(),
          'highlight');
      // Collapsing clears the highlight.
      m.host.dispatch(_caret(j.l, 0));
      expect(m.selected(), isEmpty);
      expect(glyph().style.getPropertyValue('background-color'), '');
      expect(
          m.el(j.l).querySelector('.tw-break-mark')!.classList.contains(
                'tw-selected',
              ),
          isFalse);
    });

    test('a re-rendered covered plain paragraph keeps its indicator', () {
      final e = _paras(['Anna', 'Rosa', 'Bee']);
      final ids = _leaves(e.state);
      final m = _mount(e.state);
      m.host.dispatch(_select(ids[0], 0, ids[2], 1));
      expect(m.selected(), [_p2(ids[0]), _p2(ids[1])]);
      m.host.dispatch(const ToggleStyleAction('bold'));
      expect(m.el(ids[0]).querySelector('strong'), isNotNull);
      expect(m.selected(), [_p2(ids[0]), _p2(ids[1])]);
      for (final id in [ids[0], ids[1]]) {
        expect(m.el(id).querySelectorAll('.tw-selected-mark').length, 1);
      }
      // A typed replacement collapses the selection: no indicator remains.
      m.host.dispatch(const InsertTextAction('Z'));
      expect(m.selected(), isEmpty);
      expect(m.container.querySelector('.tw-selected-mark'), isNull);
    });

    test(
        'incremental: extending a selection by one paragraph touches one ¶, '
        'however large the selection; a far click clears in O(selection)', () {
      final e = _paras([for (var i = 0; i < 60; i++) 'p$i']);
      final ids = _leaves(e.state);
      final m = _mount(e.state);
      expect(
          touched(() => m.host.dispatch(_select(ids[0], 0, ids[50], 0))), 50);
      expect(touched(() => m.host.dispatch(_select(ids[0], 0, ids[51], 0))), 1);
      expect(touched(() => m.host.dispatch(_select(ids[0], 0, ids[50], 1))), 1);
      expect(m.selected(), hasLength(50));
      // The anchor side.
      expect(touched(() => m.host.dispatch(_select(ids[1], 0, ids[50], 1))), 1);
      // Reversed: same set.
      expect(touched(() => m.host.dispatch(_select(ids[50], 1, ids[1], 0))), 0);
      expect(touched(() => m.host.dispatch(_caret(ids[59], 0))), 49);
      expect(m.selected(), isEmpty);
      expect(touched(() => m.host.dispatch(_caret(ids[3], 0))), 0);
    });
  });
}
